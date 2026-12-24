"""真模型透传代理（OpenAI 兼容 SSE）+ 输入装配核查记账 + 响应侧失败注入。

【版本化副本说明】
本文件是版本库内真源（`scripts/tools/_fwd_llm.py`）；`outputs/_fwd_llm.py` 是
真机运行副本，本批不改它。注入匹配头优先从仓内 `tool/inject_match_headers.json`
读取；JSON 缺失 / 解析失败 / 字段不全时，回落到与历史版本逐字一致的内置默认值，
回落路径的匹配行为与历史版本完全一致。

两套正式账（本批硬口径，注入轮绝不多行）：
1. usage 账 `outputs/llm_usage.jsonl`（token / finish / max_tokens / thinking / 长度 / 耗时）
2. **消息装配账 `outputs/llm_msgs.jsonl`**（每条 message 记 role / 字符数 / 前 30 字 /
   是否命中「章正文指纹」）。

注入账（独立第三本）：
3. `outputs/llm_inject.jsonl`（2026-12-13 第五批：响应侧失败注入事件）。
   只记时间、命中条件、注入模式、原请求摘要（n_msg / model / chars_in / 末条 user 前 30 字）；
   **不落正文、不落 key**。被注入的请求不写 usage 账、不写装配账。

纪律：密钥只从仓库外 llm_env.json 读，不打印、不入日志；正文只记前 30 字与命中标记。

注入用法（全部走 CLI 参数，不硬编码；不带注入参数时行为与历史版本逐字节一致）：
    python outputs/_fwd_llm.py 8899 \
        --inject-mode plain_text \
        --inject-match observation \
        [--inject-once] [--inject-limit N] [--inject-forward]

  --inject-mode   off（默认，不注入）/ plain_text / empty_choices / invalid_json /
                  truncate_stream / sse_empty / sse_bad_json
  --inject-match  observation（默认，编辑观察链路，按 system skill 头 / user 前缀识别）/
                  nonstream / stream / all
  --inject-once   只对命中的第一发注入；之后命中的请求正常透传（重试那发走真模型）。
  --inject-limit N 最多注入 N 发（与 --inject-once 二选一；once 等价 limit=1）。
  --inject-forward 注入命中时仍先打上游，再把响应替换成非法体（默认关闭：不打上游，
                  直接回合成 200 非法响应，零计费）。仅 truncate_stream 形态用到。

失败形态与 App 分支对照（已核源码，非猜测；实测落点以设备取证为准）：

四种形状（T-20261224-12）：
  ① sse_empty        SSE 合法帧、delta.content 为空，随后立刻 `data: [DONE]`。
                     实测落点：empty_stream（reader 零 emitted、done=true；
                     fullContent 空 ⇒ combinedContent 空 ⇒ empty_stream 出口）。
  ② truncate_stream SSE 有内容帧但不发 [DONE] 即断连。
                     实测落点：产品侧未判为失败——半截正文作为普通 assistant
                     消息落库，无失败卡、无 diagnosis_failure 留痕（无诊断块 ⇒
                     parser rejectReason=null）。
  ③ 非 SSE 合法 JSON 对照态：plain_text / empty_choices（+ invalid_json 坏 JSON）。
                     不进 SSE 解码器（reader 只认 `data:` 行）。观察链：
                     plain_text / empty_choices 无 [YS_EDITOR] 块 ⇒ no_marker；
                     invalid_json 非流式 jsonDecode 抛异常 ⇒ 观察链 catch 归
                     unexpected_error（诊断发送链 Exception 兜底才归 llm_call_failed）。
                     诊断流（stream）下这三种 reader 0 chunk，历史上全塌 empty_stream。
  ④ sse_bad_json    带 `data:` 前缀的畸形 JSON 帧，确保真进解码器后炸在解析上。
                     实测落点：与 ① 归并 empty_stream——reader `_handleSseData`
                     对解析异常是 catch 静默忽略（llm_client.dart:1059-1061），
                     产品侧未做该 distinction，不凑数、不改产品迁就夹具。
"""
import http.client
import json
import os
import sqlite3
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ENV_PATH = r'C:\Users\NewName\.yuesheng\llm_env.json'
OUT_DIR = os.path.dirname(os.path.abspath(__file__))
USAGE_LOG = os.path.join(OUT_DIR, 'llm_usage.jsonl')
MSG_LOG = os.path.join(OUT_DIR, 'llm_msgs.jsonl')
INJECT_LOG = os.path.join(OUT_DIR, 'llm_inject.jsonl')
UPSTREAM_HOST = 'api.deepseek.com'
CHAPTER_DB = os.path.join(OUT_DIR, 'devdb', '_r2.db')   # 只读快照，取章正文算指纹

with open(ENV_PATH, 'r', encoding='utf-8') as f:
    _cfg = json.load(f)
API_KEY = _cfg['api_key']

_lock = threading.Lock()
_seq = [0]

# ── 注入配置（CLI 解析；默认 off，行为与历史版本一致）──
INJECT_MODES = {'off', 'plain_text', 'empty_choices', 'invalid_json',
                'truncate_stream', 'sse_empty', 'sse_bad_json'}
INJECT_MATCHES = {'observation', 'nonstream', 'stream', 'all'}

INJECT = {
    'mode': 'off',
    'match': 'observation',
    'limit': 0,          # 0 = 不限；once 置 1
    'forward': False,
    'used': 0,
}

# ── 注入匹配头：优先读仓内 JSON 真源，回落内置默认（与历史版本逐字一致）──
# 内置默认仅作回落兜底；正常路径与检查器 / Dart 测试共用 tool/inject_match_headers.json。
_FALLBACK_MATCH_HEADERS = {
    'system_prefix': ['# SKILL: 编辑观察'],
    'user_prefix': ['请对以下小说文本做编辑观察'],
}


def _load_match_headers():
    """加载 observation 链路的命中头。

    读取顺序：仓根 `tool/inject_match_headers.json`（版本化真源）→ 内置默认。
    JSON 缺失 / 解析失败 / 未取出任何 observation 头时回落默认；回落默认值与
    历史版本硬编码的两个字面量逐字一致，保证无 JSON 环境下行为不分叉。
    """
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [
        # 版本化真源位置：scripts/tools/ 上两级即仓根
        os.path.join(here, '..', '..', 'tool', 'inject_match_headers.json'),
        # 运行副本位置：outputs/ 同级 tool（换机兜底，通常不存在）
        os.path.join(here, '..', 'tool', 'inject_match_headers.json'),
    ]
    for path in candidates:
        try:
            with open(path, 'r', encoding='utf-8') as f:
                data = json.load(f)
            obs = [h for h in data.get('headers', [])
                   if h.get('expect_match') is True]
            sys_heads = [h['literal'] for h in obs
                         if h.get('kind') == 'system_prefix' and h.get('literal')]
            usr_heads = [h['literal'] for h in obs
                         if h.get('kind') == 'user_prefix' and h.get('literal')]
            if sys_heads or usr_heads:
                print('[fwd] match headers loaded from %s' % path)
                return {'system_prefix': sys_heads, 'user_prefix': usr_heads}
            print('[fwd] match headers json empty (%s); fallback to builtin' % path)
        except Exception as e:
            print('[fwd] match headers json load failed (%s): %s' % (path, e))
    return {k: list(v) for k, v in _FALLBACK_MATCH_HEADERS.items()}


MATCH_HEADERS = _load_match_headers()


def _parse_argv(argv):
    """端口可作首位置参数；其余为 --flag / --key value。未识别参数忽略。"""
    port = 8899
    i = 0
    if argv and argv[1:2] and not argv[1].startswith('--'):
        try:
            port = int(argv[1])
            i = 2
        except ValueError:
            i = 1
    while i < len(argv):
        a = argv[i]
        if a == '--inject-mode':
            INJECT['mode'] = argv[i + 1]
            i += 2
        elif a == '--inject-match':
            INJECT['match'] = argv[i + 1]
            i += 2
        elif a == '--inject-once':
            INJECT['limit'] = 1
            i += 1
        elif a == '--inject-limit':
            INJECT['limit'] = int(argv[i + 1])
            i += 2
        elif a == '--inject-forward':
            INJECT['forward'] = True
            i += 1
        else:
            i += 1
    if INJECT['mode'] not in INJECT_MODES:
        raise SystemExit('bad --inject-mode: %s' % INJECT['mode'])
    if INJECT['match'] not in INJECT_MATCHES:
        raise SystemExit('bad --inject-match: %s' % INJECT['match'])
    return port


def _squash(s):
    return ''.join(str(s).split())


def load_fingerprints():
    fps = {}
    try:
        con = sqlite3.connect('file:%s?mode=ro' % CHAPTER_DB, uri=True)
        for cid, content, title in con.execute(
                'select id,content,title from chapters'):
            sq = _squash(content)
            if len(sq) < 200:
                continue
            lo = int(len(sq) * 0.40)
            fps[cid] = {
                'title': title,
                'len': len(sq),
                'mid': sq[lo:lo + 20],
                'head': sq[:20],
                'tail': sq[-20:],
                'mid_at': lo,
            }
        con.close()
    except Exception as e:
        print('[fwd] fingerprint disabled:', e)
    return fps


FPS = load_fingerprints()
print('[fwd] fingerprints:', {k: v['len'] for k, v in FPS.items()})


def _log_usage(rec):
    with _lock:
        _seq[0] += 1
        rec['seq'] = _seq[0]
        rec['ts'] = time.strftime('%Y-%m-%dT%H:%M:%S')
        with open(USAGE_LOG, 'a', encoding='utf-8') as f:
            f.write(json.dumps(rec, ensure_ascii=False) + '\n')


def _log_messages(req, kind):
    """逐 message 记账：谁被送进去了、多长、有没有整章指纹。"""
    with _lock:
        _seq[0] += 1
        rec = {'seq': _seq[0], 'kind': kind,
               'ts': time.strftime('%Y-%m-%dT%H:%M:%S'),
               'model': req.get('model'),
               'n_msg': len(req.get('messages') or [])}
        out = []
        for i, m in enumerate(req.get('messages') or []):
            raw = str(m.get('content') or '')
            sq = _squash(raw)
            hit = []
            for cid, fp in FPS.items():
                tags = []
                if fp['mid'] and fp['mid'] in sq:
                    tags.append('MID')
                if fp['head'] and fp['head'] in sq:
                    tags.append('HEAD')
                if fp['tail'] and fp['tail'] in sq:
                    tags.append('TAIL')
                if tags:
                    hit.append('%s:%s' % (cid, '+'.join(tags)))
            out.append({'i': i, 'role': m.get('role'),
                        'chars': len(raw), 'squashed': len(sq),
                        'head30': raw.strip()[:30],
                        'chapter_hits': hit})
        rec['messages'] = out
        rec['total_chars'] = sum(x['chars'] for x in out)
        with open(MSG_LOG, 'a', encoding='utf-8') as f:
            f.write(json.dumps(rec, ensure_ascii=False) + '\n')


def _log_inject(rec):
    """注入事件独立记账；不落正文、不落 key。"""
    with _lock:
        _seq[0] += 1
        rec['seq'] = _seq[0]
        rec['ts'] = time.strftime('%Y-%m-%dT%H:%M:%S')
        with open(INJECT_LOG, 'a', encoding='utf-8') as f:
            f.write(json.dumps(rec, ensure_ascii=False) + '\n')


def _match_request(req):
    """判定本次请求是否落入注入匹配条件。"""
    match = INJECT['match']
    if match == 'all':
        return True
    if match == 'stream':
        return bool(req.get('stream'))
    if match == 'nonstream':
        return not req.get('stream')
    # observation：编辑观察链路。
    # 识别依据（来自 _buildEditorMessages）：system skill 头
    # `# SKILL: 编辑观察（Editor Observati…`，或 user 前缀
    # `请对以下小说文本做编辑观察`。诊断主请求（铁三角 skill）与复核
    # 助手（`你是网文编辑的复核助手`）均不命中。
    sys_heads = MATCH_HEADERS['system_prefix']
    usr_heads = MATCH_HEADERS['user_prefix']
    for m in req.get('messages') or []:
        c = str(m.get('content') or '')
        if str(m.get('role')) == 'system' and any(c.startswith(h) for h in sys_heads):
            return True
        if any(c.startswith(h) for h in usr_heads):
            return True
    return False


def _inject_summary(req):
    """原请求摘要（脱敏，不落正文）。"""
    msgs = req.get('messages') or []
    last_user = ''
    for m in reversed(msgs):
        if str(m.get('role')) == 'user':
            last_user = str(m.get('content') or '').strip()[:30]
            break
    return {
        'model': req.get('model'),
        'n_msg': len(msgs),
        'chars_in': sum(len(str(m.get('content') or '')) for m in msgs),
        'user_head30': last_user,
    }


def _inject_eligible(req):
    if INJECT['mode'] == 'off':
        return False
    if not _match_request(req):
        return False
    if INJECT['limit'] > 0 and INJECT['used'] >= INJECT['limit']:
        return False
    return True


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, fmt, *args):
        pass

    def do_GET(self):
        body = json.dumps({
            'object': 'list',
            'data': [{'id': 'deepseek-v4-flash', 'object': 'model'}],
        }).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        n = int(self.headers.get('Content-Length') or 0)
        raw = self.rfile.read(n)
        try:
            req = json.loads(raw)
        except Exception:
            self._err(400, 'bad json')
            return
        stream = bool(req.get('stream'))

        # ── 注入分支：命中即回合成非法响应，不写两本正式账 ──
        if _inject_eligible(req):
            INJECT['used'] += 1
            rec = {'match': INJECT['match'], 'mode': INJECT['mode'],
                   'forwards_upstream': INJECT['forward'],
                   'stream': stream}
            rec.update(_inject_summary(req))
            _log_inject(rec)
            self._serve_injected(req, stream)
            return

        # ── 既有透传行为（未注入路径，逐字节保持历史口径）──
        _log_messages(req, 'stream' if stream else 'nonstream')
        t0 = time.time()
        conn = http.client.HTTPSConnection(UPSTREAM_HOST, timeout=300)
        conn.request('POST', '/chat/completions',
                     body=json.dumps(req).encode(),
                     headers={'Authorization': 'Bearer ' + API_KEY,
                              'Content-Type': 'application/json',
                              'Accept': 'text/event-stream' if stream
                              else 'application/json'})
        resp = conn.getresponse()
        if resp.status != 200:
            detail = resp.read().decode('utf-8', 'replace')[:600]
            _log_usage({'kind': 'error', 'status': resp.status,
                        'stream': stream, 'detail': detail,
                        'dur_s': round(time.time() - t0, 2)})
            self._err(resp.status if resp.status < 600 else 502, detail)
            return
        if not stream:
            data = resp.read()
            try:
                js = json.loads(data)
                u = js.get('usage') or {}
                _log_usage({'kind': 'nonstream', 'stream': False,
                            'model': js.get('model'),
                            'prompt': u.get('prompt_tokens'),
                            'completion': u.get('completion_tokens'),
                            # T-20261214-04 第一步（2026-12-14 第十二批）：缓存命中记账。
                            # 只增不改：既有字段语义一字不动；端点不返回该键 ⇒ null
                            # （不写 0 —— 0 会被读成「明确全未命中」，那是另一种断言）。
                            'cache_hit': u.get('prompt_cache_hit_tokens'),
                            'cache_miss': u.get('prompt_cache_miss_tokens'),
                            'finish': (js.get('choices') or [{}])[0].get('finish_reason'),
                            'max_tokens': req.get('max_tokens'),
                            'thinking': req.get('thinking'),
                            'chars_in': sum(len(str(m.get('content') or ''))
                                            for m in req.get('messages', [])),
                            'dur_s': round(time.time() - t0, 2)})
            except Exception:
                pass
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream; charset=utf-8')
        self.send_header('Cache-Control', 'no-cache')
        self.send_header('Connection', 'close')
        self.end_headers()
        st = {'usage': {}, 'model': None, 'finish': None}
        try:
            while True:
                line = resp.readline()
                if not line:
                    break
                self.wfile.write(line)
                self.wfile.flush()
                if line.startswith(b'data: '):
                    payload = line[6:].strip()
                    if payload and payload != b'[DONE]':
                        try:
                            js = json.loads(payload)
                        except Exception:
                            continue
                        if js.get('model'):
                            st['model'] = js['model']
                        if js.get('usage'):
                            st['usage'] = js['usage']
                        for ch in js.get('choices') or []:
                            if ch.get('finish_reason'):
                                st['finish'] = ch['finish_reason']
        finally:
            conn.close()
            u = st['usage'] or {}
            _log_usage({'kind': 'stream', 'stream': True, 'model': st['model'],
                        'prompt': u.get('prompt_tokens'),
                        'completion': u.get('completion_tokens'),
                        # T-20261214-04 第一步：同上，只增不改（缺键 ⇒ null）。
                        'cache_hit': u.get('prompt_cache_hit_tokens'),
                        'cache_miss': u.get('prompt_cache_miss_tokens'),
                        'finish': st['finish'],
                        'max_tokens': req.get('max_tokens'),
                        'thinking': req.get('thinking'),
                        'chars_in': sum(len(str(m.get('content') or ''))
                                        for m in req.get('messages', [])),
                        'dur_s': round(time.time() - t0, 2)})

    # ── 响应侧失败注入响应体 ──────────────────────────────────────

    def _serve_injected(self, req, stream):
        mode = INJECT['mode']
        # SSE 形状（T-20261224-12）：与请求 stream 标记无关，回包本身就是 SSE。
        if mode == 'sse_empty':
            self._inject_sse_empty(req)
            return
        if mode == 'sse_bad_json':
            self._inject_sse_bad_json(req)
            return
        if stream and mode == 'truncate_stream':
            self._inject_truncate_stream(req)
            return
        # 非流式注入体（observation 链路走这里）
        if mode == 'invalid_json':
            body = b'{"choices": [broken, "not-a-json"'
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if mode == 'empty_choices':
            body = {
                'id': 'inject-%d' % _seq[0],
                'object': 'chat.completion',
                'model': req.get('model') or 'deepseek-v4-flash',
                'choices': [],
                'usage': {'prompt_tokens': 0, 'completion_tokens': 0, 'total_tokens': 0},
            }
            data = json.dumps(body, ensure_ascii=False).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        # plain_text（默认注入形态）：合法 envelope + 无 [YS_EDITOR] 块的纯文本
        content = '本轮未返回结构化剧情观察。'
        body = {
            'id': 'inject-%d' % _seq[0],
            'object': 'chat.completion',
            'model': req.get('model') or 'deepseek-v4-flash',
            'choices': [{
                'index': 0,
                'message': {'role': 'assistant', 'content': content},
                'finish_reason': 'stop',
            }],
            'usage': {'prompt_tokens': 0, 'completion_tokens': 0, 'total_tokens': 0},
        }
        data = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _inject_sse_headers(self):
        """200 + SSE 头（三种 SSE 注入形态共用，避免各抄一份漂移）。"""
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream; charset=utf-8')
        self.send_header('Cache-Control', 'no-cache')
        self.send_header('Connection', 'close')
        self.end_headers()

    def _inject_sse_empty(self, req):
        """形状①：SSE 合法帧、delta.content 为空，随后立刻 `data: [DONE]`。

        reader 解析空帧不投递任何 token，[DONE] 后干净结束 ⇒ 零 emitted、done=true；
        期望落到 empty_stream 出口（诊断流 fullContent 为空）。
        """
        self._inject_sse_headers()
        chunk = {'choices': [{'delta': {'content': ''}, 'index': 0}],
                 'model': req.get('model') or 'deepseek-v4-flash'}
        self.wfile.write(('data: ' + json.dumps(chunk, ensure_ascii=False)
                          + '\n\n').encode())
        self.wfile.write(b'data: [DONE]\n\n')
        self.wfile.flush()

    def _inject_sse_bad_json(self, req):
        """形状④：带 `data:` 前缀的畸形 JSON 帧，确保真进解码器后炸在解析上。

        reader `_handleSseData` 对 jsonDecode 异常是 catch 静默忽略（llm_client.dart
        :1059-1061），不向上抛；实测预计与空流归并 empty_stream。若设备取证确认
        归并 ⇒ 产品侧未做该 distinction，按卡面如实上报代码坐标，不改产品迁就。
        """
        self._inject_sse_headers()
        body = b'{"choices": [broken, "not-a-json"'
        self.wfile.write(b'data: ' + body + b'\n\n')
        self.wfile.flush()

    def _inject_truncate_stream(self, req):
        """形状②：SSE 有内容帧但不发 `[DONE]` 即断连。

        --inject-forward 时先打上游，只中继首块即关闭；默认关闭则直接发一个
        **非空**内容 delta 首块后关闭（故意不写 [DONE]）。本批观察链路为非流式，
        此形态供主诊断流用。
        """
        self._inject_sse_headers()
        upstream_relayed = False
        conn = None
        try:
            if INJECT['forward']:
                conn = http.client.HTTPSConnection(UPSTREAM_HOST, timeout=300)
                conn.request('POST', '/chat/completions',
                             body=json.dumps(req).encode(),
                             headers={'Authorization': 'Bearer ' + API_KEY,
                                      'Content-Type': 'application/json',
                                      'Accept': 'text/event-stream'})
                resp = conn.getresponse()
                if resp.status == 200:
                    # 只中继首块（含第一个 delta 的 data 行），其后断流
                    line = resp.readline()
                    if line:
                        self.wfile.write(line)
                        self.wfile.flush()
                        upstream_relayed = True
            if not upstream_relayed:
                partial = ('本章雨夜场景刚写到一半，医生忽然起身推门，'
                           '窗外雷声压过了走廊的脚步声。')
                chunk = {'choices': [{'delta': {'content': partial}, 'index': 0}],
                         'model': req.get('model') or 'deepseek-v4-flash'}
                self.wfile.write(('data: ' + json.dumps(chunk, ensure_ascii=False)
                                  + '\n\n').encode())
                self.wfile.flush()
        except Exception:
            pass
        finally:
            if conn is not None:
                conn.close()
            # 故意不写 [DONE]：连接直接关闭，模拟流式中途截断。

    def _err(self, code, detail):
        body = json.dumps({'error': {'message': detail, 'code': code}}).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == '__main__':
    port = _parse_argv(sys.argv)
    print('[fwd] listening :%d -> https://%s/chat/completions'
          % (port, UPSTREAM_HOST))
    if INJECT['mode'] != 'off':
        print('[fwd] INJECT enabled: mode=%s match=%s limit=%s forward=%s'
              % (INJECT['mode'], INJECT['match'], INJECT['limit'],
                 INJECT['forward']))
    srv = ThreadingHTTPServer(('0.0.0.0', port), Handler)
    srv.serve_forever()
