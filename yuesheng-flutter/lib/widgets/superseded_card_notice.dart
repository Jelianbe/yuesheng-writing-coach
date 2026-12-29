// ─────────────────────────────────────────────────────────────
// superseded_card_notice — 旧诊断卡可辨识标（批 C · 对话诊断区块整治）
//
// 背景：同章重跑时 diagnosis_results 旧行已标 status='replaced'（12-12 口径），
// 但消息流里的旧诊断汇总卡 / 旧建议卡没有失效标记 —— 用户往上翻会看到多份
// 长得一样的「当前有效」卡，分不清哪份是新的。
//
// 做法：不改 messages 表结构、不删历史行；卡片渲染层按 payload 里的关联 id
// 查一次库，旧卡首行给一条安静提示「更早一次的结果，已被后面的重跑取代」。
// 查不到 / 查询失败一律不显示（fail-open，不误标）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../theme/app_typography.dart';
import '../providers/app_providers.dart';

/// 这张卡对应的诊断是否已被后续重跑取代（true = 旧版）。
///
/// [kind]：`diagnosis`（汇总卡，id = payload.diagnosisId 即主诊断消息 id）
/// 或 `suggestion`（建议卡，id = payload.suggestionId，经 teacher_suggestion.message_id
/// 关联到同一轮诊断）。只认 `status = 'replaced'`，其余（confirmed / 空）都不算。
final isSupersededCardProvider = FutureProvider.autoDispose
    .family<bool, ({String kind, String id})>((ref, key) async {
      if (key.id.isEmpty) return false;
      final db = ref.read(appDatabaseProvider);
      final sql = key.kind == 'diagnosis'
          ? "SELECT 1 AS hit FROM diagnosis_results "
                "WHERE message_id = ? AND status = 'replaced' LIMIT 1"
          : "SELECT 1 AS hit FROM teacher_suggestion ts "
                "JOIN diagnosis_results dr ON dr.message_id = ts.message_id "
                "WHERE ts.id = ? AND dr.status = 'replaced' LIMIT 1";
      try {
        final rows = await db
            .customSelect(sql, variables: [Variable.withString(key.id)])
            .get();
        return rows.isNotEmpty;
      } catch (_) {
        return false; // 查不了就不标（fail-open）
      }
    });

/// 旧卡顶部提示条；非旧卡返回空组件（不占位）。
class SupersededCardNotice extends ConsumerWidget {
  final String kind;
  final String id;

  const SupersededCardNotice({super.key, required this.kind, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var superseded = false;
    try {
      superseded =
          ref
              .watch(isSupersededCardProvider((kind: kind, id: id)))
              .valueOrNull ??
          false;
    } catch (_) {
      // 孤立组件测试可能未挂 ProviderScope：无库可查就不标（fail-open）。
      superseded = false;
    }
    if (!superseded) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(
        '这是更早一次的结果，已被后面的重跑取代，仅供对照。',
        key: const Key('superseded-card-notice'),
        style: context.text.caption,
      ),
    );
  }
}
