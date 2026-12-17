// tier_correction_confirm — 对话内档位更正确认（T-20261214-02 B 段）
//
// 只在用户显式「更正/改口」自述写作阶段、且候选档位与当前 tier 不同时
// 弹确认卡；点「按这个来」才写 DiagnosisPrefs.tier；未确认/普通叙述不弹不写。
// 不碰 teaching_state.beginner_level（冷启动自评语义保留）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/app_state_repository.dart';
import '../../features/onboarding/novice_mode_guide.dart';
import '../../providers/app_providers.dart';
import '../../providers/diagnosis_prefs_provider.dart';

/// 显式更正/改口线索；普通叙述（如「我之前写过一点」）不得命中。
const _kCorrectionCues = <String>[
  '其实我',
  '说错了',
  '我说错',
  '之前说错',
  '之前说的不对',
  '更正',
  '搞错了',
  '弄错了',
  '改口',
  '并不是',
  '从来没写过',
  '根本没写过',
  '之前骗',
];

/// 候选 tier → 确认卡展示的档位名（与成长页四档一致）。
const kTierCorrectionLabels = <String, String>{
  'zero': '刚开始写',
  'beginner': '先写顺',
  'story': '完整故事',
  'full': '想被挑刺',
};

/// 从一句话里识别「显式更正写作阶段」候选 tier；无更正则 null。
String? detectTierCorrection(String text) {
  if (!_kCorrectionCues.any(text.contains)) return null;
  final level = matchProficiencyNameOrNull(text);
  switch (level) {
    case 'beginner':
      return 'zero';
    case 'elementary':
      return 'beginner';
    case 'intermediate':
      return 'story';
    case 'advanced':
      return 'full';
    default:
      return null;
  }
}

/// 发送前检查并（可选）弹确认卡；确认后写 prefs.tier 并刷新 provider。
/// 返回值仅表示流程可继续（无论确认与否都不阻断发送）。
Future<void> maybeConfirmTierCorrection({
  required BuildContext context,
  required WidgetRef ref,
  required String text,
}) async {
  final target = detectTierCorrection(text);
  if (target == null) return;
  final repo = AppStateRepository(ref.read(appDatabaseProvider));
  final cur = await repo.getDiagnosisPrefs() ?? const DiagnosisPrefs();
  if (cur.tier == target) return;
  if (!context.mounted) return;
  final label = kTierCorrectionLabels[target] ?? target;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('要按「$label」重新安排教学吗？'),
      content: const Text('你的选择会立即改变教练的讲解侧重。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('先不用'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('按这个来'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  await repo.setDiagnosisPrefs(cur.copyWith(tier: target, customized: true));
  ref.invalidate(diagnosisPrefsProvider);
}
