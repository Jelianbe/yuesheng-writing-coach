// v52 归组读数的**存/读**两端（`T-20261211-*` · 同指纹归组）。
//
// 为什么不在 `diagnosis_repository.dart` 里做：那份文件已 1024 行，R-019 文件级
// 容差按 1%/批封顶 10 行，往里塞归组读写必红。归组是**读数**（只服务审计面与
// 日志），不是诊断主链判定 ⇒ 独立成文件，仓储只留一行「写入原始 id」的调用。
//
// 两边都不上屏：README 口径同 `diagnosis_fingerprint.dart` —— 把「只出现一次的
// 项」在面板上标成噪声属另一张卡，本批不偷做 UI。
import 'dart:convert';

import '../data/repositories/diagnosis_repository.dart';
import 'diagnosis_fingerprint.dart';

/// 本轮**原始**症候 id 列表（JSON string[]，NO_OP 过滤**之前**）。
///
/// 为什么不能用 `syndromes` 列：`commitDiagnosis` 会按 NO_OP 丢掉「与上一轮同
/// severity 的症候」，存下来的行不是这一轮完整结论；用它算交集会把「稳定复现」
/// 算成消失（把真稳定判成 oneOff）。
String rawSyndromeIdsOf(List<Map<String, dynamic>> syndromes) => jsonEncode([
  for (final s in syndromes)
    if ((s['syndrome_id'] as String?)?.trim().isNotEmpty ?? false)
      s['syndrome_id'],
]);

/// 读本会话全部诊断轮次（归因键 + 症候 id 集合），交给 `groupDiagnoses` 归组。
///
/// 只读、不写、不调模型、不改判定。v52 之前的存量行六列为 NULL ⇒ 归入 `legacy`
/// 组，**不回头猜它们用的是哪版提示词**。
Future<List<DiagnosisRun>> readDiagnosisRuns(
  DiagnosisRepository repo,
  String sessionId,
) async {
  final rows = await repo.listDiagnosisHistory(sessionId);
  return [
    for (final row in rows)
      DiagnosisRun(
        messageId: row.messageId,
        timestamp: row.timestamp,
        syndromeIds:
            _idsOf(row.rawSyndromeIds) ?? _idsOf(row.syndromes) ?? const {},
        fingerprint: row.chapterHash == null
            ? null
            : DiagnosisFingerprint(
                chapterHash: row.chapterHash!,
                promptVersion: row.promptVersion ?? 'unknown',
                ruleVersion: row.ruleVersion ?? 'unknown',
                modelId: row.modelId,
                temperatureTier: row.temperatureTier,
              ),
      ),
  ];
}

/// 从一段 TEXT 里取非空 `syndrome_id`。
///
/// 两种形状都要认：
/// - `raw_syndrome_ids` = **JSON string[]**（`["S001","S003"]`，v52 新列）；
/// - `syndromes` = **`Syndrome[]`**（`[{"syndrome_id":"S001",...}]`，存量列）。
/// 解析失败 / 空串 ⇒ null（让调用方换下一个来源，不拿空集冒充「本轮无症候」）。
Set<String>? _idsOf(String? raw) {
  final text = raw?.trim();
  if (text == null || text.isEmpty) return null;
  try {
    final decoded = jsonDecode(text);
    if (decoded is! List) return null;
    final ids = <String>{};
    for (final item in decoded) {
      final id = switch (item) {
        String s => s,
        Map<dynamic, dynamic> m => m['syndrome_id'] as String?,
        _ => null,
      };
      if (id != null && id.trim().isNotEmpty) ids.add(id);
    }
    return ids;
  } catch (_) {
    return null;
  }
}
