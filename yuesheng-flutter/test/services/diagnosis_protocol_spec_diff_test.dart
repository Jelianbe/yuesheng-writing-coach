// ignore_for_file: avoid_print
// ─────────────────────────────────────────────────────────────────────────
// 本测试是 C-1 第二步的等价判据：spec 派生渲染器与整条协议后缀都钉在
// 切换前实测的 golden 上。切换后常量就是渲染器的产物，「渲染器 vs 常量切片」
// 会变成自证，故 golden 是唯一判据；本文件不吃快照，UPDATE_SNAPSHOTS 不适用。
// 改期望值 ≡ 声明行为变更：任何漂移都要先核现网协议，再回改本文件的判定。
// 切片定位失败一律 throw（fail-closed），不许 fallback 到空串或跳过。
// ─────────────────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chat_service.dart';
import 'package:writingcoach/services/diagnosis_protocol_spec.dart';

/// 样板 JSON 段 golden（T-20261219-21 重钉：954 → 1003，新增 current_goals 样例）。
const int kGoldenExampleLen = 1003;
const String kGoldenExampleSha256 =
    '4adaa3903bf98867dde55f35b6ac16dea240aefb4b78c5373c48715cd3e5eee3';

/// 整条诊断协议后缀 golden（T-20261219-21 重钉：1282 → 1331，含前后说明文字）。
const int kGoldenSuffixLen = 1331;
const String kGoldenSuffixSha256 =
    '30f945d65533e8d693d4bb671d5dd798787b36cf9d46e9e52cb9d8118bd32b07';

const String _startMark = '[YS_DIAGNOSIS]\n';
const String _endMark = '\n[/YS_DIAGNOSIS]';

/// 从协议后缀里切出样板 JSON 段：起点为 `[YS_DIAGNOSIS]\n` 之后，
/// 终点为 `\n[/YS_DIAGNOSIS]` 之前。定位失败即抛错，不静默降级。
String _sliceExample(String suffix) {
  final start = suffix.indexOf(_startMark);
  final bodyStart = start + _startMark.length;
  final end = suffix.indexOf(_endMark, bodyStart);
  if (start < 0 || end <= bodyStart) {
    throw StateError(
      '样板段切片定位失败：start=$start end=$end。'
      '协议标记形态已变，须先核 chat_service.dart 的 kDiagnosisProtocolSuffix，'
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

/// 按渲染展开顺序拼出声明键序：嵌套组展开为其内部键，其余顶层键单列。
List<String> _declaredFlatKeys() {
  final nested = <String, List<ProtocolField>>{
    DiagnosisFields.syndromes: kSyndromeFields,
    DiagnosisFields.excluded: kExcludedFields,
    DiagnosisFields.teachingPlan: kTeachingPlanFields,
    DiagnosisFields.overall: kOverallFields,
  };
  final out = <String>[];
  for (final top in kDiagnosisTopFields) {
    final inner = nested[top.key];
    out.add(top.key);
    if (inner != null) {
      out.addAll(inner.map((f) => f.key));
    }
  }
  return out;
}

void main() {
  late String example;
  late String suffix;

  setUp(() {
    example = renderDiagnosisProtocolExample();
    suffix = ChatService.kDiagnosisProtocolSuffix;
  });

  group('1 渲染产物 golden（样板段 + 整条协议串）', () {
    test('样板段长度与摘要钉在 golden', () {
      print(
        '[protocol-spec] example len=${example.length} '
        'sha256=${_sha256(example)}',
      );
      expect(
        example.length,
        equals(kGoldenExampleLen),
        reason: '样板段长度与 golden 不一致。',
      );
      expect(
        _sha256(example),
        equals(kGoldenExampleSha256),
        reason: '样板段摘要与 golden 不一致；长度见上方读数。',
      );
    });

    test('整条协议后缀长度与摘要钉在 golden', () {
      print(
        '[protocol-spec] suffix  len=${suffix.length} '
        'sha256=${_sha256(suffix)}',
      );
      expect(
        suffix.length,
        equals(kGoldenSuffixLen),
        reason: '协议后缀长度与 golden 不一致。',
      );
      expect(
        _sha256(suffix),
        equals(kGoldenSuffixSha256),
        reason: '协议后缀摘要与 golden 不一致；长度见上方读数。',
      );
    });

    test('后缀内嵌的样板段与渲染产物逐字符相同（标记结构未坏）', () {
      expect(_sliceExample(suffix), equals(example), reason: '后缀切片与渲染产物不一致。');
    });
  });

  group('2 字段声明自检', () {
    test('扁平键序与声明逐个相等', () {
      expect(
        _keysIn(example),
        equals(_declaredFlatKeys()),
        reason: '扁平键集合或顺序与声明不一致。',
      );
    });

    test('四组嵌套字段的键序与各自子段逐个相等', () {
      final groups = <String, List<ProtocolField>>{
        DiagnosisFields.syndromes: kSyndromeFields,
        DiagnosisFields.excluded: kExcludedFields,
        DiagnosisFields.teachingPlan: kTeachingPlanFields,
        DiagnosisFields.overall: kOverallFields,
      };
      for (final entry in groups.entries) {
        final body = _extractObject(example, entry.key);
        final declared = entry.value.map((f) => f.key).toList();
        expect(
          _keysIn(body),
          equals(declared),
          reason: '`${entry.key}` 子段键序与声明不一致。',
        );
      }
    });

    test('嵌套组的 sample 必须为空串（禁止同文件存第二份嵌套样板）', () {
      for (final key in kDiagnosisGroupKeys) {
        final field = kDiagnosisTopFields.firstWhere((f) => f.key == key);
        expect(
          field.sample,
          isEmpty,
          reason:
              '嵌套组 `${key}` 的 sample 非空 = 同文件出现第二份嵌套样板，'
              '改声明时 prompt 不会跟着变（负控 N1 实证过）。',
        );
      }
    });

    test('嵌套组渲染器非空，且已被顶层渲染真正消费', () {
      final rendered = <String, String>{
        DiagnosisFields.syndromes: renderSyndromesArray(),
        DiagnosisFields.excluded: renderExcludedArray(),
        DiagnosisFields.teachingPlan: renderTeachingPlanObject(),
        DiagnosisFields.overall: renderOverallObject(),
      };
      rendered.forEach((key, text) {
        expect(text.trim(), isNotEmpty, reason: '`$key` 渲染器产出空串。');
        expect(
          example.contains('"$key": $text'),
          isTrue,
          reason: '`$key` 的渲染器产出没有被顶层样板消费（顶层仍在用别的来源）。',
        );
      });
    });

    /// T-20261219-21：新增字段一律插在 `overall` **之前**。
    ///
    /// 为什么单列一条：装配渲染器按 `kDiagnosisTopFields` 顺序拼根对象，
    /// 若只比「渲染产物 vs 声明顺序」，把新字段挪到 `overall` 之后两边会
    /// 同步挪动 ⇒ 断言恒绿（必红② 因此失效）。这一条把「末键 = overall」
    /// 显式钉死，挪位即红。
    test('overall 必须是根对象末键（新字段不得追加在它之后）', () {
      expect(
        kDiagnosisTopFields.last.key,
        equals(DiagnosisFields.overall),
        reason: '根对象末键必须是 overall；新增字段请插在它之前。',
      );
      // 渲染产物同向核对：`overall` 段必须出现在它之前那个顶层字段之后。
      expect(
        example.indexOf('"${DiagnosisFields.overall}":'),
        greaterThan(example.lastIndexOf('"${DiagnosisFields.blockingLayer}":')),
        reason: '渲染产物的 overall 段未排在 blocking_layer 之后 ⇒ 顺序被打乱。',
      );
    });
  });

  group('3 元断言（防删字段让测试变空）', () {
    test('各组条数与 golden 声明一致', () {
      expect(kDiagnosisTopFields.length, equals(12));
      expect(kSyndromeFields.length, equals(9));
      expect(kExcludedFields.length, equals(2));
      expect(kTeachingPlanFields.length, equals(3));
      expect(kOverallFields.length, equals(5));
    });
  });
}
