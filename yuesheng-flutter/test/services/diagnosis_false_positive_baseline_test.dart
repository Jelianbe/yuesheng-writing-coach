// ─────────────────────────────────────────────────────────────
// 诊断误报回归 · 卡面来打四跑包三条（错例基准 v1 的 B 部分）
//
// 基准：.ai/baselines/诊断错例基准-v1.md（第 6 / 7 / 8 条）
// 原文：_samples/卡面来打-四跑诊断综合包.md §2（行号以该包为准）
//
// 这三条都是「四跑报过、人核为不构成矛盾」的候选：
//   1. 铁器伤害规则 L143/145 对照 L527、L569
//   2. 时间线 L277（四年）/ L371（三年）/ L323（六年）
//   3. 名字规则 L413（其他拟态恶魔都没名字）/ L455（我也有一个，叫克里斯汀）
//
// 核实口径：本仓的矛盾判定分两层 —— LLM 层（P023 判据）与确定性层
// （conflict_detector.detectWorldConflicts）。确定性层可直接断言；LLM 层只能
// 钉「判据是否在位」。因此：
//   · 判据在位 + 确定性层不产出 ⇒ 常规回归（铁器、时间线）
//   · 判据缺豁免 ⇒ 无法证明判对，写 skip 并注明待修（名字）
// 本文件不改任何判据 / prompt / 5 条上限。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chunk_exception_guide_data.dart';
import 'package:writingcoach/services/conflict_detector.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart';
import 'package:writingcoach/types/character_types.dart';

CharacterAssertion _a({
  required String attribute,
  required String value,
  required int chapter,
  required int timestamp,
  String evidence = '原文片段',
}) {
  return CharacterAssertion(
    attribute: attribute,
    value: value,
    chapter: chapter,
    timestamp: timestamp,
    status: 'confirmed',
    evidence: evidence,
    stale: false,
  );
}

void main() {
  group('B1 铁器伤害规则（L143/145 对照 L527、L569）', () {
    test('P023 判据在位：合理能力变化与规则留白都不判矛盾', () {
      final p023 = getSyndromeContent(['P023']);
      expect(
        p023,
        contains('角色成长导致的合理能力变化——有铺垫的升级不算矛盾'),
        reason: '删掉该例外 ⇒ 铁器 143/145 这类"能破皮不致命"会被判成矛盾',
      );
      expect(
        p023,
        contains('留白设定——未明确过的规则不构成'),
        reason: '删掉该例外 ⇒ 未写死的伤害规则会被倒推成前后不一致',
      );
      expect(p023, contains('拿不出文本证据的'), reason: '证据核验是"不自动判矛盾"的最后一道判据');
    });

    test('分块例外指引要求指认「铺垫句位置」', () {
      final guide = buildChunkExceptionGuide();
      expect(guide, contains('P023例外（须指认）'));
      expect(
        guide,
        contains('能力变化须指出铺垫句位置'),
        reason: '去掉"须指认"⇒ 能力变化可被随口判成设定矛盾',
      );
    });

    test('确定性设定层：同章两种措辞不产出「不一致」', () {
      final result = detectWorldConflicts([
        (
          name: '铁器伤害规则',
          assertions: [
            _a(
              attribute: '对拟态恶魔的伤害',
              value: '难以造成伤害',
              chapter: 1,
              timestamp: 100,
              evidence: '你忘了铁器难以对我们造成伤害吗？',
            ),
            _a(
              attribute: '对拟态恶魔的伤害',
              value: '破皮后自愈',
              chapter: 1,
              timestamp: 200,
              evidence: '伤口流下一行血后缓缓愈合',
            ),
          ],
        ),
      ]);
      expect(result, isEmpty, reason: '143「难以」不是「不能」，145 是同规则下的破皮+自愈；同章豁免');
    });

    test('确定性设定层：利爪/肘击与铁器不是同一属性，不比较', () {
      final result = detectWorldConflicts([
        (
          name: '铁器伤害规则',
          assertions: [
            _a(attribute: '铁器伤害', value: '难以造成伤害', chapter: 1, timestamp: 100),
            _a(attribute: '利爪伤害', value: '留下三道抓痕', chapter: 4, timestamp: 200),
            _a(attribute: '肘击伤害', value: '砸中腹部', chapter: 4, timestamp: 300),
          ],
        ),
      ]);
      expect(result, isEmpty, reason: '527 是利爪、569 是手肘，均非铁器');
    });
  });

  group('B2 时间线（L277 / L371 / L323）', () {
    test('P023 判据在位：欠指明不得判矛盾、不得补全唯一时间点', () {
      final p023 = getSyndromeContent(['P023']);
      expect(p023, contains('欠指明（文本根本没给足够信息）'));
      expect(p023, contains('第 (4) 类不得判为矛盾'), reason: '删掉四分法 ⇒ 信息不足的时长会被判成硬矛盾');
      expect(p023, contains('禁止在文本未给足时间信息时'), reason: '删掉该纪律 ⇒ 模型会替作者补一个唯一时间点');
    });

    test('确定性设定层：三个不同主体的时长不是同一属性，不产出矛盾', () {
      final result = detectWorldConflicts([
        (
          name: '时间口径',
          assertions: [
            _a(
              attribute: '穿越时长',
              value: '四年',
              chapter: 2,
              timestamp: 100,
              evidence: '他穿越到这四年了',
            ),
            _a(
              attribute: '入队时长',
              value: '三年',
              chapter: 3,
              timestamp: 200,
              evidence: '倒是你，三年了',
            ),
            _a(
              attribute: '离乡时长',
              value: '快六年',
              chapter: 2,
              timestamp: 300,
              evidence: '已经快六年没回去了',
            ),
          ],
        ),
      ]);
      expect(result, isEmpty, reason: '277/371/323 指代不同主体，4−3=1 年差自洽');
    });
  });

  group('B3 名字规则（L413 / L455）', () {
    test(
      '期望：413 与 455 不构成矛盾（455 自带「普遍」例外说明）',
      () {
        // 确定性层：同章豁免 ⇒ 不产出。
        final result = detectWorldConflicts([
          (
            name: '拟态恶魔命名',
            assertions: [
              _a(
                attribute: '是否有名字',
                value: '其他拟态恶魔都没有名字',
                chapter: 2,
                timestamp: 100,
                evidence: '而且其他拟态恶魔都没有名字',
              ),
              _a(
                attribute: '是否有名字',
                value: '我也有一个，叫克里斯汀',
                chapter: 2,
                timestamp: 200,
                evidence: '其实我也有一个，叫克里斯汀，不过团队的大家普遍都没名字',
              ),
            ],
          ),
        ]);
        expect(result, isEmpty);
        // LLM 层：P023 需有「概称/普遍 + 例外」豁免，当前判据不存在。
        expect(getSyndromeContent(['P023']), contains('概称'));
      },
      skip:
          '待修：P023 判据只有「局部接缝矛盾本片即判」与三类例外（信息差/能力变化/留白），'
          '没有「概称（普遍/一般）+ 例外」豁免；413/455 同属第 2 章，静态无法证明 LLM '
          '不会按局部接缝矛盾报出。需真跑核实或补判据（走 R-027 报批）。',
    );
  });
}
