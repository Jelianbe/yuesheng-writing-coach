// Teacher 建议卡片 payload（D6）—— 从 `message_card_service.dart` 抽出。
//
// 抽取理由（2026-12-05，T-20261205-05）：R-019 的**文件级** 300 行容差为 0
//   （`tool/check_r019.py`），`message_card_service.dart` 基线 1038 行，
//   为 `training_task` 字段（+20 行）付账只能整体搬类、不能就地长胖。
//   为不打断既有 import，`message_card_service.dart` 对本文件做了 `export`
//   ⇒ 所有旧调用点（`lib/widgets/teacher_suggestion_card.dart`、各测试）**无需改**。
//
// 真源：message-card-service.ts TeacherSuggestionCardPayload
// targetSyndromeName 存症候名称而非代号（记忆硬约束：显示症候名称而非代号）

import 'package:writingcoach/services/diagnosis_drop_log.dart'
    show trainingTaskJson;
import 'package:writingcoach/services/teacher_validator.dart'
    show TeacherResult;
import 'package:writingcoach/types/teaching_types.dart' show ParsedDiagnosis;

/// Teacher 建议卡片 Payload（D6）
class TeacherSuggestionCardPayload {
  final String suggestionId;
  final String teachingDecision; // 'guide' | 'train'
  final String naturalLanguage;
  final String taskType; // 'rewrite' | 'analyze' | 'compare' | 'generate'
  final String taskDescription;
  final String difficulty; // 'easy' | 'medium' | 'hard'
  final List<String> evaluationCriteria;
  final String? targetSyndromeId;
  final String? targetSyndromeName;
  final String source; // 'editor' | 'diagnosis'

  /// 批次63（B62d）：位置清单（每项 = 段落位置 + 原文摘录），供「标注位置自查」
  final List<String> locationMarks;

  /// T-20261205-05：本轮判定结果里的**训练任务本体**（`TrainingTask` 的镜像，
  /// 见 `lib/services/teacher_validator.dart:48-64`）。
  ///
  /// ★ **`toJson()` 恒写 `training_task` 这个键**（值为 `null` 时也写）：
  ///   - 有键且为 `null` ⇒ 判定结果里**确实没有**训练任务（encourage / defer 档位）；
  ///   - **没有**该键 ⇒ 本字段上线前落库的旧版卡片。
  ///   据此把「任务从未生成」与「任务生成了但卡片没带上」分开，消除此前只能看
  ///   `taskType == ''` 一串空值来猜的误判来源。
  ///   键名用协议侧的 `training_task`（`lib/services/agent_skills.dart:203`）以便跨层对齐，
  ///   本类其余键为 camelCase，此处为有意例外。
  final Map<String, dynamic>? trainingTask;

  const TeacherSuggestionCardPayload({
    required this.suggestionId,
    required this.teachingDecision,
    required this.naturalLanguage,
    required this.taskType,
    required this.taskDescription,
    required this.difficulty,
    required this.evaluationCriteria,
    this.targetSyndromeId,
    this.targetSyndromeName,
    required this.source,
    this.locationMarks = const [],
    this.trainingTask,
  });

  factory TeacherSuggestionCardPayload.fromJson(Map<String, dynamic> json) {
    final criteriaRaw = json['evaluationCriteria'] as List<dynamic>? ?? [];
    final locationRaw = json['locationMarks'] as List<dynamic>? ?? [];
    // T-20261205-05：`training_task` 为 null / 缺键都折成 null；键存在性由 toJson 保证。
    final taskRaw = json['training_task'] ?? json['trainingTask'];
    return TeacherSuggestionCardPayload(
      suggestionId: (json['suggestionId'] as String?) ?? '',
      teachingDecision: (json['teachingDecision'] as String?) ?? 'guide',
      naturalLanguage: (json['naturalLanguage'] as String?) ?? '',
      taskType: (json['taskType'] as String?) ?? '',
      taskDescription: (json['taskDescription'] as String?) ?? '',
      difficulty: (json['difficulty'] as String?) ?? '',
      evaluationCriteria: criteriaRaw.map((e) => e.toString()).toList(),
      targetSyndromeId: (json['targetSyndromeId'] as String?),
      targetSyndromeName: (json['targetSyndromeName'] as String?),
      source: (json['source'] as String?) ?? 'diagnosis',
      locationMarks: locationRaw.map((e) => e.toString()).toList(),
      trainingTask: taskRaw is Map<String, dynamic>
          ? Map<String, dynamic>.from(taskRaw)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'suggestionId': suggestionId,
    'teachingDecision': teachingDecision,
    'naturalLanguage': naturalLanguage,
    'taskType': taskType,
    'taskDescription': taskDescription,
    'difficulty': difficulty,
    'evaluationCriteria': evaluationCriteria,
    'targetSyndromeId': targetSyndromeId,
    'targetSyndromeName': targetSyndromeName,
    'source': source,
    'locationMarks': locationMarks,
    // T-20261205-05：恒写该键（可为 null），见字段注释。
    'training_task': trainingTask,
  };
}

/// D6=乙：Teacher 建议卡 payload 装配的顶层纯函数（入参仅 suggestionId /
/// teacherResult / diagnosis；不触仓储与异步，抽取前后逐字段等价）。
TeacherSuggestionCardPayload buildSuggestionPayload({
  required String suggestionId,
  required TeacherResult teacherResult,
  ParsedDiagnosis? diagnosis,
}) {
  final task = teacherResult.trainingTask;
  String? targetName;
  if (task?.targetSyndromeId != null && diagnosis != null) {
    targetName = diagnosis.syndromes
        .where((s) => s.syndromeId == task!.targetSyndromeId)
        .map((s) => s.name)
        .firstOrNull;
  }
  return TeacherSuggestionCardPayload(
    suggestionId: suggestionId,
    teachingDecision: teacherResult.teachingDecision,
    naturalLanguage: teacherResult.naturalLanguage,
    taskType: task?.taskType ?? '',
    taskDescription: task?.taskDescription ?? '',
    difficulty: task?.difficulty ?? '',
    evaluationCriteria: task?.evaluationCriteria ?? const [],
    targetSyndromeId: task?.targetSyndromeId,
    targetSyndromeName: targetName,
    source: 'diagnosis',
    locationMarks: teacherResult.locationMarks,
    trainingTask: trainingTaskJson(task), // T-20261205-05：任务本体镜像
  );
}
