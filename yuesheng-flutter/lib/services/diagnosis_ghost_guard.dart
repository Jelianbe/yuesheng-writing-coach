// ─────────────────────────────────────────────────────────────
// diagnosis_ghost_guard — V-01 R-009 代写段守卫（只记录、不改写）
//
// 【口径变更 2026-12-28】
//   旧实现：命中段整段替换为固定降级话术（`kV01Downgrade`），连同有效点评一起被抹掉。
//   现实现：守卫**不改写 assistant 原话**——返回 text 与入参逐字相等；命中只记一条
//   NlFix(type:'V-01') 供观测，聊天与诊断卡上原样呈现模型输出。用户可见文本不再出现
//   任何固定故障话术。
//
// 【判据：组合特征，宁漏勿伤 · 不确定就不判】
//   前置（任一不满足 ⇒ 不判）：
//     1. 段长 > [_kRewriteThreshold] 字（80）；
//     2. 无教练元话语标记（[_kCoachMetaMarkers]，点评学员文本不算代写）；
//     3. 不含「你/您」（点评常态用第二人称，一律不判）；
//     4. 不含指导语（[_kCoachingMarkers]：应该/可以/建议/注意/其实/问题在/这说明/我建议）。
//   叙事特征（须同时命中 ≥[_kNarrativeMinHits] 项，共 5 项）：
//     ① 动作链：第三人称主事者（他/她/它/那人/少年/少女…）；
//     ② 对白：引号台词（「」『』""''）；
//     ③ 场景意象：夜/风/光/尘土/门/声音/气味/月光/长廊/青砖…；
//     ④ 身体细节：指节/额/眼/肩/喉咙/手/眉/唇/背影/指尖…；
//     ⑤ 连续叙述：句末标点 ≥2 且段首不是裸指令。
//
// 【产物】
//   命中：text 原样；NlFix.original=前 60 字预览，replacement 记
//   `[未改写·仅记录] len=<段长> hits=<标签>`；另 debugPrint 一行（段长 + 命中项）。
//   NlFix 契约（type/original/replacement）未改。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart';
import 'package:writingcoach/config/shared_constants.dart' show DiagnosisLimits;
import 'package:writingcoach/contracts/diagnosis_capability.dart' show NlFix;

/// V-01 触发阈值：段落长度 > 该值才考虑判定（80 字）。
const int _kRewriteThreshold = 80;

/// 叙事特征最少命中项数：不足 [_kNarrativeMinHits] 项 ⇒ 不判（宁漏勿伤）。
const int _kNarrativeMinHits = 3;

/// V-01 教练元话语标记：段落命中即说明在「点评学员文本」而非「替学员成文」→ 不判。
///
/// 指示词用明确复合形式（这句/这段/这里…），**不裸匹配「这一」**——否则
/// 叙述里的「这一次/这一刻」会被误判成点评（C123 实测 P1 误伤）。
final RegExp _kCoachMetaMarkers = RegExp(
  r'这里|这[一]?句|这[一]?段|这[一]?章|上文|原文|你的|你写的|'
  r'问题(?:在于|是)|因为|所以|对比|建议|可以(?:再|试着|多|少)|'
  r'为什么|节奏|动机|镜头感|比喻|铺垫|转折',
);

/// 第二人称：点评常态用「你/您」，一律不判。
final RegExp _kSecondPerson = RegExp(r'你|您');

/// 指导语护栏：段内出现指导/评判口吻 ⇒ 是教练反馈而非代写，不判。
final RegExp _kCoachingMarkers = RegExp(r'应该|可以|建议|注意|其实|问题在|这说明|我建议');

/// 叙事特征 ①：第三人称主事者（动作链）。
final RegExp _kActorChain = RegExp(r'他|她|它|那人|少年|少女|青年|老者|众人|两人');

/// 叙事特征 ②：对白/引号台词。
final RegExp _kDialogue = RegExp(r'[「『"]');

/// 叙事特征 ③：场景意象词。
final RegExp _kSceneImage = RegExp(
  r'夜|风|光|尘土|门|声音|气味|月光|长廊|青砖|蛛网|湖面|芦苇|雨|霓虹|雾|雪|灯|影|台阶|巷|窗',
);

/// 叙事特征 ④：身体细节。
final RegExp _kBodyDetail = RegExp(r'指节|额|眼|肩|喉咙|手|眉|唇|背影|指尖|脸颊|拳头|呼吸|心跳');

/// 叙事特征 ⑤ 的裸指令段首（前置已排「你」，这里再保险一道）。
final RegExp _kBareCommandStart = RegExp(r'^\s*(你应该|你务必|你必须|你应当)');

/// 返回一段命中的叙事特征标签（顺序固定，便于观测比对）。
List<String> _narrativeHits(String para) {
  final hits = <String>[];
  if (_kActorChain.hasMatch(para)) hits.add('动作链');
  if (_kDialogue.hasMatch(para)) hits.add('对白');
  if (_kSceneImage.hasMatch(para)) hits.add('场景意象');
  if (_kBodyDetail.hasMatch(para)) hits.add('身体细节');
  final sentenceEnds = RegExp(r'[。！？；]').allMatches(para).length;
  if (sentenceEnds >= 2 && !_kBareCommandStart.hasMatch(para)) hits.add('连续叙述');
  return hits;
}

/// V-01 代写段观测守卫：命中段落**原样保留**，只逐条记 V-01 fix 供观测。
///
/// [cleaned] 是已过 V-03 等前置清洗的展示文本；返回 text 与入参逐字相等。
/// fixes 条数 = 命中段数（观测口径，不做相邻去重压缩）。
({String text, List<NlFix> fixes}) detectGhostWriteSegments(String cleaned) {
  final fixes = <NlFix>[];
  for (final line in cleaned.split('\n')) {
    final para = line.trim();
    if (para.length <= _kRewriteThreshold) continue;
    if (_kCoachMetaMarkers.hasMatch(para)) continue;
    if (_kSecondPerson.hasMatch(para)) continue;
    if (_kCoachingMarkers.hasMatch(para)) continue;
    final hits = _narrativeHits(para);
    if (hits.length < _kNarrativeMinHits) continue;

    final preview = para.length > DiagnosisLimits.rewritePreviewLength
        ? '${para.substring(0, DiagnosisLimits.rewritePreviewLength)}...'
        : para;
    fixes.add(
      NlFix(
        type: 'V-01',
        original: preview,
        replacement: '[未改写·仅记录] len=${para.length} hits=${hits.join('|')}',
      ),
    );
    assert(() {
      debugPrint('[V-01] 仅记录不改写 len=${para.length} hits=${hits.join('|')}');
      return true;
    }(), 'V-01 观测记录');
  }
  return (text: cleaned, fixes: fixes);
}
