// DiagnosisRowViews — diagnosis 行视图 DTO 与装配纯函数
// （T-20261215-04 批 2 真分解，自 `diagnosis_repository.dart` 逐字搬出）
//
// 搬出内容：
//   - `ActiveProblemView`（原宿主导出视图 DTO）
//   - `SyndromeFlatEntry`（原宿主导出扁平条目 DTO）
//   - `buildTopSyndromes`（原宿主私有 `_buildTopSyndromes`，去下划线化，仅改名）
//   - `groupActiveProblems` / `toActiveProblemView`（原宿主私有方法，去下划线化）
//
// 为什么独立文件：这组只做「DB row → 展示 DTO」的字段映射与分组排序，不读任何
// `_db` / 实例状态，与 drift 查询 / 事务写正交（真分解 = 独立库 + 显式依赖）。
//
// 依赖方向：只 import `../database/database.dart`（ActiveProblem）与
// `../../types/syndrome_name_resolver.dart`（resolveSyndromeName 注入点）；
// **绝不 import `diagnosis_repository.dart`** ⇒ 无环。
// ★ 边界复位批（2026-12-18）：原先直接 import `services/syndrome_registry.dart`
//   取 `syndromeNameOf`（数据层拖入症候知识库编译单元、违反 data↛services）。
//   现改为依赖倒置：数据层只调注入点，实现在 services 层、由 main.dart 注入。
// 宿主 `import` + `export 'diagnosis_row_views.dart';` ⇒ 既有
// `import '.../diagnosis_repository.dart'` 取 ActiveProblemView / SyndromeFlatEntry
// 的调用方零改动。
//
// 等价值矩阵：test/data/repositories/t20261216_04_diagnosis_repository_matrix_test.dart。
import '../database/database.dart';
import '../../types/syndrome_name_resolver.dart';

/// 活跃问题视图（复刻 listActiveProblems 返回类型）
class ActiveProblemView {
  final String syndromeId;
  final String syndromeName;
  final String severity;
  final String confirmationStatus;
  final String? teachingState; // v19 教学状态机持久化
  final int? confirmedAt;

  /// Evidence confidence (Part B); weak + unconfirmed -> excluded from teaching injection/focus.
  final double? evidenceConfidence;

  /// ★ 治理续批第二批（2026-10-20 · R-027 批准）：形态要素 (a) —— 成段事实条数。
  /// null = 无形态证据（存量行 / 非量形式症候）⇒ 资格闸 v2 按 v1 行为处理。
  final int? formFactCount;

  /// ★ 治理续批第二批（2026-10-20 · R-027 批准）：形态要素 (b) —— 结构标记。
  final String? formStructure;

  ActiveProblemView({
    required this.syndromeId,
    required this.syndromeName,
    required this.severity,
    required this.confirmationStatus,
    this.teachingState,
    this.confirmedAt,
    this.evidenceConfidence,
    this.formFactCount,
    this.formStructure,
  });
}

/// 症候扁平条目（复刻 SyndromeFlatEntry）
class SyndromeFlatEntry {
  final String syndromeId;
  final String syndromeName;
  final String severity;
  final int timestamp;
  final String sessionId;
  SyndromeFlatEntry({
    required this.syndromeId,
    required this.syndromeName,
    required this.severity,
    required this.timestamp,
    required this.sessionId,
  });
}

/// 按 L3>L2>L1 排序 active 取前 3，转 JSON-friendly map。
/// 抽离自 _updateDiagnosisSummary（ADR-C73 §4：原 51 行超 R-019 硬上限）。
List<Map<String, dynamic>> buildTopSyndromes(List<ActiveProblem> active) {
  active.sort((a, b) {
    const order = {'L3': 0, 'L2': 1, 'L1': 2};
    return (order[a.severity] ?? 3).compareTo(order[b.severity] ?? 3);
  });
  return active.take(3).map((p) {
    return {
      'syndrome_id': p.syndromeId,
      // D-W1：不信用库内 syndrome_name（v46 只归一 id 未动 name，
      // 存量行 id/name 可能错配），统一由注入的解析钩子（实现=注册表）按 id 反查。
      'name': resolveSyndromeName(p.syndromeId) ?? p.syndromeName,
      'severity': p.severity,
    };
  }).toList();
}

/// 跨会话聚合 active_problem 行的公共收口：group by syndrome_id 取最新
/// （[rows] 须已按 created_at DESC），转视图并按 severity DESC（L3>L2>L1）排序。
///
/// 批次 A：由 [listAllActiveProblems] 抽出，与书籍级版本
/// [listActiveProblemsForManuscript] 共用（R-019：原方法拆分）。
List<ActiveProblemView> groupActiveProblems(List<ActiveProblem> rows) {
  final grouped = <String, ActiveProblem>{};
  for (final r in rows) {
    // 先到者即最新（rows 已按 created_at DESC）
    grouped.putIfAbsent(r.syndromeId, () => r);
  }
  const order = {'L3': 0, 'L2': 1, 'L1': 2};
  return grouped.values.map(toActiveProblemView).toList()..sort(
    (a, b) => (order[a.severity] ?? 3).compareTo(order[b.severity] ?? 3),
  );
}

/// active_problem 行 → 视图（批次 A：抽出以消除重复映射）。
/// D-W1：syndromeName 统一由注入的解析钩子（实现=注册表）按 id 反查，不信用库内字段
/// （v46 只归一 id 未动 name，存量行 id/name 可能错配）。
ActiveProblemView toActiveProblemView(ActiveProblem r) => ActiveProblemView(
  syndromeId: r.syndromeId,
  syndromeName: resolveSyndromeName(r.syndromeId) ?? r.syndromeName,
  severity: r.severity,
  confirmationStatus: r.confirmationStatus,
  teachingState: r.teachingState,
  evidenceConfidence: r.evidenceConfidence,
  confirmedAt: r.confirmedAt,
  formFactCount: r.formFactCount,
  formStructure: r.formStructure,
);

/// T-20261214-01：已移除症候聚合视图（按 syndrome_id 去重，跨会话）。
class RemovedSyndromeView {
  final String syndromeId;
  final String syndromeName;
  final int removedAt;
  final int sessionCount;

  const RemovedSyndromeView({
    required this.syndromeId,
    required this.syndromeName,
    required this.removedAt,
    required this.sessionCount,
  });
}
