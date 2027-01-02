# -*- coding: utf-8 -*-
"""金标诊断回归 · 一条命令复跑（T-20261219-07 AC-2 / AC-3）。

链路复用（不自造第二份 prompt）
------------------------------
本脚本走产品**分块链单块（片段 1/1）**：
  · system prompt 由既有导出工具 `tool/dump_chunk_prompt_runner.dart` 从真源
    `lib/services/chunk_prompt.dart`（注册表派生）落盘，逐字节复用，脚本不代写判据；
  · 消息形状对齐 `lib/services/chunk_messages.dart` 的 `buildChunkMessages`：
    主 system（导出件）+ 窗口元信息 system（`文本片段 1/1：`）+ 纯正文 user。
  · 调用只透传到本机代理 `127.0.0.1:8899`（`outputs/_fwd_llm.py`），记账唯一账本
    `outputs/llm_usage.jsonl`；密钥只在仓库外 `C:\\Users\\NewName\\.yuesheng\\llm_env.json`。

口径（原子判定）
----------------
  · 症候集合一致：两侧症候 ID 集合排序后逐元素相等；
  · 主症候一致：primary_syndrome_id 两侧相等；
  · 证据命中：标签 evidence 逐字出现在该条正文里，**且**出现在模型作答引用的证据中；
    模型作答无证据字段 / 证据为空 ⇒ 该条证据率记「不可算」，剔出证据分母，不当 0 分。
  · 阴性样本（T-20270102-02）：kind ∈ healthy / style_experiment / setting_constraint 的条目
    期望 `syndrome_ids=[]`，无证据可比 ⇒ 证据率记「不可算」；另出**误报率**：
    终审阴性样本中「被模型贴 ≥1 个症候」的条数 / 终审阴性样本条数（按 kind 分列）。
    它不是门槛 —— 只单列读数，不参与 rc 判定。
  · 额度上限（--budget-cny，缺省 2.0 CNY = 2027-01-02 舰长批额度）：每发前读一次账户余额
    （只读、不计费），累计花费 ≥ 上限即以 BUDGET_EXCEEDED 中止（fail-closed）。

判据分母（U2 · 2026-12-21 舰长批，白名单化）
--------------
只统计 **终审态** `labeler`（形如 `舰长-2026-12-21` / `human-2026-12-21` / `编辑-2026-12-21`）
的条目。原先是「排除 `ai-unverified`」的黑名单 —— 只要把 labeler 改个名字就能混进分母；
现改为**白名单**：认不出是终审态的一律不计分，并把被排除的 labeler 逐个打出来。
另加一道 role 闸：金标文件 `role != 'gold'`（如 v2 已降级为 `ai-candidate`）⇒ **在调用模型之前**就以
`rc=2 / GOLDEN_NOT_GOLD` 退出，一分钱不花。
本批全部 `ai-unverified` ⇒ 可计分数必为 0 ⇒ 脚本 rc≠0 并显式打印「可计分 0 条 < 8，判据不生效」，
**禁止**输出「0 条 = 通过」或「一致率 100%」。另打印一份参考读数（ai-unverified 标签
vs 本次作答），标注「参考口径 · 不计分 · 不算通过」。

失败形态（fail-closed，rc 可区分）
---------------------------------
  rc=0  可计分 ≥1 且三个率均达阈值；
  rc=1  可计分 ≥1 但存在率低于阈值（BELOW_THRESHOLD）；
  rc=2  未跑 / 基础设施失败，原因码见输出：
        MISSING_ENV（缺 llm_env.json / 缺字段）· NO_FLAG（未设 --allow-live）·
        PROXY_DOWN（代理起不来 / 连不上）· QUOTA_FAIL（上游鉴权 / 额度类错误）·
        BUDGET_EXCEEDED（累计花费达 --budget-cny 上限）· SCOREABLE_ZERO（可计分 0 条，判据不生效）·
        GOLDEN_INVALID（金标校验未过）。

用法：
  python tool/run_golden_diagnosis.py --allow-live
  python tool/run_golden_diagnosis.py --golden test/golden/diagnosis/v3.json --allow-live
  python tool/run_golden_diagnosis.py --golden test/golden/diagnosis/v3.json --replay  # 零花费重评
"""
import argparse
import atexit
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'tool'))
import validate_golden  # noqa: E402

# ── 阈值（卡面定稿，施工期不许改）──
SET_MATCH_THRESHOLD = 0.80
PRIMARY_MATCH_THRESHOLD = 0.70
EVIDENCE_HIT_THRESHOLD = 0.90
SCOREABLE_MIN = 8  # 卡面：可计分 0 条 < 8 判据不生效

# 终审态白名单（2026-12-21 舰长批 · DECISIONS §4-653）：认得出谁算人终审，
# 其余一律不计分。与 validate_golden.TERMINAL_LABELER_RE 同一口径。
TERMINAL_LABELER_RE = re.compile(r'^(舰长|human|编辑)[-－]\d{4}-\d{2}-\d{2}$')


def is_terminal_labeler(labeler: object) -> bool:
    return bool(TERMINAL_LABELER_RE.match(str(labeler or '').strip()))


def golden_role(payload: dict) -> str:
    return str(payload.get('role') or '')


def select_scoreable(per_item: list[dict]) -> list[dict]:
    """分母只收终审态条目；认不出的一律剔出（白名单，不是黑名单）。"""
    return [x for x in per_item if is_terminal_labeler(x.get('labeler'))]


def excluded_breakdown(per_item: list[dict]) -> dict[str, int]:
    out: dict[str, int] = {}
    for x in per_item:
        if is_terminal_labeler(x.get('labeler')):
            continue
        out[str(x.get('labeler'))] = out.get(str(x.get('labeler')), 0) + 1
    return out


ENV_PATH = Path(r'C:\Users\NewName\.yuesheng\llm_env.json')
USAGE_LOG = ROOT / 'outputs' / 'llm_usage.jsonl'
ANSWER_DIR = ROOT / 'outputs' / 'golden' / 'answers'
DUMP_TOOL = 'tool/dump_chunk_prompt_runner.dart'
DUMP_OUT = ROOT / 'outputs' / 'golden' / '_chunk_system_prompt.txt'

PROXY_HOST = '127.0.0.1'
PROXY_PORT = 8899
CHAT_PATH = '/chat/completions'


class AbortRun(Exception):
    """带原因码的 fail-closed 中止。"""

    def __init__(self, code: str, message: str, rc: int = 2):
        super().__init__(message)
        self.code = code
        self.message = message
        self.rc = rc


# ── 环境 / 代理 ──────────────────────────────────────────────────

def load_env() -> dict:
    if not ENV_PATH.exists():
        raise AbortRun('MISSING_ENV', f'缺密钥文件: {ENV_PATH}（不直连上游、不硬编码）')
    try:
        env = json.loads(ENV_PATH.read_text(encoding='utf-8'))
    except json.JSONDecodeError as e:
        raise AbortRun('MISSING_ENV', f'llm_env.json 无法解析: {e}')
    for key in ('api_key', 'base_url', 'model'):
        if not env.get(key):
            raise AbortRun('MISSING_ENV', f'llm_env.json 缺字段: {key}')
    return env


def proxy_listening() -> bool:
    import socket
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(1.5)
    try:
        s.connect((PROXY_HOST, PROXY_PORT))
        return True
    except OSError:
        return False
    finally:
        s.close()


_PROXY_PROC: list[subprocess.Popen] = []


def ensure_proxy() -> None:
    if proxy_listening():
        return
    py = sys.executable
    proxy_script = ROOT / 'outputs' / '_fwd_llm.py'
    if not proxy_script.exists():
        raise AbortRun('PROXY_DOWN', f'代理脚本不存在: {proxy_script}')
    proc = subprocess.Popen(
        [py, str(proxy_script), str(PROXY_PORT)],
        cwd=str(ROOT),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    _PROXY_PROC.append(proc)
    atexit.register(_stop_proxy)
    for _ in range(20):
        if proxy_listening():
            return
        if proc.poll() is not None:
            raise AbortRun('PROXY_DOWN', f'代理进程提前退出，rc={proc.returncode}')
        time.sleep(0.5)
    raise AbortRun('PROXY_DOWN', f'代理在 {PROXY_HOST}:{PROXY_PORT} 起不来')


def _stop_proxy() -> None:
    for proc in _PROXY_PROC:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()


# ── prompt 复用（导出件，不自造）────────────────────────────────

def dump_system_prompt() -> str:
    flutter = shutil.which('flutter')
    if not flutter:
        raise AbortRun('PROXY_DOWN', 'PATH 找不到 flutter，无法导出产品 system prompt')
    env = os.environ.copy()
    env['DUMP_OUT'] = str(DUMP_OUT)
    proc = subprocess.run(
        [flutter, 'test', DUMP_TOOL],
        cwd=str(ROOT),
        env=env,
        capture_output=True,
        text=True,
        timeout=300,
    )
    if proc.returncode != 0 or not DUMP_OUT.exists():
        raise AbortRun(
            'PROXY_DOWN',
            f'导出产品 prompt 失败（rc={proc.returncode}）：{proc.stderr[-400:]}',
        )
    text = DUMP_OUT.read_text(encoding='utf-8')
    if not text.strip():
        raise AbortRun('PROXY_DOWN', '导出的 system prompt 为空')
    return text


def build_messages(system_prompt: str, body: str) -> list[dict]:
    """对齐 buildChunkMessages：主 system + 窗口元信息 system + 纯正文 user。"""
    return [
        {'role': 'system', 'content': system_prompt},
        {'role': 'system', 'content': '文本片段 1/1：'},
        {'role': 'user', 'content': body},
    ]


# ── 模型作答解析 ─────────────────────────────────────────────────

_JSON_OBJ = re.compile(r'\{[\s\S]*\}')


def _extract_json_text(text: str) -> str:
    m = re.search(r'```(?:json)?\s*([\s\S]*?)```', text)
    if m:
        return m.group(1).strip()
    m = _JSON_OBJ.search(text)
    return m.group(0) if m else ''


def parse_answer(content: str) -> dict:
    """从 chunk 链 JSON 笔记里取症候集合 / 主症候 / 证据。

    返回 {syndrome_ids, primary, evidence, parse_ok, note}。
    模型无证据字段 ⇒ evidence 为空，证据率记不可算（不当 0 分）。
    """
    out = {'syndrome_ids': [], 'primary': None, 'evidence': [],
           'parse_ok': False, 'note': ''}
    if not content or not content.strip():
        out['note'] = '空作答'
        return out
    json_text = _extract_json_text(content)
    if not json_text:
        out['note'] = '未抽出 JSON'
        return out
    try:
        js = json.loads(json_text)
    except json.JSONDecodeError as e:
        out['note'] = f'JSON 解析失败: {e}'
        return out
    notes = js.get('notes') or js.get('syndromes') or []
    if not isinstance(notes, list):
        out['note'] = 'notes 不是数组'
        return out
    ids: list[str] = []
    evidence: list[str] = []
    for note in notes:
        if not isinstance(note, dict):
            continue
        sid = note.get('syndromeId') or note.get('syndrome_id')
        if sid:
            ids.append(str(sid))
        ev = note.get('evidence')
        if isinstance(ev, list):
            evidence.extend(str(x) for x in ev if x)
        elif isinstance(ev, str) and ev.strip():
            evidence.append(ev.strip())
    out['syndrome_ids'] = ids
    out['primary'] = ids[0] if ids else None
    out['evidence'] = evidence
    out['parse_ok'] = True
    out['note'] = 'ok'
    return out


# ── 调用 ────────────────────────────────────────────────────────

def call_model(env: dict, messages: list[dict], max_tokens: int) -> str:
    payload = {
        'model': env['model'],
        'messages': messages,
        'temperature': 0.3,
        'max_tokens': max_tokens,
        'stream': False,
        'thinking': {'type': 'disabled'},
    }
    body = json.dumps(payload, ensure_ascii=False).encode('utf-8')
    req = urllib.request.Request(
        f'http://{PROXY_HOST}:{PROXY_PORT}{CHAT_PATH}',
        data=body,
        headers={'Content-Type': 'application/json', 'Accept': 'application/json'},
        method='POST',
    )
    try:
        with urllib.request.urlopen(req, timeout=300) as resp:
            data = json.loads(resp.read().decode('utf-8'))
    except urllib.error.HTTPError as e:
        detail = e.read().decode('utf-8', 'replace')[:300]
        if e.code in (401, 402, 403):
            raise AbortRun('QUOTA_FAIL', f'上游鉴权 / 额度错误 HTTP {e.code}: {detail}')
        raise AbortRun('QUOTA_FAIL', f'上游 HTTP {e.code}: {detail}')
    except urllib.error.URLError as e:
        raise AbortRun('PROXY_DOWN', f'代理连接失败: {e.reason}')
    choices = data.get('choices') or []
    if not choices:
        raise AbortRun('QUOTA_FAIL', f'上游返回无 choices: {json.dumps(data)[:300]}')
    msg = choices[0].get('message') or {}
    return msg.get('content') or ''


def usage_log_lines() -> int:
    if not USAGE_LOG.exists():
        return 0
    return sum(1 for _ in USAGE_LOG.open(encoding='utf-8'))


def normalize(s: str) -> str:
    return re.sub(r'\s+', '', s or '')


def fetch_balance_cny(env: dict) -> float | None:
    """读账户余额（只读、不计费）。任何失败返回 None —— 调用方 fail-closed。"""
    url = env['base_url'].rstrip('/') + '/user/balance'
    req = urllib.request.Request(url, method='GET')
    req.add_header('Authorization', 'Bearer ' + env['api_key'])
    req.add_header('Accept', 'application/json')
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            js = json.loads(resp.read().decode('utf-8'))
        infos = js.get('balance_infos') or []
        if not infos:
            return None
        return float(infos[0].get('total_balance'))
    except Exception:
        return None


def false_positive_summary(per_item: list[dict]) -> dict:
    """阴性样本误报口径（T-20270102-02 AC3）。

    分母 = **终审态**且 kind ∈ healthy/style_experiment/setting_constraint 的条目数；
    分子 = 其中模型贴了 ≥1 个症候的条数。未终审条目一律不进分母（与一致率同口径）；
    无终审样本时 rate = None（不可算），不是 0.0。
    """
    out: dict[str, dict] = {}
    for kind in validate_golden.NON_DEFECT_KINDS:
        rows = [x for x in per_item
                if x.get('kind') == kind and is_terminal_labeler(x.get('labeler'))]
        flagged = sum(1 for x in rows if x.get('model_ids'))
        out[kind] = {
            'total': len(rows),
            'flagged': flagged,
            'rate': round(flagged / len(rows), 4) if rows else None,
        }
    return out


# ── 主流程 ──────────────────────────────────────────────────────

def main() -> int:
    ap = argparse.ArgumentParser(description='金标诊断回归 · 一条命令复跑')
    ap.add_argument('--golden', default='test/golden/diagnosis/v3.json')
    ap.add_argument('--allow-live', action='store_true', help='显式允许真模型调用（缺省 fail-closed）')
    ap.add_argument('--max-calls', type=int, default=15, help='首轮调用硬上限（含重试）')
    ap.add_argument('--max-tokens', type=int, default=4096)
    ap.add_argument('--budget-cny', type=float, default=2.0,
                    help='计费额度上限（CNY；缺省 2.0 = 2027-01-02 舰长批额度）。'
                         '每发前读账户余额，累计花费达上限即中止（fail-closed）')
    ap.add_argument('--replay', action='store_true',
                    help='零花费重放：复用 outputs/golden/answers/<id>.json 的历史作答重新计分'
                         '（不调模型、不查余额），用于改标签后复评与负控')
    args = ap.parse_args()

    golden_path = (ROOT / args.golden).resolve()
    errors, meta = validate_golden.validate(golden_path)
    if errors:
        print('[GOLDEN_INVALID] 金标校验未过，不发起模型调用：')
        for e in errors:
            print('  - ' + e)
        return 2

    payload = json.loads(golden_path.read_text(encoding='utf-8'))
    items = payload['items']
    role = golden_role(payload)
    if role != 'gold':
        print(f'[GOLDEN_NOT_GOLD] 金标文件 role={role!r} —— 非金标，本次**不跑**、零花费。')
        if role == 'ai-candidate':
            print('  该文件已降级为 AI 候选基线（DECISIONS §4-653）：永不进一致率分母，只作重标样本。')
        print('  要计分须先有终审态金标：role="gold" 且条目 labeler 形如 舰长-YYYY-MM-DD。')
        return 2

    if not args.allow_live and not args.replay:
        print('[NO_FLAG] 未设 --allow-live，本次**未跑**真模型（fail-closed，不静默跳过）。')
        print('  复跑：python tool/run_golden_diagnosis.py --allow-live')
        return 2

    budget_cny = None
    balance_start = None
    system_prompt = ''
    env: dict = {}
    if args.replay:
        print('REPLAY：复用 outputs/golden/answers/ 的历史作答重新计分（不调模型、零花费）')
    else:
        env = load_env()
        ensure_proxy()

        budget_cny = args.budget_cny
        if budget_cny is not None:
            if budget_cny <= 0:
                raise AbortRun('QUOTA_FAIL', f'--budget-cny={budget_cny} 必须为正数')
            balance_start = fetch_balance_cny(env)
            if balance_start is None:
                raise AbortRun('QUOTA_FAIL', '读不到账户余额，额度上限闸无法生效（fail-closed）')
            print(f'额度上限 {budget_cny:.2f} CNY；起始余额 {balance_start:.2f} CNY')

        # 导出产品 system prompt（复用真源，脚本不代写判据）
        system_prompt = dump_system_prompt()

    ANSWER_DIR.mkdir(parents=True, exist_ok=True)

    lines_before = usage_log_lines()
    calls = 0
    per_item: list[dict] = []

    for item in items:
        body = (golden_path.parent / item['text_path']).read_text(encoding='utf-8')
        if args.replay:
            ans_path = ANSWER_DIR / f"{item['id']}.json"
            if not ans_path.exists():
                raise AbortRun('QUOTA_FAIL', f'replay 缺历史作答: {ans_path}')
            saved = json.loads(ans_path.read_text(encoding='utf-8'))
            content = saved.get('raw_content') or ''
            parsed = parse_answer(content)
        else:
            if calls >= args.max_calls:
                raise AbortRun('QUOTA_FAIL', f'调用达上限 {args.max_calls}，停止（不许自行续发）')
            if budget_cny is not None:
                cur = fetch_balance_cny(env)
                if cur is None:
                    raise AbortRun('QUOTA_FAIL', '余额读数失败，额度上限闸失效，停止（fail-closed）')
                spent = balance_start - cur
                if spent >= budget_cny:
                    raise AbortRun(
                        'BUDGET_EXCEEDED',
                        f'已花费 {spent:.2f} CNY ≥ 额度上限 {budget_cny:.2f} CNY，停止（不许自行续发）')
            messages = build_messages(system_prompt, body)
            calls += 1
            try:
                content = call_model(env, messages, args.max_tokens)
                parsed = parse_answer(content)
                status = 'ok'
                error = None
            except AbortRun:
                raise
            except Exception as e:  # 单条失败记入作答，不拖垮整轮
                content = ''
                parsed = {'syndrome_ids': [], 'primary': None, 'evidence': [],
                          'parse_ok': False, 'note': f'调用异常: {e}'}
                status = 'error'
                error = str(e)

            answer = {
                'id': item['id'],
                'request': {'model': env['model'], 'messages': messages},
                'raw_content': content,
                'parsed': parsed,
                'status': status,
                'error': error,
            }
            (ANSWER_DIR / f"{item['id']}.json").write_text(
                json.dumps(answer, ensure_ascii=False, indent=2), encoding='utf-8')

        # ── 逐条比对 ──
        kind = item.get('kind', 'defect')
        non_defect = kind in validate_golden.NON_DEFECT_KINDS
        label_ids = sorted(item['syndrome_ids'])
        model_ids = sorted(parsed['syndrome_ids'])
        set_match = label_ids == model_ids
        label_primary = item.get('primary_syndrome_id')
        primary_match = label_primary == parsed['primary']
        if non_defect:
            evidence_hit = None  # 阴性样本无锚点，证据率不可算
            ev_note = f'kind={kind} 期望不贴症候，证据不可算'
        else:
            ev_label = normalize(item['evidence'])
            ev_body = normalize(body)
            ev_model = normalize(' '.join(parsed['evidence']))
            ev_in_body = ev_label in ev_body
            if not parsed['evidence']:
                evidence_hit = None  # 不可算，剔出分母
                ev_note = '模型作答无证据字段，证据率不可算'
            else:
                evidence_hit = ev_in_body and (ev_label in ev_model)
                ev_note = 'ok' if evidence_hit else 'evidence 未在模型证据中命中'

        per_item.append({
            'id': item['id'],
            'kind': kind,
            'labeler': item['labeler'],
            'label_ids': label_ids,
            'label_primary': label_primary,
            'model_ids': model_ids,
            'model_primary': parsed['primary'],
            'set_match': set_match,
            'primary_match': primary_match,
            'evidence_hit': evidence_hit,
            'evidence_note': ev_note,
            'parse_ok': parsed['parse_ok'],
        })

    lines_after = usage_log_lines()
    calls_delta = lines_after - lines_before
    balance_end = fetch_balance_cny(env) if budget_cny is not None else None

    # ── 判据分母：只计终审态 labeler（白名单）──
    scoreable = select_scoreable(per_item)
    excluded = excluded_breakdown(per_item)

    def _rates(rows: list[dict]) -> dict:
        if not rows:
            return {'n': 0, 'set': None, 'primary': None, 'evidence': None,
                    'evidence_na': 0}
        set_hits = sum(x['set_match'] for x in rows)
        prim_hits = sum(x['primary_match'] for x in rows)
        ev_rows = [x for x in rows if x['evidence_hit'] is not None]
        ev_hits = sum(x['evidence_hit'] for x in ev_rows)
        return {
            'n': len(rows),
            'set': round(set_hits / len(rows), 4),
            'primary': round(prim_hits / len(rows), 4),
            'evidence': round(ev_hits / len(ev_rows), 4) if ev_rows else None,
            'evidence_na': len(rows) - len(ev_rows),
        }

    score_rates = _rates(scoreable)
    ref_rates = _rates(per_item)
    fp = false_positive_summary(per_item)

    summary = {
        'n': len(per_item),
        'mode': 'replay' if args.replay else 'live',
        'scoreable_count': len(scoreable),
        'thresholds': {
            'set_match': SET_MATCH_THRESHOLD,
            'primary_match': PRIMARY_MATCH_THRESHOLD,
            'evidence_hit': EVIDENCE_HIT_THRESHOLD,
        },
        'scoreable': score_rates,
        'reference': ref_rates,
        'false_positive': fp,
        'excluded_by_labeler': excluded,
        'budget': {
            'budget_cny': budget_cny,
            'balance_start': balance_start,
            'balance_end': balance_end,
        },
        'calls': {
            'planned': len(per_item),
            'actual': calls,
            'usage_log_lines_before': lines_before,
            'usage_log_lines_after': lines_after,
            'usage_log_delta': calls_delta,
        },
        'per_item': per_item,
    }
    (ROOT / 'outputs' / 'golden' / 'run_summary.json').write_text(
        json.dumps(summary, ensure_ascii=False, indent=2), encoding='utf-8')

    # ── 输出 ──
    print(f"n 条 = {summary['n']}")
    print(f"本次调用 = {calls} 发（usage 账 {lines_before} → {lines_after}，增量 {calls_delta}）")

    print('\n── 判据口径（分母 = 终审态条目；AI 候选 / 未终审一律不计分）──')
    if excluded:
        print('  被剔出分母的 labeler：' + '、'.join(f'{k}×{v}' for k, v in sorted(excluded.items())))
    if score_rates['n'] == 0:
        print(f"可计分 0 条 < {SCOREABLE_MIN}，判据不生效。")
        print('  （U2 未解：金标须舰长终审；未终审条目标 ai-unverified，不进一致率分母。）')
    else:
        print(f"症候集合一致率 = {score_rates['set']}（阈值 ≥{SET_MATCH_THRESHOLD}）")
        print(f"主症候一致率   = {score_rates['primary']}（阈值 ≥{PRIMARY_MATCH_THRESHOLD}）")
        print(f"证据命中率     = {score_rates['evidence']}（阈值 ≥{EVIDENCE_HIT_THRESHOLD}，"
              f"不可算 {score_rates['evidence_na']} 条）")

    print('── 参考口径 · 不计分 · 不算通过 ──')
    print(f"症候集合一致率(参考) = {ref_rates['set']}")
    print(f"主症候一致率(参考)   = {ref_rates['primary']}")
    print(f"证据命中率(参考)     = {ref_rates['evidence']}（不可算 {ref_rates['evidence_na']} 条）")

    print('\n── 误报口径（分母 = 终审的阴性样本；未终审不计；不参与 rc 判定）──')
    for kind in validate_golden.NON_DEFECT_KINDS:
        row = fp[kind]
        if row['total'] == 0:
            print(f'  {kind}: 无终审样本 → 不可算')
        else:
            print(f"  {kind}: 被贴 ≥1 个症候 {row['flagged']}/{row['total']} = {row['rate']}")
    if budget_cny is not None:
        end_txt = f'{balance_end:.2f}' if balance_end is not None else 'N/A'
        spent_txt = (f'（花费 {balance_start - balance_end:.2f}）'
                     if balance_end is not None else '')
        print(f'\n额度：上限 {budget_cny:.2f} CNY；余额 {balance_start:.2f} → '
              f'{end_txt}{spent_txt}')

    # ── rc 判定 ──
    if score_rates['n'] == 0:
        print('\n[RESULT] SCOREABLE_ZERO：判据口径未生效，本次回归**不能**记作「金标通过」。')
        return 2

    below = []
    if score_rates['set'] < SET_MATCH_THRESHOLD:
        below.append(f"集合一致率 {score_rates['set']} < {SET_MATCH_THRESHOLD}")
    if score_rates['primary'] < PRIMARY_MATCH_THRESHOLD:
        below.append(f"主症候一致率 {score_rates['primary']} < {PRIMARY_MATCH_THRESHOLD}")
    if score_rates['evidence'] is not None and score_rates['evidence'] < EVIDENCE_HIT_THRESHOLD:
        below.append(f"证据命中率 {score_rates['evidence']} < {EVIDENCE_HIT_THRESHOLD}")
    if below:
        print('\n[RESULT] BELOW_THRESHOLD：' + '；'.join(below))
        return 1
    print('\n[RESULT] PASS：判据口径三个率均达阈值。')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except AbortRun as e:
        print(f'\n[RESULT] {e.code}：{e.message}')
        sys.exit(e.rc)
