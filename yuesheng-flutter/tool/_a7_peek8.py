# -*- coding: utf-8 -*-
"""运行时对比 old_test 与文件（解析后）。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

# 直接内联构造 old_test（与 _a7_tests.py 相同语义）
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

t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\diagnosis_output_semantics_test.dart', encoding='utf-8').read()
print('含?', old_test in t)
if old_test not in t:
    # 找第一个差异位置
    pos = t.find("test('N35 段落落在 _genreGuide")
    seg = t[pos:pos+len(old_test)]
    for k in range(min(len(old_test), len(seg))):
        if old_test[k] != seg[k]:
            print('首个差异 @', k)
            print('OT:', repr(old_test[max(0,k-40):k+40]))
            print('SE:', repr(seg[max(0,k-40):k+40]))
            break
