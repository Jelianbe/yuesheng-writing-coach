// ─────────────────────────────────────────────────────────────
// app_routes — 路由名称常量（独立叶子模块 · config 层）
//
// 独立成文件的原因（R-020 循环依赖零容忍）：
//   路由常量被 router 与 widgets 双向消费。若常量留在 app_router.dart，
//   widget 为取常量被迫 import 整个 router，而 router 又必须 import
//   widget 页面类型 → 形成 app_router ↔ widgets/* 循环依赖。
//   独立成文件后，本模块不 import 任何业务模块，是纯叶子节点。
//
// 2026-12-22 T-20261222-01（小口子批）：原住 lib/router/app_routes.dart。
// widgets→router 是反向边（ADR-0026 基线违例：fact_batch_card.dart 只取
// AppRoutes.characters）⇒ 纯常量叶子归 config 层（全层可读），仍零 import。
// ─────────────────────────────────────────────────────────────

/// 路由名称常量
class AppRoutes {
  static const String bookshelf = '/bookshelf';
  static const String writing = '/';
  static const String growth = '/growth';
  static const String growthDetail = '/growth-detail';
  static const String chat = '/chat';
  static const String manuscriptDetail = '/manuscript-detail';
  static const String writingChapter = '/writing/:chapterId';
  static const String settings = '/settings';
  static const String appendChapters = '/append-chapters';
  static const String projectSettings = '/project-settings';
  static const String progressDetail = '/progress-detail';
  static const String chapterRecycleBin = '/chapter-recycle-bin';

  /// C78 批次3：角色页（FR-10 提示卡深链入口；写作页 ⋮ 菜单走 Navigator.push）
  static const String characters = '/characters';

  /// W1 批次：世界观设定页（写作页 ⋮ 菜单「世界观」入口，走 context.push）
  static const String worlds = '/worlds';

  /// 互链批次：角色/世界观详情页（互链区块跳转用，走 context.push + extra）
  static const String characterDetail = '/setting-link-character-detail';
  static const String worldDetail = '/setting-link-world-detail';

  /// 标签批次后续：全稿标签总览页（设定库入口）
  static const String settingTagOverview = '/setting-tag-overview';

  /// 大纲结构化批次：大纲实体详情页（互链承载；标签克制不纳入）
  static const String outlineDetail = '/setting-outline-detail';

  /// ADR-C122：诊断资料区（成长页「教学资料」入口）
  /// 列表页 / 症候详情页（详情带 :id 参数 + extra 传 SyndromeLearnerNote）
  static const String diagnosticReference = '/diagnostic-reference';
  static const String syndromeLearnerDetail = '/syndrome-learner-detail/:id';

  /// 免费获取 API Key 引导页（API 配置子页入口）
  static const String freeTierGuide = '/settings/free-tier-guide';

  /// API 配置子页（设置页 API 卡的「添加 / 编辑 API 配置」入口）
  /// 表单整块在此页：设置页首屏在 360x640 竖屏下放不下主 CTA。
  static const String apiConfig = '/settings/api-config';

  /// 独立核对（验证层）三键配置子页（设置页末尾 SectionCard 入口）
  /// 与 apiConfig 同构：表单整块在独立子页，顶层路由非 shell 内。
  static const String verificationConfig = '/settings/verification-config';
}
