// ─────────────────────────────────────────────────────────────
// GrowthDetailPage — 成长详情页（用户级能力画像详情）
//
// 视觉规范（月色竹青，对齐 GrowthPage）：
//   AppBar       #F7F8F6 + 48dp + 深字 #2D3142
//   Scaffold 背景 #F7F8F6
//   卡片         #F2F4F2 + 左侧 4dp 竹青色条
//   时间线       左侧 2dp 竹青竖线 + 8dp 圆点
//
// 布局：
//   1. 能力画像卡片：ProficiencyRing + 认知风格 + 总会话数
//   2. 症候分布列表：按教学状态分组（练习中/待诊断/巩固中/已掌握，批次 48 对齐 RN）
//   3. 诊断历史时间线：按 timestamp DESC
//
// 空状态：暂无诊断数据（图标 + 文本）
//
// 架构（R-019 真分解）：本文件仅保留页面宿主 [GrowthDetailPage] 与其
// State（生命周期 + 装配）。内容/导航/原子组件已拆为独立文件：
//   - growth_detail_content.dart       内容主体（纯渲染 StatelessWidget）
//   - growth_detail_nav.dart           导航动作（GrowthDetailNavigator）
//   - growth_detail_labels.dart        展示文案顶层纯函数
//   - growth_detail_overview.dart      写作总览组件
//   - growth_detail_timeline.dart      诊断历史时间线
//   - growth_detail_style_sheet.dart   风格纠正弹层
//   - growth_detail_widgets.dart       通用原子组件
//   - growth_detail_error_view.dart    错误态视图
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/app_palette.dart';
import '../../providers/growth_providers.dart';
import 'growth_detail_content.dart';
import 'growth_detail_error_view.dart';
import 'growth_detail_nav.dart';

/// 成长详情页
class GrowthDetailPage extends ConsumerStatefulWidget {
  const GrowthDetailPage({super.key});

  @override
  ConsumerState<GrowthDetailPage> createState() => _GrowthDetailPageState();
}

class _GrowthDetailPageState extends ConsumerState<GrowthDetailPage> {
  @override
  void initState() {
    super.initState();
    // T-20261201-02 D1-a：**冷启动兜底**，而非无条件强制 reload。
    //
    // 原实现每次 push 都无条件 `loadGrowthData()`（共用同一
    // `growthStoreProvider`）⇒「进详情看到新数字 → 按返回主页跳回旧数字」。
    // 修法不能是「整个删掉」：详情页有**不经过成长 Tab 的直达入口**
    // （chat_messages_controller.dart:43、writing_coach_panel_message_list.dart
    // :312/:319 —— 共 **3 处 `push`**；另 chat 侧两个方法
    // `handleViewProfile` / `handleOpenGrowth` 委托复用 `:43`，不另计）。
    // 那些路径下 store 从未加载，删掉加载即永久转圈。
    //
    // ⚠️ **不要**把 `app_router.dart:382` 的 `onOpenDetail` 算进来：那是
    // `context.go` 且在成长 Tab 的 Branch C 内，属 Tab 路径（store 已加载）。
    // 口径错误记录：本条注释曾在「3 处」↔「4 处」之间来回改过两次 ——
    // 成因是「数跳转点」与「数 `push` 语句」两个口径混用。
    // **判据（含可复制命令与期望值）见台账 §九 订正一**，本文件不重复写字面串：
    // 那段 grep 命令本身会匹配到写它的这行注释（自指污染 +1）——
    // 已实测：把命令写进本文件后，判据读数从 3 变 4，且带 `context.` 前缀
    // 也救不了（命令的字面串里天然含该前缀）。
    // ⇒ **可执行的判据不许放在被它扫描的树里**。这正是台账 §九 那条命令
    //   要求带 `context.` 前缀的真实原因，不是防 `getIt` 形态漏网。
    //
    // 判据取「从未发起过加载」（`store.hasRequestedLoad == false`），
    // **不是** `profile == null`，也**不是** `!isLoading && error == null`：
    //
    //   `GrowthState` 构造默认 isLoading=true，`loadGrowthData()` 首行也置
    //   isLoading=true ⇒「从未加载」与「正在加载」在 state 上结构完全相同
    //   （isLoading=true, profile=null, error=null）。只靠公共字段区分不出这两者：
    //     · 若判 `profile == null`：error 态会重试（违背「重试是用户动作」），
    //       加载中也会再发一次请求 ⇒ 11 项 Future.wait 被打两遍。
    //     · 若判 `!isLoading && error == null && profile == null`：冷启动
    //       （isLoading=true）反而不兜底 ⇒ 三个直达入口永久停在加载圈
    //       （实测：该判据下 growth_detail_page_test 20/20 全红，
    //       失败形态为 `pumpAndSettle timed out`）。
    //   ⇒ 语义只能落在 store 层的单调标志位上，见 GrowthStore.hasRequestedLoad。
    //
    // 三态由此闭合：成功→已发起，不 reload；失败→已发起，不 reload（用户点
    // body 内按钮重试）；加载中→已发起，不 reload（等这一轮落地）；
    // 冷启动→未发起，补一次加载。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final store = ref.read(growthStoreProvider.notifier);
      if (!store.hasRequestedLoad) {
        store.loadGrowthData();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(growthStoreProvider);
    final navigator = GrowthDetailNavigator(ref);

    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        title: const Text('能力画像'),
        backgroundColor: context.palette.background,
        foregroundColor: context.palette.textPrimary,
        toolbarHeight: 48,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, size: 22),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/growth'),
          tooltip: '返回',
        ),
      ),
      body: state.isLoading
          ? Center(
              child: CircularProgressIndicator(color: context.palette.primary),
            )
          : state.error != null
          ? GrowthErrorView(
              error: state.error!,
              onRetry: () =>
                  ref.read(growthStoreProvider.notifier).loadGrowthData(),
            )
          : GrowthDetailContent(
              state: state,
              onOpenProgressDetail: () => navigator.openProgressDetail(context),
              onOpenStyleCorrection: () =>
                  navigator.openStyleCorrection(context),
            ),
    );
  }
}
