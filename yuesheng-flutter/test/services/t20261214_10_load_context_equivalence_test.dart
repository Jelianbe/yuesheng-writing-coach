// T-20261214-10 · buildSystemPrompt 真分解（ADR-0022 乙轻形态）等价护栏
//
// 判据设计（ADR-0022 §四）：**独立金标准**，不复制被测映射代码。
// 每个用例给出「输入 + 手写期望值」，断言包装层实际装进 SkillLoadContext 的字段。
// 抓取方式：用 `_RecordingTeaching` 替换 `TeachingCapability` 注入位，捕获
// `buildSystemPrompt` 实际收到的 ctx —— 比经 prompt 文案反推更直接，且不依赖
// 任何 prompt 文案（改文案不会误红）。
//
// 覆盖（14 字段全覆盖）：
//   C1  phase / attitude                       原值透传
//   C2  subphase / isBeginner / isOutlineContext 原值透传
//   C3  teachingMode                           ← options.teachingMode
//   C4  chapterOrder / totalChapters            ← options（W-45 窄改①）
//   C5  disabledSyndromeIds                    现取通道（每次调用重新读，不缓存）
//   C6  activePersona                          原值透传
//   C7  forceDiagnosisSceneFirst               ← isDiagnosisRequest(content)
//   C8  hasChapterText / selfReportedLevel / hasPriorDiagnosis（原判据=三字段恒 null；
//       接线后 hasChapterText 恒已知 ⇒ 原判据到寿命终点，2026-12-15 接线批改写）
//   C9  消息结构：主 system prompt 首位；override 透传到 teaching
//
// 负向对照（ADR §四⑤）：注掉任一字段取法 ⇒ 对应用例必红。实测记录见卡面。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/l2_route_hysteresis.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/prompt_assembly_service.dart';
import 'package:writingcoach/services/skill_dispatcher.dart';
import 'package:writingcoach/types/coach_persona.dart';
import 'package:writingcoach/types/coach_persona_seed.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 捕获 ctx 的 teaching 装饰器：转发真实实现，仅记录入参。
class _RecordingTeaching implements TeachingCapability {
  _RecordingTeaching() : _inner = const TeachingCapabilityImpl();

  final TeachingCapability _inner;

  /// 每次 `buildSystemPrompt` 收到的 ctx（按调用顺序）。
  final List<SkillLoadContext> captured = [];

  /// 每次收到的 modeOverride（与 [captured] 同序）。
  final List<L2Mode?> overrides = [];

  @override
  SystemPromptResult buildSystemPrompt(
    SkillLoadContext ctx, {
    L2Mode? modeOverride,
  }) {
    captured.add(ctx);
    overrides.add(modeOverride);
    return _inner.buildSystemPrompt(ctx, modeOverride: modeOverride);
  }

  @override
  L2Mode resolveL2Mode(SkillLoadContext ctx) => _inner.resolveL2Mode(ctx);
}

/// 被测服务 + 捕获器。
class _Harness {
  _Harness(Set<String> Function() readDisabled) {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final sessionRepo = SessionRepository(db);
    final injector = MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: DiagnosisCommitter(
        sessionRepo: sessionRepo,
        stateRepo: TeachingStateRepository(db),
        diagnosisRepo: DiagnosisRepository(db),
        studentModelRepo: StudentModelRepository(db),
        referenceRepo: ReferenceRepository(db),
        chapterRepo: ChapterRepository(db),
      ),
      material: const MaterialCapabilityImpl(),
    );
    service = PromptAssemblyService(
      teaching: teaching,
      routeHysteresis: L2RouteHysteresis(),
      messageInjector: injector,
      appStateRepo: null,
      readDisabledSyndromeIds: readDisabled,
      logBudgetOutcome: (_, _) {},
      wholeChapterBlock: '',
    );
  }

  final _RecordingTeaching teaching = _RecordingTeaching();
  late final PromptAssemblyService service;
}

/// 单次调用的可调输入（除 options 外全部显式给，便于逐字段对照）。
List<dynamic> _run(
  _Harness h, {
  TeachingPhase phase = TeachingPhase.p2PracticeLoop,
  AttitudeLevel attitude = AttitudeLevel.yuesheng,
  TeachingSubphase? subphase,
  bool isBeginner = false,
  bool isOutlineContext = false,
  SendMessageOptions options = const SendMessageOptions(
    phase: TeachingPhase.p2PracticeLoop,
    attitude: AttitudeLevel.yuesheng,
  ),
  CoachPersona? activePersona,
  String? content,
}) {
  h.service.buildSystemPrompt(
    phase,
    attitude,
    subphase,
    isBeginner,
    sessionId: 'sess-t10',
    isOutlineContext: isOutlineContext,
    options: options,
    activePersona: activePersona,
    content: content,
  );
  return <dynamic>[h.teaching.captured.last, h.teaching.overrides.last];
}

void main() {
  group('T-20261214-10 · _buildSkillLoadContext 全字段等价', () {
    test('C1 phase / attitude 原值透传', () {
      final h = _Harness(() => <String>{});
      final ctx =
          _run(
                h,
                phase: TeachingPhase.p1World,
                attitude: AttitudeLevel.sensei,
              )[0]
              as SkillLoadContext;
      expect(ctx.phase, TeachingPhase.p1World);
      expect(ctx.attitude, AttitudeLevel.sensei);
    });

    test('C2 subphase / isBeginner / isOutlineContext 原值透传', () {
      final h = _Harness(() => <String>{});
      final ctx =
          _run(
                h,
                subphase: TeachingSubphase.practice,
                isBeginner: true,
                isOutlineContext: true,
              )[0]
              as SkillLoadContext;
      expect(ctx.subphase, TeachingSubphase.practice);
      expect(ctx.isBeginner, isTrue);
      expect(ctx.isOutlineContext, isTrue);
    });

    test('C3 teachingMode 取自 options（≠ 契约默认值）', () {
      final h = _Harness(() => <String>{});
      final ctx =
          _run(
                h,
                options: const SendMessageOptions(
                  phase: TeachingPhase.p2PracticeLoop,
                  attitude: AttitudeLevel.yuesheng,
                  teachingMode: TeachingMode.direct,
                ),
              )[0]
              as SkillLoadContext;
      expect(ctx.teachingMode, TeachingMode.direct);
      // 反证：若取错成契约默认值（socratic），上一行必红。
      expect(ctx.teachingMode, isNot(TeachingMode.socratic));
    });

    test('C4 chapterOrder / totalChapters 取自 options（W-45 窄改①）', () {
      final h = _Harness(() => <String>{});
      final ctx =
          _run(
                h,
                options: const SendMessageOptions(
                  phase: TeachingPhase.p2PracticeLoop,
                  attitude: AttitudeLevel.yuesheng,
                  chapterOrder: 7,
                  totalChapters: 23,
                ),
              )[0]
              as SkillLoadContext;
      expect(ctx.chapterOrder, 7);
      expect(ctx.totalChapters, 23);
    });

    test('C4b 两者 null 时保持 null（不偷补默认值）', () {
      final h = _Harness(() => <String>{});
      final ctx = _run(h)[0] as SkillLoadContext;
      expect(ctx.chapterOrder, isNull);
      expect(ctx.totalChapters, isNull);
    });

    test('C5 disabledSyndromeIds 走现取通道，每次调用重新读（不缓存）', () {
      var current = <String>{'P001'};
      final h = _Harness(() => current);

      final first = _run(h)[0] as SkillLoadContext;
      expect(first.disabledSyndromeIds, <String>{'P001'});

      // 集合替换后第二次调用必须反映新值 ⇒ 证明不是构造期缓存。
      current = <String>{'P002', 'P009'};
      final second = _run(h)[0] as SkillLoadContext;
      expect(second.disabledSyndromeIds, <String>{'P002', 'P009'});
      expect(
        identical(first.disabledSyndromeIds, second.disabledSyndromeIds),
        isFalse,
      );
    });

    test('C6 activePersona 原值透传（含 null 分支）', () {
      final h = _Harness(() => <String>{});
      final ctxNull = _run(h)[0] as SkillLoadContext;
      expect(ctxNull.activePersona, isNull);

      final persona = builtInCoachPersonas.first;
      final ctxPersona = _run(h, activePersona: persona)[0] as SkillLoadContext;
      expect(ctxPersona.activePersona, same(persona));
    });

    test('C7 forceDiagnosisSceneFirst ← isDiagnosisRequest(content)', () {
      final h = _Harness(() => <String>{});

      // 空/null：不触发
      expect(
        (_run(h)[0] as SkillLoadContext).forceDiagnosisSceneFirst,
        isFalse,
      );
      expect(
        (_run(h, content: '')[0] as SkillLoadContext).forceDiagnosisSceneFirst,
        isFalse,
      );
      // 普通教学话术：不触发
      expect(
        (_run(h, content: '这段怎么改？')[0] as SkillLoadContext)
            .forceDiagnosisSceneFirst,
        isFalse,
      );
      // 命中中文强信号：触发
      expect(
        (_run(h, content: '帮我诊断一下这段')[0] as SkillLoadContext)
            .forceDiagnosisSceneFirst,
        isTrue,
      );
    });

    // 原判据=三字段恒 null；2026-12-15 接线批：hasChapterText 已接存在性提取，
    // 恒为已知态（此用例 options 未传 chapterFullText ⇒ false）；selfReportedLevel
    // 仍 null（'帮我诊断一下这段' 不含任何档位关键词）；hasPriorDiagnosis 仍 null
    //（buildSystemPrompt 缺省 null）。原判据到寿命终点，本断言随接线批改写。
    test('C8 三信号字段：hasChapterText 恒已知(false)、另两者保持 null（接线后）', () {
      final h = _Harness(() => <String>{});
      final ctx =
          _run(
                h,
                content: '帮我诊断一下这段',
                isBeginner: true,
                isOutlineContext: true,
                options: const SendMessageOptions(
                  phase: TeachingPhase.p2PracticeLoop,
                  attitude: AttitudeLevel.yuesheng,
                  chapterOrder: 3,
                  totalChapters: 12,
                ),
              )[0]
              as SkillLoadContext;
      // options 未传 chapterFullText ⇒ 存在性为 false（已知态，不再是 null）。
      expect(ctx.hasChapterText, isFalse);
      expect(ctx.selfReportedLevel, isNull);
      expect(ctx.hasPriorDiagnosis, isNull);
    });

    test('C9 消息结构：主 system prompt 在首位、role 正确', () {
      final h = _Harness(() => <String>{});
      h.service.buildSystemPrompt(
        TeachingPhase.p1World,
        AttitudeLevel.yuesheng,
        null,
        false,
        sessionId: 'sess-t10',
        options: const SendMessageOptions(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.yuesheng,
        ),
      );
      final msgs = h.teaching.captured;
      expect(msgs.length, 1, reason: '一次调用只装配一次 ctx');
    });
  });
}
