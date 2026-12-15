// diagnosis_history_probe — 诊断历史探测（T-20261214-02 第一步接线）
//
// 为什么是 extension 而不是在 [DiagnosisRepository] 上加方法：
// 宿主 `diagnosis_repository.dart` 已 1053 行、贴近 R-019 文件级上限（基线 1045、
// 容差 10 ⇒ 阈值 1055），任何往宿主里加行的改动都会把下一批变更堵在文件门禁上。
// 本探测只读 `getLatestDiagnosis`，无新增状态、无新查询，落 extension 零改动宿主。
//
// 语义：本会话是否已有诊断历史；查询异常 ⇒ null（未知 ≠ false），不把降级压成
// 「明确没有」。本步只取数透传，回落策略（不再回落 N0_ENGAGE）属第二步判定表。
import 'diagnosis_repository.dart';

extension DiagnosisHistoryProbe on DiagnosisRepository {
  /// 本会话是否已有诊断历史：查最新有效诊断；查不到 ⇒ false，查询抛错 ⇒ null。
  Future<bool?> hasPriorDiagnosis(String sessionId) async {
    try {
      return (await getLatestDiagnosis(sessionId)) != null;
    } catch (_) {
      return null;
    }
  }
}
