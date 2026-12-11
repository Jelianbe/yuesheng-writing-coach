// ─────────────────────────────────────────────────────────────
// diagnosis_fingerprint — 诊断的「同指纹归组」（可重复测量的最小键）
//
// 为什么有这一层（`.ai/reports/2026-12-11-扫描记录机制-层图与排坑.md` §七）：
//   · W-18 实测：同一章 merge 段 0.7 档**轮间一致性 Jaccard 0.447**（噪声 ±55%）、
//     0.3 档 0.532；两档对人工命中并集 57% / 52%。
//     ⇒ **同一篇稿子诊断两次，一半以上的结论会变**（R1/R2 相隔 18 秒已复现）。
//   · 全仓此前 grep 不到 `promptHash / ruleVersion / modelId` 落库字段 ⇒ 同一稿的
//     两次诊断**无法归因**到「哪版判据 / 哪版提示词 / 哪个温度 / 哪个模型」。
//     这正是「批 7 误报审计」算不出真阳性率的**结构性根因**：不是没素材，是没有键。
//
// 本文件的键（`diagnosis_results` v52 五列，见 `tables.dart`）：
//   chapterHash · promptVersion · ruleVersion · modelId · temperatureTier
//
// ★ 三条口径：
//   1. **缺键不补假值**：`modelId` / `temperatureTier` 拿不到就写 NULL（列可空），
//      归组时当 `unknown` 参与，`attributionComplete=false` 明示「这一维未归因」。
//      拿 `'-'` 冒充是纪律债 4（缺失即伪造）。
//   2. **promptVersion 由钉值算出**，不手填：取 `kEditorObservationSkillContent`
//      的哈希 ⇒ 改 prompt 必改版本，不会被忘。
//   3. **ruleVersion 是常量**：改判据面（九维 / 可数事实 / 校验口径）必须同批 +1，
//      与 `tool/r019_baseline.json` 的通行口径一致（改判据即改版本）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:writingcoach/services/agent_skills.dart'
    show kEditorObservationSkillContent;

/// 判据面版本。改判据（九维 / 可数事实 / 引文校验口径）必须同批改这个常量，
/// 否则「同一键不同判据」会让归组把两套判据的结论混成一组的读数。
const String kDiagnosisRuleVersion = 'r019-2026-12-11';

/// 稳定短哈希（前 [len] 位十六进制）。同一文本恒同值。
String shortHashOf(String text, {int len = 10}) {
  final digest = sha256.convert(utf8.encode(text)).toString();
  return digest.substring(0, len > digest.length ? digest.length : len);
}

/// 一次诊断的归因键。
class DiagnosisFingerprint {
  const DiagnosisFingerprint({
    required this.chapterHash,
    required this.promptVersion,
    required this.ruleVersion,
    this.modelId,
    this.temperatureTier,
  });

  /// 章正文哈希（同一稿多次诊断 ⇒ 同值 ⇒ 可归组）。
  final String chapterHash;

  /// 观察/诊断提示词版本（= 钉值内容的哈希）。
  final String promptVersion;

  /// 判据面版本（[kDiagnosisRuleVersion]）。
  final String ruleVersion;

  /// 模型名（拿不到 ⇒ null，**不写假值**）。
  final String? modelId;

  /// 温度档（`standard/low/deep/off` 等；拿不到 ⇒ null）。
  final String? temperatureTier;

  static const String _unknown = 'unknown';

  /// 归组键（五维，缺失维按 `unknown` 参与）。
  ///
  /// 为什么要让 unknown 参与而不是排除：排除会让「未归因的轮次」散落成单例组，
  /// 读数看起来「每组只有 1 轮」，反而隐藏了噪声问题。
  String get key => [
    chapterHash,
    promptVersion,
    ruleVersion,
    modelId ?? _unknown,
    temperatureTier ?? _unknown,
  ].join('|');

  /// 五维是否齐（false ⇒ 该组结论只可作「同章同版本」读数，不可归因到模型/温度）。
  bool get attributionComplete => modelId != null && temperatureTier != null;

  Map<String, Object?> toJson() => {
    'chapterHash': chapterHash,
    'promptVersion': promptVersion,
    'ruleVersion': ruleVersion,
    if (modelId != null) 'modelId': modelId,
    if (temperatureTier != null) 'temperatureTier': temperatureTier,
  };
}

/// 由章正文 + 可选模型/温度档构造键。
///
/// [chapterText] 为空 ⇒ `chapterHash='no_chapter'`（未给正文的轮次单独成组，
/// 不与「有正文的同一章」混并）。
DiagnosisFingerprint buildDiagnosisFingerprint({
  required String? chapterText,
  String? modelId,
  String? temperatureTier,
}) {
  final chapter = chapterText?.trim() ?? '';
  return DiagnosisFingerprint(
    chapterHash: chapter.isEmpty ? 'no_chapter' : shortHashOf(chapter, len: 12),
    promptVersion: shortHashOf(kEditorObservationSkillContent),
    ruleVersion: kDiagnosisRuleVersion,
    modelId: modelId,
    temperatureTier: temperatureTier,
  );
}

/// 一次诊断的读数行（仓储读出后交给 [groupDiagnoses]）。
class DiagnosisRun {
  const DiagnosisRun({
    required this.messageId,
    required this.timestamp,
    required this.syndromeIds,
    this.fingerprint,
  });

  final String messageId;
  final int timestamp;

  /// 本轮报出的症候 id 集合（空轮也算一轮：空轮是「这轮没发现问题」的样本，
  /// 丢掉它会让交集虚高）。
  final Set<String> syndromeIds;

  /// 归因键（v52 之前的历史行为 null ⇒ 单独归入 `legacy` 组）。
  final DiagnosisFingerprint? fingerprint;
}

/// 同指纹的一组诊断读数。
class DiagnosisGroup {
  const DiagnosisGroup({
    required this.key,
    required this.runs,
    required this.stable,
    required this.oneOff,
    required this.attributionComplete,
  });

  /// 五维键（历史行 = `legacy`）。
  final String key;

  /// 组内轮次（按 timestamp 升序）。
  final List<DiagnosisRun> runs;

  /// **每轮都报出**的症候 id（W-18 里的「交集」）。
  final Set<String> stable;

  /// **只出现过一次**的症候 id（噪声候选，产品上应标注而不是当结论）。
  final Set<String> oneOff;

  final bool attributionComplete;

  int get runCount => runs.length;

  /// 组内并集条数（W-18 读数的分母侧）。
  Set<String> get union => {for (final r in runs) ...r.syndromeIds};
}

/// 按指纹归组，并算出「交集（stable）/ 只出现一次（oneOff）」。
///
/// 只做归组与读数，不产生新结论、不调模型、不写库。
List<DiagnosisGroup> groupDiagnoses(Iterable<DiagnosisRun> runs) {
  final byKey = <String, List<DiagnosisRun>>{};
  for (final r in runs) {
    final key = r.fingerprint?.key ?? 'legacy';
    (byKey[key] ??= <DiagnosisRun>[]).add(r);
  }
  final groups = <DiagnosisGroup>[];
  for (final entry in byKey.entries) {
    final list = [...entry.value]
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final first = list.first;
    var stable = {...first.syndromeIds};
    final seen = <String, int>{};
    for (final r in list) {
      stable = stable.intersection(r.syndromeIds);
      for (final id in r.syndromeIds) {
        seen[id] = (seen[id] ?? 0) + 1;
      }
    }
    final oneOff = {
      for (final e in seen.entries)
        if (e.value == 1) e.key,
    };
    groups.add(
      DiagnosisGroup(
        key: entry.key,
        runs: list,
        stable: stable,
        oneOff: oneOff,
        attributionComplete: first.fingerprint?.attributionComplete ?? false,
      ),
    );
  }
  groups.sort((a, b) => b.runs.length.compareTo(a.runs.length));
  return groups;
}
