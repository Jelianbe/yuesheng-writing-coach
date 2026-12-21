// ─────────────────────────────────────────────────────────────────────────
// S2-1：分块帧（CHUNK）协议键单一声明 + 样板派生渲染器；merge 帧补充键在此登记。
//
// 声明边界（哪些键在本文件、哪些复用 C-1 的 [DiagnosisFields]，不许第二份）：
// · 分块帧 note 对象的 camel 键在本文件 [ChunkNoteFields] 登记；
// · 排除对象内的 snake 键（syndrome_id / reason）复用 [DiagnosisFields]；
// · redirect 对象三字段（redirect / action_id / text）归 syndrome_redirect.dart
//   净化域（`sanitizeRedirect` 读、`_excludedEntryJson` 写成对），本批不进声明——
//   其键名变更须连同净化器一起走，不在本帧提示词声明内收口；
// · merge 帧独有键 pending_context 在本文件 [MergeFrameFields] 登记；
//   reader_impact / intervention_value / form_fact_count / form_structure 已在
//   [DiagnosisFields]，复用，不重复声明。
//
// 等价判据在 `test/services/chunk_protocol_spec_diff_test.dart`：装配后提示词
// （`kChunkSystemPrompt` 默认产物 + `buildMergePrompt` 默认产物）与派生样板段
// 各钉 len + sha256；改声明键名 / 改派生器分隔符两条负控都必须变红。
//
// 本文件不 import 生产装配点（chunk_prompt / progressive_diagnosis），避免成环。
// ─────────────────────────────────────────────────────────────────────────

import 'diagnosis_protocol_spec.dart';

/// 分块帧 note 对象字段（JSON 内键名原样登记；顺序与现网样板一致）。
abstract class ChunkNoteFields {
  /// 顶层数组键。
  static const String notes = 'notes';

  /// note 对象 camel 键。
  static const String syndromeId = 'syndromeId';
  static const String description = 'description';
  static const String evidence = 'evidence';
  static const String severity = 'severity';
  static const String uncertain = 'uncertain';
  static const String excluded = 'excluded';

  /// 例外引文：JSON 内为 snake 键（对应 Dart 字段名 exceptionQuotes）。
  static const String exceptionQuotes = 'exception_quotes';
}

/// merge 帧独有字段（DIAGNOSIS 帧有、分块帧没有，且未回写 [DiagnosisFields] 的键）。
abstract class MergeFrameFields {
  /// 跨片因果提示标记：缺省 false；仅 merge 帧消费。
  static const String pendingContext = 'pending_context';
}

/// 短名别名：供读 / 写侧紧凑表达式取键，右值就是声明本体，单一真源不变；
/// 别名与声明的一致性由差分护栏测试逐条断言。带 `Chunk` 前缀避免与 C-1
/// `diagnosis_protocol_spec.dart` 的既有别名撞名。
const String kChunkNotesKey = ChunkNoteFields.notes;
const String kChunkSyndromeIdKey = ChunkNoteFields.syndromeId;
const String kChunkDescriptionKey = ChunkNoteFields.description;
const String kChunkEvidenceKey = ChunkNoteFields.evidence;
const String kChunkSeverityKey = ChunkNoteFields.severity;
const String kChunkUncertainKey = ChunkNoteFields.uncertain;
const String kChunkExcludedKey = ChunkNoteFields.excluded;
const String kChunkExceptionQuotesKey = ChunkNoteFields.exceptionQuotes;
const String kPendingContextKey = MergeFrameFields.pendingContext;

/// note 对象样板字段（顺序与现网样板一致）。`excluded` 是嵌套组，
/// 样板文本由 [renderChunkExcludedElement] 派生，`sample` 置空串——
/// 不在本文件存第二份嵌套样板（同 C-1 `kDiagnosisGroupKeys` 纪律）。
const List<ProtocolField> kChunkNoteFields = [
  ProtocolField(key: ChunkNoteFields.syndromeId, sample: '"P001"'),
  ProtocolField(
    key: ChunkNoteFields.description,
    sample: '"简要描述观察到的问题，在原文中的位置"',
  ),
  ProtocolField(key: ChunkNoteFields.evidence, sample: '["具体例句1", "具体例句2"]'),
  ProtocolField(key: ChunkNoteFields.severity, sample: '"L1"'),
  ProtocolField(key: ChunkNoteFields.uncertain, sample: 'false'),
  ProtocolField(key: ChunkNoteFields.excluded, sample: ''),
  ProtocolField(
    key: ChunkNoteFields.exceptionQuotes,
    sample: '["例外依据句1", "例外依据句2"]',
  ),
];

/// 排除对象样板字段（`excluded` 数组元素；顺序与现网样板一致）。
const List<ProtocolField> kChunkExcludedFields = [
  ProtocolField(key: DiagnosisFields.syndromeId, sample: '"P0XX"'),
  ProtocolField(key: DiagnosisFields.reason, sample: '"本片查过但判定不成立的一句话理由"'),
];

/// 分块帧嵌套组键：样板文本一律走子渲染器，[ProtocolField.sample] 必须为空串。
const Set<String> kChunkGroupKeys = {ChunkNoteFields.excluded};

/// 排除对象样板（两行不规则缩进，与现网样板逐字符一致）。
///
/// 第二行的 `redirect` 对象三字段归 syndrome_redirect 净化域（见文件头边界），
/// 此处仅样板字面量出现一次；改 redirect 协议须连同 `sanitizeRedirect` 一起改。
String renderChunkExcludedElement() {
  final head = kChunkExcludedFields
      .map((f) => '"${f.key}": ${f.sample}')
      .join(', ');
  const redirectLiteral =
      '"redirect": {"syndrome_id": "P0XX", "action_id": "AXXX", '
      '"text": "撤销后改道句（逐字取自该症候改道行）"}';
  return '{$head,\n                        $redirectLiteral}';
}

/// 渲染整段分块样板 JSON：note 对象字段间用 `',\n'` 分隔，缩进与现网样板一致；
/// 嵌套组文本由 [renderChunkExcludedElement] 派生（唯一来源）。
String renderChunkNoteExample() {
  final noteBody = kChunkNoteFields
      .map((f) {
        if (f.key == ChunkNoteFields.excluded) {
          return '      "${f.key}": [${renderChunkExcludedElement()}]';
        }
        return '      "${f.key}": ${f.sample}';
      })
      .join(',\n');
  return '{\n  "${ChunkNoteFields.notes}": [\n    {\n$noteBody\n    }\n  ]\n}';
}
