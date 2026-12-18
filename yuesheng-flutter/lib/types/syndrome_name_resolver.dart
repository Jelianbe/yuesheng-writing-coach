// ─────────────────────────────────────────────────────────────
// SyndromeNameResolver — 症候显示名解析钩子（依赖倒置）
//
// 边界复位批（2026-12-18）：`data/repositories/diagnosis_repository.dart`、
// `diagnosis_restore_ops.dart`、`diagnosis_row_views.dart` 原先直接
// `import 'services/syndrome_registry.dart'` 取 `syndromeNameOf`——数据层
// 拖入整份症候知识库编译单元，是分层倒置（data 不得依赖 services）。
//
// 现在反过来：数据层只依赖本文件声明的**函数类型 + 一个注入点**；
// 实现在上层（`services/syndrome_registry.dart` 的 `syndromeNameOf`），
// 由装配层（`main.dart`）在启动时注入。
//
// 未注入时 `resolveSyndromeName` 返回 null，调用方按既有写法回退到
// 库内持久化的 `syndrome_name`（不猜名、不抛错 —— 与 `syndromeNameOf`
// 对「未知 ID」的语义一致）。
// ─────────────────────────────────────────────────────────────

/// 症候 ID → 显示名；未知 ID 返回 null。
typedef SyndromeNameResolver = String? Function(String? syndromeId);

SyndromeNameResolver? _installed;

/// 注入实现（装配层调用；重复调用以后者为准）。
void installSyndromeNameResolver(SyndromeNameResolver resolver) {
  _installed = resolver;
}

/// 取症候显示名；未注入或未知 ID 均返回 null。
///
/// 数据层只依赖本函数，不 import 症候知识库。
String? resolveSyndromeName(String? syndromeId) => _installed?.call(syndromeId);
