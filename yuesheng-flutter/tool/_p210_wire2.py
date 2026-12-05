# -*- coding: utf-8 -*-
"""P2-10：focus_card_builder 加三轴字段 + progressNarrative + growth_page/focus_card 接线。"""
import sys

FB = r"D:\ai-teacher\yuesheng-flutter\lib\services\focus_card_builder.dart"
GPG = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\growth_page.dart"
FC = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\focus_card.dart"

# ── 1. focus_card_builder ──
d = open(FB, encoding="utf-8").read()

# FocusCardData 字段
A = (
    "  /// 停滞信号（detectStagnation 产物）\n"
    "  final bool stagnated;\n\n"
    "  final String? stagnationReason;\n\n"
    "  const FocusCardData({\n"
    "    required this.focusId,\n"
    "    required this.focusName,\n"
    "    required this.focusScore,\n"
    "    required this.reason,\n"
    "    required this.skillLevel,\n"
    "    required this.intervention,\n"
    "    required this.stagnated,\n"
    "    this.stagnationReason,\n"
    "  });"
)
N = (
    "  /// 停滞信号（detectStagnation 产物）\n"
    "  final bool stagnated;\n\n"
    "  final String? stagnationReason;\n\n"
    "  /// P2-10 三轴收束：教学阶段（P 系，来自成长总览）\n"
    "  final TeachingPhase? phase;\n\n"
    "  /// P2-10 三轴收束：零基础等级（N 系）\n"
    "  final BeginnerLevel? beginnerLevel;\n\n"
    "  /// P2-10 三轴收束：一句话坐标叙事「你在哪 → 下一步练什么」\n"
    "  final String progressNarrative;\n\n"
    "  const FocusCardData({\n"
    "    required this.focusId,\n"
    "    required this.focusName,\n"
    "    required this.focusScore,\n"
    "    required this.reason,\n"
    "    required this.skillLevel,\n"
    "    required this.intervention,\n"
    "    required this.stagnated,\n"
    "    this.stagnationReason,\n"
    "    this.phase,\n"
    "    this.beginnerLevel,\n"
    "    required this.progressNarrative,\n"
    "  });"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)

# buildFocusCardData 签名加参数
A = (
    "FocusCardData? buildFocusCardData({\n"
    "  required StudentProfile profile,\n"
    "  required List<SyndromeTrainingStats> trainingStats,\n"
    "}) {"
)
N = (
    "FocusCardData? buildFocusCardData({\n"
    "  required StudentProfile profile,\n"
    "  required List<SyndromeTrainingStats> trainingStats,\n"
    "  TeachingPhase? phase,\n"
    "  BeginnerLevel? beginnerLevel,\n"
    "}) {"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)

# 构造加字段
A = (
    "    stagnated: stagnation.stagnated,\n"
    "    stagnationReason: stagnation.reason,\n"
    "  );\n"
    "}"
)
N = (
    "    stagnated: stagnation.stagnated,\n"
    "    stagnationReason: stagnation.reason,\n"
    "    phase: phase,\n"
    "    beginnerLevel: beginnerLevel,\n"
    "    progressNarrative: buildProgressNarrative(\n"
    "      phase: phase,\n"
    "      beginnerLevel: beginnerLevel,\n"
    "      focusName: top.name,\n"
    "      skillLevel: record?.level ?? SkillLevel.l1,\n"
    "      intervention: interventionLevelForTrainingCount(\n"
    "        stats?.total ?? 0,\n"
    "        currentSeverity: agg.latestSeverity,\n"
    "      ),\n"
    "    ),\n"
    "  );\n"
    "}"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)

# 纯函数 buildProgressNarrative 追加到文件尾
d = d.rstrip() + """

/// P2-10 三轴收束：把 P 系（阶段）/ N 系（零基础）/ 技能层级 / 介入级别
/// 四套坐标压成一句「你在哪 → 下一步练什么」。纯展示，不评判（R-009）。
///
/// 规则：N 系优先（教学起点坐标）；无 N 系回退 P 系；都无 → 只报焦点。
String buildProgressNarrative({
  required TeachingPhase? phase,
  required BeginnerLevel? beginnerLevel,
  required String focusName,
  required SkillLevel skillLevel,
  required InterventionLevel intervention,
}) {
  final String position;
  if (beginnerLevel != null) {
    position = _beginnerLevelLabel(beginnerLevel);
  } else if (phase != null) {
    position = _phaseLabel(phase);
  } else {
    position = '当前阶段未知';
  }
  return '坐标：$position · 当前焦点属「${skillLevel.value} ${skillLevel.label}」层 · '
      '介入 ${intervention.value}（${intervention.label}）——下一步：'
      '练「$focusName」对应的 ${skillLevel.label} 练习';
}

/// N 系 → 可读标签
String _beginnerLevelLabel(BeginnerLevel level) {
  switch (level) {
    case BeginnerLevel.n0Engage:
      return '起步期（N0 兴趣激活）';
    case BeginnerLevel.n1Elements:
      return '打基础（N1 要素感知）';
    case BeginnerLevel.n2Scene:
      return '搭场景（N2 场景构建）';
    case BeginnerLevel.n3Diagnose:
      return '会自诊（N3 独立诊断）';
    case BeginnerLevel.n4Independent:
      return '独立期（N4 自主写作）';
  }
}

/// P 系 → 可读标签
String _phaseLabel(TeachingPhase phase) {
  switch (phase) {
    case TeachingPhase.p0Engage:
      return 'P0 兴趣激活';
    case TeachingPhase.p1World:
      return 'P1 世界观与诊断';
    case TeachingPhase.p2PracticeLoop:
      return 'P2 练习循环';
    case TeachingPhase.p3Training:
      return 'P3 深度训练';
    case TeachingPhase.p4Review:
      return 'P4 毕业复核';
  }
}
"""
open(FB, "w", encoding="utf-8", newline="\n").write(d)
print("OK focus_card_builder 3")

# ── 2. growth_page：传参 ──
d = open(GPG, encoding="utf-8").read()
A = (
    "        : buildFocusCardData(\n"
    "            profile: profile,\n"
    "            trainingStats: state.trainingStats,\n"
    "          );"
)
N = (
    "        : buildFocusCardData(\n"
    "            profile: profile,\n"
    "            trainingStats: state.trainingStats,\n"
    "            phase: state.overview?.currentPhase,\n"
    "            beginnerLevel: state.beginnerLevel,\n"
    "          );"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(GPG, "w", encoding="utf-8", newline="\n").write(d)
print("OK growth_page 4")

# ── 3. focus_card：渲染叙事行 ──
d = open(FC, encoding="utf-8").read()
A = (
    "          const SizedBox(height: 6),\n"
    "          Text(\n"
    "            data.reason,"
)
N = (
    "          const SizedBox(height: 6),\n"
    "          Text(\n"
    "            data.progressNarrative,\n"
    "            style: const TextStyle(\n"
    "              fontSize: 12,\n"
    "              color: AppColors.primary,\n"
    "            ),\n"
    "          ),\n"
    "          const SizedBox(height: 6),\n"
    "          Text(\n"
    "            data.reason,"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(FC, "w", encoding="utf-8", newline="\n").write(d)
print("OK focus_card 5")
