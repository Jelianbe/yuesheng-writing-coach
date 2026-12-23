// ─────────────────────────────────────────────────────────────
// CharacterEditorService — C78 批次3：断言级人工裁决（UI 后端）
//
// 职责：角色详情页的四个写入动作——拒绝 / 修正 / 补充 / 别名编辑。
// 刻意独立成类（真分解，非 part/extension 拆分）：CharacterFactRepository
// 已 285 行，AI 写入路径（upsert）与人工裁决（断言级改写）是两条职责线；
// 与 FactStaleService 同模式（持 AppDatabase 直接操作 character_fact 行）。
//
// 断言同一性判据：[FactStaleService.tripleKey]（attribute+value+chapter）
// + timestamp。仅 tripleKey 会误伤「同章同属性被 AI 先后报过两个不同值、
// 之后又报回旧值」的场景——timestamp 是落库唯一瞬间，组合后唯一。
//
// R-009 边界：修正 / 补充均为**纯手动输入**（属性、值、章节全部由用户填），
// 本服务不提供任何「建议值」；AI 重复抽取不得复活被拒断言——mergeAssertions
// 规则 (b) 已在写入侧兜住（rejected / user 三元组命中即保留既有）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';

import '../data/database/database.dart';
import '../data/database/utils.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/character_fact_repository.dart';
import '../types/character_types.dart';
import '../data/chapter_number.dart';
import '../data/repositories/fact_stale_ops.dart';

/// 人物断言的人工裁决服务（拒绝 / 修正 / 补充 / 别名编辑）。
class CharacterEditorService {
  CharacterEditorService(this._db);

  final AppDatabase _db;

  /// 拒绝断言（D-7：理由 chips 可选不强制，[reason] 为 null = 直接拒绝）。
  ///
  /// 被拒断言保留在列表（灰显 + 删除线「已拒绝」），不参与 F05
  /// （detector 只消费 confirmed）；且不会被 AI 重抽复活（merge 规则 b）。
  Future<bool> rejectAssertion({
    required String characterId,
    required CharacterAssertion target,
    String? reason,
  }) {
    return _rewriteAssertions(characterId, (list) {
      return [
        for (final a in list)
          if (_sameAssertion(a, target))
            _withStatus(a, 'rejected', reason: reason)
          else
            a,
      ];
    });
  }

  /// 设定资料库第二批：负断言开关（拒绝即负断言）。
  ///
  /// 仅对 rejected 断言生效；勾选后该断言以「这扇门不能开」形态注入诊断
  /// 上下文做防矛盾。复用 [_rewriteAssertions]（R-009：用户操作不经 AI 合并）。
  Future<bool> setNegative({
    required String characterId,
    required CharacterAssertion target,
    required bool negative,
  }) {
    return _rewriteAssertions(characterId, (list) {
      return [
        for (final a in list)
          if (_sameAssertion(a, target)) a.withNegative(negative) else a,
      ];
    });
  }

  /// 设定钉选（分级供给 L2，v35）：用户主权区，直接写 pinned 列。
  Future<void> setPinned(String characterId, {required bool pinned}) {
    return CharacterFactRepository(_db).setPinned(characterId, pinned: pinned);
  }

  /// 修正断言（FR-5）：原条标 rejected（留痕）+ 落一条 `source=user` 的新断言。
  ///
  /// 为什么自动拒绝原条：修正 = 用户已裁决该属性值，若原条留在 confirmed，
  /// 同章同属性两个 confirmed 值会立刻成为 F05 幽灵矛盾；拒绝留痕同时保住
  /// 「AI 原判 vs 用户修正」的证据链（D-4 事实可信）。
  Future<bool> correctAssertion({
    required String characterId,
    required CharacterAssertion target,
    required String newValue,
    int? chapter,
  }) async {
    if (newValue.trim().isEmpty) return false;
    final row = await _findById(characterId);
    if (row == null) return false;
    final finalChapter = chapter ?? target.chapter;
    // 用户填了章号 ⇒ 那是**序位**（弹层标签「章节（可选，如：7）」），与
    // `N12-F3a` 的 user 入口同口径，写入前归一成身份；未填 ⇒ **继承被修正那条
    // 断言的身份**（修正 = 同一章内改值，不该借机换章）。
    final identity = chapter == null
        ? target.chapterIdentity
        : await _identityForUserInput(row.manuscriptId, chapter);
    final replaced = await _rewriteAssertions(characterId, (list) {
      return [
        for (final a in list)
          if (_sameAssertion(a, target)) _withStatus(a, 'rejected') else a,
      ];
    });
    if (!replaced) return false;
    return _appendUserAssertion(
      row,
      target.attribute,
      newValue,
      finalChapter,
      identity,
    );
  }

  /// 补充断言（FR-5 / R-009：纯手动，无 AI 代填建议值）。
  Future<bool> addUserAssertion({
    required String characterId,
    required String attribute,
    required String value,
    int? chapter,
  }) async {
    if (attribute.trim().isEmpty || value.trim().isEmpty) return false;
    final row = await _findById(characterId);
    if (row == null) return false;
    final identity = await _identityForUserInput(row.manuscriptId, chapter);
    return _appendUserAssertion(
      row,
      attribute.trim(),
      value.trim(),
      chapter,
      identity,
    );
  }

  /// 编辑别名（FR-3 / V-05 #11 引用式副本语义）：整表写回，去重去空。
  ///
  /// 别名参与 F05 匹配（groupByIdentity 按「主名 ∪ 别名」并查集）与事件关联
  /// （filterEventsByIdentity 按 participants 命中），此处只管存储。
  Future<bool> updateAliases({
    required String characterId,
    required List<String> aliases,
  }) async {
    final cleaned = aliases.map((s) => s.trim()).where((s) => s.isNotEmpty);
    final unique = cleaned.toSet().toList();
    final updated =
        await (_db.update(
          _db.characterFacts,
        )..where((t) => t.id.equals(characterId))).write(
          CharacterFactsCompanion(aliases: Value(stringifyJson(unique))),
        );
    return updated > 0;
  }

  // ── 内部 ──

  /// 追加一条用户断言：confirmed / user / 带该章当前指纹（§5.1(c)，
  /// 与 AI 断言统一 stale 规则——手写断言也参与「章节改写 → 灰显」）。
  ///
  /// `N12-F3b`（重建点 #6）：[chapter] 与 [identity] **语义不同、必须分别传入** ——
  /// 前者是用户原写的数（R1′ 原样保留、展示侧仍在用），后者是归一后的身份
  /// （写入新载体 `chapterSortOrder`）。两者不可互相推导，故不做「传一个推另一个」。
  Future<bool> _appendUserAssertion(
    CharacterFact row,
    String attribute,
    String value,
    int? chapter,
    int? identity,
  ) async {
    final hash = await _hashForIdentity(row.manuscriptId, identity);
    return _rewriteAssertions(row.id, (list) {
      return [
        ...list,
        // 有意默认 narrator：用户弹层手填 = 档案层陈述（ADR-0025 §5 #8），
        // 不走 speech/thought；speaker 留空。
        CharacterAssertion(
          attribute: attribute,
          value: value,
          chapter: chapter,
          chapterSortOrder: identity,
          timestamp: nowSec(),
          status: 'confirmed',
          source: 'user',
          chapterHash: hash,
        ),
      ];
    });
  }

  /// 用户在弹层手填的章号 → **身份**（`chapters.sort_order`）。
  ///
  /// 弹层标签是「章节（可选，如：7）」⇒ 用户填的必然是他**看得见**的那个数
  /// （= 序位），不是内部身份。归一必须发生在写入前，否则将来按
  /// `sortOrder == 7` 读会落到**另一章**（只在无删除无重排的稿上偶然相等）。
  ///
  /// 与 `N12-F3a` 的 `character_list_view._firstSeenSortOrder` 同口径、同实现
  /// ——用户手填入口只有这一种语义，故**不走** `resolveChapterIdentity`（那条路
  /// 的「当前章优先」是给**语义未定的 AI 自报数**用的，见 `ADR-C96 §2` 裁定 2）。
  ///
  /// 用 `ChapterRepository.listChapters` 而非 Provider 列表：库读是权威值，
  /// 不依赖订阅时序（否则可能把合法序位静默归一成 null ⇒ **用户输入丢失**）。
  ///
  /// 解析不到（越界 / 该序位在回收站）⇒ null（**不猜**，ADR-C95 裁定 2）。
  /// 此时断言的 [CharacterAssertion.chapter] 仍是用户原写的数，新载体为空 ⇒
  /// 读取侧退回旧值，行为与改动前**逐字一致**。
  Future<int?> _identityForUserInput(String manuscriptId, int? position) async {
    if (position == null) return null;
    final chapters = await ChapterRepository(_db).listChapters(manuscriptId);
    return sortOrderAtPosition(buildChapterNoMap(chapters), position);
  }

  /// 用户断言的章节指纹（§5.1(c)）；身份为空 / 章不存在 → null（不猜）。
  ///
  /// ★ `N12-F3b`：入参从**用户手填的数**改成**身份**（函数名随之改，避免旧名
  ///   继续诱导「传章号」）。原实现把用户填的数直接送 `getChapterByOrder`
  ///   —— 那是 `sort_order` 等值查询 —— 于是用户填「3」绑的是 `sortOrder == 3`
  ///   那一章的正文，而展示层把同一个数渲染成「第3章」⇒ **指纹与展示指向不同章**
  ///   （`ADR-C96 §1.3` 第 1 行；本批修的就是它）。
  Future<String?> _hashForIdentity(String manuscriptId, int? sortOrder) async {
    if (sortOrder == null) return null;
    final chapter = await ChapterRepository(
      _db,
    ).getChapterByOrder(manuscriptId, sortOrder);
    if (chapter == null) return null;
    return chapterFingerprint(chapter.content);
  }

  /// 读行 → 变换断言 → 写回；行不存在 / 无变化 / 无匹配 → false。
  Future<bool> _rewriteAssertions(
    String characterId,
    List<CharacterAssertion> Function(List<CharacterAssertion>) mutate,
  ) async {
    final row = await _findById(characterId);
    if (row == null) return false;
    final before = CharacterFactRepository.parseAssertions(row.assertions);
    final next = mutate(before);
    if (next.length == before.length && _identicalList(before, next)) {
      return false;
    }
    await (_db.update(
      _db.characterFacts,
    )..where((t) => t.id.equals(characterId))).write(
      CharacterFactsCompanion(
        assertions: Value(stringifyJson(next.map((a) => a.toJson()).toList())),
        updatedAt: Value(nowSec()),
      ),
    );
    return true;
  }

  /// 断言同一性：三元组 + timestamp（见类头注释；判据唯一实现在
  /// [FactStaleService.sameAssertion]，与确认卡裁决路径共用，A5 收口）。
  bool _sameAssertion(CharacterAssertion a, CharacterAssertion target) {
    return FactStaleService.sameAssertion(a, target);
  }

  /// 状态改写（拒绝 / 修正留痕共用）。其余字段原样保留。
  ///
  /// `N12-F3b`：本方法是 `CharacterAssertion` 的**重建点 #7**，逐字段手写
  /// ⇒ 新增字段极易在此静默丢失。本次修两处：
  ///   ① 补 `chapterSortOrder` **保真** —— 漏掉的话「修正断言」把原条标 rejected
  ///      时会把它的身份抹掉（同一个对象此前刚被读出来用过）；
  ///   ② 补 `negative` —— 这是**本批之前就存在的潜伏缺口**（非本次引入）：
  ///      `rejectAssertion` 与 `setNegative` 都经本方法 / 邻接路径，
  ///      用户「先勾负断言 → 再改拒绝理由」会让负断言开关被无声清掉。
  CharacterAssertion _withStatus(
    CharacterAssertion a,
    String status, {
    String? reason,
  }) {
    return CharacterAssertion(
      attribute: a.attribute,
      value: a.value,
      chapter: a.chapter,
      chapterSortOrder: a.chapterSortOrder, // 保真 #7
      timestamp: a.timestamp,
      status: status,
      source: a.source,
      evidence: a.evidence,
      chapterHash: a.chapterHash,
      stale: a.stale,
      rejectReason: reason ?? (status == 'rejected' ? a.rejectReason : null),
      negative: a.negative, // 补潜伏缺口
      modality: a.modality, // 保真 #7：裁决不改层（I-6）
      speaker: a.speaker,
    );
  }

  /// 逐字段比较（拒绝等改写会替换对象实例，浅 equal 恒 false 会让
  /// 「重复拒绝同一断言」误判为有变化而空写一次）。
  bool _identicalList(List<CharacterAssertion> a, List<CharacterAssertion> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].toJson().toString() != b[i].toJson().toString()) return false;
    }
    return true;
  }

  Future<CharacterFact?> _findById(String id) {
    return (_db.select(
      _db.characterFacts,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }
}
