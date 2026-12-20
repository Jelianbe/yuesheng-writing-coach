// ─────────────────────────────────────────────────────────────
// protocol_block_strip — 展示文本的**协议块剥离唯一实现**（T-20261220-04 B2）
//
// 背景：模型回复里夹带 5 族协议块（原始 JSON 绝不能进用户可见文本 /
// 落库文本）。剥离动作此前在 `DiagnosisFlowHandler` 里被抄了两份同构五步链
// （`_stripProtocolBlocks` 与 `_persistOutlineAndStrip`），两处必须"手工同步"
// —— ADR-C105 A1 就是这么漏的：一处补了 TRAINING 另一处没补，用户看见原始 JSON。
//
// 归一后本函数是唯一五步链；两条链路都调它，「漏同步」这件事在结构上不存在。
//
// ★ 新增协议块族时必须同步**三处**（本函数只是其中之一）：
//   ① 本函数（展示文本剥离）
//   ② `chat_service.dart` 的流式拦截清单 + `_kMaxStreamMarkerLen`
//   ③ `teacher_service.dart` 的教师二次流累积器与收尾剥离
//
// 顺序不是任意的：与旧实现逐字节对齐（diagnosis 放最后 = 其块内可能含别的
// 标记文本，先剥外层再做诊断块兜底）。改动顺序须跑
// `test/services/protocol_block_strip_diff_test.dart` 的差分对拍。
// ─────────────────────────────────────────────────────────────

import 'chat_training_parser.dart' show stripTrainingBlock;
import 'diagnosis_parser.dart' show stripDiagnosisBlock;
import 'fact_parser.dart' show stripFactBlock;
import 'genui_parser.dart' show stripGenuiBlock;
import 'outline_parser.dart' show stripOutlineBlock;

/// 剥掉全部已知协议块，返回用户可见文本。
///
/// 各族的剥离口径（无起标记原样 / 半截块截断 / 完整块移除 / 多块循环）
/// 由各自 `strip*Block` 定义，本函数只负责**顺序**与**覆盖**。
String stripAllProtocolBlocks(String rawText) {
  var cleaned = stripOutlineBlock(rawText);
  cleaned = stripFactBlock(cleaned);
  cleaned = stripGenuiBlock(cleaned);
  cleaned = stripTrainingBlock(cleaned);
  return stripDiagnosisBlock(cleaned);
}
