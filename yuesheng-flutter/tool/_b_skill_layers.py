# -*- coding: utf-8 -*-
"""skill_layers.dart: 改法 B——coaching-rhythm 挪至 beginner/diagnosis 组末。

背景：A-1b §三十三 六·改法 B（phase 转换事件成本 −77%）。
chunk 级探针已定位：`LCP(P1d,P2d)` 落在 coaching-rhythm 内 ⇒ phase 转换时
其后的 36,444 字符（≈20.6k tok）全 miss；挪至组末后失效仅剩其后内容（≈4.75k）。
"""
p = r"D:\ai-teacher\yuesheng-flutter\lib\services\skill_layers.dart"
d = open(p, encoding="utf-8").read()

# ── beginner 组 ──
old_b = """  L2Mode.beginner: [
    SkillRef('beginner-path'),
    SkillRef('gap-detector'),
    SkillRef('coaching-rhythm', '新手语境：用「确认→选择→倾听→梳理→循环」节奏扶着走，少评判多给台阶'),
    SkillRef('narrative-design', '新手语境：只推世界观差异与角色第一层，不追深度地层'),
    SkillRef('plot-design', '新手语境：先讲清因果链，不急着铺情节'),
    SkillRef('writer-psychology'), // ~3200 tokens (新手心理支持：完美主义瘫痪、空白页恐惧)
  ],"""
new_b = """  L2Mode.beginner: [
    SkillRef('beginner-path'),
    SkillRef('gap-detector'),
    SkillRef('narrative-design', '新手语境：只推世界观差异与角色第一层，不追深度地层'),
    SkillRef('plot-design', '新手语境：先讲清因果链，不急着铺情节'),
    SkillRef('writer-psychology'), // ~3200 tokens (新手心理支持：完美主义瘫痪、空白页恐惧)
    // 改法 B（2026-09-16）：coaching-rhythm 挪组末——phase/attitude 等
    // 动态项落在其后时，缓存失效面从 36,444 字符收窄到仅其后内容（−77%）。
    // 顺序即缓存契约：本组任何顺序改动须重生成锚点 + 行为采样。
    SkillRef('coaching-rhythm', '新手语境：用「确认→选择→倾听→梳理→循环」节奏扶着走，少评判多给台阶'),
  ],"""
assert d.count(old_b) == 1, "beginner=%d" % d.count(old_b)
d = d.replace(old_b, new_b)

# ── diagnosis 组 ──
old_d = """    SkillRef('coaching-actions', '诊断语境：把症候映射到推荐动作卡'),
    SkillRef('syndrome-diagnosis-index'), // 仅症候索引+通用规则 (~1800 tokens)
    SkillRef('coaching-rhythm', '诊断语境：P1 暴露差距，Layer2 认知桥接，先确认当下卡点'),
    SkillRef('narrative-design', '诊断语境：核对世界观/角色构建是否薄弱，给可操作重建步骤'),
    SkillRef('plot-design', '诊断语境：定位情节断裂/张力缺失，给因果链追问工具'),
    SkillRef('reader-awareness', '诊断语境：审视读者视角漏洞（信息/情绪/认知）'),
    SkillRef('genre-guide'), // ~3500 tokens (体裁感知诊断调整)
    SkillRef('writing-style'), // ~2800 tokens (正向风格识别，与症候诊断互补)
    SkillRef(
      'diagnosis-confirmation',
    ), // ~700 tokens (↓ from 1800, FSM code-fied)
    SkillRef('feedback-cognition'), // ~900 tokens
  ],"""
new_d = """    SkillRef('coaching-actions', '诊断语境：把症候映射到推荐动作卡'),
    SkillRef('syndrome-diagnosis-index'), // 仅症候索引+通用规则 (~1800 tokens)
    SkillRef('narrative-design', '诊断语境：核对世界观/角色构建是否薄弱，给可操作重建步骤'),
    SkillRef('plot-design', '诊断语境：定位情节断裂/张力缺失，给因果链追问工具'),
    SkillRef('reader-awareness', '诊断语境：审视读者视角漏洞（信息/情绪/认知）'),
    SkillRef('genre-guide'), // ~3500 tokens (体裁感知诊断调整)
    SkillRef('writing-style'), // ~2800 tokens (正向风格识别，与症候诊断互补)
    SkillRef(
      'diagnosis-confirmation',
    ), // ~700 tokens (↓ from 1800, FSM code-fied)
    SkillRef('feedback-cognition'), // ~900 tokens
    // 改法 B（2026-09-16）：coaching-rhythm 挪组末（见 beginner 组注释）。
    // 顺序即缓存契约：本组任何顺序改动须重生成锚点 + 行为采样。
    SkillRef('coaching-rhythm', '诊断语境：P1 暴露差距，Layer2 认知桥接，先确认当下卡点'),
  ],"""
assert d.count(old_d) == 1, "diag=%d" % d.count(old_d)
d = d.replace(old_d, new_d)

# ── 文件头沿革注释追加 ──
old_head = """/// 沿革续：2026-09-14「Q2 批」单点压密 `teaching-strategy`（§9.1 七处 AI 台词、"""
new_head = """/// 沿革续二：2026-09-16「改法 B」`coaching-rhythm` 挪至 beginner/diagnosis
/// 组末（A-1b §三十三 六·B：phase 转换事件成本 −77%；顺序即缓存契约，
/// 已重生成锚点 + 行为采样）。
///
/// 沿革续：2026-09-14「Q2 批」单点压密 `teaching-strategy`（§9.1 七处 AI 台词、"""
assert d.count(old_head) == 1, "head=%d" % d.count(old_head)
d = d.replace(old_head, new_head)

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK skill_layers")
