// ─────────────────────────────────────────────────────────────
// 诊断协议「可选 string[]」安全读 —— 唯一定义源（T-20261219-21）
//
// 为什么单独成文件：parser（分块链）与 validator（合并链）是同一条链路的两个
// 入口，本字段两边都要读；各写一份会漂移，塞进任一方又要互相 import（新依赖边
// + 可能成环）。两端都 700+ 行、R-019 文件级只给每批 +7 行容差，两处各加 12 行
// 必然顶穿 ⇒ 按 `.ai/STATE.md §六` 登记后独立成文件，两端共用一份。
// ─────────────────────────────────────────────────────────────

/// 可选 `string[]` 字段的安全读（缺键 / 非数组 / 空数组 / 含非 String ⇒ null）。
///
/// 与 `_validateStringList`（必填，坏值 ⇒ 拒绝整块）**刻意相反**：这是展示用的
/// 可选字段，畸形项不该毁掉整轮诊断；但也**不许**「挑好的留下」—— 部分可读会把
/// 「模型给了 3 条、其中 1 条坏」伪装成「给了 2 条」，属缺失即伪造的同族，
/// 故一坏即整块不出。去空串后为空亦按 null（空列表与缺键同义，渲染面不造空区）。
List<String>? parseOptionalStringList(Map<String, dynamic> obj, String key) {
  final raw = obj[key];
  if (raw is! List || raw.isEmpty) return null;
  if (raw.any((e) => e is! String)) return null;
  final items = raw
      .cast<String>()
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  return items.isEmpty ? null : items;
}
