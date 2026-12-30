// 学员可见文本内部编号清洗（2026-12-30 真机实测补漏：练习项上屏 P002）
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/learner_text_scrubber.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';

void main() {
  test('P 码换成症候中文名（真机实测原句）', () {
    const raw = '把P002的设定拆成3处动作或对话中透露，每处不超过两句。';
    final out = scrubLearnerText(raw);
    expect(out, '把信息倾泻的设定拆成3处动作或对话中透露，每处不超过两句。');
    expect(RegExp(r'P\d{3}').hasMatch(out), isFalse);
  });

  test('未知 P 码用「这个问题」兜底，绝不回显编号', () {
    final out = scrubLearnerText('把P999的段落压缩一下。');
    expect(out.contains('P999'), isFalse);
    expect(out, '把这个问题的段落压缩一下。');
  });

  test('无内部码的原文零改动', () {
    const raw = '给相邻段落的“他”补明确主语，做一次指代自查。';
    expect(scrubLearnerText(raw), raw);
  });

  test('幂等：清洗两次结果不变', () {
    const raw = '对照P017改一版，再把P002的设定拆开。';
    expect(scrubLearnerText(scrubLearnerText(raw)), scrubLearnerText(raw));
    expect(RegExp(r'[PAT]\d{3}').hasMatch(scrubLearnerText(raw)), isFalse);
  });

  test('摘要卡 goals getter 走清洗（004 号真实字段）', () {
    final payload = DiagnosisSummaryCardPayload.fromJson({
      'currentGoals': [
        '把P002的设定拆成3处动作或对话中透露，每处不超过两句。',
        '给相邻段落的“他”补明确主语，做一次指代自查。',
      ],
    });
    expect(payload.goals, [
      '把信息倾泻的设定拆成3处动作或对话中透露，每处不超过两句。',
      '给相邻段落的“他”补明确主语，做一次指代自查。',
    ]);
    expect(payload.goals.join('\n').contains('P002'), isFalse);
  });
}
