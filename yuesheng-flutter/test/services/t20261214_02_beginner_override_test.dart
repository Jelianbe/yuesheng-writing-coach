// T-20261214-02 第二步 · 判定表 R1–R3 夹具
//
// R1 有正文（hasChapterText == true）⇒ 禁止 beginner；
// R2 本轮自述低档（beginner/elementary）∧ 无历史诊断 ⇒ beginner；
// R3 本轮自述高档（intermediate/advanced）⇒ 禁止 beginner；
// 其余三字段 null/未命中 ⇒ 旧行为逐例等价。
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/contracts/teaching_capability.dart';
import 'package:writingcoach/services/skill_layers.dart' show resolveL2Mode;
import 'package:writingcoach/types/teaching_types.dart';

SkillLoadContext _ctx({
  TeachingPhase phase = TeachingPhase.p1World,
  TeachingSubphase? subphase,
  bool isBeginner = false,
  bool? hasChapterText,
  String? selfReportedLevel,
  bool? hasPriorDiagnosis,
}) => SkillLoadContext(
  phase: phase,
  attitude: AttitudeLevel.yuesheng,
  subphase: subphase,
  isBeginner: isBeginner,
  hasChapterText: hasChapterText,
  selfReportedLevel: selfReportedLevel,
  hasPriorDiagnosis: hasPriorDiagnosis,
);

void main() {
  group('T-20261214-02 R1 有正文禁止 beginner', () {
    test('p1 isBeginner=true + hasChapterText=true ⇒ diagnosis', () {
      expect(
        resolveL2Mode(_ctx(isBeginner: true, hasChapterText: true)),
        L2Mode.diagnosis,
      );
    });

    test('p2 + 正文 + 本轮零基础自述 ⇒ 仍 diagnosis（正文优先）', () {
      expect(
        resolveL2Mode(
          _ctx(
            phase: TeachingPhase.p2PracticeLoop,
            subphase: TeachingSubphase.diagnosis,
            isBeginner: true,
            hasChapterText: true,
            selfReportedLevel: 'beginner',
            hasPriorDiagnosis: false,
          ),
        ),
        L2Mode.diagnosis,
      );
    });

    test('p0 + 正文 + isBeginner=true ⇒ none（不落 beginner）', () {
      expect(
        resolveL2Mode(
          _ctx(
            phase: TeachingPhase.p0Engage,
            isBeginner: true,
            hasChapterText: true,
          ),
        ),
        L2Mode.none,
      );
    });

    test('hasChapterText=null ⇒ 不据此禁止（老行为 beginner）', () {
      expect(
        resolveL2Mode(_ctx(isBeginner: true, hasChapterText: null)),
        L2Mode.beginner,
      );
    });
  });

  group('T-20261214-02 R2 自述低档覆盖静态非新手', () {
    test('p1 isBeginner=false + beginner 自述 + 无历史诊断 ⇒ beginner', () {
      expect(
        resolveL2Mode(
          _ctx(
            isBeginner: false,
            selfReportedLevel: 'beginner',
            hasPriorDiagnosis: false,
          ),
        ),
        L2Mode.beginner,
      );
    });

    test('elementary 同属低档 ⇒ beginner', () {
      expect(
        resolveL2Mode(
          _ctx(
            isBeginner: false,
            selfReportedLevel: 'elementary',
            hasPriorDiagnosis: false,
          ),
        ),
        L2Mode.beginner,
      );
    });

    test('已诊过（hasPriorDiagnosis=true）⇒ 不被低档自述拉回 beginner', () {
      expect(
        resolveL2Mode(
          _ctx(
            isBeginner: false,
            selfReportedLevel: 'beginner',
            hasPriorDiagnosis: true,
          ),
        ),
        L2Mode.diagnosis,
      );
    });

    test('hasPriorDiagnosis=null ⇒ 不激活 R2', () {
      expect(
        resolveL2Mode(_ctx(isBeginner: false, selfReportedLevel: 'beginner')),
        L2Mode.diagnosis,
      );
    });
  });

  group('T-20261214-02 R3 自述高档禁止 beginner', () {
    test('p1 isBeginner=true + intermediate 自述 ⇒ diagnosis', () {
      expect(
        resolveL2Mode(
          _ctx(isBeginner: true, selfReportedLevel: 'intermediate'),
        ),
        L2Mode.diagnosis,
      );
    });

    test('p3 isBeginner=true + advanced 自述 ⇒ advanced', () {
      expect(
        resolveL2Mode(
          _ctx(
            phase: TeachingPhase.p3Training,
            isBeginner: true,
            selfReportedLevel: 'advanced',
          ),
        ),
        L2Mode.advanced,
      );
    });
  });

  group('T-20261214-02 回归：三字段不命中时旧行为不变', () {
    test('p1 isBeginner=true（三字段 null）⇒ beginner', () {
      expect(resolveL2Mode(_ctx(isBeginner: true)), L2Mode.beginner);
    });

    test('p1 isBeginner=false（三字段 null）⇒ diagnosis', () {
      expect(resolveL2Mode(_ctx()), L2Mode.diagnosis);
    });

    test('p2 practice + isBeginner=false ⇒ training', () {
      expect(
        resolveL2Mode(
          _ctx(
            phase: TeachingPhase.p2PracticeLoop,
            subphase: TeachingSubphase.practice,
          ),
        ),
        L2Mode.training,
      );
    });

    test('outline 优先级最高（即使有正文）', () {
      final c = SkillLoadContext(
        phase: TeachingPhase.p1World,
        attitude: AttitudeLevel.yuesheng,
        isOutlineContext: true,
        hasChapterText: true,
      );
      expect(resolveL2Mode(c), L2Mode.outline);
    });
  });
}
