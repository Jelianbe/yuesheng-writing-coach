// proofreading_detector — 校对层确定性工具（T-20261206-17）：R1 重复字 / R2 残句 /
// R3 标点 / R4 实体形态。纯函数、无 IO；只输出行号 + 片段 + 规则号，不接 UI、不改 prompt。

import 'grammar_lexical_detector.dart';

/// 校对规则编号（输出用）。
enum ProofreadingRule {
  repeatedChar('R1'),
  fragment('R2'),
  punctuation('R3'),
  entityForm('R4');

  final String code;
  const ProofreadingRule(this.code);
}

class ProofreadingIssue {
  final ProofreadingRule rule;

  /// 1-based 原文行号；[relatedLine] 是 R4 的第二处行号。
  final int line;
  final int? relatedLine;

  /// [excerpt] 原文片段（≤20 字）；[description] 中性描述，不贴「好/坏」。
  final String excerpt;
  final String description;

  const ProofreadingIssue({
    required this.rule,
    required this.line,
    required this.excerpt,
    required this.description,
    this.relatedLine,
  });
}

/// 实体形态规则（字段口径见 `.ai/reports/2026-12-06-实体形态字段口径草案.md`）。
class EntityFormRule {
  final String entity;
  final Set<String> aliases;
  final String attribute;

  /// 必须含且仅含 1 个捕获组 = 原文形态值；[scopeDistance] 超出视为跨作用域。
  final RegExp valuePattern;
  final int scopeDistance;

  const EntityFormRule({
    required this.entity,
    required this.aliases,
    required this.attribute,
    required this.valuePattern,
    this.scopeDistance = 80,
  });
}

/// 校对检测配置；[enabledRules] 为 null = 全部启用（用于关规则的负向验证）。
class ProofreadingConfig {
  final Set<ProofreadingRule>? enabledRules;
  final List<EntityFormRule> entityFormRules;

  const ProofreadingConfig({
    this.enabledRules,
    this.entityFormRules = const [],
  });

  bool isEnabled(ProofreadingRule rule) =>
      enabledRules == null || enabledRules!.contains(rule);
}

List<ProofreadingIssue> detectProofreadingIssues(
  String text, {
  ProofreadingConfig config = const ProofreadingConfig(),
}) {
  final lines = text.split('\n');
  final issues = <ProofreadingIssue>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trim().isEmpty) continue;
    final scan = _Scan(line, i + 1);
    if (config.isEnabled(ProofreadingRule.repeatedChar)) {
      _checkRepeatedChars(scan);
    }
    if (config.isEnabled(ProofreadingRule.fragment)) _checkFragments(scan);
    if (config.isEnabled(ProofreadingRule.punctuation)) _checkPunctuation(scan);
    issues.addAll(scan.issues);
  }
  if (config.isEnabled(ProofreadingRule.entityForm)) {
    _checkEntityForms(lines, config.entityFormRules, issues);
  }
  issues.sort(_compareIssues);
  return issues;
}

class _Scan {
  _Scan(this.text, this.number);
  final String text;
  final int number;
  final issues = <ProofreadingIssue>[];

  void emit(ProofreadingRule rule, int index, String description) {
    final excerpt = _excerpt(text, index, 12);
    issues.add(
      ProofreadingIssue(
        rule: rule,
        line: number,
        excerpt: excerpt,
        description: description,
      ),
    );
  }
}
// ── R1 相邻重复字（复用 grammar_lexical_detector）─────────────

final RegExp _quotedChar = RegExp(r'「(.)」');

void _checkRepeatedChars(_Scan scan) {
  final reported = <int>{};
  for (final issue in detectGrammarLexicalIssues(scan.text)) {
    if (issue.kind != GrammarIssueKind.dupChar) continue;
    final char = _quotedChar.firstMatch(issue.description)?.group(1);
    if (char == null) continue;
    final index = _firstBadDuplicate(scan.text, char, reported);
    if (index < 0) continue;
    reported.add(index);
    scan.emit(ProofreadingRule.repeatedChar, index, '相邻重复字「$char」');
  }
}

int _firstBadDuplicate(String line, String char, Set<int> skip) {
  final pair = '$char$char';
  var index = line.indexOf(pair);
  while (index >= 0) {
    if (!skip.contains(index) && !_isLegitDuplicate(line, index, char)) {
      return index;
    }
    index = line.indexOf(pair, index + 1);
  }
  return -1;
}

bool _isLegitDuplicate(String line, int index, String char) {
  // 「跑不了了 / 受不了了」：前一字为「不」的「了了」是合法结构。
  return char == '了' && index > 0 && line[index - 1] == '不';
}
// ── R2 残句/句子不完整 ──────────────────────────────────────

/// 悬空从句：句中（非段末）以这些词 + 句末标点收尾。
final RegExp _dangling = RegExp(r'(因为|所以|但是|可是|虽然|如果|即使|只要|由于|为了|随着|后)[。！？]');

/// 「后」前若为这些名词/副词成分，不按悬空从句处理（背后。然后。以后。…）。
const String _guards = '背身以之然最随今此前脑臀幕皇太屋门窗雨落久';

final RegExp _redundantDe = RegExp(r'的([\u4e00-\u9fff])\1[。！？]');

void _checkFragments(_Scan scan) {
  final line = scan.text;
  for (final match in _dangling.allMatches(line)) {
    if (match.start > 0 && _guards.contains(line[match.start - 1])) continue;
    // 只报「同段继续写」的悬空从句；段末的「背后。」可能是正常收束。
    if (line.substring(match.end).trim().isEmpty) continue;
    final label = match.group(1);
    scan.emit(ProofreadingRule.fragment, match.start, '悬空从句「$label」');
  }
  for (final match in _redundantDe.allMatches(line)) {
    scan.emit(ProofreadingRule.fragment, match.start, '「的」后接动词重叠');
  }
}
// ── R3 标点损坏 ────────────────────────────────────────────

void _checkPunctuation(_Scan scan) {
  _checkCommaConjunction(scan);
  if (_count(scan.text, '“') != _count(scan.text, '”') ||
      _count(scan.text, '「') != _count(scan.text, '」')) {
    scan.emit(ProofreadingRule.punctuation, 0, '引号不配对');
  }
  final dash = _singleDashIndex(scan.text);
  if (dash >= 0) scan.emit(ProofreadingRule.punctuation, dash, '单破折号');
}

void _checkCommaConjunction(_Scan scan) {
  final line = scan.text;
  for (var i = 0; i + 1 < line.length; i++) {
    if (line[i] != '，') continue;
    final next = line[i + 1];
    if (next == '和' || next == '与' || next == '及') {
      scan.emit(ProofreadingRule.punctuation, i, '逗号紧接并列连词「$next」');
    } else if (next == '或') {
      final after = i + 2 < line.length ? line[i + 2] : '';
      if (after != '许' && after != '者') {
        scan.emit(ProofreadingRule.punctuation, i, '逗号紧接并列连词「或」');
      }
    }
  }
}

int _singleDashIndex(String line) {
  for (var i = 0; i < line.length; i++) {
    if (line[i] != '—') continue;
    final prev = i > 0 ? line[i - 1] : '';
    final next = i + 1 < line.length ? line[i + 1] : '';
    if (prev != '—' && next != '—') return i;
  }
  return -1;
}
// ── R4 实体形态前后不一致 ──────────────────────────────────

typedef _Mention = ({int line, String value, String excerpt});

void _checkEntityForms(
  List<String> lines,
  List<EntityFormRule> rules,
  List<ProofreadingIssue> issues,
) {
  for (final rule in rules) {
    final conflict = _firstConflict(rule, _collectMentions(lines, rule));
    if (conflict != null) issues.add(conflict);
  }
}

List<_Mention> _collectMentions(List<String> lines, EntityFormRule rule) {
  final mentions = <_Mention>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!rule.aliases.any((alias) => line.contains(alias))) continue;
    for (final match in rule.valuePattern.allMatches(line)) {
      final value = match.group(1);
      if (value == null || value.isEmpty) continue;
      mentions.add((
        line: i + 1,
        value: value,
        excerpt: _excerpt(line, match.start, 14),
      ));
    }
  }
  return mentions;
}

ProofreadingIssue? _firstConflict(
  EntityFormRule rule,
  List<_Mention> mentions,
) {
  for (var i = 0; i < mentions.length; i++) {
    for (var j = i + 1; j < mentions.length; j++) {
      final a = mentions[i];
      final b = mentions[j];
      if ((b.line - a.line).abs() > rule.scopeDistance) continue;
      if (_normalizeValue(a.value) == _normalizeValue(b.value)) continue;
      return ProofreadingIssue(
        rule: ProofreadingRule.entityForm,
        line: a.line,
        relatedLine: b.line,
        excerpt: '${a.excerpt} / ${b.excerpt}',
        description: '${rule.entity}「${rule.attribute}」取值不一致',
      );
    }
  }
  return null;
}

/// 数字归一（一/单=1，两/双/二=2…）；不做语义归一。
String _normalizeValue(String value) {
  var normalized = value.trim();
  const digits = {
    '一': '1',
    '单': '1',
    '二': '2',
    '两': '2',
    '双': '2',
    '三': '3',
    '四': '4',
    '五': '5',
    '六': '6',
    '七': '7',
    '八': '8',
    '九': '9',
    '十': '10',
  };
  for (final entry in digits.entries) {
    normalized = normalized.replaceAll(entry.key, entry.value);
  }
  return normalized;
}
// ── 共用工具 ──────────────────────────────────────────────

int _compareIssues(ProofreadingIssue a, ProofreadingIssue b) {
  final byLine = a.line.compareTo(b.line);
  return byLine != 0 ? byLine : a.rule.index.compareTo(b.rule.index);
}

/// 取 [index] 附近 ±[radius] 字的片段，去首尾空白并截到 20 字。
String _excerpt(String line, int index, int radius) {
  final start = index - radius < 0 ? 0 : index - radius;
  final end = index + radius > line.length ? line.length : index + radius;
  final text = line.substring(start, end).trim();
  return text.length <= 20 ? text : '${text.substring(0, 20)}…';
}

int _count(String source, String unit) => unit.allMatches(source).length;
