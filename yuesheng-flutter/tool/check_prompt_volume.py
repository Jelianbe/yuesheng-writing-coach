"""ADR-0003 判据 9体积红线的可执行检查（阶段一）。

背景
----
ADR-0003 §5 判据 9 原文：「阶段一注入后 diagnosis 组体积实测，**不得回涨到C99 减编前水平**」。

⚠️ **2026-10-05 判据 9 措辞已改写（原措辞不可执行）**：
   原句的「C99 减编前水平」经查 `docs/ADR-C99-diagnosis-skill-pruning.md` §4
   只记「diagnosis 组常驻 tokens 从 ~12k → ~8k」，**没有任何字符数**；
   而本脚本量的是快照 `prompt[*].len`（**整条 system prompt**，当前 5.5万）。
   两者口径差 **4.5 倍**（12,000 vs 54,285）⇒ 照字面判，**注入前就已"超了 4.5 倍"**，
   该判据恒红且无意义。
   ⇒ 改写为：**「不得超本脚本 `REDLINE` 常量」**，并在此把 REDLINE 的来源钉死。
   这是 `DECISIONS §4-155` 的实例：规格里的「不得回涨到 X」若X 是**另一口径的
   估计值**，它只是措辞、不是约束。

红线沿革（红线的每次变更都须有舰长裁定 + 逐键对账）
------------------------------------------------
· 2026-10-05 第一次：舰长裁「不超当前实测 53,907」→ 实测三条新症候索引行
  自动渲染致 54,285（+378）→ 二次请裁 → 「认可增量，基准上移至 54,285」。
· 2026-10-05 第二次（A2/A3 批）：舰长批准五块注入（裁定 2/4/5/6/7），
  预估 +1,058 → **实测 +1,077**（diagnosis 两组同增）⇒ 基准上移至 55,362 /
  53,579。
· 2026-10-05 第三次（判据 8 自查批）：**下调 1 字符**至 55,361 / 53,578。
  ⚠️ **方向是「修缺陷导致的回落」，不是新增预算**
  —— 修 `buildSyndromeIndexContent` 的既有拼接缺陷后，
  diagnosis 两组各**降 1 字符**（数据行末尾与 footer 首行之间补了
  显式换行 ⇒ 少一个重复的 `\n`）。
· 2026-10-05 第四次（判据 8 补修批）：**上调 1 字符**至 55,362 / 53,579。
  方向：补修 **同型第二处接缝**（`footer ↔ADR 块`）——上一批只修了「数据行 ↔ footer」，遗漏下游接缝。
  ⚠️ 本次上调**不是新增预算**，而是修一个**已存在的格式错误**；但纪律不因此放宽：**读数变了红线就贴回实测值**。
· 2026-10-06 第五次（注入源方向冲突批 · 甲-1）：**三条受控组 + 七个对照组全部 +111**
  （diagnosis 55,362→55,473 · p1 53,579→53,690 · force 66,237→66,348；
    beginner 6 组 64,167/64,154/64,022/63,845/65,628/65,628 各 +111 ·
    none_p0 29,812→29,923）。
  方向：甲-1 在 `skill_dispatcher.dart` 的 `_kPromptBoundary` 增加「★ 例外清单优先」
  让位条款（R-027 已批准 · 舰长 2026-10-05「都按你推荐做掉」）。
  ★ **+111 是全域均匀增长** ⇒ 该常量确实进了**每一条** system prompt；
    三张锚点快照实测逐键同为 +111（`skill_prompt_anchor` 44 处 /
    `message_sequence` 18 处），且 `p2_yuesheng_diagnosis` 与
    `p2_yuesheng_diagnosis_fulltext` 的新 fnv **完全同值**（`463a6150125812dc`）
    ⇒ 两个独立观测面互为印证。
  ⚠️ **对照组基线本次必须一并上移**（此前 A2/A3 批刻意不上移，理由是那批实测
    对照组逐个不变；本批它们**确实变了**且变化已验证 ⇒ 不上移会让门禁永久红，
    等于把判据变成装饰）。**区分点**：不是「改动该不该做」，而是「读数有没有变」。

· 2026-10-12 第六次（D1 体积实测治理批 · 舰长「批」批准 D1.5）：
  **受控组 diagnosis 两组各 +572**（55,473→56,045 · 53,690→54,262）、
  **对照组 6 组各 +70、beginner_gentle +91**（64,278→64,369）。
  ⚠️ **方向 = 清偿存量越线，不是新增预算**。这批把「第五次之后本脚本长期假绿」
  的账一次算清（详见 `.ai/reports/2026-10-12-D1-prompt体积实测与预算治理判定.md`）：
  甲-1 之后 7 个改 prompt 的批次重冻了锚点、**无一回跑本脚本**（纪律①无执行点
  ——本脚本不在 gate.sh ⇒ 门禁 18/18 绿也从未跑它）。逐键对账（c3d38668→HEAD）：
  - diagnosis +572 = a04fcf83 −8（断固定夸一句）+ a5ed6f4b −148（撤回裁定 6 实现）
    + 724a6adf +53（正面反馈证据触发）+ 1fe595da +47（取缔 confirmation 固定话术）
    + c6fbfc29 +460（P038）+ d3263e21 +30（P018 扩）+ 4b145aa0 +138（P039）；
  - 对照组 +70 = a04fcf83 −8 + 724a6adf +53 + 4b145aa0 +25（P039 进
    `skills_l1_core_p1` L1 公共分类表 ⇒ 每组公共层同增，实测合理）；
  - beginner_gentle 多出的 +21 = a04fcf83 单独 +13（gentle 口吻配额描述调整，
    同提交其他组 −8 ⇒ 差 21）。
  本次同步把本脚本接入 `scripts/gate.sh`（消灭「硬约束无执行点」形态），
  并登记覆盖缺口：运行时 system 消息注入通道（F07/后续 D2 画像）不经
  skill dispatcher ⇒ **不在本脚本计量面内**，其增量须在触该通道的批次单独实测。

· 2026-10-14 第七次（D-6 协议收敛 + 2a 遗留对齐 · 均为舰长批准）：
  **受控组 diagnosis 两组各 +122**（56,045→56,167 · 54,262→54,384）、
  **force 组 66,348→66,296（下调 52）**、**对照组 7 组各 +26**。
  逐键对账（0761efc2→HEAD，三份快照实测互证）：
  - diagnosis +122 = fa9360c4 +170（D-6 协议收敛五处注入段：输出规范第 4 条 /
    JSON 括注 / 主次排序尾注等）+ b02172b4 −74（舰长基线措辞对齐精简）
    + 3423d0c1 +26（2a 的 skills_l1_core_p2:326 对齐，L1 常驻进所有组）；
  - 对照组 +26 = 3423d0c1 同源（L1 常驻）；D-6 两轮对照组实测逐键为 0
    （协议改动全部落在 diagnosis 组专属的 _kIndexFooter，不在对照组注入面）；
  - force −52：起点勘误——甲-1 贴的 66,348 之后已有批次实际回落至 66,270
    （0761efc2 实测）未贴线（存量漂移），2a +26 ⇒ 66,296。本次重贴为收紧。
  ⚠️ 与前两次「必须上移」同判据：读数确实变了（三份锚点快照互证），不上移
    会让门禁永久红。方向均已获舰长批准（D-6 改协议 + 2a 落实）。

· 2026-10-16 第八次（W-19-B prompt 层注入批 · R-027 舰长批「除了18b都批」）：
  **受控组 diagnosis 两组各 +63**（56,167→56,230 · 54,384→54,454）、
  **对照组与 force 组均 +0**（实测逐键零增长）。
  方向：B 案范围说明一行（报批稿 §二③）进 `_kIndexFooter` 诊断输出规范
  第 4 条末尾（3 空格缩进 + 全文 + 换行 = 63 字符，两键同增同值互证：
  fnv 1a4ee75d…→239760e… / 2c31b291…→1bbde47d…，三份快照实测一致）。
  ⚠️ 勘误登记：报批稿称该副本「从不注入」，锚点实测 `syndrome-diagnosis-index`
  **被注入** diagnosis 组 prompt（len +63 实证）——注入场景下 B 案文案内容
  仍准确（单次路径确实不输出 intervention_value），已写入施工报告诚实边界。

· 2026-10-18 第九次（活性审查 D1 裁7② · R-027 舰长批「都批」）：
  **受控组 diagnosis 两组各 +107**（56,230→56,337 · 54,447→54,554）、
  **对照组与 force 组均 +0**（实测逐键零增长）、l3_entry_anchor 0 处。
  方向：confidence 废除字段降级**注释**两处（`syndrome_kb_content.dart:92`
  协议模板内 + `progressive_diagnosis.dart:377` merge 必填行）——
  §1-20 已废除的模型自报置信度自本批起解析降级可选（缺省 0.0，坏值仍拒）。
  ⚠️ 注释进 prompt 模板即计费面（+107 为两处注释净增，锚点 fnv 三快照互证）；
  本批同时把「必填」改为「可省略」= prompt 对模型的行为要求**收紧**（少要一个
  废除字段），注释是给读代码者的一致性锚。

· 2026-10-20 第十次（治理续批第二批 · 路 α + 形态字段 · R-027 舰长批「都批」）：
  **受控组 diagnosis 两组各 +875**（56,337→57,212 · 54,554→55,429）、
  **对照组 7 组与 force 组均 +0**（实测逐键零增长）。
  方向：**本批 = 新增 prompt 内容**（路 α 让单次链输出 intervention_value +
  形态字段双要素）——⚠️ 与前九次「修缺陷回落/注释澄清」**方向不同**：
  前九次是回落或零语义增量的澄清，本次是**新增两段规范 + 三行字段契约**。
  逐键对账（字符，构成完全可解释）：
  · S3 三判据正文 359 + 标题空行 16 = 375
  · 形态字段段正文 260 + 标题空行 19 = 279
  · JSON 格式块三行（intervention_value / form_fact_count / form_structure）= 198
  · 范围注改写净增（62→80）= 18
  · 小计 870 + 拼接换行 5 = **实测 875**（两键同增同值互证）
  · 对照组 +0：本次改动全部落在 diagnosis 组专属面（`_kIndexFooter`），
    不在对照组注入面 ⇒ 「本批不该动的组确实没动」得证。
  `skillContent.syndrome-diagnosis-index` 同步 +875（5,202→6,077）——
  该 skillContent 即单次链的 L2 索引正文，与 prompt 同源互证。

· 2026-10-24 第十一次（T-20261024-05 批 1 · 四字段进 suffix · 舰长「都批」`§4-248①`）：
  **受控组 3 组 + 对照组 7 组逐键全部 +0** ⇒ **红线常量与对照组基线本次一律不动**
  （按「钉到实测值」口径：实测值未变 ⇒ 维持原值，本次**不产生任何新预算**）。
  方向：`lib/services/chat_service.dart` 的 `kDiagnosisProtocolSuffix` 补
  `reader_impact` / `intervention_value` / `form_fact_count` / `form_structure`
  四字段（**实测 +213 code point**：613→826）。
  ★ **为何逐键 0 变化**：本脚本量的是 `skill_prompt_anchor.json` 的 `prompt[*].len`
  = `buildSystemPromptV2` 产出的 **system prompt**；而该 suffix 只拼在**当轮 user
  消息**上（`diagnosis_injection_service.dart` · ADR-C82）⇒ **根本不在本脚本计量面内**。
  ⇒ 报批稿 §1.1「任何字符级注入都会当场破线」对本次改动**不成立**（该判断隐含
  「注入面 = system prompt」这一前提）；本次的红线一次都没被触发，不是「忘了钉」。
  ★ 该注入面的体积读数落在**另一份快照**：`test/snapshots/message_sequence_anchor.json`
  的 `p2_yuesheng_diagnosis_fulltext[3].len` **1219 → 1432（+213，fnv
  159bca7faec86ef0 → 3a5146a7b4fc0194）**，结构与常量实测 +213 **互为印证**（两个
  独立观测面同值）。
  ⚠️ 登记缺口（不是本批解除项）：**user 侧注入面只有快照漂移断言，没有红线上限**。
  后续批若要给 user 侧设体积上限，须另立读数口径（本批不扩面、不改判据逻辑）。
  ★★ **2026-10-25 该缺口已闭合（U5 裁定 `§4-265`），但名称须订正**：实测该块
  **不是 user 消息，是 role=system 的独立消息**（`message_sequence[...][1]`）；
  role=user 那条是**学员正文**（22 / 1583 字符）。若照「user 侧」这个误称去卡，
  卡住的会是学员正文（3000–4000 字是正常输入，立项书 U1）⇒ 方向反了。
  真名 = **旁路系统注入面**（`buildSystemPromptV2` 之外的 system 消息），
  上限见下方 `BYPASS_REDLINE`，判定函数与上面同一套（`act <= lim`，余量 +0）。

· 2026-10-25 第十四次（U5 裁定 · **新增覆盖面，非新增预算** `§4-265`）：
  **旁路系统注入面首次钉值** —— `p1_yuesheng_diagnosis[1]` / `p2_yuesheng_diagnosis[1]` /
  `p2_yuesheng_diagnosis_fulltext[1]` 各 **9,327**（三例同块，实测等长）。
  ★ 三条受控组与对照组 7 组**一律不动**（本批零 prompt 改动、零 lib 改动）。
  ★ 为何必须钉：B3b 要动的「判据进注入面 / 首筛上限 18-of-39」全部落在这块上，
  而它此前在本脚本计量面外（本脚本只量 `skill_prompt_anchor.json` 的 `prompt[*].len`
  = `buildSystemPromptV2` 产物 = 消息序列 `[0]`）。实测：4 条判据 9,327 →
  18 条按升序取最小 18 **20,992**、按降序取最大 18 **36,065**、39 条全量 **61,388**
  （探针 `tool/probe_user_face_volume.dart`）⇒ 一次批最多可涨 **3.9×**，无人拦。
  ★ 结构自检三条（防「索引漂移后静默量错东西」）：该块 role 必须 system ·
    三例必须等长 · 必须 ≥1000 字符。任一不满足 ⇒ rc=1。
  ⚠️ 覆盖**不完整**（如实声明）：同面另两条 system 消息（148 / 290）只登记读数、
    不钉值 —— 无明确变化来源，钉了是噪声红灯。

· 2026-10-24 第十二次（T-20261024-07 症候命名统一去症 · R-025/R-026 舰长批
  `§4-257` 范围案 A）：**受控组 diagnosis 两组各 −15**（57,212→57,197 ·
  55,429→55,414）、**对照组 7 组与 force 组均 −0**（实测逐键零漂移）。
  方向：`lib/services/syndrome_registry.dart` 39 条记录的 `name`/`shortName`/
  `v1ActionName` 三字段去「症」后缀（带症 31/24/1 条，实测）——**零逻辑改动**，
  派生 6 注入面自动跟随（类型速查表 −31 · 手册技法映射表 −24 ·
  training-templates-index −24 · coaching-actions-v2 −15 · F-block×5 −5 ·
  kChunkSystemPrompt −31，合计 −130；负对照 4 面实测零变化）。
  逐键对账（重冻 diff 22+12 处逐条一致）：
  · diagnosis 两组 −15 = 两组均加载 skill `coaching-actions-v2`（行渲染
    `skill_registry.dart:200` → `skills_training_p4.dart:257`，消费
    `v2ActionName ?? shortName`），该 skill 内容 3846→3831（−15）；
  · training 组 −39（锚点键、非红线键）= coaching-actions-v2 −15 +
    training-templates-index −24（2706→2682；该 skill 仅 training 组加载）；
  · advanced / outline 各 −15（锚点键）= coaching-actions-v2 同源；
  · 对照组 7 组与 force 组 −0：快照 skills 字段实测均**不加载**
    coaching-actions-v2 ⇒ 诊断/训练组专属面之外零触及。
  ⚠️ **本方向 = 删除字符**（每个症名 −1），**不是新增预算**；按「贴实测值、
  不留余量」口径下钉。F-block×5 与 kChunkSystemPrompt −31 **不在本脚本计量面内**
  （前者经 message_injector 走 system 消息、后者为分块诊断系统提示），
  其漂移由 `chat_context_builder_observation_test` 字节级断言等锚点外测试覆盖。

· 2026-10-25 第十三次（B3a 撤销通道可判化批 · 舰长 2026-10-25 00:33「全批」授权
  `§4-263①`）：**受控组 diagnosis 两组各 +410**（57,197→57,607 · 55,414→55,824）、
  **force 组 +0**（66,296 不变）、**对照组 7 组各 +0**（实测逐键零漂移）。
  逐键对账（锚点重冻 diff，构成完全可解释）：
  · `skills_diagnosis_p3.dart`（skill `writing-style`，1,208→1,482，**+274**）
    = ① P017 误判对照行第三列替换（16→148 字符，**+132**）
    + ② P016 新增行（141 字符 + 换行 1 = 142，`''',` 4 字符由上一行移到新行末 ⇒ **净 +138**）
    + ⑤ ①的「标 pending」改写为「仍报 P017（不得因前一问通过而免报）」，**+4**
  · `syndrome_kb_content.dart`（skill `syndrome-diagnosis-index`，6,077→6,213，**+136**）
    = ③ 诊断输出规范第 7 条下新增一行（3 空格缩进 + 全角括号 2 + 正文 119 = 124 字符 + 换行 1）
    + ④ 该行的「输出 uncertain」改写为「不进 syndromes 数组 + 缺证据写自然说明」，**+11**
  · diagnosis 两组 +410 = 274 + 136（两 skill 均在该组注入面内，`skill_layers.dart:80/:84`）；
  · `advanced_p4_yuesheng` / `advanced_sensei` 各 **+274**（锚点键，非红线键）：
    `skill_layers.dart:117` 显示 advanced 组**也**加载 `writing-style`、但**不**加载
    `syndrome-diagnosis-index` ⇒ 只吃到 ①②③⑤，是「改动只落在预期面」的旁证；
  · 对照组 7 组 + force 组 +0：这些组均不加载上述两个 skill ⇒ 「本批不该动的组确实没动」得证。
  ⚠️ `manual_3.dart` 去重 **−126 字符**落在 user 侧首轮判据块（`kSyndromeManualContent`），
    该面**无红线上限**（`§4-263③`）⇒ **不得用于抵扣本批 +410**。
  方向 = 把两条「窗口内不可判的撤销条件」换成「可指认的」——**新增 prompt 内容**
  （与前几次「修缺陷回落 / 澄清性注释」方向不同），已获舰长授权。
  ★★ **本批中途修正一处（主理人核出，施工者确认后改）**：初稿两处新文本要求模型输出
  `uncertain` / `pending`，而**短链 `[YS_DIAGNOSIS]` 协议字段全表里没有这两个字段**
  （实测 19 个字段；它们是**分块链** `ChunkNote.uncertain` / `[YS_REVIEW]` 的概念）
  ⇒ 指令会落空，且落空方向是「不报」= **漏报**。⇒ **不新增协议字段**（那是 L2 协议变更、
  超 B3a 范围），改用短链已有的合法表达：
  · `syndrome_kb_content.dart`：「输出 uncertain …」⇒「该条不得报出（不进 syndromes 数组），
    缺哪类证据写在自然说明部分」（**+11**，计入 ④）；
  · `skills_diagnosis_p3.dart`：「无 ⇒ 标 pending，不得据此不报」⇒「无 ⇒ 仍报 P017
    （不得因前一问通过而免报）」（**+4**，计入 ⑤）。
  ⇒ 红线读数随之由 +395 修正为 **+410**，本沿革与下方常量均按**修正后**实测重贴。

· 2026-10-25 第十五次（T-20261024-16 next_focus/next_step 口径统一 · 报批稿
  经 `DECISIONS §4-324`「该批就批」授权范围内）：**受控组 3 组 + 对照组 7 组
  全部 +33**（diagnosis 57,607→57,640 · p1 55,824→55,857 · force
  66,296→66,329；对照组 7 组逐键 +33，none_p0 30,019→30,052）。
  方向：`lib/services/skills_l1_core_p2.dart:123` L1 声明改写——「两者都有且
  不一致时以谁为准」由 `teaching_plan.next_step` 改为 `next_focus`（与
  validator 链 `diagnosis_validator.dart:458-460` 口径一致，`DECISIONS §4-260④`），
  同批改 `lib/services/diagnosis_parser.dart:446` 兼容性策略（`??` 两侧换序）。
  **生产行为零变化**（生产链落 validator 产物，口径本就 next_focus 优先；
  parser 的 rawParse 只进 displayContent 等展示路径，见报批稿 §2.1）。
  逐键对账（锚点重冻 diff 44 处 = 14 prompt 组 ×3 + teaching-strategy ×2）：
  · L1 声明句净增 **+33 字符**（整行含缩进 105 → 138，实测）；
  · skill `teaching-strategy` 11,782→11,815（+33，fnv
    5c5c594679ce3769 → 6daaed20900af35e）——它是 **L1 常驻** ⇒ 进每一条
    system prompt ⇒ 10 组红线/基线键全部同增同值（+33）互证；
  ⚠️ 本方向 = **prompt 文本改写**（净 +33），非修缺陷回落；按「贴实测值、
  不留余量」口径下钉。锚点重冻（`UPDATE_SNAPSHOTS=true` 独立命令）与本红线
  重钉**同批完成**：上方读数是重冻后从快照实测，不是推算。

· 2026-10-26 第十六次（T-20261025-05 批一a · 删 P011/P012 两条例外行 · 舰长
  2026-10-25 00:33「全批」授权 `DECISIONS §4-263`，归类**修正类**（消除互斥）
  而非新增类）：**常量级两键各 −92**（kChunkSystemPrompt 5562→5470 ·
  chunkExceptionGuideBlock 2544→2452）、**kDiagnosisProtocolSuffix +0**
  （977 不变、fnv 亦不变）。**REDLINE 三组 / 对照组 7 组 / BYPASS 三键 /
  USER_FACE 一键全部 +0** —— chunk system prompt 只进分块链
  （`progressive_diagnosis.dart` 的 analyzeChunk），不在 `buildSystemPromptV2`
  产物与 chat_service 消息序列计量面内（6 份快照 grep 实测：chunk prompt
  特征串零命中）。
  逐键对账：两行原文 57 + 33 = 90 字符 + 2 个行尾换行 = **−92**（两键同减
  同值互证：fnv 6964d2b095cc197b→468fb21c18aae951 /
  11cd34270acab7f→342437de83973c2d；`prompt_const_anchor.json` 同批重冻，
  meta exceptionIds 33→31 · exceptionLineCount 33→31 · guideLineCount
  36→34，P033 仍在册）。
  ⚠️ 任务卡 §三 预期值记 5472 / 2454（按 −90 算）——那是把 2 个换行吞进了
  90 里；实测 −92。按卡面纪律以**运行时打印值**为准，预期值不当读数用。
  方向 = **删除字符**（消除同一份 prompt 内「例外」与退化集「片内不可判」的
  互斥身份，卡 §一；非新增预算）。

· 2026-10-26 第十七次（T-20261025-03 B3b-1 · 10 条例外行「须指认」改写 · 舰长已批，
  报批稿 `.ai/reports/2026-10-26-报批稿-B3b1-10条须指认.md` §2，归类**新增类**）：
  **常量级两键各 +88**（kChunkSystemPrompt 5470→5558 ·
  chunkExceptionGuideBlock 2452→2540）、**kDiagnosisProtocolSuffix +0**（977 不变、
  fnv 亦不变）。**REDLINE 三组 / 对照组 7 组 / BYPASS 三键 / USER_FACE 一键全部 +0**
  —— chunk system prompt 只进分块链（`progressive_diagnosis.dart:1355` 的
  analyzeChunk），不在 `buildSystemPromptV2` 产物与 chat_service 消息序列计量面内
  （6 份快照实测：含 `Chunk` 键名的仅 `prompt_const_anchor.json`；例外表正文
  `例外情况指引` / `上面未列出的症候` 在 6 份快照里 **0 命中** —— 钉的是 len+fnv
  指纹，不是文本，故「只 grep 正文」会误判为无影响）。
  逐键对账（10 条 old→new，不含换行）：P008 82→82 (+0) · P023 82→77 (−5) ·
  P024 77→87 (+10) · P025 72→100 (+28) · P026 76→70 (−6) · P027 51→69 (+18) ·
  P028 89→103 (+14) · P030 68→75 (+7) · P031 71→82 (+11) · P038 81→92 (+11)
  ⇒ 10 条合计 749→837 = **+88**，与两键实测 Δ 逐位一致。
  两键同增同值互证：fnv 468fb21c18aae951→7335b37c4e8212d4 /
  342437de83973c2d→4be0415a38d9f824（`$_kChunkExceptionGuide` 在装配式
  `progressive_diagnosis.dart:580` 只出现 1 次）。
  meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
  （10 条均为原位单行替换，行数不动）。
  ⚠️ 报批稿 §2 合计行写「old 752 / new 840」——按其自身逐条值相加应为 749 / 837
  （两行各多算 3、方向相同 ⇒ Δ +88 不受影响）；一律以写模式运行时打印为准。
  方向 = **新增字符**（例外由「场景清单」改为「须指认 + 指不出即不成立」，使豁免
  附带可核位置；净增 88 落在批一a 释放的 92 额度内，且新值 2540 仍低于批一a
  之前的在产实测 2544 ⇒ 未越过任何历史在产水平）。

· 2026-10-26 第十八次（T-20261025-22 P003 原理落实 · 舰长已批，报批稿
  `.ai/reports/2026-10-26-报批稿-T22-P003原理落实.md` §2，归类**新增类**）：
  **常量级两键各 +196**（kChunkSystemPrompt 5558→5754 ·
  chunkExceptionGuideBlock 2540→2736）、**kDiagnosisProtocolSuffix +0**（977 不变、
  fnv 亦不变）。**REDLINE 三组 / 对照组 7 组 / BYPASS 三键 / USER_FACE 一键全部 +0**
  —— chunk system prompt 只进分块链（`progressive_diagnosis.dart` 的 analyzeChunk），
  不在 `buildSystemPromptV2` 产物与 chat_service 消息序列计量面内。
  逐键对账（单行换行前后不计）：`:409` old 115 字符 → new 311 字符 = **+196**，
  与两键实测 Δ 逐位一致（2540+196=2736 / 5558+196=5754，取自重冻写模式运行时
  打印值，非预估）。
  两键同增同值互证：fnv 7335b37c4e8212d4→764eb55cd9730fc9 /
  4be0415a38d9f824→b6b1a9f4eb405fd（`$_kChunkExceptionGuide` 在装配式
  `progressive_diagnosis.dart:580` 只出现 1 次，两侧分隔符固定）。
  meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
  （原位单行替换，行数 1456 → 1456 不变；★ 口径：只认 `wc -l` / `awk END{print NR}`，勿用语言层 `split('\n')` —— 末行有换行时会多算一个空尾元素，本项目已踩过一次）。
  ⚠️ **本批是真实提额，不是额度回收**：guide new 2736 越过历史在产峰值 2544
  （+192）；Δ +196 亦超 B3b-1 §6 的 92 额度上限（超上端 104）⇒ 已按报批稿 §3.3
  重新裁定后施工。
  ⚠️ **提额在门禁上不响**：`CONST_REDLINE` 无 `pin == actual` 断言 ⇒ 钉表被放宽
  1 时 violations 仍为 0。本批靠 T11 人工核对 + 逐键对账兜底；缺口由
  `T-20261026-01` 跟踪。
  方向 = **新增字符**（例外行由「场景清单」改为「首问置顶 + 三原理须指认 + 指不出
  即不成立 + 有标记/本窗全知仍困惑则仍判漂移」，把手册 `:221`/`:223` 三原理投影
  进分块链，消除两链路判据分叉；零新增症候、零题材词、行数不动）。

· 2026-10-30 第十九次（T-20261024-05 批2 excluded 字段全链 · 已批定稿，
  报批稿 `.ai/reports/2026-10-29-报批稿-T20261024-05-批2-excluded全链.md`，
  归类**新增类**——模型多输出一个可选轮次级 `excluded` 数组）：
  **REDLINE diagnosis 两组各 +107**（57597→57704 / 55814→55921）、
  **force 组 66329 不动**（force 场景不加载 L2 诊断索引）。
  **CONST_REDLINE kDiagnosisProtocolSuffix +61**（977→1038，
  fnv 609c7814d5bcc86d→b4ae395807abdc6）。
  **USER_FACE_REDLINE 两键各 +61**（fulltext[3] 1583→1644，
  fnv 100f00a384794e7d→4c74e83aee3f265c；nofulltext[3] 1521→1582，
  fnv 49d7de888531ca6d→6c29c09e0ac47f8c）。
  **段表 protocolSuffix 两段各 +61**（977→1038，同 fnv；其余段 studentBody 8 /
  fullTextBlock 62·0 / directExplain 349 / fadingBlock 185 全 +0）。
  逐键对账：index 模板（_kIndexFooter）= excluded 行（2 空格缩进 +63）+
  伪问题段末句批 B 改写（净 +44）= syndrome-diagnosis-index skill 指纹
  6213→6320（+107），与 diagnosis 两组 Δ +107 逐位一致；suffix 行（行内续接
  无前导缩进）+61 与 kDiagnosisProtocolSuffix 实测 +61 逐位一致。
  对照组 7 组实测 +0（git diff skill_prompt_anchor.json 只动 diagnosis 两组 +
  syndrome-diagnosis-index 三键，证明只进诊断场景）。
  ⚠️ 报批稿④原写「重冻该 case」单数、⑥判据5「仅 fulltext 变」——实测
     fulltext 与 nofulltext **两 case 均变**（suffix 注入诊断请求 user 消息，
     两 case 都带），以实测为准，单数措辞判误已登记施工报告。
  方向 = **新增字符**（协议示例加 `excluded` 数组行 + 伪问题段说明排除项用法，
  模型据此可输出"考虑过但未报出"的相近症候；零新增症候编号、零教学内容改写）。

· 2026-10-30 第二十次（T-20261024-06 merge 链 excluded 传播 · 形态甲，
  DECISIONS §4-378 舰长批 R-027）：**CONST_REDLINE kChunkSystemPrompt +245**
  （6100→6345，fnv 576903d657a60464→6cc995ee715d6ed）。
  方向 = **分片输出协议加 excluded 字段说明段**（_kChunkOutputFormat notes 对象增
  `"excluded"` 行 + excluded 字段说明段，分片侧「判了否」结构化留痕，对位 uncertain
  ADR-C153）。值来源 = UPDATE_SNAPSHOTS=true flutter test 写模式运行时打印。
  对照组三键实测零变化：chunkExceptionGuideBlock 3082/24ab03bbc9115ff8 ·
  kDiagnosisProtocolSuffix 1038/b4ae395807abdc6 · chunkWindowMetaSample 32/5510c8ce2f3b4552。
  merge 输出要求（_kMergeOutputRequirement 807→902，+95）**无锚点看守**（存量缺口，
  走 E1 实测登记，不新增红线键）。E2 估算回填：分片模板估 +60~80 实测 +245、
  merge 要求估 +30~50 实测 +95（说明段写长了，登记不扩范围）。

· 2026-10-31 第二十一次（T-20261025-10 第四态与例外指认 · Q1 甲 / Q2 丙，舰长批 R-027，
  报批稿 `.ai/reports/2026-10-31-报批稿-25-10-第四态与例外指认.md`）：
  **CONST_REDLINE kChunkSystemPrompt +246**（6345→6591，
  fnv 6cc995ee715d6ed→12f336da4c230198）。
  方向 = **分片输出协议**：`_kChunkOutputFormat` notes 示例增
  `"exception_quotes": [...]` 行 + `exception_quotes 字段说明` 段（例外成立在本块
  哪几句可被记录与校验）。`not_applicable` **只进评测协议，不进 runtime prompt**。
  值来源 = UPDATE_SNAPSHOTS=true flutter test test/services/prompt_const_anchor_test.dart
  写模式运行时打印（len=6591 fnv=12f336da4c230198，16 位照抄）。
  对照组三键实测零变化：chunkExceptionGuideBlock 3082/24ab03bbc9115ff8 ·
  kDiagnosisProtocolSuffix 1038/b4ae395807abdc6 · chunkWindowMetaSample 32/5510c8ce2f3b4552。
  预测 +246 与实测逐位一致（报批稿 §4 构件分解 612→858）。方向 = **真实提额**，
  不得写成额度回收。

· 2026-10-31 第二十二次（T-20261024-17 硬编码正文去症清扫 · R-027 舰长「都批」，
  报批稿 `.ai/reports/2026-10-31-报批稿-24-17-硬编码正文去症.md` `DECISIONS §4-407`）：
  方向 = **删除字符**（`lib/` 170 处 / 20 文件删旧名末字「症」，退役档案族与注释族
  按稿 §五 边界**不动**）⇒ 三张表**同步下移**，⚠️ **不是额度回收**：
  **REDLINE** diagnosis 两组各 −24（57704→57680 / 55921→55897）、force −23
  （66329→66306）；**BYPASS_REDLINE** 三例同 −5（9687→9682）；
  **CONST_REDLINE** kChunkSystemPrompt −1（6591→**6590**，fnv 382ca091dbe7e711）、
  chunkExceptionGuideBlock −1（3082→**3081**，fnv 582b0096adae57d5）；
  kDiagnosisProtocolSuffix 实测**零漂移** ⇒ 不动。
  对照组 `MUST_NOT_GROW_BASE` 7 组实测**全部下移**（−22 ~ −25，见落地回执读数表）：
  方向为下移 ⇒ 不触「不得增长」，本批**不重贴**基线（稿 §6.2 判据，留作下批对账）。
  值来源 = `UPDATE_SNAPSHOTS=true` 重冻后本脚本现测（非预测）；
  4 份快照（prompt_const 4 键 / skill_prompt 52 / msgseq 32 / l3_entry 154）重冻，
  其余 3 份（chunk_message / injection_segments / student_profile）实测**零漂移**。

· 2026-10-31 第二十三次（T-20261031-11 教学出口修复 件①③④ · R-027 舰长已批，
  报批稿 `.ai/reports/2026-10-31-报批稿-31-11教学出口-P031退出与首选动作.md`）：
  方向 = **P031 退出诊断注入面**（短链索引并集 + 分块例外行逐字删）+ **九条首选动作改序**
  ⇒ 诊断面**下移**、携带 `coaching-actions-v2` 的面**上移**：
  **REDLINE** diagnosis 两组各 −42（57704→57638 / 55921→55855 相对原冻结锚；
  相对上一行 57680/55897 则各 −42 = 索引面 −59 + v2 +17）；force **不动**（66306）。
  **CONST_REDLINE** kChunkSystemPrompt −145（6590→**6445**，fnv 4456dfcbd2d2a69f）、
  chunkExceptionGuideBlock −83（3081→**2998**，fnv 61a70ef48a35c708）；
  kDiagnosisProtocolSuffix 实测**零漂移** ⇒ 不动。
  `prompt_const` 例外元数据同步变化：`P031` 条目消失、exceptionLineCount 31→30、
  guideLineCount 34→33（= B2「逐字删 `- P031例外（须指认）` 行」的必然结果，非波及失控）。
  **对照组对账（第二十二次遗留项，本批结清）**：`MUST_NOT_GROW` 7 组实测
  64405/64371/64239/64062/65845/65845/30030（−23 ×6 / −22 ×1），与第二十二次**同值**
  ⇒ **本批零增长**；基线**按设计不重贴**（`:645` 注释：该表取「阶段一之前 HEAD 值」作
  固定参照，重贴会毁掉「本脚本不自己漂移」的初衷）。
  ⚠️ **归因更正（与 31-11 交接 §2.3 相反，以本脚本现读为准）**：+17 的**不是对照组**，
  而是**不在 `MUST_NOT_GROW` 名单内**的四组 —— `training_yuesheng` 69003→69020 ·
  `advanced_sensei` 47956→47973 · `advanced_p4_yuesheng` 47866→47883 ·
  `outline_yuesheng` 59452→59469（另消息序列快照 `p3_yuesheng_advanced` 48088→**48105**，
  即同一形态的另一条构建路径），均因携带 `coaching-actions-v2`（3830→3847）⇒ 各 +17。
  这四组**不在任何上限表 / 零增长表内** ⇒ **不会翻红**。交接「对照组 +17 必然翻红」
  把「携带 v2 的受控组」与「`MUST_NOT_GROW` 对照组」混成了同一个对象；若照它去抬
  对照组基线，抬的是**没变的那 7 组**，属抬错对象。
  值来源 = `UPDATE_SNAPSHOTS=true` 重冻后本脚本**现测**（非预测）。
  4 份快照重冻（prompt_const / skill_prompt / message_sequence / l3_entry）；
  其余 3 份零漂移 —— `injection_segments` 虽被 msgseq 同轮重写，`git diff` **为空**。

· 2026-10-31 第二十四次（T-20261031-17 · F9「P031 的 v2 动作映射表行退出注入面」·
  R-027 舰长 2026-10-31 23:4x「全部批准，按稿执行」，报批稿
  `.ai/reports/2026-10-31-报批稿-31-17-F9-P031退出v2映射表.md` §2.0）：
  方向 = **注入点剔除一行**（落点 = `skill_dispatcher.dart` 的 `chunks.add` 入参处；
  新函数 `excludeNonDiagnosableActionRows` 放 `syndrome_knowledge_base.dart`）。
  **REDLINE** diagnosis 两组各 **下移 −41**（57638→**57597** / 55855→**55814**），
  force 组 **不动**（66306 实测零漂移）。
  ⚠️ **不是额度回收，是删除字符**：剔除的是 `coaching-actions-v2` 正文里
  `| P031 题材边界感缺失 | A007 一句话冲突 | A003 五问法 |` 一行
  （行本体 40 字符 + 行间 \n 1 = 41）。
  ★ **库常量零漂移**（本批核心不变式）：过滤只发生在**注入点**，不改库常量生成处 ⇒
  `skillContent['coaching-actions-v2']` 仍 **3847 / 46dec3e2b4b76fd**，
  `skillContent` 子树**漂移键 = 0**（重冻后以 `git show ef9084cd:…` 逐键比对复核）。
  逐键对账（重冻实测，6 个携带面各 −41）：diagnosis_yuesheng 57638→57597 ·
  diagnosis_p1_yuesheng 55855→55814 · training_yuesheng 69020→68979 ·
  advanced_sensei 47973→47932 · advanced_p4_yuesheng 47883→47842 ·
  outline_yuesheng 59469→59428；另消息序列快照 `p3_yuesheng_advanced` 48105→**48064**
  与 `p3_sensei_advanced` 47973→47932（同形态另一条构建路径）。
  **对照组 7 组实测零漂移**（含 force 组 66306）⇒ 该组不携带 `coaching-actions-v2`，
  是本批的天然负对照。
  4 份快照中重冻 2 份（skill_prompt / message_sequence）；`injection_segments`
  实测**零漂移**（`git diff` 为空）；`prompt_const` / `l3_entry` / `chunk_message` /
  `student_profile` 未触及。
  值来源 = `UPDATE_SNAPSHOTS=true` 重冻后本脚本**现测**（非预测）。

· 2026-10-30 补守登记（T-20261030-03 · L4 护栏批）：`_kMergeOutputRequirement`
  结束「无锚点看守」状态 —— 本文件新增 MERGE_REDLINE 源码字面量双钉
  (902, 54e615da5a167a6d)（纯字面量无插值 == 运行时值，python 提取与
  buildMergePrompt 运行时探针双路 E1 一致；扩快照超授权故不走快照通道，
  依据见常量级段下方 MERGE 节头注）。同批另补 T-20261025-07 空壳基线形态网
  （len+fnv 节点族「族内全零 len + 非空 fnv ⇒ fail」，补 dart 重建下限残留形态）。

· 2026-10-31 补守登记（T-20261027-05 A1 · 附件面）：`len` 只量
  `ChatMessage.content` 文本，**附件进 `contentBlocks`** ⇒ 同一句正文可带 0 字
  也可带 400 KB 图而 `len` 逐值不动。新增 `USER_FACE_BLOCKS_REDLINE`
  （blocksLen 上限 + blocksFnv）与 `_check_user_blocks` 双向覆盖
  （带块必须有钉 / 钉了必须真有块）。新例
  `p2_yuesheng_diagnosis_attachment[3]`：文本 len=1582（与 nofulltext 逐值相同
  —— 附件不改变文本注入面，这正是 `len` 测不到附件的证据）·
  blocksLen=401621 · blocksFnv=3fa689916c5551c1。同批该键并入
  `USER_FACE_REDLINE`（否则覆盖扫描判「注入已发生却无上限」）与
  `USER_FACE_SEGMENTS`（五段与 nofulltext 逐值相同）。

· 2026-10-31 同批补守（T-20261027-05 A2 · 分块链）：`buildChunkMessages` 的
  user 消息装的是**章节正文**，此前零读数。新增快照
  `chunk_message_anchor.json`（锚点测试走生产同一条 `splitContent →
  buildChunkMessages` 实测）与 `CHUNK_USER_REDLINE` / `_check_chunk_user`：
  形状钉（分块边界 + 正文字节）+ 派生关系（`len(user)==chunkCount` ·
  `chunkCount==1 ⇒ len==sourceLen` · `len>sourceLen ⇒ 红`）。
  实测（T-20261027-05 A2 当批）：3 段×1199 → 2×2400；无分隔符 6000 → 6000；
  无分隔符 20000 → 20000（当批把「无分隔符整段成块」的现状钉住）。
  · 2026-10-31 后续批（T-20261031-02 · `§4-392`）：第三级「句末切分 + 单句
    硬切」落地后实测 3×1199 → 2×2400（不变）· 无标点 6000 → 2×3000 ·
    无标点 20000 → 6×3000+2000 · 中文句末稿 6000 → 2993+3212 ·
    20000 → 6×2993+3272 ⇒ 钉表按实测重钉（`single_paragraph_*` 全键 +
    新增 `prose_no_newline_*` 两例）。

⚠️★ **2026-10-06 实测发现的根因：本脚本可能长期处于「假绿」**（读数纪律升级）
  数据源 = `test/snapshots/skill_prompt_anchor.json`（`:80` `ANCHOR` + `:105`
  `json.load`），**它从不构建 prompt** ⇒ 快照不重冻时读数永远是**上一次重冻时的旧值**。
  ⇒ 甲-1 落地后锚点测试实测 `diagnosis_yuesheng = 55,473`（真实构建），
    而本脚本仍报 `55,362 / 余量 +0` ⇒ **那个「余量 +0」是假的**。
  这是 `.ai/DECISIONS §4-96`（「门禁报无新增 ≠ 本批没欠债」）的又一形态：
  **基线型门禁的 rc 是「相对基线的变化」，不是「当前真实值」。**
  ⇒ **纪律（新增三条）**：
  ① 任何改动 `lib/services/skill_*.dart` / `skill_registry.dart` / 知识库分片 /
     `skill_dispatcher.dart` 内常量的批次，**重冻锚点后必须立刻回跑本脚本**，
     否则它的「余量」毫无意义；
  ② 引用本脚本读数时**必须写明「读的是哪一次重冻的快照」**，
     不许把它当「当前代码的实时体积」；
  ③ 判「某块是否真的进了 prompt」时**以锚点测试的实测漂移为准**
     （它真正经过 prompt 构建），**不以本脚本为准**。

⚠️ **红线必须贴住实测值，不留余量**（2026-10-05 判据 8 自查批实证）：
  若沿用 55,362 / 53,579，红线会比实测**高 1**，
  等于免费送出 1 字符预算 —— 下次有人加 1 个字符，
  门禁照样绿。**判据只有在「恰好贴线」时才具备牙齿**；
  留任何余量都会让判据退化成「小于某个更大的数」。
  ⇒ 纪律：红线变更**无论增减**都要重贴实测值，
  且必须写明方向与理由。

⚠️ **为什么必须做成脚本而不是只写进文档**：
   规格里每个「不得 / 必须 / 恰」都要有一条**能变红**的判据，
   否则它只是措辞。本脚本就是判据 9 的执行体。

口径
----
· 权威数据源 = `test/snapshots/skill_prompt_anchor.json` 的 `prompt[*].len`
  （与 ADR 判据 7 的「skill_prompt_anchor 重冻」同一口径）。
· 单位 = **字符数**。
· ⚠️ **只对 diagnosis 组设红线**，不对全项目最大组设——
  实测training(68,475) / beginner(64,167) 等组在 ADR 阶段一**之前就已超 53,907**
  （HEAD 值即超），拿它当全局红线会让判据一开局就红、且与本批无关。
  真正的判据语义是「**不得回涨**」（相对变化），不是「绝对值须小于某数」。
· **受控组 vs 对照组**：`MUST_NOT_GROW` 是「本批不该动」的组；
  `REDLINE` 是「本批允许增长但有上限」的组。

force 分支的覆盖缺口（A2 批补上）
--------------------------------
`_kDiagnosisSceneFirst` 的注入条件是
`l2Mode == diagnosis || ctx.forceDiagnosisSceneFirst`，而该 flag 由
「用户消息措辞是否触发诊断协议」决定（`chat_service.dart:1255`）、**与 l2Mode 无关**
⇒ 非 diagnosis 组也会注入它。
★ 原 13 个快照用例**全不带**该 flag ⇒ 该路径**零体积基线覆盖**。
A2 批已补 `beginner_p3_yuesheng_forceSceneFirst`（66,237 = 65,628 + 609），
并列入 `REDLINE` 受控（给它上限，而不是当对照组 —— 它本来就该随该块增长）。

常量级 prompt 体积读数面（T-20261025-03 §二 · B3b-0）
-----------------------------------------------------
上面所有段落量的都是 `buildSystemPromptV2` 的产物与消息序列。**以下三块常量
一份快照都没覆盖**，本段补上（数据源 = `test/snapshots/prompt_const_anchor.json`，
由 `test/services/prompt_const_anchor_test.dart` 运行时生成，非源码正则）：

· `kChunkSystemPrompt` —— >4000 字文本走的分块链 system prompt
  （`progressive_diagnosis.dart:589`）。此前 `test/` 对它只有「症候 ID 覆盖 /
  子串存在」断言，**零体积断言** ⇒ 任何增长无拦截。
· `chunkExceptionGuideBlock` —— 上者内嵌的例外指引表（库私有
  `_kChunkExceptionGuide`，同文件 `:406`）。**B3b-1 要改的就是它。**
· `kDiagnosisProtocolSuffix` —— 拼在诊断轮次**旁路 system 消息**上的协议文本
  （`chat_service.dart:227`；`T-20261024-13` 缺口 1 的对象）。
· `_kMergeOutputRequirement` —— 分块链 merge 输出要求常量（库私有，
  `progressive_diagnosis.dart`）。**2026-10-30 补守**（T-20261030-03，关闭
  24-06 登记缺口）：纯字面量无插值 ⇒ 源码字面量双钉（非快照通道，头注见 MERGE 节）。

**本段覆盖什么**：这三块常量的**字符数与字节指纹（FNV-1a 64）**是否变化、
是否超上限。等价于「体积与字节未变」这一条可判读。

★ 订正前方沿革：2026-10-24 第十二次条曾记「`kChunkSystemPrompt` −31 **不在本
脚本计量面内**」——那是**该批时的状态**。自本段起它已被覆盖，该句不再是当前事实，
但**保留原文不改**（沿革条目记的是当批读数，改了就成了伪史）。

**本段不覆盖什么**（如实声明）：
· 分块链的**行为**完全没有读数 —— 分块链 >4000 字真实语料实测 **0 条**
  （`T-20261025-03` §五 ①）⇒ 「例外表变长了」不等于「模型判得更准」；
· 不在计量面内的其它 prompt 常量（F-block×5、`manual_*.dart` 手册正文、
  `message_injector` 运行时注入段）仍无上限；
· 本段只证明静态度量，不证明「该常量真的被发送到模型」（生效性由
  `progressive_chunk_syndrome_coverage_test` 的接线断言负责）。

⚠️ **重冻纪律**：`prompt_const_anchor.json` 不重冻 ⇒ 本段读数恒为上次重冻时的
旧值（本脚本历史假绿即此形态，见上方 2026-10-06 条）。重冻后**必须**同步重钉
下方 `CONST_REDLINE` 并登记 `DECISIONS` 归因 —— 只重冻不重钉 ⇒ 红线变装饰。

用法
----
    python tool/check_prompt_volume.py            # 读数 + 判定
    python tool/check_prompt_volume.py --json     # 机器可读
退出码：0 = 通过；1 = 超红线。
"""

import io
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ── T-20261204-12（舰长 2026-12-04 §12）：注入面数值单一真源 pins.json ──────
# 判据**逻辑**一字不动，改的只是「这些数字从哪来」：原先 73 条人工手抄，现在取键。
# fail-closed：pins.json 缺键即抛，绝不回退默认值（静默回退 = 判据悄悄失效）。
_PINS_PATH = os.path.join(ROOT, 'pins.json')
with io.open(_PINS_PATH, encoding='utf-8') as _f:
    _PINS_DOC = json.load(_f)
_PINS = _PINS_DOC['pins']
_NON_EQ = _PINS_DOC['non_equality']
_DERIVED = _PINS_DOC['derived']
_MERGE_KEY = '_kMergeOutputRequirement'

# ── T-20261204-10 甲案：批准基线（不随 --write 重冻移动的人工批准上限）──────────
# 上限 REDLINE / CONST_REDLINE / MERGE_REDLINE 取本文件；pin 仍取 pins.json 对照。
# fail-closed：基线文件缺失 / 缺键 ⇒ 判红 rc=1，绝不回退读 pins 当上限、不记 SKIP。
_BASELINE_PATH = os.path.join(ROOT, 'tool', 'approved_baseline.json')
_BASELINE_ERROR = None
try:
    with io.open(_BASELINE_PATH, encoding='utf-8') as _bf:
        _BASELINE_DOC = json.load(_bf)
    if not isinstance(_BASELINE_DOC, dict):
        _BASELINE_ERROR = '基线根节点不是对象：%s' % _BASELINE_PATH
        _BASELINE_DOC = None
except FileNotFoundError:
    _BASELINE_ERROR = '批准基线文件不存在：%s' % _BASELINE_PATH
    _BASELINE_DOC = None
except (ValueError, OSError) as _be:
    _BASELINE_ERROR = '批准基线文件解析失败：%r' % _be
    _BASELINE_DOC = None


def _baseline_node(group, key):
    """取基线节点；返回 (node, err)。err 非空 = 文件不可用 / 缺组 / 缺键（fail-closed）。"""
    if _BASELINE_ERROR is not None:
        return None, _BASELINE_ERROR
    grp = _BASELINE_DOC.get(group)
    if not isinstance(grp, dict):
        return None, '基线缺组：%s' % group
    node = grp.get(key)
    if not isinstance(node, dict):
        return None, '基线缺键：%s.%s' % (group, key)
    return node, None


def _approved_len(group, key):
    node, _err = _baseline_node(group, key)
    if node is None:
        return None
    v = node.get('value')
    return v if isinstance(v, int) else None


def _approved_pair(group, key):
    node, _err = _baseline_node(group, key)
    if node is None:
        return None, None
    return node.get('value'), node.get('fnv')


def _pin(key):
    if key not in _PINS:
        raise KeyError(
            'pins.json 缺键：%s ⇒ 先跑 python tool/pins_derive.py --write' % key)
    return _PINS[key]


def _pin_len(key):
    return _pin(key)['len']


def _pin_pair(key):
    p = _pin(key)
    return (p['len'], p['fnv'])


def _pin_blocks(key):
    b = _pin(key).get('blocks')
    if not b:
        raise KeyError('pins.json 该键无 blocks 读数：%s' % key)
    return (b['len'], b['fnv'])
ANCHOR = os.path.join(ROOT, 'test', 'snapshots', 'skill_prompt_anchor.json')

# 舰长 2026-10-05 裁定的红线（= A2/A3 批落地后的实测值）
    # ★ 2026-10-16 第八次重贴实测值（各 +63，逐键对账见头注「红线沿革」
    # 第八次；方向 = W-19-B B 案范围说明一行（舰长批 R-027），不是新增预算）。
    # ★ 2026-10-18 第九次重贴实测值（各 +107：56230→56337 / 54447→54554；
    # 逐键对账 = 本批重冻 diff。方向 = §4-215 裁7② confidence 废除字段降级
    # 注释两处（syndrome_kb_content +107 内 / progressive_diagnosis 合并计入），
    # 舰长批 R-027「都批」——纯注释澄清，非新增预算）。
    # ★ 2026-10-20 第十次重贴实测值（各 +875：56337→57212 / 54554→55429；
    # 方向 = 治理续批第二批「路 α + 形态字段」进**单次链**——
    # ① 诊断输出规范增「干预价值（S3）三判据」段（359 字符正文 + 16 标题空行）
    # ② 增「形态字段（仅量形式症候评定）」段（260 + 19）
    # ③ JSON 格式块增 intervention_value / form_fact_count / form_structure 三行（198）
    # ④ 范围注改写净增 18（62→80）
    # 逐键对账合计 870 + 拼接换行 5 = 实测 875，两键同增同值互证；
    # 对照组 7 组实测 +0（本次改动只在 diagnosis 组专属面 _kIndexFooter）。
    # ⚠️ **本方向 = 新增 prompt 内容**（非「修缺陷回落」）——舰长 2026-10-20
    #   「都批」批准路 α 与形态字段（`DECISIONS §4-227`）；新增预算已获批准。
    # ★ 2026-10-24 第十二次重贴实测值（各 −15：57212→57197 / 55429→55414；
    # 方向 = T-20261024-07 症候命名统一去症（R-025/R-026 舰长批 §4-257 范围案 A），
    # diagnosis 组加载 skill coaching-actions-v2（派生表消费 v2ActionName ?? shortName），
    # 该 skill 内容随 registry 去症 −15 ⇒ 两组同降；逐键对账见头注「红线沿革」第十二次。
    # ⚠️ 本方向 = **删除字符**（非新增预算）：registry 39 条 name/shortName/
    #   v1ActionName 去「症」后缀，派生 6 注入面合计 −130。
    # ★ 2026-10-25 第十三次重贴实测值（diagnosis 两组各 +410：57197→57607 /
    # 55414→55824；force 组实测 +0 故不动；逐键对账见头注「红线沿革」第十三次）。
    # 方向 = B3a「撤销通道可判化」四处 prompt 注入（`skills_diagnosis_p3.dart`
    # P017 第三列替换 +132 + P016 新增行净 +138 + pending→仍报改写 +4
    # = writing-style +274；`syndrome_kb_content.dart` 诊断输出规范第 7 条下
    # 新增一行 +125 + uncertain→不进数组改写 +11 = syndrome-diagnosis-index +136），
    # 舰长 2026-10-25 00:33「全批」授权（`DECISIONS §4-263①`）。
    # ⚠️ 初稿曾要求模型输出 `uncertain` / `pending`——短链协议无此两字段，
    #    已按主理人裁定改用短链既有表达，本值为**修正后**实测。
    # ⚠️ `manual_3.dart` 去重 −126 落在**无红线上限的 user 侧判据块**，
    #   按 `§4-263③` **不得抵扣**本批增量。
    # ★ 2026-10-25 第十五次重贴实测值（三键各 +33：57607→57640 / 55824→55857 /
    # 66296→66329；逐键对账见头注「红线沿革」第十五次）。
    # 方向 = T-20261024-16 L1 声明改写（skills_l1_core_p2.dart:123，净 +33
    # 字符）——teaching-strategy 是 L1 常驻，进每条 system prompt，
    # 故受控三组与对照组 7 组同增同值互证。
    # ★ 2026-10-28 第十六次重贴实测值（diagnosis 两组各 −43：57640→57597 /
    # 55857→55814；force 组 66329 不动 —— force 场景不加载 L2 诊断索引）。
    # 方向 = B 包「P022 退出单章短链面」（R-027 舰长 2026-10-28「都批」）：注入点
    # 剔除 `| P022 |` 索引行（42 字符 + 行间 \n = 43），库常量保留行。
    # ★ 2026-10-30 第十七次重贴实测值（diagnosis 两组各 +107：57597→57704 /
    # 55814→55921；force 组 66329 不动 —— force 场景不加载 L2 诊断索引）。
    # 方向 = T-20261024-05 批2「excluded 字段全链」：① index JSON 示例 syndromes
    # 数组后增 excluded 行（2 空格缩进，+63）+ 伪问题段末句批 B 改写（净 +44）=
    # syndrome-diagnosis-index skill 指纹 6213→6320（+107）；逐键对账见头注第十七次。
    # 对照组 7 组实测 +0（git diff 证明只动 diagnosis 两组 + syndrome-diagnosis-index）。
    # ★ 2026-10-31 第十八次重贴实测值（REDLINE 本表序列第十八次 = 头注全局
    # 「红线沿革」**第二十二次**；三键各 **下移**：57704→57680（−24）/
    # 55921→55897（−24）/ 66329→66306（−23））。
    # 方向 = T-20261024-17「硬编码正文去症」清扫（R-027 舰长「都批」`§4-407`）：
    # `lib/` 170 处 / 20 文件删末字「症」，派生注入面（L2 索引 + coaching-actions-v2
    # + training-templates-index + 手册）随之下移。⚠️ **删除字符，非额度回收** ——
    # 本表只钉 len（无 fnv），下移后的线仍等于**当下实测**（pin==actual，余量 +0）。
    # ★ 2026-10-31 第十九次重贴实测值（REDLINE 本表序列第十九次 = 头注全局
    # 「红线沿革」**第二十三次**）：diagnosis 两组各 **下移 −42**
    # （57680→57638 / 55897→55855），force 组 **不动**（66306 实测零漂移 ——
    # force 场景既不加载 v2 也不加载 L2 索引，是本批的天然负对照）。
    # 方向 = T-20261031-11 件①「P031 退出诊断注入面」（索引面 −59）**叠加**件③④
    # 改序使 `coaching-actions-v2` +17 ⇒ 净 −42。⚠️ 两组净降**不是**删除字符的全部：
    # −59 与 +17 方向相反，只报 −42 会把「上移的那一面」藏掉 ⇒ 逐键对账见头注第二十三次。
    # ⚠️ 本批 +17 的四组（training / advanced_sensei / advanced_p4 / outline）
    # **不在** `MUST_NOT_GROW` 名单内，也不在 REDLINE 内 ⇒ 无上限看守（见头注更正）。
    # ★ 2026-10-31 第二十次重贴实测值（REDLINE 本表序列第二十次 = 头注全局
    # 「红线沿革」**第二十四次**）：diagnosis 两组各 **下移 −41**
    # （57638→**57597** / 55855→**55814**），force 组 **不动**（66306 实测零漂移 ——
    # force 组 `loadedSkillIds` 不含 `coaching-actions-v2`，是本批的天然负对照）。
    # 方向 = T-20261031-17「P031 的 v2 动作映射表行退出注入面」（R-027 舰长 2026-10-31
    # 23:4x「全部批准，按稿执行」；报批稿
    # `.ai/reports/2026-10-31-报批稿-31-17-F9-P031退出v2映射表.md` §2.0）：
    # **注入点**（`skill_dispatcher.dart` 的 `chunks.add`）剔除不可诊断症候的
    # v2 动作映射表行（行本体 40 字符 + 行间 \n 1 = 41），**库常量逐字节不动**
    # （`skillContent['coaching-actions-v2']` 仍 3847 / 46dec3e2b4b76fd）。
    # ⚠️ 本批是**删除字符**，**不是额度回收** —— 本表是等值钉，下移后仍等于当下实测
    # （pin==actual，余量 +0）；不动库常量 ⇒ 不撞 R-027 铁律 5。
    # ★ 2026-11-02 第二十一次重贴实测值（diagnosis 两组各 **+23**
    # （57597→**57620** / 55814→**55837**），force 组 **不动**（66306 实测零漂移 ——
    # force 场景不加载 L2 诊断索引，是本批的天然负对照））。
    # 方向 = T-20261102-01 B1c 批 1（改动 1+3 · R-027 舰长 2026-11-02 23:21「都批」）：
    # 改动 1 使 syndrome-diagnosis-index 指纹 6320→6343（+23）随 L2 索引进两组；
    # 改动 3 使 training-templates-index 2682→2705（+23）进 training 组（无红线上限，
    # 不在本表）。等值钉 pin==actual，余量 +0。
    # ★ 2026-11-11 第二十六次重贴实测值（diagnosis 两组各 **+999**
    # （57620→**58619** / 55837→**56836**），force 组 **不动**（66306 实测零漂移）、
    # BYPASS 三面 9921×3 **不动** —— 天然负对照全绿）。
    # 方向 = T-20261110-12 批三·稿 B（10 新动作 A017-A026 + A001 v2 方法句 +
    # A013/A016 适用行 + 映射表 11 行 · 舰长 2026-11-11「都批」）。
    # ⚠️ 稿 B E2 预测 +1321（拟 58941/57158）与实测 +999 相差 −322 ⇒ 以实测重钉，
    # 未照抄 E2（铁律 3）。等值钉 pin==actual，余量 +0。
    # ★ 2026-11-15 第二十七次重贴（三组同 **−16**）：`T-20261115-05` 注入面释放批。
    # 方向 = 舰长 2026-11-15「别再让套话占据输出内容和回复内容」+ `§4-196` 变更登记。
    # 两处改动：① `skills_reply_voice.dart:28` 可照抄示范句 → 原则型指令（+3）；
    # ② `skills_l1_core_p2.dart:125` 删已废除的 `confidence ≥ 0.6` 门槛（−19）。
    # 净 −16，受控组三键实测同幅 −16（逐键对账，非整表刷值）。
    # ⚠️ **删除字符，非额度回收**；等值钉 pin==actual，余量 +0。
    # 值来源 = UPDATE_SNAPSHOTS=true flutter test test/services/skill_prompt_anchor_test.dart
    # 写模式重建 `test/snapshots/skill_prompt_anchor.json` 后本脚本读取。
    # ★ 2026-12-04 第二十八次重贴（diagnosis 两组各 **+17**：58603→**58620** /
    #   56820→**56837**），force 组与其余组**不动**（实测零漂移）。
    #   方向 = `T-20261204-08` A003 五问法方法句改写为「3 必答 + 2 进阶」，
    #   与学员面 `action_learner_notes.dart` A003 howTo 同源。两组各 +17 逐键对账，
    #   与 skillContent[coaching-actions-v2] 4886→4903 同源（同 +17，互证）。
    #   ⚠️ 本方向 = **新增字符**（把「读者在等什么」换成「读者现在最不想看到什么发生」），
    #   属 R-027 文案面；本条已在报批稿
    #   `.ai/reports/2026-12-04-报批稿-登记项T05编号与T08五问.md` 登记，
    #   按舰长 2026-12-04「照着推荐来就行」施工，**未取得逐字批复**（回执内已注明）。
    #   ⚠️ 该报批稿 §6.3 曾断言「红线零漂移」是**错的** —— 它只核了
    #   `CONST_REDLINE` 三键，漏了本表 diagnosis 两组，施工期订正。
    #   等值钉 pin==actual，余量 +0。
    # ★ A2 批新增：force=true 用例。609 = _kDiagnosisSceneFirst 全块长度
    # （66,237 − 65,628），是 A2 批实测的「该块在非 diagnosis 组里的真实体积」。
    # 2026-10-06 随甲-1 上移 +111（66,237 → 66,348）。
    # ★ 2026-10-14 重贴 66296：甲-1 后某批已实际回落至 66270 未贴线（存量
    #   漂移，非本批造成），2a 对齐 +26 ⇒ 66296。方向 = 下调收紧，贴实测。
    # ★ 2026-10-25 第十五次重贴 66329：T-20261024-16 L1 声明改写（L1 常驻
    #   进每组，净 +33），逐键对账见头注「红线沿革」第十五次。
    # ★ 2026-10-31 第十八次重贴 66306（−23）：T-20261024-17 去症清扫随 L1 常驻面
    #   同降（本表序列第十八次 = 头注全局第二十二次）。⚠️ 第十五次注释里的
    #   「66329 不动」已随本行失效，保留作沿革。
    # ★ 2026-11-15 第二十七次重贴 **66290**（−16）：随 `T-20261115-05` 注入面释放
    #   （L1 常驻面同降；本表序列第二十七次）。⚠️ 第十八次的「66306 不动」已失效，
    #   保留作沿革。**删除字符，非额度回收**。
_REDLINE_KEYS = ['diagnosis_yuesheng', 'diagnosis_p1_yuesheng', 'beginner_p3_yuesheng_forceSceneFirst']
# T-20261204-10 甲案：上限取批准基线 approved_baseline.json（不随重冻移动）；
# pin 仍取 pins.json，仅作「基线滞后」WARN 对照，不再充当上限。
REDLINE = {k: _approved_len('redline', k) for k in _REDLINE_KEYS}
# 对照组：这些组本批不应增长（beginner 组不涉及新症候）
MUST_NOT_GROW = [
    'beginner_gentle', 'beginner_yuesheng', 'beginner_sensei',
    'beginner_p1_yuesheng', 'beginner_p3_yuesheng', 'beginner_p4_yuesheng',
    'none_p0_yuesheng',
]


def _pin_verdict(out, key, act, lim, word):
    """体积红线/上限的**两道**判据：① 超限（act > lim）② 钉表脱钩（act != lim）。

    ★ 为什么必须两条、且必须分开报（T-20261026-01 · pin == actual）
      旧判据只有 `act <= lim` ⇒ 把上限**抬到实测值之上**（1583 → 1584）时
      **rc=0 且打印「余量 +1 OK」**（柯有据 M6 实测，主理人独立复现）
      ⇒ 红线变成「可协商」，「重冻 ⇒ 同批重钉」这条联动失去牙齿。
      两个方向的病因**相反**，合成一句话就归因不了（§4-296 同族教训）：
        act > lim = 内容涨了、没重钉
        act < lim = 上限被抬高了 / 未贴实测（§4-159「贴实测不留余量」）

    ★ 为什么现在加不会假红：三张表实测 **17 项余量全 +0**
      （`python tool/check_prompt_volume.py`，2026-10-28）⇒ 等式与旧判据等价。

    返回 (ok, tag)：ok 保持旧语义（未超限）；tag 用于打印，区分三态。
    """
    if act > lim:
        out['violations'].append('%s: %d > %s %d（超 %d）'
                                 % (key, act, word, lim, act - lim))
        return False, '★超%s' % word
    if act < lim:
        out['violations'].append(
            '%s: 上限 %d ≠ 实测 %d（余量 %+d）⇒ 钉表与实测脱钩：'
            '抬线或未重钉（pin==actual，T-20261026-01）'
            % (key, lim, act, lim - act))
        return True, '★%s≠实测' % word
    return True, 'OK'


def _baseline_verdict(out, key, act, approved, pin, word):
    """T-20261204-10 甲案：actual 对**批准基线** approved；pin 仅作滞后对照。

    判据三条（不动 `_pin_verdict` 既有三态语义，本函数是新增通路）：
      ① actual > approved ⇒ 记入 violations ⇒ rc=1（红），点名键名与差值；
      ② actual ≤ approved 且 approved ≠ pin ⇒ WARN 不阻断（warnings，不进
         violations）：合法重冻后基线本就该由人补批；
      ③ 其余 OK。
    返回 (ok, tag)。
    """
    if act > approved:
        out['violations'].append('%s: %d > 批准基线 %d（超 %d）'
                                 % (key, act, approved, act - approved))
        return False, '★超%s' % word
    if approved != pin:
        msg = ('%s: 基线滞后：approved(%d) ≠ pin(%d)，待人工补批（不阻断）'
               % (key, approved, pin))
        out.setdefault('warnings', []).append(msg)
        print('  ⚠ ' + msg)
    return True, 'OK'


def _baseline_pair_verdict(out, key, act, approved_pair, pin_pair, word,
                           design_note=''):
    """成对表（len+fnv）的基线判据：len 比基线，pair 整体比对 pin 出 WARN。

    [design_note] 只拼进 WARN 提示串，**不参与任何判定**（2026-12-21 舰长令：
      浮动基座下「approved 留 N=11 基座值、pin 记新值」是设计内输出，
      须在行文里标出 `[浮动基座·设计内]`，好和真异常（真的漏补批）一眼分开）。
    """
    approved_lim, approved_fnv = approved_pair
    pin_lim, pin_fnv = pin_pair
    if act > approved_lim:
        out['violations'].append('%s: %d > 批准基线 %d（超 %d）'
                                 % (key, act, approved_lim, act - approved_lim))
        return False, '★超%s' % word
    if (approved_lim, approved_fnv) != (pin_lim, pin_fnv):
        msg = ('%s: 基线滞后：approved(%d/%s) ≠ pin(%d/%s)，待人工补批（不阻断）%s'
               % (key, approved_lim, approved_fnv, pin_lim, pin_fnv,
                  (' ' + design_note) if design_note else ''))
        out.setdefault('warnings', []).append(msg)
        print('  ⚠ ' + msg)
    return True, 'OK'


def _audit_baseline(out):
    """fail-closed 审计：基线文件不可用 / 任一所控键缺键或形态错 ⇒ 记 violation。

    不回退读 pins 当上限、不记 SKIP。返回 True = 基线可用。
    """
    ok = True
    if _BASELINE_ERROR is not None:
        out['violations'].append(
            '批准基线 fail-closed：%s（不回退读 pins 当上限、不 SKIP）' % _BASELINE_ERROR)
        return False
    for k in _REDLINE_KEYS:
        node, err = _baseline_node('redline', k)
        if err is not None or not isinstance(node.get('value'), int):
            out['violations'].append(
                '批准基线缺键/形态错：redline.%s（%s）'
                % (k, err or 'value 非 int'))
            ok = False
    for k in _CONST_REDLINE_KEYS:
        node, err = _baseline_node('const', k)
        if err is not None or not isinstance(node.get('value'), int) \
                or not isinstance(node.get('fnv'), str):
            out['violations'].append(
                '批准基线缺键/形态错：const.%s（%s）'
                % (k, err or 'pair 形态错（value int / fnv str）'))
            ok = False
    node, err = _baseline_node('merge', _MERGE_KEY)
    if err is not None or not isinstance(node.get('value'), int) \
            or not isinstance(node.get('fnv'), str):
        out['violations'].append(
            '批准基线缺键/形态错：merge.%s（%s）'
            % (_MERGE_KEY, err or 'pair 形态错（value int / fnv str）'))
        ok = False
    return ok


def main():
    if not os.path.exists(ANCHOR):
        print('[FAIL] 锚点快照不存在：%s' % ANCHOR)
        print('       先跑 UPDATE_SNAPSHOTS=true flutter test '
              'test/services/skill_prompt_anchor_test.dart')
        return 1

    d = json.load(io.open(ANCHOR, encoding='utf-8'))
    prompt = d.get('prompt')
    if not isinstance(prompt, dict) or not prompt:
        print('[FAIL] 快照里没有 prompt 组 —— 口径变了？先核实再改本脚本')
        return 1

    #正对照：至少能读到若干组，且都带int len
    lens = {k: v.get('len') for k, v in prompt.items()}
    bad = [k for k, v in lens.items() if not isinstance(v, int)]
    if bad:
        print('[FAIL] 这些组缺 int型 len：%s' % bad)
        return 1
    if len(lens) < 5:
        print('[FAIL] 只读到 %d 组 ⇒ 扫描面过窄（正对照未过）' % len(lens))
        return 1

    out = {'redline': REDLINE, 'actual': {}, 'violations': [], 'warnings': []}

    # T-20261204-10 甲案：批准基线 fail-closed（缺文件/缺键 ⇒ 红，不回退 pins、不 SKIP）。
    if not _audit_baseline(out):
        print('[FAIL] 批准基线不可用（fail-closed，不回退 pins 当上限、不 SKIP）')
        for v in out['violations']:
            print('  - ' + v)
        return 1

    print('=== 受控组（允许增长·有上限；上限来源：tool/approved_baseline.json 批准基线）===')
    for k, approved in sorted(REDLINE.items()):
        act = lens.get(k)
        if act is None:
            print('  %-24s ★快照中无此组' % k)
            out['violations'].append('%s: 快照缺该组' % k)
            continue
        out['actual'][k] = act
        pin = _pin_len('skill_prompt.prompt.' + k)
        _, tag = _baseline_verdict(out, k, act, approved, pin, '红线')
        print('  %-24s %6d  基线 %6d  余量 %+6d  %s'
              % (k, act, approved, approved - act, tag))

    print('\n=== 对照组（本批不应增长）===')
    for k in MUST_NOT_GROW:
        act = lens.get(k)
        if act is None:
            print('  %-24s ★快照中无此组' % k)
            continue
        # 这些组的红线取「阶段一之前的 HEAD 值」——
        # 用 2026-10-05 实测的 HEAD 读数钉住，避免本脚本自己漂移。
        base = MUST_NOT_GROW_BASE.get(k)
        if base is None:
            if k in _CEILING_SET:
                # T-20261205-03：批准基线缺键 ⇒ fail-closed 判红，不回退 pins。
                out['violations'].append(
                    '%s: ceiling 批准基线缺键（approved_baseline.json fail-closed）' % k)
                print('  %-24s ★批准基线缺键（fail-closed）' % k)
            else:
                print('  %-24s %6d  （无基线，仅读数）' % (k, act))
            continue
        # T-20261205-03：approved 与 pin 现值不一致 ⇒ WARN 不阻断
        # （沿用 T-20261204-10 已批口径：pin 仅作滞后对照，不阻断）。
        if k in _CEILING_SET:
            _pin_lim = next(
                (v['limit'] for kk, v in _NON_EQ.items()
                 if kk.split('skill_prompt.prompt.')[-1] == k
                 and v['kind'] == 'ceiling'), None)
            if _pin_lim is not None and _pin_lim != base:
                out.setdefault('warnings', []).append(
                    '%s: 基线滞后：approved(%d) ≠ pin(%d)，待人工补批（不阻断）'
                    % (k, base, _pin_lim))
        ok = act <= base
        print('  %-24s %6d  基线 %6d  %+6d  %s'
              % (k, act, base, act - base, 'OK' if ok else '★增长'))
        if not ok:
            out['violations'].append('%s: %d > 基线 %d（增长 %d）'
                                     % (k, act, base, act - base))

    # U5（§4-265）：旁路系统注入面 —— 此前零上限，现按实测钉值
    _check_bypass(out)

    # T-20261025-03 §二（B3b-0）：buildSystemPromptV2 之外的常量 —— 分块链 +
    # 例外表 + 协议 suffix。数据源是独立快照（运行时切片，非源码正则）。
    _check_consts(out)

    # T-20261030-03：merge 输出要求常量永久看守（源码字面量 len+fnv 双钉）。
    _check_merge_requirement(out)

    # T-20261025-07：空壳基线形态网（族内全零 len + 非空 fnv ⇒ fail）。
    _check_hollow_families(out)

    # T-20261024-13 缺口 1：注入后的 user 消息面 —— 有指纹、此前无上限。
    _check_user_face(out)
    # ADR-0009：整条只作松上限；**主量**在这里（按段）。
    _check_user_face_segments(out)

    # A 块 Q1（报批稿 2026-10-25）：覆盖扫描 —— 以快照为遍历面，反查
    # 「有 injection 却无上限 / 无 injection 却乱钉」。_check_user_face 只遍历
    # 钉表键，看不见钉表外的 user 消息；本调用补这个方向（仍在本道内，不加道数）。
    _check_user_face_coverage(out)

    # T-20261027-05 A1：附件面（`contentBlocks`）—— `len` 测不到附件，
    # 只钉文本等于「附件可无限长、可换内容不报」。双向覆盖，不加道数。
    _check_user_blocks(out)

    # T-20261027-05 A2：分块链 user 消息（章节正文）—— 快照外最大的一处
    # 注入面，此前零读数。形状钉 + 双向覆盖，仍在本道内、不加道数。
    _check_chunk_user(out)

    if '--json' in sys.argv:
        print('\n' + json.dumps(out, ensure_ascii=False, indent=2))

    if out.get('warnings'):
        print('[WARN] %d 项基线滞后（approved≠pin，待人工补批，不阻断）：'
              % len(out['warnings']))
        for w in out['warnings']:
            print('  - ' + w)

    print('')
    if out['violations']:
        # 文案刻意不用「超限」：violations 里混着四类病因（超限 / 上限≠实测 /
        # fnv 不符 / 结构自检），只用「超限」会把「上限被抬高」也报成「超限」——
        # 那是**方向相反**的误归因（T-20261026-01 加牙时一并订正）。
        print('[FAIL] %d 项不合规（超限 / 上限≠实测 / 指纹不符 / 结构自检）：'
              % len(out['violations']))
        for v in out['violations']:
            print('  - ' + v)
        return 1
    print('[OK] 受控组均未超批准基线，对照组零增长（基线滞后项见上方 WARN，不阻断）')

# 对照组基线 = **最近一次锚点重冻时的实测值**（读数变了就贴新值，理由见头注）。
#
# ⚠️ 沿革（两种「不上移」的理由必须分开看，否则会误抄）：
#· 2026-10-05 A2/A3 批：**刻意不上移** —— 实测那 6 个 beginner 组 + none_p0
#   **逐个不变**（扩写的 _kDiagnosisSceneFirst 只在 `force=true` 时进非 diagnosis 组，
#   而对照组 6 个用例都没设该 flag）⇒ 上移反而会**放松**对照，属越界。
# · 2026-10-06 甲-1 批：**必须上移** —— 锚点实测七个对照组**每个都 +111**
#   （`_kPromptBoundary` 的让位条款进了每一条 system prompt）
#   ⇒ 不上移会让本脚本下次跑就**永久红**，判据退化成装饰。
#
# ⇒ 区分点不是「改动该不该做」，而是「**读数有没有变**」（§4-159）。
    # ★ 2026-10-14 第七次重贴（7 组各 +26，逐键对账见头注「红线沿革」第七次；
    # 来源 = 3423d0c1 的 skills_l1_core_p2:326 收敛语义对齐——L1 常驻进每组）。
    # ★ 2026-10-25 第十五次重贴（7 组各 +33，与 REDLINE 三键同值互证；
    # 来源 = T-20261024-16 skills_l1_core_p2.dart:123 L1 声明改写——
    # L1 常驻进每组，整行含缩进 105→138 字符）。逐键对账见头注第十五次。
_CEILING_KEYS = [
    k.split('skill_prompt.prompt.')[-1]
    for k, v in _NON_EQ.items() if v['kind'] == 'ceiling'
]
_CEILING_SET = set(_CEILING_KEYS)
# T-20261205-03（舰长 2026-12-05 批甲）：对照组 7 条上限改读批准基线
# `tool/approved_baseline.json` 的 `ceiling` 段 —— 该段 `note` 声明「不随重冻移动」，
# 而此前这 7 条仍从 `pins.non_equality.*.limit` 取数 ⇒ `pins_derive.py --write`
# 重冻时 limit 跟着动 =「重冻即抬线」。`actual` 通路不动。
# fail-closed：缺键即记 violation（绝不回退读 pins 当上限）。
MUST_NOT_GROW_BASE = {k: _approved_len('ceiling', k) for k in _CEILING_KEYS}


# ─────────────────────────────────────────────────────────────
# 旁路系统注入面（U5 裁定 · `DECISIONS §4-265`）
#
# ★★ 名称订正：此前各方（含本脚本头注 :131）称之为「**user 侧**注入面」，**实测为误称**。
#   三例诊断快照里该块是 **role=system 的独立消息**（`message_sequence[...][1]`）；
#   role=user 的那条是**学员正文**（22 / 1583 字符）。
#   ⇒ 真名 = **旁路系统注入面** = `buildSystemPromptV2` 之外的 system 消息。
#   ⇒ 若按误称去设上限，卡住的会是**学员正文**（3000–4000 字是正常输入，U1），
#     而不是判据块 —— 方向完全反了。
#
# 覆盖范围（如实声明：**不是全覆盖**）：
#   · 钉值 = 首轮判据块（`buildFirstRoundCriteriaBlock`，B3b 要增长的就是它）；
#   · 同面另两条 system 消息（148 / 290）**只登记读数、不钉值** —— 它们没有明确
#     的变化来源，钉了只会变成噪声性红灯。这是已知的不完整覆盖，不是遗漏。
# ─────────────────────────────────────────────────────────────
MSG_SEQ = os.path.join(ROOT, 'test', 'snapshots', 'message_sequence_anchor.json')

# 五段读数的独立快照（ADR-0009 · T-20261024-13 A 块）。
# 不塞进 message_sequence_anchor.json：那份的顶层键集合受「双向键集合判据」
# 看守，加新键要动 fail-closed 判据 ⇒ 另立文件，零改动旧判据。
MSG_SEQ_SEGMENTS = os.path.join(
    ROOT, 'test', 'snapshots', 'injection_segments_anchor.json')

# 分块链 user 消息的形状快照（T-20261027-05 A2）。
# 分块链装的是**章节正文**，与 chat_service 边界是两条装配路径 ⇒ 单独一份快照，
# 由 `test/services/chunk_message_anchor_test.dart` 走生产同一条
# `splitContent → buildChunkMessages` 实测写出（非源码字面量推算）。
CHUNK_MSG = os.path.join(ROOT, 'test', 'snapshots', 'chunk_message_anchor.json')

# 键 = `快照名[消息下标]`；值 = 实测字符数（贴实测、余量 +0）。
# 三例同块 ⇒ 三值必须相等，且有结构断言兜底（见 _check_bypass）。
#
# ★ 2026-10-28 第二十二次重贴实测值（`T-20261027-01` H11 B+C · `DECISIONS §4-359`）：
#   9,327 → **9,397**（三例同 Δ **+70**），fnv `66bcfe33cd8df033` → `51e1c8edabd233fa`。
#   来源：手册 P003 词条正文（`syndrome_kb_content_manual_1.dart:223`）单行内两处改动 ——
#   删「章节标题」（短链只注入 `chapter.content`，标题是独立列 ⇒ 无从观测的豁免）+
#   给「与此同时/而另一边」加**可辨感知者**限定（消除与 `:207` 交叉剪辑判据的同词互斥）。
#   同批：`l3_entry_anchor.json` 的 `syndrome.P003` 2,634 → 2,704（同一 +70）。
#   本表只钉 len（不钉 fnv）；fnv 差异由 `message_sequence_anchor.json` 看守。
#
# ★ 2026-10-28 第二十三次重贴实测值（`T-20261028-06` A 包 · R-027 舰长「都批」）：
#   9,397 → **9,600**（三例同 Δ **+203**）。来源 = P034 五条「不判」逐字追加到首轮
#   判据块末尾（176 字符清单行 + 23 字符标题 + 4 字符分隔 = 203）。
#   未改 header（「以下四条」仍指前四段整段判据）；P034 被用户关闭时不注入。
# ★ 2026-10-30 第二十四次重贴实测值（`T-20261029-05` 短链 FID 同形误伤收窄批 ·
#   R-027 舰长批）：9,600 → **9,687**（三例同 Δ **+87**，逐字吻合手册三行改字总量）。
#   来源 = L3 手册 P003 段（syndrome_kb_content_manual_1.dart :221/:242/:251 原位改字）
#   流入首轮判据块注入面。⚠️ 本批红因 = 门 2 msgseq 锚点抓到 8 处漂移才发现：
#   钉表读的是快照、快照与钉表互相一致即绿，派生量型漂移对本脚本不可见（L-26）。
# ★ 2026-10-31 第二十五次重贴实测值（`T-20261024-17` 去症清扫 · R-027 舰长「都批」
#   `DECISIONS §4-407`，头注全局「红线沿革」**第二十二次**）：9,687 → **9,682**
#   （三例同 Δ **−5**）。来源 = 首轮判据块注入面里 5 处硬编码旧名（末字「症」）
#   随正文清扫下移。⚠️ **删除字符，非额度回收**；本表只钉 len，下移后仍 pin==actual。
# ★ 2026-11-02 第二十六次重贴实测值（T-20261102-01 B1c 批 2 · R-027 舰长
#   2026-11-02 23:21「都批」）：9,682 → **9,921**（三例同 Δ **+239** =
#   manual P018 段改动 2 正文 +238〔触发信号行尾追加 103 + 例外三段 bullet 135〕
#   + 例外 bullet 行装配换行 1）流入首轮判据块旁路 system 注入面。
#   值来源 = UPDATE_SNAPSHOTS=true 重冻 message_sequence_anchor 后实测（fnv
#   4d3657e6dac2756b，五诊断 case 同值互证）；本表只钉 len，pin==actual。
# ★ 2026-11-15 第二十七次重贴实测值（`T-20261113-02` B1 · R-027 舰长 20:5x「都批」）：
#   9,921 → **12,921**（三例同 Δ **+3,000**）。来源 = 分块链例外表**整表 33 行**
#   经 `_firstRoundExceptionGuide` 注入首轮判据块末尾（2,998 码元 + 2 字符空行接缝）。
#   ★ 与前二十六次不同：这次是「**跨链搬入**」，不是手册正文或本块自身改字 ——
#   注入口 `buildChunkExceptionGuide()` **零复制**读 `kChunkExceptionGuideLines`
#   （分块链同一真源）⇒ 改真源时两链同变、本值必须同批重钉（报批稿 §9 失效条件 3）。
#   值来源 = 探针实拼（`buildFirstRoundCriteriaBlock()` 实调，len 12,921）+ 重冻后
#   五例互证（fnv 37928bbcd0babc9a，`[1]` 全部同值）。
#   ⚠️ 快照里承载该块的 case 是 **5 个**（p1/p2 各两条 + fulltext），本表只钉 3 个 ——
#   与历次一致的不完整覆盖（另两 case 无明确变化来源，见上方「只登记读数不钉值」口径）。
_BYPASS_KEYS = ['p1_yuesheng_diagnosis[1]', 'p2_yuesheng_diagnosis[1]', 'p2_yuesheng_diagnosis_fulltext[1]']
BYPASS_REDLINE = {k: _pin_len('message_sequence.' + k) for k in _BYPASS_KEYS}


def _resolve_msg(d, key):
    """`case[i]` → 该条消息 dict；解析不到返回 None。"""
    if '[' not in key or not key.endswith(']'):
        return None
    name, idx = key[:-1].split('[')
    seq = d.get(name)
    if not isinstance(seq, list):
        return None
    try:
        i = int(idx)
    except ValueError:
        return None
    if i >= len(seq):
        return None
    return seq[i]


def _check_bypass(out):
    """旁路注入面：逐键比红线 + 三条结构自检（防「索引漂移后静默量错东西」）。"""
    print('\n=== 旁路系统注入面（U5 · 非 buildSystemPromptV2 的 system 消息）===')
    if not os.path.exists(MSG_SEQ):
        # fail-closed：与门禁 18 对缺失快照的口径一致（缺失 = 事故，不是常态）
        print('  ★快照缺失：%s' % MSG_SEQ)
        out['violations'].append('message_sequence 快照缺失 ⇒ 旁路面不可判')
        return
    d = json.load(io.open(MSG_SEQ, encoding='utf-8'))

    seen = {}
    for key, lim in sorted(BYPASS_REDLINE.items()):
        msg = _resolve_msg(d, key)
        if msg is None:
            print('  %-40s ★快照中无此路径' % key)
            out['violations'].append('%s: 快照缺该路径' % key)
            continue
        act = msg.get('len')
        role = msg.get('role')
        if not isinstance(act, int):
            print('  %-40s ★缺 int 型 len' % key)
            out['violations'].append('%s: 缺 int 型 len' % key)
            continue
        seen[key] = act
        out.setdefault('bypass_actual', {})[key] = act
        _, tag = _pin_verdict(out, key, act, lim, '红线')
        print('  %-40s %6d  红线 %6d  余量 %+6d  %s'
              % (key, act, lim, lim - act, tag))
        # 结构自检①：该块必须是 system（名称订正的依据；若迁到 user 侧即口径变了）
        if role != 'system':
            print('  %-40s ★role=%s（应为 system）' % (key, role))
            out['violations'].append(
                '%s: role=%s 应 system ⇒ 旁路面定义已失效，须先核装配再改本脚本'
                % (key, role))

    # 结构自检②：同一块在三个 case 里必须等长（不等 ⇒ 下标指向了别的东西）
    if len(set(seen.values())) > 1:
        detail = ', '.join('%s=%d' % (k, v) for k, v in sorted(seen.items()))
        print('  ★三例同块长度不一致：%s' % detail)
        out['violations'].append('旁路块三例不等长（%s）⇒ 下标漂移' % detail)

    # 结构自检③：读数下限（防「量到一条近乎空的消息也判绿」）
    for k, v in seen.items():
        if v < 1000:
            print('  %-40s ★%d 字符，低于 1000 下限' % (k, v))
            out['violations'].append('%s: %d 字符低于下限 1000 ⇒ 疑量错对象'
                                     % (k, v))


# ─────────────────────────────────────────────────────────────
# 常量级 prompt 体积（T-20261025-03 §二 · B3b-0 · L0 读数面）
#
# 覆盖范围与不覆盖范围见模块头注「常量级 prompt 体积读数面」段。
# 数据源 = 独立快照，由 `test/services/prompt_const_anchor_test.dart` 在**运行时**
# 从 `kChunkSystemPrompt` 里切片生成 —— 不读源码文件做正则（源码文本 ≠ 运行时
# 注入字节，两者会在生成代码 / 转义变化时分家）。
# ─────────────────────────────────────────────────────────────
CONST_ANCHOR = os.path.join(ROOT, 'test', 'snapshots', 'prompt_const_anchor.json')

# 键 → (len 上限, 冻结时的 fnv)。**贴实测、余量 +0**。
# 沿革：2026-10-25 首次钉值（B3b-0，本批零 prompt 改动 —— 三值均为 HEAD 实测，
#       不是新增预算）。逐值来源 = `UPDATE_SNAPSHOTS=true flutter test
#       test/services/prompt_const_anchor_test.dart` 的写模式输出：
#         kChunkSystemPrompt        len=5562 fnv=6964d2b095cc197b
#         chunkExceptionGuideBlock  len=2544 fnv=11cd34270acab7f
#         kDiagnosisProtocolSuffix  len=977  fnv=609c7814d5bcc86d
#       ⚠️ 任务卡事实表称 suffix 为 1,157 字符，**实测为 977**（两路独立测量：
#          Dart 运行时 `String.length` + 源码字面量拼接解析，均 977；git 史
#          613 → 826 → 977 三档，从未出现 1,157）⇒ 以实测钉值，卡内数字待订正。
# ★ 2026-10-26 第十六次重贴实测值（kChunkSystemPrompt 5562→5470 −92 ·
#    chunkExceptionGuideBlock 2544→2452 −92；suffix 977 不动）：
#    方向 = T-20261025-05 批一a 删 P011/P012 两条例外行（`_kChunkExceptionGuide`，
#    舰长 2026-10-25 00:33「全批」授权 `DECISIONS §4-263`，修正类）——57+33=90
#    字符 + 2 换行 = −92，两键同减同值互证；逐键对账见头注「红线沿革」第十六次。
#    ⚠️ 卡 §三 预期 5472/2454（按 −90 算）吞了 2 个换行，以运行时打印 −92 为准。
# ★ 2026-10-26 第十七次重贴实测值（kChunkSystemPrompt 5470→5558 +88 ·
#    chunkExceptionGuideBlock 2452→2540 +88；suffix 977 不动）：
#    方向 = T-20261025-03 B3b-1「10 条须指认改写」（`_kChunkExceptionGuide`，
#    舰长已批 · 报批稿 `.ai/reports/2026-10-26-报批稿-B3b1-10条须指认.md` §2），
#    归类**新增类**：10 条例外行由「场景清单」改为「须指认 + 指不出即不成立」。
#    两键同增同值互证（装配式 `$_kChunkExceptionGuide` 在
#    `progressive_diagnosis.dart:580` 只出现 1 次，两侧分隔符固定）。
#    逐键对账（old→new，不含换行）：P008 82→82 (+0) · P023 82→77 (−5) ·
#    P024 77→87 (+10) · P025 72→100 (+28) · P026 76→70 (−6) · P027 51→69 (+18) ·
#    P028 89→103 (+14) · P030 68→75 (+7) · P031 71→82 (+11) · P038 81→92 (+11)
#    ⇒ 10 条合计 749→837 = **+88**，与两键实测 Δ 逐位一致。
#    ⚠️ 报批稿 §2 合计行写「old 752 / new 840」，按其自身逐条值相加应为
#    749 / 837（两行各多算 3，方向相同 ⇒ Δ +88 不受影响）；以运行时打印为准。
#    ⚠️ meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
#    （10 条均为原位单行替换，行数不动）。
# ★ 2026-10-26 第十八次重贴实测值（kChunkSystemPrompt 5558→5754 +196 ·
#    chunkExceptionGuideBlock 2540→2736 +196；suffix 977 不动）：
#    方向 = T-20261025-22 P003 原理落实（`:409` 单行，舰长已批 · 报批稿
#    `.ai/reports/2026-10-26-报批稿-T22-P003原理落实.md` §2），归类**新增类**：
#    例外行由「场景清单」改为「首问置顶 + 三原理须指认 + 指不出即不成立 +
#    有标记/本窗全知仍困惑则仍判漂移」，把手册 `:221`/`:223` 三原理投影进分块链。
#    两键同增同值互证（装配式 `$_kChunkExceptionGuide` 在
#    `progressive_diagnosis.dart:580` 只出现 1 次，两侧分隔符固定）。
#    逐键对账：`:409` old 115 字符 → new 311 字符 = **+196**，与两键实测 Δ 逐位一致。
#    ⚠️ fnv 照抄运行时打印串（`toRadixString(16)` **不补零**）⇒
#    chunkExceptionGuideBlock 打印 15 位 `b6b1a9f4eb405fd`
#    （真值 0x0b6b1a9f4eb405fd）；补零会让 fnv 比对恒红。
#    ⚠️ meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
#    （原位单行替换，行数不动）。
# ★ 2026-10-27 第二十次重贴实测值（kChunkSystemPrompt 5754→5785 +31 ·
#    chunkExceptionGuideBlock 2736→2767 +31；suffix 977 不动）：
#    方向 = T-20261026-01 T22 补遗 **裁定 B：回滚为甲**（舰长裁定 · 报批稿 §2.7 ·
#    `DECISIONS §4-343`）：方案乙 11 字「（该差异须为实质差异）」撤回，E1–E4 保留。
#    归类**新增类**：E1 首问绑「本窗正文中的感知来源句」· E2 ①改正向列举
#    （统摄性叙述句）· E3 回退句去「感知中心」「撞位」两个未定义谓词 ·
#    E4 删「章节标题/段落分隔」两个假凭据并把锁换成「切换前后各自的感知者且二者
#    不同」。
#    乙 未采用（撤回）：两份独立判定均指向负收益（判据结构=不可判 / 教学法=负收益，
#    见 §2.7；`DECISIONS §4-343`）。**「堵空档」的说法作废** —— 该空档未堵。
#    逐键对账：`:409` 311 字符 → 342 字符 = **+31**，与两键实测 Δ 逐位一致。
#    Δ 分解（逐处复算）：E1 +14 · E2 +11 · E3 +4 · E4 +2 = **+31**（乙 +11 = 已撤回）。
#    报批稿另有一版四段式（+14/+11/+4/+13）= 把 E4(+2) 与乙(+11) 合并计，
#    同量不同分组，非矛盾 —— **乙已撤回，该分组随之作废，仅存档**。
#    两键同增同值互证（装配式 `$_kChunkExceptionGuide` 在
#    `progressive_diagnosis.dart:580` 只出现 1 次，两侧分隔符固定）。
#    ⚠️ fnv 照抄运行时打印串（`toRadixString(16)` **不补零**）：本次 chunk 为 16 位，
#    guide 打印 **15 位** `7d632f716a1ea36`（真值 0x0d632f716a1ea36）——
#    **抄写时严禁补零**，补零会让 fnv 比对恒红（十九次的 `b6b1a9f4eb405fd` 即同型）。
#    ⚠️ meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
#    （原位单行替换，行数 1456 → 1456 不变；★ 口径：只认 `wc -l` / `awk END{print NR}`，勿用语言层 `split('\n')` —— 末行有换行时会多算一个空尾元素，本项目已踩过一次）。
#    ⚠️ **相对上一版是回收，相对批一a 之前的 2544 仍是提额**：guide new 2767
#    比上一版 2736 低 11（乙撤回），但比在产峰值 2544 高 223 ⇒ 两种口径要分清。
# ★ 2026-10-28 第二十一次重贴实测值（kChunkSystemPrompt 5785→5849 +64 ·
#    chunkExceptionGuideBlock 2767→2831 +64；suffix 977 不动）：
#    方向 = `T-20261027-01` **H4-A**（舰长「按你推荐走就行，都批」· 报批稿
#    `.ai/reports/2026-10-28-报批稿-H4-③强制两条锚定引文.md` §2 · `DECISIONS §4-358`）：
#    ③ 由「须指认切换前后各自的感知者且二者不同」升级为「**须在本窗正文中逐字
#    摘引两条句子**（切换前一条 / 切换后一条；不得同句、不得取自引号内人物台词），
#    再分别指出各自感知者」⇒ 新增四项**可锚定化**要求（两条句子 / 前后各一 /
#    不同句 / 非台词），**不新增任何豁免**。
#    归类**新增类**：`:409` old 342 字符 → new 406 字符 = **+64**，
#    与两键实测 Δ 逐位一致（2767+64=2831 / 5785+64=5849，取自重冻写模式运行时打印值）。
#    两键同增同值互证（装配式 `$_kChunkExceptionGuide` 在
#    `progressive_diagnosis.dart:580` 只出现 1 次，两侧分隔符固定）。
#    ⚠️ fnv 照抄运行时打印串（`toRadixString(16)` **不补零**）：本次两键**均为 16 位**
#    （chunk `670a18da88bcb786` / guide `257abc1bd89b48ec`）⇒ 补零或截断都会让比对恒红。
#    ⚠️ meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
#    （原位单行替换）。
#    ⚠️ **本批是真实提额**：guide new 2831 越过在产峰值 2767（+64），比批一a 之前的
#    2544 高 287 ⇒ 不得写成「额度回收」。
#    ★ 沿革记账位置：常量级重钉（第十九次起）只记在**本段**；表头那份「红线沿革」
#    列表停更在第十八次 —— 引用沿革序号时以本段为真源。
# ★ 2026-10-28 第二十三次重贴实测值（kChunkSystemPrompt 5849→5893 +44 ·
#    chunkExceptionGuideBlock 2831→2875 +44；suffix 977 不动）：
#    方向 = `T-20261027-01` **H5**（舰长批准「批准落地（推荐）」· 报批稿
#    `.ai/reports/2026-10-28-报批稿-H5-感知者与感知来源句定义.md` §4 · `DECISIONS §4-360`）：
#    首问去不可判主体「读者」，并**内联两项定义**（"感知者"＝本窗中信息落在其认知
#    范围内的那个主体（人，或"叙述者"）；"感知来源句"＝不含引号、能从中指认该
#    感知者的陈述句（纯环境句不算））；②去「读者能辨明」的「读者」；兜底句
#    「读者仍无法确定谁在看」→「仍无法确定感知者」（术语统一）。
#    **不新增豁免**、**不动 ③**（H4-A 已定稿）、**不加新术语**。
#    归类**新增类**：`:409` old 406 字符 → new 450 字符 = **+44**，
#    与两键实测 Δ 逐位一致（2831+44=2875 / 5849+44=5893，取自重冻写模式运行时打印值）。
#    两键同增同值互证（装配式 `$_kChunkExceptionGuide` 在
#    `progressive_diagnosis.dart:580` 只出现 1 次，两侧分隔符固定）。
#    ⚠️ fnv 照抄运行时打印串（`toRadixString(16)` **不补零**）：本次 chunk 打印
#    **14 位** `f62af4dabe1ff8`（真值 0x0f62af4dabe1ff8）；guide 16 位
#    `1aa76708c389a1f6` ⇒ 补零会让 chunk 比对恒红。
#    ⚠️ meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
#    （原位单行替换；重冻写模式实测打印确认）。
#    ⚠️ **本批是真实提额**：guide new 2875 越过 H4-A 刚创的在产峰值 2831（+44）
#    ⇒ 不得写成「额度回收」。占 kChunkSystemPrompt 48.8%（每块都付）。
#    ★ 内容牙 L1–L4 落在 `test/services/prompt_const_anchor_test.dart`（不新增用例）。
# ★ 2026-10-29 第二十四次重贴实测值（kChunkSystemPrompt 5893→5962 +69 ·
#    chunkExceptionGuideBlock 2875→2944 +69；suffix 977 不动）：
#    方向 = `T-20261028-01`（舰长批准「甲 / 不加 / 批 +69」· 报批稿
#    `.ai/reports/2026-10-29-报批稿-P003例外窗口失效路径.md` §2－§3）：
#    P003 例外的**失败路径**由「指不出依据⇒例外不成立，按正文判定」改为
#    「指不出依据时，若缺的是**片段外**的句子（切换前一条被上一片段截走）
#    ⇒标 `"uncertain": true`（缺前文），交合并阶段裁决；**其余**指不出依据
#    ⇒例外不成立，按正文判定」—— 把与 `_kChunkWindowBoundary` 相反的指令拉回同向。
#    **不动 ③ 的引文要求**、**不动兜底句**（实例 2 另立卡）、**不改窗口边界节**。
#    归类**新增类**：`:439` 行内片段 old 50 字符 → new 119 字符 = **+69**，
#    与两键实测 Δ 逐位一致（2875+69=2944 / 5893+69=5962，取自重冻写模式运行时打印值）。
#    （报批稿 §2 以「片段 + 行尾兜底句」为计量窗口记作 84 → 153，Δ 同为 +69；
#    两种窗口都对得上，绝对数不同不是矛盾。）
#    两键同增同值互证（装配式 `$_kChunkExceptionGuide` 在
#    `progressive_diagnosis.dart:610` 只出现 1 次，两侧分隔符固定）。
#    ⚠️ fnv 照抄运行时打印串（`toRadixString(16)` **不补零**）：本次 chunk 16 位
#    `7456e36b367d69e3`；guide 打印 **15 位** `bfcf419cdafe28f`
#    （真值 0x0bfcf419cdafe28f）⇒ 补零会让 guide 比对恒红（十九次同型）。
#    ⚠️ meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
#    （原位单行替换，行数不动；重冻写模式实测打印确认）。
#    ⚠️ **本批是真实提额**：guide new 2944 越过 H5 刚创的在产峰值 2875（+69）
#    ⇒ 不得写成「额度回收」。占 kChunkSystemPrompt 49.4%（每块都付）。
#    ★ 判据 §7-P1 / §7-P3（文本级）落在 `test/services/prompt_const_anchor_test.dart`
#    的 `_p003WindowBranchCheck`（不新增用例）。P2/P4（行为级）**未验**（无 key，E2）。
# ★ 2026-10-29 第二十五次重贴实测值（kChunkSystemPrompt 5962→6100 +138 ·
#    chunkExceptionGuideBlock 2944→3082 +138；suffix 977 不动）：
#    方向 = `T-20261027-01` H2（舰长批准「授权 H2 和 H8」· 报批稿
#    `.ai/reports/2026-10-29-报批稿-H2-自由间接引语可错推断判据.md` §2－§3 裁点① 丙案）：
#    P003 例外的 **② 支**补入「可错推断 / 权威断言」判据（②补）—— 无引号句含推测/
#    预期词且推断可归属本窗感知者 ⇒ 作人物可错推断，即不构成漂移；叙述者以断定口吻
#    陈述超出感知者认知的事实 ⇒ 仍判；句首「其实」「原来」「殊不知」不得单独作豁免凭据。
#    同时把 ② 的裸禁令「须指认不含他人内心」改为「须指认不含**叙述者代述的**他人内心」
#    （丙案，消除与 ②补「所述可以是他人」的字面矛盾）。
#    归类**新增类**：`:439` 单行原位替换 519→657 字符 = **+138**（UTF-8 字节 1465→1861
#    = +396），与两键实测 Δ 逐位一致（2944+138=3082 / 5962+138=6100，取自重冻写模式
#    运行时打印值）。零换行、零全角引号 ⇒ 行数与 meta 三值不动。
#    两键同增同值互证（装配式 `$_kChunkExceptionGuide` 在
#    `progressive_diagnosis.dart:610` 只出现 1 次，两侧分隔符固定）。
#    ⚠️ fnv 照抄运行时打印串（`toRadixString(16)` **不补零**）：本次 chunk 16 位
#    `576903d657a60464`；guide 亦 **16 位** `24ab03bbc9115ff8`（首字非 0，故本次无需补位；
#    上一批 guide 是 **15 位** `bfcf419cdafe28f`）⇒ 凡按「几位」格式化的一律恒红（二十次同型）。
#    ⚠️ meta 三值不变：exceptionIds 31 · exceptionLineCount 31 · guideLineCount 34
#    （原位单行替换，行数不动；重冻写模式实测打印确认）。
#    ⚠️ **本批是真实提额**：guide new 3082 越过上一批刚创的在产峰值 2944（+138）
#    ⇒ 不得写成「额度回收」。占 kChunkSystemPrompt 50.5%（每块都付）。
#    ★ 内容牙 牙1–牙5 落在同文件 `_p003FidBranchCheck`（不新增用例）。行为验收
#    挂 `T-20261024-19`，本批**无 key 未验**（E2），不得自宣「误伤下降」。
    # ★ 2026-10-31 第二十一次重钉：6345→6591（+246），fnv 6cc995ee715d6ed→12f336da4c230198。
    # 方向 = T-20261025-10（Q1 甲 / Q2 丙）：_kChunkOutputFormat notes 示例增
    # exception_quotes 行 + exception_quotes 字段说明段（例外指认随 notes 透传，
    # runtime 不加 not_applicable）。值来源 = UPDATE_SNAPSHOTS=true flutter test
    # test/services/prompt_const_anchor_test.dart 写模式运行时打印（len=6591）。
    # 对照组 chunkExceptionGuideBlock / kDiagnosisProtocolSuffix / chunkWindowMetaSample
    # 三项逐键实测零变化。fnv 16 位、照抄打印串未补零。
    # ★ 2026-10-31 第二十二次重钉：6591→6590（−1），fnv 12f336da4c230198→382ca091dbe7e711。
    # 方向 = T-20261024-17「硬编码正文去症」清扫（R-027 舰长「都批」`DECISIONS §4-407`，
    # 头注全局「红线沿革」**第二十二次**）：`chunk_prompt.dart:75` 的
    # 「P034 代词指代不清/零回指过载**症**」删末字 1 字符 ⇒ 分片 system 面 −1。
    # ⚠️ **删除字符，非额度回收**；等值钉（len+fnv）照抄写模式运行时打印，不补零。
    # 值来源 = UPDATE_SNAPSHOTS=true flutter test test/services/prompt_const_anchor_test.dart
    # 写模式运行时打印（len=6590 fnv=382ca091dbe7e711）。
    # ⚠️ 报批稿 §6.2 预登记的 (6,344, 223d9b9719098b18) 是**冻结锚 08380a75 上的预测**，
    #   其后 T-20261025-10（本表第二十一次 +246）与件2 搬移改变了装配基线 ⇒
    #   本行按**落地实测**重钉，差异已在落地回执「偏差」逐条登记。
    # ★ 2026-10-31 第二十三次重钉：6590→6445（**−145**），
    # fnv 382ca091dbe7e711→4456dfcbd2d2a69f。
    # 方向 = T-20261031-11 件①「P031 退出诊断注入面」的**分块链**半边：
    # ③ `_activeSyndromeCriteriaLines` 再减 `kNonDiagnosableSyndromeIds` ⇒ 判定要点
    #   少 `- P031 …` 一行；④ `_kChunkExceptionGuide` 的「P031例外（须指认）」行**逐字删**。
    # ⚠️ 报批稿 §6.3 预登记的 **6446 / 2999** 是相对**过期冻结锚 6591 / 3082** 的推算
    #   （那两组值已被 T-20261024-17 去症清扫各 −1 至 6590 / 3081）⇒ 稿面值整批过期，
    #   **只认本行现读**。照推算值重钉会把上限写错 1 字符（`_pin_verdict` 双向等值钉
    #   act<lim 也报「钉表与实测脱钩」⇒ 写错不是"更宽松"，是直接红）。
    # 值来源 = UPDATE_SNAPSHOTS=true flutter test
    # test/services/prompt_const_anchor_test.dart 写模式打印（len=6445）。
    # ★ 2026-11-01 第二十四次重钉：6445→**8693**（**+2248**），
    # fnv 4456dfcbd2d2a69f→3c0d63e1bfa3c51a。
    # 方向 = T-20261031-12（撤销改道 redirect · R-027 舰长 2026-11-01 12:11「都批」）：
    # ① `_kChunkOutputFormat` 增 excluded 的 redirect 子对象 schema 行 + `redirect 字段说明`
    #   段（报批稿 §2.2 两处逐字）；② 分块 prompt 尾部追加**派生**的撤销改道例外行
    #   （S/A 22 条整段注入、模型按撤销理由择一发出；T 11 条不进模型面）。
    # ⚠️ **本批是真实提额**（非额度回收）：+2248 落在报批稿 §4 预登记的
    #   「协议 +400~500 + 例外行 +0~+2200」区间内（实测：协议段 ≈ +340，例外行段 ≈ +1908）。
    # ⚠️ 报批稿 §4/§6 预登记的稿面值 **6591 / 12f336da4c230198** 是**过期锚**
    #   （那是 2026-10-31 第二十一次重钉值；其后第二十二/二十三次重钉已落到 6445）
    #   ⇒ 照稿面值重钉会把上限写错 2248 字符（等值钉 act≠lim ⇒ 直接红，不是更宽松）。
    # 值来源 = UPDATE_SNAPSHOTS=true flutter test
    # test/services/prompt_const_anchor_test.dart 写模式运行时打印（len=8693 fnv=3c0d63e1bfa3c51a）。
    # 对照组 chunkExceptionGuideBlock / kDiagnosisProtocolSuffix / chunkWindowMetaSample
    # 三项逐键实测**零变化**（2998 / 1038 / 32）⇒ 本次提额只落在分块 system 面一处。
    # ★ 2026-11-02 第二十五次重钉：8693→**8716**（**+23**），
    # fnv 3c0d63e1bfa3c51a→**62cf4606f04c5a86**。
    # 方向 = T-20261102-01 B1c 批 1（改动 1+3 · R-027 报批稿
    # `.ai/reports/2026-11-02-报批稿-P018语病判据面错字入面.md` 舰长 2026-11-02 23:21「都批」）：
    # `syndrome_registry.dart` P018 oneLine/trainingLine 各插「错别字误字（同音/形近致非词）、
    # 误插结构助词；」（+23 码元/条）；oneLine 经 `chunk_prompt.dart:201` 判定要点行进
    # 分块链 system prompt ⇒ kChunkSystemPrompt +23。
    # ⚠️ 等值钉（len+fnv）照抄写模式运行时打印，不补零。
    # 值来源 = UPDATE_SNAPSHOTS=true flutter test
    # test/services/prompt_const_anchor_test.dart 写模式运行时打印（len=8716 fnv=62cf4606f04c5a86）。
    # 对照组 chunkExceptionGuideBlock / kDiagnosisProtocolSuffix / chunkWindowMetaSample
    # 三项逐键实测**零变化**（2998 / 1038 / 32）。
    # ★ 2026-11-11 第二十六次重钉：8716→**8702**（**−14**），
    # fnv 62cf4606f04c5a86→**13875eeb78430a73**。
    # 方向 = T-20261110-12 批三·稿 B 乙-2（P022 摘 kChunkDegradedCriteriaIds ·
    # 舰长 2026-11-11「都批」）：摘 `- P022 节奏比例失衡` 一行（13 字符 + 1 join 换行）。
    # ⚠️ 减法也必须复测重钉（act < lim 同样报脱钩）；对照 chunk 常量实测 8702 精确吻合。
    # 值来源 = UPDATE_SNAPSHOTS=true flutter test
    # test/services/prompt_const_anchor_test.dart 写模式重冻快照 +
    # python tool/check_prompt_volume.py 实测打印（len=8702 fnv=13875eeb78430a73）。
    # ★ 2026-11-13 第二十七次重钉：8702→**8793**（**+91**），
    # fnv 13875eeb78430a73→**270cdbc9089d27e2**。
    # 方向 = T-20261113-04「P035 例外可见化试点」（**乙口径：只验豁免①通用件**，
    # 舰长 2026-11-13「乙」）：`syndrome_registry.dart` 增**可选**字段
    # `chunkEvidenceClause`（仅 P035 填值，其余 38 条 null ⇒ 拼装逐字不变），
    # `chunk_prompt.dart:171` 判定要点行改
    # `${s.oneLine}` → `${s.oneLine}${s.chunkEvidenceClause ?? ''}`
    # ⇒ kChunkSystemPrompt **+91，与 add 文本字符数逐字相等**（非估算：
    # python 预计算 8702+91=8793，flutter 实测 8793，两处独立读数吻合）。
    # ⚠️ 对照组 chunkExceptionGuideBlock / kDiagnosisProtocolSuffix /
    # chunkWindowMetaSample 三项逐键实测**零变化**（2998 / 1141 / 32）
    # ⇒ 本次提额只落在分块 system 面一处，未触例外指引块与协议后缀。
    # ⚠️ 与原「全 5 项豁免」方案（+172 → 8874）相比**少移 81 字符**：补语料筛选实测
    # 「五项豁免逐项对表只有①有真实对象」（`.ai/reports/2026-11-13-P035补语料筛选结论.md` §三），
    # 其余四项无验收对象 ⇒ 不写进注入面（写了也验不了，等于空提额）。
    # 值来源 = UPDATE_SNAPSHOTS=true flutter test
    # test/services/prompt_const_anchor_test.dart 写模式运行时打印
    # （len=8793 fnv=270cdbc9089d27e2）。
    # ★ 2026-12-03 第二十八次重钉：8793→**8896**（**+103**），
    # fnv 270cdbc9089d27e2→**4832f2f7e473f5ad**。
    # 方向 = T-20261202-07 B-2（R-027 报批稿获舰长 2026-12-03「批」· 取裁点①**甲**）：
    # `syndrome_record.dart` 增**可选**字段 `chunkDualLayerClause`（仅 P023/P027/P030
    # 填值，其余 36 条 null ⇒ 拼装逐字不变），`chunk_prompt.dart` 判定要点行
    # 再追加 `${s.chunkDualLayerClause ?? ''}` ⇒ kChunkSystemPrompt **+103**，
    # 与三段补语字符数之和**逐字相等**（34+35+34=103；报批稿 §4 预登记 8896，
    # 断言模式红态实测 8896，两处独立读数吻合）。
    # ⚠️ 对照组 chunkExceptionGuideBlock / kDiagnosisProtocolSuffix /
    # chunkWindowMetaSample 三项逐键实测**零变化** ⇒ 本次提额只落在分块 system 面一处。
    # ⚠️ 提额在本门禁上**不响**（无常量 pin==actual 断言，脚本头注释已自述）
    # ⇒ 这笔 +103 由舰长批文认账，不靠门禁自动守住。
    # ★ 2026-10-31 第二十二次重钉：3082→3081（−1），fnv 24ab03bbc9115ff8→582b0096adae57d5。
    # 同批同因：例外指引块内该行旧名去「症」（`chunk_prompt.dart` 内 `_kChunkExceptionGuide`，
    # 块坐标随 T-20261025-06 件2 整段搬入本文件）。值来源同上（len=3081）。
    # 与报批稿 §6.2 预登记值 (3,081, 582b0096adae57d5) **逐位吻合**。
    # ★ 2026-10-31 第二十三次重钉：3081→**2998**（−83），
    # fnv 582b0096adae57d5→61a70ef48a35c708。同批同因（件① 分块链半边）：
    # 逐字删「- P031例外（须指认）」整行 ⇒ 例外指引块 −83。值来源同上（len=2998）。
    # ★ 2026-10-30 第十七次重钉：977→1038（+61），fnv 609c7814d5bcc86d→b4ae395807abdc6。
    # 方向 = T-20261024-05 批2：suffix 模板 syndromes 数组后增 excluded 行（行内续接
    # 形态，无前导缩进）。值来源 = UPDATE_SNAPSHOTS=true flutter test
    # test/services/prompt_const_anchor_test.dart 写模式运行时打印（len=1038）。
    # ★ 2026-11-12 第十八次重钉：1038→1083（+45），fnv b4ae395807abdc6→12185ab32ee89bb0。
    # 方向 = 协议后缀人格约束报批落地单（舰长 2026-11-12 20:29「都批」）：suffix 边界句
    # 「不得伪造症候。」后追加批准文本「结构化卡只向学习者显示问题名称，编号是内部键；
    # 学习者若引用编号，按对应名称理解并自然衔接。」（+45 与批准文本逐字吻合）。
    # 值来源 = UPDATE_SNAPSHOTS=true 重冻 prompt_const_anchor.json（len=1083）。
    # ★ 2026-11-12 第十九次重钉：1083→1141（+58），fnv 12185ab32ee89bb0→7c420b4f67e71c59。
    # 方向 = 舰长批边界补条：追加「诊断材料以100字为基线：不足100字时不作诊断——
    # 不输出诊断块，转为以引导为主：帮学习者补足材料，或直接进入教学。」（+58 逐字吻合；
    # 首版 +52 行为实测仍出卡，修订为显式豁免诊断块后定稿）。
    # 值来源 = UPDATE_SNAPSHOTS=true 重冻 prompt_const_anchor.json（len=1141）。
# ★ 2026-12-10 第二十次重钉（**新增第四键**，不是改值）：`editor_skill_yuesheng`
#   —— Editor Observation skill 正文（`lib/services/agent_skills.dart:86`
#   `kEditorObservationSkillContent`）。此前该常量只有「被引用」的接线断言、
#   零体积断言 ⇒ 任何增长无拦截。舰长 2026-12-10「四项全批」· `-10` A 案：
#   贴实测、余量 +0（2407 / fnv 7a3113336b631c49，UTF-16 codeUnits 口径）。
#   ⚠️ 口径更正：同批提案里的 fnv `275fa2bf42f1ad52` 是 **UTF-8 字节**口径
#   （python fnv_hex），与本脚本 `_fnv1a64_dart`（UTF-16 codeUnits）不同源；
#   混用会让比对恒红 ⇒ 以本脚本同实现口径为准。
_CONST_REDLINE_KEYS = [
    # T-20261210-10：skill 正文体积钉（新增键；舰长 2026-12-10 全批）。
    'editor_skill_yuesheng',
    'kChunkSystemPrompt',
    'chunkExceptionGuideBlock',
    'kDiagnosisProtocolSuffix',
    # T-20261221-05 第2批（D′ 共现裁决 · 舰长 2026-12-23「都批」）：新增第五键
    # —— 裁决块本体（`cooccurrence_adjudication_data.dart`
    # `buildCooccurrenceAdjudicationBlock`，816/fnv 5d62662a77824c31）。
    # 出生即钉、余量 +0：该块会随裁决对增删线性增长，不钉就等于让「加一对裁决」
    # 静音抬高每条分块 prompt（它同时双馈进 kChunkSystemPrompt）。
    'cooccurrenceAdjudicationBlock',
]
# T-20261204-10 甲案：成对表上限取批准基线；pin 仍取 pins.json 作滞后 WARN 对照。
CONST_REDLINE = {k: _approved_pair('const', k) for k in _CONST_REDLINE_KEYS}

# 下限自检：读数低于此值 ⇒ 疑量到空串 / 别的对象（不是「省了字」）。
# 依据：kChunkSystemPrompt 含症候清单 + 五块常量；例外表实测 2,767（33 条例外行）。
# （2026-10-28 刷新：旧值 2,544 停在批一a 之前；现值取自 CONST_REDLINE 同一份脚本输出，
#   不手填 —— T-20261026-01 附带项②。）
CONST_FLOOR = {k.split('.')[-1]: v['limit']
              for k, v in _NON_EQ.items() if v['kind'] == 'floor'}


# ─────────────────────────────────────────────────────────────
# merge 输出要求常量永久看守（T-20261030-03 · 关闭 24-06 登记缺口）
#
# ⚠️ 数据源与上方 CONST_REDLINE 四键**不同**：那四键读运行时快照；
#   本键读**源码字面量**。为什么不扩快照（现场核实后裁定）：
#   · prompt_const_anchor.json 天然不覆盖本常量（仅 4 键）；扩快照 = 改
#     test/services/prompt_const_anchor_test.dart 的 _buildCurrent()，
#     超本卡授权（24-06 §四已登记「不新增红线键（超授权），需永久看守另立支撑卡」）。
#   · 本常量是**纯 '''...''' 字面量**（无插值 `$`、无转义序列）⇒ 源码字面量
#     逐字符 == Dart 运行时 String.length。2026-10-30 双路 E1 交叉一致：
#     python 源码提取 len=902 / fnv=54e615da5a167a6d；运行时探针
#     buildMergePrompt(const []) 切片同值（len=902 / fnv=54e615da5a167a6d）。
#   · ⚠️ 失效条件：本常量一旦加入 `$` 插值或 `\n` 类转义，「源码字面量 == 运行时」
#     分家 ⇒ 本看守读数失真，须改走快照通道（扩 dart 测试 + 快照键），不得继续用本段。
#
# ★ 首钉（2026-10-30 · T-20261030-03）：(902, '54e615da5a167a6d')。
#   方向 = 24-06（T-20261024-06）施工后定稿值（807→902，+95；该批已批已提交 75e2ab18）。
#   fnv 口径 = 与 dart 侧 _fnv1a64 逐位同实现（FNV-1a 64 · UTF-16 codeUnits 迭代 ·
#   终值 & 0x7fffffffffffffff · toRadixString(16) 不补零）——
#   自校验锚点：_fnv1a64('') 必须 == '4bf29ce484222325'
#   （== injection_segments_anchor.json 空 fullTextBlock / l3Inject.empty 实测空串指纹）。
# ★ 第二钉（2026-11-01 · T-20261031-12 撤销改道）：(902,'54e615da5a167a6d')
#   → (970,'1259224ae28b2f99')（+68 字符，**真实提额**非额度回收）。
#   方向 = `_kMergeOutputRequirement` 的 excluded 行补 redirect 形态
#   （`{"syndrome_id"[,"redirect"]}` + redirect 子对象形状）。
#   ★ 为什么必须改这一行：merge 协议原文只写「每条 {"syndrome_id","reason"}」⇒
#   merge 模型会把 redirect 归一化丢掉 ⇒ 改道在**合并边界**被吞掉（声明≠生效）。
#   不改这一行的后果 = ① 的三字段到不了学员面，整个包不成立。
#   值来源 = **运行期** merge prompt 快照切片（len=970 fnv=1259224ae28b2f99；
#   2026-12-21 转通道前实测与源码字面量逐字符相同），
#   与 Dart 运行时同实现（`_fnv1a64_dart`）。
# T-20261204-10 甲案：成对表上限取批准基线；pin 仍取 _DERIVED 作滞后 WARN 对照。
MERGE_REDLINE = {_MERGE_KEY: _approved_pair('merge', _MERGE_KEY)}
# ★ 2026-12-21（舰长批 A 裁定 ③）：原 `MERGE_SRC` 与 `_MERGE_LITERAL_RE`
#   （从源码抠 `const String _kMergeOutputRequirement = '''…'''`）**已删除**。
#   删除理由：转运行期通道后二者零引用；留死码会让后来人误以为源码通道还在用。
#   回退锚由 git 历史承担（`git log -p -- tool/check_prompt_volume.py`）。

# ── 2026-12-21（舰长批 A · 判据转运行时通道）────────────────────────────────
# 看守改读**运行期产物**：`buildMergePrompt(const [])` 的默认输出，由
# `test/services/merge_prompt_runtime_snapshot_test.dart` 逐字符比对（fail-closed）。
# 值不变：运行期切片与源码字面量在 S2-1 前实测逐字符相同
# （len=970 / fnv=1259224ae28b2f99，2026-12-21 本机复验）。
MERGE_PROMPT_SNAPSHOT = os.path.join(
    ROOT, 'test', 'snapshots', 'merge_prompt_runtime.txt')
_MERGE_SECTION_HEAD = '输出结构说明（下面两部分缺任一，合并解析会失败）：'
_MERGE_SECTION_TAIL = '请输出标准诊断格式，包含 [YS_DIAGNOSIS] 和 [/YS_DIAGNOSIS] 标记。'


def _fnv1a64_dart(s):
    """与 test/services/prompt_const_anchor_test.dart 的 _fnv1a64 逐位同实现。

    FNV-1a 64：偏移基数 0xcbf29ce484222325，按 UTF-16 codeUnits 逐字节异或乘
    0x100000001b3；代理对拆高低代理；终值 & 0x7fffffffffffffff；hex 小写不补零。
    """
    h = 0xcbf29ce484222325
    for ch in s:
        cu = ord(ch)
        if cu > 0xFFFF:  # 非 BMP：拆 UTF-16 代理对（dart codeUnits 口径）
            cp = cu - 0x10000
            for su in (0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF)):
                h ^= su
                h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
            continue
        h ^= cu
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return hex(h & 0x7FFFFFFFFFFFFFFF)[2:]


def _merge_requirement_runtime_text():
    """从**运行期** merge prompt 快照切出「输出结构说明」段，返回该常量在产物里的原样。

    ★ 2026-12-21（舰长批 A · 判据转运行时通道）：本看守原先用正则从
    `progressive_diagnosis.dart` 抠 `const String _kMergeOutputRequirement = '''...'''`
    的**源码字面量**。S2-1 把该常量内部的字段名改成声明插值后，源码字面量 ≠ 运行期串，
    看守会读到一个「没人见过」的中间态（脚本头注早已写明该失效条件）。
    ⇒ 改为读**产物**：快照由 `test/services/merge_prompt_runtime_snapshot_test.dart`
    每次 `flutter test` 逐字符校验（fail-closed），本看守只做切段计量。

    返回 None 表示不可判（缺快照 / 段头段尾锚点不命中）——调用方按事故处理。
    """
    if not os.path.exists(MERGE_PROMPT_SNAPSHOT):
        return None
    s = io.open(MERGE_PROMPT_SNAPSHOT, encoding='utf-8').read()
    i = s.find(_MERGE_SECTION_HEAD)
    j = s.find(_MERGE_SECTION_TAIL)
    if i < 0 or j < 0 or j < i:
        return None
    return s[i:j + len(_MERGE_SECTION_TAIL)]


def _check_merge_requirement(out):
    """merge 输出要求：运行期切片 len+fnv 双钉（T-20261030-03 口径，2026-12-21 转通道）。"""
    print('\n=== merge 输出要求看守（T-20261030-03 · 运行期切片双钉）===')
    body = _merge_requirement_runtime_text()
    if body is None:
        print('  ★运行期快照缺失或锚点未命中：%s' % MERGE_PROMPT_SNAPSHOT)
        print('     先跑 FREEZE_MERGE_PROMPT=1 flutter test '
              'test/services/merge_prompt_runtime_snapshot_test.dart')
        out['violations'].append(
            '_kMergeOutputRequirement 运行期快照不可用 ⇒ 该看守不可判（fail-closed）')
        return
    lim, fnv_frozen = MERGE_REDLINE['_kMergeOutputRequirement']
    pin_lim = _DERIVED[_MERGE_KEY]['len']
    pin_fnv = _DERIVED[_MERGE_KEY]['fnv']
    act = len(body)
    fnv = _fnv1a64_dart(body)
    out.setdefault('merge_actual', {})['_kMergeOutputRequirement'] = act
    _, tag = _baseline_pair_verdict(
        out, '_kMergeOutputRequirement', act, (lim, fnv_frozen),
        (pin_lim, pin_fnv), '上限')
    print('  %-26s %6d  上限 %6d  余量 %+6d  %s'
          % ('_kMergeOutputRequirement', act, lim, lim - act, tag))
    if fnv != fnv_frozen:
        print('  %-26s ★fnv %s ≠ 冻结 %s' % (
            '_kMergeOutputRequirement', fnv, fnv_frozen))
        out['violations'].append(
            '_kMergeOutputRequirement: fnv %s ≠ 冻结 %s ⇒ 字节变了（等长替换）'
            % (fnv, fnv_frozen))


# ─────────────────────────────────────────────────────────────────────────
# protocolSuffix 浮动余量（T-20261219-21 · 舰长 2026-12-21「按推荐走」）
#
# 现行判据是「上限 1282 / 余量 +0」——上限贴着实测值钉死。它的后果不是「防灌水」，
# 而是「给顶层加一个字段就必然破线」，于是每次加字段都得动 approved_baseline.json，
# 而那份文件一改，**任何**增量（含不该给的散文膨胀）都跟着白拿额度。
#
# 改法：上限随**字段数**浮动 ——
#     上限(N) = 批准基线值 + PER × (N − FROZEN_N)
#     N       = 协议示例的顶层字段数（从**运行期产物**数，不读源码）
#     FROZEN_N= 11   （改造时批准基线所对应的字段数）
#     PER     = 110  （= ceil(历史单字段最大实测增量 107 / 10) × 10；107 见
#                      approved_baseline.json 的 kDiagnosisProtocolSuffix basis
#                      「新增 blocking_layer（+107）」）
#
# 基值为什么仍取 `approved_baseline.json` 的 1282（不写死在代码里）：
#   · 保留「人是批准者」这条链 —— 基值仍须人批，代码只加**与字段数挂钩**的那部分；
#   · N == FROZEN_N 时上限 == 批准基线值 == 1282 ⇒ 本改造**不产生任何新预算**，
#     现行四条常量（含另三块）读数一字不动（`python tool/check_prompt_volume.py` 可核）。
#
# 为什么这样算而不是「抬绝对上限」（舰长 2026-12-21 批的方向）：
#   · 抬到 1400 ⇒ 永久给所有增量 +118 的缝，判据退化成「小于某个更大的数」，
#     下一次加字段还得再抬 ⇒ 同一条债每加一个字段复发一次；
#   · 浮动 ⇒ 只有**字段数真涨**才开口子，散文膨胀（N 不变）一分额度都拿不到。
#
# 三个负控（报批稿 §四，实测读数见 .ai/reports/2026-12-21-报批稿-T21-…）：
#   ① 超浮动上限 ⇒ 红  ② 回落 ⇒ 绿  ③ 正常新增 1 字段 ⇒ **不许误红**
# ─────────────────────────────────────────────────────────────────────────
SUFFIX_KEY = 'kDiagnosisProtocolSuffix'
SUFFIX_SNAPSHOT = os.path.join(
    ROOT, 'test', 'snapshots', 'protocol_suffix_runtime.txt')
_SUFFIX_LIMIT_PER_FIELD = 110
_SUFFIX_FROZEN_N = 11


def _suffix_runtime_text():
    """运行期协议后缀全文（`ChatService.kDiagnosisProtocolSuffix`），缺则 None。"""
    if not os.path.exists(SUFFIX_SNAPSHOT):
        return None
    return io.open(SUFFIX_SNAPSHOT, encoding='utf-8').read()


def _suffix_top_field_count(text):
    """从运行期后缀里数协议示例的顶层字段数；解析失败返回 None（fail-closed）。

    为什么用 JSON 解析而不是正则数 `"key":`：示例是**一行**合法 JSON，
    解析能同时挡住「格式坏了但恰好长得像」与「嵌套键被误数成顶层」。
    """
    if text is None:
        return None
    i = text.find('[YS_DIAGNOSIS]')
    j = text.find('[/YS_DIAGNOSIS]')
    if i < 0 or j < 0 or j < i:
        return None
    body = text[i + len('[YS_DIAGNOSIS]'):j].strip()
    try:
        obj = json.loads(body)
    except ValueError:
        return None
    if not isinstance(obj, dict) or not obj:
        return None
    return len(obj)


def _check_consts(out):
    """常量级体积：逐键比上限 + 比字节指纹 + 下限自检。"""
    print('\n=== 常量级 prompt 体积（buildSystemPromptV2 之外 · B3b-0）===')
    if not os.path.exists(CONST_ANCHOR):
        # fail-closed：与 _check_bypass 对缺失快照的口径一致（缺失 = 事故，不是常态）
        print('  ★快照缺失：%s' % CONST_ANCHOR)
        print('     先跑 UPDATE_SNAPSHOTS=true flutter test '
              'test/services/prompt_const_anchor_test.dart')
        out['violations'].append(
            'prompt_const_anchor 快照缺失 ⇒ 常量级读数面不可判')
        return
    d = json.load(io.open(CONST_ANCHOR, encoding='utf-8'))

    # 浮动余量的 N（只在需要判 protocolSuffix 时取；取不到 ⇒ fail-closed）
    suffix_text = None
    suffix_n = None
    if SUFFIX_KEY in CONST_REDLINE:
        suffix_text = _suffix_runtime_text()
        if suffix_text is None:
            print('  ★运行期快照缺失：%s' % SUFFIX_SNAPSHOT)
            print('     先跑 FREEZE_SUFFIX_PROMPT=1 flutter test '
                  'test/services/protocol_suffix_runtime_snapshot_test.dart')
            out['violations'].append(
                '%s: 运行期快照缺失 ⇒ 浮动余量不可判（fail-closed）' % SUFFIX_KEY)
        else:
            suffix_n = _suffix_top_field_count(suffix_text)
            if suffix_n is None:
                out['violations'].append(
                    '%s: 快照里 [YS_DIAGNOSIS] 块不是合法 JSON 对象 ⇒ '
                    '顶层字段数不可数（fail-closed）' % SUFFIX_KEY)

    for key in sorted(CONST_REDLINE):
        lim, fnv_frozen = CONST_REDLINE[key]
        pin_lim, pin_fnv = _pin_pair('prompt_const.' + key)
        node = d.get(key)
        if not isinstance(node, dict):
            print('  %-26s ★快照中无此键' % key)
            out['violations'].append('%s: 快照缺该键' % key)
            continue
        act = node.get('len')
        fnv = node.get('fnv')
        if not isinstance(act, int):
            print('  %-26s ★缺 int 型 len（实际 %r）' % (key, act))
            out['violations'].append('%s: 缺 int 型 len（%r）' % (key, act))
            continue
        out.setdefault('const_actual', {})[key] = act

        floating = key == SUFFIX_KEY and suffix_n is not None
        if floating:
            # 上限 = 批准基线值（人批的基）+ PER × (N − 冻结时的 N)
            lim = lim + _SUFFIX_LIMIT_PER_FIELD * (suffix_n - _SUFFIX_FROZEN_N)
            # 两观测面互证：运行期快照长度必须等于锚点 len（同一产物量两次）
            snap_len = len(suffix_text)
            if snap_len != act:
                print('  %-26s ★快照 %d ≠ 锚点 %d' % (key, snap_len, act))
                out['violations'].append(
                    '%s: 运行期快照 %d ≠ prompt_const 锚点 %d ⇒ '
                    '两观测面不一致（重冻漏了一边）' % (key, snap_len, act))

        _, tag = _baseline_pair_verdict(
            out, key, act, (lim, fnv_frozen), (pin_lim, pin_fnv), '上限',
            design_note=(
                '[浮动基座·设计内]' if floating and suffix_n != _SUFFIX_FROZEN_N
                else ''))
        extra = ' [浮动 N=%d]' % suffix_n if floating else ''
        print('  %-26s %6d  上限 %6d  余量 %+6d  %s%s'
              % (key, act, lim, lim - act, tag, extra))
        # fnv 一条专治「等长替换」与「重冻快照但没重钉上限」
        # —— 只比 len 的话，删 3 字加 3 字就能静默过关。
        if floating and suffix_n != _SUFFIX_FROZEN_N:
            # 字段数变了 ⇒ 字节必然变；此处的「漂移」由运行期快照逐字符测试承担
            # （产物 ≠ 快照即红），不再重复判死。
            print('  %-26s fnv %s ≠ 冻结 %s（N=%d ≠ %d ⇒ 按设计重算，'
                  '漂移由快照逐字符测试承担）'
                  % (key, fnv, fnv_frozen, suffix_n, _SUFFIX_FROZEN_N))
        elif fnv != fnv_frozen:
            print('  %-26s ★fnv %s ≠ 冻结 %s' % (key, fnv, fnv_frozen))
            out['violations'].append(
                '%s: fnv %s ≠ 冻结 %s ⇒ 字节变了（等长替换或重冻未重钉红线）'
                % (key, fnv, fnv_frozen))

    # 下限自检（防「量到比对象短得多的东西也判绿」）
    for key in sorted(CONST_FLOOR):
        floor = CONST_FLOOR[key]
        act = (out.get('const_actual') or {}).get(key)
        if act is None:
            continue
        if act < floor:
            print('  %-26s ★%d 字符，低于下限 %d' % (key, act, floor))
            out['violations'].append(
                '%s: %d 低于下限 %d ⇒ 疑量错对象' % (key, act, floor))


# ─────────────────────────────────────────────────────────────
# 空壳基线形态网（T-20261025-07 · F3 残留形态 · python 侧补拦）
#
# 判据：**一个 len+fnv 节点族内所有 len == 0 且存在非空 fnv ⇒ 必须 fail**
# （与「体积为 0」同罪）。
#
# 背景（dart 侧实况，2026-10-30 现场核）：锚点重建下限（
# test/helpers/anchor_content_floor.dart）按「叶字符串长度 + len/length 整数」累加
# baselineVolume。dart 提交 58e0301b 堵住了「baselineVolume==0 ⇒ floor=0 ⇒ 恒绿」；
# 但「键齐、len 全 0、fnv 非空」时空壳基线仍有 fnv/role 叶串体积
# （message_sequence 实测 820）⇒ floor=ceil(820/2)=410 ⇒ 内容全空也 820 ≥ 410 ⇒ 仍恒绿。
# 本道在 python 侧补拦：快照一旦被重冻成该形态直接红，不等 dart 比率判据。
#
# 合法例外（判据按「族内全零」生效，防误红）：**单节点** len=0 + fnv 非空是合法
# 空串形态（l3Inject.empty / injection_segments nofulltext.fullTextBlock，
# fnv=4bf29ce484222325 = 空串指纹）——它们所在族内另有 len>0 的兄弟节点，
# 不构成「全零」。族 = 含 ≥2 个 {len:int, fnv:str} 形孩子的容器（dict 或 list）。
HOLLOW_SNAPSHOTS = (
    ('skill_prompt_anchor.json', 'test/snapshots/skill_prompt_anchor.json'),
    ('message_sequence_anchor.json', 'test/snapshots/message_sequence_anchor.json'),
    ('injection_segments_anchor.json', 'test/snapshots/injection_segments_anchor.json'),
    ('prompt_const_anchor.json', 'test/snapshots/prompt_const_anchor.json'),
)


def _collect_shaped_families(node, path, families):
    """递归收集 len+fnv 节点族：容器（dict/list）中 ≥2 个孩子是 {len:int, fnv:str}。"""
    if isinstance(node, dict):
        shaped, others = [], []
        for k, v in node.items():
            if (isinstance(v, dict) and isinstance(v.get('len'), int)
                    and isinstance(v.get('fnv'), str)):
                shaped.append((str(k), v))
            else:
                others.append((str(k), v))
        if len(shaped) >= 2:
            families.append((path, shaped))
        for k, v in others:
            _collect_shaped_families(v, '%s.%s' % (path, k), families)
    elif isinstance(node, list):
        shaped, others = [], []
        for i, v in enumerate(node):
            if (isinstance(v, dict) and isinstance(v.get('len'), int)
                    and isinstance(v.get('fnv'), str)):
                shaped.append(('[%d]' % i, v))
            else:
                others.append((i, v))
        if len(shaped) >= 2:
            families.append((path, shaped))
        for i, v in others:
            _collect_shaped_families(v, '%s[%d]' % (path, i), families)


def _check_hollow_families(out):
    """空壳基线形态网：族内全零 len + 非空 fnv ⇒ fail（T-20261025-07）。"""
    print('\n=== 空壳基线形态网（T-20261025-07 · 族内全零 len + 非空 fnv）===')
    for label, rel in HOLLOW_SNAPSHOTS:
        p = os.path.join(ROOT, rel.replace('/', os.sep))
        if not os.path.exists(p):
            continue  # 缺失已由各自主判据 fail-closed，此处不重复报
        try:
            d = json.load(io.open(p, encoding='utf-8'))
        except ValueError:
            print('  ★%s：JSON 解析失败（主判据已报，此处不重复）' % label)
            continue
        families = []
        _collect_shaped_families(d, label, families)
        for fpath, members in families:
            lens = [m[1]['len'] for m in members]
            fnvs = [m[1]['fnv'] for m in members]
            all_zero = bool(lens) and all(x == 0 for x in lens)
            if all_zero and any(fnv for fnv in fnvs):
                print('  ★%s：%d 个节点族 len 全 0、fnv 非空 ⇒ 空壳基线'
                      % (fpath, len(members)))
                out['violations'].append(
                    '%s: 族内 %d 个节点 len 全 0 且 fnv 非空 ⇒ 空壳基线'
                    '（T-20261025-07 F3 残留形态）' % (fpath, len(members)))
            else:
                print('  %s：%d 节点，全零=%s OK'
                      % (fpath, len(members), '是' if all_zero else '否'))


# ─────────────────────────────────────────────────────────────
# 注入后的 user 消息面（`T-20261024-13` 缺口 1 · 2026-10-25 关闭）
#
# 缺口原文：「**user 侧注入面没有任何体积上限**」。本段之前的两次「以为关了」
# 都不是它（§4-265⑨ 已登记一次误认）⇒ 这里先把**对象**钉死：
#
#   真实对象 = `DiagnosisInjectionService:203` 拼出来的那条 user 消息：
#     '${m.content}$fullTextBlock\n\n$_diagnosisProtocolSuffix$directExplain$fadingBlock'
#   ⇒ 它由「学员正文 + 全貌块 + 协议后缀 + 直接解释块 + 渐隐块」**五段**拼成。
#   ⇒ 只钉其中一段（例如 977 的协议后缀，见 CONST_REDLINE）**不等于**钉住这条消息。
#
# 数据源：`message_sequence_anchor.json` 的 `p2_yuesheng_diagnosis_fulltext[3]`。
#   该用例 `chapterFullText` 非空、走真实 `sendMessage` + 诊断注入
#   （`chat_service_message_sequence_anchor_test.dart:150-151` 明写「把 user 侧注入
#   纳入有序指纹」）⇒ 实测 len=1583、role=user。
#   ⚠️ 注意量级关系：1583 > 977（协议后缀）且 > 22（另两例的学员正文原样）
#      ⇒ 这正是「注入确实发生了」的算术证据，也是本段下限自检的依据。
#
# 为什么既有锚点不够：锚点测试只做「**变了就红**」，而重冻（`UPDATE_SNAPSHOTS=true`）
#   一次即可把增量写进新基线 ⇒ **有指纹、没有上限**。本段补的就是上限：
#   `重冻 ≠ 获准增长`（重冻后不重钉本段 ⇒ 红灯，不是绿灯）。
#
# ★ 沿革（T-20261024-13 A1 甲案 · C2 补钉）：
#   此前钉表只有 `..._fulltext` 一例，而「学员只诊断一段粘贴文本 / 一句引用」
#   （**没有**章节全文）是唯一正常业务路径缺口、零覆盖。本轮补夹具
#   `p2_yuesheng_diagnosis_nofulltext`（与前者逐字段相同，仅 `chapterFullText` 为 null）
#   并**同批补两条钉值**（整条 + 五段），理由：
#     · 新例 len=1521 ≥ 977 ⇒ 覆盖扫描（`_check_user_face_coverage`）会判
#       「注入已发生却无上限」⇒ 不钉即红；
#     · 五段不钉 ⇒ 重冻快照即可让该路径的支架体积静默增长（`重冻 ≠ 获准增长`
#       对两例同等适用）。
#   余量 +0（钉值 = 实测值），与既有例同口径。
#
# 覆盖边界（如实声明，**不是全覆盖**）：
#   · 两例真的注入了协议后缀：fulltext len=1583 / nofulltext len=1521
#     （后者差 62 正是缺失的 `fullTextBlock` 段：8+0+977+349+185+2=1521）；
#   · `p1_yuesheng_diagnosis[3]` / `p2_yuesheng_diagnosis[3]` 实测 len=22
#     （学员正文原样、未注入）⇒ **不受本红线约束，也不代表注入面**（钉 22 只防误改）；
#   · 该例是否代表**全部**注入路径（例如 `directExplain` / `fadingBlock` 非空的分支）
#     = **未测**，不得据此声称「注入面已全部设限」。
# ─────────────────────────────────────────────────────────────

# 键 = `快照名[消息下标]`；值 = (实测 len 上限, 冻结时的 fnv)。贴实测、余量 +0。
    # ★ 2026-10-30 第十七次重钉：fulltext[3] 1583→1644（+61）fnv 100f00a384794e7d→4c74e83aee3f265c；
    #   nofulltext[3] 1521→1582（+61）fnv 49d7de888531ca6d→6c29c09e0ac47f8c。
    #   方向 = T-20261024-05 批2 suffix 模板增 excluded 行（+61）；两 case 均注入 suffix ⇒ 两键同增。
    # ★ 2026-11-12 第十八次重钉：fulltext[3] 1644→1689（+45）fnv →561933eca7c866c；
    #   nofulltext[3] / attachment[3] 1582→1627（+45）fnv →364a4b66429f78dc。
    #   方向 = 协议后缀人格约束批 suffix +45（CONST_REDLINE 同因同步）；
    #   值来源 = UPDATE_SNAPSHOTS=true 重冻 injection_segments_anchor.json +
    #   message_sequence_anchor.json（与门禁 18 实测输出逐位互证）。
    # ★ 2026-11-12 第十九次重钉：fulltext[3] 1689→1747（+58）fnv →53c8c5a1454d7005；
    #   nofulltext[3] / attachment[3] 1627→1685（+58）fnv →356061c8d74ec655。
    #   方向 = 100 字基线边界句批 suffix +58（CONST_REDLINE 同因同步）；
    #   2026-10-31 T-20261027-05 A1：附件例并入本表（与 nofulltext **逐值相同**——
    #   附件不改文本注入面；不并入则覆盖扫描判「注入已发生却无上限」）。
_USER_FACE_KEYS = ['p2_yuesheng_diagnosis_fulltext[3]',
                   'p2_yuesheng_diagnosis_nofulltext[3]',
                   'p2_yuesheng_diagnosis_attachment[3]']
USER_FACE_REDLINE = {k: _pin_pair('message_sequence.' + k)
                     for k in _USER_FACE_KEYS}

# ── 附件面（T-20261027-05 A1）──────────────────────────────────────────
# 为什么单开一张表：`len` 只量 `ChatMessage.content` 文本，**附件进的是
# `contentBlocks`**（`ChatContentBlock.text` / `.imageUrl`）⇒ 同一句正文
# 可以带 0 字也可以带 400 KB 图，`len` **逐值不动**（本批 attachment 例与
# nofulltext 例都是 1582）。没有这张表，「附件体积」在门禁里完全不可见。
#
# 键 = `快照名[消息下标]`；值 = (实测 blocksLen 上限, 冻结时的 blocksFnv)。
# blocksLen / blocksFnv 由锚点测试对 `contentBlocks` 按
# `type \u0000 payload` + `\u0001` 拼接后取值（不是图片字节数，是拼接串长度）。
    # ★ 2026-11-12 第十九次重钉：401666→401724（+58）blocksFnv →50efb7c791725b82。
    #   同因（100 字基线边界句批 suffix +58，随文本注入面同步）；值来源 = 检查器实测输出。
_USER_FACE_BLOCKS_KEYS = ['p2_yuesheng_diagnosis_attachment[3]']
USER_FACE_BLOCKS_REDLINE = {k: _pin_blocks('message_sequence.' + k)
                            for k in _USER_FACE_BLOCKS_KEYS}

# ── 分块链 user 消息（T-20261027-05 A2）────────────────────────────────
# 键 = `快照名[chunk 下标].user`；值 = (实测 len 上限, 冻结 fnv)。
# ★ 这是**形状钉**（分块边界 + 正文逐字节），不是正文长度上限 —— 正文长度由
#   用户输入决定；`single_paragraph_20000` 一例把「无分隔符长段整段成块」的
#   现状钉住（见 chunk_message_anchor_test.dart 头注：真加切分上限须另立卡）。
    # T-20261031-02 第三级降级（句末切分 / 单句硬切）后的实测值：
# 键集合也不手抄：由 pins.json 的 chunk_message.* 直接生成（20 条）
_CHUNK_KEYS_EXPECTED = 20  # ← 结构钉：case 增删须同步（见 _check_chunk_user 注释）
CHUNK_USER_REDLINE = {
    k.split('chunk_message.')[1].replace('.user[', '['): _pin_pair(k)
    for k in _PINS if k.startswith('chunk_message.')
}

# 下限自检：注入后的 user 消息必须**至少**装得下协议后缀本体，否则说明
# 「量到的其实是学员正文」——即钉错对象（本缺口历史上已钉错两次）。
_USER_FACE_MIN_EXTRA = CONST_REDLINE['kDiagnosisProtocolSuffix'][0]

# ── 五段读数（ADR-0009 · T-20261024-13 A 块）─────────────────────────────
# 段 = **拼接边界**（`InjectionSegments`），不是文本分隔符：空行属于正文内容，
# 段数会随学员输入变化 ⇒ 上限钉不住。
#
# ★ 与 `USER_FACE_REDLINE`（整条 1583）的关系：整条**保留为松上限**
#   （防装配层爆量），但**不作主量** —— 整条里 1511 是系统注入，
#   学员正文一变长（3000–4000 字是正常输入）就顶红，而支架膨胀会被正文缩短
#   抵消 ⇒ 两个方向互相掩盖。
#
# ★ 下列值为**锚点实测**（本轮 `injection_segments_anchor.json` 写出，非手填）：
#   fulltext：8 + 62 + 977 + 349 + 185 = 1581，加装配 `\n\n` 2 = **1583**
#   ⇒ 与 `USER_FACE_REDLINE` 的整条值逐值吻合（差 2 就是那个分隔符）。
#   ★ 沿革（T-20261024-13 A1 甲案 · C2）：新增 `..._nofulltext` 五段钉值。
#     该例 `chapterFullText` 为 null ⇒ `fullTextBlock` 段长 **0**（fnv 为空串指纹），
#     其余四段与 fulltext 例**逐值相同**（8 / 977 / 349 / 185）—— 这正说明本轮只换了
#     「有无全文」一个维度；若哪天其余四段也变了，就不是 C2 而是另有变量混入。
    # T-20261027-05 A1：附件例五段与 nofulltext **逐值相同** —— 这本身是证据：
    # 附件只走 `contentBlocks`，不改变文本注入面（所以必须另立 blocks 钉表）。
def _face_segments():
    out = {}
    for k, v in _PINS.items():
        p = 'injection_segments.'
        if not k.startswith(p):
            continue
        case, seg = k[len(p):].split('.')
        out.setdefault(case, {})[seg] = (v['len'], v['fnv'])
    return out


# 段数结构钉（同 _CHUNK_KEYS_EXPECTED 的理由）：本表由 pins.json 生成，
# case 整体消失时表会跟着缩水、逐 key 比对不报错 ⇒ 用规模兜住。
_FACE_CASES_EXPECTED = 3


USER_FACE_SEGMENTS = _face_segments()

# 段名 = 拼接顺序的真源；必须与 `InjectionSegments.names` 逐字一致。
# 漂了就是「量错对象」⇒ 判据要红，不许静默跳过。
USER_FACE_SEGMENT_NAMES = (
    'studentBody',
    'fullTextBlock',
    'protocolSuffix',
    'directExplain',
    'fadingBlock',
)


def _check_user_face(out):
    """注入后的 user 消息：逐键比上限 + 比指纹 + role/下限结构自检。"""
    print('\n=== 注入后的 user 消息面（T-20261024-13 缺口 1）===')
    if not os.path.exists(MSG_SEQ):
        print('  ★快照缺失：%s' % MSG_SEQ)
        out['violations'].append('message_sequence 快照缺失 ⇒ user 注入面不可判')
        return
    d = json.load(io.open(MSG_SEQ, encoding='utf-8'))

    for key, (lim, fnv_frozen) in sorted(USER_FACE_REDLINE.items()):
        msg = _resolve_msg(d, key)
        if msg is None:
            print('  %-40s ★快照中无此路径' % key)
            out['violations'].append('%s: 快照缺该路径' % key)
            continue
        act = msg.get('len')
        role = msg.get('role')
        fnv = msg.get('fnv')
        if not isinstance(act, int):
            print('  %-40s ★缺 int 型 len' % key)
            out['violations'].append('%s: 缺 int 型 len' % key)
            continue
        out.setdefault('user_face_actual', {})[key] = act
        _, tag = _pin_verdict(out, key, act, lim, '上限')
        print('  %-40s %6d  上限 %6d  余量 %+6d  %s'
              % (key, act, lim, lim - act, tag))
        if fnv != fnv_frozen:
            print('  %-40s ★fnv %s ≠ 冻结 %s' % (key, fnv, fnv_frozen))
            out['violations'].append(
                '%s: fnv %s ≠ 冻结 %s ⇒ 字节变了（等长替换或重冻未重钉上限）'
                % (key, fnv, fnv_frozen))
        # 结构自检①：这条必须是 user 消息（若变 system ⇒ 下标指向了别的消息）
        if role != 'user':
            print('  %-40s ★role=%s（应为 user）' % (key, role))
            out['violations'].append(
                '%s: role=%s 应 user ⇒ 下标已漂移，须先核装配再改本段'
                % (key, role))
        # 结构自检②：长度必须装得下协议后缀本体（否则钉的是学员正文 = 钉错对象）
        if act < _USER_FACE_MIN_EXTRA:
            print('  %-40s ★%d < 协议后缀 %d，注入未发生'
                  % (key, act, _USER_FACE_MIN_EXTRA))
            out['violations'].append(
                '%s: %d < 协议后缀 %d ⇒ 该消息没有注入协议文本，'
                '本红线量错了对象（缺口 1 的真实对象是注入**之后**的 user 消息）'
                % (key, act, _USER_FACE_MIN_EXTRA))


def _check_user_face_segments(out):
    """注入后 user 消息的**五段**读数（ADR-0009 · T-20261024-13 A 块）。

    三道判据缺一不可：
      ① 快照缺失 ⇒ FAIL（缺失是事故，不是「没变化」）；
      ② 段名/段数不符 ⇒ FAIL（区分「没注入」与「没量到」，防只判前 N 段）；
      ③ 逐段 `len`（`pin == actual`，超限与脱钩分开报）+ 逐段 `fnv`。
    """
    print('\n=== 注入后 user 消息**按段**（ADR-0009 · T-20261024-13 A 块）===')
    if not os.path.exists(MSG_SEQ_SEGMENTS):
        print('  ★分段快照缺失：%s' % MSG_SEQ_SEGMENTS)
        out['violations'].append('分段快照缺失 ⇒ 分段判据不可判（缺失不是没变化）')
        return
    d = json.load(io.open(MSG_SEQ_SEGMENTS, encoding='utf-8'))
    if len(USER_FACE_SEGMENTS) != _FACE_CASES_EXPECTED:
        out['violations'].append(
            'USER_FACE_SEGMENTS 规模 %d ≠ 结构钉 %d ⇒ 注入 case 增删过（与 _face_segments 同源，'
            '逐 key 比对照不出来）' % (len(USER_FACE_SEGMENTS), _FACE_CASES_EXPECTED))
        return
    for case, segs in sorted(USER_FACE_SEGMENTS.items()):
        node = d.get(case)
        if not isinstance(node, dict):
            print('  %-40s ★快照中无该 case' % case)
            out['violations'].append('%s: 分段快照缺该 case' % case)
            continue
        got_names = tuple(node.keys())
        if got_names != USER_FACE_SEGMENT_NAMES:
            print('  %-40s ★段名/段数不符：%s' % (case, got_names))
            out['violations'].append(
                '%s: 段为 %s，应为 %s ⇒ 拼接式变了或量错对象'
                % (case, got_names, USER_FACE_SEGMENT_NAMES))
            continue
        for name in USER_FACE_SEGMENT_NAMES:
            lim, fnv_frozen = segs[name]
            act = node[name].get('len')
            fnv = node[name].get('fnv')
            if not isinstance(act, int):
                print('  %-40s ★缺 int 型 len' % (case + '.' + name))
                out['violations'].append('%s.%s: 缺 int 型 len' % (case, name))
                continue
            _, tag = _pin_verdict(out, '%s.%s' % (case, name), act, lim, '上限')
            print('  %-40s %6d  上限 %6d  余量 %+6d  %s'
                  % (case + '.' + name, act, lim, lim - act, tag))
            if fnv != fnv_frozen:
                print('  %-40s ★fnv %s ≠ 冻结 %s'
                      % (case + '.' + name, fnv, fnv_frozen))
                out['violations'].append(
                    '%s.%s: fnv %s ≠ 冻结 %s ⇒ 该段字节变了'
                    % (case, name, fnv, fnv_frozen))


def _check_user_face_coverage(out):
    """覆盖扫描（A 块 Q1 · 报批稿 §1）：快照里**全部** role=user 消息的反向核对。

    `_check_user_face` 只遍历 `USER_FACE_REDLINE` 的**钉表键** ⇒ 某个 case 悄悄
    开始往 user 消息注入内容（len 超过协议后缀本体）却没有任何上限时，它无法变红
    （R1 实证：HEAD 代码对该变异 rc=0）。本函数以**快照为遍历面**补这个方向：
      · len ≥ 协议后缀本体（977）⇒ 注入已发生 ⇒ 该消息**必须**在钉表里
        （钉了 = 有上限；未钉 ⇒ 红）；
      · len < 977 ⇒ 没有注入 ⇒ **不许**在钉表里（钉了 ⇒ 红，且会同时撞
        `_check_user_face` 结构自检②「量错了对象」）。
    ⚠️ 不引入任何新的下限（`DECISIONS §4-312④`：注入面不设非退化下限）——
      977 是协议后缀的**既有实测长度**（`CONST_REDLINE` 的 fnv/length 双钉值），
      此处只用作「注入是否已发生」的判据，不是给注入面设体积下限。
    ⚠️ 覆盖边界（如实声明）：只扫 `message_sequence_anchor.json` 里已入库的用例；
      快照外的运行时注入路径不在本扫描面内（与 `_check_bypass` 同款声明）。
    """
    print('\n=== user 消息覆盖扫描（A 块 Q1 · 有注入必须有上限）===')
    if not os.path.exists(MSG_SEQ):
        # fail-closed：与 _check_user_face 对缺失快照的口径一致（缺失 = 事故）
        print('  ★快照缺失：%s' % MSG_SEQ)
        out['violations'].append('message_sequence 快照缺失 ⇒ user 覆盖扫描不可判')
        return
    d = json.load(io.open(MSG_SEQ, encoding='utf-8'))

    pinned = set(USER_FACE_REDLINE)
    threshold = _USER_FACE_MIN_EXTRA  # = 协议后缀本体 977（注入已发生的判据）
    n_user = n_big = 0
    for case in sorted(d):
        seq = d[case]
        if not isinstance(seq, list):
            continue  # meta 等非消息列表键
        for i, msg in enumerate(seq):
            if not isinstance(msg, dict) or msg.get('role') != 'user':
                continue
            key = '%s[%d]' % (case, i)
            act = msg.get('len')
            n_user += 1
            if not isinstance(act, int):
                print('  %-40s ★缺 int 型 len' % key)
                out['violations'].append('%s: 缺 int 型 len' % key)
                continue
            if act >= threshold:
                n_big += 1
                if key in pinned:
                    print('  %-40s %6d  已钉上限 OK' % (key, act))
                else:
                    print('  %-40s %6d  ★有注入却无上限' % (key, act))
                    out['violations'].append(
                        '%s: len=%d ≥ 协议后缀 %d ⇒ 注入已发生却无上限'
                        '（未列入 USER_FACE_REDLINE）' % (key, act, threshold))
            elif key in pinned:
                print('  %-40s %6d  ★无注入却列入钉表' % (key, act))
                out['violations'].append(
                    '%s: len=%d < 协议后缀 %d ⇒ 没有注入却钉了上限（钉错对象）'
                    % (key, act, threshold))
            else:
                print('  %-40s %6d  未注入未钉 OK' % (key, act))
    print('  扫描 %d 条 role=user 消息，其中 %d 条 len ≥ %d（协议后缀本体）'
          % (n_user, n_big, threshold))


def _check_user_blocks(out):
    """附件面（`contentBlocks`）：blocksLen 上限 + blocksFnv + 双向覆盖。

    `_check_user_face` 量的是 `content` 文本；附件（`ChatContentBlock.text` /
    `.imageUrl`）不在其中 ⇒ 只钉文本等于「附件可以无限长、且可换内容不报」。
    本函数补两个方向：
      · 钉表键：blocksLen 必须 == 上限（`_pin_verdict`，pin==actual）且 fnv 逐字相等；
      · 覆盖：快照里任何 user 消息只要带块（blocksLen>0）就必须在钉表里；
        钉表键必须真的带块（否则钉了个空对象 = 假看守，fail-closed）。
    快照只在**带附件时**写 blocksLen ⇒ 缺字段 = 无附件，不是「量不到」；
    但钉表键缺字段 = 事故（与 `_check_user_face` 对缺失路径的口径一致）。
    ⚠️ 覆盖边界：只扫 `message_sequence_anchor.json` 已入库用例（同 `_check_bypass`）。
    """
    print('\n=== 附件面 contentBlocks（T-20261027-05 A1）===')
    if not os.path.exists(MSG_SEQ):
        print('  ★快照缺失：%s' % MSG_SEQ)
        out['violations'].append('message_sequence 快照缺失 ⇒ 附件面不可判')
        return
    d = json.load(io.open(MSG_SEQ, encoding='utf-8'))

    for key, (lim, fnv_frozen) in sorted(USER_FACE_BLOCKS_REDLINE.items()):
        msg = _resolve_msg(d, key)
        if msg is None:
            print('  %-40s ★快照中无此路径' % key)
            out['violations'].append('%s: 快照缺该路径（附件面）' % key)
            continue
        act = msg.get('blocksLen')
        fnv = msg.get('blocksFnv')
        if not isinstance(act, int) or act <= 0:
            print('  %-40s ★钉了附件上限但快照无 blocksLen' % key)
            out['violations'].append(
                '%s: 钉了附件上限却无 blocksLen>0 ⇒ 假看守（附件没进快照）' % key)
            continue
        out.setdefault('user_blocks_actual', {})[key] = act
        _, tag = _pin_verdict(out, key + '.blocks', act, lim, '上限')
        print('  %-40s %6d  上限 %6d  余量 %+6d  %s'
              % (key + '.blocks', act, lim, lim - act, tag))
        if fnv != fnv_frozen:
            print('  %-40s ★blocksFnv %s ≠ 冻结 %s' % (key, fnv, fnv_frozen))
            out['violations'].append(
                '%s: blocksFnv %s ≠ 冻结 %s ⇒ 附件字节变了（等长替换或重冻未重钉）'
                % (key, fnv, fnv_frozen))

    pinned = set(USER_FACE_BLOCKS_REDLINE)
    n_blocks = 0
    for case in sorted(d):
        seq = d[case]
        if not isinstance(seq, list):
            continue
        for i, msg in enumerate(seq):
            if not isinstance(msg, dict) or msg.get('role') != 'user':
                continue
            act = msg.get('blocksLen')
            if not isinstance(act, int) or act <= 0:
                continue  # 无附件（或非 int ⇒ 由 _check_user_face 的 len 口径兜）
            key = '%s[%d]' % (case, i)
            n_blocks += 1
            if key in pinned:
                print('  %-40s %6d  已钉附件上限 OK' % (key, act))
            else:
                print('  %-40s %6d  ★带附件却无上限' % (key, act))
                out['violations'].append(
                    '%s: blocksLen=%d ⇒ 带附件却无上限'
                    '（未列入 USER_FACE_BLOCKS_REDLINE）' % (key, act))
    print('  扫描 %d 条带附件 role=user 消息' % n_blocks)


def _check_chunk_user(out):
    """分块链 user 消息：逐 chunk (len,fnv) 钉 + 结构/覆盖自检（T-20261027-05 A2）。

    三道判据缺一不可：
      ① 快照缺失 / 零例 ⇒ FAIL（缺失是事故；空扫不是通过）；
      ② 钉表键 ⇄ 快照条目**双向相等**（少 = 覆盖缩水；多 = 残留或钉错对象）；
      ③ 逐键 `len == 上限`（pin==actual，`_pin_verdict`）+ fnv 逐字相等。
    另加**派生关系**（不另立钉，改结构时自动跟随）：
      · `len(user) == chunkCount`（记录条数与实际块数脱钩 = 半截读数）；
      · `chunkCount == 1 ⇒ user[0].len == sourceLen`（未切分 ⇒ 正文整段）；
      · 任一 `user.len > sourceLen` ⇒ 红（块不可能比源文长）。
    """
    print('\n=== 分块链 user 消息（T-20261027-05 A2）===')
    if not os.path.exists(CHUNK_MSG):
        print('  ★快照缺失：%s' % CHUNK_MSG)
        out['violations'].append('chunk_message 快照缺失 ⇒ 分块链 user 面不可判')
        return
    d = json.load(io.open(CHUNK_MSG, encoding='utf-8'))

    pinned = set(CHUNK_USER_REDLINE)
    # 结构钉（与 §12-③ `hasLength(8)` 同类：锚集合**规模**，不锚 pin 值）：
    # 本表由 pins.json 生成，若某个 case 从 anchor 测试里整体消失，快照与 pins 会
    # 一同缩水 ⇒ 逐键比对「各自都比得上」而静默过关；改前的手写清单会在
    # 「快照缺该 case」处红。钉住规模即保住那一层。合法新增 case 时同步改这个数。
    if len(CHUNK_USER_REDLINE) != _CHUNK_KEYS_EXPECTED:
        out['violations'].append(
            'CHUNK_USER_REDLINE 规模 %d ≠ 结构钉 %d ⇒ 分块 case 增删过'
            % (len(CHUNK_USER_REDLINE), _CHUNK_KEYS_EXPECTED))
        return
    seen = set()
    for case in sorted(d):
        node = d[case]
        if case == 'meta' or not isinstance(node, dict):
            continue
        user = node.get('user')
        source_len = node.get('sourceLen')
        chunk_count = node.get('chunkCount')
        if not isinstance(user, list) or not user:
            print('  %-40s ★无 user 读数（空扫不是通过）' % case)
            out['violations'].append('%s: 快照无 user 读数' % case)
            continue
        if len(user) != chunk_count:
            print('  %-40s ★user 条数 %d ≠ chunkCount %s'
                  % (case, len(user), chunk_count))
            out['violations'].append(
                '%s: user 条数 %d ≠ chunkCount %s ⇒ 记录与块数脱钩'
                % (case, len(user), chunk_count))
        if chunk_count == 1 and isinstance(source_len, int):
            if user[0].get('len') != source_len:
                print('  %-40s ★未切分但 user.len %s ≠ sourceLen %d'
                      % (case, user[0].get('len'), source_len))
                out['violations'].append(
                    '%s: chunkCount=1 但 user.len %s ≠ sourceLen %d ⇒ 正文被改写/截断'
                    % (case, user[0].get('len'), source_len))
        for i, msg in enumerate(user):
            key = '%s[%d]' % (case, i)
            seen.add(key)
            act = msg.get('len')
            fnv = msg.get('fnv')
            if not isinstance(act, int):
                print('  %-40s ★缺 int 型 len' % key)
                out['violations'].append('%s: 缺 int 型 len' % key)
                continue
            if isinstance(source_len, int) and act > source_len:
                print('  %-40s ★块长 %d > 源长 %d' % (key, act, source_len))
                out['violations'].append(
                    '%s: 块长 %d > 源长 %d ⇒ 装配混入了块外内容'
                    % (key, act, source_len))
            if key not in pinned:
                print('  %-40s %6d  ★未钉（新增块/边界变了）' % (key, act))
                out['violations'].append(
                    '%s: len=%d 未列入 CHUNK_USER_REDLINE ⇒ 分块链新增读数面'
                    '没有上限（重钉须对账）' % (key, act))
                continue
            lim, fnv_frozen = CHUNK_USER_REDLINE[key]
            _, tag = _pin_verdict(out, key, act, lim, '上限')
            print('  %-40s %6d  上限 %6d  余量 %+6d  %s'
                  % (key, act, lim, lim - act, tag))
            if fnv != fnv_frozen:
                print('  %-40s ★fnv %s ≠ 冻结 %s' % (key, fnv, fnv_frozen))
                out['violations'].append(
                    '%s: fnv %s ≠ 冻结 %s ⇒ 正文字节变了' % (key, fnv, fnv_frozen))
    stale = sorted(pinned - seen)
    if stale:
        print('  ★钉表 %d 键在快照中不存在：%s' % (len(stale), stale))
        out['violations'].append(
            'CHUNK_USER_REDLINE 有 %d 键在快照中不存在 ⇒ 钉错对象/快照缩水：%s'
            % (len(stale), ', '.join(stale)))
    print('  扫描 %d 个 chunk 的 user 消息（钉表 %d 键）' % (len(seen), len(pinned)))


if __name__ == '__main__':
    sys.exit(main())
