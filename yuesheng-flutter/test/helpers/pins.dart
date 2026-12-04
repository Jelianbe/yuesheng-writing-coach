// pins 真源读取（T-20261204-12 · 舰长 2026-12-04 §12-③）
//
// 【为什么存在这个文件】
// 2026-12-04 之前，注入面的 `len + fnv` 在测试源码里是**手抄副本**（15 条常量）。
// 重冻通路（`UPDATE_SNAPSHOTS=true`）不经过测试源码 ⇒ 每改 1 行 prompt 就要人从
// 失败信息里抄一遍新值，漏一条红一轮 full。本文件把它们改成**取键**：
// 期望值来自 `pins.json`（唯一数值真源，由 `tool/pins_derive.py --write` 从 lib 派生）。
//
// 【为什么是「读文件」而不是「import 常量」】
// `pins.json` 是判据面文件（`tool/check_prompt_volume.py` 与派生器都读它），
// 测试侧必须读**同一份**，否则又回到「两份抄本互校」——那正是本卡要消灭的形态。
//
// 【读不到就炸，不许兜底】
// 文件缺失 / 缺键 / 结构不符一律抛 `StateError`（fail-closed）：
// 兜底成默认值等于把判据悄悄关掉，比红更坏。
import 'dart:convert';
import 'dart:io';

/// 一条 pin 读数：`len` + `fnv`（可选 `blocks` 面）。
class PinReading {
  PinReading(this.len, this.fnv, this.blocksLen, this.blocksFnv);

  final int len;
  final String fnv;

  /// `message_sequence` 的 user 消息在快照里另带 `blocksLen`/`blocksFnv`
  /// （整条 blocks 序列的读数）；没带就是 null。
  final int? blocksLen;
  final String? blocksFnv;
}

/// `pins.json` 的只读视图。
class Pins {
  Pins(this._pins, this._nonEquality);

  final Map<String, dynamic> _pins;
  final Map<String, dynamic> _nonEquality;

  static Pins? _cached;

  /// 首次调用读盘，之后复用（一次测试进程只读一次）。
  static Pins get instance {
    final c = _cached;
    if (c != null) {
      return c;
    }
    final f = File('pins.json');
    if (!f.existsSync()) {
      throw StateError(
        'pins.json 缺失（cwd=${Directory.current.path}）⇒ '
        '先跑 `python tool/pins_derive.py --write`',
      );
    }
    final doc = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    final pins = doc['pins'];
    final nonEq = doc['non_equality'];
    if (pins is! Map<String, dynamic> || nonEq is! Map<String, dynamic>) {
      throw StateError('pins.json 结构不符：缺 pins / non_equality 两段');
    }
    _cached = Pins(pins, nonEq);
    return _cached!;
  }

  /// 取一条等值 pin；缺键即抛（不返回 null、不给默认值）。
  PinReading pin(String key) {
    final v = _pins[key];
    if (v is! Map<String, dynamic>) {
      throw StateError('pins.json 缺键：$key');
    }
    final len = v['len'];
    final fnv = v['fnv'];
    if (len is! int || fnv is! String) {
      throw StateError('pins.json 键 $key 的 len/fnv 形态不符：$v');
    }
    final blocks = v['blocks'];
    if (blocks is Map<String, dynamic>) {
      return PinReading(
        len,
        fnv,
        blocks['len'] as int?,
        blocks['fnv'] as String?,
      );
    }
    return PinReading(len, fnv, null, null);
  }

  int len(String key) => pin(key).len;

  String fnv(String key) => pin(key).fnv;

  /// 非等值键段（7 条 ceiling + 2 条 floor）。
  /// 本批没有调用方 —— 它存在只为让「等值」与「非等值」两类键在读取器里
  /// 都有一条**可校验**的入口（结构不符在 [instance] 处即抛，不会被静默忽略）。
  Map<String, dynamic> get nonEquality => _nonEquality;
}
