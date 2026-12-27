// ─────────────────────────────────────────────────────────────
// chapter_diagnosis_service — 单章诊断（从 chat 页状态里抽出的那一层）
//
// 抽它的唯一理由：范围诊断要**循环**调用单章诊断。原来这条链焊在
// `chat_diagnosis_controller._runDiagnosis` 上，抓着 `host.ref` /
// `appendStreamingContent` / `teaching.handleSend` / `_commitChunkedDiagnosis`，
// 循环调用无处下手。
//
// 抽取的切法（尽量保守）：**把「取料 + 跑 + 落库」搬出来，「渲染 + 老师链」留在 chat 页**。
//   · 服务自己读库取料：症候历史、诊断偏好、章节位次、结构画像、温度档、活跃症候；
//   · 服务的产出只有两种去向：[ChapterDiagnosisRoute.chunked]（分块链已落库，卡由 chatService 写）
//     和 [ChapterDiagnosisRoute.teaching]（短文路线，chat 页自己发老师链）；
//   · 流式增量、老师链、发现试点仍由调用方给 / 做——服务不 import UI、不 import Riverpod。
//
// 这样 chat 页的 `_runDiagnosis` 缩成「调服务 + 分派去向」，范围诊断拿到
// `(chapterId) => service.diagnose(...)` 就能循环跑。
// ─────────────────────────────────────────────────────────────

import '../data/database/database.dart';
import '../data/repositories/app_state_repository.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/event_fact_repository.dart';
import '../config/diagnosis_temperature.dart';
import 'chapter_position.dart';
import 'diagnosis_outcome.dart';
import 'discovery_card_payload.dart';
import 'discovery_note.dart';
import 'llm_client.dart';
import 'progressive_diagnosis.dart';
import 'story_structure_profile.dart';
import 'syndrome_tracker.dart';
import 'verification_gate.dart';

/// 这一章走了哪条链。
enum ChapterDiagnosisRoute {
  /// 长文分块链：已由 chatService 落库并插卡。
  chunked,

  /// 短文单次链：调用方自己发老师链（`teaching.handleSend`），服务不碰 UI。
  teaching,
}

/// 单章诊断的结果。
class ChapterDiagnosisOutcome {
  final ChapterDiagnosisRoute route;

  /// 章节位次（老师链要用；拿不到就是 null，调用方原样透传）。
  final ({int order, int total})? position;

  const ChapterDiagnosisOutcome({required this.route, this.position});
}

/// 落库动作：分块链解析完把结果写成消息 + 诊断卡（真实实现是
/// `ChatService.commitDiagnosisFromContent`；测试接假实现，不牵 ChatService 的七件依赖）。
///
/// [targetRefType]/[targetRefId] 显式指定这一章判词落在哪条引用上；不传则由真实
/// 实现回落会话主引用（chat 单章链路老行为不变）。
typedef ChapterDiagnosisCommitter =
    Future<void> Function({
      required String sessionId,
      required String fullContent,
      String? chapterContent,
      DiscoverySectionCard? discovery,
      ChunkDiagnosisBreakdown? chunkBreakdown,
      String? targetRefType,
      String? targetRefId,
    });

/// 把诊断偏好里的禁用症候灌进请求侧（真实实现写 `ChatService.disabledSyndromeIds`）。
typedef DisabledSyndromeApplier = void Function(Set<String> ids);

/// 单章诊断服务：取料 → 跑 → 落库。
class ChapterDiagnosisService {
  final AppDatabase db;
  final LlmClient llmClient;
  final ChapterDiagnosisCommitter commit;
  final DisabledSyndromeApplier applyDisabled;

  ChapterDiagnosisService({
    required this.db,
    required this.llmClient,
    required this.commit,
    required this.applyDisabled,
  });

  /// 诊断一章。
  ///
  /// [onDelta] 流式增量（chat 页接 `appendStreamingContent`；范围诊断跑批时传 null，
  /// 因为那一轮不往正在看的那条消息里写）。
  /// [targetRef] 显式指定判词落在哪条引用上（范围跑批传 `('chapter', chapter.id)`）；
  /// 不传则回落会话主引用（chat 单章链路老行为不变）。
  Future<ChapterDiagnosisOutcome> diagnose({
    required Chapter chapter,
    required String sessionId,
    void Function(String delta)? onDelta,
    bool forceChunked = false,
    ({String refType, String refId})? targetRef,
  }) async {
    final position = await resolveChapterPosition(
      ChapterRepository(db),
      chapter,
    );
    final chain = await _runChain(
      chapter: chapter,
      sessionId: sessionId,
      position: position,
      onDelta: onDelta,
      forceChunked: forceChunked,
    );
    if (chain == null) {
      return ChapterDiagnosisOutcome(
        route: ChapterDiagnosisRoute.teaching,
        position: position,
      );
    }
    await commit(
      sessionId: sessionId,
      fullContent: chain.progressive.fullContent,
      chapterContent: chapter.content,
      // S3：出口三折叠条数据随诊断卡落库（null ⇒ 不落 key ⇒ S0）。
      discovery: chain.discovery,
      chunkBreakdown: chain.progressive.breakdown,
      targetRefType: targetRef?.refType,
      targetRefId: targetRef?.refId,
    );
    return ChapterDiagnosisOutcome(
      route: ChapterDiagnosisRoute.chunked,
      position: position,
    );
  }

  /// 跑一次（分块链会真发请求；短文返回 null，由调用方发老师链）。
  Future<({ProgressiveResult progressive, DiscoverySectionCard? discovery})?>
  _runChain({
    required Chapter chapter,
    required String sessionId,
    required ({int order, int total})? position,
    void Function(String delta)? onDelta,
    bool forceChunked = false,
  }) async {
    final prefs = await AppStateRepository(db).getDiagnosisPrefs();
    final disabled = prefs?.effectiveDisabledIds ?? const <String>{};
    applyDisabled(disabled);
    // S3（R-027 已批）：三键齐轮次快照，与健康检查同源。
    final configured = await discoveryConfigured();
    DiscoveryParseResult? discoveryResult;

    final progressive = await runProgressiveDiagnosis(
      content: chapter.content,
      title: chapter.title,
      llmClient: llmClient,
      sessionId: sessionId,
      diagnosisContext: await loadSyndromeHistorySection(sessionId),
      structureProfile: await structureProfileText(chapter),
      disabledSyndromeIds: disabled,
      chapterOrder: position?.order,
      totalChapters: position?.total,
      mergeTemperature: await mergeTemperature(),
      activeSyndromeIds: await activeSyndromeIds(sessionId),
      verificationGate: productionVerificationGate(),
      onDiscovery: (r) => discoveryResult = r,
      onContent: (delta) => onDelta?.call(delta),
      forceChunked: forceChunked,
    );
    if (progressive == null) return null;
    return (
      progressive: progressive,
      discovery: discoverySectionOf(configured, discoveryResult),
    );
  }

  /// B 档：跨轮次症候历史 → 注入文本。加载失败返回空串（不阻断主流程）。
  Future<String> loadSyndromeHistorySection(String sessionId) async {
    try {
      final tracker = SyndromeTracker(DiagnosisRepository(db));
      return formatSyndromeHistory(await tracker.loadSyndromeTrends(sessionId));
    } catch (_) {
      return '';
    }
  }

  /// 本书结构画像文本（ADR-0006：覆盖度不足/事件表空/异常 ⇒ 空串）。
  Future<String> structureProfileText(Chapter chapter) async {
    final text = await buildStoryStructureProfileText(
      eventFactRepo: EventFactRepository(db),
      chapterRepo: ChapterRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      manuscriptId: chapter.manuscriptId,
    );
    return text ?? '';
  }

  /// W-18 用户温度档（灵活档 ⇒ null ⇒ 请求体逐字节不变）。
  Future<double?> mergeTemperature() async => mergeTemperatureFor(
    await AppStateRepository(db).getDiagnosisTemperature(),
  );

  /// W-15-B B1 级序 b：会话活跃症候 ID 集（加载失败返空集=级序 b 跳过）。
  Future<Set<String>> activeSyndromeIds(String sessionId) async {
    try {
      final problems = await DiagnosisRepository(
        db,
      ).listActiveProblems(sessionId);
      return problems.map((p) => p.syndromeId).toSet();
    } catch (_) {
      return const {};
    }
  }
}
