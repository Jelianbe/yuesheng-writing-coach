// T-20261215-02 · T-20261214-02 第一步接线：三个「本轮信号」字段入装配管道
//
// 判据设计（独立金标准，不复制被测映射代码）：每个用例给「输入 + 手写期望值」，
// 经 `_RecordingTeaching` 捕获真实装进 `SkillLoadContext` 的字段做断言——
// 直接观测 ctx，不靠 prompt 文案反推。
//
// 覆盖：
//   · hasChapterText 存在性：有正文 / 空串 / 纯空白 / null（未传）
//   · selfReportedLevel：命中「零基础」⇒ beginner；命中「长篇」⇒ advanced；
//     不含关键词 ⇒ null（未命中不兜底 beginner）
//   · hasPriorDiagnosis 三态透传：true / false / null（缺省）
//   · 纯函数 `matchProficiencyNameOrNull` 直测：命中档名 / 未命中 null
//   · 诊断历史探测 extension：闭库抛错 ⇒ null；空库 ⇒ false
//
// 边界（本步仍零消费）：判定表未开、`200 字 / 2 段` 阈值未用；`resolveL2Mode`
// 与 prompt 组装不读这三个字段（第二步判定表另批）。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_history_probe.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/features/onboarding/novice_mode_guide.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/l2_route_hysteresis.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/prompt_assembly_service.dart';
import 'package:writingcoach/services/skill_dispatcher.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 捕获 ctx 的 teaching 装饰器：转发真实实现，仅记录入参。
class _RecordingTeaching implements TeachingCapability {
  _RecordingTeaching() : _inner = const TeachingCapabilityImpl();

  final TeachingCapability _inner;

  /// 每次 `buildSystemPrompt` 收到的 ctx（按调用顺序）。
  final List<SkillLoadContext> captured = [];

  @override
  SystemPromptResult buildSystemPrompt(
    SkillLoadContext ctx, {
    L2Mode? modeOverride,
  }) {
    captured.add(ctx);
    return _inner.buildSystemPrompt(ctx, modeOverride: modeOverride);
  }

  @override
  L2Mode resolveL2Mode(SkillLoadContext ctx) => _inner.resolveL2Mode(ctx);
}

/// 被测服务 + 捕获器（装配依赖全注入，口径同 t20261214_10 夹具）。
class _Harness {
  _Harness() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final sessionRepo = SessionRepository(db);
    final diagnosisRepo = DiagnosisRepository(db);
    final injector = MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: DiagnosisCommitter(
        sessionRepo: sessionRepo,
        stateRepo: TeachingStateRepository(db),
        diagnosisRepo: diagnosisRepo,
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
      readDisabledSyndromeIds: () => <String>{},
      logBudgetOutcome: (_, _) {},
      wholeChapterBlock: '',
    );
  }

  final _RecordingTeaching teaching = _RecordingTeaching();
  late final PromptAssemblyService service;
}

/// 单次调用的可调输入；返回捕获到的 ctx。
SkillLoadContext _run(
  _Harness h, {
  String? content,
  bool? hasPriorDiagnosis,
  SendMessageOptions? options,
}) {
  h.service.buildSystemPrompt(
    TeachingPhase.p2PracticeLoop,
    AttitudeLevel.yuesheng,
    null,
    false,
    sessionId: 'sess-t15',
    options:
        options ??
        const SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
        ),
    content: content,
    hasPriorDiagnosis: hasPriorDiagnosis,
  );
  return h.teaching.captured.last;
}

void main() {
  group('T-20261215-02 · hasChapterText 阈值（≥200 字 ∧ ≥2 非空段，T-20261214-02）', () {
    test('W1 200 字 + 2 段 ⇒ hasChapterText == true', () {
      final h = _Harness();
      final text =
          '${List.filled(120, '甲').join()}\n${List.filled(120, '乙').join()}';
      final ctx = _run(
        h,
        options: SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
          chapterFullText: text,
        ),
      );
      expect(ctx.hasChapterText, isTrue);
    });

    test('W1b 短句（<200 字）⇒ false', () {
      final h = _Harness();
      final ctx = _run(
        h,
        options: const SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
          chapterFullText: '窗外的雨一直下，她站在站牌底下等车。',
        ),
      );
      expect(ctx.hasChapterText, isFalse);
    });

    test('W1c 200 字但仅 1 段（无换行）⇒ false', () {
      final h = _Harness();
      final ctx = _run(
        h,
        options: SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
          chapterFullText: List.filled(240, '甲').join(),
        ),
      );
      expect(ctx.hasChapterText, isFalse);
    });

    test('W1d 2 段但不足 200 字 ⇒ false', () {
      final h = _Harness();
      final ctx = _run(
        h,
        options: const SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
          chapterFullText: '第一段有十几个字。\n第二段也有十几个字。',
        ),
      );
      expect(ctx.hasChapterText, isFalse);
    });

    test('W2 空串 ⇒ hasChapterText == false', () {
      final h = _Harness();
      final ctx = _run(
        h,
        options: const SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
          chapterFullText: '',
        ),
      );
      expect(ctx.hasChapterText, isFalse);
    });

    test('W3 纯空白（含换行）⇒ hasChapterText == false', () {
      final h = _Harness();
      final ctx = _run(
        h,
        options: const SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
          chapterFullText: '  \n ',
        ),
      );
      expect(ctx.hasChapterText, isFalse);
    });

    test('W4 options 未传 chapterFullText（null）⇒ hasChapterText == false', () {
      final h = _Harness();
      final ctx = _run(h);
      expect(ctx.hasChapterText, isFalse);
    });
  });

  group('T-20261215-02 · selfReportedLevel 自述档位（不兜底）', () {
    test('L1 content 含「零基础」⇒ selfReportedLevel == beginner', () {
      final h = _Harness();
      final ctx = _run(h, content: '我零基础，想从写片段开始练。');
      expect(ctx.selfReportedLevel, 'beginner');
    });

    test('L2 content 含「长篇」⇒ selfReportedLevel == advanced', () {
      final h = _Harness();
      final ctx = _run(h, content: '我在写长篇，已经出版过两本。');
      expect(ctx.selfReportedLevel, 'advanced');
    });

    test('L3 不含任何关键词 ⇒ selfReportedLevel == null（不兜底 beginner）', () {
      final h = _Harness();
      final ctx = _run(h, content: '这段怎么改？');
      expect(ctx.selfReportedLevel, isNull);
    });
  });

  group('T-20261215-02 · hasPriorDiagnosis 三态透传', () {
    test('P1 hasPriorDiagnosis=true 原值携带', () {
      final h = _Harness();
      final ctx = _run(h, hasPriorDiagnosis: true);
      expect(ctx.hasPriorDiagnosis, isTrue);
    });

    test('P2 hasPriorDiagnosis=false 原值携带（不与 null 压成一态）', () {
      final h = _Harness();
      final ctx = _run(h, hasPriorDiagnosis: false);
      expect(ctx.hasPriorDiagnosis, isFalse);
    });

    test('P3 缺省未传 ⇒ hasPriorDiagnosis == null', () {
      final h = _Harness();
      final ctx = _run(h);
      expect(ctx.hasPriorDiagnosis, isNull);
    });
  });

  group('T-20261215-02 · 纯函数 matchProficiencyNameOrNull 直测', () {
    test('F1 命中返回档名；未命中返回 null', () {
      expect(matchProficiencyNameOrNull('我零基础开始写'), 'beginner');
      expect(matchProficiencyNameOrNull('写过完整章节，卡在中段'), 'intermediate');
      expect(matchProficiencyNameOrNull('这段怎么改？'), isNull);
    });
  });

  group('T-20261215-02 · 诊断历史探测（extension 直测）', () {
    test('X1 DB 关闭后查询抛错 ⇒ hasPriorDiagnosis 返回 null（未知 ≠ false）', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final diagnosisRepo = DiagnosisRepository(db);
      // 关闭数据库连接：后续查询必然抛错，用以覆盖 catch 分支。
      await db.close();

      // 先证明确实抛错（而非查询静默返回空），否则 catch 分支未被真正覆盖。
      await expectLater(
        diagnosisRepo.getLatestDiagnosis('sess-closed-db'),
        throwsA(anything),
      );
      final result = await diagnosisRepo.hasPriorDiagnosis('sess-closed-db');
      expect(result, isNull);
    });

    test('X2 空库（无诊断行）⇒ hasPriorDiagnosis == false', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final diagnosisRepo = DiagnosisRepository(db);
      final result = await diagnosisRepo.hasPriorDiagnosis('sess-empty');
      expect(result, isFalse);
      await db.close();
    });

    test(
      'X3 只有 replaced 历史行 ⇒ hasPriorDiagnosis == true（T-20261214-02 口径）',
      () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final diagnosisRepo = DiagnosisRepository(db);
        final sid = await SessionRepository(db).createBlankSession();
        await db
            .into(db.diagnosisResults)
            .insert(
              DiagnosisResultsCompanion.insert(
                id: 'diag-replaced-1',
                sessionId: sid,
                messageId: 'msg-1',
                syndromes: const Value('[]'),
                status: const Value('replaced'),
              ),
            );
        expect(await diagnosisRepo.getLatestDiagnosis(sid), isNull);
        expect(await diagnosisRepo.hasPriorDiagnosis(sid), isTrue);
        await db.close();
      },
    );
  });
}
