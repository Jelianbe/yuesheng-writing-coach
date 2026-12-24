# `_fwd_llm.py` 真模型透传代理 + 响应侧失败注入

## 1. 用途

OpenAI 兼容的本地透传代理：把 App 发出的 `/chat/completions` 请求转发到上游
（`api.deepseek.com`），同时做两本正式账；带注入参数时，可对命中的请求回合成
非法 / 畸形响应，用于在不花真钱的前提下验证 App 的失败分支。

- **版本化真源**：`scripts/tools/_fwd_llm.py`（本文件所在目录的上级真源，入版本库）。
- **真机运行副本**：`outputs/_fwd_llm.py`（被 `.gitignore` 忽略，只作运行副本；本批不改它）。
- 匹配头唯一真源：`tool/inject_match_headers.json`；Python 检查器
  `scripts/check_inject_match.py` 与 Dart 测试 `test/tool/inject_match_headers_test.dart`
  都读这一份 JSON，不在各自代码里另抄头清单。

## 2. 三本账口径（硬口径，注入轮绝不多行）

| 账 | 文件（相对脚本所在目录） | 记什么 | 注入轮是否写 |
| --- | --- | --- | --- |
| ① usage 账 | `llm_usage.jsonl` | token（prompt / completion）、finish_reason、max_tokens、thinking、入参字符数、耗时；错误轮记 kind=error / status / detail | **不写** |
| ② 消息装配账 | `llm_msgs.jsonl` | 逐 message：role / 字符数 / 压缩后字符数 / 前 30 字 / 是否命中章正文指纹（MID/HEAD/TAIL）；汇总 total_chars | **不写** |
| ③ 注入账 | `llm_inject.jsonl` | 注入事件：match、mode、是否先打上游、stream、n_msg、model、chars_in、末条 user 前 30 字；**不落正文、不落 key** | 只写这本 |

纪律：密钥只从仓库外 `C:\Users\NewName\.yuesheng\llm_env.json` 读，不打印、不入日志；
任何账里正文只记前 30 字与命中标记。

## 3. 完整参数清单（与脚本 `_parse_argv` 逐条对齐）

端口为**首位置参数**；其余为 `--flag` 或 `--key value`；未识别参数直接忽略。

| 参数 | 形式 | 取值域 | 默认值 | 语义 |
| --- | --- | --- | --- | --- |
| 端口 | 首位置参数（整数） | 1–65535 整数 | `8899` | 本地监听端口；首参数不是数字时按 flag 忽略，端口回落默认值。 |
| `--inject-mode` | `--inject-mode <值>` | `off` / `plain_text` / `empty_choices` / `invalid_json` / `truncate_stream` / `sse_empty` / `sse_bad_json` | `off` | 注入失败形态；取值不在集合内直接 `SystemExit('bad --inject-mode: …')`。 |
| `--inject-match` | `--inject-match <值>` | `observation` / `nonstream` / `stream` / `all` | `observation` | 命中面；取值不在集合内直接 `SystemExit('bad --inject-match: …')`。 |
| `--inject-once` | 纯 flag（无值） | — | 关 | 只对命中的**第一发**注入；等价于 `--inject-limit 1`；之后命中的请求正常透传（重试那发走真模型）。 |
| `--inject-limit N` | `--inject-limit <整数>` | 非负整数 | `0`（不限） | 最多注入 N 发；与 `--inject-once` 二选一。解析顺序上 `--inject-limit` 后解析，若同写会覆盖 `--inject-once` 置的 1。 |
| `--inject-forward` | 纯 flag（无值） | — | 关（False） | 命中注入时仍先打上游，再把响应替换成非法体；默认关闭：不打上游，直接回合成 200 非法响应，零计费。仅 `truncate_stream` 形态用到（先中继首块即断流）。 |

### 注入形态与 App 分支对照（已核源码；实测落点以设备取证为准）

四种形状（T-20261224-12），每种形态对应一个注入 mode：

| 形状 | mode | 响应体（字节级） | 期望落点 | 实测落点（AVD `4faa9cf6`，2026-12-24） | 依据 / 备注 |
| --- | --- | --- | --- | --- | --- |
| ① SSE 帧但内容为空 | `sse_empty` | 200 SSE；`data: {"choices":[{"index":0,"delta":{"content":""}}],"model":…}` 后紧跟 `data: [DONE]` | `empty_stream` | **`empty_stream`**（diagnosis_failure path=send；失败卡 reason=empty_stream；logcat chunk=0、收到 `[DONE]`、combinedContent 为空触发 onError） | reader 解析空帧不投递 token，`[DONE]` 干净结束 ⇒ 零 emitted、done=true；fullContent 空 ⇒ empty_stream 出口（`diagnosis_flow_handler.dart:1258`）。 |
| ② SSE 中途截断 | `truncate_stream` | 200 SSE；发一个**非空**内容 delta 帧（35 字半截正文）后断连，**不发** `[DONE]` | 源码推定 parse_failed 类失败 | **产品侧未判为失败**：chunk=1、fullContent=35、无诊断块 ⇒ 半截正文作为普通 assistant 消息落库，**无失败卡、无 diagnosis_failure 留痕** | emitted=true 但无 `[YS_DIAGNOSIS]` 块 ⇒ parser `_parseNoMarker` 返回 `rejectReason=null`（`diagnosis_parser.dart:234-242`）；本卡设备实测未见失败出口。`--inject-forward` 时先中继上游首块即断流。 |
| ③ 非 SSE 合法 JSON（对照态） | `plain_text` | 合法 envelope + 无 `[YS_EDITOR]` 块纯文本「本轮未返回结构化剧情观察。」 | 观察链 `no_marker`；诊断流 reader 0 chunk ⇒ `empty_stream` | 本卡未在设备复验（归 `-11` 收口） | 不进 SSE 解码器（reader 只认 `data:` 行，`llm_client.dart:887`）。观察链解析无标记 → `observationUnavailable`（issue=no_marker，stage=parse）。 |
| ③ 非 SSE 合法 JSON（对照态） | `empty_choices` | envelope 内 `choices: []`，usage 全 0 | 同上：观察链 `no_marker`；诊断流 `empty_stream` | 本卡未在设备复验（归 `-11` 收口） | 同上。 |
| ③ 非 SSE 坏 JSON（对照态） | `invalid_json` | 非流式非法 JSON：`{"choices": [broken, "not-a-json"` | 观察链 `unexpected_error`；诊断发送链才归 `llm_call_failed` | 本卡未在设备复验（归 `-11` 收口） | 观察链 `editor_service` 非流式 `jsonDecode` 抛 `FormatException` ⇒ 非 DioException catch ⇒ reason=`unexpected_error`、stage=api（`editor_service.dart:97-109`）；`llm_call_failed` 仅诊断发送链 Exception 兜底口径（`diagnosis_failure_reason.dart:125`）。 |
| ④ 带 `data:` 前缀的坏 JSON | `sse_bad_json` | 200 SSE；`data: {"choices": [broken, "not-a-json"` 后断连，无 `[DONE]` | 实测预计 `empty_stream` | **`empty_stream`**（与 ① 归并；diagnosis_failure path=send；失败卡 reason=empty_stream；logcat chunk=0、fullContent=0、combinedContent 为空 onError） | 坏帧真进解码器后，`_handleSseData` catch **静默忽略**（`llm_client.dart:1059-1061`），不向上抛 ⇒ 与空流产品侧不可区分；该 distinction 产品侧未做，夹具不凑分型。 |

> 期望落点是源码阅读推定；AC1 以设备取证的「回包原文 + logcat 出口 + 落库 reason」三者一致为准。若两种态实测落到同一个 reason，如实写明并回报产品侧归并，不在夹具侧凑分型。

**本卡实测互异结论**：诊断流（stream）下 ① `sse_empty` 与 ④ `sse_bad_json` 同落 `empty_stream`（产品侧归并，坐标见上）；② `truncate_stream` 不产生失败留痕；③ 三态设备复验归 `-11`。当前设备面上**只有** `empty_stream` 一个失败出口可见，`parse_failed` / `llm_call_failed` / `timeout` 仍到不了诊断链 UI。

## 4. 匹配判据：怎么只打中观察请求

`--inject-match observation` 时，逐 message 判定：

1. `role == 'system'` 且内容 **前缀**等于 observation 的 system 头；或
2. 任意 message 内容 **前缀**等于 observation 的 user 前缀。

命中其一即返回 True；诊断主请求、复核助手、教学决策三类**必须不命中**。

### 四类头对照表（字面量已从 `lib/` 源码核出）

| role | kind | literal | 命中 / 不命中 | 登记源文件 | 源常量 |
| --- | --- | --- | --- | --- | --- |
| observation | system_prefix | `# SKILL: 编辑观察` | **命中** | `lib/services/agent_skills.dart` | `kEditorObservationSkillContent` |
| observation | user_prefix | `请对以下小说文本做编辑观察` | **命中** | `lib/services/editor_service.dart` | `_buildEditorMessages` 内 `userPrompt` |
| diagnosis | system_prefix | `# SKILL: 铁三角（核心子集）` | **不命中** | `lib/services/skills_l1_core_p2.dart` | `_coreIronTriangle.content` |
| review | system_prefix | `你是网文编辑的复核助手` | **不命中** | `lib/services/cross_piece_review.dart` | `kCrossPieceReviewSystem` |
| teaching_decision | system_prefix | `# SKILL: 教学决策` | **不命中** | `lib/services/agent_skills.dart` | `kTeacherSkillContent` |

其余 match 口径：

- `all`：所有请求都命中。
- `stream`：`req.stream == true` 命中。
- `nonstream`：`req.stream` 非真命中。

## 5. 典型命令示例

### 5.1 纯透传（不注入，行为与历史版本一致）

```powershell
python scripts/tools/_fwd_llm.py 8899
```

不带任何 `--inject-*` 参数：`mode=off`，所有请求正常透传并写两本正式账。

### 5.2 只注入观察链路（第一发失败，重试走真模型）

```powershell
python scripts/tools/_fwd_llm.py 8899 `
    --inject-mode plain_text `
    --inject-match observation `
    --inject-once
```

### 5.3 注入观察链路、限发 N 发、先打上游再替换

```powershell
python scripts/tools/_fwd_llm.py 8899 `
    --inject-mode empty_choices `
    --inject-match observation `
    --inject-limit 3 `
    --inject-forward
```

### 5.4 兜底：非流式全部 / 流式全部（联排备用）

```powershell
# 所有非流式请求回非法 JSON
python scripts/tools/_fwd_llm.py 8899 --inject-mode invalid_json --inject-match nonstream

# 所有流式请求中途断流
python scripts/tools/_fwd_llm.py 8899 --inject-mode truncate_stream --inject-match stream
```

### 5.5 SSE 三态（诊断主链分型取证用）

```powershell
# ① SSE 空帧 + [DONE]（期望 empty_stream）
python scripts/tools/_fwd_llm.py 8899 --inject-mode sse_empty --inject-match stream --inject-once

# ② SSE 有内容帧、无 [DONE] 断连（期望 parse_failed）
python scripts/tools/_fwd_llm.py 8899 --inject-mode truncate_stream --inject-match stream --inject-once

# ④ 带 data: 前缀的坏 JSON 帧（实测预计归并 empty_stream）
python scripts/tools/_fwd_llm.py 8899 --inject-mode sse_bad_json --inject-match stream --inject-once
```

## 6. 判据与复跑步骤

### 6.1 确认注入只打观察请求

1. 起代理（5.2 命令），控制台应打印
   `[fwd] INJECT enabled: mode=plain_text match=observation limit=1 forward=False`。
2. 在 App 里触发一次**编辑观察**请求：
   - 预期：代理回纯文本无标记响应；`llm_inject.jsonl` 增 1 条，`match=observation`。
3. 再分别触发**主诊断（铁三角）**、**跨片复核**、**教学决策**请求：
   - 预期：均正常透传；`llm_inject.jsonl` 不增条。
4. 对照第 4 节表头：任何一类被误打，先查 `tool/inject_match_headers.json` 是否被改，
   再跑护栏（见 6.3）。

### 6.2 确认没污染 usage / 装配账

1. 跑一轮含注入 + 正常透传的混合请求。
2. 打开 `llm_usage.jsonl` 与 `llm_msgs.jsonl`：被注入那一轮**不得**出现记录；
   正常透传轮次照常入账。
3. 打开 `llm_inject.jsonl`：每条只含 `seq / ts / match / mode / forwards_upstream /
   stream / model / n_msg / chars_in / user_head30`；无请求正文、无 API key。

### 6.3 护栏复跑

```powershell
# Python 独立检查器（仓根下）
python scripts/check_inject_match.py

# Dart 测试（与门禁同一条腿；新测试会被门禁 2 的全量 flutter test 自动覆盖）
flutter test test/tool/inject_match_headers_test.dart
```

- 检查器退出码：`0` 通过；`1` 有漂移（逐条打印期望 vs 实际）；`2` 环境不可判定（真源 / 代理缺失）。
- 提示词被改字、JSON 被删条目、代理改成硬编码，都会让上述任一腿变红。

## 7. 换机后怎么起

1. 拉取本仓，确认 `tool/inject_match_headers.json`、`scripts/tools/_fwd_llm.py`、
   `scripts/check_inject_match.py`、`test/tool/inject_match_headers_test.dart` 都在版本库内。
2. 准备仓库外密钥文件 `C:\Users\NewName\.yuesheng\llm_env.json`，至少含 `api_key` 字段；
   该文件不入库、不打印。
3. （可选，仅指纹核对用）章正文只读快照放到 `<脚本目录>/devdb/_r2.db`；缺失时代码会
   打印 `[fwd] fingerprint disabled: …` 并跳过指纹，不影响透传与注入。
4. 起代理：`python scripts/tools/_fwd_llm.py <端口> [注入参数]`；App 侧 baseUrl 指向
   `http://127.0.0.1:<端口>/v1`（或对应配置位）。
5. 起完先按 6.1 / 6.2 各跑一遍，确认命中面与记账口径符合预期。

> 回落口径：版本化脚本优先从仓内 `tool/inject_match_headers.json` 读匹配头；
> JSON 缺失 / 解析失败 / 字段不全时，回落到与历史版本逐字一致的内置默认值，
> 回落路径的匹配行为与历史版本不分叉。
