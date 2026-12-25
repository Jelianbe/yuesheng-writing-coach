// ─────────────────────────────────────────────────────────────
// 关5 收口：LLM 在 JSON 字符串值里写裸引号时，teacher 决策不许整块丢失。
//
// 真机实测（2026-12-25 09:37 P1 会话 6c7f0261）：
//   error_logs warn `teacherStream 解析失败，已按默认值降级`
//   FormatException: Unexpected character (at line 3, character 86)
//   —— 模型把学员原句 `"原样记下来，越真实越好"` 原样嵌进 JSON 字符串，
//   解析抛错 ⇒ teacher=null ⇒ teacher_suggestion 不落行、建议卡不出现、
//   练习入口消失，链断在关5。
// 判据：同一段文本经 parseTeacherDecision 必须拿到 teacher，
//   且 suggestion 文本里的原句内容不被改写。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/teacher_parser.dart';

const String _brokenPayload =
    '[YS_TEACHER]{"teaching_decision":"train",'
    '"teaching_reason":"学员在文中主动表达了一套写作立场，属于技术层问题",'
    '"natural_language":"你自己写下的那条规矩——"不需要冲突，也不需要人物变化"——现在还信吗？",'
    '"training_task":{"target_syndrome_id":"P021","task_type":"rewrite",'
    '"task_description":"挑一个环节只写十几秒，把能看见的物件写下来",'
    '"difficulty":"medium","evaluation_criteria":["出现至少一处可指认的具体物件"]}}'
    '[/YS_TEACHER]';

void main() {
  test('字符串值内的裸引号 → 仍能解析出 teacher（真机 payload 复现）', () {
    final result = parseTeacherDecision(_brokenPayload);

    expect(
      result.teacher,
      isNotNull,
      reason: '关5: 裸引号不许把整块 teacher 决策打成 null（否则建议卡与练习入口一起消失）',
    );
    expect(result.teacher!.teachingDecision, 'train');
    expect(
      result.teacher!.naturalLanguage,
      contains('不需要冲突，也不需要人物变化'),
      reason: '关5: 被裸引号包住的原句内容必须保留，不许截断或改写',
    );
    expect(result.teacher!.trainingTask?.taskDescription, contains('只写十几秒'));
    expect(
      result.displayContent,
      isEmpty,
      reason: '协议块外无正文 ⇒ displayContent 为空',
    );
  });

  test('对照：正常 JSON 逐字不变', () {
    const ok =
        '[YS_TEACHER]{"teaching_decision":"guide","teaching_reason":"先问一句",'
        '"natural_language":"你把这段念一遍，哪一句脚步乱了？"}[/YS_TEACHER]';
    final result = parseTeacherDecision(ok);
    expect(result.teacher, isNotNull);
    expect(result.teacher!.teachingDecision, 'guide');
    expect(result.teacher!.naturalLanguage, contains('念一遍'));
  });
}
