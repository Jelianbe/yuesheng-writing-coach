// ignore_for_file: avoid_print
// ─────────────────────────────────────────────────────────────────────────
// 本测试是 C-1 第一步的等价判据：`diagnosis_protocol_spec.dart` 的派生渲染器
// 必须与现网 `ChatService.kDiagnosisProtocolSuffix` 里的样板段逐字符相同。
// 改期望值 ≡ 声明行为变更：任何漂移都要先核现网协议，再回改本文件的判定。
// 切片定位失败一律 throw（fail-closed），不许 fallback 到空串或跳过。
// 生产调用点本步未改；既有 `prompt_const_anchor_test` 与快照不在本文件改动面内。
// ─────────────────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chat_service.dart';
import 'package:writingcoach/services/diagnosis_protocol_spec.dart';

const String _startMark = '[YS_DIAGNOSIS]\n';
const String _endMark = '\n[/YS_DIAGNOSIS]';

/// 从现网 suffix 里切出样板 JSON 段：起点为 `[YS_DIAGNOSIS]\n` 之后，
/// 终点为 `\n[/YS_DIAGNOSIS]` 之前。定位失败即抛错，不静默降级。
String _sliceLiveExample(String suffix) {
  final start = suffix.indexOf(_startMark);
  final bodyStart = start + _startMark.length;
  final end = suffix.indexOf(_endMark, bodyStart);
  if (start < 0 || end <= bodyStart) {
    throw StateError(
      '样板段切片定位失败：start=$start end=$end。'
      '现网协议标记形态已变，须先核 chat_service.dart 的 kDiagnosisProtocolSuffix，'
      '不许 fallback 到空串继续比对。',
    );
  }
  return suffix.substring(bodyStart, end);
}

String _sha256(String s) => sha256.convert(utf8.encode(s)).toString();

/// 抽出一段文本里出现的全部帧键名（引号包裹的 snake_case 标识符），保持原顺序。
List<String> _keysIn(String text) {
  final re = RegExp(r'"([a-z_][a-z0-9_]*)":');
  return re.allMatches(text).map((m) => m.group(1)!).toList();
}

/// 按 `{"...": ...}` 配对花括号，提取指定键所在对象的整段文本（含花括号）。
String _extractObject(String text, String key) {
  final mark = '"$key":';
  final markAt = text.indexOf(mark);
  if (markAt < 0) {
    throw StateError('未在样板段找到顶层键 `$key`。');
  }
  final braceStart = text.indexOf('{', markAt);
  if (braceStart < 0) {
    throw StateError('键 `$key` 之后未找到对象起始花括号。');
  }
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = braceStart; i < text.length; i++) {
    final c = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (c == '"') {
      inString = true;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) {
        return text.substring(braceStart, i + 1);
      }
    }
  }
  throw StateError('键 `$key` 的对象花括号未配对闭合。');
}

/// 找出两侧文本第一处不同的下标；等长时返回 -1。
int _firstDiffIndex(String a, String b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return i;
  }
  return a.length == b.length ? -1 : n;
}

String _window(String s, int index) {
  final lo = index - 20 < 0 ? 0 : index - 20;
  final hi = index + 20 > s.length ? s.length : index + 20;
  return s.substring(lo, hi);
}

void main() {
  late String liveExample;
  late String rendered;

  setUp(() {
    liveExample = _sliceLiveExample(ChatService.kDiagnosisProtocolSuffix);
    rendered = renderDiagnosisProtocolExample();
  });

  group('1 渲染器 vs 现网常量', () {
    test('长度与摘要双证一致（不等时报第一处不同下标与窗口）', () {
      print(
        '[protocol-spec] live   len=${liveExample.length} '
        'sha256=${_sha256(liveExample)}',
      );
      print(
        '[protocol-spec] render len=${rendered.length} '
        'sha256=${_sha256(rendered)}',
      );

      expect(rendered.length, equals(liveExample.length), reason: '样板段长度不一致。');
      expect(
        _sha256(rendered),
        equals(_sha256(liveExample)),
        reason: '样板段摘要不一致；长度见上方读数。',
      );

      final diffAt = _firstDiffIndex(rendered, liveExample);
      if (diffAt >= 0) {
        fail(
          '第一处不同出现在下标 $diffAt：\n'
          '  render 窗口：…${_window(rendered, diffAt)}…\n'
          '  live   窗口：…${_window(liveExample, diffAt)}…',
        );
      }
    });
  });

  group('2 字段声明自检', () {
    test('扁平键序与现网样板逐个相等', () {
      expect(
        _keysIn(rendered),
        equals(_keysIn(liveExample)),
        reason: '扁平键集合或顺序与现网样板不一致。',
      );
    });

    test('四组嵌套字段的键序与现网子段逐个相等', () {
      final groups = <String, List<ProtocolField>>{
        DiagnosisFields.syndromes: kSyndromeFields,
        DiagnosisFields.excluded: kExcludedFields,
        DiagnosisFields.teachingPlan: kTeachingPlanFields,
        DiagnosisFields.overall: kOverallFields,
      };
      for (final entry in groups.entries) {
        final liveBody = _extractObject(liveExample, entry.key);
        final declared = entry.value.map((f) => f.key).toList();
        expect(
          _keysIn(liveBody),
          equals(declared),
          reason: '`${entry.key}` 子段键序与声明不一致。',
        );
      }
    });

    test('嵌套组可由字段清单独立派生，且与顶层 sample 逐字符相同', () {
      expect(
        renderSyndromesArray(),
        equals(
          kDiagnosisTopFields
              .firstWhere((f) => f.key == DiagnosisFields.syndromes)
              .sample,
        ),
      );
      expect(
        renderExcludedArray(),
        equals(
          kDiagnosisTopFields
              .firstWhere((f) => f.key == DiagnosisFields.excluded)
              .sample,
        ),
      );
      expect(
        renderTeachingPlanObject(),
        equals(
          kDiagnosisTopFields
              .firstWhere((f) => f.key == DiagnosisFields.teachingPlan)
              .sample,
        ),
      );
      expect(
        renderOverallObject(),
        equals(
          kDiagnosisTopFields
              .firstWhere((f) => f.key == DiagnosisFields.overall)
              .sample,
        ),
      );
    });
  });

  group('3 元断言（防删字段让测试变空）', () {
    test('各组条数与现网样板一致', () {
      expect(kDiagnosisTopFields.length, equals(11));
      expect(kSyndromeFields.length, equals(9));
      expect(kExcludedFields.length, equals(2));
      expect(kTeachingPlanFields.length, equals(3));
      expect(kOverallFields.length, equals(5));
    });
  });
}
