// ─────────────────────────────────────────────────────────────
// app_localization — 应用语言与本地化委托的唯一真源
//
// 动因（T-20261202-01 现象 C）：未接 flutter_localizations 时，框架自带控件
// （文本选择菜单 / 返回键与溢出菜单 tooltip / 语义标签）走
// DefaultMaterialLocalizations，恒英文（Copy / Cut / Select all）。
// 产品只有简体中文一种语言（PROJECT.md 平台事实），故 locale 固定，不跟随系统。
//
// 三条委托缺一不可：Material（选择菜单标签）/ Widgets（语义与方向）/
// Cupertino（iOS 选择菜单）。漏 Material ⇒ 菜单仍英文；漏 Cupertino ⇒ 仅 iOS 退化。
//
// 【为什么是顶层 const 而不是 class AppLocale】
//   `MaterialApp` 的三个参数类型就是 `Locale?` / `Iterable<Locale>` /
//   `Iterable<LocalizationsDelegate<dynamic>>`，顶层 const 直接可传、可进 const
//   上下文；单语言无切换，不需要命名空间，也不需要一层 `AppLocale.locale` 间接。
//
// 【为什么不放进 main.dart】
//   `lib/main.dart` 已在 R-019 文件级基线之外（294 行 / 上限 300，容差 0），
//   三个常量带注释约 16 行会直接顶破；本文件 ~25 行，离 300 很远。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// 应用唯一语言。
///
/// **必须同时列进 [kAppSupportedLocales]**：显式 `locale` 仍会过一次
/// `basicLocaleListResolution`（`widgets/localizations.dart` 的 `locale` getter），
/// 不在支持集内会静默回落到 supportedLocales 的第一个。
const Locale kAppLocale = Locale('zh', 'CN');

/// 支持的语言列表。
///
/// **不要为了 web / 调试把 `en` 塞进来**：一旦 en 排在前面，设备语言为 en 的
/// 环境（含 CI 测试机，实测本机 `platformDispatcher.locales=[en_US, zh_CN]`）
/// 会静默退回英文，而没有任何测试会红。
const List<Locale> kAppSupportedLocales = <Locale>[kAppLocale];

/// 三条全局委托（均为 `static const`，故本列表可 const，无运行时分配）。
const List<LocalizationsDelegate<dynamic>> kAppLocalizationsDelegates =
    <LocalizationsDelegate<dynamic>>[
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ];
