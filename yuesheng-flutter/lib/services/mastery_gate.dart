// C156：mastered/resolve 三条写回路径共用的掌握证据门。
import '../data/database/database.dart';
import '../data/repositories/training_result_repository.dart';
import 'decode_guard.dart';
import 'mastery_evidence.dart';

/// 只拦截 mastered，不迫使毕业；无自评、无记录、未装配或查询失败均放行。
class MasteryGate {
  final TrainingResultRepository? _repo;
  const MasteryGate(this._repo);

  Future<bool> canMaster(String sessionId, String syndromeId) async {
    final repo = _repo;
    if (repo == null) return true;
    try {
      final latest = await repo.queryLatestBySessionAndSyndrome(
        sessionId,
        syndromeId,
        limit: 1,
      );
      if (latest.isEmpty) return true;
      return masteryEvidenceSatisfiedFromRow(latest.first);
    } catch (e, st) {
      logSilentDegrade(
        operation: 'masteryEvidence',
        error: e,
        stack: st,
        category: 'general',
      );
      return true;
    }
  }
}

/// 无自评（三列皆空）→ true；有自评走解释/信心/近迁移三维门。
bool masteryEvidenceSatisfiedFromRow(TrainingResultRow row) {
  final hasExplanation = row.explanationText?.trim().isNotEmpty ?? false;
  final hasTransfer = row.transferText?.trim().isNotEmpty ?? false;
  if (row.confidenceRating == null && !hasExplanation && !hasTransfer) {
    return true;
  }
  final evidence = MasteryEvidence(
    explanation: ExplanationEvidence(
      validCount: countExplanationItems(row.explanationText),
    ),
    confidence: ConfidenceEvidence(rating: row.confidenceRating ?? 0),
    nearTransfer: NearTransferEvidence(scenarioCount: hasTransfer ? 1 : 0),
  );
  return evaluateMasteryEvidence(evidence).passed;
}

/// 按句号族/换行/分号切分，空段不计。
int countExplanationItems(String? text) {
  if (text == null) return 0;
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  return trimmed
      .split(RegExp(r'[。！？；\n;!?]'))
      .where((s) => s.trim().isNotEmpty)
      .length;
}
