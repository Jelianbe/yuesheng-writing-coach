// ─────────────────────────────────────────────────────────────
// chapter_recap_service_test — T-20261219-17 摘要层 v1 验收
//
// 覆盖：
//   AC-1 同源 hash + 单字改动 ⇒ 该条 isStale=true，其余 false
//   AC-2 顺序滚动：第 3 章上下文拼接串含第 1 章伏笔痕迹（断言拼接串，
//        不靠模型输出碰运气）
//   AC-5 预算闸：maxChapters / 输入 token 上限超限即显式失败，不静默截断
//   章内分块：超长正文逐块回灌，running 累积不重置（calls≥2 / 回灌原文 / 末次返回）
//
// 不连网、不烧额度：completer 全是假实现。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/services/chapter_recap_service.dart';
import 'package:writingcoach/services/diagnosis_fingerprint.dart';
import 'package:writingcoach/services/progressive_diagnosis.dart'
    show kDiagnosisChunkThreshold;
import 'package:writingcoach/types/llm_types.dart';

Chapter _chapter({
  required String id,
  required int sortOrder,
  required String content,
}) => Chapter(
  id: id,
  manuscriptId: 'm1',
  title: '',
  content: content,
  wordCount: content.length,
  sortOrder: sortOrder,
  status: 'draft',
  createdAt: 0,
  updatedAt: 0,
);

/// 假 completer：记录每次收到的 messages，按顺序返回确定性梗概。
class _FakeCompleter {
  _FakeCompleter(this.replies);

  final List<String> replies;
  final List<List<ChatMessage>> calls = [];
  var _i = 0;

  Future<String> call(List<ChatMessage> messages, {int? maxTokens}) async {
    calls.add(messages);
    final reply = replies[_i % replies.length];
    _i++;
    return reply;
  }
}

void main() {
  group('摘要层 v1（Refine 顺序滚动）', () {
    test('AC-1 单字改动 ⇒ 该条 isStale=true，其余 false；hash 与诊断指纹同源', () async {
      final chapters = [
        _chapter(id: 'ch1', sortOrder: 0, content: '第一章正文，他在屋里醒来。'),
        _chapter(id: 'ch2', sortOrder: 1, content: '第二章正文，街上行人往来。'),
        _chapter(id: 'ch3', sortOrder: 2, content: '第三章正文，他推开了门。'),
      ];
      final completer = _FakeCompleter(const ['概要一', '概要二', '概要三']);
      final service = ChapterRecapService(completer: completer.call);

      final result = await service.buildRecaps(chapters);
      expect(result.isOk, isTrue);
      expect(result.recaps.length, 3);

      // hash 与 DiagnosisResults.chapterHash 同一算法（同源断言）
      for (var i = 0; i < chapters.length; i++) {
        expect(
          result.recaps[i].contentHash,
          buildDiagnosisFingerprint(
            chapterText: chapters[i].content,
          ).chapterHash,
        );
      }

      // 第 2 章正文改 1 字（「往来」→「往來」）
      final mutated = [
        chapters[0],
        _chapter(id: 'ch2', sortOrder: 1, content: '第二章正文，街上行人往來。'),
        chapters[2],
      ];
      final refreshed = service.refreshStaleFlags(result.recaps, mutated);
      expect(refreshed[0].isStale, isFalse);
      expect(refreshed[1].isStale, isTrue);
      expect(refreshed[2].isStale, isFalse);
    });

    test('AC-2 顺序滚动：第 3 章上下文拼接串含第 1 章「铜钥匙」痕迹', () async {
      final chapters = [
        _chapter(id: 'ch1', sortOrder: 0, content: '他在旧屋抽屉里摸到一把铜钥匙，收进怀里。'),
        _chapter(id: 'ch2', sortOrder: 1, content: '这一章写市集喧闹，与钥匙无关。'),
        _chapter(id: 'ch3', sortOrder: 2, content: '他掏出那把铜钥匙，对准锁孔把门打开。'),
      ];
      // 假 completer 确定性保留伏笔：梗概逐章把钥匙带下去
      final completer = _FakeCompleter(const [
        '他捡到一把铜钥匙收进怀里。',
        '市集喧闹，他仍带着那把铜钥匙。',
        '他用铜钥匙打开了门。',
      ]);
      final service = ChapterRecapService(completer: completer.call);

      final result = await service.buildRecaps(chapters);
      expect(result.isOk, isTrue);

      final ch3 = result.recaps.firstWhere((r) => r.chapterId == 'ch3');
      // 断言滚动上下文拼接串含伏笔痕迹（契约，不靠模型写出来）
      expect(ch3.priorContextText, contains('铜钥匙'));

      // 喂给第 3 章的消息正文串里同样含该词
      final ch3Messages = completer.calls.last;
      final joined = ch3Messages.map((m) => m.content).join('\n');
      expect(joined, contains('铜钥匙'));
    });

    test('AC-5 maxChapters 超限即显式失败，不静默截断', () async {
      final chapters = [
        _chapter(id: 'ch1', sortOrder: 0, content: '第一章'),
        _chapter(id: 'ch2', sortOrder: 1, content: '第二章'),
        _chapter(id: 'ch3', sortOrder: 2, content: '第三章'),
      ];
      final completer = _FakeCompleter(const ['x']);
      final service = ChapterRecapService(
        completer: completer.call,
        maxChapters: 2,
      );

      final result = await service.buildRecaps(chapters);
      expect(result.status, RecapStatus.budgetExceeded);
      expect(result.isOk, isFalse);
      expect(result.reason, isNotNull);
      expect(result.recaps, isEmpty);
      // 显式失败：一个补全都没发，不存在「截断后成功」
      expect(completer.calls, isEmpty);
    });

    test('AC-5 输入 token 超限即显式失败，不静默截断', () async {
      final chapters = [
        _chapter(id: 'ch1', sortOrder: 0, content: '第一章正文很长很长……'),
      ];
      final completer = _FakeCompleter(const ['x']);
      final service = ChapterRecapService(
        completer: completer.call,
        maxInputTokens: 5,
      );

      final result = await service.buildRecaps(chapters);
      expect(result.status, RecapStatus.budgetExceeded);
      expect(result.isOk, isFalse);
      expect(result.reason, isNotNull);
      // 显式失败：补全回调零调用
      expect(completer.calls, isEmpty);
    });

    test('章内分块：超长正文逐块回灌，running 累积不重置', () async {
      // 确定性重复句构造 ~4.1k+ 字正文（> kDiagnosisChunkThreshold 4000）
      const sentence = '夜风掠过庭院，檐下灯笼轻轻摇晃。';
      final content = List.filled(260, sentence).join('\n');
      expect(content.length, greaterThan(kDiagnosisChunkThreshold));

      const replies = ['梗概一：他在院中驻足。', '梗概二：夜色渐深。'];
      final chapters = [_chapter(id: 'ch1', sortOrder: 0, content: content)];
      final completer = _FakeCompleter(replies);
      final service = ChapterRecapService(completer: completer.call);

      final result = await service.buildRecaps(chapters);
      expect(result.isOk, isTrue);

      // 超长正文被切成多块（按句边界，不钉死 ==2）
      expect(completer.calls.length, greaterThanOrEqualTo(2));

      // 第 2 次回灌：消息含「本章进行中的梗概」段，且带回第 1 次梗概原文
      final secondJoined = completer.calls[1].map((m) => m.content).join('\n');
      expect(secondJoined, contains('【本章进行中的梗概】'));
      expect(secondJoined, contains(replies[0]));

      // 最终梗概 = 末次返回（running 回灌累积，非每次重置）
      expect(result.recaps.single.text, replies.last);
    });
  });
}
