// T-20261214-01：已移除症候恢复入口（教学资料页底部聚合条 + 子集页）
//
// 主列表保持原样，只由 removed_syndromes_ui 提供底部聚合条；跨会话按症候
// 去重聚合，点「恢复」调用 DiagnosisRepository.restoreSyndrome 并刷新。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_palette.dart';
import '../../data/repositories/diagnosis_repository.dart';
import '../../providers/app_providers.dart';

/// 教学资料页底部聚合条（零态/读库失败不渲染）。
class RemovedSyndromesEntryBar extends ConsumerStatefulWidget {
  const RemovedSyndromesEntryBar({super.key});

  @override
  ConsumerState<RemovedSyndromesEntryBar> createState() =>
      _RemovedSyndromesEntryBarState();
}

class _RemovedSyndromesEntryBarState
    extends ConsumerState<RemovedSyndromesEntryBar> {
  List<RemovedSyndromeView>? _removed;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    try {
      final list = await DiagnosisRepository(
        ref.read(appDatabaseProvider),
      ).listRemovedSyndromes();
      if (mounted) setState(() => _removed = list);
    } catch (_) {
      if (mounted) setState(() => _removed = null);
    }
  }

  Future<void> _openRemoved() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const RemovedSyndromesPage()),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final count = _removed?.length ?? 0;
    if (count == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Material(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: const Key('removed-syndromes-entry'),
          onTap: _openRemoved,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '已移除 $count 条 · 查看',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.palette.primary,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: context.palette.disabledText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 已移除问题子集页：逐条恢复。
class RemovedSyndromesPage extends ConsumerStatefulWidget {
  const RemovedSyndromesPage({super.key});

  @override
  ConsumerState<RemovedSyndromesPage> createState() =>
      _RemovedSyndromesPageState();
}

class _RemovedSyndromesPageState extends ConsumerState<RemovedSyndromesPage> {
  List<RemovedSyndromeView>? _items;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    try {
      final list = await DiagnosisRepository(
        ref.read(appDatabaseProvider),
      ).listRemovedSyndromes();
      if (mounted) setState(() => _items = list);
    } catch (_) {
      if (mounted) setState(() => _items = const []);
    }
  }

  Future<void> _restore(String syndromeId) async {
    try {
      await DiagnosisRepository(
        ref.read(appDatabaseProvider),
      ).restoreSyndrome(syndromeId);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已恢复')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('恢复失败，请重试')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        title: const Text('已移除的问题'),
        backgroundColor: context.palette.background,
        foregroundColor: context.palette.textPrimary,
        toolbarHeight: 48,
        elevation: 0,
      ),
      body: _buildBody(context, items),
    );
  }

  Widget _buildBody(BuildContext context, List<RemovedSyndromeView>? items) {
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) {
      return Center(
        child: Text(
          '暂无已移除的问题',
          style: TextStyle(color: context.palette.textSecondary),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            '恢复后，该问题会重新进入诊断与练习',
            style: TextStyle(
              fontSize: 12,
              color: context.palette.textSecondary,
            ),
          ),
        ),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _RemovedSyndromeTile(
              item: item,
              onRestore: () => _restore(item.syndromeId),
            ),
          ),
      ],
    );
  }
}

class _RemovedSyndromeTile extends StatelessWidget {
  final RemovedSyndromeView item;
  final VoidCallback onRestore;

  const _RemovedSyndromeTile({required this.item, required this.onRestore});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.palette.divider),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.syndromeName,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: context.palette.textPrimary,
              ),
            ),
          ),
          TextButton(
            key: Key('restore-${item.syndromeId}'),
            onPressed: onRestore,
            child: const Text('恢复'),
          ),
        ],
      ),
    );
  }
}
