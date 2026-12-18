// MessageHistoryFilter — 喂 LLM 的 history 副本「过滤 + 整形」纯函数库
// （T-20261215-04 批 1 真分解，自 `message_assembly_service.dart` 逐字搬出）
//
// 搬出内容：
//   - `kHistoryExcludedMessageTypes`（白名单单一真源）
//   - `excludeFromLlmHistory`（按白名单剔除，纯函数）
//   - `shapeHistoryForLlm`（原宿主私有 `_shapeHistoryForLlm` 去下划线化，仅改名）
//   - `collectPriorUserTextsFrom`（原宿主 `collectPriorUserTexts` 方法体，入参改 `List<Message>`）
//
// 为什么独立文件：四者都是「无实例状态」的纯数据/纯函数（只读 `Message` 行），
// 与宿主实例状态无关；独立后可单独单测（等价值矩阵见
// test/services/t20261216_04_message_assembly_matrix_test.dart）。
//
// 依赖方向：只 import `database.dart`（Message）/ `types/message_types.dart`
// （kNoviceMessageType；边界复位批自 features/onboarding 下沉）/
// `foundation.dart`（debugPrint）；**不 import 宿主** ⇒ 无环。
// 宿主 `export` 其中 `kHistoryExcludedMessageTypes` / `excludeFromLlmHistory`，
// 以保持既有 `import 'package:writingcoach/services/message_assembly_service.dart'`
// 的调用方（history_evidence_isolation_test.dart）零改动。
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:writingcoach/data/database/database.dart' show Message;
import 'package:writingcoach/types/message_types.dart' show kNoviceMessageType;

/// 喂 LLM 的 history 副本需剔除的消息类型白名单（单一真源）。
///
/// - `novice_chat`（C123）：UI 层固定引导 / 学员三字段采集回答，
///   不是学员真实写作文本，混入诊断上下文会污染后续真实诊断。
/// - `diagnosis_result`（P1 · 外部反馈 2026-10-08）：payload JSON 内
///   `syndromes[].evidence` 是**学员原文的逐字引用**，且落成 role='system'；
///   `_appendHistory` 不看 messageType、原样全量追加（窗口 20–29 条）⇒ 旧证据句
///   能存活 10 轮以上。学员改完文本回来二次诊断时，模型逐字复制旧证据句比在
///   「## 待诊断全文」里重新定位便宜得多 ⇒「明明改了还照样指出来」。
/// - `diagnosis_failed`（A1 后）：payload 是 `{"failureCount":n}` 机器态，喂模型只会让它模仿失败口吻。
///
/// ★ 三条都**只作用于喂 LLM 的副本**：不改 DB、不影响 UI 全量展示。
/// ★ 剔掉 `diagnosis_result` 不损失教学连续性：结构化症候记忆走 DB 查询路
///   （`injectDiagnosisLock(activeProblems:)` → `listActiveProblems`），不依赖 history。
/// ★ messageType 为 TEXT 自由取值（无 CHECK 约束），新增过滤值零 schema 迁移。
/// ⚠️ 不变量：剔除后**必须仍含本轮 user 消息** —— 现有 user 消息的
///   messageType 是 `'chat'`（`tables.dart` 默认值），故 `'chat'` 绝不可入白名单。
const Set<String> kHistoryExcludedMessageTypes = {
  kNoviceMessageType,
  'diagnosis_result',
  'diagnosis_summary',
  'diagnosis_failed',
};

/// 按 [kHistoryExcludedMessageTypes] 剔除消息类型（纯函数、无状态）。
List<Message> excludeFromLlmHistory(List<Message> history) {
  return history
      .where((m) => !kHistoryExcludedMessageTypes.contains(m.messageType))
      .toList();
}

/// 喂 LLM 的 history 副本整形：按 [kHistoryExcludedMessageTypes] 剔除
/// 污染类型 + 按类型分组计数打日志。
///
/// 抽出理由 = **职责独立**（喂 LLM 的副本整形），不是为凑 R-019 行数；
/// 内联时实测把 `loadSessionContext` 顶到 **52 行**、门禁 5 FAIL（基线无
/// 此条 ⇒ 按新增拦截）。内部复用 [excludeFromLlmHistory]，白名单仍是单一真源。
///
/// ★ 为什么按类型分组计数（不用「两次减法凑数」）：白名单将来若加第三种
///   类型（`teacher_suggestion` 待裁定），减法会算错；分组后计数自动跟着对。
List<Message> shapeHistoryForLlm(List<Message> rawHistory) {
  final kept = excludeFromLlmHistory(rawHistory);
  final dropped = <String, int>{};
  for (final m in rawHistory) {
    if (!kHistoryExcludedMessageTypes.contains(m.messageType)) continue;
    dropped[m.messageType] = (dropped[m.messageType] ?? 0) + 1;
  }
  final detail = dropped.entries.isEmpty
      ? '（无剔除）'
      : '（已剔除 '
            '${dropped.entries.map((e) => '${e.key} ${e.value} 条').join(' + ')}）';
  debugPrint('[ChatService] 步骤2: 历史消息 ${kept.length} 条$detail');
  return kept;
}

/// ADR-C106 A7：热度所需历史 user 文本（时间正序，R-019 拆出）。
///
/// 入参 [history] = 原 `loaded.history`（在 writeUserMessage 之后取、已含本轮
/// user 消息），故倒序取 user 时跳过末条（本轮 content），避免
/// [content, ...priorUserTexts] double-count。再反序回填为时间正序。
List<String> collectPriorUserTextsFrom(List<Message> history) {
  final priorUserTexts = <String>[];
  var skippedCurrent = false;
  for (var i = history.length - 1; i >= 0; i--) {
    final m = history[i];
    if (m.role != 'user') continue;
    if (!skippedCurrent) {
      skippedCurrent = true;
      continue;
    }
    priorUserTexts.add(m.content);
  }
  return priorUserTexts.reversed.toList();
}
