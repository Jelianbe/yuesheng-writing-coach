// ─────────────────────────────────────────────────────────────
// SseBadFrameTrace — 流式 `data:` 坏帧的可分辨留痕位（T-20261224-19 · 关4）
//
// 动因（真机 + 源码双证）：`llm_client._handleSseData` 原实现对解析异常
//   `catch (_)` 静默忽略 ⇒ 服务端下发畸形 JSON 帧时，上游看到的是
//   「零 content + 有 [DONE]」= 空流，用户被告知「模型没返回内容」，
//   真因（坏帧）在证据里完全不可见。
//
// 本节只做**可分辨留痕**，不改分型全集、不改流式行为：
//   计数非零 ⇒ 上层可把原因码从 `empty_stream` 改成 `sse_bad_json`。
//
// 为什么单独成文件：`llm_client.dart` 已顶到门禁 5 的文件级行数基线
//   （基线 1198 + 容差 11），四段注释 + 字段 + getter + 打点函数放进去
//   会直接把文件撑破；留痕位本就不属于「收发流」职责，拆出来更干净。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart';

/// 一次流式调用内的坏帧计数 + 首帧摘要（进程内、不落库）。
class SseBadFrameTrace {
  int _count = 0;
  String? _sample;

  /// 被吞的坏帧数（0 = 没有坏帧）。
  int get count => _count;

  /// 是否见过坏帧（等价 `count > 0`，语义更直白）。
  bool get hadBadFrames => _count > 0;

  /// 坏帧首帧摘要（压空白后前 60 字；无坏帧为 null）。
  String? get sample => _sample;

  /// 每次流式尝试前复位：降级重试后读数只反映**最后一次**尝试。
  void reset() {
    _count = 0;
    _sample = null;
  }

  /// 记一笔坏帧（不抛、不改变流式行为）：累加计数 + 留首帧摘要 + 首次打点。
  void note(String data, Object error) {
    _count++;
    if (_count != 1) return;
    final flat = data.replaceAll(RegExp(r'\s+'), ' ');
    _sample = flat.length > 60 ? flat.substring(0, 60) : flat;
    debugPrint(
      '[SseBadFrame] 第 1 帧解析失败，本流后续不再重复打点 '
      '（累计计数见 lastStreamBadFrameCount）: $error 帧=$_sample',
    );
  }
}

/// 关4 收口：空正文时是否必须走失败出口（`treatAsValid` = 旧「已有保存物」判真）。
///
/// 坏帧 ⇒ 一律失败。旧判据会因「该章上一轮已落的大纲实体数 > 0」把**本轮零产出**
/// 洗成「数据已保存」占位成功卡（真机实测 contentLen=194 成功卡、新原因码不出现），
/// 属半静默伪造结论；故坏帧优先于判真。放本文件是为免撑破 handler 的行数基线。
bool shouldAbortEmptyContent(bool treatAsValid, bool hadBadFrames) =>
    hadBadFrames || !treatAsValid;
