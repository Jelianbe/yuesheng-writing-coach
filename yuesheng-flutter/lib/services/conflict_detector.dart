// ─────────────────────────────────────────────────────────────
// conflict_detector — A6 首步：时序矛盾冲突检测（批次66 B62i）
//                     批次 E1-b：新增设定层判据（ADR-C93）
//
// 检测「同属性不同值」的时序矛盾（例：第3章「独生子」/ 第15章出现「妹妹」），
// 观察项挂 F05（OOC 检测 / P015 人设崩塌症）补充：行为偏离已建立的模式。
// 纯函数、无 IO，输入输出均为不可变数据，便于单测。
//
// ★ 本文件现有**两个并列判据**，共用骨架、语义不同（ADR-C93 D3）：
//   · [detectCharacterConflicts] —— 人物属性：个体事实不容两值并存 → 挂 F05/P015
//   · [detectWorldConflicts]     —— 设定主题：**规则天然带例外**（「灵气稀薄」+
//     「此地有灵脉」= 层次感，不是矛盾）→ 不挂 P 编号、不产症候、不进诊断面板
//   两者的分组/取值骨架共用 [_groupActive] / [_earliestTwoDistinct]，
//   防止同一语义出现两份实现导致口径分叉
//   （纪律来源：syndrome_recurrence.dart:1-7 记录的同款抽取动机）。
// ─────────────────────────────────────────────────────────────

import '../data/chapter_number.dart' show displayChapterNo;
import '../types/character_types.dart';
import 'evidence_in_chapter.dart';

/// 时序矛盾观察项（挂 F05/P015 补充输入）
class ConflictObservation {
  /// 人物名
  final String characterName;

  /// 冲突属性名
  final String attribute;

  /// 按时间升序的冲突值（取最早出现的两个不同值）
  final List<CharacterAssertion> orderedValues;

  /// 人类可读描述（例：第3章「独生子」→ 第15章「妹妹」）
  final String description;

  /// 触发原文摘录（O11，批次6 6.5）：正文中最早断言值的首现片段；
  /// 数据源无正文时由调用方反查填入，不可得为 null（降级安全，不输出）
  final String? excerpt;

  const ConflictObservation({
    required this.characterName,
    required this.attribute,
    required this.orderedValues,
    required this.description,
    this.excerpt,
  });
}

/// 检测输入：人物名 + 该人物全部属性断言
typedef CharacterFactInput = ({
  String name,
  List<CharacterAssertion> assertions,
});

/// 同属性不同值 → 时序矛盾观察项
///
/// 规则（保守，纯字符串精确比较，不做语义相似度）：
///   1. 按 (人物, 属性) 分组；
///   2. 组内按 章节（null 排最后）→ 时间戳 升序排列；
///   3. 去重后不同值 ≥2 → 构成观察项，取最早出现的两个不同值。
/// 输出按 (人物名, 属性) 字典序稳定排序，便于测试与上下文注入。
///
/// C78 批次2b（§5.3）：只消费 [isActiveAssertion] 为真的断言——被用户否决的、
/// 以及所出章节已被删/已改写的（stale），一律不参与检测，否则报出来的是
/// **根本不存在的矛盾**（幽灵 F05）。
List<ConflictObservation> detectCharacterConflicts(
  List<CharacterFactInput> characters, {

  /// 章号口径表（`buildChapterNoMap` 的产物）：给了就把**有身份**的断言换成
  /// 展示号，无身份的回退旧列标称号——存量调用与字节冻结测试不变。
  Map<int, int>? chapterNoMap,

  /// 只在注入侧开（2026-12-27 舰长盲点轮）：`true` ⇒ 同章两值不算「前后不一致」，
  /// 每章只取最早一条再比，读起来才真是「跨章」。**默认关**——详情页
  /// 「两处描述不一致」卡要的正是同章两值也提示（同章自相矛盾也是矛盾），
  /// 全局开会把那张卡整块打空。
  bool crossChapterOnly = false,
}) {
  final observations = <ConflictObservation>[];

  for (final character in characters) {
    for (final entry in _groupActiveByModality(character.assertions).entries) {
      // I-5：矛盾只在档案层（narrator × narrator）之间产生；台词/内心组
      // 永不进矛盾判据（跨层永不出「矛盾」，只走 [detectSpeechLayerObservations]）。
      if (entry.key.$2 != 'narrator') continue;
      final ordered = _earliestTwoDistinct(
        entry.value,
        crossChapterOnly: crossChapterOnly,
      );
      if (ordered == null) continue;
      observations.add(
        ConflictObservation(
          characterName: character.name,
          attribute: entry.key.$1,
          orderedValues: ordered,
          description: ordered
              .map((a) => _describeAssertion(a, chapterNoMap))
              .join('→ '),
        ),
      );
    }
  }

  observations.sort((a, b) {
    final byName = a.characterName.compareTo(b.characterName);
    if (byName != 0) return byName;
    return a.attribute.compareTo(b.attribute);
  });
  return observations;
}

/// 人物话语层观察（T-20261219-18 / ADR-0025）：**不是矛盾**。
///
/// 与 [ConflictObservation] 严格分开：三处消费方之一（chat_context_builder
/// 的 F05 段）有字节级冻结测试；且语义上是「人物说了/想了什么」，
/// 不是「设定前后不一」——混进同一类型，模型一定会按矛盾处理。
class SpeechLayerObservation {
  const SpeechLayerObservation({
    required this.characterName,
    required this.attribute,
    required this.kind, // 'mismatch' = 自述↔档案；'shift' = 自述↔自述
    required this.description,
  });

  final String characterName;
  final String attribute;
  final String kind;

  /// 与 [ConflictObservation.description] 同形：[_describeAssertion] 的产物。
  ///
  /// 由判据内部生成而不是注入侧拼——`_describeAssertion` 是本文件私有函数，
  /// 注入侧引不到；若在注入侧另拼一套，「第X章」口径立刻双份。
  final String description;
}

/// 自述↔档案 / 自述↔自述（ADR-0025 §4.1）。纯函数，无 IO。
///
/// 三通道：
///   · mismatch：最早的 narrator 档案条 × 最早的、归属明确的 speech/thought
///     条，同属性、值不同 ⇒ 一条（一个属性最多一条，防刷屏）；
///   · shift：同一 speaker（且同属性）组内，最早两个不同值 ⇒ 一条；
///   · speaker 为空的 speech/thought 不参与任何比较（I-4）。
List<SpeechLayerObservation> detectSpeechLayerObservations(
  List<CharacterFactInput> characters,
) {
  final observations = <SpeechLayerObservation>[];
  for (final character in characters) {
    final active = character.assertions.where(isActiveAssertion).toList();
    final archive = active.where((a) => a.modality == 'narrator').toList()
      ..sort(_byTimeAsc);
    final claims =
        active
            .where((a) => a.modality != 'narrator' && a.speaker != null)
            .toList()
          ..sort(_byTimeAsc);
    observations.addAll(_mismatchObservations(character.name, archive, claims));
    observations.addAll(_shiftObservations(character.name, claims));
  }
  observations.sort((a, b) {
    final byName = a.characterName.compareTo(b.characterName);
    if (byName != 0) return byName;
    final byAttr = a.attribute.compareTo(b.attribute);
    if (byAttr != 0) return byAttr;
    return a.kind.compareTo(b.kind);
  });
  return observations;
}

/// mismatch 通道：档案条 × 归属台词/内心条，同属性、值不同 ⇒ 一条。
List<SpeechLayerObservation> _mismatchObservations(
  String characterName,
  List<CharacterAssertion> archive,
  List<CharacterAssertion> claims,
) {
  final out = <SpeechLayerObservation>[];
  final byAttr = <String, List<CharacterAssertion>>{};
  for (final c in claims) {
    byAttr.putIfAbsent(c.attribute, () => []).add(c);
  }
  for (final entry in byAttr.entries) {
    final archiveFor = archive.where((a) => a.attribute == entry.key);
    if (archiveFor.isEmpty) continue;
    final claim = entry.value.first;
    final archiveFirst = archiveFor.first;
    if (archiveFirst.value == claim.value) continue;
    final layer = claim.modality == 'speech' ? '台词' : '内心';
    out.add(
      SpeechLayerObservation(
        characterName: characterName,
        attribute: entry.key,
        kind: 'mismatch',
        description:
            '档案${_describeAssertion(archiveFirst)}↔ ${claim.speaker}（$layer）'
            '${_describeAssertion(claim)}',
      ),
    );
  }
  return out;
}

/// shift 通道：同一 speaker + 同属性组内，最早两个不同值 ⇒ 一条。
List<SpeechLayerObservation> _shiftObservations(
  String characterName,
  List<CharacterAssertion> claims,
) {
  final out = <SpeechLayerObservation>[];
  final byKey = <String, List<CharacterAssertion>>{};
  for (final c in claims) {
    byKey.putIfAbsent('${c.speaker}\u0000${c.attribute}', () => []).add(c);
  }
  for (final group in byKey.values) {
    final ordered = _earliestTwoDistinct(group);
    if (ordered == null) continue;
    out.add(
      SpeechLayerObservation(
        characterName: characterName,
        attribute: ordered.first.attribute,
        kind: 'shift',
        description:
            '自述变化：${_describeAssertion(ordered[0])} → '
            '${_describeAssertion(ordered[1])}',
      ),
    );
  }
  return out;
}

// ─────────────────────────────────────────────────────────────
// 设定层判据（批次 E1-b · ADR-C93 D3–D4）
//
// 世界观是**规则**，不是事实：规则天然带例外（「这个世界灵气稀薄」+
// 「此地有灵脉」不是矛盾，是层次感；「本门禁止用剑」+「反派用剑」不是矛盾，
// 是冲突设置）。直接套 F05 会产出与「幽灵事实」同形态的事故——**报告根本
// 不存在的不一致**（fact_stale_service.dart:4-7 记录过同款病根）。
// 故本判据独立成函数、独立输出类型、独立去向，仅在骨架上与 F05 共用。
// ─────────────────────────────────────────────────────────────

/// 设定主题的断言输入（与 [CharacterFactInput] 同构）。
typedef WorldFactInput = ({String name, List<CharacterAssertion> assertions});

/// 设定不一致观察项（同一设定主题内、同一属性出现不同取值）。
///
/// 与 [ConflictObservation] 并列而**不复用**：后者是 F05/P015 的专属载体
/// （见其字段名与文件头定位），复用它会让世界观调用方继承「人物属性」的
/// 字段名与措辞。这与 E1-a 复用 [CharacterAssertion] 的取舍不同——后者自述是
/// 「通用 TKG 时间维度节点」（character_types.dart:9-12），本就是通用载体。
class WorldConflictObservation {
  /// 设定主题名（`world_fact.name`，如「灵气体系」）。
  ///
  /// 它**同时承担作用域角色**：跨主题的不同取值是层次感而非不一致，
  /// 故判据只在同一主题内比较（见 [detectWorldConflicts] 第 1 条）。
  final String themeName;

  /// 冲突属性名
  final String attribute;

  /// 按时间升序的冲突值（取最早出现的两个不同值）
  final List<CharacterAssertion> orderedValues;

  /// 人类可读描述（例：第3章「稀薄」→ 第20章「充沛」）
  final String description;

  /// 原文依据：**类型上非空**——[detectWorldConflicts] 的门槛要求参与检测的
  /// 断言必带 `evidence`（D4①），故直接取最早断言的摘录，无需反查正文。
  /// 这比 character 侧的 `String? excerpt` + `findKeywordExcerpt` 反查更强：
  /// 门槛机制同时充当了摘录来源。
  final String excerpt;

  const WorldConflictObservation({
    required this.themeName,
    required this.attribute,
    required this.orderedValues,
    required this.description,
    required this.excerpt,
  });
}

/// 设定层判据的输入 + 章正文（2026-12-11）：evidence 必须**逐字落在正文里**。
///
/// [chapterText] 为 `null` ⇒ **未测**，退回旧判（仅查非空）——这是遗留调用点
/// （纯函数单测）的兼容口径；生产入口 `message_injector` 已一律传本章正文，
/// 读不到正文时按「无从核对 ⇒ 不参与」处理（见 [detectWorldConflicts]）。
typedef WorldFactGate = ({String? chapterText});

/// 同（设定主题, 属性）不同取值 → 设定不一致观察项。
///
/// **不挂 P 编号、不产症候、不进诊断面板**——去向只有 AI 上下文（ADR-C93 Q4）。
/// 与 [detectCharacterConflicts] 的四处差异（ADR-C93 D3/D4，逐条）：
///   1. **分组键含主题名**——`world_fact.name` 承担作用域角色，**跨主题不做比较**：
///      规则与例外（「灵气稀薄」+「此地有灵脉」）本就是不同主题下的两层；
///   2. **门槛更严**——除 [isActiveAssertion] 外还要求断言带 `evidence`（[_hasEvidence]），
///      无原文可核对的断言一律不参与，使「幽灵设定」在判据层不可能产出；
///      2026-12-11 起再加一层：`evidence` 必须**逐字落在正文里**（共享判据
///      `evidenceInChapter`），不再只是「字段里有字」；
///   3. **同章豁免**——两条断言出自同一章时不报：同一章内的两种措辞不是
///      时序矛盾，F05 的时间维度语义在此不成立；
///   4. **输出类型独立 + 措辞为「不一致」**（不是「矛盾」）。
///
/// 输出按 (主题名, 属性) 字典序稳定排序，便于测试与上下文注入。
List<WorldConflictObservation> detectWorldConflicts(
  List<WorldFactInput> worlds, {
  WorldFactGate gate = const (chapterText: null),
}) {
  final observations = <WorldConflictObservation>[];

  for (final world in worlds) {
    final grouped = _groupActive(
      world.assertions,
      extraGuard: (a) => _hasEvidence(a, gate.chapterText),
    );
    for (final entry in grouped.entries) {
      final ordered = _earliestTwoDistinct(entry.value);
      if (ordered == null) continue;
      // D4③ 同章豁免：chapter 相同（含同为 null——无章节信息即无法判定为时序差）
      if (ordered[0].chapter == ordered[1].chapter) continue;
      observations.add(
        WorldConflictObservation(
          themeName: world.name,
          attribute: entry.key,
          orderedValues: ordered,
          description: ordered.map(_describeAssertion).join('→ '),
          // 非空由 [_hasEvidence] 门槛保证（同文件内不变式）。
          excerpt: ordered.first.evidence!,
        ),
      );
    }
  }

  observations.sort((a, b) {
    final byTheme = a.themeName.compareTo(b.themeName);
    if (byTheme != 0) return byTheme;
    return a.attribute.compareTo(b.attribute);
  });
  return observations;
}

/// D4① 硬门槛：断言须带**正文原文摘录**（非转述、非概括）才参与设定层检测。
///
/// 世界观条款是**命题式陈述**，比人物属性更易被 AI 从氛围描写中误抽
/// （「山风透着寒意」→「此地终年寒冷」），而 [CharacterAssertion] 又**没有
/// pending 态**（character_types.dart:26：枚举仅 confirmed/rejected，存量断言
/// 默认 confirmed）——AI 抽取一经写入即参与检测，零缓冲。
/// 判据层的这道门槛正是补这个缺口：无原文依据即不参与，且零类型改动。
///
/// 2026-12-11（舰长裁断 · 「缺失即伪造」同族第 4 次）：注释一直写的是
/// 「正文原文摘录」，实现却只查 `isNotEmpty` ⇒ 塞一句像引文的转述即可通行。
/// 现补上「在正文里」这一半：给了 [chapterText] 就逐字核对
/// （共享判据 `evidenceInChapter`），核对不上即不参与；正文为 `null` 的遗留
/// 调用点保持旧判（未测 ≠ 有据，见 `evidence_in_chapter.dart` 文件头纪律 2）。
bool _hasEvidence(CharacterAssertion a, String? chapterText) {
  final e = a.evidence;
  if (e == null || e.trim().isEmpty) return false;
  if (chapterText == null || chapterText.trim().isEmpty) return true;
  return evidenceInChapter(e, chapterText);
}

// ─────────────────────────────────────────────────────────────
// 判据共用骨架（唯一实现处——见文件头，勿在调用点重写）
// ─────────────────────────────────────────────────────────────

/// C78 批次2b（§5.3）：断言是否参与 F05 检测——**判据共用**的唯一定义处。
///
/// 两条各自成立的否决理由：
/// - `status != 'confirmed'`：用户已否决（D-2 枚举仅 confirmed / rejected）。
///   否决了还拿来做矛盾检测，等于替用户撤回决定（R-009 用户主权）。
/// - `stale`：该断言所出章节已被删除或已改写（D-6），原文都不在了，
///   它参与比较得出的矛盾是**幽灵矛盾**——正是本批要根除的病根。
///
/// 判据放这里而不散在调用点：F05 检测与 UI 侧灰显（批次 3）共用同一份定义，
/// 不会分叉出「检测算它、界面不显示」或反之的错位。
bool isActiveAssertion(CharacterAssertion a) {
  return a.status == 'confirmed' && !a.stale;
}

/// 按属性分组（仅含活跃断言）。
///
/// [extraGuard] 供设定层追加门槛（[detectWorldConflicts] 传 [_hasEvidence]）；
/// character 侧不传 → 与抽取前逐字等价，行为零变更。
/// 门槛写在判据内部而非调用点，是为了让它**不可被调用方绕过**。
Map<String, List<CharacterAssertion>> _groupActive(
  List<CharacterAssertion> assertions, {
  bool Function(CharacterAssertion a)? extraGuard,
}) {
  final byAttribute = <String, List<CharacterAssertion>>{};
  for (final assertion in assertions) {
    if (!isActiveAssertion(assertion)) continue;
    if (extraGuard != null && !extraGuard(assertion)) continue;
    byAttribute.putIfAbsent(assertion.attribute, () => []).add(assertion);
  }
  return byAttribute;
}

/// 档案层分组：键 = `(attribute, modality)`。narrator 组内维持既有的
/// 「最早两个不同值」判据；speech/thought 组**永不进矛盾判据**（I-5）。
///
/// 与 [_groupActive] 的唯一差别是键多一维；`extraGuard` 不参与
/// （档案层判据不需要设定层的 [`_hasEvidence`] 门槛）。
Map<(String, String), List<CharacterAssertion>> _groupActiveByModality(
  List<CharacterAssertion> assertions,
) {
  final byKey = <(String, String), List<CharacterAssertion>>{};
  for (final assertion in assertions) {
    if (!isActiveAssertion(assertion)) continue;
    byKey
        .putIfAbsent((assertion.attribute, assertion.modality), () => [])
        .add(assertion);
  }
  return byKey;
}

/// 按（章节 → 时间戳）升序，取两个不同值的断言；不足 → null。
///
/// [crossChapterOnly] 关（默认）＝旧判据逐字语义：全体按时间排，取最早两个不同值
/// ——同章两值照报（详情页「两处描述不一致」就靠这个）。
///
/// 开 ＝ 跨章守卫（2026-12-27）：同章两条异值此前会报成「第3章「17」→ 第3章「19」」，
/// 读起来像「跨章不一致」其实同章，属误述；此时每章只取最早一条再比较。
/// 章身份优先 `chapterSortOrder`（ADR-C96 裁定 1），其次 `chapter`；两者皆无
/// 的断言按各自时间戳独立成组，**不伪造章号**（这样「早期→早期」的真前后不一仍报）。
List<CharacterAssertion>? _earliestTwoDistinct(
  List<CharacterAssertion> values, {
  bool crossChapterOnly = false,
}) {
  final sorted = List<CharacterAssertion>.from(values)..sort(_byTimeAsc);
  if (!crossChapterOnly) {
    final seen = <String>{};
    final ordered = <CharacterAssertion>[];
    for (final v in sorted) {
      if (seen.add(v.value)) ordered.add(v);
      if (ordered.length >= 2) break;
    }
    return ordered.length < 2 ? null : ordered;
  }
  final firstOfChapter = <Object, CharacterAssertion>{};
  for (final v in sorted) {
    firstOfChapter.putIfAbsent(_chapterKeyOf(v), () => v);
  }
  final seen = <String>{};
  final ordered = <CharacterAssertion>[];
  for (final v in firstOfChapter.values) {
    if (seen.add(v.value)) ordered.add(v);
    if (ordered.length >= 2) break;
  }
  return ordered.length < 2 ? null : ordered;
}

/// 章身份键：`s:` = 真身份（sortOrder），`c:` = 旧列，`t:` = 无章身份（各自独立）。
Object _chapterKeyOf(CharacterAssertion a) {
  if (a.chapterSortOrder != null) return 's:${a.chapterSortOrder}';
  if (a.chapter != null) return 'c:${a.chapter}';
  return 't:${a.timestamp}';
}

/// 断言时间序：章节（null 排最后）→ 时间戳；章节优先真身份 sortOrder。
int _byTimeAsc(CharacterAssertion a, CharacterAssertion b) {
  final ca = _chapterOrderOf(a);
  final cb = _chapterOrderOf(b);
  if (ca != cb) return ca.compareTo(cb);
  return a.timestamp.compareTo(b.timestamp);
}

int _chapterOrderOf(CharacterAssertion a) =>
    a.chapterSortOrder ?? a.chapter ?? (1 << 30);

/// 一行断言描述。有真身份（`chapterSortOrder` + 给了表）⇒ 换成展示号；
/// 没身份但有 `chapter` 列 ⇒ 仍按它打印标称号（**不吞数字**：存量行只有这一列，
/// 打「早期」等于把可读信息抹掉，且注入侧 prompt 会从「第3章→第15章」退化成
/// 「早期→早期」，模型读不出时间关系）。两列皆无 ⇒ 「早期」。
String _describeAssertion(CharacterAssertion a, [Map<int, int>? chapterNoMap]) {
  final byIdentity = chapterNoMap == null
      ? null
      : displayChapterNo(chapterNoMap, a.chapterSortOrder);
  final chapter = byIdentity ?? a.chapter;
  return chapter != null ? '第$chapter章「${a.value}」' : '早期「${a.value}」';
}
