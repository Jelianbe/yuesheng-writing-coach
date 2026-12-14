// ─────────────────────────────────────────────────────────────
// T-20261214-12 · plot 组摘面必红（AC4 反向证明 · 夹具/注入面级）
//
// 判据来源：`.ai/tasks/backlog/T-20261214-12.md` §二
//
// 本夹具回答：探针读的是**已装配的注入面文本**，不是注册表固定清单。
// 三处注入面（口径同 T-20261206-16 §七静态面表）：
//   ① 短链索引 — `buildSyndromeIndexContent(...)` 行渲染
//      `lib/services/syndrome_kb_content.dart:195-233`
//      （运行时装配点 `lib/services/skill_dispatcher.dart:385-390`）
//   ② 分块要点 — `buildChunkSystemPrompt` → `_activeSyndromeCriteriaLines`
//      `lib/services/chunk_prompt.dart:170-188` / `:237-256`
//   ③ 退化节 — `buildChunkSystemPrompt` → `_chunkDegradedCriteriaBlock`
//      `lib/services/chunk_prompt.dart:142-160`（「跨章依赖判据」留痕节）
//
// 摘面方式（设施层 · 可逆）：只经生产既有的 `disabled` 入参闸（R-009 用户禁用
// 集合）把 `presentationGroup == plot` 的 ID 集传入构造器；不改注册表、不改
// 库常量、不动 prompt 文案与上限。构造器为纯函数，夹具结束无可变状态落库。
//
// 摘面清单**静态解析**注册表 `presentationGroup` 字段，不手抄 ID。
//
// 未覆盖（验不到，如实登记）：
//   · 真机 / 真模型链路——本卡验收面到夹具/注入面级（卡面 §三）；
//   · 运行时经 skill_dispatcher / chat_context_builder 的整链装配——本夹具直连
//     两个公开构造器产物，装配点接线由既有契约测试看守；
//   · training-templates-index 等训练链面——不在本卡三处诊断面内。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chunk_prompt.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart';
import 'package:writingcoach/services/syndrome_registry.dart';

final RegExp _idPattern = RegExp(r'P\d{3}');
final RegExp _indexRowPattern = RegExp(r'^\|\s*(P\d{3})\s*\|', multiLine: true);

List<String> _idsOf(PresentationGroup group) => kSyndromeRegistry
    .where((s) => s.presentationGroup == group)
    .map((s) => s.id)
    .toList();

/// 从面文本抽出去重后的症候 ID 集合（行形态正则取捕获组，否则取整匹配）。
Set<String> _idsIn(String text, RegExp pattern) {
  final ids = <String>{};
  for (final m in pattern.allMatches(text)) {
    ids.add(m.groupCount >= 1 ? m.group(1)! : m.group(0)!);
  }
  return ids;
}

/// 面内分组计数：一条症候在同一面只计 1 条（同 AC3 上屏条目口径）。
/// 分组由注册表静态反查 `presentationGroupOf`——模型不输出此字段
/// （`lib/widgets/diagnosis_card.dart:723-730` 注释同口径）。
Map<PresentationGroup, int> _probe(String text, RegExp pattern) {
  final counts = <PresentationGroup, int>{
    for (final g in PresentationGroup.values) g: 0,
  };
  for (final id in _idsIn(text, pattern)) {
    final group = presentationGroupOf(id);
    if (group != null) counts[group] = counts[group]! + 1;
  }
  return counts;
}

/// 分块 prompt 切片：要点节 / 退化节（边界同
/// `progressive_chunk_syndrome_coverage_test.dart` 的 N4 双向牙）。
/// 纯切片函数；退化节在成员全被摘时整段缺席（构造器返回 ''），此时退化切片为 ''。
({String criteria, String degraded}) _chunkSlices(String prompt) {
  final start = prompt.indexOf('症候判定要点');
  final mid = prompt.indexOf('跨章依赖判据');
  final end = prompt.indexOf('片段窗口边界');
  if (start < 0) return (criteria: '', degraded: '');
  if (mid <= start || end <= mid) {
    // 退化节缺席：要点节切到窗口边界，退化切片为空。
    final degraded = '';
    final criteriaEnd = end > start ? end : prompt.length;
    return (criteria: prompt.substring(start, criteriaEnd), degraded: degraded);
  }
  return (
    criteria: prompt.substring(start, mid),
    degraded: prompt.substring(mid, end),
  );
}

void main() {
  final plotIds = _idsOf(PresentationGroup.plot);
  final descriptionIds = _idsOf(PresentationGroup.description);
  final characterIds = _idsOf(PresentationGroup.character);

  // ── 基线（未摘面）：索引基线口径同装配点 skill_dispatcher.dart:386-389 ──
  final indexBase = buildSyndromeIndexContent(kShortChainExcludedSyndromeIds);
  final chunkBase = buildChunkSystemPrompt();
  final baseSlices = _chunkSlices(chunkBase);
  final indexBaseCounts = _probe(indexBase, _indexRowPattern);
  final criteriaBaseCounts = _probe(baseSlices.criteria, _idPattern);
  final degradedBaseCounts = _probe(baseSlices.degraded, _idPattern);

  // ── 摘面集：索引 = 短链排除并集 ∪ plot；分块 = plot（disabled 闸） ──
  final redactIndex = <String>{...kShortChainExcludedSyndromeIds, ...plotIds};
  final redactChunk = <String>{...plotIds};

  final indexRed = buildSyndromeIndexContent(redactIndex);
  final chunkRed = buildChunkSystemPrompt(redactChunk);
  final redSlices = _chunkSlices(chunkRed);
  final indexRedIds = _idsIn(indexRed, _indexRowPattern);
  final indexRedCounts = _probe(indexRed, _indexRowPattern);
  final criteriaRedCounts = _probe(redSlices.criteria, _idPattern);
  final degradedRedCounts = _probe(redSlices.degraded, _idPattern);

  test('① 静态分组基数：plot 21 / description 11 / character 7（摘面清单真源）', () {
    expect(plotIds.length, 21, reason: '注册表 plot 组基数漂移，先核 records 分册');
    expect(descriptionIds.length, 11);
    expect(characterIds.length, 7);
    expect(kSyndromeRegistry.length, 39);
  });

  test('①-bis 分块 prompt 要点节在位；退化节基线在位、摘面后可整段缺席', () {
    expect(chunkBase.indexOf('症候判定要点'), isNot(-1));
    expect(chunkBase.indexOf('跨章依赖判据'), greaterThan(0));
    expect(baseSlices.criteria, isNotEmpty);
    expect(baseSlices.degraded, isNotEmpty);
    expect(chunkRed.indexOf('症候判定要点'), isNot(-1));
    expect(redSlices.criteria, isNotEmpty);
    // 退化节 5 条成员全属 plot，摘面后整段缺席属预期构造器行为。
    expect(redSlices.degraded, isEmpty);
  });

  group('② 对照（未摘面）：三面 plot 条目 > 0', () {
    test('短链索引：plot > 0，且与注册表派生期望一致', () {
      final expectedPlot = plotIds
          .where((id) => !kShortChainExcludedSyndromeIds.contains(id))
          .length;
      expect(indexBaseCounts[PresentationGroup.plot], expectedPlot);
      expect(indexBaseCounts[PresentationGroup.plot], greaterThan(0));
      expect(
        indexBaseCounts[PresentationGroup.description],
        descriptionIds.length,
      );
      expect(indexBaseCounts[PresentationGroup.character], characterIds.length);
    });

    test('分块要点：plot > 0（已剔退化节与不可诊集）', () {
      final expectedPlot = plotIds
          .where((id) => !kNonDiagnosableSyndromeIds.contains(id))
          .where((id) => !kChunkDegradedCriteriaIds.contains(id))
          .length;
      expect(criteriaBaseCounts[PresentationGroup.plot], expectedPlot);
      expect(criteriaBaseCounts[PresentationGroup.plot], greaterThan(0));
      expect(
        criteriaBaseCounts[PresentationGroup.description],
        descriptionIds.length,
      );
      expect(
        criteriaBaseCounts[PresentationGroup.character],
        characterIds.length,
      );
    });

    test('退化节：plot = 退化集内 plot 成员；description/character = 0', () {
      final expectedPlot = kChunkDegradedCriteriaIds
          .where((id) => presentationGroupOf(id) == PresentationGroup.plot)
          .length;
      expect(degradedBaseCounts[PresentationGroup.plot], expectedPlot);
      expect(degradedBaseCounts[PresentationGroup.description], 0);
      expect(degradedBaseCounts[PresentationGroup.character], 0);
    });
  });

  group('③ 摘面：三面 plot 归 0，description/character 条数不变', () {
    test('短链索引 plot=0，desc/char 与基线逐条一致', () {
      expect(indexRedCounts[PresentationGroup.plot], 0);
      expect(
        indexRedCounts[PresentationGroup.description],
        indexBaseCounts[PresentationGroup.description],
      );
      expect(
        indexRedCounts[PresentationGroup.character],
        indexBaseCounts[PresentationGroup.character],
      );
      final baseIds = _idsIn(indexBase, _indexRowPattern);
      for (final id in plotIds) {
        // 基线本就被短链排除并集剔掉的（P022/P031）不在本面，跳过前提校验。
        if (!baseIds.contains(id)) continue;
        expect(indexRedIds.contains(id), isFalse, reason: '摘面后索引行仍含 plot $id');
      }
    });

    test('分块要点 plot=0，desc/char 与基线逐条一致', () {
      expect(criteriaRedCounts[PresentationGroup.plot], 0);
      expect(
        criteriaRedCounts[PresentationGroup.description],
        criteriaBaseCounts[PresentationGroup.description],
      );
      expect(
        criteriaRedCounts[PresentationGroup.character],
        criteriaBaseCounts[PresentationGroup.character],
      );
      final baseIds = _idsIn(baseSlices.criteria, _idPattern);
      final redIds = _idsIn(redSlices.criteria, _idPattern);
      for (final id in plotIds) {
        // 退化集 / 不可诊集成员本就不在要点节，跳过前提校验。
        if (!baseIds.contains(id)) continue;
        expect(redIds.contains(id), isFalse, reason: '摘面后要点节仍含 plot $id');
      }
    });

    test('退化节 plot=0，desc/char 与基线一致（基线即 0）', () {
      expect(degradedRedCounts[PresentationGroup.plot], 0);
      expect(
        degradedRedCounts[PresentationGroup.description],
        degradedBaseCounts[PresentationGroup.description],
      );
      expect(
        degradedRedCounts[PresentationGroup.character],
        degradedBaseCounts[PresentationGroup.character],
      );
      for (final id in kChunkDegradedCriteriaIds) {
        expect(
          redSlices.degraded.contains(id),
          isFalse,
          reason: '摘面后退化节仍点名 $id',
        );
      }
    });
  });

  group('④ 可逆 / 生产面零残留', () {
    test('构造器纯函数：重传基线 disabled 后两处产物逐字节复原', () {
      expect(
        buildSyndromeIndexContent(kShortChainExcludedSyndromeIds),
        indexBase,
      );
      expect(buildChunkSystemPrompt(), chunkBase);
    });

    test('注册表与库常量未被改动：plot 仍 21 条，索引库常量行仍在', () {
      expect(_idsOf(PresentationGroup.plot).length, 21);
      for (final s in kSyndromeRegistry) {
        expect(kSyndromeIndexContent, contains('| ${s.id} |'));
      }
    });
  });

  group('⑤ 负向对照：探针读面、不读注册表', () {
    test('摘面后面内 plot=0；注册表清单仍 21（若面内仍 >0 ⇒ 探针漏接注入面）', () {
      expect(indexRedCounts[PresentationGroup.plot], 0);
      expect(criteriaRedCounts[PresentationGroup.plot], 0);
      expect(degradedRedCounts[PresentationGroup.plot], 0);
      // 注册表侧视图与面内探针分离：注册表仍是全量 21 条——
      // 若探针直读注册表，此处不会归 0；归 0 即证明探针取的是装配后面文本。
      expect(_idsOf(PresentationGroup.plot).length, 21);
    });
  });
}
