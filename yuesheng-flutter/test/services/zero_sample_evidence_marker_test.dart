// ─────────────────────────────────────────────────────────────
// 零样本·待证 打标守卫测试（2026-12-21 舰长批 · 第四件）
//
// ★ 本文件**只验元数据打标，不验模型行为**：
//   - 12 条零样本症候的 `evidenceStatus` = kEvidenceZeroSamplePending；
//   - 其余 27 条 `evidenceStatus` 为 null；
//   - 12 条的 `keyword/oneLine/trainingLine` 三字段与本批前逐字一致
//     （原文写死在下方期望值表，防以后被顺手改判据面）。
//
// 口径：`evidenceStatus` 仅元数据 / 报告打标，任何 prompt 拼装面不得读取；
//   打标不改判据正文、不改 `position/level`、不删条、不降权。
//   这 12 条任何一条出现在用户面板上都是我们自己的判断，不得对外表述为
//   「编辑也这么说」。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/syndrome_registry.dart';

/// 12 条零样本·待证症候：三字段原文期望值（逐字锁定，改动须另报批）。
const Map<String, Map<String, String>> _zeroSampleLocked = {
  'P012': {
    'keyword': '结尾仓促/烂尾',
    'oneLine': '收束无满足感，机械降神；或伏笔裸露/烂尾/解释式回收',
    'trainingLine': '收束仓促或机械降神，读者没有满足感；伏笔裸露、烂尾、解释式回收',
  },
  'P013': {
    'keyword': '高潮执行不到位',
    'oneLine': '铺垫做好了但高潮段落无冲击力；关键胜利/优势展示无情绪回报，读者不"爽"',
    'trainingLine': '铺垫做好了但高潮段落本身没有执行到位；关键胜利/优势展示无情绪回报，读者不"爽"',
  },
  'P014': {
    'keyword': '情节依赖巧合',
    'oneLine': '推进靠偶然事件而非角色主动选择',
    'trainingLine': '情节推动依赖巧合而非角色主动选择',
  },
  'P015': {
    'keyword': '角色中途崩坏',
    'oneLine': '连载中角色行为偏离前期建立的模式',
    'trainingLine': '角色连载中途行为未经铺垫地偏离前期形象',
  },
  'P016': {
    'keyword': '场景切换生硬',
    'oneLine': '过渡靠"镜头一转"，无感官/情绪连接',
    'trainingLine': '场景衔接缺乏流畅感，切换产生断裂',
  },
  'P020': {
    'keyword': '追读动力不足',
    'oneLine': '长线悬念/情感绑定/主线牵引弱，连载中弃书',
    'trainingLine': '长线悬念/情感绑定/主线牵引弱，连载中弃书',
  },
  'P023': {
    'keyword': '设定矛盾',
    'oneLine': '世界观设定前后冲突，规则/时间线/能力不自洽',
    'trainingLine': '世界观设定前后冲突，规则/时间线/能力不自洽',
  },
  'P029': {
    'keyword': '对手无利益动机',
    'oneLine': '反派为坏而坏、降智送人头，无利益动机，冲突失真张力崩坏',
    'trainingLine': '反派降智——放着自己的资源不用非要无脑死磕，高手博弈只为利益与活路，利益冲突到位矛盾自然爆发',
  },
  'P032': {
    'keyword': '翻译腔/外来语',
    'oneLine': '句子带着翻译腔（长定语、名物化、被动堆砌、It is…式抽象）或被外来语/音译词打断语流',
    'trainingLine': '翻译腔/外来语干扰——长定语前置、名词化堆叠、被动句滥用、生硬音译词打断中文语感，读起来像机翻不像人写',
  },
  'P033': {
    'keyword': '冲突模式重复未递进',
    'oneLine': '同一模式重复多次但强度未递增，读者第二次就摸清规律，后续只是音量调大',
    'trainingLine':
        '连续场景/段落结构相同（如都是"异常→紧张→虚惊一场"），但威胁程度、信息量、情绪强度没有递增——读者第二次就摸清规律，第三次只是把音量调大',
  },
  'P037': {
    'keyword': '主线失焦/剪裁无主干',
    'oneLine': '素材都好但彼此散落，找不到贯穿全篇的单一矛盾或红线——每个单场都合格，合起来不成篇',
    'trainingLine': '用一句话写出「主角此刻最想得到什么、谁挡着」；写不出就把当前素材按这句话重排，删掉不服务它的',
  },
  'P038': {
    'keyword': '空间/时间描写顺序错乱',
    'oneLine': '空间感官或时间感官的描写顺序与因果/感知顺序不符——先写结果后写过程、空间跳接无过渡、时间倒错无提示，读者需自行脑补顺序',
    'trainingLine': '把描写按「感知到达顺序」或「因果发生顺序」重排：先过程后结果、先近后远或先整体后局部、倒叙须有明确提示',
  },
};

void main() {
  final byId = {for (final r in kSyndromeRegistry) r.id: r};

  test('12 条零样本症候 evidenceStatus 打标为 zero-sample，其余 27 条为 null', () {
    expect(byId.length, 39, reason: '注册表总条数与预期不符');
    expect(_zeroSampleLocked.length, 12);

    for (final entry in byId.values) {
      if (_zeroSampleLocked.containsKey(entry.id)) {
        expect(
          entry.evidenceStatus,
          kEvidenceZeroSamplePending,
          reason: '${entry.id} 应打标 zero-sample',
        );
      } else {
        expect(
          entry.evidenceStatus,
          isNull,
          reason: '${entry.id} 未列入零样本清单，evidenceStatus 必须为 null',
        );
      }
    }
  });

  test('12 条打标症候的 keyword/oneLine/trainingLine 三字段逐字锁定', () {
    for (final entry in _zeroSampleLocked.entries) {
      final record = byId[entry.key];
      expect(record, isNotNull, reason: '注册表缺 ${entry.key}');
      final locked = entry.value;
      expect(
        record!.keyword,
        locked['keyword'],
        reason: '${entry.key} keyword 漂移',
      );
      expect(
        record.oneLine,
        locked['oneLine'],
        reason: '${entry.key} oneLine 漂移',
      );
      expect(
        record.trainingLine,
        locked['trainingLine'],
        reason: '${entry.key} trainingLine 漂移',
      );
    }
  });

  test('evidenceStatus 不出现清单外取值', () {
    for (final entry in byId.values) {
      if (entry.evidenceStatus != null) {
        expect(
          entry.evidenceStatus,
          kEvidenceZeroSamplePending,
          reason: '${entry.id} 出现未登记的 evidenceStatus 取值',
        );
      }
    }
  });
}
