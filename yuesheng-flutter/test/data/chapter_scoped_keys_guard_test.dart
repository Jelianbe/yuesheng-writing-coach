// ─────────────────────────────────────────────────────────────
// 章节级 key 登记守卫（2026-12-20 · T-20261220-03）
//
// 治的是 B25 同型缺陷：「新增了以章节 id 为后缀的 key，但没登记进
// `chapterScopedKeys`」⇒ 删章时漏清 ⇒ `app_state` 表里留永久孤儿行。
//
// 两道判据（缺一不可）：
//   1. **静态**：`lib/` 里出现过的 `chapter_xxx:<id>` 前缀集合，
//      必须与 `chapterScopedKeys()` 返回的键前缀集合**完全相等**
//      （只靠「登记表里有这两条」不够 —— 下次新增第三个 key 时没人拦）；
//   2. **真库**：删章后，本章的 recap / recap_meta 两条 key 必须被清掉
//      （登记表与实际清侧行为对得上，不是纸面一致）。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/chapter_scoped_keys.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';

/// 去注释后只留代码字符（同 `app_state_retired_keys_guard_test.dart` 的写法）。
String _codeOnly(String src) {
  final buf = StringBuffer();
  var i = 0;
  while (i < src.length) {
    if (src.startsWith('//', i)) {
      while (i < src.length && src[i] != '\n') {
        i++;
      }
    } else if (src.startsWith('/*', i)) {
      final end = src.indexOf('*/', i + 2);
      i = end < 0 ? src.length : end + 2;
    } else {
      buf.write(src[i]);
      i++;
    }
  }
  return buf.toString();
}

/// `'chapter_recap:$chapterId'` 这类字面量的前缀（`chapter_recap:`）。
final RegExp _keyLiteral = RegExp(r"""['"]chapter_[a-z_]+:""");

void main() {
  const chapterId = 'ch-guard-1';

  test('chapterScopedKeys 必须包含 5 条（draft/versions/goal/recap/recap_meta）', () {
    final keys = chapterScopedKeys(chapterId);
    expect(keys, contains('chapter_draft:$chapterId'));
    expect(keys, contains('chapter_versions:$chapterId'));
    expect(keys, contains('chapter_goal:$chapterId'));
    expect(keys, contains('chapter_recap:$chapterId'));
    expect(keys, contains('chapter_recap_meta:$chapterId'));
    expect(keys.length, 5, reason: '新增章节级 key 必须同笔改这条断言并说明清理方式');
  });

  test('lib/ 里的章节级 key 前缀集合必须与登记清单完全相等', () {
    final lib = Directory('lib');
    expect(
      lib.existsSync(),
      isTrue,
      reason: 'flutter test 的 CWD 应为包根（yuesheng-flutter/）',
    );

    final used = <String>{};
    for (final entity in lib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final code = _codeOnly(entity.readAsStringSync());
      for (final m in _keyLiteral.allMatches(code)) {
        used.add(m.group(0)!.substring(1)); // 去掉引号，留 `chapter_x:`
      }
    }

    final registered = <String>{
      for (final k in chapterScopedKeys(chapterId))
        k.substring(0, k.indexOf(':') + 1),
    };

    final missing = used.difference(registered);
    final unused = registered.difference(used);
    expect(
      missing,
      isEmpty,
      reason:
          '以下前缀在 lib/ 里被使用但没登记进 chapterScopedKeys（删章会漏清 ⇒ 孤儿行 B25）：'
          '\n${missing.join("\n")}',
    );
    expect(
      unused,
      isEmpty,
      reason:
          '以下前缀登记了但 lib/ 里没人用（登记表与实际读写面脱节，应删或补上写方）：'
          '\n${unused.join("\n")}',
    );
  });

  test('真库：删章必须把 recap / recap_meta 一并清掉（B25 同型兜底）', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final manuscripts = ManuscriptRepository(db);
    final chapters = ChapterRepository(db);
    final appState = AppStateRepository(db);

    final ms = await manuscripts.createManuscript(title: '稿件');
    final id = await chapters.createChapter(ms, title: '第一章', content: '正文');

    // 模拟摘要层落库（与 wiring 写的是同两条 key）
    await appState.setValue(
      chapterRecapKey(id),
      '{"v":1,"hash":"h","text":"梗概"}',
    );
    await appState.setValue(
      chapterRecapMetaKey(id),
      '{"v":1,"status":"generated"}',
    );
    expect(await appState.getValue(chapterRecapKey(id)), isNotNull);

    await chapters.deleteChapter(id);

    expect(
      await appState.getValue(chapterRecapKey(id)),
      isNull,
      reason: '删章后 recap 残留 ⇒ 孤儿行（B25 同型）',
    );
    expect(
      await appState.getValue(chapterRecapMetaKey(id)),
      isNull,
      reason: '删章后 recap_meta 残留 ⇒ 孤儿行（B25 同型）',
    );

    final all = await db.select(db.appStates).get();
    final leftover = all
        .where((r) => r.key.startsWith('chapter_recap'))
        .map((r) => r.key)
        .toList();
    expect(leftover, isEmpty, reason: '任何 chapter_recap* 残留都算漏清');
  });
}
