// drift 表定义 · tables_diagnosis（结构债 `T-20261209-05` C1-2 从 tables.dart 按域拆出，纯位移）

import 'package:drift/drift.dart';

import '../../config/teaching_labels.dart' show kValidSeverities;
import 'tables_session.dart';

/// ============================================================
/// 5. diagnosis_results — 诊断结果（+ v11 teaching_focus）
/// message_id 是软引用（无外键），但有 UNIQUE(session_id, message_id)
/// ============================================================
@DataClassName('DiagnosisRow')
class DiagnosisResults extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get messageId => text()(); // 软引用，无外键
  TextColumn get syndromes =>
      text().withDefault(const Constant('[]'))(); // JSON Syndrome[]
  TextColumn get suggestedActions =>
      text().withDefault(const Constant('[]'))(); // JSON string[]
  TextColumn get rootCauseAnalysis => text().nullable()();
  TextColumn get nextFocus => text().nullable()();
  TextColumn get feedbackSummary => text().nullable()();
  RealColumn get confidence => real().withDefault(const Constant(0.0))();
  TextColumn get teachingProgress => text().nullable()(); // JSON
  TextColumn get targetRefType => text().nullable().check(
    targetRefType.isNull() |
        targetRefType.isIn(const ['manuscript', 'chapter']),
  )();
  TextColumn get targetRefId => text().nullable()();
  IntColumn get timestamp =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  TextColumn get currentTeachingFocusId => text().nullable()(); // v11 新增
  TextColumn get focusReason => text().nullable()(); // v11 新增
  // v42：诊断结论裁决态（confirmed=权威正式诊断；pending=教学轮/反问学员未确认；
  // replaced=被后续正式诊断替换的旧 pending 行）。历史行默认 confirmed。
  TextColumn get status => text()
      .withDefault(const Constant('confirmed'))
      .check(status.isIn(const ['confirmed', 'pending', 'replaced']))();

  // v50（ADR-0012 · T-20261030-01）：轮次级排除记录 JSON 文本数组。
  // 形状 [{syndrome_id, reason?}]（复用 ParsedExclusion.toJson，
  // lib/types/teaching_types.dart:444-447）。nullable 无默认 ⇒ 存量行恒 NULL
  // ⇒ 读侧解码为 const []（行为等同 v48 两列先例）。
  // B4 硬边界：本列与 active_problems（含 confirmation_status='rejected' /
  // evidence_confidence）三态同名不同义，绝不互写（.ai/adr/0012 §4）。
  TextColumn get excludedJson => text().nullable()();

  // v52 归因键（T-20261211-*）：nullable 无默认 ⇒ 存量行恒 NULL，归 `legacy` 组；
  // 拿不到 model/temp 就留 NULL，不写 '-' 冒充（纪律债 4）。理由链见
  // `.ai/reports/2026-12-11-扫描记录机制-层图与排坑.md` §七。
  TextColumn get chapterHash => text().nullable()();
  TextColumn get promptVersion => text().nullable()();
  TextColumn get ruleVersion => text().nullable()();
  TextColumn get modelId => text().nullable()();
  TextColumn get temperatureTier => text().nullable()();
  // raw_syndrome_ids：NO_OP 过滤**之前**的原始 id（`syndromes` 已被 NO_OP 裁过，
  // 直接拿它算交集会把稳定复现算成消失）。只服务读数，不进任何上屏路径。
  TextColumn get rawSyndromeIds => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {sessionId, messageId},
  ];
}

/// ============================================================
/// 6. teaching_state — 教学状态（v11 重建扩展 CHECK + v12 beginner_level）
/// session_id UNIQUE（一对一）
/// ============================================================
@DataClassName('TeachingStateRow')
class TeachingState extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().unique().references(Sessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get currentPhase => text()
      .withDefault(const Constant('P0_ENGAGE'))
      .check(
        currentPhase.isIn(const [
          'P0_ENGAGE',
          'P1_WORLD',
          'P2_PRACTICE_LOOP',
          'P3_TRAINING',
          'P4_REVIEW',
        ]),
      )();
  TextColumn get currentSubphase => text().nullable()();
  TextColumn get attitudeLevel => text().nullable()();
  TextColumn get beginnerLevel => text().nullable().check(
    beginnerLevel.isNull() |
        beginnerLevel.isIn(const [
          'N0_ENGAGE',
          'N1_ELEMENTS',
          'N2_SCENE',
          'N3_DIAGNOSE',
          'N4_INDEPENDENT',
        ]),
  )();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 7. active_problem — 活跃症候（v10/v11 confirmation_status + confirmed_at）
/// UNIQUE(session_id, syndrome_id)
/// 注意：`updated_at` **存在**（v20 批次5（5.3）加列，可空；见本类 `updatedAt`）。
/// 旧注「此表无 updated_at（原项目 T-004 修复确认）」已随 v20 失效 —— 以字段定义为准。
/// ============================================================
@DataClassName('ActiveProblem')
class ActiveProblems extends Table {
  @override
  String get tableName => 'active_problem';

  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get syndromeId => text()(); // 软引用
  TextColumn get syndromeName => text().withDefault(const Constant(''))();
  TextColumn get severity => text()
      .withDefault(const Constant('L2'))
      .check(severity.isIn(kValidSeverities))();
  TextColumn get status => text()
      .withDefault(const Constant('active'))
      .check(status.isIn(const ['active', 'resolved']))();
  TextColumn get confirmationStatus => text()
      .withDefault(const Constant('suspected'))
      .check(
        confirmationStatus.isIn(const [
          'suspected',
          'confirmed',
          'rejected',
          'ignored',
        ]),
      )();
  TextColumn get teachingState => text().nullable().check(
    teachingState.isIn(const [
      'identified',
      'in_progress',
      'consolidating',
      'mastered',
    ]),
  )();
  IntColumn get confirmedAt => integer().nullable()();

  /// ★ 治理续批第二批（2026-10-20 · R-027 批准，schema v48）：形态要素 (a) ——
  /// 成段出现的设定/背景事实条数（单句带过 = 1）。
  ///
  /// 只量**形式**症候（信息倾泻类，如 P002），由 LLM 显式输出（组合⑤双要素同源）。
  /// ⚠️ 存量行恒为 NULL ⇒ 资格闸 v2 按 v1 行为处理（不回头、不放行、不拦截）。
  IntColumn get formFactCount => integer().nullable()();

  /// ★ 治理续批第二批（2026-10-20 · R-027 批准，schema v48）：形态要素 (b) ——
  /// 结构标记：expository（论文式/说明书结构）/ interruption（读者关切时刻被打断）/
  /// narrative（叙事流内、无结构标记）。
  TextColumn get formStructure => text().nullable().check(
    formStructure.isIn(const ['expository', 'interruption', 'narrative']),
  )();

  /// 证据把握度（信心系统 Part B）：本地计算（证据强度+复现），0-1。
  /// 弱把握（< kWeakEvidenceConfidence）且未确认 → 不进活跃症候注入/教学焦点。
  RealColumn get evidenceConfidence => real().nullable()();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get resolvedAt => integer().nullable()();
  IntColumn get updatedAt => integer().nullable()(); // v20 批次5（5.3）最后更新时间

  /// v53（ADR-0021 · 软移除）：用户「移除条目」的惰性时间戳（unix 秒，可空）。
  ///
  /// 语义：移除 = 打 `removed_at` 标记（行保留、`status` 仍 `active`、不写
  /// `resolved_at`），不再物理删行。读侧过滤 `removed_at IS NULL`；已移除行
  /// 不进活跃集合 / 复发序列 / 成长与进度聚合。
  /// nullable 无默认 ⇒ 存量行恒 NULL；旧版本安全忽略本列（惰性列，见 ADR-0021 §七）。
  IntColumn get removedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {sessionId, syndromeId},
  ];
}

/// ============================================================
/// 8. student_model — 学员画像（+ v4 onboarding_data + v13 style_profile）
/// session_id ON DELETE SET NULL（不级联删）
/// ============================================================
@DataClassName('StudentModelRow')
class StudentModels extends Table {
  @override
  String get tableName => 'student_model';

  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.setNull)();
  TextColumn get attitudePreference => text().nullable()();
  TextColumn get teachingHistory =>
      text().withDefault(const Constant('[]'))(); // JSON
  TextColumn get onboardingData => text().nullable()(); // JSON，v4 新增
  TextColumn get styleProfile => text().nullable()(); // JSON，v13 新增（写作风格画像）
  TextColumn get styleFingerprint => text().nullable()(); // JSON，v15 新增（定量指纹）
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 13. teacher_suggestion — 教师建议（v8 新增）
/// ============================================================
@DataClassName('TeacherSuggestionRow')
class TeacherSuggestions extends Table {
  @override
  String get tableName => 'teacher_suggestion';

  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get messageId =>
      text().references(Messages, #id, onDelete: KeyAction.cascade)();
  TextColumn get source =>
      text().check(source.isIn(const ['editor', 'diagnosis']))();
  TextColumn get teachingDecision =>
      text().check(teachingDecision.isIn(const ['guide', 'train']))();
  TextColumn get targetSyndromeId => text().nullable()();
  TextColumn get targetDimension => text().nullable()();
  TextColumn get taskType => text().check(
    taskType.isIn(const ['rewrite', 'analyze', 'compare', 'generate']),
  )();
  TextColumn get taskDescription => text()();
  TextColumn get difficulty =>
      text().check(difficulty.isIn(const ['easy', 'medium', 'hard']))();
  TextColumn get evaluationCriteria =>
      text().withDefault(const Constant('[]'))(); // JSON string[]
  TextColumn get status => text()
      .withDefault(const Constant('active'))
      .check(status.isIn(const ['active', 'resolved']))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get resolvedAt => integer().nullable()();

  /// 批次62：用户采纳时间（「开始练习」时写入；null = 未采纳）
  IntColumn get adoptedAt => integer().nullable()();

  /// 批次62：用户跳过时间（「跳过此建议」时写入；null = 未跳过）
  IntColumn get dismissedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 14. editor_observation — 编辑观察（v9 新增）
/// UNIQUE(session_id, message_id)
/// ============================================================
@DataClassName('EditorObservationRow')
class EditorObservations extends Table {
  @override
  String get tableName => 'editor_observation';

  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get messageId =>
      text().references(Messages, #id, onDelete: KeyAction.cascade)();
  TextColumn get possibleIntent => text()();
  TextColumn get intentConfidence =>
      text().check(intentConfidence.isIn(const ['low', 'moderate', 'high']))();
  TextColumn get observations => text()(); // JSON
  TextColumn get overallImpression => text()();
  TextColumn get strengths =>
      text().withDefault(const Constant('[]'))(); // JSON string[]
  IntColumn get teacherTriggered => integer()
      .withDefault(const Constant(0))
      .check(teacherTriggered.isIn(const [0, 1]))();
  IntColumn get pronouncedCount => integer().withDefault(const Constant(0))();
  IntColumn get againstCount => integer().withDefault(const Constant(0))();
  TextColumn get targetRefType => text().nullable().check(
    targetRefType.isNull() |
        targetRefType.isIn(const ['manuscript', 'chapter']),
  )();
  TextColumn get targetRefId => text().nullable()();
  IntColumn get timestamp =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {sessionId, messageId},
  ];
}

/// ============================================================
/// 20. training_results — 训练结果（X-041a P0：训练结果持久化）
/// 会话级（session_id 维度），记录每次练习尝试的结果
/// 关联 teacher_suggestion（可空，SET NULL：删建议不删训练历史）
/// 关联 syndrome_id（软引用，无外键，症候 ID 永不复用）
/// 真源：PracticeStore.trainingResult 当前仅存内存 state，本表补全持久化路径
///
/// ★ 2026-10-20 读取链定性（T-20261019-02 / DECISIONS §4-224/§4-225）：
/// 本表定位 = **审计存档表 + mastered 证据门的唯一数据源**，不承担判据计算。
/// 与 teaching_history（功能轨）的写入顺序契约 = TH 先写、本表后写
/// （diagnosis_flow_handler._recordTrainingFeedback）⇒ TH 训练记录 ⊇ 本表行；
/// 判据消费（介入级别 / FSRS / FSM）一律走 TH 副本，本表仅两处行为出口：
///   ① mastered 软门控（evaluation_service._masteryEvidenceSatisfied，latest 行）
///   ② 展示旁路（成长页通过率 / 收口卡 / 导出 / 焦点卡，aggregateBySyndrome）
/// 各列消费状态（全 lib 实测 @ e8f4b731）：
///   - score：**预留未用**——insert 生产零传入，恒 null；feedbackJson 已承载
///     AI 评分反馈。勿当活字段消费；删列须 migration，不删。
///   - suggestionId：**已写待用**——写入值来自建议追溯，零读取；潜在用途 =
///     同条建议多次训练聚合，消费前须先有误报率数据。
///   - userRating：**双存储**——本列与 TH 副本各写各败、互不感知（不一致窗口
///     登记在案不修）；FSRS 生效的是 TH 副本，本列无读取点。
///   - 自评四列（confidenceRating/explanationText/transferText/userRating）：
///      mastered 门控的唯一数据源（latest 行三列）+ FSRS 档位。
/// ============================================================
@DataClassName('TrainingResultRow')
class TrainingResults extends Table {
  @override
  String get tableName => 'training_results';

  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.cascade)();
  // 关联建议（可空：无建议触发的自主训练）— 删建议时 SET NULL 保留训练历史
  TextColumn get suggestionId => text().nullable().references(
    TeacherSuggestions,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get syndromeId => text()(); // 软引用，无外键
  TextColumn get taskType => text().check(
    taskType.isIn(const ['rewrite', 'analyze', 'compare', 'generate']),
  )();
  TextColumn get userContent => text()(); // 用户提交的练习内容
  TextColumn get result =>
      text().check(result.isIn(const ['passed', 'partial', 'failed']))();
  TextColumn get feedbackJson => text().nullable()(); // AI 评分反馈 JSON
  RealColumn get score => real().nullable()(); // 0.0-1.0 评分
  // 教学线 P0-1：自评三维证据（v32）
  // 对齐 mastery_evidence 契约：解释≥2 / 信心≥3 / 近迁移≥1，全部可空（R-009 不强制）
  IntColumn get confidenceRating => integer().nullable()(); // 自评信心 1-5
  TextColumn get explanationText => text().nullable()(); // 自评解释：为什么这样改
  TextColumn get transferText => text().nullable()(); // 自评近迁移：换个写法/场景怎么做
  // 批1·N2（FSRS 自评档位，v38）：回忆难度自评 'again'|'hard'|'good'|'easy'。
  // ★ 与上面三维自评语义不同：三维是「掌握证据」（供 mastery_evidence 门控），
  //   本列是「回忆难度」（供 FSRS 间隔调度）。可空 = 旧数据/未自评。
  TextColumn get userRating => text().nullable()();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}
