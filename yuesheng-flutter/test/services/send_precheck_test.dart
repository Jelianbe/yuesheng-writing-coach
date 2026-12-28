// ─────────────────────────────────────────────────────────────
// B 批：发送前可执行性判定 + 无源文案统一模板（本地纯函数，零模型零 API）
//
// 判据只有一条：剥掉所有 @ 引用 span 后 trim 为空 ⇒ refOnly。
// ① 只引用无文字 ⇒ refOnly 命中（发送路径在 read chatService 之前 return：
//    不发请求、不落诊断、user 消息不入库，由模拟器 DB 读数端到端复核）。
// ② 带文字的 @ 引用 ⇒ 行为逐字不变，剥后正文保留原句，走原发送路径。
// ③ 无源三态文案各一条，同模板骨架，且不含旧话术族。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/shared_constants.dart' show UILimits;
import 'package:writingcoach/config/svc_copy.dart'
    show kDiagnosisNoSourceNotice, NoSourceReason;
import 'package:writingcoach/contracts/mention_capability.dart'
    show ParsedMention;
import 'package:writingcoach/services/send_precheck.dart';

const _m = ParsedMention(
  raw: '@斗破苍穹',
  refType: 'manuscript',
  refId: 'ms-1',
  title: '斗破苍穹',
  manuscriptId: 'ms-1',
);

void main() {
  group('send_precheck evaluate', () {
    test('① 只引用无文字 ⇒ refOnly 命中，剥后正文为空，原文回传', () {
      final result = evaluate(rawText: '@斗破苍穹', refs: [_m]);
      expect(result.refOnly, isTrue);
      expect(result.body, '');
      expect(result.rawText, '@斗破苍穹');
      expect(result.refs, [_m]);
    });

    test('② 带文字的 @ 引用 ⇒ 不命中，剥后正文保留原句（原路径照走）', () {
      final withText = evaluate(rawText: '@斗破苍穹 诊断这章', refs: [_m]);
      expect(withText.refOnly, isFalse);
      expect(withText.body, '诊断这章');

      final withFollowUp = evaluate(rawText: '@斗破苍穹 这段怎么样', refs: [_m]);
      expect(withFollowUp.refOnly, isFalse);
      expect(withFollowUp.body, '这段怎么样');
    });

    test('无引用时不算 refOnly（纯空文本由既有 text.isEmpty 守卫处理）', () {
      final noRefs = evaluate(rawText: '   ', refs: []);
      expect(noRefs.refOnly, isFalse);
    });

    test('多引用 + 无正文 ⇒ 剥后仍为空 ⇒ refOnly 命中', () {
      final second = ParsedMention(
        raw: '@药老',
        refType: 'chapter',
        refId: 'ch-2',
        title: '药老',
        manuscriptId: 'ms-1',
      );
      final result = evaluate(rawText: '@斗破苍穹 @药老', refs: [_m, second]);
      expect(result.refOnly, isTrue);
      expect(result.body, '');
    });
  });

  group('无源文案统一模板（NoSourceReason 三态）', () {
    const oldPhrases = ['本轮没有可用原文', '我不替你落笔', '这个判断我先不下'];

    test('三态各自原因片段正确，模板骨架一致', () {
      final cases = <NoSourceReason, String>{
        NoSourceReason.noManuscriptBody: '这本书还没有正文',
        NoSourceReason.chapterUnderMinLength:
            '该章正文不足 ${UILimits.diagnosisWordThreshold} 字',
        NoSourceReason.chapterBodyUnavailable: '未取到章节正文',
      };
      for (final entry in cases.entries) {
        final text = kDiagnosisNoSourceNotice(entry.key);
        expect(text, startsWith('这一轮没读到可诊断的正文（'));
        expect(text, endsWith('，未开始诊断。'));
        expect(text, contains('（${entry.value}）'));
      }
    });

    test('三态文案均不含旧话术族', () {
      for (final reason in NoSourceReason.values) {
        final text = kDiagnosisNoSourceNotice(reason);
        for (final old in oldPhrases) {
          expect(text, isNot(contains(old)), reason: '$reason 残留旧话术「$old」');
        }
      }
    });

    test('三态字面量与模板逐字一致', () {
      expect(
        kDiagnosisNoSourceNotice(NoSourceReason.noManuscriptBody),
        '这一轮没读到可诊断的正文（这本书还没有正文），未开始诊断。',
      );
      expect(
        kDiagnosisNoSourceNotice(NoSourceReason.chapterUnderMinLength),
        '这一轮没读到可诊断的正文（该章正文不足 '
        '${UILimits.diagnosisWordThreshold} 字），未开始诊断。',
      );
      expect(
        kDiagnosisNoSourceNotice(NoSourceReason.chapterBodyUnavailable),
        '这一轮没读到可诊断的正文（未取到章节正文），未开始诊断。',
      );
    });
  });
}
