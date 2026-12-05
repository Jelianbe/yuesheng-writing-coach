# -*- coding: utf-8 -*-
"""A7 测试适配：
1. 退役 c76_genre_matrix_guard_test.dart（守护对象 genre-guide 矩阵已按 A7 裁定删除）
2. prompt_style_contract_test.dart：删 genre-guide 条目（37→36，guided 17→16）
3. skill_registry_l2_test.dart：两处 diagnosis 组期望数组删 genre-guide
4. diagnosis_output_semantics_test.dart：N35 锚点宿主 genre-guide → diagnosis-confirmation + reason 更新
"""
import io, sys, re, os
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

ROOT = r'D:\ai-teacher\yuesheng-flutter'

# ── 1. 退役 c76 ──
c76 = os.path.join(ROOT, r'test\services\c76_genre_matrix_guard_test.dart')
if os.path.exists(c76):
    os.remove(c76)
    print('1. c76 退役 OK')
else:
    print('1. c76 已退役（幂等）')

# ── 2. prompt_style ──
pt = os.path.join(ROOT, r'test\services\prompt_style_contract_test.dart')
t = open(pt, encoding='utf-8').read()
old_entry = "  'genre-guide': PromptStyle.guided, // 体裁调整指南；「必须」是描述体裁特征\n"
if old_entry in t:
    t = t.replace(old_entry, '')
    # 37→36（两处：注释 + 期望表说明）
    assert t.count('37 条') == 2, t.count('37 条')
    t = t.replace('37 条', '36 条')
    # guided（17）→（16）
    assert t.count('guided（17）') == 1, t.count('guided（17）')
    t = t.replace('guided（17）', 'guided（16）')
    open(pt, 'w', encoding='utf-8', newline='\n').write(t)
    print('2. prompt_style OK')
else:
    assert 'genre-guide' not in t, 'ps 残留'
    print('2. prompt_style 已改（幂等）')

# ── 3. l2_test ──
l2 = os.path.join(ROOT, r'test\skill_registry_l2_test.dart')
t = open(l2, encoding='utf-8').read()
line = "        'genre-guide',\n"
n = t.count(line)
if n > 0:
    assert n == 2, 'l2 genre 行 %d' % n
    t = t.replace(line, '', 2)
    assert 'genre-guide' not in t, 'l2 残留'
    open(l2, 'w', encoding='utf-8', newline='\n').write(t)
    print('3. l2_test OK')
else:
    print('3. l2_test 已改（幂等）')

# ── 4. diagnosis_output_semantics N35 锚点 ──
sem = os.path.join(ROOT, r'test\services\diagnosis_output_semantics_test.dart')
t = open(sem, encoding='utf-8').read()
old_test = """    test('N35 段落落在 _genreGuide 的 content 区间内', () {
      final src = _readSrc(kDiagnosisP1);

      final genreStart = src.indexOf("Skill(\\n  id: 'genre-guide'");
      final fallbackStart = src.indexOf("id: 'genre-guide'");
      final skillStart = genreStart != -1 ? genreStart : fallbackStart;
      expect(
        skillStart,
        isNot(-1),
        reason: '在 $kDiagnosisP1 中找不到 genre-guide 的 Skill 声明',
      );

      final note = src.indexOf(kN35Head);
      expect(note, isNot(-1), reason: 'N35 裁决段落不存在');
      expect(
        note,
        greaterThan(skillStart),
        reason: 'N35 裁决段落必须位于 genre-guide 声明之后（即落在该 skill 内）',
      );

      // 下边界：不得越过 genre-guide 之后的下一个 Skill 声明
      final rest = src.substring(skillStart + 20);
      final m = RegExp(r'^\\s*Skill\\(', multiLine: true).firstMatch(rest);
      if (m != null) {
        final nextSkill = skillStart + 20 + m.start;
        expect(
          note,
          lessThan(nextSkill),
          reason:
              'N35 裁决段落越过了 genre-guide 的边界，落进下一个 Skill 的 content 里。\\n'
              '（genre-guide 经 skill_registry 注册后按整段注入；落在别的 skill 内 '
              '要么不生效，要么污染别的 skill）',
        );
      }
    });"""
assert t.count(old_test) == 1, 'N35 锚点测试 %d' % t.count(old_test)
new_test = """    test('N35 段落落在 _diagnosisConfirmation 的 content 区间内（A7 迁移后宿主）', () {
      final src = _readSrc(kDiagnosisP1);

      final dcStart = src.indexOf("Skill(\\n  id: 'diagnosis-confirmation'");
      final fallbackStart = src.indexOf("id: 'diagnosis-confirmation'");
      final skillStart = dcStart != -1 ? dcStart : fallbackStart;
      expect(
        skillStart,
        isNot(-1),
        reason: '在 $kDiagnosisP1 中找不到 diagnosis-confirmation 的 Skill 声明',
      );

      final note = src.indexOf(kN35Head);
      expect(note, isNot(-1), reason: 'N35 裁决段落不存在');
      expect(
        note,
        greaterThan(skillStart),
        reason: 'N35 裁决段落必须位于 diagnosis-confirmation 声明之后（即落在该 skill 内）',
      );

      // 下边界：不得越过 diagnosis-confirmation 之后的下一个 Skill 声明
      final rest = src.substring(skillStart + 20);
      final m = RegExp(r'^\\s*Skill\\(', multiLine: true).firstMatch(rest);
      if (m != null) {
        final nextSkill = skillStart + 20 + m.start;
        expect(
          note,
          lessThan(nextSkill),
          reason:
              'N35 裁决段落越过了 diagnosis-confirmation 的边界，落进下一个 Skill 的 content 里。\\n'
              '（A7 迁移：N35 段随 genre-guide 删除迁入 diagnosis-confirmation；落在别的 skill 内 '
              '要么不生效，要么污染别的 skill）',
        );
      }
    });"""
t = t.replace(old_test, new_test)
# 历史注释（ADR-C68 变异验证说明）宿主同步更新
t = t.replace('把 N35 段落挪到 _genreGuide 之外', '把 N35 段落挪到 _diagnosisConfirmation 之外')
# ≥2 断言 reason 更新（矩阵已删，reason 提及 §一 容忍度矩阵一处 已不实）
old_reason = "'「$kN35BaselineWord」在 $kDiagnosisP1 中出现次数应 ≥ 2'\n            '（§一 容忍度矩阵一处 + N35 裁决一段落一处）。\\n'"
if old_reason in t:
    new_reason = "'「$kN35BaselineWord」在 $kDiagnosisP1 中出现次数应 ≥ 2'\n            '（A7 后：N35 段内两处——「先按通用标准标定」+「阈值与通用标准不同」）。\\n'"
    t = t.replace(old_reason, new_reason)
    print('4b. ≥2 reason 更新 OK')
else:
    print('4b. ≥2 reason 未命中（检查）')
# 残留检查：旧宿主引用（_genreGuide 变量 / id 声明）必须清零；reason 文本里提及「genre-guide 删除」属正常
assert "_genreGuide" not in t and "id: 'genre-guide'" not in t, 'sem 残留旧宿主引用'
open(sem, 'w', encoding='utf-8', newline='\n').write(t)
print('4. N35 锚点宿主 OK')
