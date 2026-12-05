# -*- coding: utf-8 -*-
"""A7 落地：genre-guide 删除 + N35 段迁入 diagnosis-confirmation。
步骤：
1. 提取 genre-guide 内 §四（N35 段，从「体裁未确认」标题前到 content 结束）
2. 删除 genre-guide 整块（const Skill _genreGuide ... ''',\n);）
3. N35 段微调（删悬空矩阵引用）后插入 diagnosis-confirmation content 末尾
4. skill_registry.dart 删条目
5. reader-awareness §五 删除（p2 文件）
6. l2SkillMap 两处挂载删除（skill_layers.dart）
"""
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

P1 = r'D:\ai-teacher\yuesheng-flutter\lib\services\skills_diagnosis_p1.dart'
REG = r'D:\ai-teacher\yuesheng-flutter\lib\services\skill_registry.dart'
P2 = r'D:\ai-teacher\yuesheng-flutter\lib\services\skills_diagnosis_p2.dart'
LAY = r'D:\ai-teacher\yuesheng-flutter\lib\services\skill_layers.dart'

# ── 1. 提取 N35 段 ──────────────────────────────
d = open(P1, encoding='utf-8').read()
# genre-guide 块边界
g_start = d.find('const Skill _genreGuide = Skill(')
assert g_start >= 0, 'genre-guide 块未找到'
g_end = d.find("''',\n);", g_start)
assert g_end >= 0 and g_end < g_start + 8000, 'genre-guide content 结束符未找到'
g_end += len("''',\n);")
genre_block = d[g_start:g_end]

# N35 节起点：'## 四、体裁识别与确认'
n35_head = genre_block.find('## 四、体裁识别与确认')
assert n35_head >= 0, 'N35 节头未找到'
# genre content 实际以 ''' 开头，N35 节在 content 尾部
n35_section = genre_block[n35_head:]
# 去掉 content 结束符
n35_section = n35_section.replace("''',\n);", "").rstrip()
print('N35 节字符数:', len(n35_section))

# ── 2. 删除 genre-guide 整块 ─────────────────────
d_new = d[:g_start] + d[g_end:]
assert 'genre-guide' not in d_new[:d_new.find('const Skill _diagnosisConfirmation')], 'genre-guide 未删净'

# ── 3. N35 段微调 + 插入 diagnosis-confirmation ──
n35_adapted = n35_section.replace(
    '> **体裁未确认 ≠ 不能诊断**（N35）：学员一上来就贴文本、还没说体裁时，诊断块按 §3.9\n'
    '> 照常附加，severity 先按**通用标准**标定（见 §一 容忍度矩阵——各体裁的"提高/降低"\n'
    '> 都是相对这个基准而言），同时在自然说明里顺带确认体裁。',
    '> **体裁未确认 ≠ 不能诊断**（N35）：学员一上来就贴文本、还没说体裁时，诊断块按 §3.9\n'
    '> 照常附加，severity 先按**通用标准**标定，同时在自然说明里顺带确认体裁。',
)
assert n35_adapted != n35_section, 'N35 微调未生效'
# 重命名为新节标题
n35_adapted = n35_adapted.replace('## 四、体裁识别与确认', '## 六、体裁识别与确认（N35）')

dc_start = d_new.find('const Skill _diagnosisConfirmation')
assert dc_start >= 0
dc_content_end = d_new.find("## 五、严禁行为", dc_start)
assert dc_content_end >= 0
# 在 严禁行为 节之前插入？不——N35 是诊断前置，插在 content 最末尾更安全（不动现有节序锚点）
# 找 diagnosis-confirmation content 结束（最后一个 ''',\n); 之前）
dc_end = d_new.find("''',\n);", dc_start)
# 需要找 diagnosis-confirmation 自己的结束符：从 dc_start 起第一个 "''',\n);"
tail = d_new[dc_start:]
first_end = tail.find("''',\n);")
assert first_end >= 0, 'dc 结束符未找到'
insert_at = dc_start + first_end
new_section = "\n\n" + n35_adapted
d_new = d_new[:insert_at] + new_section + d_new[insert_at:]

open(P1, 'w', encoding='utf-8', newline='\n').write(d_new)
print('P1 写回 OK，新长度', len(d_new))

# ── 4. registry 删条目 ───────────────────────────
r = open(REG, encoding='utf-8').read()
old_entry = "  'genre-guide': _genreGuide,\n"
assert r.count(old_entry) == 1, r.count(old_entry)
r = r.replace(old_entry, "")
open(REG, 'w', encoding='utf-8', newline='\n').write(r)
print('REG 写回 OK')

# ── 5. reader-awareness §五 删除 ──────────────────
p2 = open(P2, encoding='utf-8').read()
sec5 = p2.find('## 五、体裁与读者预期')
assert sec5 >= 0, 'reader §五 未找到'
# §五 到下一个 ## 或 content 结束
sec5_end = p2.find('## 六、', sec5)
if sec5_end < 0:
    sec5_end = p2.find("''',\n);", sec5)
assert sec5_end > sec5
removed = p2[sec5:sec5_end]
p2_new = p2[:sec5] + p2[sec5_end:]
# 清理空行
p2_new = re.sub(r'\n{3,}', '\n\n', p2_new)
open(P2, 'w', encoding='utf-8', newline='\n').write(p2_new)
print('P2 写回 OK，删掉', len(removed), '字符')

# ── 6. l2SkillMap 两处挂载 ───────────────────────
lay = open(LAY, encoding='utf-8').read()
old1 = "    SkillRef('genre-guide'), // ~3500 tokens (体裁感知诊断调整)\n"
old2 = "    SkillRef('genre-guide'), // ~3500 tokens (P3 体裁专项突破)\n"
assert lay.count(old1) == 1, 'lay1 %d' % lay.count(old1)
assert lay.count(old2) == 1, 'lay2 %d' % lay.count(old2)
lay = lay.replace(old1, "").replace(old2, "")
open(LAY, 'w', encoding='utf-8', newline='\n').write(lay)
print('LAY 写回 OK')
