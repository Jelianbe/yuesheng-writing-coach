// ─────────────────────────────────────────────────────────────
// cooccurrence_adjudication_data — 类6 共现裁决表（T-20261221-05 第 2 批 · D′）
//
// 设计稿：`.ai/reports/2026-12-23-报批稿-注入面结构整改-修订v2.md` §4.0–§4.5。
//
// 10 对共现裁决的**单一真源**：文本面（分块链 + 短链首轮块双馈，零复制）
// 与执行面（`adjudicateCooccurrence` 硬兜底）同读本表，不允许各写一份口径。
//
// schema：
//   · `pairId`   裁决对编号（D1…D10）；
//   · `a` / `b`  两条症候 ID。主从对：`a` = 主条、`b` = 从条；
//                互斥对：二者平级，不存在主从；
//   · `kind`     主从（primarySecondary）/ 互斥（mutuallyExclusive）；
//   · `status`   active（注入 + 可硬裁）/ pendingSample（**不注入、不参与
//                硬裁、不进 prompt 任何一块**，规则文本只存表内）；
//   · `ruleText` 裁决句，G1 两句式：「同段先判 <主>；<主> 成立时不再另出
//                <从> 的判词。若 <主> 不成立而 <从> 形态仍在，才出 <从>。」
//
// 红线：本表只登记 v2 §4.0 的 10 对；其余 32 对维持「待证据成熟再裁」，
// 不立规则、不立卡。12 条零样本（P012/P013/P014/P015/P016/P020/P023/
// P029/P032/P033/P037/P038）行为/样本/权重面一条不动。
// ─────────────────────────────────────────────────────────────

/// 裁决对类型：主从（先判主条，主条成立不再单报从条）/ 互斥（分层并报，
/// 禁止连带，须模型判断哪边成立，无确定信号可硬裁）。
enum CooccurrenceKind { primarySecondary, mutuallyExclusive }

/// 裁决对状态：active 进注入面且可被执行面硬兜底；pendingSample 挂起待样本，
//  代码内不生效（§4.5-1）。
enum CooccurrenceStatus { active, pendingSample }

/// 单条共现裁决规则（不可变）。
class CooccurrenceRule {
  /// 裁决对编号（D1…D10）。
  final String pairId;

  /// 主条（互斥对为平级第一条）。
  final String a;

  /// 从条（互斥对为平级第二条）。
  final String b;

  /// 主从 / 互斥。
  final CooccurrenceKind kind;

  /// active / pendingSample。
  final CooccurrenceStatus status;

  /// 裁决句（G1 两句式）。
  final String ruleText;

  const CooccurrenceRule({
    required this.pairId,
    required this.a,
    required this.b,
    required this.kind,
    required this.status,
    required this.ruleText,
  });

  /// 是否进注入面（pendingSample 一律不进）。
  bool get isActive => status == CooccurrenceStatus.active;
}

/// 10 对共现裁决（v2 §4.0 表 4.0 逐对落表）。
///
/// D5 / D8 为互斥对、各仅 2 条判词且无确定性信号 ⇒ `pendingSample`
/// （§4.5-1）：不注入、不硬裁；激活条件见 v2 §4.5-2。
const List<CooccurrenceRule> kCooccurrenceRules = [
  // D1 P002-P004 主从：先按 P002 查信息倾泻；剔除设定段后剩余仍无新事件/
  // 新冲突，才归 P004。
  CooccurrenceRule(
    pairId: 'D1',
    a: 'P002',
    b: 'P004',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先判 P002（信息倾泻）；P002 成立时不再另出 P004 的判词。'
        '若 P002 不成立、剔除设定段后剩余仍无新事件/新冲突，才出 P004。',
  ),
  // D2 P011-P002 主从（位置首问）：开篇先判 P011（前 300 字有无冲突/
  // 悬念/反常）；钩子成立后再查 P002。
  CooccurrenceRule(
    pairId: 'D2',
    a: 'P011',
    b: 'P002',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先判 P011（开篇钩子：前 300 字有无冲突/悬念/反常）；'
        'P011 成立时不再另出 P002 的判词。'
        '若 P011 不成立而 P002 形态（设定成块倾泻）仍在，才出 P002。',
  ),
  // D3 P003-P021 主从：先判 P003（谁在看、视角是否锁定）；锁定后仍无
  // 感官锚点才归 P021。
  CooccurrenceRule(
    pairId: 'D3',
    a: 'P003',
    b: 'P021',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先判 P003（谁在看、视角是否锁定）；P003 成立时不再另出 P021 的判词。'
        '若 P003 已锁定、仍无感官锚点，才出 P021。',
  ),
  // D4 P021-P004 主从：先查 P021 有无感官锚点；有锚点但事件不进才归 P004。
  CooccurrenceRule(
    pairId: 'D4',
    a: 'P021',
    b: 'P004',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先判 P021（有无感官锚点/画面感）；P021 成立时不再另出 P004 的判词。'
        '若已有感官锚点但事件不进，才出 P004。',
  ),
  // D5 P006-P021 互斥（表面区分）· 待样本：有修饰词但无物象归 P006；
  // 有物象但概述化归 P021；两者皆备各报一条并分别定位。
  CooccurrenceRule(
    pairId: 'D5',
    a: 'P006',
    b: 'P021',
    kind: CooccurrenceKind.mutuallyExclusive,
    status: CooccurrenceStatus.pendingSample,
    ruleText:
        '有修饰词但无物象归 P006；有物象但概述化归 P021；'
        '两者皆备各报一条并分别定位。',
  ),
  // D6 P008-P021 主从：先查人物语言/行为是否可互换（P008），再查环境/
  // 动作锚点（P021）。
  CooccurrenceRule(
    pairId: 'D6',
    a: 'P008',
    b: 'P021',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先判 P008（人物语言/行为是否可互换、扁平）；'
        'P008 成立时不再另出 P021 的判词。'
        '若 P008 不成立而环境/动作锚点缺失，才出 P021。',
  ),
  // D7 P011-P019 主从（位置路由）：前 300 字/开篇归 P011，章末/悬置
  // 归 P019。
  CooccurrenceRule(
    pairId: 'D7',
    a: 'P011',
    b: 'P019',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先按位置路由：开篇/前 300 字归 P011，章末/悬置归 P019；'
        'P011 成立时不再另出 P019 的判词。'
        '若 P011 不成立而章末收束乏力/悬置无牵引形态仍在，才出 P019。',
  ),
  // D8 P018-P021 互斥（分层并报，禁止连带）· 待样本：P018 只判字句层；
  // P021 只判场景成像；不得连带互报，各报各定位。
  CooccurrenceRule(
    pairId: 'D8',
    a: 'P018',
    b: 'P021',
    kind: CooccurrenceKind.mutuallyExclusive,
    status: CooccurrenceStatus.pendingSample,
    ruleText: 'P018 只判字句层；P021 只判场景成像；不得连带互报，各报各定位。',
  ),
  // D9 P026-P004 主从：先按 P026 查独白有无收敛/决策推进；无推进的独白
  // 归 P026 单挂；独白之外另有静态描写打转才归 P004。
  CooccurrenceRule(
    pairId: 'D9',
    a: 'P026',
    b: 'P004',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先判 P026（独白有无收敛/决策推进）；P026 成立时不再另出 P004 的判词。'
        '若独白有收敛/决策推进、独白之外另有静态描写打转，才出 P004。',
  ),
  // D10 P006-P011 主从：P011 先判钩子有无；钩子成立后 P006 再查密度；
  // 钩子不成立的开篇不附挂 P006。
  CooccurrenceRule(
    pairId: 'D10',
    a: 'P011',
    b: 'P006',
    kind: CooccurrenceKind.primarySecondary,
    status: CooccurrenceStatus.active,
    ruleText:
        '同段先判 P011（开篇钩子有无）；P011 成立后再由 P006 查字句密度，'
        'P011 不成立的开篇不附挂 P006。'
        '若 P011 不成立而 P006 形态（字句堆砌/修饰堆叠）仍在，才出 P006。',
  ),
];

/// 进注入面的 active 规则（pendingSample 一律过滤）。
List<CooccurrenceRule> get activeCooccurrenceRules =>
    kCooccurrenceRules.where((r) => r.isActive).toList(growable: false);

/// 装配共现裁决块（文本面双馈：分块链与短链首轮块同读此函数 ⇒ 两链同文）。
///
/// [disabled] = 用户永久关闭的症候 ID 集合（R-009 门控：裁决行涉及被关
/// 症候 ⇒ 剔除该行，同 `_firstRoundExceptionGuide` 口径）。
/// [band] 预留位置路由入参；本表裁决句的位置口径已写在 ruleText 内，
/// 装配层不按 band 再过滤。
///
/// 无任何可注入行 ⇒ 返回空串（调用方按空串不占位处理）。
String buildCooccurrenceAdjudicationBlock({
  Set<String> disabled = const {},
  String? band,
}) {
  final rows = activeCooccurrenceRules
      .where((r) => !disabled.contains(r.a) && !disabled.contains(r.b))
      .toList();
  if (rows.isEmpty) return '';
  const header = '## 共现裁决（同段先判主条；主条成立时不再另出从条判词）：';
  final lines = rows
      .map((r) => '- ${r.pairId} ${r.a}·${r.b}：${r.ruleText}')
      .join('\n');
  return '$header\n$lines';
}
