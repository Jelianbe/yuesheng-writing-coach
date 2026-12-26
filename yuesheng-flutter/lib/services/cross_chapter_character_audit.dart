// ─────────────────────────────────────────────────────────────
// cross_chapter_character_audit — 人物「跨章取值变化」审计（纯函数：无 IO / 无模型）
//
// 与 `cross_chapter_ledger` 的分工：
//   · ledger 对齐的是**症候分布**（哪章的诊断报了什么）；
//   · 本文件对齐的是**人物设定**（同一人物、同一属性，不同章写成了不同值）。
//     数据源是 `character_fact.assertions`——比摘要可核（带证据、带章身份）。
//
// 四条纪律：
//   1. **只认身份**：章身份只取 `chapterSortOrder`（`ADR-C96` 裁定 1），不用
//      `chapter`（一列多源、语义未定）。无身份 ⇒ 该条断言不参与，不猜章号。
//   2. **只在 ≥2 章判**：同一属性只有一章有断言时谈不上「跨章不一致」；
//      同章内改过几次也不叫跨章（本文件按「每章取最早一条」压掉同章多值）。
//   3. **只在值真的不同才判**：两个章写同一个值 = 一致，不是问题。
//   4. **不产生新结论**：这里只说「第几章写什么」，不说「人物崩了」。
// ─────────────────────────────────────────────────────────────

import 'cross_chapter_ledger.dart' show kCrossChapterMinChapters;

/// 屏上最多列几条（防刷屏；其余收口成「另有 N 个」）。
const int kCharacterShiftMaxOnCard = 3;

/// 一条「某人物某属性在第 N 章写成 V」的平铺输入。
///
/// `chapterOrder` 必须是**展示号**（`displayChapterNo` 的产物）：payload 会落库，
/// 渲染时已拿不到章节列表，号必须在这里就定死。
typedef CharacterChapterClaim = ({
  String name,
  String attribute,
  int chapterOrder,
  String value,
});

/// 一个属性在各章取值的分布点。
class CharacterValuePoint {
  const CharacterValuePoint({required this.chapterOrder, required this.value});

  final int chapterOrder;
  final String value;

  Map<String, dynamic> toJson() => {'ch': chapterOrder, 'v': value};

  static CharacterValuePoint? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ch = raw['ch'];
    final v = raw['v'];
    if (ch is! num || v is! String || v.trim().isEmpty) return null;
    return CharacterValuePoint(chapterOrder: ch.toInt(), value: v.trim());
  }
}

/// 一个人物、一个属性的跨章取值变化。
class CharacterAttributeShift {
  const CharacterAttributeShift({
    required this.characterName,
    required this.attribute,
    required this.points,
  });

  final String characterName;
  final String attribute;

  /// 升序、每章一个、值互不相同（长度 ≥2）。
  final List<CharacterValuePoint> points;

  int get chapterCount => points.length;

  /// 人话一句：「黑山羊 的年龄：第 1 章写「17」、第 3 章写「19」（2/8 章）」。
  String describe(int totalChapters) {
    final body = points
        .map((p) => '第 ${p.chapterOrder} 章写「${p.value}」')
        .join('、');
    return '$characterName 的$attribute：$body（$chapterCount/$totalChapters 章）';
  }

  Map<String, dynamic> toJson() => {
    'name': characterName,
    'attr': attribute,
    'points': points.map((p) => p.toJson()).toList(),
  };

  static CharacterAttributeShift? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final attr = raw['attr'];
    final pointsRaw = raw['points'];
    if (name is! String || name.trim().isEmpty) return null;
    if (attr is! String || attr.trim().isEmpty) return null;
    if (pointsRaw is! List) return null;
    final points =
        pointsRaw
            .map(CharacterValuePoint.fromJson)
            .whereType<CharacterValuePoint>()
            .toList()
          ..sort((a, b) => a.chapterOrder.compareTo(b.chapterOrder));
    if (points.length < kCrossChapterMinChapters) return null;
    if (points.map((p) => p.value).toSet().length < 2) return null;
    return CharacterAttributeShift(
      characterName: name.trim(),
      attribute: attr.trim(),
      points: points,
    );
  }
}

/// 一本书的人物跨章审计结果。
class CrossChapterCharacterAudit {
  const CrossChapterCharacterAudit({
    required this.totalChapters,
    required this.shifts,
  });

  /// 分母：作品当前章数（不是「有断言的章数」，那会虚高比例）。
  final int totalChapters;

  /// 按 (人物名, 属性) 字典序稳定排序。
  final List<CharacterAttributeShift> shifts;

  bool get enoughChapters => totalChapters >= kCrossChapterMinChapters;

  bool get isEmpty => shifts.isEmpty;

  Map<String, dynamic> toJson() => {
    'chapters': totalChapters,
    'shifts': shifts.map((s) => s.toJson()).toList(),
  };

  /// 宽容反序列化：坏输入 / 无条目 / 分母不足 ⇒ null。
  ///
  /// null 的语义是「无跨章人物数据，不渲染」，**不得**读成「人物一致」。
  static CrossChapterCharacterAudit? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final total = raw['chapters'];
    final shiftsRaw = raw['shifts'];
    if (total is! num || shiftsRaw is! List) return null;
    final shifts =
        shiftsRaw
            .map(CharacterAttributeShift.fromJson)
            .whereType<CharacterAttributeShift>()
            .toList()
          ..sort(_byNameThenAttr);
    if (shifts.isEmpty) return null;
    final audit = CrossChapterCharacterAudit(
      totalChapters: total.toInt(),
      shifts: shifts,
    );
    return audit.enoughChapters ? audit : null;
  }

  static int _byNameThenAttr(
    CharacterAttributeShift a,
    CharacterAttributeShift b,
  ) {
    final byName = a.characterName.compareTo(b.characterName);
    return byName != 0 ? byName : a.attribute.compareTo(b.attribute);
  }
}

/// 聚合人物跨章取值变化。纯函数：不改入参、不写库、不调模型。
///
/// 返回 null 表示「没有可上屏的跨章条目」——与读侧失败同义，调用方不渲染。
CrossChapterCharacterAudit? buildCrossChapterCharacterAudit({
  required int totalChapters,
  required Iterable<CharacterChapterClaim> claims,
}) {
  final byKey = <String, List<CharacterChapterClaim>>{};
  for (final c in claims) {
    final name = c.name.trim();
    final attr = c.attribute.trim();
    final value = c.value.trim();
    if (name.isEmpty || attr.isEmpty || value.isEmpty) continue;
    if (c.chapterOrder < 1) continue;
    byKey.putIfAbsent('$name\u0000$attr', () => <CharacterChapterClaim>[]).add((
      name: name,
      attribute: attr,
      chapterOrder: c.chapterOrder,
      value: value,
    ));
  }

  final shifts = <CharacterAttributeShift>[];
  for (final group in byKey.values) {
    final points = _valuePointsOf(group);
    if (points == null) continue;
    shifts.add(
      CharacterAttributeShift(
        characterName: group.first.name,
        attribute: group.first.attribute,
        points: points,
      ),
    );
  }
  shifts.sort(CrossChapterCharacterAudit._byNameThenAttr);
  if (shifts.isEmpty) return null;
  return CrossChapterCharacterAudit(
    totalChapters: totalChapters,
    shifts: shifts,
  );
}

/// 同一 (人物, 属性) 组内：每章取最早一条 ⇒ 按章升序、按值去重。
/// 值全同 / 只有一章 ⇒ null（不构成跨章变化）。
List<CharacterValuePoint>? _valuePointsOf(List<CharacterChapterClaim> group) {
  final sorted = [...group]
    ..sort((a, b) => a.chapterOrder.compareTo(b.chapterOrder));
  final firstPerChapter = <int, String>{};
  for (final c in sorted) {
    firstPerChapter.putIfAbsent(c.chapterOrder, () => c.value);
  }
  final out = <CharacterValuePoint>[];
  final seenValues = <String>{};
  for (final entry in firstPerChapter.entries) {
    if (!seenValues.add(entry.value)) continue;
    out.add(CharacterValuePoint(chapterOrder: entry.key, value: entry.value));
  }
  if (out.length < kCrossChapterMinChapters) return null;
  return out;
}
