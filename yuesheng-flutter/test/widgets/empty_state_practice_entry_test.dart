// ─────────────────────────────────────────────────────────────
// empty_state_practice_entry_test — 欢迎态「自主练习」入口守卫（N4 / N5）
//
// 缺陷（T-20261202-06 §二.2 缺陷 2）：欢迎态恒传闭包 ⇒ `chat_welcome.dart`
// 的 `onSelfPractice != null` **恒真**，按钮在「无活跃问题」的新会话里照常可点；
// 而本页只在「无历史消息」时渲染 ⇒ 此时 activeProblems 必为空 ⇒
// `syndromeId == null` ⇒ 提交训练后 TH/TR/埋点全不写，但回调照常触发
// （用户看到结果、系统零记录）。
//
// 本文件直测**调用方** `ChatMessageSection`（改的正是调用方，不是 ChatWelcome）
// ⇒ N4 空候选不渲染按钮 / N5 非空候选渲染且点得进弹层（成对，防「直接删按钮」）。
//
// harness 照抄 `test/widgets/chat_session_controller_test.dart` 的
// `_HostState implements ChatPageHost` 最小集，不新造模式：三个控制器只需要
// 一个能提供 ref / context 的宿主，本用例不触达它们的任何动作。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/config/app_palette.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/features/chat/chat_input.dart';
import 'package:writingcoach/features/chat/chat_messages_controller.dart';
import 'package:writingcoach/features/chat/chat_page_host.dart';
import 'package:writingcoach/features/chat/chat_page_sections.dart';
import 'package:writingcoach/features/chat/chat_reference_controller.dart';
import 'package:writingcoach/features/chat/chat_session_controller.dart';
import 'package:writingcoach/features/chat/chat_teaching_controller.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/chat_store.dart';
import 'package:writingcoach/providers/evaluation_providers.dart';
import 'package:writingcoach/providers/practice_providers.dart';
import 'package:writingcoach/services/attitude_advisor.dart';
import 'package:writingcoach/theme/app_theme.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 最小宿主：`ChatPageHost` 是显式接口 ⇒ 三个控制器只需要 ref / context +
/// 只读状态；本用例不触达任何动作，故写入侧均为空实现（不引入第二套状态）。
class _FakeHost implements ChatPageHost {
  _FakeHost({
    required this.ref,
    required this.context,
    this.problems = const [],
  });

  @override
  final WidgetRef ref;

  @override
  final BuildContext context;

  final List<ActiveProblemView> problems;
  final GlobalKey<ChatInputState> _chatInputKey = GlobalKey<ChatInputState>();

  @override
  bool get mounted => true;

  @override
  String get inputText => '';

  @override
  AttitudeLevel get attitude => AttitudeLevel.gentle;

  @override
  bool get isAttitudeLocked => false;

  @override
  String? get activePersonaName => null;

  @override
  TeachingMode get teachingMode => TeachingMode.socratic;

  @override
  TeachingPhase get phase => TeachingPhase.p0Engage;

  @override
  String? get primaryRefTitle => null;

  @override
  AttitudeSuggestion? get attitudeSuggestion => null;

  @override
  int? get lastSuggestionTime => null;

  @override
  List<ActiveProblemView> get activeProblems => problems;

  @override
  List<SessionWithPhase> get sessions => const [];

  @override
  GlobalKey<ChatInputState> get chatInputKey => _chatInputKey;

  @override
  void setInputText(String value) {}

  @override
  void setAttitude(AttitudeLevel value) {}

  @override
  void applyAttitudeState(
    AttitudeLevel attitude,
    TeachingPhase phase, {
    String? activePersonaName,
    bool isAttitudeLocked = false,
  }) {}

  @override
  void setAttitudeLocked(bool value) {}

  @override
  void setPrimaryRefTitle(String? value) {}

  @override
  void setAttitudeSuggestion(
    AttitudeSuggestion? suggestion, {
    int? lastSuggestionTime,
  }) {}

  @override
  void setActiveProblems(List<ActiveProblemView> value) {}

  @override
  void setSessions(List<SessionWithPhase> value) {}

  @override
  void clearComposerState() {}

  @override
  void cancelActiveGeneration() {}

  @override
  void scheduleAttitudeCheck() {}
}

/// 组装被改的调用方 `ChatMessageSection`（真实控制器 + 最小宿主）。
class _SectionHarness extends ConsumerWidget {
  const _SectionHarness({required this.problems});

  final List<ActiveProblemView> problems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final host = _FakeHost(ref: ref, context: context, problems: problems);
    final teaching = ChatTeachingController(host);
    final session = ChatSessionController(host);
    return ChatMessageSection(
      chatState: const ChatState(),
      practiceState: const PracticeState(),
      evaluationState: const EvaluationReportsState(),
      factBatches: const {},
      teaching: teaching,
      reference: ChatReferenceController(host, session),
      messages: ChatMessagesController(host, teaching),
      activeProblems: problems,
    );
  }
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => db.close());

  Future<void> pumpSection(
    WidgetTester tester,
    List<ActiveProblemView> problems,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          // 用生产主题构建（buildTheme 注册 AppPalette / AppTypography 扩展），
          // 避免裸 MaterialApp 触发 palette 回退告警刷屏
          theme: buildTheme(AppPalette.light, Brightness.light),
          home: Scaffold(body: _SectionHarness(problems: problems)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('★N4 空候选 ⇒ 欢迎态不渲染「自主练习」按钮', (tester) async {
    await pumpSection(tester, const []);

    // 防空绿守卫：欢迎态本身必须渲染出来了，否则 findsNothing 只是「整棵树没建」
    expect(
      find.text('你好，我是月笙'),
      findsOneWidget,
      reason: '前置：空态确实渲染成欢迎态（不是没建树）',
    );
    expect(find.text('去书架写一写'), findsOneWidget, reason: '前置：另一入口仍在');
    expect(
      find.text('自主练习'),
      findsNothing,
      reason: '空候选时不给回调 ⇒ chat_welcome 的 `!= null` 不成立 ⇒ 不渲染按钮',
    );
  });

  testWidgets('N5 成对 · 非空候选 ⇒ 按钮渲染且点得进弹层', (tester) async {
    await pumpSection(tester, [
      ActiveProblemView(
        syndromeId: 'P001',
        syndromeName: '情绪标签化',
        severity: 'medium',
        confirmationStatus: 'confirmed',
      ),
    ]);

    expect(find.text('自主练习'), findsOneWidget, reason: '有候选 ⇒ 入口必须还在');

    await tester.tap(find.text('自主练习'));
    await tester.pumpAndSettle();

    expect(
      find.text('练习类型'),
      findsOneWidget,
      reason: '弹层独有文案 ⇒ 证明真的打开了自选练习弹层（不是只有按钮）',
    );
  });
}
