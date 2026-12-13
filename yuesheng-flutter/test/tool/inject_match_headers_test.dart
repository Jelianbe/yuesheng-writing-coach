// ─────────────────────────────────────────────────────────────
// inject_match_headers_test — 注入匹配面回归护栏（测试腿）
//
// 背景：`scripts/tools/_fwd_llm.py` 的响应侧失败注入靠字符串匹配 skill 头
// 识别「编辑观察」请求；提示词改一个字就会失配（该打不打）或误伤（不该打
// 也打）。匹配头唯一真源是 `tool/inject_match_headers.json`，本测试与
// `scripts/check_inject_match.py` 共用同一份 JSON，不在测试里另抄字面量。
//
// 判据：
//   A. 真源 schema 合法：role ∈ observation/diagnosis/review/teaching_decision，
//      kind ∈ system_prefix/user_prefix，literal 非空，source_file 已登记。
//   B. 每条 literal 仍存在于登记的 prompt 源文件，且在 lib/ 全树至少命中一次。
//   C. observation 恰好 1 条 system_prefix + 1 条 user_prefix；负向三类
//      expect_match 必须为 false。
//   D. 版本化代理 `scripts/tools/_fwd_llm.py` 从 JSON 真源读取匹配头。
//
// 可红判据（改哪一处必红）：
//   ① 任一 prompt 常量里的头改一个字 ⇒ 用例 B 红。
//   ② JSON 删条目 / 改 role、kind ⇒ 用例 A / C 红。
//   ③ 代理改成硬编码、不再引用 JSON ⇒ 用例 D 红。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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

const Set<String> _validRoles = {
  'observation',
  'diagnosis',
  'review',
  'teaching_decision',
};
const Set<String> _validKinds = {'system_prefix', 'user_prefix'};

List<Map<String, dynamic>> _loadHeaders() {
  final jsonFile = File('${_root.path}/tool/inject_match_headers.json');
  expect(
    jsonFile.existsSync(),
    isTrue,
    reason: '注入匹配头真源缺失：tool/inject_match_headers.json',
  );
  final data = jsonDecode(jsonFile.readAsStringSync()) as Map<String, dynamic>;
  final headers = data['headers'];
  expect(headers, isA<List<dynamic>>(), reason: '真源 JSON 缺少 headers 清单');
  return (headers as List<dynamic>)
      .map((e) => e as Map<String, dynamic>)
      .toList();
}

/// 扫描 lib/ 全树，返回含该字面量的文件相对路径清单。
List<String> _libTreeHits(String literal) {
  final hits = <String>[];
  final libDir = Directory('${_root.path}/lib');
  expect(libDir.existsSync(), isTrue, reason: 'lib/ 目录不存在');
  for (final entity in libDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    if (entity.readAsStringSync().contains(literal)) {
      final rel = entity.path
          .replaceAll(r'\', '/')
          .replaceFirst('${_root.path.replaceAll(r'\', '/')}/', '');
      hits.add(rel);
    }
  }
  hits.sort();
  return hits;
}

void main() {
  group('inject_match_headers 护栏', () {
    test('A. 真源 schema 合法：role / kind 取值域正确，字段齐全', () {
      final headers = _loadHeaders();
      expect(headers, isNotEmpty, reason: 'headers 清单为空');
      for (final h in headers) {
        final role = h['role'];
        final kind = h['kind'];
        final literal = h['literal'];
        final sourceFile = h['source_file'];
        expect(
          _validRoles.contains(role),
          isTrue,
          reason: 'role 非法：$role（条目 literal=$literal）',
        );
        expect(
          _validKinds.contains(kind),
          isTrue,
          reason: 'kind 非法：$kind（条目 role=$role）',
        );
        expect(literal, isA<String>());
        expect(
          (literal as String).isNotEmpty,
          isTrue,
          reason: 'literal 为空（role=$role）',
        );
        expect(sourceFile, isA<String>());
        expect(
          (sourceFile as String).isNotEmpty,
          isTrue,
          reason: '缺 source_file 登记（role=$role）',
        );
      }
    });

    test('B. 每条 literal 仍存在于登记的 prompt 源文件，且 lib 全树有命中', () {
      final headers = _loadHeaders();
      for (final h in headers) {
        final role = h['role'] as String;
        final literal = h['literal'] as String;
        final sourceFile = h['source_file'] as String;

        final target = File('${_root.path}/$sourceFile');
        expect(
          target.existsSync(),
          isTrue,
          reason: 'role=$role 期望源文件不存在：$sourceFile',
        );
        expect(
          target.readAsStringSync(),
          contains(literal),
          reason: 'role=$role 字面量在 $sourceFile 中缺失：$literal',
        );

        final treeHits = _libTreeHits(literal);
        expect(
          treeHits,
          isNotEmpty,
          reason: 'literal=$literal 在 lib/ 全树 0 命中（role=$role）',
        );
      }
    });

    test('C. observation 两类头齐全；负向三类 expect_match 为 false', () {
      final headers = _loadHeaders();
      final obs = headers.where((h) => h['role'] == 'observation').toList();
      final obsKinds = obs.map((h) => h['kind']).toList()..sort();
      expect(obsKinds, [
        'system_prefix',
        'user_prefix',
      ], reason: 'observation 必须恰好 1 条 system_prefix + 1 条 user_prefix');

      for (final h in headers) {
        if (h['role'] != 'observation') {
          expect(
            h['expect_match'],
            isFalse,
            reason: '负向条目 ${h['role']} expect_match 必须为 false',
          );
        }
      }
    });

    test('D. 版本化代理从 JSON 真源读取匹配头', () {
      final fwd = File('${_root.path}/scripts/tools/_fwd_llm.py');
      expect(
        fwd.existsSync(),
        isTrue,
        reason: '版本化代理缺失：scripts/tools/_fwd_llm.py',
      );
      expect(
        fwd.readAsStringSync(),
        contains('inject_match_headers.json'),
        reason: '代理未引用 JSON 真源，匹配头存在三处各写一份的风险',
      );
    });
  });
}
