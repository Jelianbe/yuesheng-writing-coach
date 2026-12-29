// ─────────────────────────────────────────────────────────────
// diagnosis_summary_conclusion — 摘要卡结论句的唯一判定点
//
// 由来（2026-12-28 真机会话导出 `会话记录-新建会话-2026-12-28.json`）：
//   书级会话里发一句 `@第一章_2`（未打「诊断」）。同一轮两套取数分叉：
//   prompt 侧经作品引用注入了目录 + 前 2 章截断预览；诊断/观察侧的 `source`
//   只认 chapterContent / chapterFullText，而作品引用（manuscript/file/volume）
//   不取正文 ⇒ 落库时 `coverage.chapterChars = 0`、观察层 `observationIssue =
//   no_source`。摘要卡顶行结论却写出「本次未发现显著问题」，旁边又配「本轮没取到
//   章正文，剧情观察未跑」——同一张卡自相矛盾：上面说"没问题"，下面说"没读到"。
//   对试用者的杀伤是"它读了我的书还说好"。
//
// 判据（顺序即优先级，先命中先返回）：
//   1. 无源 —— `chapterChars == 0` **且** `observationIssue == no_source`
//      ⇒ 诊断/观察侧无正文可判，结论只能是「没读到正文、没做诊断」，不得出现
//      任何"没问题/有问题"的判词；此条**排在 verdict / feedbackSummary 之前**：
//      无正文时模型给的 verdict 同样不能拿来当结论。
//   2. 模型 verdict（`overall.verdict`）非空 ⇒ 原样用（既有口径）。
//   3. `feedbackSummary` 非空 ⇒ 原样用（既有口径）。
//   4. 零症候兜底「本次未发现显著问题」/ 非零兜底「本轮发现 N 处可留意之处」。
//
// 边界：只决定"结论那一句"，不改症候、不改卡片其它字段、不新增文案
// （无源句复用既有 `kDiagnosisNoSourceNotice`，与来源闸拦截时的说明同一句）。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/config/svc_copy.dart'
    show kDiagnosisNoSourceNotice, NoSourceReason;
import 'package:writingcoach/services/diagnosis_outcome.dart'
    show DiagnosisOutcome;
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart'
    show kObservationIssueNoSource;
import 'package:writingcoach/services/summary_observation_reader.dart'
    show SummaryObservationSnapshot;
import 'package:writingcoach/types/teaching_types.dart' show ParsedDiagnosis;

/// 摘要卡顶行结论句（纯函数，无副作用）。
///
/// [chapterChars] 取 `DiagnosisOutcome.coverage.chapterChars`（去空白后字数）；
/// [observationIssue] 取观察快照的失败分型（`no_source` / `no_marker` / …）。
String summaryConclusion({
  required String? verdict,
  required String? feedbackSummary,
  required int syndromeCount,
  required int chapterChars,
  required String? observationIssue,
}) {
  // ① 诊断侧无正文 —— 任何判词都不成立。
  if (chapterChars == 0 && observationIssue == kObservationIssueNoSource) {
    return kDiagnosisNoSourceNotice(NoSourceReason.chapterBodyUnavailable);
  }
  final v = verdict?.trim() ?? '';
  if (v.isNotEmpty) return v;
  final f = feedbackSummary?.trim() ?? '';
  if (f.isNotEmpty) return f;
  return syndromeCount == 0 ? '本次未发现显著问题' : '本轮发现 $syndromeCount 处可留意之处';
}

/// 摘要卡结论装配入口（从 DiagnosisSummaryPayloadBuilder.build 真分解）：
/// 把诊断对象 / 结果覆盖 / 观察快照映射到 [summaryConclusion] 的四个判据入参。
String conclusionForSummary({
  required ParsedDiagnosis diagnosis,
  required DiagnosisOutcome outcome,
  required SummaryObservationSnapshot snapshot,
}) {
  return summaryConclusion(
    verdict: diagnosis.overall?.verdict,
    feedbackSummary: diagnosis.feedbackSummary,
    syndromeCount: diagnosis.syndromes.length,
    chapterChars: outcome.coverage.chapterChars,
    observationIssue: snapshot.issue,
  );
}
