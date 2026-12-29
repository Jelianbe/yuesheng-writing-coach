// ─────────────────────────────────────────────────────────────
// range_diagnosis_providers — 范围诊断在 chat 页的可见状态
//
// 只放一个 provider：当前这轮范围诊断的进度快照。卡面（`DiagnosisRangeCard`）
// 只订阅它，不自己算；跑完置 null 之前的最后一帧就是「总评」那一版。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/range_diagnosis_progress.dart';

/// 进行中/刚跑完的那一轮范围诊断（null = 卡面不出现）。
final rangeDiagnosisProgressProvider = StateProvider<RangeDiagnosisProgress?>(
  (_) => null,
);

/// 用户是否按了「先停在这里」（chat 页在启动时读它，每章后问一次）。
final rangeDiagnosisStopProvider = StateProvider<bool>((_) => false);

/// 跑批前的一次性告知（空书 / 选范围后放弃 / 章号不存在）：null = 不出现。
/// 这些结局不建 run，累加卡不会出现，故单列一句告知，不许静默吞掉。
/// 带 [sessionId]：切到别的会话时不把上一会话的告知挂到当前会话上。
final rangeDiagnosisNoticeProvider = StateProvider<RangeDiagnosisNotice?>(
  (_) => null,
);

/// 一条挂在底部横条的告知（归属某个会话）。
class RangeDiagnosisNotice {
  final String sessionId;
  final String message;

  const RangeDiagnosisNotice({required this.sessionId, required this.message});
}
