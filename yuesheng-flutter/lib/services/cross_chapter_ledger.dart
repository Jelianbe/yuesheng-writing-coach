// ─────────────────────────────────────────────────────────────
// cross_chapter_ledger — 跨章台账聚合（纯函数：无 IO / 无模型 / 不写库）
//
// 一本书到底怎么读（本文件只负责其中第 3 步）：
//   · 第 1 步 切章：章是唯一可核的坐标（章节行 + chapterHash）；
//   · 第 2 步 章内判：现状已通，证据是本章引文 exact 命中；
//   · 第 3 步 跨章：**不重读全文**（token 不许可），**不注入 recap 摘要**
//     （`kRecapNeverPromptInjected`：摘要链与诊断链单向隔离，摘要不得进诊断
//     prompt，也不得当证据），只读「判结果的台账」——把每章已落库的
//     `syndrome_id` 横向对齐，同一症候出现在几章就是几章。
//     依据优先级沿用既有口径：**台账 > 摘要**。
//   · 第 4 步 总结：由本文件产出的台账行驱动；凡台账给不出行的地方一律不说。
//
// 三条纪律（写成断言与字段，不写在注释里了事）：
//   1. **分母不足不出结论**：诊断过的章 < [kCrossChapterMinChapters] 时
//      `enoughChapters=false`，调用方不得展示任何「跨章反复」类判词；
//   2. **同章多轮只算一章**：同 chapterId 取 timestamp 最新一轮（与
//      `diagnosis_results` 的 replace 口径一致），否则重跑一次就虚增「反复」；
//   3. **不产生新结论**：这里只做计数与排序。任何「这本书有系统性毛病」的话
//      都必须落到具体台账行上，不许在本文件生成。
// ─────────────────────────────────────────────────────────────

/// 出「跨章」结论所需的最少诊断章数（只有 1 章时无所谓跨章）。
const int kCrossChapterMinChapters = 2;

/// 「反复」升格为「结构性」所需的最少章数（同型问题要 3 章以上才算习惯）。
const int kStructuralMinChapters = 3;

/// 一章一轮诊断的台账输入（仓储读出后交给 [buildCrossChapterLedger]）。
class ChapterDiagnosisRun {
  const ChapterDiagnosisRun({
    required this.chapterId,
    required this.chapterOrder,
    required this.syndromeIds,
    required this.timestamp,
    this.chapterTitle,
  });

  /// 章节 id（去重键：同章多轮只留最新一轮）。
  final String chapterId;

  /// 章节序号（书内顺序，用于「第 N 章」表述与排序）。
  final int chapterOrder;

  /// 章名（可空；为空时只按序号表述）。
  final String? chapterTitle;

  /// 本轮报出的症候 id 集合（空集也是一轮：空轮是「这章没查出问题」的样本）。
  final Set<String> syndromeIds;

  /// 落库时间戳（秒）。同章多轮择优用。
  final int timestamp;
}

/// 一个症候在本书内的分布。
class CrossChapterSyndrome {
  const CrossChapterSyndrome({
    required this.syndromeId,
    required this.chapterOrders,
  });

  final String syndromeId;

  /// 出现过的章号（升序、去重）。
  final List<int> chapterOrders;

  /// 出现在几章（不是出现几次）。
  int get chapterCount => chapterOrders.length;

  bool get isRecurring => chapterCount >= kCrossChapterMinChapters;

  bool get isStructural => chapterCount >= kStructuralMinChapters;

  /// 人话一句（审计/调试用，是否上屏由调用方按表达层规则决定）。
  ///
  /// [diagnosedChapterCount] 是分母：只说「3/3 章」，不说「反复出现」这种
  /// 没有分母的说法。
  String describe(int diagnosedChapterCount) {
    final where = chapterOrders.isEmpty
        ? '本书'
        : '第 ${chapterOrders.join('、')} 章';
    return '$syndromeId 出现在$where（$chapterCount/$diagnosedChapterCount 章）';
  }

  /// 序列化（payload 落库用）。只写两个渲染需要的字段。
  Map<String, dynamic> toJson() => {'id': syndromeId, 'orders': chapterOrders};

  /// 宽容反序列化：坏条目 ⇒ null（调用方跳过该条，不丢整表）。
  static CrossChapterSyndrome? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.trim().isEmpty) return null;
    final ordersRaw = raw['orders'];
    if (ordersRaw is! List) return null;
    final orders =
        ordersRaw.whereType<num>().map((e) => e.toInt()).toSet().toList()
          ..sort();
    if (orders.isEmpty) return null;
    return CrossChapterSyndrome(syndromeId: id.trim(), chapterOrders: orders);
  }
}

/// 一本书的跨章台账。
class CrossChapterLedger {
  const CrossChapterLedger({
    required this.diagnosedChapterOrders,
    required this.recurring,
    required this.oneOff,
  });

  /// 参与聚合的章号（升序）。长度即分母。
  final List<int> diagnosedChapterOrders;

  /// 出现在 ≥2 章的症候（按章数降序，同章数按 id 升序）。
  final List<CrossChapterSyndrome> recurring;

  /// 只出现在 1 章的症候（噪声候选，产品上应标注而不是当结论）。
  final List<CrossChapterSyndrome> oneOff;

  int get diagnosedChapterCount => diagnosedChapterOrders.length;

  /// 分母是否足以谈「跨章」。false ⇒ 调用方不得展示跨章判词。
  bool get enoughChapters => diagnosedChapterCount >= kCrossChapterMinChapters;

  /// 结构性反复（≥[kStructuralMinChapters] 章）；分母不足时恒空。
  List<CrossChapterSyndrome> get structural => enoughChapters
      ? recurring.where((s) => s.isStructural).toList()
      : const [];

  /// 本书是否一个问题都没查出来（全空轮）。空表不等于「没问题」，见调用方文案。
  bool get isEmpty => recurring.isEmpty && oneOff.isEmpty;

  /// 序列化（payload 落库用）：分母 + 两类分布。
  ///
  /// `enoughChapters` 不单独落键 —— 它由 `chapters` 长度推出，落第二份就是
  /// 制造「两个源各说一套」的漂移面。
  Map<String, dynamic> toJson() => {
    'chapters': diagnosedChapterOrders,
    if (recurring.isNotEmpty)
      'recurring': recurring.map((s) => s.toJson()).toList(),
    if (oneOff.isNotEmpty) 'oneOff': oneOff.map((s) => s.toJson()).toList(),
  };

  /// 宽容反序列化：整体坏 / 分母为空 ⇒ null（与读侧失败同义）。
  ///
  /// null 的语义是「无跨章数据，不渲染跨章行」，**不得**被调用方读成
  /// 「这本书没问题」。
  static CrossChapterLedger? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final chaptersRaw = raw['chapters'];
    if (chaptersRaw is! List) return null;
    final chapters =
        chaptersRaw.whereType<num>().map((e) => e.toInt()).toSet().toList()
          ..sort();
    if (chapters.isEmpty) return null;
    final recurring = _syndromesOf(raw['recurring']);
    final oneOff = _syndromesOf(raw['oneOff']);
    recurring.sort((a, b) {
      final byChapters = b.chapterCount.compareTo(a.chapterCount);
      if (byChapters != 0) return byChapters;
      return a.syndromeId.compareTo(b.syndromeId);
    });
    oneOff.sort((a, b) => a.syndromeId.compareTo(b.syndromeId));
    return CrossChapterLedger(
      diagnosedChapterOrders: chapters,
      recurring: recurring,
      oneOff: oneOff,
    );
  }

  static List<CrossChapterSyndrome> _syndromesOf(Object? raw) {
    if (raw is! List) return <CrossChapterSyndrome>[];
    return raw
        .map(CrossChapterSyndrome.fromJson)
        .whereType<CrossChapterSyndrome>()
        .toList();
  }
}

/// 把一章多轮压成最新一轮（key = chapterId）。
///
/// 同 timestamp 时保留先出现的一条（稳定排序，避免同秒多轮互相覆盖造成读数抖动）。
List<ChapterDiagnosisRun> latestRunPerChapter(
  Iterable<ChapterDiagnosisRun> runs,
) {
  final byChapter = <String, ChapterDiagnosisRun>{};
  for (final r in runs) {
    final prev = byChapter[r.chapterId];
    if (prev == null || r.timestamp > prev.timestamp)
      byChapter[r.chapterId] = r;
  }
  return byChapter.values.toList();
}

/// 聚合跨章台账。纯函数：不改入参、不写库、不调模型。
CrossChapterLedger buildCrossChapterLedger(Iterable<ChapterDiagnosisRun> runs) {
  final latest = latestRunPerChapter(runs);

  // 章号去重（同一章号被拆成两个 chapterId 时按章号算一章，避免分母虚高）。
  final orderToChapters = <int, Set<String>>{};
  for (final r in latest) {
    orderToChapters
        .putIfAbsent(r.chapterOrder, () => <String>{})
        .add(r.chapterId);
  }
  final orders = orderToChapters.keys.toList()..sort();

  // syndromeId → 出现过的章号集合
  final bySyndrome = <String, Set<int>>{};
  for (final r in latest) {
    for (final id in r.syndromeIds) {
      final sid = id.trim();
      if (sid.isEmpty) continue;
      bySyndrome.putIfAbsent(sid, () => <int>{}).add(r.chapterOrder);
    }
  }

  final recurring = <CrossChapterSyndrome>[];
  final oneOff = <CrossChapterSyndrome>[];
  for (final entry in bySyndrome.entries) {
    final chapterOrders = entry.value.toList()..sort();
    final s = CrossChapterSyndrome(
      syndromeId: entry.key,
      chapterOrders: chapterOrders,
    );
    if (s.isRecurring) {
      recurring.add(s);
    } else {
      oneOff.add(s);
    }
  }

  recurring.sort((a, b) {
    final byChapters = b.chapterCount.compareTo(a.chapterCount);
    if (byChapters != 0) return byChapters;
    return a.syndromeId.compareTo(b.syndromeId);
  });
  oneOff.sort((a, b) => a.syndromeId.compareTo(b.syndromeId));

  return CrossChapterLedger(
    diagnosedChapterOrders: orders,
    recurring: recurring,
    oneOff: oneOff,
  );
}
