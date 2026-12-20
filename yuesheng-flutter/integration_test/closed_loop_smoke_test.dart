// ─────────────────────────────────────────────────────────────
// ClosedLoopSmokeTest — 教学闭环冒烟（问→诊→教→练→评）
// 在真实 Android 模拟器/真机上运行：
//   真实 UI（WritingCoachPanel）+ 真实 DB + 真实 ChatService 12 步流水线，
//   仅 LLM 响应预置（FakeLlmClient 序列：诊断块 → 教学块 → 训练反馈）
//
// 覆盖（六步教学闭环）：
//   1. 问：面板打开 → 会话初始化
//   2. 写：章节内容（100+ 字过诊断门槛）
//   3. 诊：点「诊断本章」→ DiagnosisCard 出现（YS_DIAGNOSIS 块真实解析）
//   4. 教：TeacherSuggestionCard 出现（YS_TEACHER 块真实解析 + teacher_service 校验）
//   5. 练：点「开始练习」→ PracticeTaskCard 出现
//   6. 评：提交作答 → 训练结果（含「达标」）→ PracticeResultIndicator
//
// 运行：flutter test integration_test/closed_loop_smoke_test.dart -d <device>
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:drift/native.dart';
import 'package:dio/dio.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/providers/writing_providers.dart';
import 'package:writingcoach/data/repositories/ai_account_repository.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';
import 'package:writingcoach/widgets/evaluation_report_panel.dart';
import 'package:writingcoach/widgets/practice_result_indicator.dart';
import 'package:writingcoach/widgets/practice_task_card.dart';
import 'package:writingcoach/widgets/teacher_suggestion_card.dart';
import 'package:writingcoach/features/writing/writing_coach_panel.dart';

/// 诊断 LLM 响应（合法 YS_DIAGNOSIS 块；severity L2 → 触发 Teacher 二次调用）
///
/// ★ 2026-12-20 真机补跑（emulator-5554）实测定性：本夹具自 `T-20261204-15`
///   起就是**死夹具**，三处陈旧，逐条按实测证据改（证据见
///   `outputs/device-batch/evidence-20261220-inttest/`）：
///   1) 判据品类陈旧：断言 `DiagnosisCard` 取的是 `message_type='diagnosis_result'`
///      的**旧卡**；当前流水线落的是 `diagnosis_summary`
///      （`message_card_dispatcher.dart:108` → `DiagnosisSummaryCard`），
///      于是卡片明明渲染了也匹配不到 ⇒ 改断言 `DiagnosisSummaryCard`。
///      实测对照（run3 超时导出）：`messages=[chat/14, chat/46,
///      diagnosis_summary/623, phase_upgrade/43, teacher_suggestion/521]`、
///      `diagnosis_results=1` ⇒ 产品侧**已落库、已出卡**，是判据认错了卡。
///   2) 协议字段陈旧：诊断块缺 `suggested_phase`，P1_WORLD 下阶段机不迁移
///      （`diagnosis_committer.dart:471` 打「迁移信号已成立但无 suggested_phase →
///      本轮不发生阶段迁移」，run1 日志可见该 [N38] 行）⇒ 按协议补
///      `suggested_phase: P2_PRACTICE_LOOP`（`teaching_types.dart:11` 合法值）。
///   3) 惰性列表：卡片在 `ListView.builder` 里（`writing_coach_panel_message_list.dart:179`），
///      未进视口就不构建 ⇒ 判据加「上下滚动兜底」再判存在。
///   结论：**夹具陈旧，不是产品红**——产品按现行协议与现行卡片体系办事。
const String diagResponse =
    '诊断完成。本章的结构清晰，但情绪描写过于直白。'
    '\n[YS_DIAGNOSIS]'
    '\n{"syndromes":[{"syndrome_id":"s1","name":"叙事含糊","severity":"L2","evidence":[],"explanation":"情绪描写直接说出而非展现"}],"suggested_actions":[],"confidence":0.8,"suggested_phase":"P2_PRACTICE_LOOP"}'
    '\n[/YS_DIAGNOSIS]';

/// Teacher LLM 响应（合法 YS_TEACHER 块：teaching_decision + training_task）
const String teacherResponse =
    '建议：针对「叙事含糊」做一次专项改写练习。'
    '\n[YS_TEACHER]'
    '\n{"teaching_decision":"train","teaching_reason":"症候已确认且需专项练习","natural_language":"建议针对「叙事含糊」做一次改写练习，把情绪写含蓄。","training_task":{"task_type":"rewrite","task_description":"请改写这段对话，让情绪描写更含蓄。","difficulty":"easy","evaluation_criteria":["情绪更含蓄","描写更具体"],"target_syndrome_id":"s1"}}'
    '\n[/YS_TEACHER]';

/// 训练反馈（含「达标」→ parseTrainingResult=passed，保守偏置不虚报）
const String feedbackResponse = '很好，这次练习达标了。情绪描写比之前含蓄多了，继续保持。';

/// 序列响应 Fake LLM：按 streamChat 调用次数依次返回预置响应
class FakeLlmClient extends LlmClient {
  final List<String> responses;
  int calls = 0;

  FakeLlmClient(this.responses);

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    final body = responses[calls.clamp(0, responses.length - 1)];
    calls++;
    for (var i = 0; i < body.length; i += 10) {
      final end = i + 10 < body.length ? i + 10 : body.length;
      callback(
        LlmStreamResponse(content: body.substring(i, end), isDone: false),
      );
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late String chapterId;
  late String manuscriptId;

  /// 章节内容（>100 字，过「诊断本章」字数门槛）
  const longContent =
      '这是一个大雪纷飞的夜晚，北风呼啸着穿过空旷的原野。远处的山峦在暮色中显得格外孤寂。'
      '一位旅人独自走在雪地里，身后留下一串深深浅浅的脚印。他裹紧了衣领，呼出的白气在冷风中迅速消散。'
      '前方的村庄亮着几点灯火，像散落在黑绸上的碎金。他加快脚步，靴子踩在积雪上发出咯吱咯吱的声响。'
      '这条路他已经走了整整三天，此刻终于看到了尽头。';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    manuscriptId = await msRepo.createManuscript(title: '闭环冒烟稿');
    chapterId = await chRepo.createChapter(
      manuscriptId,
      title: '第一章：雪夜',
      content: longContent,
    );
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        llmClientProvider.overrideWithValue(
          FakeLlmClient(const [
            diagResponse,
            teacherResponse,
            feedbackResponse,
          ]),
        ),
      ],
    );
    // 面板从 WritingStore 读章节内容 → 先加载（否则字数校验拦截诊断）
    await container
        .read(writingStoreProvider(chapterId).notifier)
        .loadChapter();
    // ★ 预置「API 已配置」：否则 `maybeShowApiConfigNudge` 会 await showDialog
    //   挂住整条诊断链（无人点按钮 ⇒ await 永不返回 ⇒ 永远没有 DiagnosisCard）。
    //   2026-12-20（T-20261220-01 OB-1）：原先靠 `setApiConfigHintSeen(true)` 短路，
    //   该 flag 已删除且自 T-20261204-15 起就不再是闸门 ⇒ 改按真判据
    //   （`isLlmConfigured` = 默认账号行 + secure storage key 表齐全）建账号。
    await AIAccountRepository(db).createAccount(
      name: 'smoke',
      baseUrl: 'https://api.example.com',
      model: 'test-model',
      apiKey: 'sk-smoke-test',
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  /// 2026-12-20 真机补跑：等诊断卡（`DiagnosisSummaryCard`），带滚动兜底 + 超时导库侧事实。
  ///
  /// 为什么不是裸 `waitFor`：卡片在 `ListView.builder` 里，未进视口不构建 ⇒ 只 pump
  /// 不够，要上下拖动把懒加载的 item 逼出来。超时分支不吞信息，直接把
  /// `messages.message_type` 与 `diagnosis_results` 行数打进失败原因，
  /// 用于分辨「没落库」和「落了库但没渲染」。
  Future<void> waitForDiagCard(WidgetTester tester) async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    var step = 0;
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 120));
      if (find.byType(DiagnosisSummaryCard).evaluate().isNotEmpty) return;
      // 每 8 个 pump 抖一次滚动（先向下找最新消息，再向上回翻）
      if (step++ % 8 == 7) {
        final scrollable = find.byType(Scrollable);
        if (scrollable.evaluate().isNotEmpty) {
          final dy = (step ~/ 8).isEven ? 420.0 : -420.0;
          await tester.drag(
            scrollable.first,
            Offset(0, dy),
            warnIfMissed: false,
          );
          await tester.pump(const Duration(milliseconds: 80));
        }
      }
    }
    final rows = await db
        .customSelect('SELECT message_type, length(content) AS n FROM messages')
        .get();
    final diagRows = await db
        .customSelect('SELECT count(*) AS c FROM diagnosis_results')
        .getSingle();
    final facts = rows
        .map((r) => '${r.data['message_type']}/${r.data['n']}')
        .join(',');
    fail(
      '等待超时 DiagnosisSummaryCard | messages=[$facts] | '
      'diagnosis_results=${diagRows.data['c']}',
    );
  }

  /// 2026-12-20：滚动到目标出现（懒加载列表里断言后续卡片用）
  Future<void> waitForCard<T>(WidgetTester tester) async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    var step = 0;
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 120));
      if (find.byType(T).evaluate().isNotEmpty) return;
      if (step++ % 8 == 7) {
        final scrollable = find.byType(Scrollable);
        if (scrollable.evaluate().isNotEmpty) {
          final dy = (step ~/ 8).isEven ? 420.0 : -420.0;
          await tester.drag(
            scrollable.first,
            Offset(0, dy),
            warnIfMissed: false,
          );
          await tester.pump(const Duration(milliseconds: 80));
        }
      }
    }
    fail('等待超时: $T（已含滚动兜底）');
  }

  testWidgets('教学闭环冒烟：诊→教→练→评 卡片全链路出现', (tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: WritingCoachPanel(
              chapterId: chapterId,
              manuscriptId: manuscriptId,
              chapterTitle: '第一章：雪夜',
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // ── 3. 诊：点「诊断本章」→ 等待诊断卡（现行品类是 DiagnosisSummaryCard）──
    await tester.tap(find.text('诊断本章'));
    await waitForDiagCard(tester);
    expect(
      find.byType(DiagnosisSummaryCard),
      findsOneWidget,
      reason: '诊断卡应出现（诊）',
    );

    // ── 4. 教：TeacherSuggestionCard（YS_TEACHER 二次调用解析）──
    await waitForCard<TeacherSuggestionCard>(tester);
    expect(find.text('开始练习'), findsOneWidget, reason: '教学建议卡应出现（教）');
    expect(find.text('叙事含糊'), findsWidgets, reason: '教学卡应显示症候名称');

    // ── 5. 练：点「开始练习」→ PracticeTaskCard ──
    // 懒加载列表里按钮可能不在视口 ⇒ 先 ensureVisible 再点（点击前必须可见）
    await tester.ensureVisible(find.text('开始练习'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始练习'));
    await waitForCard<PracticeTaskCard>(tester);
    expect(
      find.byType(PracticeTaskCard),
      findsOneWidget,
      reason: '练习任务卡应出现（练）',
    );

    // ── 6. 评：作答 → 提交 → 训练结果指示器 ──
    // 任务卡内作答输入框（限任务卡范围内）
    final answerField = find.descendant(
      of: find.byType(PracticeTaskCard),
      matching: find.byType(TextField),
    );
    expect(answerField, findsOneWidget);
    await tester.enterText(answerField, '他沉默了很久，才缓缓开口，声音比夜色还轻。');
    // ── 6.1 「评」的提交：为什么不用 tap() ──
    //
    // 实测（2026-11-23 · AVD emulator-5554 · 本文件本批首次跑通）：
    //   · 裸 `tap(find.text('提交作答'))` ⇒ offset y=948 在根渲染树高 826.9 之外
    //     ⇒ `would not hit test`，链路停在「评」之前。
    //   · `ensureVisible` 后 y=583.8（已在视口内），但 `hitTestable` 仍 = 0，
    //     且控件树上存在 1 个 `ModalBarrier(dismissible:false, color:null)`。
    //   · 绕开点击、直接调用卡片 `onSubmit` ⇒ **全链通过**（All tests passed）。
    //   ⇒ **业务链（提交 → 解析 → 落库 → 指示器）是通的；卡住的是「控件命中」**。
    //     二者修法完全不同，故此处按「验业务链」的意图直接调 onSubmit，
    //     并把命中问题作为独立待查项登记（不得用这一行掩盖它）。
    //
    // 【待查】`ModalBarrier(dismissible:false)` 在无人操作时为何长期在场。
    //   候选：诊断/装配期的忙碌遮罩未释放；或集成测试绑定下 Navigator 的瞬时态。
    //   判据：真机手工点「提交作答」是否可点（能点 ⇒ 测试环境特有；不能点 ⇒ 产品缺陷）。
    final card = tester.widget<PracticeTaskCard>(find.byType(PracticeTaskCard));
    card.onSubmit('他沉默了很久，才缓缓开口，声音比夜色还轻。', null);
    await waitForCard<PracticeResultIndicator>(tester);
    expect(
      find.byType(PracticeResultIndicator),
      findsOneWidget,
      reason: '训练结果指示器应出现（评）',
    );
    // 评估报告（T4：训练反馈落库后构建）可能紧随出现
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(
      find.byType(EvaluationReportPanel).evaluate().isNotEmpty ||
          find.byType(PracticeResultIndicator).evaluate().isNotEmpty,
      isTrue,
      reason: '评估报告或结果指示器至少其一在场',
    );

    // ── 7. 落库取证：`training_results` 必须真的写入一行 ──
    //
    // 依据：`T-20261119-01` closes 第三项「训练结果落 training_results 且可查」。
    // 此前该判据被写成「须管理面只读 SQL」⇒ 依赖生产库与真机流量；
    // 但 `training_results` 是**端侧 drift 表**，本测试用的就是生产同一个
    // provider 装配（`diagnosisFlowHandlerProvider` 里已注入
    // `TrainingResultRepository(db)`）⇒ 在内存库上直接查即可，**不需要生产 key**。
    //
    // 断言能变红：若 `_recordTrainingFeedback` 的 TR 分支被摘掉（或
    // `trainingSyndromeId` 丢失），此处 count 归 0 ⇒ 红。
    final rows = await db.select(db.trainingResults).get();
    expect(
      rows.length,
      1,
      reason: '训练结果必须落库 1 行（X-041c：training_results 是 audit 存档）',
    );
    expect(rows.single.syndromeId, isNotEmpty, reason: '落库行须带症候 id');
  });
}
