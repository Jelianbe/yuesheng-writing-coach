// ─────────────────────────────────────────────────────────────────────────
// 运行时诊断协议后缀文本快照（T-20261219-21 余量口径改造 · 舰长 2026-12-21）
//
// 为什么存在：门禁 18 的 CONST_REDLINE 对 `kDiagnosisProtocolSuffix` 现行是
// 「上限 1282 / 余量 +0」的绝对上限（贴实测值钉死）。T-20261219-21 要给顶层
// 加一个字段，+0 口径下必然破线 —— 但「加字段 ⇒ 破线」不是真问题，「加字段
// 之外的东西也白拿额度」才是。⇒ 判据改为**随字段数浮动**：
//     上限(N) = 72 + 110 × N        （N = 协议示例顶层字段数，当前 11 ⇒ 1282）
// 判据需要 N，而 N 只能从**运行期产物**里数（源码口径已于 2026-12-21 批 A 退役）。
//
// 本文件存 `ChatService.kDiagnosisProtocolSuffix` 的运行期全文，由本测试每次
// 运行逐字符比对，fail-closed。守卫侧只读这份快照取 N 与长度，**不读源码**。
//
// 冻结（改 prompt 后的正规重冻）：
//   FREEZE_SUFFIX_PROMPT=1 flutter test test/services/protocol_suffix_runtime_snapshot_test.dart
// ─────────────────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chat_service.dart';

Directory _findPackageRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 5; i++) {
    if (Directory('${dir.path}/lib').existsSync() &&
        Directory('${dir.path}/test').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('找不到包根目录（cwd=${Directory.current.path}）');
}

final Directory _root = _findPackageRoot();
const String kSnapshotRel = 'test/snapshots/protocol_suffix_runtime.txt';

/// 产物里必须出现的哨兵：少了任一，快照就是错的（空串 / 拼错文件也绿）。
const String kSentinelOpen = '[YS_DIAGNOSIS]';
const String kSentinelClose = '[/YS_DIAGNOSIS]';

void main() {
  test('protocolSuffix 运行期文本 == 快照（fail-closed）', () {
    final suffix = ChatService.kDiagnosisProtocolSuffix;

    // ① 哨兵：证明取到的是装配好的协议后缀，不是空串或别的东西。
    expect(
      suffix.contains(kSentinelOpen) && suffix.contains(kSentinelClose),
      isTrue,
      reason: '协议后缀缺 [YS_DIAGNOSIS] 包裹标记 ⇒ 取到的不是构建产物',
    );

    final f = File('${_root.path}/$kSnapshotRel');
    if (Platform.environment['FREEZE_SUFFIX_PROMPT'] == '1') {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(suffix);
      return;
    }
    expect(
      f.existsSync(),
      isTrue,
      reason:
          '快照缺失：$kSnapshotRel。'
          '按头注冻结命令生成（FREEZE_SUFFIX_PROMPT=1），不要手写。',
    );

    final snap = f.readAsStringSync();
    expect(
      suffix.length,
      equals(snap.length),
      reason:
          '协议后缀长度 ${suffix.length} ≠ 快照 ${snap.length}。'
          '产物变了就重冻快照，不要在守卫侧放宽。',
    );
    expect(suffix, equals(snap), reason: '协议后缀与快照逐字符不一致（长度见上方读数）。');
  });
}
