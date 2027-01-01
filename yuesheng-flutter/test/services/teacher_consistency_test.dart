// ─────────────────────────────────────────────────────────────
// 批次 H：checkTeacherConsistency 一致性检查判定测试
//
// 此前 4 个引用文件（corpus_teacher_acceptance / pilot_llm_sim /
// teaching_loop_snapshot / live_interface_comparison）全部只有
// passed==true 正路径断言——「error 级才不通过」的通过判定
// （teacher_validator.dart:457-458）整个无判据锚定。
// 本文件按四条规则 + 汇总判定逐分支锚定：
//   NO_TASK_FOR_ENCOURAGE_DEFER（warning）/ TASK_REQUIRED_FOR_GUIDE_TRAIN
//   （error）/ NO_VERDICT_WORDS（error）/ NO_SYNDROME_ID_LEAK（error）
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/teacher_validator.dart';

TrainingTask _task() {
  return const TrainingTask(
    targetSyndromeId: 'P001',
    targetDimension: 'pacing_control',
    taskType: 'rewrite',
    taskDescription: '重写这段',
    difficulty: 'medium',
    evaluationCriteria: ['节奏是否加快'],
  );
}

void main() {
  group('批次 H checkTeacherConsistency（通过判定 + 四规则）', () {
    test('#C1 仅 warn 级违规 → passed 仍为 true 且违规被记录', () {
      // encourage + 携带 trainingTask → NO_TASK_FOR_ENCOURAGE_DEFER（warning）
      final r = checkTeacherConsistency(
        TeacherResult(
          teachingDecision: 'encourage',
          teachingReason: 'r',
          naturalLanguage: '这段写得不错',
          trainingTask: _task(),
        ),
      );
      expect(r.passed, isTrue, reason: '仅 warning 不构成不通过');
      expect(r.violations, hasLength(1));
      expect(r.violations.single.rule, 'NO_TASK_FOR_ENCOURAGE_DEFER');
      expect(r.violations.single.severity, 'warning');
    });

    test('#C2 guide + 缺 trainingTask → error → passed false', () {
      final r = checkTeacherConsistency(
        const TeacherResult(
          teachingDecision: 'guide',
          teachingReason: 'r',
          naturalLanguage: '我们看看这段',
        ),
      );
      expect(r.passed, isFalse);
      expect(r.violations.single.rule, 'TASK_REQUIRED_FOR_GUIDE_TRAIN');
      expect(r.violations.single.severity, 'error');
    });

    test('#C3 natural_language 含判决词 → error → passed false', () {
      final r = checkTeacherConsistency(
        TeacherResult(
          teachingDecision: 'train',
          teachingReason: 'r',
          naturalLanguage: '你应该在这里加快节奏',
          trainingTask: _task(),
        ),
      );
      expect(r.passed, isFalse);
      expect(r.violations.single.rule, 'NO_VERDICT_WORDS');
      expect(r.violations.single.message, contains('应该'));
    });

    test('#C4 natural_language 泄漏症候 ID → error → passed false', () {
      final r = checkTeacherConsistency(
        TeacherResult(
          teachingDecision: 'train',
          teachingReason: 'r',
          naturalLanguage: '这里体现了 P001 的典型问题',
          trainingTask: _task(),
        ),
      );
      expect(r.passed, isFalse);
      expect(r.violations.single.rule, 'NO_SYNDROME_ID_LEAK');
    });

    test('#C5 零违规 → passed true + violations 空', () {
      final r = checkTeacherConsistency(
        TeacherResult(
          teachingDecision: 'train',
          teachingReason: 'r',
          naturalLanguage: '这段的处理可以再收紧一些',
          trainingTask: _task(),
        ),
      );
      expect(r.passed, isTrue);
      expect(r.violations, isEmpty);
    });

    test('#C6 warn 与 error 并存 → error 主导 passed false，warning 仍记录', () {
      // encourage + task（warning）+ 判决词（error）混合
      final r = checkTeacherConsistency(
        TeacherResult(
          teachingDecision: 'encourage',
          teachingReason: 'r',
          naturalLanguage: '你应该继续保持',
          trainingTask: _task(),
        ),
      );
      expect(r.passed, isFalse, reason: '任一 error 即不通过，warning 不豁免');
      expect(r.violations, hasLength(2));
      expect(
        r.violations.map((v) => v.rule),
        containsAll(['NO_TASK_FOR_ENCOURAGE_DEFER', 'NO_VERDICT_WORDS']),
      );
    });
  });

  // T-20270101-01：判决词语境豁免（「失败」「重写」叙事用词不拦；对学员说话仍拦）
  group('T-20270101-01 判决词语境豁免（成对判据 N1–N4）', () {
    TeacherResult mk(String nl) => TeacherResult(
      teachingDecision: 'train',
      teachingReason: 'r',
      naturalLanguage: nl,
      trainingTask: _task(),
    );

    test('#N1 叙事用词「失败」（叙述角色经历）不再误拦', () {
      final r = checkTeacherConsistency(mk('却没在场看他失败过一次'));
      expect(r.passed, isTrue, reason: '叙述角色经历不是对学员的判决');
      expect(r.violations, isEmpty);
    });

    test('#N2 写作动作「重写」（非对学员下命令）不再误拦', () {
      final r = checkTeacherConsistency(mk('把那一下重写成能看见的场面'));
      expect(r.passed, isTrue);
      expect(r.violations, isEmpty);
    });

    test('#N3 对学员说「你这段需要重写」仍拦（含第二人称 + 文本指代）', () {
      final r = checkTeacherConsistency(mk('你这段需要重写'));
      expect(r.passed, isFalse);
      expect(r.violations.single.rule, 'NO_VERDICT_WORDS');
      expect(r.violations.single.severity, 'error');
      expect(r.violations.single.message, contains('重写'));
    });

    test('#N4 句首祈使「重写这一段」仍拦', () {
      final r = checkTeacherConsistency(mk('重写这一段'));
      expect(r.passed, isFalse);
      expect(r.violations.single.rule, 'NO_VERDICT_WORDS');
    });
  });
}
