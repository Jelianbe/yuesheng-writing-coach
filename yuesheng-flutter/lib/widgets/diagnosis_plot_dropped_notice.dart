// ─────────────────────────────────────────────────────────────
// 剧情层「另有 N 条被挡下」告知（2026-12-25，回执 §二十六）
//
// 现场：16 跑漂移实验里有一跑，27 条观察引文只有 4 条逐字命中本章正文，
// 剧情层被剔到只剩 1 条 —— 屏上只有「风格特征 1」，一个字都没说被挡下了 8 条。
// 空态分支本就有「本章 N 条观察未通过引文校验」，但**只要还剩下 1 条**就静默。
// 用户会把「有但没进来」读成「本章就这一个现象」，与「生成中说暂无」同族。
//
// 为什么单独成文件：卡体与详情外壳都已贴着 R-019 的 500 行线，文案成形是
// 独立职责（只吃 payload 两个计数），放这里两处共用，也让改文案只碰一处。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../services/payloads/diagnosis_summary_card_payload.dart';
import '../theme/app_typography.dart';

/// 卡体：条目非空但有观察被挡下（与两个空态 Key 分置，语义不同）。
const Key kPlotDroppedNoticeKey = Key('plot-observation-dropped');

/// 详情面板：同口径（两处必须同时存在，否则卡与详情互相拆台）。
const Key kDetailPlotDroppedKey = Key('detail-plot-dropped');

/// 被挡下的条数告知文案；两计数皆 0 ⇒ null（不渲染）。
///
/// 2026-12-25（回执 §二十六）：16 跑里 P002/剧情层都出现过「被挡下但不说」。
/// 空态有「本章 N 条…」，非空时补「另有 N 条…」——「另有」是为了不与上面
/// 已显示的条目数打架。
///
/// 2026-12-27（任务单第 4 件）：只说数量等于让作者猜。改成「挡它的那道闸说了什么」——
/// 引文闸＝正文里找不到原句；可数闸＝现象句没写清次数或位置。只改说法，不动任何判据。
String? droppedObservationNoticeOf(DiagnosisSummaryCardPayload payload) {
  final unbacked = payload.unbackedObservationCount;
  final rejected = payload.rejectedObservationCount;
  if (unbacked <= 0 && rejected <= 0) return null;
  // 学员可读口径（批 D）：不甩工程闸门术语（引文/逐字命中/可数闸）。
  const quote = '条观察依据不足';
  const count = '条观察说得不够具体';
  if (unbacked > 0 && rejected > 0) {
    return '另有 $unbacked $quote、$rejected $count，这次先不计入判断';
  }
  return unbacked > 0
      ? '另有 $unbacked $quote，这次先不计入判断'
      : '另有 $rejected $count，这次先不计入判断';
}

/// 空态口径：本章观察全被挡下（与「另有」非空态区分）；卡体与详情共用。
String unbackedLine(int count) => '本章有 $count 条观察依据不足，这次先不计入';

/// 卡体插入点（放在三档计数行之后）。
Widget plotDroppedNotice(
  BuildContext context,
  DiagnosisSummaryCardPayload payload,
) => _notice(context, payload, kPlotDroppedNoticeKey);

/// 详情面板插入点（放在三档分组之后，间距略大）。
Widget detailDroppedNotice(
  BuildContext context,
  DiagnosisSummaryCardPayload payload,
) => _notice(
  context,
  payload,
  kDetailPlotDroppedKey,
  padding: const EdgeInsets.only(top: AppSpacing.sm),
);

Widget _notice(
  BuildContext context,
  DiagnosisSummaryCardPayload payload,
  Key key, {
  EdgeInsetsGeometry padding = const EdgeInsets.only(top: AppSpacing.xxs),
}) {
  final notice = droppedObservationNoticeOf(payload);
  if (notice == null) return const SizedBox.shrink();
  return Padding(
    padding: padding,
    child: Text(notice, key: key, style: context.text.caption),
  );
}
