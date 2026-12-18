// ─────────────────────────────────────────────────────────────
// T-20261218-07 · AC-1 / AC-3 夹具
//
// AC-1：引用型注入在取到被引用章节正文时返回 chapterContent；
//   无 chapter 类引用 / 取不到正文（章节已删 / 正文空白）仍 null。
// AC-3：挂引用、无 chapterFullText 场景下三下游读数 ——
//   ① quoteBasis.source != none；② 锚点探针不落 skip；
//   ③ DiagnosisInput.chapterText 非空。
// AC-2：材料文本两条取正文通路（立即诊断 chapterFullText / 挂引用 chapterContent）。
//
// 边界：不改来源闸 OR 语义；本文件只做单测 / 静态层证据，未做真机复验（U2 ⏸）。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'package:dio/dio.dart' show CancelToken;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_injection_service.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/p0_verify/anchor_probe.dart';
import 'package:writingcoach/services/syndrome_quote_marking.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 章正文：长度 >100，首句固定，供 materialText / chapterText 逐字断言。
const String _chapterContent =
    '夜色压着山脊，风从豁口灌进镇子，卷起街巷里散落的枯叶。'
    '他牵着马站在茶馆门外，听见里头传出划拳的喧闹，指尖在缰绳上收紧了些。'
    '队伍里的伤员靠在墙边咳个不停，锅里的药汤咕嘟咕嘟冒着白汽，苦气混着炭烟散开。'
    '远处马蹄声渐近，有人喊了一声，灯火接连亮起来，把半条街照得通亮。';

const String _chapterFirstSentence = '夜色压着山脊，风从豁口灌进镇子，卷起街巷里散落的枯叶。';

const String _diagnosisResp =
    '你的文本节奏偏快。\n[YS_DIAGNOSIS]\n'
    '{"syndromes":[{"syndrome_id":"s1","name":"叙事含糊","severity":"L2",'
    '"evidence":[],"explanation":"测试"}],"suggested_actions":[],"confidence":0.8}\n'
    '[/YS_DIAGNOSIS]';

/// 空回复 Fake LLM：诊断解析走 fullContent，Teacher / 观察链路只需要空流收尾。
class _FakeLlmClient extends LlmClient {
  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

/// 在 `commitDiagnosis` 层截获入参（层 3 观测点），落库照旧。
class _CapturingDiagnosisRepository extends DiagnosisRepository {
  _CapturingDiagnosisRepository(AppDatabase db) : super(db);

  final List<DiagnosisInput> received = [];

  @override
  Future<String> commitDiagnosis(DiagnosisInput input) {
    received.add(input);
    return super.commitDiagnosis(input);
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late TeachingStateRepository stateRepo;
  late DiagnosisRepository diagnosisRepo;
  late StudentModelRepository studentModelRepo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    stateRepo = TeachingStateRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    studentModelRepo = StudentModelRepository(db);
  });

  tearDown(() async => db.close());

  DiagnosisCommitter _buildCommitter() => DiagnosisCommitter(
    sessionRepo: sessionRepo,
    stateRepo: stateRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
  );

  MessageInjector _buildInjector() => MessageInjector(
    sessionRepo: sessionRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    manuscriptRepo: ManuscriptRepository(db),
    diagnosisCommitter: _buildCommitter(),
    material: const MaterialCapabilityImpl(),
  );

  DiagnosisFlowHandler _buildHandler(DiagnosisRepository repo) =>
      DiagnosisFlowHandler(
        sessionRepo: sessionRepo,
        stateRepo: stateRepo,
        diagnosisRepo: repo,
        studentModelRepo: studentModelRepo,
        referenceRepo: ReferenceRepository(db),
        chapterRepo: ChapterRepository(db),
        teacherSuggestionRepo: TeacherSuggestionRepository(db),
        llmClient: _FakeLlmClient(),
        messageInjector: _buildInjector(),
        diagnosisCommitter: _buildCommitter(),
        diagnosis: const DiagnosisCapabilityImpl(),
        genUi: const GenUiParser(),
      );

  group('AC-1 injectReferences 返回 chapterContent', () {
    test('① 有 chapter 主引用 ⇒ chapterContent == 章正文', () async {
      final msRepo = ManuscriptRepository(db);
      final chRepo = ChapterRepository(db);
      final msId = await msRepo.createManuscript(title: '测试稿');
      final chId = await chRepo.createChapter(
        msId,
        title: '第一章',
        content: _chapterContent,
      );
      final sid = await sessionRepo.createBlankSession();
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', chId, isPrimary: true);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      expect(refs.primaryRef?.refType, 'chapter');
      expect(refs.chapterContent, isNotNull, reason: '取到章正文时不得返回 null');
      expect(refs.chapterContent, equals(_chapterContent));
    });

    test('② 仅 manuscript 级引用 ⇒ chapterContent 仍 null', () async {
      final msRepo = ManuscriptRepository(db);
      final msId = await msRepo.createManuscript(title: '测试稿');
      final sid = await sessionRepo.createBlankSession();
      await ReferenceRepository(
        db,
      ).addReference(sid, 'manuscript', msId, isPrimary: true);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      expect(refs.primaryRef?.refType, 'manuscript');
      expect(refs.chapterContent, isNull, reason: 'manuscript 引用不带章正文');
    });

    test('③ 章节已删（UNION 不返回该引用）⇒ primaryRef 与 chapterContent 均 null', () async {
      final sid = await sessionRepo.createBlankSession();
      // refId 指向库里不存在的章节：listReferences 的 chapters 段 JOIN 不到行，
      // 悬空引用被 UNION 过滤掉 ⇒ 列表为空。
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', 'deleted-chapter-id', isPrimary: false);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      expect(refs.primaryRef, isNull, reason: '章节已删后 UNION 不再返回该引用');
      expect(refs.chapterContent, isNull, reason: '取不到正文不得用提示词或空串顶替');
    });

    test('④ 引用还在但正文纯空白 ⇒ chapterContent 仍 null', () async {
      final msRepo = ManuscriptRepository(db);
      final chRepo = ChapterRepository(db);
      final msId = await msRepo.createManuscript(title: '测试稿');
      final chId = await chRepo.createChapter(
        msId,
        title: '第一章',
        content: '   \n  ',
      );
      final sid = await sessionRepo.createBlankSession();
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', chId, isPrimary: true);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      expect(refs.primaryRef?.refType, 'chapter');
      expect(refs.chapterContent, isNull, reason: '正文纯空白不得用提示词或空串顶替');
    });
  });

  group('AC-2 材料文本两条取正文通路（回归护栏）', () {
    // (a) 「立即诊断」路：chapterFullText 有值、chapterContent 为 null
    // （chat_diagnosis_controller.dart:200-205 传 chapterFullText: chapter.content）。
    test('(a) chapterFullText 路 ⇒ materialText == chapterFullText，≠ 提示词', () {
      // 旧缺陷：13 字提示词被当章正文（chapter=13 outgoing=34）；
      // 用户提示词在 resolveMaterialText 签名上结构不入参。
      const prompt = '请诊断本章：《第一章》';
      final materialText = DiagnosisInjectionService.resolveMaterialText(
        null,
        _chapterContent,
      );
      expect(materialText, isNotNull, reason: '有整章全文时不得回落 null');
      expect(materialText, equals(_chapterContent));
      expect(materialText!.length, greaterThan(100));
      expect(materialText, contains(_chapterFirstSentence));
      expect(materialText, isNot(equals(prompt)));
    });

    // (b) 挂引用路：只有 chapter 类型主引用、chapterFullText 为 null
    // （导入后手打短消息；work_import_service.dart:141-147 把第一章建成 chapter 主引用）。
    test('(b) 挂引用路 ⇒ materialText == 章正文（length>100 且含章首句）', () async {
      final msRepo = ManuscriptRepository(db);
      final chRepo = ChapterRepository(db);
      final msId = await msRepo.createManuscript(title: '测试稿');
      final chId = await chRepo.createChapter(
        msId,
        title: '第一章',
        content: _chapterContent,
      );
      final sid = await sessionRepo.createBlankSession();
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', chId, isPrimary: true);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      // 无 chapterFullText：三源闸只取章正文，用户提示词结构上不入参。
      final materialText = DiagnosisInjectionService.resolveMaterialText(
        refs.chapterContent,
        null,
      );
      expect(materialText, isNotNull, reason: '观察材料不得回落到 null');
      expect(materialText, equals(_chapterContent));
      expect(materialText!.length, greaterThan(100));
      expect(materialText, contains(_chapterFirstSentence));
    });
  });

  group('AC-3 下游读数（挂引用、无 chapterFullText）', () {
    test('① quoteBasis.source != none（基准为 chapter）', () async {
      final msRepo = ManuscriptRepository(db);
      final chRepo = ChapterRepository(db);
      final msId = await msRepo.createManuscript(title: '测试稿');
      final chId = await chRepo.createChapter(
        msId,
        title: '第一章',
        content: _chapterContent,
      );
      final sid = await sessionRepo.createBlankSession();
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', chId, isPrimary: true);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      final basis = quoteBasisFromSources(chapterContent: refs.chapterContent);
      expect(basis, isNotNull, reason: '有章正文时引文核验必须有基准');
      expect(basis!.source, QuoteBasisSource.chapter);
      expect(basis.usable, isTrue);
    });

    test('② 锚点探针不落 skip（AnchorProbeLog 出 measured 行）', () async {
      final msRepo = ManuscriptRepository(db);
      final chRepo = ChapterRepository(db);
      final msId = await msRepo.createManuscript(title: '测试稿');
      final chId = await chRepo.createChapter(
        msId,
        title: '第一章',
        content: _chapterContent,
      );
      final sid = await sessionRepo.createBlankSession();
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', chId, isPrimary: true);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      AnchorProbeLog.instance.clear();
      await _buildHandler(diagnosisRepo).commitDiagnosisFromContent(
        sessionId: sid,
        fullContent: _diagnosisResp,
        chapterContent: refs.chapterContent,
      );

      final report = AnchorProbeLog.instance.latest;
      expect(report, isNotNull, reason: '探针必须落一行读数');
      expect(report!.measured, isTrue, reason: '有原文不得落 skipped');
      expect(report.skippedReason, isNull);
    });

    test('③ DiagnosisInput.chapterText 非空且逐字相等', () async {
      final msRepo = ManuscriptRepository(db);
      final chRepo = ChapterRepository(db);
      final msId = await msRepo.createManuscript(title: '测试稿');
      final chId = await chRepo.createChapter(
        msId,
        title: '第一章',
        content: _chapterContent,
      );
      final sid = await sessionRepo.createBlankSession();
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', chId, isPrimary: true);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );

      final capturing = _CapturingDiagnosisRepository(db);
      final msgId = await sessionRepo.addMessage(
        sid,
        'assistant',
        '诊断内容',
        messageType: 'diagnosis_result',
      );
      await _buildHandler(capturing).commitDiagnosisAndSuggestions(
        sessionId: sid,
        diagnosis: const ParsedDiagnosis(
          syndromes: [],
          suggestedActions: [],
          confidence: 0.8,
        ),
        messageId: msgId,
        primaryRef: refs.primaryRef,
        teacherResult: null,
        rapidFire: false,
        flowBypassed: false,
        genuiComponents: null,
        materialText: refs.chapterContent,
        quoteBasis: quoteBasisFromSources(chapterContent: refs.chapterContent),
      );

      final input = capturing.received.single;
      expect(input.chapterText, isNotNull, reason: '层 3 必须拿得到正文');
      expect(input.chapterText, equals(_chapterContent));
      expect(input.hasChapterText, isTrue);
    });
  });
}
