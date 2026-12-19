// ─────────────────────────────────────────────────────────────
// T-20261219-05 · DiagnosisSource 值对象定点夹具
//
// AC-1：待诊断文本由注入层构造一次（[DiagnosisSource]），观察层四下游
//   （materialText / quoteBasisFromSources / _probeAnchors / hasDiagnosisSource）
//   只读它，不再各自兜底。
// AC-2：同一章 × 三种注入实现（reference / setting / world）× 两条入口
//   （写作面板 runner 长链 / 聊天 controller 短链）⇒ 四下游 text 全等、hash 相同。
// AC-3：构造期 `text.trim()` 为空 ⇒ 抛 [DiagnosisSourceEmpty]（带 stage 与 origin）；
//   两候选皆空白 ⇒ resolver 返回 null，交来源闸裁决。
//
// 边界：不改来源闸 OR 语义；不改 prompt 文本 / 观察 / 分块逻辑。
// 层级：单测 / 静态层证据，未做真机复验（U2 ⏸，同既有卡口径）。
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
    show MaterialCapabilityImpl, ReferenceItem;
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageOptions;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/diagnosis_source.dart';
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

  /// 三种注入实现各自解析出的章正文候选。
  ///
  /// · reference：`injectReferences` 返回的 `chapterContent`（引用章正文）。
  /// · setting / world：设定 / 世界观注入支经 `_chapterRepo.getChapter(refId)`
  ///   读到的 `chapter.content`（两支持类的章正文同源）。
  Future<String?> _candidate(String impl, String sid, String chapterId) async {
    switch (impl) {
      case 'reference':
        final refs = await _buildInjector().injectReferences(
          sessionId: sid,
          messages: [],
          markStage: (_) {},
        );
        return refs.chapterContent;
      case 'setting':
      case 'world':
        final chapter = await ChapterRepository(db).getChapter(chapterId);
        return chapter?.content;
      default:
        return null;
    }
  }

  SendMessageOptions _options() => const SendMessageOptions(
    phase: TeachingPhase.p0Engage,
    attitude: AttitudeLevel.gentle,
  );

  group('AC-2 三注入实现 × 两入口 ⇒ 四下游 text 全等 + hash 相同', () {
    const impls = ['reference', 'setting', 'world'];
    const entries = ['panel', 'chat'];

    for (final impl in impls) {
      for (final entry in entries) {
        test('$impl / $entry', () async {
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

          final candidate = await _candidate(impl, sid, chId);
          expect(candidate, isNotNull, reason: '$impl 注入应取到章正文');
          expect(candidate, equals(_chapterContent));
          expect(candidate!.length, greaterThan(100));

          final source = diagnosisSourceFromInjection(
            chapterContent: candidate,
          );
          expect(source, isNotNull);
          expect(source!.origin, DiagnosisSourceOrigin.reference);

          String? materialText;
          String? basisText;
          int? probeChars;
          bool probeMeasured = false;

          if (entry == 'panel') {
            // 入口 A：写作面板 runner 长链（commitDiagnosisFromContent）。
            AnchorProbeLog.instance.clear();
            final capturing = _CapturingDiagnosisRepository(db);
            await _buildHandler(capturing).commitDiagnosisFromContent(
              sessionId: sid,
              fullContent: _diagnosisResp,
              chapterContent: candidate,
            );
            final input = capturing.received.single;
            materialText = input.chapterText;
            basisText = quoteBasisFromSources(chapterContent: candidate)?.text;
            final report = AnchorProbeLog.instance.latest;
            probeChars = report?.sourceChars;
            probeMeasured = report?.measured ?? false;
          } else {
            // 入口 B：聊天 controller 短链（commitDiagnosisAndSuggestions）。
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
              primaryRef: ReferenceItem(
                refType: 'chapter',
                refId: chId,
                title: '第一章',
                isPrimary: 1,
              ),
              teacherResult: null,
              rapidFire: false,
              flowBypassed: false,
              genuiComponents: null,
              materialText: candidate,
              quoteBasis: quoteBasisFromSources(chapterContent: candidate),
            );
            final input = capturing.received.single;
            materialText = input.chapterText;
            basisText = source.quoteBasis.text;
          }

          // 下游①②：materialText 与 quoteBasis.text 全等、且逐字等于章正文。
          expect(
            materialText,
            equals(_chapterContent),
            reason: 'materialText 下游',
          );
          expect(basisText, equals(_chapterContent), reason: 'quoteBasis 下游');
          expect(materialText, equals(basisText));
          expect(materialText, contains(_chapterFirstSentence));

          // 下游③：锚点探针（仅长链）读到的原文长度与章正文一致、不落 skip。
          if (entry == 'panel') {
            expect(probeChars, equals(_chapterContent.length));
            expect(probeMeasured, isTrue, reason: '有原文不得落 skipped');
          }

          // 下游④：来源闸材料分支放行（无绑定 / 无引用的干净会话，只带材料）。
          const gateSid = 'gate-sid';
          final gatePass = await _buildHandler(diagnosisRepo)
              .hasDiagnosisSource(
                sessionId: gateSid,
                primaryRef: null,
                chapterContent: candidate,
                options: _options(),
              );
          expect(gatePass, isTrue, reason: '材料分支应放行');

          // hash 相同：由 materialText / basisText 重建值对象，哈希与原值对象一致。
          final mSource = diagnosisSourceFromInjection(
            chapterContent: materialText,
          );
          final bSource = diagnosisSourceFromInjection(
            chapterContent: basisText,
          );
          expect(mSource, isNotNull);
          expect(bSource, isNotNull);
          expect(mSource!.hash, equals(source.hash));
          expect(bSource!.hash, equals(source.hash));
          expect(source.integrity.head, isNotEmpty);
        });
      }
    }
  });

  group('AC-3 空文本构造 fail-fast', () {
    test('纯空白 ⇒ 抛 DiagnosisSourceEmpty（带 stage 与 origin）', () {
      Object? err;
      try {
        DiagnosisSource(
          text: '   \n ',
          origin: DiagnosisSourceOrigin.binding,
          stage: 'observation',
        );
      } catch (e) {
        err = e;
      }
      expect(err, isA<DiagnosisSourceEmpty>());
      final e = err as DiagnosisSourceEmpty;
      expect(e.stage, 'observation');
      expect(e.origin, DiagnosisSourceOrigin.binding);
    });

    test('两候选皆空白 ⇒ resolver 返回 null（交来源闸裁决，下游不兜底空串）', () {
      expect(
        diagnosisSourceFromInjection(chapterContent: '', chapterFullText: '  '),
        isNull,
      );
      expect(
        diagnosisSourceFromInjection(
          chapterContent: null,
          chapterFullText: null,
        ),
        isNull,
      );
    });

    test(
      'material 来源 ⇒ quoteBasis.source = chapterFull；hash / integrity 非空',
      () {
        final source = DiagnosisSource(
          text: _chapterContent,
          origin: DiagnosisSourceOrigin.material,
        );
        expect(source.quoteBasis.source, QuoteBasisSource.chapterFull);
        expect(source.quoteBasis.text, _chapterContent);
        expect(source.hash, isNotEmpty);
        expect(source.integrity.head, isNotEmpty);
        expect(source.integrity.tail, isNotEmpty);
      },
    );
  });

  group('NEG 必红探针（reference 取不到正文 ⇒ 夹具应红）', () {
    test('引用章已删 ⇒ chapterContent 为 null、材料分支被闸拦', () async {
      final sid = await sessionRepo.createBlankSession();
      // 悬空引用：listReferences 的 chapters 段 JOIN 不到行，被 UNION 过滤。
      await ReferenceRepository(
        db,
      ).addReference(sid, 'chapter', 'deleted-chapter-id', isPrimary: false);

      final refs = await _buildInjector().injectReferences(
        sessionId: sid,
        messages: [],
        markStage: (_) {},
      );
      expect(refs.chapterContent, isNull, reason: '取不到正文不得用提示词或空串顶替');

      // 正例夹具若把 candidate 换成 null：materialText 应为 null、闸必须拦。
      final gatePass = await _buildHandler(diagnosisRepo).hasDiagnosisSource(
        sessionId: sid,
        primaryRef: refs.primaryRef,
        chapterContent: null,
        options: _options(),
      );
      expect(gatePass, isFalse, reason: '五源皆空必须被拦');
    });
  });
}
