// diagnosis_history_probe — 诊断历史探测（T-20261214-02 第一步接线）
//
// 为什么是 extension 而不是在 [DiagnosisRepository] 上加方法：
// 宿主 `diagnosis_repository.dart` 已 1053 行、贴近 R-019 文件级上限（基线 1045、
// 容差 10 ⇒ 阈值 1055），任何往宿主里加行的改动都会把下一批变更堵在文件门禁上。
// 本探测复用 `listAllDiagnosisHistory`（唯一的含 replaced 入口），不新增查询实现、零改动宿主。
//
// 语义：本会话是否已有诊断历史（含 replaced）；查询异常 ⇒ null（未知 ≠ false），
// 不把降级压成「明确没有」。T-20261214-02 第二步按舰长批改口径为「诊过就算」。
import 'diagnosis_repository.dart';

extension DiagnosisHistoryProbe on DiagnosisRepository {
  /// 本会话是否诊过（含 status='replaced'）；查询抛错 ⇒ null。
  Future<bool?> hasPriorDiagnosis(String sessionId) async {
    try {
      return (await listAllDiagnosisHistory(sessionId)).isNotEmpty;
    } catch (_) {
      return null;
    }
  }
}
