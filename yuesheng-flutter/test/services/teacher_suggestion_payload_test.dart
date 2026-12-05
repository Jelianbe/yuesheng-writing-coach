// ─────────────────────────────────────────────────────────────
// D6=乙 · buildSuggestionPayload 纯函数单测
//
// 背景：`_insertTeacherSuggestionCard` 里的 payload 装配抽出为顶层纯函数
//   `buildSuggestionPayload`。本文件钉住三条差异化判据：
//   1. 有训练任务 ⇒ trainingTask 非空，6 个子键与入参 TrainingTask 逐字段相等；
//   2. 训练任务为 null ⇒ trainingTask == null，但 toJson 恒写 `training_task` 键（值 null）；
//   3. 旧卡缺 `training_task` 键 ⇒ fromJson 不抛错、trainingTask == null。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/teacher_suggestion_payload.dart'
    show buildSuggestionPayload, TeacherSuggestionCardPayload;
import 'package:writingcoach/services/teacher_validator.dart';
import 'package:writingcoach/types/teaching_types.dart';

TrainingTask _sampleTask() => const TrainingTask(
  targetSyndromeId: 'P002',
  targetDimension: 'character_agency',
  taskType: 'rewrite',
  taskDescription: '补一处主角主动决策',
  difficulty: 'medium',
  evaluationCriteria: ['决策有依据', '动机连贯'],
);

ParsedDiagnosis _sampleDiagnosis() => const ParsedDiagnosis(
  syndromes: [
    Syndrome(
      syndromeId: 'P002',
      name: '能动性不足',
      severity: Severity.l2,
      evidence: ['第3段'],
      explanation: '主角缺乏主动选择',
    ),
  ],
  suggestedActions: ['增加主动决策'],
  confidence: 0.85,
);

void main() {
  group('buildSuggestionPayload · D6=乙', () {
    test('1. 有值：trainingTask 非空且 6 子键逐字段相等', () {
      final task = _sampleTask();
      final teacherResult = TeacherResult(
        teachingDecision: 'train',
        teachingReason: '需要训练',
        naturalLanguage: '这里主动性偏弱，练一处主动决策。',
        trainingTask: task,
        locationMarks: const ['第3段：主角被动跟随'],
      );

      final payload = buildSuggestionPayload(
        suggestionId: 'sg-001',
        teacherResult: teacherResult,
        diagnosis: _sampleDiagnosis(),
      );

      expect(payload.trainingTask, isNotNull);
      final mirror = payload.trainingTask!;
      expect(mirror['targetSyndromeId'], task.targetSyndromeId);
      expect(mirror['targetDimension'], task.targetDimension);
      expect(mirror['taskType'], task.taskType);
      expect(mirror['taskDescription'], task.taskDescription);
      expect(mirror['difficulty'], task.difficulty);
      expect(mirror['evaluationCriteria'], task.evaluationCriteria);

      // 行为等价：症候名从 diagnosis 反查命中，其余装配字段一致。
      expect(payload.targetSyndromeId, task.targetSyndromeId);
      expect(payload.targetSyndromeName, '能动性不足');
      expect(payload.source, 'diagnosis');
      expect(payload.locationMarks, teacherResult.locationMarks);
    });

    test('2. 值为 null：trainingTask == null，但 toJson 仍恒写 training_task 键', () {
      final teacherResult = TeacherResult(
        teachingDecision: 'guide',
        teachingReason: '鼓励为主',
        naturalLanguage: '先读懂人物动机。',
        trainingTask: null,
        locationMarks: const [],
      );

      final payload = buildSuggestionPayload(
        suggestionId: 'sg-002',
        teacherResult: teacherResult,
        diagnosis: _sampleDiagnosis(),
      );

      expect(payload.trainingTask, isNull);
      final json = payload.toJson();
      expect(json.containsKey('training_task'), isTrue);
      expect(json['training_task'], isNull);
    });

    test('3. 缺键：旧卡无 training_task 键 ⇒ fromJson 不抛错且 trainingTask == null', () {
      final task = _sampleTask();
      final teacherResult = TeacherResult(
        teachingDecision: 'train',
        teachingReason: '需要训练',
        naturalLanguage: '练一处主动决策。',
        trainingTask: task,
        locationMarks: const [],
      );
      final payload = buildSuggestionPayload(
        suggestionId: 'sg-003',
        teacherResult: teacherResult,
        diagnosis: _sampleDiagnosis(),
      );

      final json = Map<String, dynamic>.from(payload.toJson());
      json.remove('training_task'); // 模拟本字段上线前落库的旧卡

      final restored = TeacherSuggestionCardPayload.fromJson(json);
      expect(restored.trainingTask, isNull);
    });
  });
}
