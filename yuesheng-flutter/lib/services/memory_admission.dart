// ─────────────────────────────────────────────────────────────
// memory_admission — 记忆准入闸（T-20261206-04 · L4 纯函数层）
//
// 定位：一条事实**凭什么**进学员效果记忆。LLM 只提名，准入判定必须是
// 确定性纯函数（与 llm_output_guard / verification_gate / observation_budget
// 同一范式；ADR-C74：新逻辑独立成类，不寄生既有 handler）。
//
// 纯函数约束（P1）：
//   · 本类不读时钟、不碰 IO / 网络 / 持久化；
//   · 一切时间口径（occurredAt / activatedAt / 修订时点）由参数传入；
//   · 上限值（R5 capacity）、跨章阈值（R2）均为入参或本文件常量，
//     不在内部取当前时间。
//
// 本卡交付物：一个没人调用的纯函数 + 它的单测。不接 UI / handler /
// repository，不落库、不加 schema。
// ─────────────────────────────────────────────────────────────

/// 事实来源（卡面 §0 来源纪律：模拟数据只验管道，不得进效果记忆）。
enum FactSource { real, simulated }

/// 事实种类（硬拒三类各占一个独立枚举值，不许合并成一个 reject）。
enum FactKind { performance, emotion, selfEval, speculation }

/// 准入结论：accept / reject。
enum AdmissionVerdict { accept, reject }

/// 证据分量：跨章复现才是模式（pattern）；单次/双章只是观察（observation）。
enum AdmissionWeight { pattern, observation }

/// 拒绝 / 留痕理由枚举。`none` 仅用于普通准入；任何被拒 / 被淘汰条目
/// 都必须落在具体枚举值上，不允许 `reason=null`（R5）。
enum AdmissionReason {
  none,

  /// R1：模拟来源不准进效果记忆。
  simulatedNotAllowed,

  /// H1：一次性情绪表达。
  emotionTransient,

  /// H2：LLM 自我评价。
  selfEvaluation,

  /// H3：未验证推测。
  unverifiedSpeculation,

  /// R4：与旧事实冲突且更新（改主意留痕）。
  revision,

  /// R5：超上限被淘汰。
  evictedByCapacity,
}

/// 一条待准入候选事实（字段名照抄卡面 §一契约，不自创）。
class CandidateFact {
  final String syndromeId;
  final String verdict;
  final String chapterId;
  final DateTime occurredAt;
  final FactSource source;
  final FactKind kind;

  const CandidateFact({
    required this.syndromeId,
    required this.verdict,
    required this.chapterId,
    required this.occurredAt,
    required this.source,
    required this.kind,
  });
}

/// 准入判定结果。
class AdmissionDecision {
  final AdmissionVerdict verdict;
  final AdmissionReason reason;
  final AdmissionWeight weight;
  final bool canDriveStrategy;

  const AdmissionDecision({
    required this.verdict,
    this.reason = AdmissionReason.none,
    this.weight = AdmissionWeight.observation,
    this.canDriveStrategy = false,
  });

  /// 硬拒便捷构造：拒绝即不驱动策略，分量恒为观察。
  const AdmissionDecision.reject(this.reason)
    : verdict = AdmissionVerdict.reject,
      weight = AdmissionWeight.observation,
      canDriveStrategy = false;
}

/// R4 冲突对账结果：旧值保留不覆盖，新旧两个时点同时可取（回答「何时改的主意」）。
class RevisionOutcome {
  /// 新值是否取代旧值（仅当冲突且新值更晚时为 true）。
  final bool superseded;
  final AdmissionReason reason;
  final CandidateFact prior;
  final CandidateFact incoming;

  /// 改主意发生时点 = 新值 occurredAt（更晚时）；未取代时为 null。
  final DateTime? revisedAt;

  const RevisionOutcome({
    required this.superseded,
    required this.reason,
    required this.prior,
    required this.incoming,
    required this.revisedAt,
  });
}

/// 库内一条已存记忆条目（R5 淘汰口径：最久未激活）。
class MemoryEntry {
  final String id;
  final CandidateFact fact;
  final DateTime activatedAt;

  const MemoryEntry({
    required this.id,
    required this.fact,
    required this.activatedAt,
  });
}

/// 一条淘汰记录：被淘汰者同样带理由枚举，不允许 reason=null。
class Eviction {
  final MemoryEntry entry;
  final AdmissionReason reason;

  const Eviction({required this.entry, required this.reason});
}

/// 跨章复现阈值（R2）：同一 `(syndromeId, verdict)` 出现在 ≥ 此数的
/// 不同 chapterId 才记为模式。常量集中在此，变异验证 M2 只改这一个字面量。
const int kPatternChapterThreshold = 3;

/// 记忆准入闸（无状态纯函数集合；不持有时钟、不持有时钟注入点）。
abstract final class MemoryAdmission {
  /// 硬拒首道（R1 + H1/H2/H3）。命中任一硬拒理由返回拒绝决策；
  /// 未命中返回 null（交给后续复现 / 对账判定）。
  static AdmissionDecision? hardReject(CandidateFact fact) {
    // R1：模拟来源从准入闸起就拦在效果记忆之外（不靠调用方自觉）。
    if (fact.source == FactSource.simulated) {
      return const AdmissionDecision.reject(
        AdmissionReason.simulatedNotAllowed,
      );
    }
    switch (fact.kind) {
      case FactKind.emotion:
        return const AdmissionDecision.reject(AdmissionReason.emotionTransient);
      case FactKind.selfEval:
        return const AdmissionDecision.reject(AdmissionReason.selfEvaluation);
      case FactKind.speculation:
        return const AdmissionDecision.reject(
          AdmissionReason.unverifiedSpeculation,
        );
      case FactKind.performance:
        return null;
    }
  }

  /// 复现分级（R2 / R3）：[distinctChapterCount] = 同一 `(syndromeId,
  /// verdict)` 出现的不同 chapterId 个数（由调用方统计后传入）。
  /// ≥ [kPatternChapterThreshold] → pattern 且可驱动策略；否则 observation。
  static AdmissionDecision classifyRepetition({
    required int distinctChapterCount,
  }) {
    if (distinctChapterCount >= kPatternChapterThreshold) {
      return const AdmissionDecision(
        verdict: AdmissionVerdict.accept,
        weight: AdmissionWeight.pattern,
        canDriveStrategy: true,
      );
    }
    return const AdmissionDecision(verdict: AdmissionVerdict.accept);
  }

  /// R4 冲突对账：同 syndromeId 但 verdict 相左才算冲突；新值 occurredAt
  /// 更晚 → 记 revision、旧值保留不覆盖，新旧时点同时可取。新值更早则
  /// 旧值原样保留，不产生留痕理由。
  static RevisionOutcome reconcileConflict({
    required CandidateFact incoming,
    required CandidateFact prior,
  }) {
    final conflicts =
        incoming.syndromeId == prior.syndromeId &&
        incoming.verdict != prior.verdict;
    if (!conflicts || !incoming.occurredAt.isAfter(prior.occurredAt)) {
      return RevisionOutcome(
        superseded: false,
        reason: AdmissionReason.none,
        prior: prior,
        incoming: incoming,
        revisedAt: null,
      );
    }
    return RevisionOutcome(
      superseded: true,
      reason: AdmissionReason.revision,
      prior: prior,
      incoming: incoming,
      revisedAt: incoming.occurredAt,
    );
  }

  /// R5 容量淘汰：条目超过 [capacity] 时淘汰最久未激活（activatedAt 最早）
  /// 的条目；[capacity] 由调用方注入，本类不硬编码生产上限。未超上限返回空。
  static List<Eviction> evictOverCapacity({
    required List<MemoryEntry> entries,
    required int capacity,
  }) {
    if (entries.length <= capacity) return const [];
    final ordered = [...entries]
      ..sort((a, b) => a.activatedAt.compareTo(b.activatedAt));
    final evictCount = entries.length - capacity;
    return ordered
        .sublist(0, evictCount)
        .map(
          (entry) =>
              Eviction(entry: entry, reason: AdmissionReason.evictedByCapacity),
        )
        .toList();
  }

  /// 组合入口：硬拒首道，未命中再按复现分级。对账（R4）与容量淘汰（R5）
  /// 是历史/库层面动作，由调用方在各自环节调用对应静态方法。
  static AdmissionDecision admit(
    CandidateFact fact, {
    required int distinctChapterCount,
  }) {
    final hard = hardReject(fact);
    if (hard != null) return hard;
    return classifyRepetition(distinctChapterCount: distinctChapterCount);
  }
}
