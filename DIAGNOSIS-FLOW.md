# 诊断流说明（Diagnosis Flow）

> **本文件是什么**：一份面向「想理解或评审本项目诊断机制」的读者（含外部 AI）的**机制说明书** ——
> 一章正文从进入诊断，到被判别、落库、生成教学建议、再到影响下一轮，**每一步在哪、判什么、判不了怎么退**。
>
> **它不是什么**：**不是规格**，不是决策记录。与源码或 `yuesheng-flutter/docs/ADR-*.md` 冲突时，**一律以源码与 ADR 为准**。
>
> **不含会随版本漂移的数字**：凡阈值，本文只写**常量名**，不写值 —— 值请到常量所在文件读
> （`CONTRIBUTING.md` §3.3「不复述数字」）。
>
> **它不展开的部分**：产品为什么这样定（见 `PRODUCT.md` / `PROJECT-BRIEF.md`）、
> 症候知识库正文与教学语料（不进本文，也不进公开仓外的讨论）。

---

## 0. 总览：文章进入之后发生了什么

```mermaid
flowchart TD
  A["入口：写作页面板 / 对话页 / 范围诊断"] --> B["前置：字数 · 会话 · Key · 存盘"]
  B --> C{"长度路由<br/>正文长度 vs kDiagnosisChunkThreshold"}
  C -- "不超阈值（单次链）" --> D["ChatService.sendMessage<br/>+ 诊断协议注入"]
  C -- "超阈值（分块链）" --> E["切块 → 逐块分析 → 合并"]
  C -- "范围诊断（强制分块）" --> E
  D --> F["回复文本中的 [YS_DIAGNOSIS] JSON 块"]
  E --> F
  F --> G{"parseDiagnosis<br/>解析 + schema"}
  G -- "拒绝" --> H["降级：无诊断 · 记原因码"]
  G -- "通过" --> I["自然语言守卫 V-01..V-04"]
  I --> J["落库：诊断行 confirmed / pending / replaced"]
  J --> K{"Teacher 门控"}
  K -- "不过" --> L["无教学子轮（诊断照常出卡）"]
  K -- "通过" --> M["Teacher LLM → 校验 → 建议卡落库闸 → 出卡"]
  J --> N["下一轮：注入 · 心流窗 · 活跃症候"]
  M --> N
```

一句话版本：**模型负责「提出判词」，本地负责「收不收、怎么记、教不教、什么时候教」**。
两者的边界是这份文档最重要的信息，也是评审时最该盯的地方。

---

## 1. 三条入口与前置

| 入口 | 触发 | 入口位置 | 说明 |
|:--|:--|:--|:--|
| **写作页面板** | 点「诊断本章」或划词选段 | `lib/features/writing/writing_coach_panel_teaching.dart` | 整章走 `diagnoseChapter()`；选区走「请诊断选中文本」 |
| **对话页** | 自动诊断 / 对话里请求诊断 | `lib/features/chat/chat_diagnosis_controller.dart` | 短文交给 `ChatService.sendMessage`（带 `chapterFullText`） |
| **范围诊断** | 对话中 `@书名 诊断` 一类指令 | `lib/services/range_diagnosis_launcher.dart` → `range_diagnosis_runner.dart` | 逐章循环单章诊断；**强制分块**（`forceChunked: true`），支持中断续跑（只补没跑的章） |

**入口前置**（写作面板为例，`writing_coach_panel_teaching.dart`）：

1. **再入守卫**：`isDiagnosing` 置位前即挡，连点不会并发双发。
2. **字数门槛**：整章 / 选段各有一个常量（`UILimits.diagnosisWordThreshold` / `UILimits.diagnosisSelectionWordThreshold`，`lib/config/shared_constants.dart`）。
3. **可用性**：无可用模型配置（无 Key 且无平台通道）只提示、不发起请求。
4. **会话懒创建**：诊断是「会产生内容」的入口，此时才创建或取回会话（`ADR-C81`）。
5. **整章专有**：先把编辑器内容落库（避免诊断旧版本）、写 `chapters.last_diagnosed_at`、教学阶段尝试迁往 `P1_WORLD`（只有 `validatePhaseTransition` 允许才写）。

> **关键点**：诊断链发送时携带的阶段是 `TeachingPhase.p1World`（整章诊断还会尝试把会话阶段迁往 P1，受状态机 `validatePhaseTransition` 校验）。
> **教学轮**（带 Teacher 子轮的那种，见 §8）仍是诊断轮，只是多一层教学。**不会因为一次诊断把已到后期的学员拉回 P1**。

---

## 2. 进模型之前：送什么料

诊断请求不是「正文原样丢给模型」。进入请求的确定性物料有这些（装配点：`chapter_diagnosis_service.dart` 与 `writing_coach_panel_diagnosis_runner.dart`）：

| 物料 | 来源 | 失败时 |
|:--|:--|:--|
| 正文（整章 / 选段） | 编辑器或章节表 | 入口已挡 |
| 章节标题 | 章节表 | 空串 |
| **症候历史**（跨轮次趋势） | `SyndromeTracker.loadSyndromeTrends` → `formatSyndromeHistory` | 空串，不阻断 |
| **结构画像** | `buildStoryStructureProfileText`（覆盖度不足 / 事件表空 / 异常） | 空串，不阻断 |
| **禁用症候**（诊断偏好） | `DiagnosisPrefs.effectiveDisabledIds` | 空集 |
| **章节位次**（第几章 / 共几章） | `resolveChapterPosition` → `positionBandOrNull` | `null` ⇒ 判据退回默认 |
| **活跃症候** | `DiagnosisRepository.listActiveProblems` | 空集（降级跳过） |
| **温度档** | `mergeTemperatureFor(...)` | `null` ⇒ 请求体不变 |
| **验证层 / 发现层**（旁路） | `productionVerificationGate()` | 未配置 ⇒ 零出站 |

设计上有一条贯穿所有行的原则：**任何一项物料取不到都降级为「没有」，不阻断主诊断** —— 诊断的可用性优先于上下文完整度。

---

## 3. 长度路由：分块链 vs 单次链

**路由判据**（`progressive_diagnosis.dart: runProgressiveDiagnosis`）：

- 正文长度 **≤ `kDiagnosisChunkThreshold`** ⇒ 返回 `null` ⇒ 调用方走「单次链」（一次带诊断协议的普通发送）。
- 正文长度 **> 该阈值** ⇒ 分块链。
- **范围诊断**传 `forceChunked: true` ⇒ 绕过短路，短文也走分块链（即单块一块）。

### 分块链的四步

1. **切块** `splitContent`：按段落边界切，块间有重叠（`kDiagnosisChunkOverlap`），块大小上限 `kDiagnosisChunkSize`；
   末块过短时与前块合并（`kDiagnosisMinLastChunk`）。
2. **逐块分析** `analyzeChunk`：每块一次**非流式**调用，产出结构化「笔记」（不是最终判词）。
   空回复会按 `LlmConfig.chunkAnalysisFallback*` 参数**再试一次**；仍为空记失败原因。
3. **合并前闸** `guardChunks`（`progressive_diagnosis_guard.dart`）：
   - 所有分块都失败 ⇒ 抛 `ProgressiveDiagnosisFailed(kind: all_chunks_failed)` —— **不会去合并空笔记**；
   - 一条笔记都没有且正文过短（`kTooShortForVerdictChars`）⇒ 抛 `too_short`；
   - 都不命中才放行合并（长章零笔记仍合并，不误伤真正干净的章）。
4. **合并** `_runMergePhase`：
   - **预算预检**（`token_budget_guard.dart`）：估算超上限时按既定降级序逐步裁剪，**穷尽仍超 ⇒ 抛 `ProgressiveMergeOverBudget`，不发送**；
   - 合并阶段是**流式**调用，输出给用户看的完整回复文本（含 `[YS_DIAGNOSIS]` 块）；
   - 温度档（`mergeTemperature`）**只作用于这一段**，单块分析与教学链不受影响。

**取消**：用户主动中止抛 `ProgressiveDiagnosisCancelled`，与「未触发分块（null）」是两回事 —— 后者会错走单次链再发一次请求。

**分块结果怎么落地**：`ProgressiveResult{fullContent, chunkCount, failedChunks, chunkCoverage, breakdown}`，
交给 `commitDiagnosisFromContent`（长文落地入口），与单次链共用同一套解析/校验/落库实现。

---

## 4. 模型输出协议：`[YS_DIAGNOSIS]` 块

单次链与分块链的最终回复里都要求带一个 **`[YS_DIAGNOSIS]…[/YS_DIAGNOSIS]`** 标记块，块内是 JSON。
字段契约的声明真源是 `lib/services/diagnosis_protocol_spec.dart`（`DiagnosisFields`），
键名与样例由差分测试锚定，**不在文档里另抄一份**。

顶层字段（按声明顺序）：

| 字段 | 含义 |
|:--|:--|
| `syndromes` | 本轮认定的症候数组（症候对象见下） |
| `excluded` | 考虑过但**排除**的症候及理由（给排除面留痕） |
| `suggested_actions` | 建议动作列表 |
| `confidence` | 协议仍要求的一个 0–1 数值；**展示与排序不用它** —— 系统改用本地计算的「证据把握度」（`evidence_confidence.dart`），模型自报值不再作为判据 |
| `root_cause_analysis` | 根因分析文本 |
| `next_focus` | 下一轮焦点 |
| `teaching_plan` | `current_teaching_focus_id` / `focus_reason` / `next_step` |
| `current_goals` | 本章可勾选练习项 |
| `feedback_summary` | 反馈摘要 |
| `suggested_phase` | 建议教学阶段（白名单 `kValidPhases`） |
| `blocking_layer` | 认知层卡点：`cognitive` / `text` / `structure` / `character` / `plot` / `none` |
| `overall` | 总评：`verdict` / `reasons` / `keep` / `priority` / `coverage` |

症候对象：`syndrome_id`（格式受注册表约束）、`name`、`severity`（`L1`/`L2`/`L3`，白名单真源 `kValidSeverities`）、
`evidence`（原文片段数组）、`explanation`、可选 `reader_impact` / `intervention_value` /
`form_fact_count` / `form_structure`（后两者仅量形式症候）。

> **两点容易误解的地方**：
> - `syndrome_id` 的格式错误**只观测、不整块拒**（`syndrome_id_format` 观测码）；但 `severity` 越界会**整块拒**。
> - `name` 非字符串**不整块拒**，改为按 `syndrome_id` 从注册表回填真名 —— 一次畸形输出不该丢掉整张卡。

---

## 5. 解析与拒收：模型说了不算

`parseDiagnosis(rawText)`（`diagnosis_parser.dart`）是**纯函数**：不抛、不写库，只把结果与原因交给上层。

- **找不到开始标记** ⇒ `diagnosis = null`，原文照常显示；兼容模型爱用的 ```` ```diagnosis ```` 包裹。
- **有开始无结束 / JSON 不合法 / 结构不符 / 枚举越界** ⇒ 按**拒绝原因码**降级（`kDiagnosisRejectReasons`，每个码都有可触发测试，见 `diagnosis_reject_reason_test.dart`）。
- **不该拒但值得记一笔的** ⇒ 走**非阻断观测码**（`kDiagnosisParseNotes`：如阶段白名单未命中、`blocking_layer` 越界、`name` 非字符串……），整块照常通过。
- 解析之后还有一层 **schema 校验**（`diagnosis_block_schema_validate.dart`），与单次链、长文链**同一实现**（此前两份拷贝已合并）。

**设计取舍**：**「静默」比「失败」更危险** —— 模型以为有反馈回路、实际每轮都被丢，学员会一直填下去。
所以每个降级点都要有一个**登记过的原因码或观测码**，不允许出现无名的静默丢弃。

---

## 6. 自然语言守卫：对模型「怎么说」的本地裁判

诊断文本面向学员，受最高条款约束（**不替用户写句子、不替用户做决定**）。四条本地守卫（`diagnosis_validator.dart`）：

| 守卫 | 查什么 | 命中后 |
|:--|:--|:--|
| **V-01 代写段** | 一段是否有「成文叙事」的组合特征（长段 + 叙事特征多项 + 无教练元话语 + 无对学员称呼 + 无指导语） | **只记录、不改写**（原样透传，记观测） |
| **V-02 判决句** | 句首裸指令，或「全局量词 × 全局贬判」同句共现 | **只记录、不改写** |
| **V-03 编号泄漏** | 文本里出现裸症候 / 动作 / 技法编号 | **真拦截**：回填为名称 |
| **V-04 糖水词** | sensei 档禁用词 | **真拦截** |

**为什么要分成「记」和「拦」**：判断「这段话是不是在替学员写」本质模糊，**改写**会连有效点评一起抹掉；
只有**确定性违规**（编号泄漏、档位禁词）才拦。这是「宁漏勿伤」的取舍，不是遗漏。

---

## 7. 落库语义：一行诊断的三种状态

真源：`lib/data/repositories/diagnosis_repository.dart: commitDiagnosis`。

| 状态 | 什么时候写 | 算不算「当前有效行」 |
|:--|:--|:--|
| `confirmed` | 正式诊断轮 | ✅ 且是**跨轮次症候计数**的唯一来源 |
| `pending` | **教学轮**（本轮带 Teacher 结论） | ✅ 直到被裁决；**不计入**跨轮次 confirmed 计数 |
| `replaced` | 被同章新 confirmed 覆盖，或被后续正式诊断否决 | ❌ 只留在历史面与效果追踪读 |

**同章重跑 = 标旧不删**：新 confirmed 落库时，同 `session + chapter_hash` 的旧 confirmed 标 `replaced`（**不 DELETE**）。
`chapter_hash` 取正文短哈希 ⇒ **改一个字就换哈希**，旧行不再被替换 —— 这就是「改稿后有没有好转」能追的历史。
`chapter_hash` 为 `null` 的旧库兼容路径**不标任何旧行**（不能把 null 当相等去误伤别章）。

**pending 生命周期**（`resolvePendingLifecycle`，同 session）：
新的 confirmed 落库后，旧 pending 行两选一 ——
其症候集合 ⊆ 新 confirmed 症候集合 ⇒ **升 `confirmed`**（被正式诊断验证）；否则 ⇒ **置 `replaced`**。
教学轮不触发升级，pending 之间互不升级。

**同一事务里的另外三件副作用**：UPSERT `active_problems`、重算 `sessions` 诊断摘要、
写 `chapters.last_diagnosed_at`（仅章节引用）。`excluded` 落独立 JSON 列，**不进活跃症候**。

> **口径提醒**：升级阀与症候计数只聚合 **`confirmed` 行**，且因同章 replace，
> 实际口径是**「每章一次」而不是「每跑一次」**；`pending` 行不参与这个计数。

---

## 8. 教学子轮（Teacher）：教不教、怎么教

诊断是「找问题」，**教不教**由本地门控决定，**怎么教**由一次独立的 Teacher 模型调用产出，再由本地校验。

### 8.1 触发门控（四条同时成立才调）

1. `TeacherGate.enabled`（总开关，`shared_constants.dart`）。
2. `teacherGatePasses(diagnosis)`（`blocking_layer_gate.dart`）＝
   `blocking_layer == cognitive` **或** `shouldTriggerTeacherForDiagnosis(syndromes)`；
   后者 = 存在 `L2`/`L3` 症候 **或** 症候数 ≥ `TeacherGate.diagnosisSyndromeCountThreshold`（`chat_gates.dart`）。
3. `!diagnosisOnly` —— 用户消息含「只诊断 / 不要建议 / 先别改」一类**边界声明**（`kDiagnosisOnlyKeywords`）则跳过 teacher 与建议落库。
4. `!inDirectExplain || bypassDirectExplain(diagnosis)` —— **全貌呈现模式**（症候数 ≥ 直讲阈值，默认可在「阈值调音」改）
   时，本轮只列症候名、等学员选定再讲改法，**跳过 Teacher 的改法**；认知层卡点可绕过此短路。

> **长短链不对称（已知、有意）**：长链（分块链）的 teacher 触发 `_triggerTeacherForLongPath`
> **只查第 1–2 条**，不做 directExplain 短路 —— 长链没有被注入「先选哪条」的全貌清单，没有可选的交互。

### 8.2 输入 / 输出 / 校验

- 输入：`TeacherDiagnosisInput{diagnosis, chapterContent}`。
- 输出：`[YS_TEACHER]…[/YS_TEACHER]` 块 → `parseTeacherDecision` → `validateTeacherOutput`。
- **Schema**：`teaching_decision ∈ {encourage, guide, train, defer}`；`teaching_reason`；`natural_language`；
  可选 `training_task`（`target_syndrome_id` / `target_dimension` / `task_type` / `task_description` / `difficulty` / `evaluation_criteria`）；`location_marks`。
- **一致性**（`checkTeacherConsistency`，`teacher_validator.dart`）：
  - `guide` / `train` **必须带** `training_task`（error）；`encourage` / `defer` 不应带（warning）；
  - `natural_language` **不得含判决词**（`verdictDangerousWords`，error）；
  - `natural_language` **不得泄漏症候 ID**（error）。
- **校验不过 ⇒ `teacher = null`**（降级成普通轮，**诊断照常落库出卡**）：教学是附加层，失败不连坐诊断。
- `teacher` 调用自身失败/取消同样只降级，不影响已产出的诊断。

**判决词的语境豁免**（2027-01-01 起，`teacher_verdict_context.dart`）：
「失败」「重写」在叙述角色经历或写作动作时是自然用词，裸子串匹配会误杀教学轮。
仅当**同句出现对学员说话的信号**（你 / 您 / 这段 / 这一章……）或**句首祈使**（句首即该词，或「请/可以/试着」+ 该词）时才仍判为判决词；其余豁免。其余词维持裸子串拦截。

### 8.3 建议卡落库闸（`chat_gates.dart: persistTeacherSuggestion`）

落库前四道闸，任一不过 ⇒ **不发卡**（不是错误）：

1. `teaching_decision` 必须是 `guide` 或 `train`（`encourage` / `defer` 不出建议卡）；
2. 必须带 `training_task`；
3. **心流中**（`isRapidFire`）⇒ 本轮不发（延迟反馈，见 §9）；
4. **同症候去重**：最近窗口内（`kDedupeRecencyWindowSec`）已有同症候建议，或已采纳且仍在冷却期（`kAdoptedDedupeWindowSec`）⇒ 不发。

> 卡层**不再重复判心流**：心流只在落库闸这一处判，避免「两处各判一半、语义相反」（历史上曾把「升级阀触发」误当「不发卡」）。

---

## 9. 心流窗、升级阀与下一轮注入

### 9.1 心流窗判定（`message_flow_window.dart` → `resolveFlowWindow`）

返回 `(flowBypassed, rapidFire)`，其中：

- **升级阀** `shouldBypassFlowWindow`（`chat_service_diagnosis_focus.dart`）：
  活跃症候存在 `L3` 重度，**或**某症候的 confirmed 诊断次数 ≥ `kFlowBypassDiagnosisCount` ⇒ `true`。
  语义是「重度/慢性问题不受心流抑制」，**不是**「不发卡」。
- **心流判定** `isInFlow`（`chat_gates.dart`），满足任一即「心流中」（`rapidFire = true`）：
  - 距上一条用户消息不足 `kRapidFireWindowSec`（快速连发），或
   - 编辑器最近 `kEditorActiveWindowSec` 内有输入（一直在写）。
  - **例外**（判为非心流）：升级阀触发；或消息含求助信号（`kHelpSeekingKeywords`：不会 / 怎么 / 卡住了 / 没思路）。
- `rapidFire` 的落地用途：**建议卡落库闸**（§8.3）与给教学裁决（`teaching_arbiter`）的 trace 输入。
  **不参与「要不要注入协议」的决策**。`flowBypassed` 同理 —— 它的语义是「解除抑制」，**不是**「不发卡」。

### 9.2 诊断协议注入（`diagnosis_injection_service.dart` / `diagnosis_injection_assembler.dart`）

- **只在「诊断上下文」注入**诊断协议（`hasDiagnosisContext`，确定性信号，不由措辞反推）：
  ① 本轮携带待诊断全文（诊断本章 / 选段入口），或 ② 会话已有活跃症候（此前诊断成功过）。
  ⇒ 教学对话里一句「这段怎么改」**不会**被当作诊断轮（避免落库诊断 + 二次 Teacher）。
- **全貌呈现块**：症候数 ≥ 直讲阈值（`directExplainThreshold`，可调）时注入「先列症候名、等你选一条」的块。
- **接线面**：注入只发生在**单次链**（`ChatService.sendMessage` 内）；分块链不走向 `_applyDiagnosisInjection`。

### 9.3 下一轮能看到什么

- 本轮落库的 `diagnosis_results` 与 `active_problems` 成为下一轮的活跃症候与历史；
- 症候历史趋势（§2）与结构画像在下一轮重新装配；
- 建议卡点「开始练习」后进入训练，训练结果回流（`diagnosis_training_feedback.dart` / `training_results`）。

---

## 10. 观察层与导出（给评审者的「读数」）

- **LLM 调用埋点** `[llm_call]` → `error_logs`（`llm_call_log_sink.dart`），调用点用 `LlmCallContext` 标用途（如 `diagnosis`）。
- **诊断丢弃日志**：每次解析降级都记原因码/观测码（`diagnosis_drop_log.dart`）。
- **会话导出**（JSON）：含 `sessions[].messages[]`、`diagnoses[]`（含 `syndrome` 明细、`excluded`、`rawSyndromeIds`、`promptVersion` 等）、`meta.appBuild`。
- **观测不参与判定**：如 `lastSegments`（五段注入读数）只写不读；生产判定不得依赖它。

---

## 11. 已知边界与开放问题（欢迎从这里提建议）

按「确定事实 → 影响」列出。**不写内部台账编号**。

1. **`[llm_call]` 埋点的会话字段未填充**：`LlmCallContext.sessionId` 存在但调用点未传 ⇒ 导出里的 `errors` / `llmStats` 目前恒为空 / unavailable。想按会话归因用量，这条还是断的。
2. **判决词豁免的残留**：只覆盖「失败」「重写」两词；引语里「你失败过吗」仍会拦；不带信号词的纯批评句会放行；同表在 editor 侧未做同样豁免。
3. **求助词表是短词子串**（不会 / 怎么 / 卡住了 / 没思路）：「怎么」在日常表达里极常见 ⇒ 可能无意中解除心流抑制。
4. **长短链行为不对称**：全貌呈现（先选再讲）只在单次链生效；长链 teacher 触发不做 directExplain 短路（有意，但两条链的「教学体验」因此不同）。
5. **confirmed 计数按章不按次**：同章重跑 replace 后只算一次，升级阀的「慢症候」口径因此是「跨章重复出现」。
6. **发现层 / 验证层是旁路后置**：独立调用、单向广播，不写主判字段、不改落库；它们能观测「疑似漏诊/误诊」，但现在不回流到主链。
7. **信任面**：所有本地守卫只作用于**模型输出文本**；模型输出仍是诊断内容的唯一来源，本地不做「重新诊断」。

---

## 12. 设计约束（评审时不要撞）

以下不是「当前实现细节」，而是**不随版本变的前提**；给出与之冲突的「更详细建议」大概率会被否：

1. **R-009 最高条款**：不替用户写句子、不替用户做决定。任何「更省事/更智能」的方案让位。
2. **手机 Android 竖屏唯一**：不引入常驻并排 / 三栏布局；交互形态以覆盖式抽屉 / 底部弹出为基线。
3. **不把判断委托给模型**：模型给出判词，**收不收、怎么记、教不教**由本地确定性规则与门控决定。模型自报把握度不能用于展示/排序。
4. **BYOK · 稿件不出手机**：不内置密钥、不经中转服务器；正文只发往用户自己配置的模型地址。
5. **不复述漂移数字**：新增文档/注释中的阈值一律引用常量名。
6. **只增加有牙的约束**：任何「无条件 / 必须 / 恰」都要能写出一条会变红的判据；写不出就只是措辞。

---

## 13. 真源索引

| 机制 | 主文件（`yuesheng-flutter/` 下） |
|:--|:--|
| 入口 · 写作面板 | `lib/features/writing/writing_coach_panel_teaching.dart`、`writing_coach_panel_diagnosis_runner.dart` |
| 入口 · 对话页 | `lib/features/chat/chat_diagnosis_controller.dart` |
| 单章 / 范围诊断 | `lib/services/chapter_diagnosis_service.dart`、`range_diagnosis_runner.dart`、`range_diagnosis_launcher.dart` |
| 长度路由 · 分块链 | `lib/services/progressive_diagnosis.dart`、`progressive_diagnosis_guard.dart`、`chunk_prompt.dart`、`token_budget_guard.dart` |
| 协议 · 解析 · 校验 | `lib/services/diagnosis_protocol_spec.dart`、`diagnosis_parser.dart`、`diagnosis_block_schema_validate.dart`、`diagnosis_validator.dart`、`diagnosis_ghost_guard.dart`、`diagnosis_verdict_guard.dart` |
| 落库 | `lib/data/repositories/diagnosis_repository.dart`、`diagnosis_row_support.dart`、`lib/services/diagnosis_committer.dart` |
| Teacher | `lib/services/teacher_service.dart`、`teacher_parser.dart`、`teacher_validator.dart`、`teacher_verdict_context.dart`、`lib/services/chat_gates.dart`、`blocking_layer_gate.dart` |
| 心流 · 注入 | `lib/services/message_flow_window.dart`、`chat_service_diagnosis_focus.dart`、`diagnosis_injection_service.dart`、`diagnosis_injection_assembler.dart` |
| 约束与定位 | `PRODUCT.md`、`PROJECT-BRIEF.md`、`AI-GUIDE.md` |
| 历史决策（为什么这样定） | `yuesheng-flutter/docs/ADR-*.md` |

> **读到「引用了不存在的文件」时**：多半是有意不入公开仓的内部真源（见 `AI-GUIDE.md` §4）。
> 先问，不要凭空补一份 —— 补出来就是第二真源，必然会漂。
