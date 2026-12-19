// ─────────────────────────────────────────────────────────────
// temp_db — 迁移类测试的临时 sqlite 库路径卫生辅助（T-20261219-10）
//
// 背景：旧实现用 `_dbSeq` 进程内自增拼固定名（…_0.db / …_1.db），进程
// 每轮从 0 重来；任何一次被中断的跑在 systemTemp 留下持锁/残留文件，
// 下一轮就撞固定名（表已存在 / 无法删除），伪装成「刚改的代码坏了」。
//
// 本辅助：
//   1. uniqueTempDbPath(prefix) —— 路径每次运行唯一（pid + 微秒 + 随机）
//   2. cleanupTempDbs(prefix)   —— 清理同前缀残留
//   3. deleteTempDbFile(path)   —— 清理单个临时库
//
// 删除失败：重试 1 次并 debugPrint 具体路径与异常类型，仍失败则 fail()
// 该用例（不吞错）—— 静默删不掉正是本卡要治的病（残留污染下一轮）。
// ─────────────────────────────────────────────────────────────

import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// 生成临时 sqlite 库的唯一路径。
///
/// 前缀 + pid + 微秒时间戳 + 随机十六进制后缀，保证跨进程、跨轮次不撞名：
/// 上一轮被中断留下的残留不会污染下一轮。
String uniqueTempDbPath(String prefix) {
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final rand = Random().nextInt(1 << 32).toRadixString(16);
  return '${Directory.systemTemp.path}${Platform.pathSeparator}'
      '${prefix}_${pid}_${stamp}_$rand.db';
}

/// 清理 systemTemp 下路径含 [prefix] 的临时库文件。
void cleanupTempDbs(String prefix) {
  final leftovers = Directory.systemTemp
      .listSync()
      .whereType<File>()
      .where((f) => f.path.contains(prefix))
      .toList();

  leftovers.forEach(_deleteFile);
}

/// 删除单个临时库文件；删不掉重试 1 次 + debugPrint，仍失败则 fail()。
void deleteTempDbFile(String path) => _deleteFile(File(path));

void _deleteFile(File f) {
  // 缺文件 = 已干净，不是污染，直接返回；只有「存在却删不掉」才走 fail。
  // （`deleteSync` 对不存在的路径会抛 PathAccessException，不能当删除失败。）
  if (!f.existsSync()) return;

  Object? lastError;
  for (var attempt = 0; attempt < 2; attempt++) {
    try {
      f.deleteSync();
      lastError = null;
      break;
    } catch (e) {
      lastError = e;
      debugPrint(
        '[temp_db] 删除临时库失败（attempt ${attempt + 1}/2）：'
        '${f.path} :: ${e.runtimeType}',
      );
    }
  }
  if (lastError != null) {
    fail('无法删除临时库 ${f.path}（${lastError.runtimeType}）');
  }
}
