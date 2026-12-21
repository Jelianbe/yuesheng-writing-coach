// ─────────────────────────────────────────────────────────────────────────
// 运行时 merge prompt 文本快照（S2-1 判据转通道 · 舰长 2026-12-21 批 A）
//
// 为什么存在：门禁 18 的 MERGE_REDLINE 与门禁 22 的「真源→出口」（S1）守卫
// 原先都 `readAsStringSync` 源码，再用正则从**源码字面量**里抠字段行、量长度。
// S2-1 把 syndrome 对象字段清单改成声明插值后，源码里不再有那些字面行 ⇒
// 两条守卫同时失真（2026-12-21 full 实测：门禁 2 三条用例红 + SELFTEST 3 项 FAIL，
// 而 chunk_protocol_spec_diff_test 的 golden 逐字符全绿，证明**产物没变**）。
//
// 本文件存的是**运行期构建产物**（`buildMergePrompt(const [])` 的默认输出），
// 由本测试每次运行逐字符比对，fail-closed：产物一变，快照即红。
// 守卫侧只读这份快照，**不再读源码**。
//
// 冻结（改 prompt 后的正规重冻）：
//   FREEZE_MERGE_PROMPT=1 flutter test test/services/merge_prompt_runtime_snapshot_test.dart
// ─────────────────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/progressive_diagnosis.dart';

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
const String kSnapshotRel = 'test/snapshots/merge_prompt_runtime.txt';

/// 产物里必须出现的两个哨兵：少了任一，快照就是错的（空串 / 拼错文件也绿）。
const String kSentinelProtocolOpen = '[YS_DIAGNOSIS]';
const String kSentinelRequirementHead = '输出结构说明（下面两部分缺任一，合并解析会失败）：';

void main() {
  test('merge prompt 运行期文本 == 快照（fail-closed）', () {
    final prompt = buildMergePrompt(const []);

    // ① 哨兵：证明取到的是装配好的 merge prompt，不是空串或别的东西。
    expect(
      prompt.contains(kSentinelProtocolOpen),
      isTrue,
      reason: 'merge prompt 缺协议块标记 ⇒ 取到的不是构建产物',
    );
    expect(
      prompt.contains(kSentinelRequirementHead),
      isTrue,
      reason: 'merge prompt 缺「输出结构说明」段头 ⇒ 取到的不是构建产物',
    );

    final f = File('${_root.path}/$kSnapshotRel');
    if (Platform.environment['FREEZE_MERGE_PROMPT'] == '1') {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(prompt);
      return;
    }
    expect(
      f.existsSync(),
      isTrue,
      reason:
          '快照缺失：$kSnapshotRel。'
          '按头注冻结命令生成（FREEZE_MERGE_PROMPT=1），不要手写。',
    );

    final snap = f.readAsStringSync();
    expect(
      prompt.length,
      equals(snap.length),
      reason:
          'merge prompt 长度 ${prompt.length} ≠ 快照 ${snap.length}。'
          '产物变了就重冻快照，不要在守卫侧放宽。',
    );
    expect(prompt, equals(snap), reason: 'merge prompt 与快照逐字符不一致（长度见上方读数）。');
  });
}
