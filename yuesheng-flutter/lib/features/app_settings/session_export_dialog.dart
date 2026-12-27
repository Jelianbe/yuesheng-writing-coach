// ─────────────────────────────────────────────────────────────
// session_export_dialog — 会话记录导出选择器（v1.1）
//
// · 多选会话 + 时间范围（全部 / 近 7 天 / 近 30 天）；默认不预选；
// · 每行：标题 / 最后更新 / 消息数 / 诊断数 / 是否关联书；
// · 确认框前置统计：N 会话 / N 消息 / N 诊断 / 预计大小；
// · 可选「剔除作品原文」（默认不勾）。
//
// 只负责收集选择，不碰 DB 写入、不调模型。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../data/database/database.dart';
import '../../data/repositories/diagnosis_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../../theme/app_typography.dart';
import '../../utils/time_format.dart';

/// 导出时间范围。
enum ExportTimeRange { all, last7, last30 }

/// 选择结果。
class SessionExportSelection {
  final List<SessionRow> sessions;
  final bool redactContent;

  const SessionExportSelection({
    required this.sessions,
    required this.redactContent,
  });
}

class _SessionView {
  final SessionRow session;
  final int messageCount;
  final int diagnosisCount;

  const _SessionView({
    required this.session,
    required this.messageCount,
    required this.diagnosisCount,
  });
}

/// 选择器对话框。返回 [SessionExportSelection]；取消返回 null。
class SessionExportDialog extends StatefulWidget {
  final AppDatabase db;

  const SessionExportDialog({super.key, required this.db});

  /// 便捷打开：在调用方上下文弹对话框。
  static Future<SessionExportSelection?> show(
    BuildContext context, {
    required AppDatabase db,
  }) {
    return showDialog<SessionExportSelection>(
      context: context,
      builder: (ctx) => SessionExportDialog(db: db),
    );
  }

  @override
  State<SessionExportDialog> createState() => _SessionExportDialogState();
}

class _SessionExportDialogState extends State<SessionExportDialog> {
  final Set<String> _selected = {};
  ExportTimeRange _range = ExportTimeRange.all;
  bool _redactContent = false;

  List<_SessionView> _views = [];
  bool _loading = true;
  String? _loadError;

  static const _kRangeDays = <ExportTimeRange, int?>{
    ExportTimeRange.all: null,
    ExportTimeRange.last7: 7,
    ExportTimeRange.last30: 30,
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final sessionRepo = SessionRepository(widget.db);
      final diagnosisRepo = DiagnosisRepository(widget.db);
      final sessions = await sessionRepo.listSessions();
      final views = <_SessionView>[];
      for (final s in sessions) {
        final messages = await sessionRepo.listMessages(s.id);
        final diagnoses = await diagnosisRepo.getAllDiagnosisRows(
          sessionId: s.id,
        );
        views.add(
          _SessionView(
            session: s,
            messageCount: messages.length,
            diagnosisCount: diagnoses.length,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _views = views;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = '$e';
        _loading = false;
      });
    }
  }

  List<_SessionView> get _filtered {
    final days = _kRangeDays[_range];
    if (days == null) return _views;
    final cutoff = DateTime.now().millisecondsSinceEpoch ~/ 1000 - days * 86400;
    return _views.where((v) => v.session.updatedAt >= cutoff).toList();
  }

  int get _messageCount => _filtered
      .where((v) => _selected.contains(v.session.id))
      .fold<int>(0, (sum, v) => sum + v.messageCount);

  int get _diagnosisCount => _filtered
      .where((v) => _selected.contains(v.session.id))
      .fold<int>(0, (sum, v) => sum + v.diagnosisCount);

  String get _estimatedSize {
    // 粗估：消息按 200 字 / 条、诊断按 300 字 / 条，JSON 再乘 1.2 冗余。
    final chars = (_messageCount * 200 + _diagnosisCount * 300) * 1.2;
    final kb = chars / 1024;
    return kb >= 1024
        ? '约 ${(kb / 1024).toStringAsFixed(1)} MB'
        : '约 ${kb.toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    final selectedViews = filtered
        .where((v) => _selected.contains(v.session.id))
        .toList();

    return AlertDialog(
      title: Text('导出会话记录', style: context.text.titleLg),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _rangeSelector(),
            const SizedBox(height: 12),
            Flexible(child: _listBody(filtered)),
            const SizedBox(height: 12),
            _summaryLine(selectedViews.length),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _redactContent,
              onChanged: (v) => setState(() => _redactContent = v ?? false),
              title: const Text('剔除作品原文（消息 / 练习 / 引文换成占位）'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
        ),
      ),
      actions: _actions(selectedViews),
    );
  }

  Widget _listBody(List<_SessionView> filtered) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) return Text('读取会话失败：$_loadError');
    if (filtered.isEmpty) return const Text('该时间范围内没有会话。');
    return ListView.builder(
      shrinkWrap: true,
      itemCount: filtered.length,
      itemBuilder: (ctx, i) => _row(filtered[i]),
    );
  }

  Widget _summaryLine(int selectedCount) {
    return Text(
      '已选 $selectedCount 个会话 · $_messageCount 条消息 · '
      '$_diagnosisCount 条诊断 · $_estimatedSize',
      style: context.text.caption,
    );
  }

  List<Widget> _actions(List<_SessionView> selectedViews) {
    return [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: selectedViews.isEmpty
            ? null
            : () => Navigator.pop(
                context,
                SessionExportSelection(
                  sessions: selectedViews.map((v) => v.session).toList(),
                  redactContent: _redactContent,
                ),
              ),
        child: const Text('导出'),
      ),
    ];
  }

  Widget _rangeSelector() {
    Widget chip(ExportTimeRange value, String label) {
      final active = _range == value;
      return ChoiceChip(
        label: Text(label),
        selected: active,
        onSelected: (_) => setState(() => _range = value),
      );
    }

    return Row(
      children: [
        const Text('时间范围：'),
        const SizedBox(width: 8),
        chip(ExportTimeRange.all, '全部'),
        const SizedBox(width: 8),
        chip(ExportTimeRange.last7, '近 7 天'),
        const SizedBox(width: 8),
        chip(ExportTimeRange.last30, '近 30 天'),
      ],
    );
  }

  Widget _row(_SessionView v) {
    final checked = _selected.contains(v.session.id);
    final hasBook = (v.session.manuscriptId ?? '').isNotEmpty;
    return CheckboxListTile(
      dense: true,
      value: checked,
      onChanged: (on) => setState(() {
        if (on == true) {
          _selected.add(v.session.id);
        } else {
          _selected.remove(v.session.id);
        }
      }),
      title: Text(
        v.session.title,
        style: context.text.title,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${formatRelativeTime(v.session.updatedAt)} · ${v.messageCount} 条消息 · '
        '${v.diagnosisCount} 条诊断${hasBook ? ' · 关联作品' : ''}',
        style: context.text.caption,
      ),
      controlAffinity: ListTileControlAffinity.leading,
    );
  }
}
