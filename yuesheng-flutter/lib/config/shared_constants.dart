// ─────────────────────────────────────────────────────────────
// 跨组件共享常量 — 复刻 yuesheng-android/src/config/shared-constants.ts
// 仅搬运调度链路所需的常量（LLM / 上下文预算 / 诊断锁定 / Teacher门控等）
// UI 相关常量（素材/头像/时间格式化）暂不搬运，待 UI 批次再补
// ─────────────────────────────────────────────────────────────

import 'injection_constraints.dart';

// P0-4：directExplain 默认阈值——单点真源已迁 `types/coach_persona.dart`
// （2026-12-22 T-20261222-01：types→config 反向边，常量归 `CoachPersona.directExplainThreshold` 所属层）。
// 此处 export 保留既有读点（coach_selector_card / coach_persona_draft / prompt_assembly_service）。
// 注：Dart 要求 export 指令在全部声明之前，故置于文件头部。
export '../types/coach_persona.dart' show kDefaultDirectExplainThreshold;

/// LLM 客户端配置
class LlmConfig {
  const LlmConfig._();
  static const int testMaxTokens = 5;
  static const int testTimeoutMs = 15000;
  static const double chatTemperature = 0.3;
  static const int chatMaxTokens = 4096;
  static const int chatTimeoutMs = 60000;

  /// 流式温度（诊断链请求体取此值）。
  ///
  /// W-18 稳定性实验参数通道（2026-10-15）：`--dart-define=YS_TEST_TEMP=<0~2>`
  /// 存在且可解析时覆盖，否则恒为 0.7 —— 不传该 define 时请求体与改造前
  /// **逐字节不变**（生产零影响）；0.7 档基线轮同样不传（与 run7 通道一致）。
  /// 唯一引用点：llm_client.dart `_buildStreamRequestBody`。
  static double get streamTemperature =>
      const bool.hasEnvironment('YS_TEST_TEMP')
      ? (double.tryParse(const String.fromEnvironment('YS_TEST_TEMP')) ?? 0.7)
      : 0.7;
  static const int streamTimeoutMs =
      180000; // 流式 3 分钟兜底：SSE 大响应深求索服务器可能 40s+ 后主动断
  static const int streamConnectTimeoutMs =
      60000; // 流式连接/首字超时：模型冷启动慢时首字可能 40s+，给足阈值避免误杀
  static const int streamIdleTimeoutMs =
      20000; // 流式中段空闲超时：相邻 chunk 超 20s 视为断流，避免 UI 永久卡死
  static const int errorPreviewLength = 100;
  static const int errorPreviewLengthLong = 200;

  /// 分块分析兜底重试的 max_tokens（ADR-C80）。
  ///
  /// 推理型生产模型会把 max_tokens 预算全部耗在 reasoning 上（实测 8191/8192、
  /// content 0 token），提高预算只是推迟空内容，不是解。此值只作重试那一次的
  /// 纯输出余量——重试同时关闭推理（见 [chunkAnalysisFallbackExtraBody]），
  /// 实测单块输出 510–750 tokens，5 倍裕度。
  static const int chunkAnalysisFallbackMaxTokens = 8192;

  /// 编辑观察（editor-observation）非流式 max_tokens（ADR-C88）。
  ///
  /// ADR-C88 快速观察改非流式后，默认 chatMaxTokens(4096) 对 [YS_EDITOR]
  /// 长 JSON（3 条 observation + evidence + strengths）可能截断，导致
  /// parseEditorObservation 失败 →「快速观察未生成有效结果」。翻倍给足
  /// 输出余量（DeepSeek 单块实测 510–750 tokens，8192 为 10 倍裕度）。
  static const int editorObservationMaxTokens = 8192;

  /// 诊断入口**整章观察**通道 max_tokens（T-20261218-07 AC-5）：实时轻通道仍读 8192 的
  /// [editorObservationMaxTokens]；8192 非必然失败（4 发中 1 发 length，属采样方差），偶发空内容/截断由 AC-4 关思考重发一次兜底。
  static const int editorEntryObservationMaxTokens = 8192;

  /// 编辑观察（快速观察）非流式的最大尝试次数（ADR-C88 观测增强）。
  ///
  /// 默认 [LlmRetryPolicy.maxAttempts] = 3（1 次原始 + 2 次重试），且超时
  /// 属可重试错误（llm_retry.dart isRetryableDioError）：单超时 60s 时最坏
  /// ≈ 3×60s + 退避 ≈ 180s+，而 UI 只有一句「正在快速观察…」，用户多半等
  /// 不及手动取消——重试反而把失败变成不可观测的取消（F3）。
  ///
  /// 快速观察是写作过程中的即时反馈，等待敏感：降为 2（1 次原始 + 1 次重试），
  /// 最坏 ≈ 121s，保留对偶发网络抖动的一次容错。真机若仍嫌长再降到 1。
  static const int editorObservationMaxAttempts = 2;

  /// 分块分析兜底重试的请求体附加字段（ADR-C80）。
  ///
  /// `thinking: {"type": "disabled"}` 是探针实测**能可靠把 `reasoning_tokens`
  /// 归零**的推理控制参数（ADR-C80，3/3）。生效判据以 usage 里
  /// `reasoning_tokens` 的变化为准 —— **参数发出 ≠ 生效**。
  ///
  /// ★ **2026-09-19 订正（原断言已被实测推翻）**：本注释此前写
  /// 「`reasoning_effort` / `enable_thinking` / `reasoning.enabled` /
  /// `budget_tokens` **均被静默忽略**」—— **该断言是错的，不得再据此判断**。
  /// TH 批 E4 扩样（`deepseek-flash`，n=10/3，高峰价）实测 `reasoning_effort`
  /// **确实生效**：`low` ⇒ reasoning **−30.5%（Welch t=−2.52）**、
  /// `max` ⇒ reasoning **+319.1%（t=15.01）**。
  /// 出处：`docs/audits/TH批-思考档位用户可调-2026-09-15.md` §6.1 —— 该报告
  /// 「§6 目的」原文即写明这批是为了**推翻本注释**，但**本注释当时漏改**，
  /// 导致「`reasoning_effort` 无效」的错误口径在此后多份文档里继续流转
  /// （`docs/audits/累计整改成本总账-2026-09-15.md:143` 亦沿用，且已被
  /// `docs/external-review/2026-09-15-外部意见复核-成本模型订正与杠杆重排.md`
  /// §6.1（C6）独立标为「疑似过期」）。
  /// 产品侧档位真源 = `lib/config/reasoning_tier.dart`。
  static const Map<String, dynamic> chunkAnalysisFallbackExtraBody = {
    'thinking': {'type': 'disabled'},
  };

  /// 教学流式路径空流兜底的请求体附加字段（ADR-C94）。
  ///
  /// deepseek 系教学回合「零 content token 且流干净结束」（§3.4 判据；
  /// 不要求达成 [DONE]——length 截断后服务端可能直接关闭连接）时，
  /// 尝试 2 注入；与 [chunkAnalysisFallbackExtraBody] 值同源、命名分立
  /// （教学 / 分块两条链路独立演进，注释互指）。`thinking:
  /// {"type": "disabled"}` 是 ADR-C80 §1.2 探针 7 参数组合中唯一被
  /// DeepSeek API 稳定采纳的推理控制参数（reasoning_tokens 归零 3/3）；
  /// 生效判据 = 按 C80 §1.2 镜像用同参数非流式调用读 usage 归零为准，
  /// 参数发出 ≠ 生效。
  static const Map<String, dynamic> teachingStreamFallbackExtraBody = {
    'thinking': {'type': 'disabled'},
  };
}

/// 上下文预算（chat-service 引用注入）
class ContextBudget {
  const ContextBudget._();
  static const int totalBudget = 15000;
  static const double primaryRatio = 0.75;
  static const double secondaryRatio = 0.25;
  static const int smartTruncateMinThreshold = 60;
  static const double truncateFrontRatio = 0.6;
  static const int minPerFileBudget = 200;
  static const int manuscriptPreviewChapterCount = 2;
  static const int minPreviewBudget = 200;

  // X-043 P1：症候/技法段独立 token 预算（T-06 Lorebook 独立预算）
  //
  // 焦点症候完整 L3 定义 + 技法约 1500-2000 chars；非焦点摘要池 1500 chars。
  // charToTokenRatio=1.0，故 chars≈tokens。3500 tokens 占 maxBudget 128K 的 2.7%，
  // 低于 T-06 建议的 15-20%（19200-25600）但实际够用且更可控，避免预算过度占用。
  // 预算耗尽时按优先级截断：focus 完整 > 非 focus 摘要 > 非 focus 极简列表 > 跳过。
  static const int syndromeSectionBudget = 3500;
  static const int focusSyndromeBudget = 2000;
  static const int nonFocusSummaryPoolBudget = 1500;

  // S2（R3/R4，2026-09-13）：观察段两级预算（X-043 镜像，见
  // lib/services/observation_budget.dart）。
  // 4 个事实表观察段 × 900 = 3600 ≤ 预算表 ruleDetectors 静态上界 3750
  // （token_budget_table.dart），静态审计自洽；运行时再由 S1 闸门整段兜底。
  // 单行约 60–180 chars（含 120 字摘录）⇒ 900 预算实际容纳 ~7–12 条，
  // 与条数上限互为双保险。默认值随 R8 实测报告呈舰长终审（Q2 甲）。
  static const int observationMaxItems = 12;
  static const int observationSectionBudgetChars = 900;
}

/// 诊断锁定阈值
class DiagnosisLock {
  const DiagnosisLock._();
  static const int minEvidenceCount = 2;
  static const int consecutiveFailThreshold = 2;
  static const int disputeThreshold = 2;
}

/// 诊断相关阈值
class DiagnosisLimits {
  const DiagnosisLimits._();
  static const int repeatSyndromeThreshold = 2;
  static const int rewritePreviewLength = 60;
  static const int doubleRejectThreshold = 2;
  static const int discoveryQuestionThreshold = 2;
}

/// UI 列表限制（真源：shared-constants.ts UI_LIMITS 章节选择器部分）
class UILimits {
  const UILimits._();

  /// 章节选择器初始显示章节数（性能优化，避免一次性渲染大量章节）
  static const int chapterListInitial = 50;

  /// 章节选择器每次加载更多章节数
  static const int chapterListLoadMore = 50;

  /// 诊断最短章节字数（<100 字提示先编辑）
  static const int diagnosisWordThreshold = 100;

  /// 选段诊断最短字数（<20 字提示先扩选）
  ///
  /// 真源：RN handleDiagnoseSelection 的选段下限。此前散落在
  /// writing_coach_panel_teaching / writing_page_selection_ai 两处硬编码，
  /// ADR-C66 收敛至此。
  static const int diagnosisSelectionWordThreshold = 20;

  /// 快速观察最短正文字数（<50 字提示继续写）
  static const int quickObservationWordThreshold = 50;

  /// PhaseSummaryCard 症候变化列表最大展示条数（真源 UI_LIMITS.MAX_SYNDROME_CHANGES）
  static const int maxSyndromeChanges = 5;

  /// DiagnosisFailedCard 显示额外提示的失败次数阈值（真源 UI_LIMITS.FAILURE_WARNING_THRESHOLD）
  static const int failureWarningThreshold = 2;
}

/// 训练调度阈值
class TrainingThresholds {
  const TrainingThresholds._();
  static const int cooldownHours = 24;
  static const int stuckTrainingCount = 3;
  static const int forceUpgradeConsecutivePasses = 3;
  static const int tryUpgradeConsecutivePasses = 2;
  static const int maxDifficultyLevel = 3;
  static const double passRateImproving = 0.8;
  static const double passRateStable = 0.4;
}

/// 评估阈值
class EvaluationThresholds {
  const EvaluationThresholds._();
  static const double passRateImproving = 0.7;
  static const double passRateWorsening = 0.4;
  static const double phasePassRate = 0.7;
  static const double phaseFailRate = 0.4;
  static const double stableSubdivide = 0.5;
}

/// Token 估算与预算
class TokenEstimate {
  const TokenEstimate._();

  /// T-07：LLM 上下文总限额（context_limit）。
  ///
  /// 锚定主流 128k 上下文模型；将来切换模型时改本常量即可，下游 [maxBudget]
  /// 公式自动跟随。
  static const int contextLimit = 128000;

  /// T-07：为 Assistant 回复预留的 token 数。
  ///
  /// 公式：上下文预算 = [contextLimit] − [reservedForReply]。
  /// 取 [LlmConfig.chatMaxTokens] 上界 4096（chat completion 与 stream 共用）。
  /// stream 输出长诊断实际约 1500-2000 tokens，用上界保留充足余量，防输出
  /// 被截断导致 JSON 字段缺失。
  static const int reservedForReply = LlmConfig.chatMaxTokens;

  /// B26 + T-07：预算上限公式 = [contextLimit] − [reservedForReply]。
  ///
  /// 旧值硬编码 128000（B26 修订）→ 公式化（T-07 落地），为 Assistant 回复
  /// 显式预留 token，避免「上下文塞满 → 输出被截断 → JSON 字段缺失」故障。
  ///
  /// systemPrompt 本体实测约 55k–75k tokens（2026-09-13 重建；口径 = 锚点快照
  /// test/snapshots/skill_prompt_anchor.json 的 prompt[*].len，ratio=1.0：diagnosis
  /// 74,571 / p1 72,788 / training 68,858 / beginner 60,119 / outline 55,164。原
  /// 2026-08-18 值与出处 token_measure_temp 已过时／已删），[maxBudget] 常态不超（~70–90k）、最坏超限（预算表合计 145250）→ 闸门语义保留。
  static const int maxBudget = contextLimit - reservedForReply;

  // B26：中文口径。1 个中文字符 ≈ 1 token（原 0.4 为英文口径，导致中文严重低估、
  // 预算闸门几乎不触发）。估算公式为 length × charToTokenRatio。
  static const double charToTokenRatio = 1.0;
  static const double warningRatio = 0.8;
}

/// LLM 输入侧上下文上限（批次 B-2：输入侧上下文细化）
///
/// 历史消息追加进 LLM 输入前的条数封顶（保序取最近 N 条）。单一真源：
/// [TokenBudgetTable] 历史阶段 worstCaseTokens 由此派生，避免「同一事实
/// 多处表述」漂移（V4.12）。封顶防止长会话无界增长挤占教学注入预算；
/// 当前 user 消息总是最后一条，必然保留。TokenBudgetGuard 阶段级裁剪
/// 仍作兜底。
class LlmInputLimits {
  const LlmInputLimits._();

  /// 追加进 LLM 上下文的历史消息条数**下限**（裁剪后至少保留这么多）。
  ///
  /// 与预算表历史阶段对齐；实际窗口见 [historyStartIndex]：
  /// 下限 = 本值，上限 = [maxHistoryMessages] + [historyTrimBatch] − 1。
  static const int maxHistoryMessages = 20;

  /// 历史头部「按批对齐」裁剪的批大小（A-1b 前缀稳定化）。
  ///
  /// 逐条滑窗（`sublist(total - 20)`）会让历史首条**每轮前移**，而它是
  /// prompt 中历史块的首字节 ⇒ 上下文缓存（严格前缀匹配）从该处整段断开
  /// ⇒ 追加式历史每轮全价 miss。改为「超出 cap+batch 才裁、裁到 batch
  /// 对齐点」后，头部在约 `batch / 2` 轮内保持不动，历史块即可复用缓存。
  static const int historyTrimBatch = 10;

  /// A-1b：给定历史**总条数**，返回应上送的起始下标。
  ///
  /// 返回值恒为 [historyTrimBatch] 的整数倍且单调不减 ⇒ 相邻轮次头部
  /// 在多数轮次相同 ⇒ 历史字节与前轮形成严格前缀。保留条数落在
  /// `[maxHistoryMessages, maxHistoryMessages + historyTrimBatch - 1]`。
  static int historyStartIndex(int total) {
    final excess = total - maxHistoryMessages;
    return excess <= 0 ? 0 : (excess ~/ historyTrimBatch) * historyTrimBatch;
  }
}

/// Teacher 门控配置（已启用）
class TeacherGate {
  const TeacherGate._();
  static const bool enabled = true;
  static const double teacherTemperature = 0.2;
  static const int teacherMaxTokens = 1500;
  static const int editorPronouncedThreshold = 1;
  static const int editorAgainstThreshold = 2;
  static const int diagnosisSyndromeCountThreshold = 3;
}

/// 焦点切换阈值
class FocusSwitch {
  const FocusSwitch._();
  static const int threshold = 3;
}

/// 文件解析阈值（真源：shared-constants.ts FILE_PARSER_LIMITS）
class FileParserLimits {
  const FileParserLimits._();

  /// 导入文件大小上限（字节）。超过即拒绝读入，避免超大文本整文件
  /// 进内存（bytes + 解码 String + split 行列表叠加）触发 OOM 闪退。
  static const int maxImportBytes = 10 * 1024 * 1024; // 10MB

  /// 章节标题最大长度（txt 正则匹配模式）
  static const int chapterTitleMaxLength = 50;

  /// 一级标题最大长度（markdown # 模式）
  static const int heading1MaxLength = 80;
}

/// 学员画像：能力等级判定阈值
/// 真源：shared-constants.ts PROFICIENCY_THRESHOLDS
class ProficiencyThresholds {
  const ProficiencyThresholds._();
  // 初级判定
  static const int beginnerL3CountThreshold = 3;
  static const int beginnerL2CountThreshold = 5;
  static const double maxBeginnerL3Confidence = 0.9;
  static const double baseBeginnerL3Confidence = 0.4;
  static const double maxBeginnerL2Confidence = 0.8;
  static const double baseBeginnerL2Confidence = 0.3;
  // 高级判定
  static const int advancedRecentWindow = 5;
  static const int advancedRecentMin = 3;
  static const double advancedConfidence = 0.8;
  // 中级判定（样本数 → 置信度）
  static const int intermediateLowSampleThreshold = 3;
  static const int intermediateMidSampleThreshold = 10;
  static const double lowSampleConfidence = 0.4;
  static const double midSampleConfidence = 0.7;
  static const double highSampleConfidence = 0.9;
  // 停滞检测
  static const int stagnationMinSessions = 3;
  static const int stagnationMinDiagnoses = 5;
  static const int stagnationMinSeverityHistory = 4;
}

/// 学员画像：症候优先级评分权重
/// 真源：shared-constants.ts SYNDROME_PRIORITY_WEIGHTS
class SyndromePriorityWeights {
  const SyndromePriorityWeights._();
  static const double frequencyFactor = 1.5;
  static const double severityFactor = 3;
  static const double trendWorsening = 2;
  static const double trendImproving = -1;
  static const double stateInProgress = 3;
  static const double stateIdentified = 1;
  static const double stateMastered = -5;
}

/// 学员画像：认知风格阈值
/// 真源：shared-constants.ts COGNITIVE_STYLE_THRESHOLDS
class CognitiveStyleThresholds {
  const CognitiveStyleThresholds._();
  static const double analyticalRatio = 2;
  static const double intuitiveRatio = 0.5;
  static const double analyticalMaxConfidence = 0.9;
  static const double analyticalBaseConfidence = 0.4;
  static const double analyticalStepFactor = 0.05;
  static const double mixedMaxConfidence = 0.6;
  static const double mixedBaseConfidence = 0.3;
  static const double mixedStepFactor = 0.03;
}

/// 态度切换阈值
class AttitudeThresholds {
  const AttitudeThresholds._();
  static const int suggestionCooldownMs = 10 * 60 * 1000;
  static const int minMessageCount = 5;
  static const double upgradeSeverityThreshold = 2.2;
  static const double upgradeSeverityThresholdHigh = 1.8;
  static const int upgradeSyndromeCount = 2;
  // 对齐教学策略（skill_registry §态度档位切换）：用户挫败/负反馈 → 降档；积极跟上 → 升档
  static const int negativeFeedbackDowngradeCount = 3;
  static const int upgradeMessageCountHigh = 15;
  static const int positiveFeedbackUpgradeCount = 4;
  static const int downgradeMessageCount = 10;
  static const double downgradeSeverityThreshold = 1.2;
  static const int downgradeSyndromeCount = 1;
}

/// 设定资料库第二批·模板可学习：属性名建议常量。
class AttributeTemplate {
  const AttributeTemplate._();

  /// 静态基础模板（chips 建议，非强制表单）
  static const List<String> suggestions = [
    '性格',
    '职业',
    '身份',
    '外貌',
    '关系',
    '经历',
    '目标',
    '习惯',
    '口头禅',
    '背景',
  ];

  /// 可学习阈值：作品内 `source == user` 断言属性名出现 ≥2 次回填建议
  static const int learnedMinUses = 2;

  /// 学习到的属性名截断上限（防 chips 过长）
  static const int learnedLimit = 8;
}

/// 判决词黑名单（editor-validator / teacher-validator 共享）
const List<String> verdictDangerousWords = [
  '应该',
  '必须',
  '务必',
  '应当',
  '你要',
  '你可以试着',
  '需要修改',
  '需要重写',
  '需要调整',
  '需要增加',
  '需要删除',
  '需要补充',
  '重写',
  '不好',
  '失败',
  '糟糕',
  '拖沓',
  '平庸',
  '缺陷',
  '建议你',
  '修改成',
  '改成',
];

/// 批次4（4.6）：诊断 V-02 判定句词表——"你+指令动词"句式（AI 不应替学员做决定）。
/// 与 [verdictDangerousWords] 同源语义，按角色策略引用：
///   - diagnosis_validator V-02：仅记录（warning 级）
///   - editor_validator / teacher_validator：hard-limit 拦截（verdictDangerousWords）
/// 抽为共享常量防双份维护漂移。
const List<String> diagnosisVerdictPhrases = [
  '你应该',
  '你务必',
  '你必须',
  '你要',
  '你可以试着',
];

/// 批次4（4.4）：学员负反馈关键词——"太深奥/听不懂/太快了"类挫败信号，
/// 用于代码层识别态度降档触发（补充 suggestAttitudeAdjustment 的负反馈计数）。
const List<String> negativeFeedbackPhrases = [
  '太深奥',
  '听不懂',
  '太快了',
  '换个说法',
  '看不懂',
  '太复杂',
  '不明白',
  '跟不上了',
  '你说慢点',
];

/// 批次4（4.4）：负反馈检测——文本命中负反馈关键词即视为一次挫败信号。
/// 仅做关键词包含判断（纯函数），供态度判定链路统计连续负反馈次数。
bool containsNegativeFeedback(String text) {
  for (final phrase in negativeFeedbackPhrases) {
    if (text.contains(phrase)) return true;
  }
  return false;
}

/// 临场输出约束 — 利用 LLM recency bias，在所有教学内容
/// 注入后、历史对话前追加，确保「表达密度」规则不被后续详细教学内容覆盖。
///
/// R-027：密度/示范规则正文不再手抄，引用 [InjectionConstraints] 约束目录单表
/// （唯一权威）。本块只保留「内部参考不是一次性念给学员听」这一本通道框架。
/// 合约测试锁定关键指令（「一次只抛一个点」「表达密度」「不堆叠」）不被误删。
const String kLiveOutputConstraints =
    '# 临场输出约束\n\n'
    '以上注入的教学知识、症候定义、训练素材是你的内部参考，不是让你一次性念给学员听。\n'
    '每次回复遵守当前态度档位的「表达密度」规则：'
    '${InjectionConstraints.densityOnePoint}'
    '${InjectionConstraints.demoByAttitude}'
    '不堆叠要点。';

/// 字数格式化（真源：shared-constants.ts WORD_COUNT_FORMAT + formatWordCount）
class WordCountFormat {
  const WordCountFormat._();
  static const int wanThreshold = 10000;
  static const int wanDecimals = 1;
}

/// 字数格式化：>=10000 → "1.2万字"，否则 → "3,256字"（千位分隔符）
String formatWordCount(int n) {
  if (n >= WordCountFormat.wanThreshold) {
    return '${(n / WordCountFormat.wanThreshold).toStringAsFixed(WordCountFormat.wanDecimals)}万字';
  }
  return '${_thousandSeparate(n)}字';
}

String _thousandSeparate(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    buf.write(s[i]);
    final remaining = s.length - 1 - i;
    if (remaining > 0 && remaining % 3 == 0) buf.write(',');
  }
  return buf.toString();
}
