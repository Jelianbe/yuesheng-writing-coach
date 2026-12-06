// ─────────────────────────────────────────────────────────────
// changelog_service — 更新公告（what's new）的单一真源与首启判定
//
// 【真源】assets/changelog.json（T-20261206-07）。代码里不得出现第二份公告文案。
// 【公告判据】按卡面 §三 定稿：
//   必须进：新增用户可见能力 / 行为变更 / 用户可见交互或文案改变 / 计费额度变化
//   不进：内部重构、性能优化、纯 bug 修复（除非用户可感知）、测试、台账、工具链
//   写法：说「你现在能做什么」，不写「优化体验 / 提升稳定性」，不承诺未上线功能，
//         一条一句话，能对应到具体界面位置。
//
// 【比对键】PackageInfo.version（版本名，如 0.6.2），不含 buildNumber。
//   ⇒ 同名修复包（纯 bug 修复）不重复弹公告，符合 §三「纯 bug 修复不进公告」；
//     版本名变化才换一条。
// 【边界】lastSeenVersion 为 null 视为「从未见过」：若当前版本有条目则展示一次并写回；
//   若当前版本无条目（空公告 / 版本未登记）⇒ 不弹、不崩（AC5）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../data/repositories/app_state_repository.dart';
import 'decode_guard.dart';

/// app_state KV key：上次已展示公告的版本名（AC1 的去重依据）。
const String kChangelogSeenVersion = 'changelog_seen_version';

/// 公告资产路径（同 pubspec `flutter.assets` 注册项）。
const String kChangelogAssetPath = 'assets/changelog.json';

/// 解析后的公告表：版本名 → 条目数组。
class Changelog {
  final Map<String, List<String>> releases;

  const Changelog(this.releases);

  const Changelog.empty() : releases = const {};

  /// 取某版本的条目；无该版本 ⇒ 空数组。
  List<String> entryFor(String version) => releases[version] ?? const [];

  /// 容错解析：结构不合规一律降级为空表（AC5：不崩）。
  factory Changelog.fromJson(Object? json) {
    if (json is! Map) return const Changelog.empty();
    final raw = json['releases'];
    if (raw is! Map) return const Changelog.empty();
    final releases = <String, List<String>>{};
    raw.forEach((key, value) {
      if (key is! String || value is! List) return;
      final items = value
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (items.isNotEmpty) releases[key] = items;
    });
    return Changelog(releases);
  }

  /// 从 JSON 字符串解析；语法错误 ⇒ 空表并留痕。
  factory Changelog.fromJsonString(String source) {
    try {
      return Changelog.fromJson(jsonDecode(source));
    } catch (e, st) {
      logDecodeFailure(
        field: kChangelogAssetPath,
        error: e,
        stack: st,
        category: 'general',
      );
      return const Changelog.empty();
    }
  }
}

/// 判定结果：是否展示 + 要展示的条目。
class ChangelogDecision {
  final bool shouldShow;
  final List<String> items;

  const ChangelogDecision._(this.shouldShow, this.items);

  static const ChangelogDecision hidden = ChangelogDecision._(false, []);

  factory ChangelogDecision.show(List<String> items) =>
      ChangelogDecision._(true, items);
}

/// 纯函数：是否展示当前版本公告。
///
/// 规则（两条同时满足才展示）：
///   ① 当前版本有条目（非空）
///   ② 上次已见版本 != 当前版本（null 视为从未见过 ⇒ 满足）
/// 不读 IO、不写状态，只做判定，便于纯函数单测（AC1/2/4/5）。
ChangelogDecision resolveChangelog({
  required String currentVersion,
  required String? lastSeenVersion,
  required Changelog changelog,
}) {
  final items = changelog.entryFor(currentVersion);
  if (items.isEmpty) return ChangelogDecision.hidden;
  if (lastSeenVersion == currentVersion) return ChangelogDecision.hidden;
  return ChangelogDecision.show(items);
}

/// 从 assets 读取公告（资产缺失 / 读取失败 ⇒ 空表，不崩）。
Future<Changelog> loadChangelog() async {
  try {
    final source = await rootBundle.loadString(kChangelogAssetPath);
    return Changelog.fromJsonString(source);
  } catch (e, st) {
    logSilentDegrade(operation: 'loadChangelog', error: e, stack: st);
    return const Changelog.empty();
  }
}

/// 首启比对与展示（AC1 / AC4 的写回点）。
///
/// [onShow] 由调用方注入（真实场景弹对话框，测试注入计数回调），
/// 使「是否展示」的判定与 UI 解耦、可纯逻辑单测。
///
/// ★ AC4 变异靶：删掉末尾 `setValue` 写回行 ⇒ 第二次启动仍判定「版本变化」
///   ⇒ [onShow] 被重复调用 ⇒ AC1 用例（第二次计数应为 1）转红。
Future<bool> maybeShowChangelogOnce({
  required AppStateRepository appState,
  required Changelog changelog,
  required String currentVersion,
  required Future<void> Function(List<String> items) onShow,
}) async {
  final lastSeen = await appState.getValue(kChangelogSeenVersion);
  final decision = resolveChangelog(
    currentVersion: currentVersion,
    lastSeenVersion: lastSeen,
    changelog: changelog,
  );
  if (!decision.shouldShow) return false;
  await onShow(decision.items);
  await appState.setValue(kChangelogSeenVersion, currentVersion);
  return true;
}
