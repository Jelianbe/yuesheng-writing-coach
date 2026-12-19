// ─────────────────────────────────────────────────────────────
// WritingCoachPanel widget 测试 — 半屏 AI 教练面板
//
// 覆盖路径：
//   #1 渲染：拖拽手柄 + 诊断按钮 + 关闭按钮 + 输入栏 + 空状态
//   #2 点击关闭 → 触发 onClose 回调
//   #3 输入消息 + 发送 → 用户消息出现在列表
//   #4 点击诊断 → 字数不足被拦截（D1 真链路改造）
//   #5 错误横幅：setError → 红色横幅 + 关闭按钮可消除
//   #6 双击拖拽手柄 → 面板高度变化
//   D1-1 诊断 → chat_service.sendMessage 被调用（phase=P1_WORLD）
//   D1-2 诊断 → 用户消息出现在列表
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/config/app_theme.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/ai_account_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/evaluation_providers.dart';
import 'package:writingcoach/providers/practice_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/providers/writing_providers.dart';
import 'package:writingcoach/services/chat_service.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';
import 'package:writingcoach/services/realtime_observation_service.dart';
import 'package:writingcoach/features/chat/partial_agreement_card.dart';
import 'package:writingcoach/widgets/practice_task_card.dart';
import 'package:writingcoach/features/writing/writing_coach_panel.dart';
import 'package:writingcoach/features/writing/writing_coach_panel_view.dart';

import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;

import '../helpers/mock_secure_storage.dart';

/// 测试用 Fake LLM：预设 chatCompletion 响应（ADR-C88 快速观察非流式化；
/// streamChat 保留供聊天/诊断链路 mock）
class FakeLlmClient extends LlmClient {
  final String fullResponse;
  Exception? error;

  /// 批次98：记录最后一次 LLM 请求消息（断言「AI 收到全文 + 协议」）。
  List<ChatMessage>? capturedMessages;

  FakeLlmClient(this.fullResponse, {this.error});

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    capturedMessages = messages;
    if (error != null) throw error!;

    const chunkSize = 10;
    for (int i = 0; i < fullResponse.length; i += chunkSize) {
      final end = i + chunkSize < fullResponse.length
          ? i + chunkSize
          : fullResponse.length;
      callback(
        LlmStreamResponse(
          content: fullResponse.substring(i, end),
          isDone: false,
        ),
      );
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    if (error != null) throw error!;
    return ChatCompletionResult(content: fullResponse, finishReason: 'stop');
  }
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late String chapterId;
  late String msId;

  /// 批次98：共享 Fake LLM 实例（断言「AI 收到全文 + 协议」用）。
  late FakeLlmClient fakeLlm;

  /// T-20261204-15：secure_storage 通道替身（守卫与 nudge 每次都会读配置）
  late MockSecureStorage secureStorage;

  /// 字数 ≥100 的章节内容（D1 真链路要求字数校验通过）
  const longContent =
      '这是一个大雪纷飞的夜晚，北风呼啸着穿过空旷的原野，'
      '远处的山峦在暮色中显得格外孤寂。一位旅人独自走在雪地里，'
      '身后留下一串深深浅浅的脚印，很快又被新雪覆盖。'
      '他裹紧了身上的斗篷，目光投向远方那点若隐若现的灯火。';

  /// 字数 <100 的章节内容（用于 D1 字数校验测试）
  const shortContent = '这是一个大雪纷飞的夜晚。';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // T-20261204-15（舰长 2026-12-04 裁「甲案 + 删」）：诊断入口新增
    // 「无 key 且无平台通道 ⇒ 只提示、不发起请求」守卫，且 nudge 改为**每次**触发
    // （不再被 api_config_hint_seen 短路）。本文件测的是诊断/教学链路本身，
    // 与守卫无关 ⇒ 预置一份可用配置，让守卫不触发。
    //   ① 守卫会经 AIAccountRepository 读 secure storage（flutter_secure_storage），
    //      testWidgets 下不装替身会**永久挂起**（见 test/helpers/mock_secure_storage.dart:4-11）；
    //   ② 必须建**真实账号行**（不是只塞旧单键）：nudge 的判据是
    //      `getDefaultAccountConfig() != null`（ADR-C121-2 单一真源 = ai_accounts
    //      + secure storage 的 key 表）。只塞旧单键会让 nudge 仍判「未配」而弹窗，
    //      把本文件的对话用例全挡在模态框后面；createAccount 会同时写 key 表。
    // 守卫自身行为见 test/widgets/api_config_nudge_test.dart 与下方 L-A 用例。
    secureStorage = MockSecureStorage()..install();
    addTearDown(secureStorage.uninstall);
    await AIAccountRepository(db).createAccount(
      name: 'test',
      baseUrl: 'https://api.example.com',
      model: 'test-model',
      apiKey: 'sk-test-key',
    );
    fakeLlm = FakeLlmClient('诊断完成。本章结构清晰，节奏明快。');
    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    msId = await msRepo.createManuscript(title: '测试作品');
    chapterId = await chRepo.createChapter(
      msId,
      title: '第一章：启程',
      content: longContent,
    );
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        // D1：注入 FakeLlmClient，避免真实 LLM 调用
        chatServiceProvider.overrideWith((ref) {
          return ChatService(
            sessionRepo: SessionRepository(db),
            stateRepo: TeachingStateRepository(db),
            diagnosisRepo: DiagnosisRepository(db),
            referenceRepo: ReferenceRepository(db),
            llmClient: fakeLlm,

            messageInjector: MessageInjector(
              sessionRepo: SessionRepository(db),

              diagnosisRepo: DiagnosisRepository(db),

              studentModelRepo: StudentModelRepository(db),

              referenceRepo: ReferenceRepository(db),

              chapterRepo: ChapterRepository(db),

              manuscriptRepo: ManuscriptRepository(db),

              diagnosisCommitter: DiagnosisCommitter(
                sessionRepo: SessionRepository(db),

                stateRepo: TeachingStateRepository(db),

                diagnosisRepo: DiagnosisRepository(db),

                studentModelRepo: StudentModelRepository(db),

                referenceRepo: ReferenceRepository(db),

                chapterRepo: ChapterRepository(db),
              ),

              material: const MaterialCapabilityImpl(),
            ),
            diagnosisFlowHandler: DiagnosisFlowHandler(
              sessionRepo: SessionRepository(db),
              stateRepo: TeachingStateRepository(db),
              diagnosisRepo: DiagnosisRepository(db),
              studentModelRepo: StudentModelRepository(db),
              referenceRepo: ReferenceRepository(db),
              chapterRepo: ChapterRepository(db),
              teacherSuggestionRepo: TeacherSuggestionRepository(db),
              llmClient: FakeLlmClient('诊断完成。本章结构清晰，节奏明快。'),

              messageInjector: MessageInjector(
                sessionRepo: SessionRepository(db),

                diagnosisRepo: DiagnosisRepository(db),

                studentModelRepo: StudentModelRepository(db),

                referenceRepo: ReferenceRepository(db),

                chapterRepo: ChapterRepository(db),

                manuscriptRepo: ManuscriptRepository(db),

                diagnosisCommitter: DiagnosisCommitter(
                  sessionRepo: SessionRepository(db),

                  stateRepo: TeachingStateRepository(db),

                  diagnosisRepo: DiagnosisRepository(db),

                  studentModelRepo: StudentModelRepository(db),

                  referenceRepo: ReferenceRepository(db),

                  chapterRepo: ChapterRepository(db),
                ),

                material: const MaterialCapabilityImpl(),
              ),
              diagnosisCommitter: DiagnosisCommitter(
                sessionRepo: SessionRepository(db),
                stateRepo: TeachingStateRepository(db),
                diagnosisRepo: DiagnosisRepository(db),
                studentModelRepo: StudentModelRepository(db),
                referenceRepo: ReferenceRepository(db),
                chapterRepo: ChapterRepository(db),
              ),
              diagnosis: const DiagnosisCapabilityImpl(),
              genUi: const GenUiParser(),
            ),
          );
        }),
        // 批次69（A7 双通道）：快速观察实时通道注入 Fake LLM
        realtimeObservationServiceProvider.overrideWith((ref) {
          return RealtimeObservationService(
            llmClient: FakeLlmClient('快速观察反馈：这句的节奏偏快。'),
            sessionRepo: SessionRepository(db),
            editorObservationRepo: EditorObservationRepository(db),
          );
        }),
      ],
    );
    // D1：让 WritingStore 加载章节内容到 localContent（_handleDiagnose 从 store 读取内容）
    await container
        .read(writingStoreProvider(chapterId).notifier)
        .loadChapter();
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Widget buildPanel({
    VoidCallback? onClose,
    void Function(String suggestion, String? messageId)? onAdopt,
    String? customChapterId,
    String? customChapterTitle,
    String? pendingDiagnoseText,
  }) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: WritingCoachPanel(
            chapterId: customChapterId ?? chapterId,
            manuscriptId: msId,
            chapterTitle: customChapterTitle ?? '第一章：启程',
            onClose: onClose ?? () {},
            onAdopt: onAdopt,
            pendingDiagnoseText: pendingDiagnoseText,
          ),
        ),
      ),
    );
  }

  group('WritingCoachPanel', () {
    testWidgets('#1 渲染按钮行、关闭按钮、输入栏、空状态', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 批次82 P0-④：侧栏形态，不再有拖拽手柄
      expect(find.byKey(const Key('dragHandle')), findsNothing);
      // 诊断本章按钮
      expect(find.text('诊断本章'), findsOneWidget);
      // 关闭按钮
      expect(find.byIcon(Icons.close), findsOneWidget);
      // 输入栏
      expect(find.byType(TextField), findsOneWidget);
      // 发送按钮
      expect(find.byIcon(Icons.send), findsOneWidget);
      // 空状态
      expect(find.text('有问题问教练'), findsOneWidget);
    });

    testWidgets('#2 点击关闭按钮 → 触发 onClose 回调', (tester) async {
      bool closeCalled = false;
      await tester.pumpWidget(buildPanel(onClose: () => closeCalled = true));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(closeCalled, isTrue);
    });

    testWidgets('#3 输入消息 + 发送 → 用户消息出现在列表', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 空状态初始显示
      expect(find.text('有问题问教练'), findsOneWidget);

      // 输入消息
      await tester.enterText(find.byType(TextField), '测试消息');
      await tester.pump();

      // 点击发送
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();

      // 用户消息应出现在列表中
      expect(find.text('测试消息'), findsOneWidget);
      // 空状态应消失
      expect(find.text('有问题问教练'), findsNothing);
    });

    testWidgets('#4 点击诊断 → 字数不足被 SnackBar 拦截（D1 真链路改造）', (tester) async {
      // 创建短内容章节
      final chRepo = ChapterRepository(db);
      final shortChapterId = await chRepo.createChapter(
        msId,
        title: '短章节',
        content: shortContent,
      );
      // 让 WritingStore 加载短内容（_handleDiagnose 从 store 读取 localContent 做字数校验）
      await container
          .read(writingStoreProvider(shortChapterId).notifier)
          .loadChapter();

      await tester.pumpWidget(
        buildPanel(customChapterId: shortChapterId, customChapterTitle: '短章节'),
      );
      await tester.pumpAndSettle();

      // 点击诊断本章
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 应弹出 SnackBar 提示字数不足
      expect(find.text('请至少输入 100 字后再提交诊断'), findsOneWidget);
      // 不应出现诊断用户消息（被拦截）
      expect(find.text('请诊断本章内容'), findsNothing);
    });

    // ─────────────────────────────────────────────────────────────
    // P2（T-20261126-05 · R-027 批号「2026-11-26 四项全批 A」）
    //
    // 改前缺陷：`diagnoseWithText` 里 `maybeShowApiConfigNudge`（原 :80）在
    // 字数校验（原 :90）之前 ⇒ 0 字章节点「诊断本章」先被引导去配 API Key，
    // 填完才发现字数不够。根因是**调用顺序**，不是文案。
    //
    // 判据：0 字 + 未配 API 时，**只**出现字数 SnackBar，**不得**出现 API 对话框。
    // 变红条件：出现「还未配置 AI 服务商 API」即红。
    // ─────────────────────────────────────────────────────────────
    testWidgets('P2 0 字 + 未配 API → 只报字数不足，不先弹 API 配置对话框', (tester) async {
      // 反向预置：撤回 setUp 的「已展示」标记（否则 nudge 本就静默，测不出顺序）
      await AppStateRepository(db).setApiConfigHintSeen(false);
      final storage = MockSecureStorage()..install();
      addTearDown(storage.uninstall);

      expect(
        await AppStateRepository(db).getApiConfigHintSeen(),
        isFalse,
        reason: '前置：本用例要求「未看过提示」的初始态',
      );

      final chRepo = ChapterRepository(db);
      final emptyChapterId = await chRepo.createChapter(
        msId,
        title: '空章节',
        content: '',
      );
      await container
          .read(writingStoreProvider(emptyChapterId).notifier)
          .loadChapter();

      await tester.pumpWidget(
        buildPanel(customChapterId: emptyChapterId, customChapterTitle: '空章节'),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('诊断本章'));
      await tester.pumpAndSettle();

      // 必达：字数提示出现
      expect(find.text('请至少输入 100 字后再提交诊断'), findsOneWidget);
      // ★ 核心判据（P2 的整条价值）：API 对话框不得抢先
      expect(
        find.text('还未配置 AI 服务商 API'),
        findsNothing,
        reason: '0 字就弹 API 配置 ⇒ 校验顺序回退（P2 缺陷复现）',
      );
      // 附带收益：字数不足时 nudge 根本没执行（T-20261204-15 后该 helper
      // 已对 api_config_hint_seen 零写入，本断言退化为「零副作用」核对）
      expect(
        await AppStateRepository(db).getApiConfigHintSeen(),
        isFalse,
        reason: '字数不足时 nudge 未执行；helper 现已不写该 key，仍须保持 false',
      );
    });

    testWidgets('L-A 100 字 + 无 key 无通道 → 弹引导且**不发起诊断**（T-20261204-15）', (
      tester,
    ) async {
      // 撤掉 setUp 的可用配置：模拟「没配 Key、也没有平台通道」的真实手机端
      final storage = MockSecureStorage()..install();
      addTearDown(storage.uninstall);

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      await tester.tap(find.text('诊断本章'));
      await tester.pumpAndSettle();

      // ① 提示照弹（P2 顺序未被回退：字数够才轮到守卫）
      expect(
        find.text('还未配置 AI 服务商 API'),
        findsOneWidget,
        reason: '字数够时守卫必须先弹提示（不得静默降级成示例回复）',
      );

      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();

      // ② ★ 守卫的整条价值：关闭提示后**不得**继续诊断
      final chatState = container.read(writingCoachStoreProvider(chapterId));
      expect(
        chatState.messages,
        isEmpty,
        reason: '守卫后 return：一条用户/助手消息都不该落（改回「只提示不 return」⇒ 本例必红）',
      );
      expect(
        fakeLlm.capturedMessages,
        isNull,
        reason: '★ 零 LLM 调用：不得走到示例回复（kFreeTestReply 的假成功）',
      );
      expect(
        await DiagnosisRepository(db).getAllDiagnosisRows(),
        isEmpty,
        reason: '★ diagnosis_results 零新增',
      );
    });

    testWidgets('#5 错误横幅：setError → 红色横幅 + 可关闭', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 初始无错误横幅
      expect(find.byIcon(Icons.error_outline), findsNothing);

      // 设置错误状态
      container
          .read(writingCoachStoreProvider(chapterId).notifier)
          .setError('测试错误信息');
      await tester.pump();

      // 错误横幅应显示
      expect(find.text('测试错误信息'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      // 此时应有 2 个 close 图标（面板关闭 + 横幅关闭）
      expect(find.byIcon(Icons.close), findsNWidgets(2));

      // 点击横幅内的关闭按钮消除错误
      final banner = find.byWidgetPredicate(
        (w) => w is Container && w.color == AppColors.dangerBg,
      );
      final dismissBtn = find.descendant(
        of: banner,
        matching: find.byIcon(Icons.close),
      );
      await tester.tap(dismissBtn);
      await tester.pump();

      // 错误横幅应消失
      expect(find.text('测试错误信息'), findsNothing);
      expect(find.byIcon(Icons.error_outline), findsNothing);
      // 恢复为 1 个 close 图标（仅面板关闭）
      expect(find.byIcon(Icons.close), findsOneWidget);
    });

    testWidgets('#6 批次82 P0-④ 侧栏形态：面板填满父容器高度', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 面板高度 = Scaffold body 高度（600 - AppBar 0 = 600）
      final size = tester.getSize(find.byType(WritingCoachPanel));
      expect(size.height, 600, reason: '侧栏面板应填满父容器高度');
      // 无拖拽手柄（收起由页面侧 FAB/关闭开关）
      expect(find.byKey(const Key('dragHandle')), findsNothing);
    });

    testWidgets('#7 渲染「诊断本章」主按钮 + ⋮ 菜单（快速观察收进溢出菜单）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      expect(find.text('诊断本章'), findsOneWidget);
      // 快速观察藏在 ⋮ 菜单内，菜单未展开时不直出
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
      expect(find.text('快速观察'), findsNothing);

      // 展开 ⋮ 菜单后菜单项可达
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      expect(find.text('快速观察'), findsOneWidget);
    });

    testWidgets('#8 ⋮ 菜单点快速观察 → 实时观察反馈写入消息列表（A7 轻通道）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 展开 ⋮ 菜单，再点快速观察（章节内容 longContent ≥50 字）
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('快速观察'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 实时观察反馈应出现在消息列表（observe 写入 assistant 消息 + 刷新列表）
      expect(find.text('快速观察反馈：这句的节奏偏快。'), findsOneWidget);

      // 不触发全量诊断：无「诊断本章」的完整诊断 prompt 用户消息
      final chatState = container.read(writingCoachStoreProvider(chapterId));
      expect(chatState.messages.length, greaterThanOrEqualTo(1));
      expect(chatState.messages.last.role, 'assistant');
    });

    testWidgets('#9 ⋮ 菜单点快速观察 → 字数不足被 SnackBar 拦截', (tester) async {
      // 创建短内容章节（<50 字）
      final chRepo = ChapterRepository(db);
      final shortChapterId = await chRepo.createChapter(
        msId,
        title: '短章节',
        content: shortContent,
      );
      await container
          .read(writingStoreProvider(shortChapterId).notifier)
          .loadChapter();

      await tester.pumpWidget(
        buildPanel(customChapterId: shortChapterId, customChapterTitle: '短章节'),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('快速观察'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 应弹出 SnackBar 提示字数不足，且不写入观察消息
      expect(find.text('请至少写 50 字后再快速观察'), findsOneWidget);
      final chatState = container.read(
        writingCoachStoreProvider(shortChapterId),
      );
      expect(chatState.messages.isEmpty, isTrue);
    });

    testWidgets('#10 idle 面板顶部恒定 1 行：两条起草开关文案均不出现', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 顶部按钮行恒定一行（诊断本章 + ⋮ + ✕）
      expect(find.byType(WritingCoachButtonRow), findsOneWidget);
      // 两条已删除的开关文案均不得出现
      expect(find.text('这次我自己来（独立起稿）'), findsNothing);
      expect(find.text('这一章我自己写（完整章）'), findsNothing);
    });

    testWidgets('#11 ⋮ 菜单项回调合同：点一次快速观察 = onObserve 1 次，不触 onDiagnose', (
      tester,
    ) async {
      int observeCalls = 0;
      int diagnoseCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WritingCoachButtonRow(
              isStreaming: false,
              onObserve: () => observeCalls++,
              onDiagnose: () => diagnoseCalls++,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 展开 ⋮ 菜单，点一次「快速观察」
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('快速观察'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 点一次 = 回调 1 次；不触发诊断链路
      expect(observeCalls, 1);
      expect(diagnoseCalls, 0);
    });
  });

  // ── D1: 诊断本章真链路集成测试 ──
  // 验证 _handleDiagnose 接通 chat_service 真链路后的行为
  group('诊断本章真链路集成测试', () {
    testWidgets('D1-1 诊断 → chat_service.sendMessage 被调用（phase=P1_WORLD）', (
      tester,
    ) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 初始 phase 应为 P0_ENGAGE（createBlankSession 默认值）
      final stateRepo = TeachingStateRepository(db);
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      final stateBefore = await stateRepo.getTeachingState(sid);
      expect(stateBefore?.currentPhase, 'P0_ENGAGE');

      // 点击诊断本章，等待真链路 sendMessage 完成
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      // DB 中 phase 应被更新为 P1_WORLD（对齐 RN updatePhase 前置）
      final stateAfter = await stateRepo.getTeachingState(sid);
      expect(stateAfter?.currentPhase, 'P1_WORLD');

      // 章节内容应已落库（saveNow 前置）+ lastDiagnosedAt 非空
      final chRepo = ChapterRepository(db);
      final chapterAfter = await chRepo.getChapter(chapterId);
      expect(chapterAfter?.lastDiagnosedAt, isNotNull);
    });

    testWidgets('D1-2 诊断 → 用户消息出现在列表 + 流式回复触发', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 点击诊断本章
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 内存 store 应有用户消息 + assistant 消息
      // onComplete 后 setMessages 用 DB 消息替换内存（DB user 消息是简洁诊断请求）
      final chatState = container.read(writingCoachStoreProvider(chapterId));
      expect(chatState.messages.length, greaterThanOrEqualTo(2));
      expect(chatState.messages[0].role, 'user');
      // 批次98：DB 中 user 消息是简洁的「已发送章节」式请求（不含全文）
      expect(chatState.messages[0].content, '请诊断本章：《第一章：启程》');
      expect(chatState.messages[1].role, 'assistant');

      // 由于 FakeLlmClient 返回 "诊断完成..."，streaming 应最终为 false
      expect(chatState.isStreaming, isFalse);
    });

    testWidgets('D1-3 诊断用户消息简洁展示 + 运行时注入全文（批次98）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 点击诊断，等待完成
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 批次98：对话历史（落库）只展示简洁消息——「已发送章节」式文本，
      // 不含全文、不含协议指令；[YS_DIAGNOSIS] 协议与全文均在运行时注入。
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      final messages = await sessionRepo.listMessages(sid);
      final userMsg = messages.firstWhere((m) => m.role == 'user');
      expect(userMsg.content, '请诊断本章：《第一章：启程》');
      expect(userMsg.content, isNot(contains('大雪纷飞')));
      expect(userMsg.content, isNot(contains('[YS_DIAGNOSIS]')));

      // AI 侧收到全部内容：运行时注入的全文 + 诊断协议
      final fake = fakeLlm;
      final llmUser = fake.capturedMessages!.lastWhere((m) => m.role == 'user');
      expect(llmUser.content, contains('大雪纷飞'));
      expect(llmUser.content, contains('[YS_DIAGNOSIS]'));
      expect(llmUser.content, contains('suggested_actions'));
    });

    testWidgets('D1-4 会话隔离：两章节各自诊断，teaching_state 互不影响', (tester) async {
      // 创建第二个章节（长内容，通过字数校验）
      final chRepo = ChapterRepository(db);
      final chapterId2 = await chRepo.createChapter(
        msId,
        title: '第二章：夜行',
        content: longContent,
      );
      // D1：让第二章的 WritingStore 也加载内容
      await container
          .read(writingStoreProvider(chapterId2).notifier)
          .loadChapter();

      // 第一步：诊断第一章
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 第二步：切换到第二章面板并诊断
      await tester.pumpWidget(
        buildPanel(customChapterId: chapterId2, customChapterTitle: '第二章：夜行'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      // 验证两个章节的 teaching_state 都被更新为 P1_WORLD（各自独立）
      final stateRepo = TeachingStateRepository(db);
      final sid1 = await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(msId, chapterId);
      final sid2 = await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(msId, chapterId2);
      final state1 = await stateRepo.getTeachingState(sid1);
      final state2 = await stateRepo.getTeachingState(sid2);

      expect(state1?.currentPhase, 'P1_WORLD');
      expect(state2?.currentPhase, 'P1_WORLD');
      // 会话 ID 应不同（隔离）
      expect(sid1, isNot(sid2));
    });

    // ── 故障路径复位回归：LLM 报错 → 错误横幅 + 流式/诊断中复位 + 可再次发起 ──
    testWidgets('诊断链路 LLM 报错 → 错误横幅 + 流式复位 + 可再次发起', (tester) async {
      fakeLlm.error = Exception('boom: 网络断开');
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      var state = container.read(writingCoachStoreProvider(chapterId));
      expect(state.isStreaming, isFalse, reason: '报错后流式必须复位，不得一直转圈');
      expect(find.byIcon(Icons.error_outline), findsOneWidget);

      // 复位后再次发起：若 host 诊断中标志泄漏，第二次会被再入守卫静默吞掉
      fakeLlm.error = null;
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      state = container.read(writingCoachStoreProvider(chapterId));
      final userCount = state.messages.where((m) => m.role == 'user').length;
      expect(userCount, greaterThanOrEqualTo(2), reason: '复位后第二次诊断必须能真正发起');
    });

    // ── 批次6 M1：整章诊断阶段回退拦截 ──

    testWidgets('M1-1 已到 P2 学员整章诊断 → 阶段不回退到 P1（批次6）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      final stateRepo = TeachingStateRepository(db);
      final sid = await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(msId, chapterId);
      // 模拟学员已进入 P2 训练阶段（FSM 单调前进的中间态）
      await stateRepo.updatePhase(sid, 'P2_PRACTICE_LOOP');

      // 整章诊断
      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      final stateAfter = await stateRepo.getTeachingState(sid);
      expect(
        stateAfter?.currentPhase,
        'P2_PRACTICE_LOOP',
        reason: 'M1: P2 学员整章诊断不应被非法回退到 P1（validatePhaseTransition 拦截降级）',
      );
    });

    testWidgets('M1-2 P0 学员整章诊断 → 正常推进到 P1（不破坏既有行为）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      final stateRepo = TeachingStateRepository(db);
      final sid = await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(msId, chapterId);
      // 初始 P0（createBlankSession 默认）

      await tester.tap(find.text('诊断本章'));
      await tester.pump();
      await tester.pumpAndSettle();

      final stateAfter = await stateRepo.getTeachingState(sid);
      expect(
        stateAfter?.currentPhase,
        'P1_WORLD',
        reason: 'M1: P0→P1 是合法递进，应正常推进（回归 D1-1 行为）',
      );
    });

    // ── 批次6 E1：面板初始化恢复该章节会话评估报告 ──

    testWidgets('E1-1 面板初始化恢复章节会话评估报告（批次6）', (tester) async {
      // 先为章节会话种子诊断 + 构建评估报告（落库 app_state）
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      final msgId = await sessionRepo.addMessage(
        sid,
        'assistant',
        '诊断内容',
        messageType: 'diagnosis_result',
      );
      final diagRepo = DiagnosisRepository(db);
      await diagRepo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: msgId,
          syndromes: [
            {'syndrome_id': 's1', 'name': '叙事含糊', 'severity': 'L2'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
        ),
      );
      // 构建评估报告（写入 app_state KV，模拟训练反馈后的持久化）
      final evalStore = container.read(evaluationReportsProvider.notifier);
      await evalStore.buildEvaluationReport(sid, msgId);
      expect(evalStore.state.reports.containsKey(msgId), isTrue);

      // 打开面板 → _initSession → restoreForSession 从 DB 恢复
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      final restored = container.read(evaluationReportsProvider);
      expect(
        restored.reports.containsKey(msgId),
        isTrue,
        reason: 'E1: 面板初始化应从 app_state KV 恢复该章节会话的历史评估报告',
      );
      expect(restored.currentRound, greaterThanOrEqualTo(1));
    });

    // C2 接线判据（批次 1f4abb61 事故的防复发网）：
    // 本文件其余用例都在 setUp 里给了可用配置，而 api_config_nudge_test 是
    // **直接调 helper** ⇒ 若有人把 `maybeShowApiConfigNudge(...)` 从诊断入口删掉，
    // 两边都会照绿。故必须有本用例：**不给配置 + 走真实入口**。
    //
    // ★ 2026-12-04 口径变更（T-20261204-15）：本条原判据是「〔稍后〕后诊断继续」
    //   （前提：nudge 只提示不阻断）。舰长裁「甲案 + 删」后，无 key 且无通道
    //   必须**阻断** ⇒ 原判据守护的正是被推翻的旧行为，本批按新口径改写。
    testWidgets('L-C 有 key → 守卫不触发、行为不变（诊断照常发起）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      await tester.tap(find.text('诊断本章'));
      await tester.pumpAndSettle();

      expect(
        find.text('还未配置 AI 服务商 API'),
        findsNothing,
        reason: '已配置 ⇒ 不得弹引导（守卫与 nudge 都必须让路）',
      );
      final chatState = container.read(writingCoachStoreProvider(chapterId));
      expect(
        chatState.messages.any((m) => m.role == 'user'),
        isTrue,
        reason: '有 key ⇒ 诊断照常发起（守卫不得误伤正常路径）',
      );
      expect(fakeLlm.capturedMessages, isNotNull, reason: '有 key ⇒ 真的调了 LLM');
    });

    testWidgets('C2 未配 + 无通道 → 诊断前弹引导，且〔稍后〕后不发起请求（接线判据）', (tester) async {
      // 去掉 setUp 的可用配置，并隔离 secure_storage 通道
      final storage = MockSecureStorage()..install();
      addTearDown(storage.uninstall);

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // ① 接线：引导先于请求弹出
      await tester.tap(find.text('诊断本章'));
      await tester.pumpAndSettle();
      expect(find.text('还未配置 AI 服务商 API'), findsOneWidget);

      // ② 阻断：〔稍后〕后**不得**继续真实诊断链路
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();

      expect(find.text('还未配置 AI 服务商 API'), findsNothing);
      final chatState = container.read(writingCoachStoreProvider(chapterId));
      expect(
        chatState.messages,
        isEmpty,
        reason: '守卫在提示后必须 return（旧「引导关闭后诊断继续」判据已被 T-20261204-15 推翻）',
      );
      expect(fakeLlm.capturedMessages, isNull, reason: '零 LLM 调用');
    });
  });

  // ── D5-A: 教练面板卡片化 + 中间态优化测试 ──
  group('D5-A 教练面板卡片化 + 中间态', () {
    testWidgets('D5A-1 diagnosis_result 消息 → 渲染 DiagnosisCard（而非 JSON 文本）', (
      tester,
    ) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 注入一条 diagnosis_result 类型消息（模拟诊断落库后的卡片消息）
      final resultMsg = Message(
        id: 'diag-1',
        sessionId: chapterId,
        role: 'system',
        content: jsonEncode({
          'syndromeCount': 2,
          'syndromes': [
            {
              'syndrome_id': 'S001',
              'name': '情绪标签化',
              'severity': 'L2',
              'evidence_count': 2,
            },
            {
              'syndrome_id': 'S002',
              'name': '视角漂移',
              'severity': 'L1',
              'evidence_count': 1,
            },
          ],
          'suggestedActions': ['先处理情绪标签化'],
          'confidence': 0.85,
        }),
        timestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        messageType: 'diagnosis_result',
        truncated: 0,
      );
      container
          .read(writingCoachStoreProvider(chapterId).notifier)
          .addMessage(resultMsg);
      await tester.pump();

      // 渲染 DiagnosisCard header + 症候 chip
      expect(find.text('本次诊断'), findsOneWidget);
      expect(find.text('2 个问题'), findsOneWidget);
      expect(find.text('情绪标签化').hitTestable(), findsOneWidget);
      expect(find.text('视角漂移').hitTestable(), findsOneWidget);

      // 不应以原始 JSON 文本渲染
      expect(find.textContaining('syndromeCount'), findsNothing);
      expect(find.textContaining('suggestedActions'), findsNothing);
    });

    testWidgets('D5A-2 流式/诊断中 → 诊断按钮禁用（防重复触发）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 手动置流式状态（模拟诊断进行中）
      container
          .read(writingCoachStoreProvider(chapterId).notifier)
          .setStreaming(true);
      await tester.pump();

      // 诊断按钮应禁用（onPressed == null）
      final btn = tester.widget<TextButton>(
        find.ancestor(of: find.text('诊断本章'), matching: find.byType(TextButton)),
      );
      expect(btn.onPressed, isNull);
    });

    testWidgets('D5A-3 流式无内容 → 显示「思考中…」占位', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 置流式状态但 streamingContent 为空
      container
          .read(writingCoachStoreProvider(chapterId).notifier)
          .setStreaming(true);
      await tester.pump();

      // 列表末尾出现思考中占位
      expect(find.text('思考中…'), findsOneWidget);
    });
  });

  // ── B3: 划词诊断（选段诊断）测试 ──
  group('B3 划词诊断（选段诊断）', () {
    /// ≥20 字的选中文本
    const selectedText = '这是一个大雪纷飞的夜晚，北风呼啸着穿过空旷的原野，远处的山峦在暮色中显得格外孤寂。';

    testWidgets('B3-1 pendingDiagnoseText 注入 → 自动触发选段诊断', (tester) async {
      await tester.pumpWidget(buildPanel(pendingDiagnoseText: selectedText));
      await tester.pumpAndSettle();

      // onComplete 后内存消息被 DB 完整 prompt 替换 → 验证消息 role + 内容
      final chatState = container.read(writingCoachStoreProvider(chapterId));
      expect(chatState.messages.length, greaterThanOrEqualTo(2));
      expect(chatState.messages[0].role, 'user');
      expect(chatState.messages[0].content, contains('选中文本'));

      // DB 中 user 消息是选段诊断 prompt（含「选中文本」与选中内容）
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      final messages = await sessionRepo.listMessages(sid);
      final userMsg = messages.firstWhere((m) => m.role == 'user');
      expect(userMsg.content, '请诊断选中文本');
      // 批次97/98：协议指令不再内联进用户消息；选段全文运行时注入
      expect(userMsg.content, isNot(contains('[YS_DIAGNOSIS]')));
      // 诊断内容为选中文本而非整章
      final fake = fakeLlm;
      final llmUser = fake.capturedMessages!.lastWhere((m) => m.role == 'user');
      expect(llmUser.content, contains(selectedText));
    });

    testWidgets('B3-2 选段 <20 字 → SnackBar 拦截，不触发诊断', (tester) async {
      await tester.pumpWidget(buildPanel(pendingDiagnoseText: '太短了这段'));
      await tester.pumpAndSettle();

      // 应弹出 SnackBar 提示（选段下限 20 字，对齐 RN）
      expect(find.text('请至少选择 20 字以上的文本进行诊断'), findsOneWidget);
      // 不应出现选段诊断用户消息
      expect(find.text('请诊断以下选中文本'), findsNothing);
    });

    testWidgets('B3-3 pendingDiagnoseText 为 null → 不触发选段诊断', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 无选中文本注入 → 无选段诊断用户消息，仍为空状态
      expect(find.text('请诊断以下选中文本'), findsNothing);
      expect(find.text('有问题问教练'), findsOneWidget);
    });
  });

  // ── 批次74：长按删除消息 ──
  group('批次74 教练面板消息长按删除', () {
    testWidgets('B74-1 长按普通气泡 → 确认删除 → DB 删除 + 列表刷新', (tester) async {
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      await sessionRepo.addMessage(sid, 'user', '待删除的教练消息');

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      expect(find.text('待删除的教练消息'), findsOneWidget);

      // 长按气泡 → 确认弹窗
      await tester.longPress(find.text('待删除的教练消息'));
      await tester.pumpAndSettle();
      expect(find.text('删除消息'), findsOneWidget);

      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      // DB 已删除 + 列表回到空状态
      final messages = await sessionRepo.listMessages(sid);
      expect(messages, isEmpty);
      expect(find.text('待删除的教练消息'), findsNothing);
      expect(find.text('有问题问教练'), findsOneWidget);
    });

    testWidgets('B74-2 长按卡片消息 → 确认删除 → 卡片消失', (tester) async {
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      await sessionRepo.addMessage(
        sid,
        'system',
        jsonEncode({
          'syndromeCount': 1,
          'syndromes': [
            {
              'syndrome_id': 'S001',
              'name': '情绪标签化',
              'severity': 'L2',
              'evidence_count': 1,
            },
          ],
          'suggestedActions': ['先处理情绪标签化'],
          'confidence': 0.8,
        }),
        messageType: 'diagnosis_result',
      );

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 卡片已渲染
      expect(find.text('本次诊断'), findsOneWidget);

      // 长按卡片 → 确认删除
      await tester.longPress(find.text('本次诊断'));
      await tester.pumpAndSettle();
      expect(find.text('删除消息'), findsOneWidget);

      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      expect(find.text('本次诊断'), findsNothing);
      expect(find.text('有问题问教练'), findsOneWidget);
    });

    testWidgets('B74-3 长按 → 取消不删除', (tester) async {
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      await sessionRepo.addMessage(sid, 'user', '保留这条消息');

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      await tester.longPress(find.text('保留这条消息'));
      await tester.pumpAndSettle();
      expect(find.text('删除消息'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 消息仍在（DB 未删 + 列表保留）
      final messages = await sessionRepo.listMessages(sid);
      expect(messages, hasLength(1));
      expect(find.text('保留这条消息'), findsOneWidget);
    });
  });

  group('批次81：三卡回调接线', () {
    /// 三卡卡片较高，放大视口防面板消息区溢出（卡片按钮超出可点区）
    void enlargeViewport(WidgetTester tester) {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('phase_summary「继续训练」→ 重开练习任务', (tester) async {
      enlargeViewport(tester);
      // 预置一轮练习任务并跳过（_lastTask 保留），模拟「上一轮训练已结束」
      final practice = container.read(practiceStoreProvider.notifier);
      practice.startPractice(
        PracticeTask(
          syndromeId: 'P002',
          syndromeName: '视角跳跃症',
          taskDescription: '针对性写作练习',
          taskGoal: '对照标准完成练习',
        ),
      );
      practice.skipPractice();

      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      await sessionRepo.addMessage(
        sid,
        'assistant',
        jsonEncode({
          'result': 'partial',
          'resolvedSyndromeCount': 1,
          'trainingCount': 4,
          'trend': 'improving',
          'syndromeChanges': <Object>[],
        }),
        messageType: 'phase_summary',
      );

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      expect(find.text('继续训练'), findsOneWidget);
      await tester.tap(find.text('继续训练'));
      await tester.pump();

      // retryPractice 重开上次任务 → 练习任务卡出现
      expect(find.byType(PracticeTaskCard), findsOneWidget);
    });

    testWidgets('diagnosis_failed「继续对话」→ 聚焦输入栏', (tester) async {
      enlargeViewport(tester);
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      await sessionRepo.addMessage(
        sid,
        'assistant',
        jsonEncode({'failureCount': 1}),
        messageType: 'diagnosis_failed',
      );

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      await tester.tap(find.text('继续对话'));
      await tester.pump();

      final editable = tester.widget<EditableText>(find.byType(EditableText));
      expect(editable.focusNode.hasFocus, isTrue);
    });

    testWidgets('partial_agreement 提交反馈 → 用户消息进列表（杜绝静默清空）', (tester) async {
      enlargeViewport(tester);
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );
      await sessionRepo.addMessage(
        sid,
        'assistant',
        jsonEncode({
          'syndromeId': 'P002',
          'syndromeName': '视角跳跃症',
          'severity': 'L2',
        }),
        messageType: 'partial_agreement',
      );

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 卡片输入框输入反馈 → 提交
      await tester.enterText(
        find.descendant(
          of: find.byType(PartialAgreementCard),
          matching: find.byType(TextField),
        ),
        '我觉得问题不严重',
      );
      await tester.pump();
      await tester.tap(find.text('提交反馈'));
      await tester.pumpAndSettle();

      // 反馈作为用户消息真实进入消息列表（非静默清空）
      expect(find.textContaining('我对刚才的诊断结果有不同看法：我觉得问题不严重'), findsOneWidget);
    });
  });

  group('ADR-C81 章节会话懒创建', () {
    testWidgets('L1 打开面板（无已有会话）→ 不创建会话与引用', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 面板 UI 正常落入空态
      expect(find.text('有问题问教练'), findsOneWidget);
      // DB 零落库：无会话、无引用
      expect(await db.select(db.sessions).get(), isEmpty);
      expect(await db.select(db.sessionReferences).get(), isEmpty);
    });

    testWidgets('L2 打开后发送消息 → 此时才创建会话并关联章节', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();
      expect(await db.select(db.sessions).get(), isEmpty);

      await tester.enterText(find.byType(TextField), '测试消息');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      final sessions = await db.select(db.sessions).get();
      expect(sessions.length, 1);
      expect(sessions.single.chapterId, chapterId);
      expect(sessions.single.manuscriptId, msId);
      final refs = await db.select(db.sessionReferences).get();
      expect(refs.where((r) => r.sessionId == sessions.single.id), isNotEmpty);
    });

    testWidgets('L3 打开后整章诊断 → 此时才创建会话', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();
      expect(await db.select(db.sessions).get(), isEmpty);

      await tester.tap(find.text('诊断本章'));
      await tester.pumpAndSettle();

      final sessions = await db.select(db.sessions).get();
      expect(sessions.length, 1);
      expect(sessions.single.chapterId, chapterId);
    });

    testWidgets('L4 已有会话 → 面板复用，不新建', (tester) async {
      final sid = await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(msId, chapterId);

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      final sessions = await db.select(db.sessions).get();
      expect(sessions.length, 1);
      expect(sessions.single.id, sid);
    });

    testWidgets('ADR-C87 流式中：发送按钮变停止按钮，点击安全', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 进入流式 → 发送按钮变「停止生成」
      container
          .read(writingCoachStoreProvider(chapterId).notifier)
          .setStreaming(true);
      await tester.pump();
      expect(find.byIcon(Icons.stop), findsOneWidget);
      expect(find.byIcon(Icons.send), findsNothing);

      // 点击停止（_cancelToken 为空时安全 no-op，不崩）
      await tester.tap(find.byIcon(Icons.stop));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  // ── 写作教练面板失败重试接线（2026-09-20 三态债收敛） ──
  group('教练面板失败重试接线', () {
    testWidgets('#R1 用户消息 setError ⇒ 气泡渲染「发送失败，点击重试」（此前结构性缺失）', (tester) async {
      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();
      final store = container.read(
        writingCoachStoreProvider(chapterId).notifier,
      );
      store.addMessage(
        Message(
          id: 'u-fail-1',
          sessionId: chapterId,
          role: 'user',
          content: '这段写得怎么样',
          timestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          messageType: 'text',
          truncated: 0,
        ),
      );
      await tester.pump();
      // 未标记失败前不应出现重试入口
      expect(find.text('发送失败，点击重试'), findsNothing);

      // setError 把最后一条 user 消息加入 failedMessageIds
      store.setError('网络错误');
      await tester.pump();

      // 接线生效：WritingCoachMessageList 把 isFailed + onRetry 传给
      // MessageBubble（此前两者都没传 ⇒ 写作页遇 AI 报错无法原地重试）。
      // 「发送失败，点击重试」仅在 isFailed && onRetry != null 时渲染，
      // 故它的出现同时证明两个参数都已接上。
      expect(find.text('发送失败，点击重试'), findsOneWidget);
    });
  });

  // ── T-20261205-09：点「开始练习」后练习卡必须可见（AC1 可见出口 + AC2 双写一致） ──
  group('T-20261205-09 开始练习可见出口', () {
    testWidgets('点「开始练习」→ 练习卡落入视口 + adoptedAt 落库 + syndromeId 对齐', (
      tester,
    ) async {
      final sessionRepo = SessionRepository(db);
      final sid = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        chapterId,
      );

      // ① 灌入足够多的普通消息，使列表内容溢出视口（否则「不滚也可见」，用例不可能红）
      for (var i = 0; i < 28; i++) {
        await sessionRepo.addMessage(
          sid,
          i.isEven ? 'user' : 'assistant',
          '这是第 $i 条铺垫消息，用于把列表撑出视口，确保练习卡默认落在可见区之外。',
        );
      }

      // ② 先落库建议行（供 AC2 查 adoptedAt）；messageId 外键指向一条占位消息
      const targetSyndromeId = 'P001';
      final placeholderMessageId = await sessionRepo.addMessage(
        sid,
        'assistant',
        '诊断说明',
      );
      final suggestionId = await TeacherSuggestionRepository(db)
          .insertTeacherSuggestion(
            InsertTeacherSuggestionParams(
              sessionId: sid,
              messageId: placeholderMessageId,
              source: 'diagnosis',
              teachingDecision: 'guide',
              targetSyndromeId: targetSyndromeId,
              taskType: 'rewrite',
              taskDescription: '找出 3 处情绪标签化表达，改写成动作与感官细节。',
              difficulty: 'medium',
              evaluationCriteria: const ['避免直接使用情绪词'],
            ),
          );

      // ③ 建议卡消息（分派键 teacher_suggestion；payload 携带行 UUID，可被 fromJson 解析）
      final payloadJson = jsonEncode({
        'suggestionId': suggestionId,
        'teachingDecision': 'guide',
        'naturalLanguage': '情绪标签化让读者出戏，试着改成动作与细节。',
        'taskType': 'rewrite',
        'taskDescription': '找出 3 处情绪标签化表达，改写成动作与感官细节。',
        'difficulty': 'medium',
        'evaluationCriteria': ['避免直接使用情绪词'],
        'targetSyndromeId': targetSyndromeId,
        'targetSyndromeName': '情绪标签化',
        'source': 'diagnosis',
      });
      await sessionRepo.addMessage(
        sid,
        'assistant',
        payloadJson,
        messageType: 'teacher_suggestion',
      );

      await tester.pumpWidget(buildPanel());
      await tester.pumpAndSettle();

      // 先把建议卡滚到可见区，再点「开始练习」
      await tester.scrollUntilVisible(
        find.text('开始练习'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      await tester.tap(find.text('开始练习'));
      await tester.pump();
      await tester.pump();

      // AC1-a：练习卡进入 widget 树
      expect(find.byType(PracticeTaskCard), findsOneWidget);

      // AC1-b：练习卡主体落入列表视口（可见），而非仅存在于树中却卡在视口之外。
      // 纯矩形相交会把「底边探入几像素窄边」误判为可见，故用卡片中心是否
      // 落在列表视口内判定。屏幕尺寸 physicalSize/dpr 仅作记录。
      final viewSize = tester.view.physicalSize / tester.view.devicePixelRatio;
      final listRect = tester.getRect(find.byType(ListView).first);
      final cardRect = tester.getRect(find.byType(PracticeTaskCard));
      expect(
        listRect.contains(cardRect.center),
        isTrue,
        reason:
            '练习卡中心应落入列表视口；在外即卡在视口之外（点了没反应）。'
            'screen=$viewSize list=$listRect card=$cardRect',
      );

      // AC2-a：建议行 adoptedAt 已写（双写一致的仓储侧）
      final rows = await db.select(db.teacherSuggestions).get();
      expect(rows, hasLength(1));
      expect(rows.first.adoptedAt, isNotNull);
      expect(rows.first.status, 'resolved');

      // AC2-b：活动练习任务的 syndromeId 与 payload.targetSyndromeId 对得上
      // （PracticeTask 无 id 字段；卡面「任务 id 可查」落实为 syndromeId 对齐）
      final practiceState = container.read(practiceStoreProvider);
      expect(practiceState.activePracticeTask, isNotNull);
      expect(practiceState.activePracticeTask!.syndromeId, targetSyndromeId);
    });
  });
}
