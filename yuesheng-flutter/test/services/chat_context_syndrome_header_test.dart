// R-027 甲案（2026-12-31 舰长批）：症候段头部说明补「方括号里的 [L1]/[L2]/[L3]
// 是内部档位，不是给学员看的词」——三个分支都要有（含焦点激活 / 无焦点 / 兜底）。
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chat_context_syndrome_sections.dart';

void main() {
  const expected = '方括号里的 [L1]/[L2]/[L3] 是内部档位，不是给学员看的词。';
  const focus = ActiveFocusContext(
    focusId: 'P001',
    source: FocusSource.aiSuggested,
    reason: '测试',
  );

  test('焦点激活分支含内部档位说明', () {
    final h = buildSyndromeHeader(true, true, focus, 'P001');
    expect(h, contains('学员确认状态标注在方括号中：[待确认] 或 [已确认]。'));
    expect(h, contains(expected));
  });

  test('无焦点兜底分支含内部档位说明', () {
    final h = buildSyndromeHeader(false, false, null, null);
    expect(h, contains('学员确认状态标注在方括号中：[待确认] 或 [已确认]。'));
    expect(h, contains(expected));
  });

  test('未激活焦点分支（hasActiveFocus）不受影响', () {
    final h = buildSyndromeHeader(false, true, null, null);
    expect(h, contains('本轮未激活教学焦点'));
    expect(h, isNot(contains(expected)));
  });
}
