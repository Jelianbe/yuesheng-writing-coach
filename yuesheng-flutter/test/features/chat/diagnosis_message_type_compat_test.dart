// ─────────────────────────────────────────────────────────────
// 诊断消息类型兼容：diagnosis_result / diagnosis_summary 下游提取回归
//
// 必修 6：两处下游原先只认 diagnosis_result；新链路落 diagnosis_summary
// 后会静默不生效。本文件覆盖严重度提取对两种类型都生效（旧格式用例保留）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/features/chat/chat_attitude_controller.dart';
import 'package:writingcoach/types/teaching_types.dart';

Message _message(String type, String payload) => Message(
  id: 'm-$type',
  sessionId: 's1',
  role: 'system',
  content: payload,
  timestamp: 0,
  messageType: type,
  truncated: 0,
);

void main() {
  group('extractSeverities 诊断消息类型兼容', () {
    test('新格式 diagnosis_summary 提取症候严重度', () {
      final payload = jsonEncode({
        'syndromes': [
          {'severity': 'L2'},
          {'severity': 'L1'},
        ],
      });

      final severities = ChatAttitudeController.extractSeverities([
        _message('diagnosis_summary', payload),
      ]);

      expect(severities, [Severity.l2, Severity.l1]);
    });

    test('旧格式 diagnosis_result 仍提取症候严重度（旧格式用例保留）', () {
      final payload = jsonEncode({
        'syndromes': [
          {'severity': 'L3'},
        ],
      });

      final severities = ChatAttitudeController.extractSeverities([
        _message('diagnosis_result', payload),
      ]);

      expect(severities, [Severity.l3]);
    });

    test('无诊断消息 ⇒ 空列表，不抛异常', () {
      final severities = ChatAttitudeController.extractSeverities([
        _message('user', '聊一句'),
      ]);

      expect(severities, isEmpty);
    });
  });
}
