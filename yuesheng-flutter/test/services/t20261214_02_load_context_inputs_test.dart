// ─────────────────────────────────────────────────────────────
// T-20261214-02 第一步 · SkillLoadContext「本轮信号」入参管道（零行为变更）
//
// 判据来源：`.ai/tasks/backlog/T-20261214-02.md` §三 S2 + §六 第 1 步；
// 施工卡：`.ai/tasks/active/T-20261214-08.md` B1（本批只做入参 + 默认值）。
//
// 本批**不许做任何判定**，所以夹具断言的不是「判定对不对」，而是
// **「入参已在场、且一个分支都没消费」**：
//   · K1 三个字段默认 null（改了默认值 ⇒ 红）
//   · K2 三者皆非 null ⇒ system prompt 与全 null **逐字节相同**（被消费 ⇒ 红）
//   · K3 L2Mode 在 phase × subphase × isBeginner 全矩阵上与全 null **逐格相同**
//   · K4 字段能原值携带（删字段 / 改类型 / 把 false 与 null 压成一态 ⇒ 红）
//
// ⚠️ K2/K3 变红**不是回归，是这条判据的寿命终点**：第二步（判定表）打开时，
//    它们必须与判定表同批改写为「信号 ⇒ 期望 L2Mode」的新判据。
//    在那之前，任何让它们变红的实现都意味着「第一步偷偷做了判定」。
//
// 接线状态（2026-12-15 接线批更新）：
//   · 三个本轮信号字段**已接入装配管道**（取数与透传完成，仍零消费）：
//     `hasChapterText` 从 `SendMessageOptions.chapterFullText` 提取存在性，
//     `selfReportedLevel` 由 content 经 `matchProficiencyNameOrNull` 解析，
//     `hasPriorDiagnosis` 由会话级查询透传。接线层的独立观测夹具见
//     `t20261215_02_load_context_wiring_test.dart`；本夹具 K1/K2/K3/K4
//     仍是「零消费」回归守门人（判定表未开、阈值未用），断言内容不改。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/skill_dispatcher.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 组一条最小 ctx（形状同 `test/w45_known_position_test.dart` 的 `_ctx`）。
SkillLoadContext _ctx({
  bool? hasChapterText,
  String? selfReportedLevel,
  bool? hasPriorDiagnosis,
  TeachingPhase phase = TeachingPhase.p1World,
  TeachingSubphase? subphase,
  bool isBeginner = false,
}) => SkillLoadContext(
  phase: phase,
  attitude: AttitudeLevel.yuesheng,
  subphase: subphase,
  isBeginner: isBeginner,
  hasChapterText: hasChapterText,
  selfReportedLevel: selfReportedLevel,
  hasPriorDiagnosis: hasPriorDiagnosis,
);

/// 「三者全给」的信号 ctx —— 用于钉「入参已接通但未消费」。
SkillLoadContext _signalCtx({
  TeachingPhase phase = TeachingPhase.p1World,
  TeachingSubphase? subphase,
  bool isBeginner = false,
}) => _ctx(
  phase: phase,
  subphase: subphase,
  isBeginner: isBeginner,
  hasChapterText: true,
  selfReportedLevel: 'beginner',
  hasPriorDiagnosis: true,
);

void main() {
  group('T-20261214-02 第一步 · 入参管道（零消费）', () {
    test('K1 三个字段默认 null（既有调用点零改动）', () {
      const ctx = SkillLoadContext(
        phase: TeachingPhase.p1World,
        attitude: AttitudeLevel.yuesheng,
      );
      expect(ctx.hasChapterText, isNull);
      expect(ctx.selfReportedLevel, isNull);
      expect(ctx.hasPriorDiagnosis, isNull);
    });

    test('K2a 三者皆非 null ⇒ system prompt 与全 null 逐字节相同', () {
      final base = buildSystemPromptV2(_ctx()).systemPrompt;
      final signal = buildSystemPromptV2(_signalCtx()).systemPrompt;
      // 先证「不是两个空串相等」这种假绿。
      expect(base.isNotEmpty, isTrue, reason: 'prompt 不得为空，否则逐字节断言无意义');
      expect(signal, equals(base));
    });

    test('K2b 单项非 null（逐个字段单独接通）同样逐字节不变', () {
      final base = buildSystemPromptV2(_ctx()).systemPrompt;
      final variants = <String, SkillLoadContext>{
        'hasChapterText=true': _ctx(hasChapterText: true),
        'hasChapterText=false': _ctx(hasChapterText: false),
        'selfReportedLevel=beginner': _ctx(selfReportedLevel: 'beginner'),
        'hasPriorDiagnosis=true': _ctx(hasPriorDiagnosis: true),
        'hasPriorDiagnosis=false': _ctx(hasPriorDiagnosis: false),
      };
      variants.forEach((name, ctx) {
        expect(
          buildSystemPromptV2(ctx).systemPrompt,
          equals(base),
          reason: '$name 不应改变 system prompt（第一步零消费）',
        );
      });
    });

    test('K3 L2Mode 在 phase × subphase × isBeginner 全矩阵上与全 null 逐格相同', () {
      const impl = TeachingCapabilityImpl();
      var cells = 0;
      for (final phase in TeachingPhase.values) {
        for (final subphase in <TeachingSubphase?>[
          null,
          ...TeachingSubphase.values,
        ]) {
          for (final isBeginner in <bool>[true, false]) {
            final dflt = impl.resolveL2Mode(
              _ctx(phase: phase, subphase: subphase, isBeginner: isBeginner),
            );
            final sig = impl.resolveL2Mode(
              _signalCtx(
                phase: phase,
                subphase: subphase,
                isBeginner: isBeginner,
              ),
            );
            expect(
              sig,
              equals(dflt),
              reason:
                  '${phase.name}/${subphase?.name ?? 'null'}/'
                  'isBeginner=$isBeginner 的信号 ctx 不得改变 L2Mode（第一步零消费）',
            );
            cells++;
          }
        }
      }
      // 矩阵非空断言：防止 TeachingPhase.values 被改空后本组静默变绿。
      expect(cells, greaterThan(0));
    });

    test('K4 三个字段能原值携带（false 不与 null 压成一态）', () {
      final ctx = _ctx(
        hasChapterText: false,
        selfReportedLevel: 'advanced',
        hasPriorDiagnosis: false,
      );
      expect(ctx.hasChapterText, isFalse);
      expect(ctx.selfReportedLevel, 'advanced');
      expect(ctx.hasPriorDiagnosis, isFalse);
      // null = 不知道 / 未接线；false = 明确没有。两态不许合并。
      expect(_ctx().hasChapterText, isNull);
      expect(_ctx().hasPriorDiagnosis, isNull);
    });
  });
}
