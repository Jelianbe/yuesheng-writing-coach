// ─────────────────────────────────────────────────────────────
// diagnosis_drop_log — 诊断块被拒 / 字段静默丢弃的日志片段
//
// 【为什么从 DiagnosisFlowHandler 迁出】
//   纯函数（零字段依赖、零 IO、零 async），却占用存量超限文件的行数预算：
//   门禁 5 的文件级判据（≤300 行，基线模式**变胖容差 0 行**）下，任何一行都是
//   净债务。迁到独立顶层函数后：
//   ① handler 净减行数（A2 施工必须做到净零增量）；
//   ② 该函数可直接单测（此前是私有方法，外部无法构造场景覆盖）；
//   ③ 与 `diagnosis_failure_reason.dart` 同层，形成「诊断链日志文案」的一处收口。
//
// 【口径：逐字不变】
//   输出格式、判定条件、join 分隔符全部与原实现逐字一致 —— 迁移不是重构。
//   `rejectReason == null && notes.isEmpty` ⇒ 返回空串（不产生 ` | ` 前缀）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:writingcoach/services/diagnosis_parser.dart' show ParseResult;

import 'teacher_validator.dart' show TrainingTask;

/// 拼装「被拒原因 / 静默丢弃字段」日志片段（ADR-C63，N1 / N26）。
///
/// 无被拒原因且无丢弃字段时返回空串（调用方直接拼接不产生多余分隔符）。
String diagnosisDropLog(ParseResult r) {
  if (r.rejectReason == null && r.notes.isEmpty) return '';
  final parts = <String>[];
  if (r.rejectReason != null) {
    parts.add('被拒原因=${r.rejectReason}');
  }
  if (r.notes.isNotEmpty) {
    parts.add('静默丢弃=${r.notes.join(",")}');
  }
  return ' | ${parts.join(" | ")}';
}

// ─────────────────────────────────────────────────────────────
// T-20261205-05 · 训练完成段「解析不出结果 ⇒ 丢弃」留痕
//
// 为什么放这里（与本文件既有迁出同一理由）：`DiagnosisFlowHandler` 已 1792 行，
//   门禁 5 的**文件级**判据（≤300 行 / 基线模式变胖容差 0）下 handler 不能涨行。
//   本文件是「诊断链日志文案」的收口点，留痕登记同属该职责。
//
// 红线（舰长 2026-12-05 批 3a）：**不新增 `event_type`** —— 合法集被库侧 CHECK 写死
//   （`.ai/MEASUREMENT.md:71-72`），改它属 migrate / R-027 面（`:77`）。
//   故此处只有**进程内计数 + 日志**：0 codeUnit、不落库、不动 schema / baseline / 阈值 / 快照 / pins。
// ─────────────────────────────────────────────────────────────

/// 训练完成段丢弃留痕登记处（进程内，不落库）。
///
/// 语义边界（沿用 T-20261202-06 裁定）：解析不出结果**不等于**用户没练，但「无判定不伪造」
/// 依然成立 —— 这里只记「丢了一次、原因为何」，**不发事件、不回调 `onTrainingResult`**。
class TrainingDropTrace {
  /// 丢弃原因码：`displayContent` 去空白后为空（连 Tier 2 兜底判定都没有输入）。
  static const String emptyDisplay = 'R1_EMPTY_DISPLAY';

  /// 丢弃原因码：协议层 `[YS_TRAINING]` 无结果 **且** 关键词表也判不出（两级皆空）。
  static const String twoTierNull = 'R2_TWO_TIER_NULL';

  static final Map<String, int> _counters = <String, int>{};

  /// 进程内计数快照（按 reject 码分桶）。只读；现场排查与测试用，不落库。
  static Map<String, int> get counters =>
      Map<String, int>.unmodifiable(_counters);

  /// 可选观察钩子（默认 null）：丢弃时回调 `(reject 码, 摘要)`。装不装配由上层决定。
  static void Function(String code, String detail)? onDrop;

  /// 清空计数（仅测试用）。
  @visibleForTesting
  static void reset() => _counters.clear();

  /// 记录一次丢弃。入参只用于日志摘要，不写入任何存储。
  ///
  /// `hasProtocolBlock`（关6 排查，2026-12-25）：原始回复里到底有没有
  /// `[YS_TRAINING]` 块。R2 两级皆空有两种完全不同的病因——**没产出**（prompt
  /// 里没要求 / 模型没照做）与**产出了但解析不动**（块内字段非法）；从丢弃
  /// 日志上无法区分，这一位就是用来分开它们的。
  static void record(
    String sessionId,
    String displayContent, {
    bool? hasProtocolBlock,
  }) {
    final code = displayContent.trim().isEmpty ? emptyDisplay : twoTierNull;
    _counters[code] = (_counters[code] ?? 0) + 1;
    final detail =
        'session=$sessionId displayLen=${displayContent.length}'
        '${hasProtocolBlock == null ? '' : ' protocolBlock=$hasProtocolBlock'}';
    debugPrint(
      '[Training][REJECT:$code] 解析不出结果 ⇒ 仅重置子阶段，'
      '不记 training_completed（$detail）',
    );
    onDrop?.call(code, detail);
  }
}

/// 把 `TrainingTask` 镜像成建议卡 payload 里的 `training_task` 对象
/// （写进 `TeacherSuggestionCardPayload`，见 `teacher_suggestion_payload.dart`）。
///
/// `null` ⇒ 本轮判定结果**确实没有**训练任务；卡片 `toJson()` 会把该键写成 `null` 而非缺键。
Map<String, dynamic>? trainingTaskJson(TrainingTask? task) {
  if (task == null) return null;
  return <String, dynamic>{
    'targetSyndromeId': task.targetSyndromeId,
    'targetDimension': task.targetDimension,
    'taskType': task.taskType,
    'taskDescription': task.taskDescription,
    'difficulty': task.difficulty,
    'evaluationCriteria': task.evaluationCriteria,
  };
}
