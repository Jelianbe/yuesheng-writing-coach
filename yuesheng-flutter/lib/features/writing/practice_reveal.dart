// ─────────────────────────────────────────────────────────────
// practice_reveal — 教练面板消息列表自动滚动监听
//
// T-20261205-09：点建议卡「开始练习」后 activePracticeTask 由 null 变为
// 非 null，练习卡作为 ListView 尾部 item 追加；旧监听只看 messages.length，
// 练习卡出现不新增消息 ⇒ 不触发滚动 ⇒ 新卡在视口之外，用户像素级看不到。
// 本模块在保持原「消息条数变化滚到底」行为不变的前提下，补一条
// 「任务出现即滚到底」的监听。
//
// R-019：独立文件、依赖经参数显式注入（ref / chapterId / scrollController），
// 不隐式依赖宿主 State 私有成员。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/chat_store.dart';
import '../../providers/practice_providers.dart';
import 'writing_coach_panel_store.dart' show writingCoachStoreProvider;

/// 把面板消息列表滚到底部（postFrame + hasClients 守卫）。
void _scrollListToBottom(ScrollController controller) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (controller.hasClients) {
      controller.jumpTo(controller.position.maxScrollExtent);
    }
  });
}

/// 注册面板自动滚动监听：
/// ① 消息条数变化 → 滚到底（原行为，未改）；
/// ② activePracticeTask 由 null 变为非 null → 滚到底，保证新出现的练习卡
///    落在视口内。仅在值真正发生 null→非 null 跃迁时触发，避免每帧滚动。
void listenCoachPanelAutoScroll({
  required WidgetRef ref,
  required String chapterId,
  required ScrollController scrollController,
}) {
  ref.listen<ChatState>(writingCoachStoreProvider(chapterId), (previous, next) {
    if (previous?.messages.length != next.messages.length) {
      _scrollListToBottom(scrollController);
    }
  });

  ref.listen<PracticeState>(practiceStoreProvider, (previous, next) {
    final hadTask = previous?.activePracticeTask != null;
    final hasTask = next.activePracticeTask != null;
    if (!hadTask && hasTask) {
      _scrollListToBottom(scrollController);
    }
  });
}
