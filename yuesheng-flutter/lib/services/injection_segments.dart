// ─────────────────────────────────────────────────────────────
// injection_segments — 注入后 user 消息的**五段读数**（ADR-0009 · T-20261024-13 A 块）
//
// 2026-12-11 从 `diagnosis_injection_service.dart` 原样迁出（不改一字判据）：
// 那里本轮因「入参完整性只读通路」涨了 11 行、顶破 R-019 文件级容差
// （664 行 vs 基线 643 + 6）。迁出的是**独立职责**——段边界模型本身，
// 任何装配实现都会消费它，与「决定注不注入」不是一件事；
// 不是为凑行数的机械拆分（本仓明令禁止那种拆法）。
//
// ★ 段 = **拼接边界**，不是文本分隔符。
//   不用「空行分段」：空行属于正文内容，段数会随学员输入变化 ⇒ 上限钉不住。
//   顺序固定 = 拼接顺序（`segmentCount` 是段数自检的唯一真源）。
//
// ★ 为什么单独建模而不是就地拼字符串：体积红线要按段计量（正文变长不该红、
//   系统注入变胖必须红），而 `directExplain` / `fadingBlock` 由私有异步方法
//   按会话状态生成 ⇒ 只有在这里把边界固化成结构，测试才拿得到段级读数。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show immutable;

@immutable
class InjectionSegments {
  const InjectionSegments({
    required this.studentBody,
    required this.fullTextBlock,
    required this.protocolSuffix,
    required this.directExplain,
    required this.fadingBlock,
  });

  /// ① 学员正文（原样，未注入）
  final String studentBody;

  /// ② 章节全文块（无全文时为 `''`）
  final String fullTextBlock;

  /// ③ 诊断协议后缀（`kDiagnosisProtocolSuffix` 单一真源，本文件不复制）
  final String protocolSuffix;

  /// ④ 直接解释支架（运行时条件注入，可为 `''`）
  final String directExplain;

  /// ⑤ 渐退支架（ADR-C134，运行时条件注入，可为 `''`）
  final String fadingBlock;

  /// 段数的唯一真源 —— 判据用它做自检（缺段 = 没量到，不许静默只判前 N 段）。
  static const int segmentCount = 5;

  /// 装配：`'\n\n'` **只**插在第 ②/③ 段之间（与 ADR-0009 之前的拼接式逐字节等价）。
  String get assembled =>
      '$studentBody$fullTextBlock\n\n$protocolSuffix$directExplain$fadingBlock';

  /// 按拼接顺序取各段 —— 供判据/测试逐段遍历（顺序即真源，勿另行硬编码）。
  List<String> get byIndex => [
    studentBody,
    fullTextBlock,
    protocolSuffix,
    directExplain,
    fadingBlock,
  ];

  static const List<String> names = [
    'studentBody',
    'fullTextBlock',
    'protocolSuffix',
    'directExplain',
    'fadingBlock',
  ];
}
