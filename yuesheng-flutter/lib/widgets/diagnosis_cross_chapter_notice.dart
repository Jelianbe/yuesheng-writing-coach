// ─────────────────────────────────────────────────────────────
// 跨章台账上屏（2026-12-26，今晚任务单第 1 件）
//
// 数据层 `cross_chapter_ledger.dart` 早已能把同一本书各章已落库的 `syndrome_id`
// 横向对齐，但屏上一直看不见 —— 「这本书的问题不止本章」是数据里已有、
// 用户看不到的一句。
//
// 两条口径（写成代码，不靠注释约束）：
//   1. **必须有分母**：`enoughChapters == false`（诊断过的章 < 2）时整行不渲染，
//      不是显示「0 章」、也不是说「本书没问题」；
//   2. **不新造结论**：文案只复述台账行（`describe()` 带「出现在第 N 章（k/K 章）」），
//      不加「系统性」「写作习惯」这类台账给不出的判断。
//
// 单独成文件同 `diagnosis_plot_dropped_notice.dart`：卡体与详情面板共用一处文案，
// 改口径只碰一个地方。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/diagnosis_style.dart' show sectionBarColor;
import '../services/cross_chapter_ledger.dart';
import '../theme/app_typography.dart';
import 'diagnosis_detail_sheet_parts.dart' show detailSectionTitle;

/// 卡面：跨章一行（与详情面板分置两个 Key，语义相同但位置不同）。
const Key kCrossChapterNoticeKey = Key('cross-chapter-notice');

/// 详情面板：跨章逐条。
const Key kDetailCrossChapterKey = Key('detail-cross-chapter');

/// 卡面最多列几个症候：再多就把一行撑成一段，剩下的用「另有 N 个」收口。
/// 详情面板不受此限（那里本来就是逐条列表）。
const int kCrossChapterNoticeMaxItems = 2;

/// 卡面文案；无台账 / 分母不足 / 无跨章条目 ⇒ null（整行不渲染）。
///
/// 文案逐字口径：`这本书的问题不止本章：P028 出现在第 1、2、3 章（3/3 章）`。
String? crossChapterNoticeOf(CrossChapterLedger? ledger) {
  if (ledger == null || !ledger.enoughChapters || ledger.recurring.isEmpty) {
    return null;
  }
  final total = ledger.diagnosedChapterCount;
  final shown = ledger.recurring.take(kCrossChapterNoticeMaxItems).toList();
  final body = shown.map((s) => s.describe(total)).join('；');
  final rest = ledger.recurring.length - shown.length;
  return '这本书的问题不止本章：$body${rest > 0 ? '；另有 $rest 个问题也跨章' : ''}';
}

/// 卡体插入点（放在剧情层之后、练习项之前）。
Widget crossChapterNotice(BuildContext context, CrossChapterLedger? ledger) {
  final text = crossChapterNoticeOf(ledger);
  if (text == null) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs),
    child: Text(text, key: kCrossChapterNoticeKey, style: context.text.caption),
  );
}

/// 详情面板插入点：列 `recurring` 全部条目，让用户能顺着章号回去看每章证据。
///
/// 分母不足 ⇒ null（面板上不留空段，也不写「仅一章无法比较」这种填空话）。
Widget? detailCrossChapterSection(
  BuildContext context,
  CrossChapterLedger? ledger,
) {
  if (ledger == null || !ledger.enoughChapters || ledger.recurring.isEmpty) {
    return null;
  }
  final total = ledger.diagnosedChapterCount;
  return Column(
    key: kDetailCrossChapterKey,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      detailSectionTitle(
        context,
        '跨章',
        '同一个问题出现在几章',
        accent: sectionBarColor(context.palette),
      ),
      const SizedBox(height: AppSpacing.sm),
      for (final s in ledger.recurring)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
          child: Text(s.describe(total), style: context.text.body),
        ),
      const SizedBox(height: AppSpacing.xxs),
      Text(
        '只统计已经诊断过的章（共 $total 章）；每一格都来自该章当轮的判词，'
        '该条引文当时已在该章正文里逐字命中。',
        style: context.text.caption,
      ),
    ],
  );
}
