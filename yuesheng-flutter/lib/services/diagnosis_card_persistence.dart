// ─────────────────────────────────────────────────────────────
// DiagnosisCardPersistence — 落库后的卡片 / 画像 / 教师建议持久化协作者
//
// T-20261215-04 批 3：从 DiagnosisFlowHandler 真分解抽出（独立类 + 构造注入，
// 行为逐字等价，不改任何逻辑/顺序/文案）。全部为薄副作用（try/catch 吞错 +
// onSafeRun 留痕），不参与诊断决策。
//
// 依赖方向：本文件不 import diagnosis_flow_handler.dart（无环）。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals

import 'package:writingcoach/contracts/genui_capability.dart'
    show GenUiComponent;
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/services/chat_gates.dart'
    show persistTeacherSuggestion;
import 'package:writingcoach/services/message_card_service.dart'
    show
        GenuiCardPayload,
        buildSuggestionPayload,
        insertGenuiCard,
        insertTeacherSuggestionCard;
import 'package:writingcoach/services/teacher_validator.dart'
    show TeacherResult;
import 'package:writingcoach/types/teaching_types.dart';

/// 卡片 / 风格画像 / 教师建议落库协作者（T-20261215-04 批 3 抽出）。
class DiagnosisCardPersistence {
  final SessionRepository _sessionRepo;
  final TeacherSuggestionRepository _teacherSuggestionRepo;
  final StudentModelRepository _studentModelRepo;
  final void Function(String stage, Object error, StackTrace stack) _onSafeRun;

  DiagnosisCardPersistence({
    required SessionRepository sessionRepo,
    required TeacherSuggestionRepository teacherSuggestionRepo,
    required StudentModelRepository studentModelRepo,
    required void Function(String stage, Object error, StackTrace stack)
    onSafeRun,
  }) : _sessionRepo = sessionRepo,
       _teacherSuggestionRepo = teacherSuggestionRepo,
       _studentModelRepo = studentModelRepo,
       _onSafeRun = onSafeRun;

  /// 私有 helper：GenUI 卡片插入（失败不阻断）。
  Future<void> insertGenuiCardIfAny(
    String sessionId,
    List<GenUiComponent>? genuiComponents,
  ) async {
    if (genuiComponents == null || genuiComponents.isEmpty) return;
    try {
      await insertGenuiCard(
        _sessionRepo,
        sessionId,
        GenuiCardPayload(components: genuiComponents),
      );
    } catch (e, s) {
      _onSafeRun('GenUI 卡片插入失败不阻断主流程', e, s);
    }
  }

  /// 私有 helper：风格画像落库（失败不阻断）。
  Future<void> persistStyleProfileIfAny(
    String sessionId,
    WritingStyleProfile? styleProfile,
  ) async {
    if (styleProfile == null) return;
    try {
      await _studentModelRepo.updateStyleProfile(sessionId, styleProfile);
    } catch (e, s) {
      _onSafeRun('风格画像落库失败不阻断主流程', e, s);
    }
  }

  /// 私有 helper：Teacher suggestion 落库 + 卡片。
  ///
  /// T-20261224-13（B 落地）：发卡闸只判 `suggestionId != null`，去掉旧的
  /// `!flowBypassed` 反向拦卡。升级阀语义见 `chat_service_diagnosis_focus.dart:43-46`：
  /// bypass=true 是「重度/慢性症候解除心流抑制、允许建议正常输出」，不是
  /// 「不打断、不发卡」；旧闸把 bypass=true 当作不发卡，与阀语义相反。
  /// 心流内不打断由 DB 闸 `persistTeacherSuggestion(isRapidFire: rapidFire)`
  /// 承担（心流中直接返回 null 不入库），卡层不再重复判心流。
  /// 考古：`!flowBypassed` 条件自 `90d21cc0`（batch 96-25 迁入本仓）起无
  /// ADR / 排期依据，仓内仅一条未注出处的代码注释；详见
  /// `.ai/reports/2026-12-24-T-20261224-13-考古与裁定报批.md`。
  /// T-20261224-17：`flowBypassed` 形参已移除 —— 改闸后体内零消费，
  /// 留一个 required 参数只会让读代码的人以为闸还在判它。
  Future<void> persistTeacherSuggestionIfAny({
    required String sessionId,
    required TeacherResult teacherResult,
    required String messageId,
    required ParsedDiagnosis? diagnosis,
    required bool rapidFire,
  }) async {
    try {
      final suggestionId = await persistTeacherSuggestion(
        _teacherSuggestionRepo,
        teacherResult,
        sessionId,
        messageId,
        'diagnosis',
        isRapidFire: rapidFire,
      );
      if (suggestionId != null) {
        await _insertTeacherSuggestionCard(
          sessionId: sessionId,
          teacherResult: teacherResult,
          suggestionId: suggestionId,
          diagnosis: diagnosis,
        );
      }
    } catch (e, s) {
      _onSafeRun('Teacher suggestion 落库失败', e, s);
    }
  }

  /// 教练建议文案：取 Teacher 二次流自然语言；空串 / null ⇒ null（建议段不渲染）。
  String? teacherAdviceText(TeacherResult? teacherResult) {
    final text = teacherResult?.naturalLanguage.trim();
    return (text == null || text.isEmpty) ? null : text;
  }

  /// 私有 helper：插入 Teacher 建议卡片（保持 ≤ 50 行）。
  Future<void> _insertTeacherSuggestionCard({
    required String sessionId,
    required TeacherResult teacherResult,
    required String suggestionId,
    required ParsedDiagnosis? diagnosis,
  }) async {
    final payload = buildSuggestionPayload(
      suggestionId: suggestionId,
      teacherResult: teacherResult,
      diagnosis: diagnosis,
    );
    try {
      await insertTeacherSuggestionCard(_sessionRepo, sessionId, payload);
    } catch (e, s) {
      _onSafeRun('建议卡片插入失败不阻断主流程', e, s);
    }
  }
}
