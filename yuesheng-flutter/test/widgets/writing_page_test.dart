// ─────────────────────────────────────────────────────────────
// WritingPage widget 测试 — 写作页 4 层结构
//
// 覆盖路径：
//   #1 加载章节 → AppBar 显示章节标题 + 字数
//   #2 编辑器显示章节内容
//   #3 编辑器背景色为 #F5F1E8（米纸底）
//   #4 ⋮ 按钮 → 点击 → 菜单 sheet 出现
//   #5 FAB 存在（图标 chat_bubble_outline）
//   #6 输入文本 → 字数更新
//   #7 返回按钮 → 触发 onBack
//   #8 章节不存在 → 显示错误
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/edit_diff_event_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/data/repositories/volume_repository.dart';
import 'package:writingcoach/config/app_theme.dart';
import 'package:writingcoach/config/editor_background_presets.dart';
import 'package:writingcoach/theme/app_theme.dart'
    show buildAppTheme, buildDarkTheme;
import 'package:writingcoach/providers/app_providers.dart';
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
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/features/writing/chapter_tree_drawer.dart';
import 'package:writingcoach/features/writing/outline_drawer.dart';
import 'package:writingcoach/widgets/outline_content_view.dart';
import 'package:writingcoach/widgets/punctuation_bar.dart';
import 'package:writingcoach/features/writing/recycle_bin_sheet.dart';
import 'package:writingcoach/features/writing/search_replace_sheet.dart';
import 'package:writingcoach/features/writing/version_time_machine_sheet.dart';
import 'package:writingcoach/features/writing/writing_coach_panel.dart';
import 'package:writingcoach/features/growth/writing_curve_chart.dart';
import 'package:writingcoach/features/writing/writing_page.dart';
import 'package:writingcoach/features/writing/writing_page_breadcrumb.dart';
import 'package:writingcoach/features/writing/focus_aware_editing_controller.dart';
import 'package:writingcoach/features/writing/writing_page_host.dart';

import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;

import '../helpers/seed_api_configured.dart';

/// 测试用 Fake LLM：预设 streamChat / chatCompletion 响应
/// （复用 writing_coach_panel_test 模式；批次83 择选弹层走非流式 chatCompletion）
class FakeLlmClient extends LlmClient {
  final String fullResponse;
  final Exception? error;

  /// 非流式响应队列（择选生成按调用次数依次取，取尽后复用最后一条）
  final List<String> chatResponses;
  int _chatCallCount = 0;

  FakeLlmClient(this.fullResponse, {this.error, List<String>? chatResponses})
    : chatResponses = chatResponses ?? const [];

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    if (error != null) throw error!;
    if (chatResponses.isEmpty) {
      return ChatCompletionResult(content: fullResponse, finishReason: 'stop');
    }
    final index = _chatCallCount < chatResponses.length
        ? _chatCallCount
        : chatResponses.length - 1;
    _chatCallCount++;
    return ChatCompletionResult(
      content: chatResponses[index],
      finishReason: 'stop',
    );
  }

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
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
}

/// 批次60：保存失败模拟 store（saveNow 恒失败，用于验证失败提示 UI）
class _FailingSaveStore extends WritingStore {
  _FailingSaveStore(AppDatabase db, String chapterId) : super(db, chapterId);

  @override
  Future<void> saveNow() async {
    // 与真实 saveNow 失败语义一致：标记 saveError，不切换整页错误视图
    state = state.copyWith(isSaving: false, saveError: '模拟保存失败');
  }
}

/// 正文编辑器（key `chapterContentField`）的 **TextField** finder。
///
/// ★ ADR-0002 分块模式（`kBlockEditorEnabled = true` @ `block_readonly_view.dart:24`）下，
///   该 key 挂在**首块的 `KeyedSubtree` 包装**上（`block_editable_view.dart:419-423`），
///   其内才是真正的 `TextField`；回退模式（flag = false，**0.6.2 当前态**）下 key 直接挂在
///   `TextField` 上（`writing_editor_view.dart:284-285`）。
/// ⇒ 两种形态对 `find.byKey` 都「找得到」，但 `tester.widget<TextField>(…)` 是**精确类型强转**
///   ⇒ flag 一翻就批量 `_TypeError`。
///   实证：提交 `7d245a75` 翻了 flag 且自述「同步测试契约」，实际只同步了
///   `block_readonly_view_test.dart`，漏了本文件 ⇒ 收尾门禁门禁 2 54 例红。
///
/// `matchRoot: true` 使本 finder **同时覆盖两种形态** ⇒ flag 再翻转时本文件不必再改。
/// ★ 纪律：本 helper 是「兼容层」，不是「绕过断言」—— 断言强度不降，仅解析控件的路径变一行。
Finder editorTextFieldWidget() => find.descendant(
  of: find.byKey(const Key('chapterContentField')),
  matching: find.byType(TextField),
  matchRoot: true,
);

/// 宿主正文控制器（**整篇真源**）—— 分块模式下「块 controller」只是某一个块。
///
/// ★ ADR-0002 分块模式（`kBlockEditorEnabled = true`，见 [block_readonly_view.dart:24]；
///   0.6.2 已回退 false，本段描述的是 flag 开时的历史形态，兼容层仍需覆盖）下，
///   [editorTextFieldWidget] 匹配到的 TextField 挂在**首块**的 `KeyedSubtree` 上
///   （`block_editable_view.dart:419-423`），其 controller：
///   · 文本只含**该块**，**不含块间 `\n`**（换行只存在于 `_emitValue` 的拼接串里，
///     `block_editable_view.dart:274-278`，`i > 0` 补一个 `\n`）；
///   · 选区是**块内局部偏移**。
///   而生产侧一切程序化动作（查找替换定位 / 全书搜索定位 / 一键排版 / 点标点插入 /
///   undo-redo）写的都是**宿主** `editorController`（`writing_page_host.dart:53`，
///   实现 `writing_page.dart:218`），块与宿主之间的同步**只有单向镜像**
///   `writing_editor_view.dart:339 onValue: (v) => contentController.value = v`。
/// ⇒ 断言「整篇文本 / 整篇绝对选区」**必须读宿主 controller**；读块 controller 会得到
///   两类假失败：期望 `'第一段。\n'` 实得 `'第一段。'`（缺尾随换行）、
///   期望整篇跨度 `[4,6)` 实得 `TextSelection.invalid`。
///   实证：`7d245a75` 翻了 flag 且自述「同步测试契约」，实际只同步了
///   `block_readonly_view_test.dart`，漏了本文件 ⇒ 收尾门禁门禁 2 批量红。
///
/// ★ 取值通路：`_WritingPageState implements WritingPageHost`（`writing_page.dart:57-59`）
///   ⇒ 先取 WritingPage 的 State、再收窄成 `WritingPageHost` 拿公开 getter，
///   **无需改动生产暴露面**（0 生产改动）。
///   ⚠ 踩过的坑：`tester.state<T>` 的类型参数受 `T extends State<StatefulWidget>` 约束，
///     `WritingPageHost` 是**接口**不是 State 子类 ⇒ 不能直接写成
///     `tester.state<WritingPageHost>(...)`（dart analyze 报
///     `type_argument_not_matching_bounds`）。故先取 `State<WritingPage>` 再 `as`。
///
/// ★ 纪律：本 helper 与 [editorTextFieldWidget] 同性质，是「兼容层」不是「绕过断言」——
///   断言强度不降，口径由「块局部」升级为「整篇真源」。
FocusAwareEditingController hostEditorController(WidgetTester tester) =>
    (tester.state<State<WritingPage>>(find.byType(WritingPage))
            as WritingPageHost)
        .editorController;

/// 把视口设成**真机竖屏窄宽**，供「选择菜单项可见 / 可点」类断言使用。
///
/// ★ 这条 helper 修的是**假绿**（T-20261202-01 现象 D）：
///   `AdaptiveTextSelectionToolbar` 在**屏幕宽度不足**时把**尾部**的菜单项折进
///   `⋮`，而折进去的项**不进 widget 树**（要再点一次 `⋮` 才会渲染）。
///   默认测试画布是 800×600 —— 菜单项全都放得下 ⇒「引用诊断 / 存入设定库 可见」
///   在旧实现（`...systemItems` 平铺在前、自定义项排尾）下**恒绿**，
///   而真机竖屏上这两个自定义项被整体折进 `⋮`：断言守的是一个真机上不成立的事实。
///   ⇒ 断言「菜单项可见 / 可点」的用例必须在窄视口下跑，否则等于没测。
///
/// 沿用本文件 `#95-2 窄屏(<600dp)`（:4019-4022）的既有写法，一字不改地
/// 复用同一组 API：`tester.view.physicalSize` + `devicePixelRatio` +
/// `addTearDown(tester.view.reset)`（复位放在 tearDown，窄视口不会泄漏给后续用例）。
///
/// [logicalWidth] 默认 **320**（本仓最小真机竖屏宽，最严档）。实测：把实现回退成
/// 「`...systemItems` 平铺 + 自定义项排尾」后，**320 / 360 / 393 三档都会红**
/// （`Found 0 widgets with text "引用诊断"`），而**同一缺陷在默认 800×600 下 155 例全绿**
/// ⇒ 宽度是这条断言的唯一鉴别变量；取最窄档是因为 D 的书面要求是
/// 「引用诊断在**任何宽度**下都首位」，只测一档时应测最不宽容的那档。
///
/// ★ [logicalHeight] 必须留 **600**（= 测试默认画布高度），**只改宽度**。
///   实测教训：首版把高度一起放到 800，`长文本下长按` 立刻红，但那是**假红** ——
///   高度变化把首块 `chapterContentField` 的中心推到 (160, 778)，落到了视口外，
///   长按命中测试失败（日志 `derived an Offset … that would not hit test` /
///   `is outside the bounds of the root of the render tree`），菜单根本没弹出。
///   窄宽才是被测变量，高度必须与默认一致，否则一次改动带进两个变量。
void useSelectionMenuNarrowViewport(
  WidgetTester tester, {
  double logicalWidth = 320,
  double logicalHeight = 600,
}) {
  const devicePixelRatio = 3.0;
  tester.view.physicalSize = Size(
    logicalWidth * devicePixelRatio,
    logicalHeight * devicePixelRatio,
  );
  tester.view.devicePixelRatio = devicePixelRatio;
  addTearDown(tester.view.reset);
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late String chapterId;
  late String manuscriptId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // T-20261204-15（舰长 2026-12-04 裁「甲案 + 删」）：引导改为**每次**触发，
    // `api_config_hint_seen` 不再是闸门；诊断入口另加了「无 key 且无通道 ⇒ 阻断」守卫。
    // 本文件测的是写作页/编辑器行为，与引导无关 ⇒ 预置一份**可用配置**
    // （secure storage 替身 + 真实账号行；见 test/helpers/seed_api_configured.dart）。
    await seedApiConfigured(db);
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    // 预置：创建稿件 + 章节
    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    manuscriptId = await msRepo.createManuscript(title: '测试作品');
    chapterId = await chRepo.createChapter(
      manuscriptId,
      title: '第一章：启程',
      content: '这是一个大雪纷飞的夜晚。',
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Widget buildWritingPage({
    String? id,
    VoidCallback? onBack,
    String? msId,
    int? initialCursorOffset,
    void Function(String chapterId, String title)? onJumpToChapter,
    ThemeData? theme,
  }) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme,
        home: WritingPage(
          chapterId: id ?? chapterId,
          manuscriptId: msId,
          initialCursorOffset: initialCursorOffset,
          onBack: onBack,
          onJumpToChapter: onJumpToChapter,
        ),
      ),
    );
  }

  /// 批次82-④：以指定容器泵写作页（批次83 各组合用）
  Future<void> pumpWithContainer(
    WidgetTester tester,
    ProviderContainer c, {
    required String id,
    String? msId,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: WritingPage(chapterId: id, manuscriptId: msId),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// P1 重裁（T-20261126-04 · R-027 批号「2026-11-26 四项全批 A」）：
  /// 菜单由单列 14 项改为 **三 tab**，菜单项按归属落在不同 tab。
  ///
  /// 本表是**唯一归属真源**，与 `writing_menu_sheet.dart` 头注释一致；
  /// 改分组时两处必须同步（否则本文件里跨 tab 的点击会 not found）。
  /// tab 标签复用原组头字面，故 `写作工具` / `教学` / `设置` 同时是 tab 名。
  ///
  /// 2026-11-28 戊方案（DECISIONS §4-611）：角色 + 大纲 自「写作工具」移入「教学」，
  /// 快捷短语 自「教学」移回「写作工具」，分布由 `6/5/2` 变为 `5/6/2`。
  const menuTabOf = <String, String>{
    // ── 写作工具（默认 tab）──
    '章节列表': '写作工具',
    '全文搜索': '写作工具',
    '查找替换': '写作工具',
    '快捷短语': '写作工具',
    '回收板': '写作工具',
    // ── 教学 ──
    '当前文风': '教学',
    '写作统计': '教学',
    '打开教练面板': '教学',
    '世界观': '教学',
    '角色': '教学',
    '大纲': '教学',
    // ── 设置 ──
    '排版设置': '设置',
    '版本时光机': '设置',
    // 取消跨 tab 恒在
    '取消': '写作工具',
  };

  /// 批次88-2：打开菜单（若已开则复用）→ 切到该项所属 tab → 滚动到可见后点击。
  ///
  /// P1 重裁新增「切 tab」一步：`menuTabOf` 查不到时**不切**（保持默认 tab 的
  /// 原行为），这样非菜单项的调用不受影响。
  Future<void> tapMenuScrolled(WidgetTester tester, String label) async {
    if (find.byType(BottomSheet).evaluate().isEmpty) {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
    }
    final tab = menuTabOf[label];
    if (tab != null && tab != '写作工具') {
      // `.first` 是因为该项自身与 tab 标签可能同名（如「教学」组内的项不含同名，但仍防重）
      await tester.tap(find.text(tab).first);
      await tester.pumpAndSettle();
    }
    final target = find.text(label);
    await tester.scrollUntilVisible(
      target,
      80,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// 批次87-4：菜单底部项「版本时光机」在滚动区外 → 滚动后点击
  Future<void> openTimeMachineMenu(WidgetTester tester) async {
    await tapMenuScrolled(tester, '版本时光机');
  }

  group('WritingPage', () {
    testWidgets('#1 加载章节 → AppBar 显示章节标题 + 字数', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 批次95-4：AppBar 面包屑（未分卷仅章名）+ 标题大区块 → 共 2 处
      expect(find.text('第一章：启程'), findsNWidgets(2));
      // 内容 "这是一个大雪纷飞的夜晚。" = 12 字符（含句号）
      expect(find.text('12字'), findsOneWidget);
    });

    testWidgets('#2 编辑器显示章节内容', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 批次90：页面有标题+正文两个 TextField → 正文用 key
      final textField = tester.widget<TextField>(editorTextFieldWidget());
      expect(textField.controller?.text, '这是一个大雪纷飞的夜晚。');
    });

    testWidgets('#3 编辑器背景色为 #F5F1E8（米纸底）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final colored = find.byWidgetPredicate(
        (w) => w is Container && w.color == const Color(0xFFF5F1E8),
      );
      expect(colored, findsOneWidget);
    });

    testWidgets('#4 ⋮ 按钮 → 点击 → 菜单 sheet 出现', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();

      // E3：占位项已移除；「打开教练面板」（批次79 B 由「诊断本章」改名）
      // P1 重裁后它属「教学」tab ⇒ 默认 tab 里不在，需先切 tab
      await tester.tap(find.text('教学').first);
      await tester.pumpAndSettle();
      expect(find.text('打开教练面板'), findsOneWidget);
    });

    testWidgets('#5 FAB 存在（图标 chat_bubble_outline）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.byIcon(Icons.chat_bubble_outline), findsOneWidget);
    });

    testWidgets('#6 输入文本 → 字数更新', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 初始字数 12字
      expect(find.text('12字'), findsOneWidget);

      // 输入 "测试" 替换内容
      await tester.enterText(editorTextFieldWidget(), '测试');
      await tester.pump();

      // 字数应为 2字
      expect(find.text('2字'), findsOneWidget);
    });

    testWidgets('#7 返回按钮 → 触发 onBack', (tester) async {
      bool backCalled = false;
      await tester.pumpWidget(
        buildWritingPage(onBack: () => backCalled = true),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(backCalled, isTrue);
    });

    testWidgets('#8 章节不存在 → 显示错误', (tester) async {
      await tester.pumpWidget(buildWritingPage(id: 'nonexistent'));
      await tester.pumpAndSettle();

      expect(find.textContaining('章节不存在'), findsOneWidget);
    });

    testWidgets('#A1 切后台（lifecycle paused）→ 立即 flush 未落库输入，不等 300ms debounce', (
      tester,
    ) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 输入正文 → onContentChanged 调度 300ms 合并保存定时器（pending）
      await tester.enterText(editorTextFieldWidget(), '切后台前刚敲的字');
      await tester.pump(); // 触发 onChanged；刻意不等待 300ms

      // 前置：debounce 窗口内 DB 仍是旧内容
      final chRepo = ChapterRepository(db);
      expect(
        (await chRepo.getChapter(chapterId))!.content,
        isNot(contains('切后台前刚敲的字')),
      );

      // 模拟 App 切后台（paused）→ 应立即 flush，不等 timer/下一帧
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.paused,
      );
      await tester.pump(const Duration(milliseconds: 100)); // 让 saveNow 写库完成

      // flush 已把未落库输入落库
      final ch = await chRepo.getChapter(chapterId);
      expect(ch!.content, '切后台前刚敲的字');
    });

    // ── B3: 划词诊断（选中 → 浮动菜单 → 校验 → 注入面板） ──

    testWidgets('#9 B3 长按正文 → 系统选择菜单「引用诊断」出现', (tester) async {
      // 2026-11-22：旧「选中即弹 overlay」已改为系统 contextMenuBuilder 统一菜单。
      // 长按正文 → Flutter 系统 toolbar 弹出（含复制/粘贴/引用诊断）。
      // 2026-12-02：本用例断言「菜单项可见」⇒ 必须在真机竖屏窄宽下跑（见 [useSelectionMenuNarrowViewport]）。
      useSelectionMenuNarrowViewport(tester);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(const Key('chapterContentField')));
      await tester.pumpAndSettle();

      expect(find.text('引用诊断'), findsOneWidget);
      expect(find.text('存入设定库'), findsOneWidget);
    });

    testWidgets('#10 B3 长按弹出系统菜单 → 点空白关闭', (tester) async {
      // 2026-11-22：系统 toolbar 由长按触发、点外部关闭（框架行为）。
      // 2026-12-02：以「引用诊断」为「菜单已弹出」的哨兵 ⇒ 窄视口（见 [useSelectionMenuNarrowViewport]）。
      useSelectionMenuNarrowViewport(tester);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(const Key('chapterContentField')));
      await tester.pumpAndSettle();
      expect(find.text('引用诊断'), findsOneWidget);

      // 点击页面空白（AppBar 区域）→ 菜单关闭
      await tester.tap(find.byType(AppBar), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('引用诊断'), findsNothing);
    });

    // ── §6.2 甲方案跨段判据（2026-12-02）：单字段绿 / 分块红 ──
    // 报批稿 2026-12-02-报批稿-甲方案回退单流编辑区.md §6.2 指定落点。
    // 机制：宿主 selectedText = editorController.text[selection.start:end]。
    //   · flag=false：可见字段=宿主单字段，text 含 `\n`，跨段选区 ⇒ selectedText 含换行（绿）；
    //   · flag=true ：可见字段=首块 controller，text 只含该块不含 `\n`，镜像回宿主后
    //     selectedText 取不到段间换行（必红）——证明判据真在守「跨段」这件事。
    testWidgets('§6.2 单字段选区可跨段（flag=false 绿 / flag=true 红）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 注入含换行的两段文本到宿主整篇真源
      const twoPara = '第一段一二三四五六\n第二段七八九十甲乙';
      hostEditorController(tester).text = twoPara;
      await tester.pump();

      // 通过「用户实际操作的可见字段」设跨段选区（0→12，跨越 offset 8 的 \n）
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byKey(const Key('chapterContentField')),
          matching: find.byType(EditableText),
        ),
      );
      editable.updateEditingValue(
        TextEditingValue(
          text: editable.textEditingValue.text,
          selection: const TextSelection(baseOffset: 0, extentOffset: 12),
        ),
      );
      await tester.pump();

      final host =
          tester.state<State<WritingPage>>(find.byType(WritingPage))
              as WritingPageHost;
      expect(
        host.selectedText,
        contains('\n'),
        reason:
            '单字段(flag=false)下选区应跨越段间换行；若分块(flag=true)被首块拦断，'
            'selectedText 不含 \\n ⇒ 判据在 flag=true 必红',
      );
    });

    testWidgets('#11 B3 选中 <20 字 → 点「引用诊断」→ SnackBar 拦截', (tester) async {
      // 2026-11-22：菜单改为系统 toolbar，长按照文本（默认章节 12 字 <20）→ 点引用诊断。
      // 2026-12-02：本用例**点**菜单项 ⇒ 必须在真机竖屏窄宽下跑：默认 800×600 画布上
      // 该项恒可见可点，而真机上它可能已折进 ⋮（见 [useSelectionMenuNarrowViewport]）。
      useSelectionMenuNarrowViewport(tester);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(const Key('chapterContentField')));
      await tester.pumpAndSettle();
      // 长按会把选区重置为选词；显式设 5 字选区（<20）确保宿主 selectedText 同步。
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byKey(const Key('chapterContentField')),
          matching: find.byType(EditableText),
        ),
      );
      editable.updateEditingValue(
        TextEditingValue(
          text: editable.textEditingValue.text,
          selection: const TextSelection(baseOffset: 0, extentOffset: 5),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('引用诊断'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('请至少选择 20 字以上的文本进行诊断'), findsOneWidget);
    });

    // ── 批次 24 B7: 撤销/重做（批次96-10 起：标点栏常驻唯一入口，AppBar 已去除） ──

    testWidgets('#12 B7 AppBar 无撤销/重做；标点栏撤销/重做常驻可点', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 批次96-10：AppBar 不再有撤销/重做（入口收敛，标点栏兜底）
      expect(
        find.widgetWithIcon(IconButton, Icons.undo),
        findsNothing,
        reason: 'AppBar 撤销入口已移除',
      );
      expect(
        find.widgetWithIcon(IconButton, Icons.redo),
        findsNothing,
        reason: 'AppBar 重做入口已移除',
      );
      // 标点栏最前两位常驻撤销/重做（不随 visibleIds 配置隐藏）
      final bar = find.byType(PunctuationBar);
      expect(
        find.descendant(of: bar, matching: find.byIcon(Icons.undo)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.byIcon(Icons.redo)),
        findsOneWidget,
      );
    });

    testWidgets('#13 B7 编辑后撤销可用 → 点击标点栏撤销回退内容', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 输入新内容（触发 updateContent + 历史 debounce）
      await tester.enterText(editorTextFieldWidget(), '新编辑的内容');
      await tester.pump();

      // 等待历史 debounce（1.5s，批次91-2 撤销栈独立）→ canUndo=true
      await tester.pump(const Duration(milliseconds: 1600));

      // 点击撤销（批次96-10：标点栏常驻撤销为唯一入口，限定在 PunctuationBar 内）
      final undoIcon = find.descendant(
        of: find.byType(PunctuationBar),
        matching: find.byIcon(Icons.undo),
      );
      expect(undoIcon, findsOneWidget);
      await tester.tap(undoIcon);
      await tester.pump();

      final textField = tester.widget<TextField>(editorTextFieldWidget());
      expect(textField.controller?.text, '这是一个大雪纷飞的夜晚。');
    });

    // ── 批次 36: 章节标题栏（AppBar 内可编辑，输入即保存） ──

    testWidgets('#14 批次36 正文上方存在可编辑标题输入框（初始为章节标题）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 批次88-1：标题移出 AppBar，改为正文上方独立标题行（Key('chapterTitleField')）
      // 批次90：升级为独立大区块（28sp w800）
      final titleField = tester.widget<TextField>(
        find.byKey(const Key('chapterTitleField')),
      );
      expect(titleField.controller?.text, '第一章：启程');
      // 标题独立大块（字号 28、加粗）
      expect(titleField.style?.fontSize, 28);
      expect(titleField.style?.fontWeight, FontWeight.w800);
      // 输入框可编辑（非只读）
      expect(titleField.readOnly, isFalse);
    });

    testWidgets('#15 批次36 修改标题 → 即时保存落库（对齐 RN handleTitleChange）', (
      tester,
    ) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final titleFinder = find.byKey(const Key('chapterTitleField'));
      await tester.enterText(titleFinder, '第一章：新的征程');
      // 等待异步 DB 保存完成
      await tester.pumpAndSettle();

      // 1) state 同步：标题输入框显示新值
      expect(
        tester.widget<TextField>(titleFinder).controller?.text,
        '第一章：新的征程',
      );
      // 2) DB 落库
      final repo = ChapterRepository(db);
      final chapter = await repo.getChapter(chapterId);
      expect(chapter?.title, '第一章：新的征程');
    });

    // ── 批次 60: 保存状态可见 + 失败反馈 ──

    testWidgets('#16 批次60 编辑保存成功 → 底部出现「已保存」指示', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 从未保存 → 无状态条
      expect(find.textContaining('已保存'), findsNothing);

      // 输入内容 → 300ms 合并保存（批次91-1）→ 显示「已保存 HH:MM」
      await tester.enterText(editorTextFieldWidget(), '新的内容');
      // 推进保存 debounce（pumpAndSettle 不推进 Timer，需显式 pump 到期）
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.textContaining('已保存'), findsOneWidget);
    });

    testWidgets('#17 批次60 保存失败 → 状态条「保存失败」+ SnackBar 提示', (tester) async {
      final failingContainer = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          writingStoreProvider(
            chapterId,
          ).overrideWith((ref) => _FailingSaveStore(db, chapterId)),
        ],
      );
      addTearDown(failingContainer.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: failingContainer,
          child: MaterialApp(home: WritingPage(chapterId: chapterId)),
        ),
      );
      await tester.pumpAndSettle();

      // 输入触发保存（300ms 合并 debounce，批次91-1）→ store 失败 → 状态条 + SnackBar 提示
      await tester.enterText(editorTextFieldWidget(), '触发保存失败');
      // 推进保存 debounce（pumpAndSettle 不推进 Timer，需显式 pump 到期）
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('保存失败，请稍后重试'), findsOneWidget);
      expect(find.text('刚才的内容没能保存成功，请稍后重试'), findsOneWidget);

      // 推进 B7 历史提交 debounce（1.5s，批次91-2）与 SnackBar 自动关闭，避免结束 pending timer
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
    });

    testWidgets('#18 批次79 A 划词诊断 → 关面板重开 → 不重复诊断旧选段', (tester) async {
      // 2026-12-02：本用例点击菜单项「引用诊断」⇒ 窄视口（见 [useSelectionMenuNarrowViewport]）。
      useSelectionMenuNarrowViewport(tester);
      // 预置 ≥20 字章节（setUp 默认章节仅 12 字，划词诊断校验下限 20 字）
      final msRepo = ManuscriptRepository(db);
      final chRepo = ChapterRepository(db);
      final msId = await msRepo.createManuscript(title: '长文测试');
      final longChapterId = await chRepo.createChapter(
        msId,
        title: '长章',
        content:
            '这是一个大雪纷飞的夜晚，北风呼啸着穿过空旷的原野，远处的山峦在暮色中显得格外孤寂。一位旅人独自走在雪地里，身后留下一串深深浅浅的脚印。',
      );

      // 注入 fake LLM，避免真实网络调用
      final container2 = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          chatServiceProvider.overrideWith((ref) {
            return ChatService(
              sessionRepo: SessionRepository(db),
              stateRepo: TeachingStateRepository(db),
              diagnosisRepo: DiagnosisRepository(db),
              referenceRepo: ReferenceRepository(db),
              llmClient: FakeLlmClient('诊断完成。本章结构清晰。'),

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
                llmClient: FakeLlmClient('诊断完成。本章结构清晰。'),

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
          realtimeObservationServiceProvider.overrideWith((ref) {
            return RealtimeObservationService(
              llmClient: FakeLlmClient('快速观察反馈。'),
              sessionRepo: SessionRepository(db),
              editorObservationRepo: EditorObservationRepository(db),
            );
          }),
        ],
      );
      addTearDown(container2.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container2,
          child: MaterialApp(
            home: WritingPage(chapterId: longChapterId, manuscriptId: msId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 2026-11-22：菜单改为系统 toolbar。长按弹出 → 重设选区 20 字（长按会
      // 重置为选词）→ 点「引用诊断」→ 面板打开 + 选段诊断触发。
      // 实测时序：长按后菜单保持，重设选区后点击回调读到 20 字（E1 探针）。
      await tester.longPress(find.byKey(const Key('chapterContentField')));
      await tester.pumpAndSettle();
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byKey(const Key('chapterContentField')),
          matching: find.byType(EditableText),
        ),
      );
      editable.updateEditingValue(
        TextEditingValue(
          text: editable.textEditingValue.text,
          selection: const TextSelection(baseOffset: 0, extentOffset: 20),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('引用诊断'));
      await tester.pumpAndSettle();

      expect(find.byType(WritingCoachPanel), findsOneWidget);
      final sessionRepo = SessionRepository(db);
      final sessionId = await sessionRepo.getOrCreateSessionForChapter(
        msId,
        longChapterId,
      );
      Future<int> diagnoseCount() => sessionRepo
          .listMessages(sessionId)
          .then(
            (msgs) => msgs.where((m) => m.content.contains('请诊断选中文本')).length,
          );

      expect(await diagnoseCount(), 1, reason: '首次划词诊断应触发 1 条选段诊断');

      // 关闭面板（面板关闭按钮 → onClose）→ 重开（FAB）
      await tester.tap(
        find.descendant(
          of: find.byType(WritingCoachPanel),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WritingCoachPanel), findsNothing);
      // 等待诊断完成 SnackBar 消失（自定义 FAB 在 body Stack 内，不会像 Scaffold FAB 一样自动上浮避让）
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('aiChatFab')));
      await tester.pumpAndSettle();
      expect(find.byType(WritingCoachPanel), findsOneWidget);

      // 一次性消费：重开面板不再对旧选段重复诊断
      expect(await diagnoseCount(), 1, reason: '关闭重开面板不应重复诊断旧选段');
    });
  });

  group('批次82：排版设置（P0 四件套之①）', () {
    /// 编辑器正文 TextField（AppBar 标题也是 TextField，需限定在编辑器容器内）
    Finder editorTextField() => editorTextFieldWidget();

    testWidgets('#82-1 更多菜单 →「排版设置」→ 弹层出现（标题 + 背景预设）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 打开更多菜单
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();

      // P1 重裁后这两项分属不同 tab：
      //   「排版设置」在「设置」tab，「打开教练面板」在「教学」tab
      // ⇒ 默认 tab 里两项都不在，必须逐 tab 核实（原断言写在同一屏是旧形态事实）
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      expect(find.text('排版设置'), findsOneWidget);
      await tester.tap(find.text('教学').first);
      await tester.pumpAndSettle();
      expect(find.text('打开教练面板'), findsOneWidget);

      // 进入排版设置（已切到「设置」tab，项在首屏内）
      await tapMenuScrolled(tester, '排版设置');

      expect(find.text('排版设置'), findsOneWidget);
      expect(find.text('字号'), findsOneWidget);
      expect(find.text('行距'), findsOneWidget);
      expect(find.text('背景'), findsOneWidget);
      // 3 个背景预设（批次 X-037-P0-1 H1：暖白伪选项已移除）
      expect(find.text('米纸'), findsOneWidget);
      expect(find.text('护眼'), findsOneWidget);
      expect(find.text('暗夜'), findsOneWidget);
    });

    testWidgets('#82-2 点「暗夜」→ 编辑器背景/文字色切换 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tapMenuScrolled(tester, '排版设置');

      await tester.tap(find.text('暗夜'));
      await tester.pumpAndSettle();

      // 编辑器容器背景切换为暗夜
      // ★ 2026-09-22（批次 M1）：色值由 `editorDarkPanel`(0xFF26282B) 改为
      //   `AppPalette.dark.paper`(0xFF1E2126) —— 编辑器轴改为**选 palette 实例**后，
      //   底色随 `dark` palette 走。**判据同步升级**：不再钉死字面量，而钉
      //   「== 该预设轴所选 palette 的对应令牌」，使加第 N 套主题时本用例**自动跟随**。
      final editor = tester.widget<Container>(
        find.byKey(const Key('editorContainer')),
      );
      expect(
        editor.color,
        editorPaletteFor(editorBgDark).paper,
        reason: '暗夜编辑器底色应为编辑器轴所选 palette（AppPalette.dark）的 paper 令牌',
      );
      // 文字色切换为浅色（同理由 palette 供给）
      final field = tester.widget<TextField>(editorTextField());
      expect(
        field.style?.color,
        editorPaletteFor(editorBgDark).textInk,
        reason: '暗夜正文色应为编辑器轴所选 palette 的 textInk 令牌',
      );
      // 落库（用户级，跨章节生效）
      final repo = AppStateRepository(db);
      expect(await repo.getValue('editor_background'), 'dark');
    });

    testWidgets('#82-3 拖字号滑条 → 字号变化 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tapMenuScrolled(tester, '排版设置');

      // 第一个 Slider = 字号（默认 16）
      final before = container.read(writingStoreProvider(chapterId)).fontSize;
      await tester.drag(find.byType(Slider).first, const Offset(80, 0));
      await tester.pumpAndSettle();

      final after = container.read(writingStoreProvider(chapterId)).fontSize;
      expect(after, isNot(before), reason: '拖动字号滑条应改变字号');
      final repo = AppStateRepository(db);
      expect(await repo.getValue('editor_font_size'), after.toString());
    });

    testWidgets('#82-4 设置持久化 → 重建页面恢复（用户级跨章节生效）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 设置为护眼背景 + 行距 2.0（直接经 store，模拟设置后关闭；批次 X-037-P0-1 H1：暖白已移除，改测护眼）
      container
          .read(writingStoreProvider(chapterId).notifier)
          .setEditorBackground('green');
      container
          .read(writingStoreProvider(chapterId).notifier)
          .setLineSpacing(2.0);
      await container
          .read(writingStoreProvider(chapterId).notifier)
          .persistEditorSettings();

      // 重建页面（同一 chapterId）→ loadChapter 重新加载排版设置
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final editor = tester.widget<Container>(
        find.byKey(const Key('editorContainer')),
      );
      expect(editor.color, const Color(0xFFE6F0E9), reason: '护眼背景应恢复');
      final field = tester.widget<TextField>(editorTextField());
      expect(field.style?.height, 2.0, reason: '行距应恢复');
    });
  });

  group('批次82：写作目标进度条（P0 四件套之②）', () {
    /// 编辑器正文 TextField（AppBar 标题也是 TextField，需限定在编辑器容器内）
    Finder editorTextField() => editorTextFieldWidget();

    testWidgets('#82-5 点击字数 → 设置目标 → 显示「当前/目标」+ 进度条 + 章节级落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 未设目标：显示「12字」，无进度条
      expect(find.text('12字'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // 点击字数区 → 目标设置对话框
      await tester.tap(find.text('12字'));
      await tester.pumpAndSettle();
      expect(find.text('本章写作目标'), findsOneWidget);

      // 输入目标 100 → 保存（P0-3：设置目标已改底部 Sheet，用 Key 定位输入框）
      await tester.enterText(find.byKey(const Key('goal-word-field')), '100');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      // 显示「12/100」+ 进度条出现且进度正确（12/100 = 0.12）
      expect(find.text('12/100'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, closeTo(0.12, 0.01));
      // 章节级落库（key = chapter_goal:$chapterId）
      final repo = AppStateRepository(db);
      expect(await repo.getValue('chapter_goal:$chapterId'), '100');
    });

    testWidgets('#82-6 跨过目标线 → SnackBar「目标达成」提示一次，降回线下可再提示', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 预设目标 13（初始 12 字在目标线下，+1 字即跨越）
      await container
          .read(writingStoreProvider(chapterId).notifier)
          .setGoalWords(13);
      await tester.pumpAndSettle();
      expect(find.text('12/13'), findsOneWidget);

      // 输入跨过目标线（≥13 字）→ SnackBar 提示
      await tester.enterText(editorTextField(), '这是一个大雪纷飞的夜晚。雪');
      await tester.pump();
      expect(find.text('本章写作目标达成 🎉'), findsOneWidget);

      // 等第一条 SnackBar 完全关闭（entrance 完成 → 2s 自动关闭 → exit 完成移除）
      await tester.pumpAndSettle(); // 进入动画完成（此后自动关闭定时器才开始计时）
      await tester.pump(const Duration(seconds: 3)); // 触发自动关闭 → 退场动画开始
      await tester.pumpAndSettle(); // 退场动画完成 → SnackBar 移除
      expect(
        find.byType(SnackBar),
        findsNothing,
        reason: '第一条 SnackBar 应已自动关闭',
      );

      // 仍在目标线上继续输入 → 不重复提示（_goalCelebrated 已置位）
      await tester.enterText(editorTextField(), '这是一个大雪纷飞的夜晚。雪雪');
      await tester.pump();
      expect(find.text('本章写作目标达成 🎉'), findsNothing);

      // 降回目标线下 → 再跨越 → 可再次提示
      await tester.enterText(editorTextField(), '测试');
      await tester.pump();
      await tester.enterText(editorTextField(), '这是一个大雪纷飞的夜晚。雪');
      await tester.pump();
      expect(find.text('本章写作目标达成 🎉'), findsOneWidget);

      // 收尾：等 SnackBar 关闭，避免 pending timer
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    // ADR-C132 批3：写作目标首次达标 = 北极星漏斗底端 ⇒ 落一条 completion 事件。
    // `_recordCompletionEvent` 是 unawaited + try/catch（失败仅 debugPrint），
    // 故本用例同时守两件事：
    //   (a) 达标瞬间 completion 事件真的落进 edit_diff_events（接线证据，
    //       区别于 edit_diff_event_repository_test 只测仓库层 recordCompletion）；
    //   (b) 埋点与写作流程解耦——SnackBar「目标达成」照常弹出（不被埋点阻断）。
    testWidgets('#82-8 目标首次达标 → completion 事件落库，且 SnackBar 照常（埋点不阻断）', (
      tester,
    ) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 前提：达标前库内无任何 completion 事件
      final editRepo = EditDiffEventRepository(db);
      expect(await editRepo.listByType(EditDiffEventTypes.completion), isEmpty);

      // 预设目标 13（初始 12 字在目标线下，+1 字即跨越）
      await container
          .read(writingStoreProvider(chapterId).notifier)
          .setGoalWords(13);
      await tester.pumpAndSettle();

      // 输入跨过目标线
      await tester.enterText(editorTextField(), '这是一个大雪纷飞的夜晚。雪');
      await tester.pump();

      // (b) SnackBar 照常弹出 = 写作流程未被埋点阻断
      expect(find.text('本章写作目标达成 🎉'), findsOneWidget);

      // (a) `_recordCompletionEvent` 是 unawaited ⇒ 给异步链几拍落库后再断言
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      final completions = await editRepo.listByChapter(chapterId);
      expect(
        completions,
        hasLength(1),
        reason:
            '目标首次达标应经 onContentChanged → _recordCompletionEvent 落一条 completion',
      );
      expect(completions.single.eventType, EditDiffEventTypes.completion);
      expect(completions.single.chapterId, chapterId);

      // 收尾：关 SnackBar，避免 pending timer 泄漏到下一个用例
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('#82-7 目标持久化 → 重建页面恢复 + 清除目标恢复「X字」', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 直接经 store 设置目标 100（模拟设置后离开）
      await container
          .read(writingStoreProvider(chapterId).notifier)
          .setGoalWords(100);

      // 重建页面 → loadChapter 重新加载目标（章节级持久化）
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      expect(find.text('12/100'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      // 点击字数区 → 对话框出现「清除目标」→ 清除 → 恢复「12字」+ 进度条消失
      await tester.tap(find.text('12/100'));
      await tester.pumpAndSettle();
      expect(find.text('清除目标'), findsOneWidget);
      await tester.tap(find.text('清除目标'));
      await tester.pumpAndSettle();
      expect(find.text('12字'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final repo = AppStateRepository(db);
      expect(await repo.getValue('chapter_goal:$chapterId'), '0');
    });
  });

  group('批次82：版本时光机（P0 四件套之③）', () {
    /// 编辑器正文 TextField（AppBar 标题也是 TextField，需限定在编辑器容器内）
    Finder editorTextField() => editorTextFieldWidget();

    testWidgets('#82-8 ⋮ 菜单 → 版本时光机 → 空态显示', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();

      // P1 重裁：「版本时光机」现属「设置」tab
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      expect(find.text('版本时光机'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('版本时光机'),
        80,
        scrollable: find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('版本时光机'));
      await tester.pumpAndSettle();

      expect(find.text('版本时光机'), findsOneWidget);
      expect(find.textContaining('还没有版本记录'), findsOneWidget);
    });

    testWidgets('#82-9 预置版本 → 时光机显示 → 恢复 → 编辑器内容更新 + 落库', (tester) async {
      // 预置两个版本（最新在前：版本二，其次版本一）
      final repo = AppStateRepository(db);
      await repo.addChapterVersion(chapterId, '版本一：他站在雪地里。');
      await repo.addChapterVersion(chapterId, '版本二：她推开窗户，雨声渐近。');

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 打开时光机 → 两行版本（预览 = 首行摘要）
      await openTimeMachineMenu(tester);
      expect(find.text('版本二：她推开窗户，雨声渐近。'), findsOneWidget);
      expect(find.text('版本一：他站在雪地里。'), findsOneWidget);

      // 点版本行 → 进入详情视图
      await tester.tap(find.text('版本二：她推开窗户，雨声渐近。'));
      await tester.pumpAndSettle();
      expect(find.text('版本详情'), findsOneWidget);

      await tester.tap(find.text('恢复此版本'));
      await tester.pumpAndSettle();

      // 时光机关闭 + 编辑器内容 = 版本二 + SnackBar 提示
      expect(find.text('版本时光机'), findsNothing);
      final field = tester.widget<TextField>(editorTextField());
      expect(field.controller?.text, '版本二：她推开窗户，雨声渐近。');
      expect(find.text('已恢复到所选版本'), findsOneWidget);

      // 落库验证
      final chRepo = ChapterRepository(db);
      final chapter = await chRepo.getChapter(chapterId);
      expect(chapter?.content, '版本二：她推开窗户，雨声渐近。');

      // 收尾：SnackBar 关闭
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('#82-10 输入越过 200 字 → saveNow → 时光机出现版本快照', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 输入 210 字（初始 12 字 → 快照阈值 200）
      await tester.enterText(editorTextField(), '雪' * 210);
      await tester.pumpAndSettle(); // saveNow 异步落库 + 快照

      // 打开时光机 → 出现 210 字版本行
      await openTimeMachineMenu(tester);

      final sheetWordCount = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('210字'),
      );
      expect(sheetWordCount, findsOneWidget);
    });
  });

  group('批次82：AI 入口重构（P0 四件套之④）', () {
    /// 编辑器正文 TextField（AppBar 标题也是 TextField，需限定在编辑器容器内）
    Finder editorTextField() => editorTextFieldWidget();

    testWidgets('#82-11 FAB 打开面板 → 编辑器与面板并排，正文不被覆盖', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      // 打开面板（FAB）
      await tester.tap(find.byIcon(Icons.chat_bubble_outline));
      await tester.pumpAndSettle();

      // 面板 + 编辑器同时存在（Row 并排，正文未被 bottomSheet 覆盖）
      expect(find.byType(WritingCoachPanel), findsOneWidget);
      expect(editorTextField(), findsOneWidget);
      // 面板位于编辑器右侧
      final editorRect = tester.getRect(
        find.byKey(const Key('editorContainer')),
      );
      final panelRect = tester.getRect(find.byType(WritingCoachPanel));
      expect(panelRect.left, greaterThanOrEqualTo(editorRect.right - 1));
    });

    testWidgets('#82-12 面板打开时标点栏仍可见（正文可继续编辑）', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.chat_bubble_outline));
      await tester.pumpAndSettle();

      expect(find.byType(PunctuationBar), findsOneWidget);
    });

    testWidgets('#82-13 长按系统菜单 → 仅引用诊断，无代写动作（R-009 护栏）', (tester) async {
      // 2026-11-22：菜单改为系统 toolbar，长按弹出后验 R-009 护栏。
      // 2026-12-02：断言「菜单项可见」⇒ 窄视口（见 [useSelectionMenuNarrowViewport]）。
      useSelectionMenuNarrowViewport(tester);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(const Key('chapterContentField')));
      await tester.pumpAndSettle();

      // R-009 护栏：选择菜单仅诊断，不出现代写动作（改写/续写/扩写）
      expect(find.text('引用诊断'), findsOneWidget);
      expect(find.text('改写这段'), findsNothing);
      expect(find.text('续写这段'), findsNothing);
      expect(find.text('扩写这段'), findsNothing);
    });
  });

  group('批次83：章节树侧栏（P1）', () {
    /// 打开章节树抽屉（⋮ 菜单 →「章节列表」）
    Future<void> openChapterTree(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('章节列表'));
      await tester.pumpAndSettle();
    }

    testWidgets('#83-1 ⋮ 菜单 →「章节列表」→ 抽屉打开并显示当前章节', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await openChapterTree(tester);

      // 抽屉标题 + 章节条目（限定在抽屉内，排除 AppBar 标题 TextField）
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('章节列表')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一章：启程')),
        findsOneWidget,
      );
      // 当前章高亮标记
      expect(find.byKey(ValueKey('tree-current-$chapterId')), findsOneWidget);
    });

    testWidgets('#83-2 多章 → 抽屉显示全部章节（按序）+ 仅当前章高亮', (tester) async {
      final chRepo = ChapterRepository(db);
      final id2 = await chRepo.createChapter(
        manuscriptId,
        title: '第二章：夜行',
        content: '第二段内容。',
      );
      await chRepo.createChapter(manuscriptId, title: '第三章：重逢');

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一章：启程')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第二章：夜行')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第三章：重逢')),
        findsOneWidget,
      );
      // 仅当前章带高亮标记
      expect(find.byKey(ValueKey('tree-current-$chapterId')), findsOneWidget);
      expect(find.byKey(ValueKey('tree-current-$id2')), findsNothing);
    });

    testWidgets('#83-3 点击另一章 → onJumpToChapter 触发（id + 标题）', (tester) async {
      final chRepo = ChapterRepository(db);
      final id2 = await chRepo.createChapter(
        manuscriptId,
        title: '第二章：夜行',
        content: '第二段内容。',
      );
      String? jumpedId;
      String? jumpedTitle;
      await tester.pumpWidget(
        buildWritingPage(
          msId: manuscriptId,
          onJumpToChapter: (id, title) {
            jumpedId = id;
            jumpedTitle = title;
          },
        ),
      );
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text('第二章：夜行')),
      );
      await tester.pumpAndSettle();

      expect(jumpedId, id2);
      expect(jumpedTitle, '第二章：夜行');
    });

    testWidgets('#83-4 点击「新建章节」→ 落库新章 + 跳转到新章节', (tester) async {
      String? jumpedId;
      await tester.pumpWidget(
        buildWritingPage(
          msId: manuscriptId,
          onJumpToChapter: (id, _) => jumpedId = id,
        ),
      );
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      await tester.tap(find.text('新建章节'));
      await tester.pumpAndSettle();

      // 落库：1 章 → 2 章，新章排在尾部；批次88-1 自动命名「第二章」
      final chapters = await ChapterRepository(db).listChapters(manuscriptId);
      expect(chapters.length, 2);
      expect(jumpedId, chapters[1].id);
      expect(chapters[1].title, '第二章');
    });

    testWidgets('#83-5 无章节作品 → 抽屉显示空态引导', (tester) async {
      final emptyMs = await ManuscriptRepository(
        db,
      ).createManuscript(title: '空作品');
      // 直接渲染抽屉组件（无章节作品的空态路径）
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              drawer: ChapterTreeDrawer(
                currentChapterId: chapterId,
                manuscriptId: emptyMs,
                onJumpToChapter: (_, _) {},
                onCreateChapter: () {},
              ),
              body: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 打开抽屉（闭合态内容 offstage，finder 默认跳过）
      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pumpAndSettle();

      expect(find.text('还没有章节'), findsOneWidget);
      expect(find.text('新建章节'), findsOneWidget);
    });
  });

  group('批次89-2：章节树按卷分组（P1 卷分组）', () {
    /// 打开章节树抽屉（⋮ 菜单 →「章节列表」）
    Future<void> openChapterTree(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('章节列表'));
      await tester.pumpAndSettle();
    }

    testWidgets('#89-2-1 有卷 → 抽屉按全局序渲染：卷头 + 散落章节平铺（批次96-4）', (tester) async {
      final volRepo = VolumeRepository(db);
      final chRepo = ChapterRepository(db);
      final v1 = await volRepo.createVolume(manuscriptId, title: '第一卷');
      final v2 = await volRepo.createVolume(manuscriptId, title: '第二卷');
      // 当前章移入 v1；另建 v2 章节 + 未分卷章节
      await volRepo.setChapterVolume(chapterId, v1);
      await chRepo.createChapter(manuscriptId, title: '第二卷之章', volumeId: v2);
      await chRepo.createChapter(manuscriptId, title: '散章');

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      // 卷头顺序：第一卷 → 第二卷（散落章节平铺，不再有「未分卷」组头）
      final headerTitles = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(Drawer),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data ?? '')
          .toList();
      final v1Idx = headerTitles.indexOf('第一卷');
      final v2Idx = headerTitles.indexOf('第二卷');
      expect(v1Idx, greaterThan(-1));
      expect(v2Idx, greaterThan(v1Idx));
      expect(headerTitles.contains('未分卷'), isFalse, reason: '散落章节平铺无组头');

      // 各组章节可见（默认展开）
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一章：启程')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第二卷之章')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('散章')),
        findsOneWidget,
      );
    });

    testWidgets('#89-2-2 点击卷头 → 折叠该组章节', (tester) async {
      final volRepo = VolumeRepository(db);
      final v1 = await volRepo.createVolume(manuscriptId, title: '第一卷');
      await volRepo.setChapterVolume(chapterId, v1);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一章：启程')),
        findsOneWidget,
      );

      // 点击卷头 → 组内章节隐藏
      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一卷')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一章：启程')),
        findsNothing,
      );
      // 卷头仍在
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一卷')),
        findsOneWidget,
      );
    });

    testWidgets('#89-2-3 新建章节自动落入当前章所在卷', (tester) async {
      final volRepo = VolumeRepository(db);
      final v1 = await volRepo.createVolume(manuscriptId, title: '第一卷');
      // 当前章（第一章：启程）在 v1 卷内
      await volRepo.setChapterVolume(chapterId, v1);

      String? jumpedId;
      await tester.pumpWidget(
        buildWritingPage(
          msId: manuscriptId,
          onJumpToChapter: (id, _) => jumpedId = id,
        ),
      );
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      await tester.tap(find.text('新建章节'));
      await tester.pumpAndSettle();

      final chapters = await ChapterRepository(db).listChapters(manuscriptId);
      expect(chapters.length, 2);
      final newChapter = chapters.firstWhere((c) => c.id == jumpedId);
      expect(newChapter.volumeId, v1, reason: '新建章节落入当前章所在卷');
    });

    testWidgets('#89-2-4 当前章未分卷 → 新建章节也不分卷', (tester) async {
      // 不建卷（当前章 volumeId 为 null）
      String? jumpedId;
      await tester.pumpWidget(
        buildWritingPage(
          msId: manuscriptId,
          onJumpToChapter: (id, _) => jumpedId = id,
        ),
      );
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      await tester.tap(find.text('新建章节'));
      await tester.pumpAndSettle();

      final chapters = await ChapterRepository(db).listChapters(manuscriptId);
      final newChapter = chapters.firstWhere((c) => c.id == jumpedId);
      expect(newChapter.volumeId, isNull);
    });
  });

  group('批次89-3：卷管理交互（新建/删卷/章节移卷）', () {
    /// 打开章节树抽屉（⋮ 菜单 →「章节列表」）
    Future<void> openChapterTree(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('章节列表'));
      await tester.pumpAndSettle();
    }

    /// 等 SnackBar 消失（2 秒 + 动画余量）
    Future<void> dismissSnack(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    testWidgets('#89-3-1 新建卷（输入名称）→ 卷头出现 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      await tester.tap(find.byKey(const ValueKey('create-volume-btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('new-volume-field')),
        '风起篇',
      );
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();

      // 落库 + 卷头显示 + 轻提示
      final volumes = await VolumeRepository(db).listVolumes(manuscriptId);
      expect(volumes.length, 1);
      expect(volumes.first.title, '风起篇');
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('风起篇')),
        findsOneWidget,
      );
      expect(find.textContaining('已创建《风起篇》'), findsOneWidget);
      await dismissSnack(tester);
    });

    testWidgets('#89-3-2 新建卷（留空）→ 自动命名「第一卷」', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      await tester.tap(find.byKey(const ValueKey('create-volume-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();

      final volumes = await VolumeRepository(db).listVolumes(manuscriptId);
      expect(volumes.length, 1);
      expect(volumes.first.title, '第一卷');
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一卷')),
        findsOneWidget,
      );
      await dismissSnack(tester);
    });

    testWidgets('#89-3-3 长按卷头 → 删除卷 → 卷内章节一并删除（批次96-4）', (tester) async {
      final volRepo = VolumeRepository(db);
      final v1 = await volRepo.createVolume(manuscriptId, title: '第一卷');
      await volRepo.setChapterVolume(chapterId, v1);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      // 长按卷头 → 卷操作弹层 → 删除卷
      await tester.longPress(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一卷')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除卷'));
      await tester.pumpAndSettle();
      // 二次确认
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      // 卷删除 + 卷内章节一并软删进回收站（不再散落）
      final volumes = await volRepo.listVolumes(manuscriptId);
      expect(volumes, isEmpty);
      final chapter = await ChapterRepository(db).getChapter(chapterId);
      expect(chapter!.status, 'archived', reason: '删卷后卷内章节软删进回收站');

      // 抽屉刷新：卷头消失；卷内章节一并从列表消失
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一卷')),
        findsNothing,
      );
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一章：启程')),
        findsNothing,
      );
      await dismissSnack(tester);
    });

    testWidgets('#89-3-4 长按章节 → 移动到卷', (tester) async {
      final volRepo = VolumeRepository(db);
      final v1 = await volRepo.createVolume(manuscriptId, title: '第一卷');
      final chRepo = ChapterRepository(db);
      final looseId = await chRepo.createChapter(manuscriptId, title: '散章');

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      // 批次90 修复3：长按「散章」→ 首先弹操作菜单（重命名 / 移动到卷）
      await tester.longPress(
        find.descendant(of: find.byType(Drawer), matching: find.text('散章')),
      );
      await tester.pumpAndSettle();
      // 从操作菜单里选「移动到卷」
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('移动到卷'),
        ),
      );
      await tester.pumpAndSettle();
      // 再在第二个 BottomSheet 里选目标卷「第一卷」
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('第一卷'),
        ),
      );
      await tester.pumpAndSettle();

      // 落库断言：散章移入 v1
      final moved = await chRepo.getChapter(looseId);
      expect(moved!.volumeId, v1);

      // 抽屉刷新：散章不再在「未分卷」组（当前卷 chapterId 仍在 v1 内展示）
      final chapters = await chRepo.listChapters(manuscriptId);
      expect(chapters.firstWhere((c) => c.id == looseId).volumeId, v1);
    });
  });

  group('批次89-4：新建章节入口移至列表末尾（底部无按钮）', () {
    /// 打开章节树抽屉（⋮ 菜单 →「章节列表」）
    Future<void> openChapterTree(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('章节列表'));
      await tester.pumpAndSettle();
    }

    testWidgets('#89-4-1 底部无「新建章节」按钮；列表末尾有新建章节行（扁平）', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      // 底部按钮移除：FilledButton 内不再有「新建章节」
      expect(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.text('新建章节'),
        ),
        findsNothing,
        reason: '底部「新建章节」按钮应移除',
      );
      // 列表内「新建章节」行唯一存在
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('新建章节')),
        findsOneWidget,
      );
      // 位于列表末尾（Drawer 内最后一个文本）
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(Drawer),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data ?? '')
          .toList();
      expect(texts.last, '新建章节');
    });

    testWidgets('#89-4-2 分组模式下「新建章节」行也在列表末尾', (tester) async {
      final volRepo = VolumeRepository(db);
      final v1 = await volRepo.createVolume(manuscriptId, title: '第一卷');
      await volRepo.setChapterVolume(chapterId, v1);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openChapterTree(tester);

      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('新建章节')),
        findsOneWidget,
      );
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(Drawer),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data ?? '')
          .toList();
      expect(texts.last, '新建章节');
    });

    testWidgets('#89-4-3 空态：引导 + 新建章节入口可点击（触发新建）', (tester) async {
      final emptyMs = await ManuscriptRepository(
        db,
      ).createManuscript(title: '空作品');
      var createTapped = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              drawer: ChapterTreeDrawer(
                currentChapterId: chapterId,
                manuscriptId: emptyMs,
                onJumpToChapter: (_, _) {},
                onCreateChapter: () => createTapped++,
              ),
              body: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pumpAndSettle();

      expect(find.text('还没有章节'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('新建章节')),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text('新建章节')),
      );
      await tester.pumpAndSettle();
      expect(createTapped, 1, reason: '空态下列表项应可触发新建');
    });
  });

  group('批次83：大纲边写边看（P1）', () {
    /// 打开大纲抽屉（⋮ 菜单 →「大纲」）
    // 2026-11-28 丁方案（DECISIONS §4-610）：「大纲」已移入教学 tab
    // ⇒ 改为走 `tapMenuScrolled`（按 `menuTabOf` 先切 tab 再滚到可见），
    //   原先的裸 `tap` 在默认 tab 上已经找不到该项。
    Future<void> openOutline(WidgetTester tester) async {
      await tapMenuScrolled(tester, '大纲');
    }

    testWidgets('#83-6 ⋮ 菜单 →「大纲」→ 抽屉打开 + 空态引导', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await openOutline(tester);

      expect(find.text('还没有大纲'), findsOneWidget);
      expect(find.textContaining('去教练面板做次诊断'), findsOneWidget);
    });

    testWidgets('N4-3 大纲空态「打开教练面板」→ 关抽屉 + 展开面板（端到端）', (tester) async {
      // 预创建会话（面板 _initSession 复用，避免空 manuscript_id 外键失败）
      await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(manuscriptId, chapterId);
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await openOutline(tester);
      expect(find.byType(Drawer), findsOneWidget);

      await tester.tap(find.byKey(const Key('outline-empty-open-coach')));
      await tester.pumpAndSettle();

      // 两个覆盖层不同时在场：抽屉已退场 + 教练面板已展开
      expect(find.byType(Drawer), findsNothing);
      expect(find.byType(WritingCoachPanel), findsOneWidget);
    });

    testWidgets('#83-7 有实体 → 抽屉按类型分组展示 + 印象 + 第N章标签', (tester) async {
      final repo = OutlineRepository(db);
      await repo.insertEntity(
        manuscriptId: manuscriptId,
        entityType: 'character',
        entityKey: '林晚',
        aliases: ['小晚'],
      );
      await repo.insertEntity(
        manuscriptId: manuscriptId,
        entityType: 'plot',
        entityKey: '夜行赴金陵',
      );
      final entities = await repo.listEntities(manuscriptId);
      final linwan = entities.firstWhere((e) => e.entityKey == '林晚');
      // ADR-C95（批次 N12-F1）：`sourceChapterNo` 是 **0 基 `sort_order`**（身份键）。
      // 本测试的稿件只有 1 章（setUp 造，`sort_order = 0`）⇒ 要断言「第1章」，
      // 必须指向 sortOrder **0**。原夹具写 1（指向**不存在的章**），旧实现直渲染
      // 才恰好显示「第1章」——**夹具本身在编码缺陷**。
      // ⚠️ 本次只改**夹具**，其后的断言（`expect(find.text('第1章'), …)`）**未动**。
      final impId = await repo.insertImpression(
        entityId: linwan.id,
        impression: '怕黑，小时候在巷口走丢过',
        sourceChapterNo: 0,
      );
      // 确认后：印象 active + 实体 active
      await repo.approveImpression(impId);
      // 情节实体同样确认，避免遗留 pending「待确认」标签
      final plotEntity = entities.firstWhere((e) => e.entityKey == '夜行赴金陵');
      final plotImpId = await repo.insertImpression(
        entityId: plotEntity.id,
        impression: '连夜赶路去金陵求医',
      );
      await repo.approveImpression(plotImpId);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openOutline(tester);

      // 类型分组标题（人物/情节 出现；设定无实体不出现）
      expect(find.text('人物'), findsOneWidget);
      expect(find.text('情节'), findsOneWidget);
      expect(find.text('设定'), findsNothing);
      // 实体名 + 印象 + 章节标签
      expect(find.text('林晚'), findsOneWidget);
      expect(find.text('别名：小晚'), findsOneWidget);
      expect(find.text('夜行赴金陵'), findsOneWidget);
      expect(find.text('怕黑，小时候在巷口走丢过'), findsOneWidget);
      expect(find.text('第1章'), findsOneWidget);
      // 已确认印象不带「待确认」
      expect(find.text('待确认'), findsNothing);
    });

    testWidgets('#83-8 待确认实体/印象标记 + 被拒印象隐藏', (tester) async {
      final repo = OutlineRepository(db);
      await repo.insertEntity(
        manuscriptId: manuscriptId,
        entityType: 'setting',
        entityKey: '神秘钥匙',
      );
      final entities = await repo.listEntities(manuscriptId);
      final keyEntity = entities.firstWhere((e) => e.entityKey == '神秘钥匙');
      await repo.insertImpression(
        entityId: keyEntity.id,
        impression: '藏在老宅地板的暗格里',
      );
      final rejectedId = await repo.insertImpression(
        entityId: keyEntity.id,
        impression: '旧设定：埋在院子的树下',
      );
      await repo.rejectImpression(rejectedId);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openOutline(tester);

      // 分组 + 实体（pending → 待确认）
      expect(find.text('设定'), findsOneWidget);
      expect(find.text('神秘钥匙'), findsOneWidget);
      expect(find.text('待确认'), findsNWidgets(2)); // 实体卡 1 + 印象 1
      // 待确认印象可见、被拒印象隐藏
      expect(find.text('藏在老宅地板的暗格里'), findsOneWidget);
      expect(find.text('旧设定：埋在院子的树下'), findsNothing);
    });

    testWidgets('#83-9 右上角关闭 → 大纲抽屉收起', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openOutline(tester);

      expect(find.text('还没有大纲'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(OutlineDrawer),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();

      // 抽屉闭合后内容 offstage → finder 跳过
      expect(find.text('还没有大纲'), findsNothing);
    });

    testWidgets('#N6-5 端到端：大纲「章节结构」章节点 → 跨章跳转（**接线契约**）', (tester) async {
      // 生产接线：`writing_page_scaffold` → `controller.buildOutlineDrawer`
      //   → `OutlineDrawer` → `OutlineContentView` → 章节点
      // 本用例是**唯一**能发现该接线断裂的网眼：`outline_drawer_test` 的
      // `#N6-2` 是**直接**给抽屉注入回调，**绕过**了 scaffold 那一跳
      // ⇒ 两处要分别钉（N4 的教训：能力与接线是两件事）。
      final ch2 = await ChapterRepository(
        db,
      ).createChapter(manuscriptId, title: '第二章：码头', sortOrder: 1);

      final jumps = <String>[];
      await tester.pumpWidget(
        buildWritingPage(
          msId: manuscriptId,
          onJumpToChapter: (id, title) => jumps.add('$id|$title'),
        ),
      );
      await tester.pumpAndSettle();
      await openOutline(tester);

      // 正例：跨章（点的是**非当前章**）
      await tester.tap(find.byKey(outlineStructureChapterKey(ch2)));
      await tester.pumpAndSettle();

      expect(jumps, ['$ch2|第二章：码头']);
    });
  });

  group('批次84-②：全文查找替换（P1）', () {
    /// 查找替换弹层内的输入框（编辑器 TextField 也在场，需限定 BottomSheet 内）
    Finder sheetFields() => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );

    // ★ 本组的 `Finder editorTextField() => editorTextFieldWidget();` 本地别名已删除：
    //   `editorSelection` 切宿主口径（[hostEditorController]）后它零调用点 ⇒ 死代码。
    //   需要控件时直接用顶层 [editorTextFieldWidget]。

    /// 当前编辑器选区（**整篇绝对偏移**）
    ///
    /// ★ 分块模式下必须读宿主 controller：块 controller 只存**块内局部**偏移，
    ///   而查找替换 / 全书搜索的程序化定位写的是宿主
    ///   （`writing_page_find_replace_controller.dart:52/66`）。
    ///   读块 controller 会得到 `TextSelection.invalid`（该块从未被赋值的局部选区），
    ///   而期望值是整篇跨度（如 `[4,6)`）。详见 [hostEditorController] 的完整说明。
    TextSelection editorSelection(WidgetTester tester) =>
        hostEditorController(tester).selection;

    Future<void> openFindReplace(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      // C78 批次3：菜单新增「角色」项后「查找替换」下移出首屏 → 先滚动到可见
      final item = find.text('查找替换');
      await tester.scrollUntilVisible(
        item,
        120,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    test('computeMatches 基础单测', () {
      expect(computeMatches('大雪纷飞', '大雪'), [0]);
      expect(computeMatches('大雪纷飞，雪落无声。大雪封山。', '大雪'), [0, 10]);
      expect(computeMatches('abc', 'd'), isEmpty);
      expect(computeMatches('', 'a'), isEmpty);
      expect(computeMatches('abc', ''), isEmpty);
      // 相邻匹配不共享字符（非重叠）
      expect(computeMatches('aaaa', 'aa'), [0, 2]);
    });

    testWidgets('#84-6 ⋮ 菜单 → 查找替换 → 弹层打开（标题 + 查找/替换输入 + 提示）', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await openFindReplace(tester);

      expect(find.text('查找替换'), findsOneWidget);
      expect(sheetFields(), findsNWidgets(2));
      expect(find.text('搜索全书'), findsOneWidget);
      expect(find.text('查找会在正文里标出位置，替换后即时保存'), findsOneWidget);
    });

    testWidgets('#84-7 输入查找词 → 计数 + 编辑器定位首个匹配', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openFindReplace(tester);

      await tester.enterText(sheetFields().first, '大雪');
      await tester.pumpAndSettle();

      // 本章 1 处 → 计数 1/1
      expect(find.text('1/1 处'), findsOneWidget);
      // 「这是一个大雪纷飞的夜晚。」→ 大雪位于 [4,6)
      expect(
        editorSelection(tester),
        const TextSelection(baseOffset: 4, extentOffset: 6),
      );
    });

    testWidgets('#84-8 下一个/上一个 循环定位', (tester) async {
      final chRepo = ChapterRepository(db);
      final ch2Id = await chRepo.createChapter(
        manuscriptId,
        title: '第二章：风雪',
        content: '大雪纷飞，雪落无声。大雪封山。',
      );
      await tester.pumpWidget(buildWritingPage(id: ch2Id, msId: manuscriptId));
      await tester.pumpAndSettle();
      await openFindReplace(tester);

      await tester.enterText(sheetFields().first, '大雪');
      await tester.pumpAndSettle();

      // 本章 2 处，初始定位第 1 个 → 计数 1/2
      expect(find.text('1/2 处'), findsOneWidget);
      // 默认定位第一个 [0,2)
      expect(
        editorSelection(tester),
        const TextSelection(baseOffset: 0, extentOffset: 2),
      );

      // 下一个 → 第二个 [10,12)，计数 2/2
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pump();
      expect(
        editorSelection(tester),
        const TextSelection(baseOffset: 10, extentOffset: 12),
      );
      expect(find.text('2/2 处'), findsOneWidget);

      // 下一个越界 → 绕回第一个
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pump();
      expect(
        editorSelection(tester),
        const TextSelection(baseOffset: 0, extentOffset: 2),
      );

      // 上一个 → 绕回最后一个
      await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
      await tester.pump();
      expect(
        editorSelection(tester),
        const TextSelection(baseOffset: 10, extentOffset: 12),
      );
    });

    testWidgets('#84-9 替换当前匹配 → 编辑器内容更新 + 计数归零', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openFindReplace(tester);

      await tester.enterText(sheetFields().first, '大雪');
      await tester.pumpAndSettle();
      await tester.enterText(sheetFields().at(1), '小雪');
      await tester.pump();

      await tester.tap(find.text('替换'));
      await tester.pumpAndSettle();

      // 编辑器内容已替换 + store 同步
      // ★ 读宿主 controller（整篇真源；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '这是一个小雪纷飞的夜晚。');
      expect(
        container.read(writingStoreProvider(chapterId).notifier).currentContent,
        '这是一个小雪纷飞的夜晚。',
      );
      // 已无匹配 → 计数 0/0
      expect(find.text('0/0 处'), findsOneWidget);
    });

    testWidgets('#84-10 全部替换 → 整章替换 + 计数归零', (tester) async {
      final chRepo = ChapterRepository(db);
      final ch2Id = await chRepo.createChapter(
        manuscriptId,
        title: '第二章：风雪',
        content: '大雪纷飞，雪落无声。大雪封山。',
      );
      await tester.pumpWidget(buildWritingPage(id: ch2Id, msId: manuscriptId));
      await tester.pumpAndSettle();
      await openFindReplace(tester);

      await tester.enterText(sheetFields().first, '大雪');
      await tester.pumpAndSettle();
      await tester.enterText(sheetFields().at(1), '细雨');
      await tester.pump();

      await tester.tap(find.text('全部替换'));
      await tester.pumpAndSettle();

      // ★ 读宿主 controller（整篇真源，含块间 `\n`；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '细雨纷飞，雪落无声。细雨封山。');
      expect(find.text('0/0 处'), findsOneWidget);
    });

    testWidgets('#84-11 搜索全书 → 各章命中列表 → 点击跳转', (tester) async {
      final chRepo = ChapterRepository(db);
      final ch2Id = await chRepo.createChapter(
        manuscriptId,
        title: '第二章：风雪',
        content: '雪地里的灯笼亮着，大雪封山。',
      );
      String? jumpedId;
      String? jumpedTitle;
      await tester.pumpWidget(
        buildWritingPage(
          msId: manuscriptId,
          onJumpToChapter: (id, title) {
            jumpedId = id;
            jumpedTitle = title;
          },
        ),
      );
      await tester.pumpAndSettle();
      await openFindReplace(tester);

      await tester.enterText(sheetFields().first, '大雪');
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索全书'));
      await tester.pumpAndSettle();

      // 两章各命中 1 处（AppBar 标题 TextField 也含「第一章：启程」文本，
      // find.text 会命中 EditableText → 只断言第二章标题唯一 + 计数 2 处）
      expect(find.text('第二章：风雪'), findsOneWidget);
      expect(find.text('1 处'), findsNWidgets(2));

      await tester.tap(find.text('第二章：风雪'));
      await tester.pumpAndSettle();

      expect(jumpedId, ch2Id);
      expect(jumpedTitle, '第二章：风雪');
    });
  });

  group('批次96-11：全文搜索（整本作品章节搜索）', () {
    /// 弹层内输入框（编辑器 TextField 也在场，需限定 BottomSheet 内）
    Finder sheetFields() => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );

    /// 编辑器正文 TextField
    Finder editorTextField() => editorTextFieldWidget();

    /// 当前编辑器选区（**整篇绝对偏移**）
    ///
    /// ★ 同 [hostEditorController]：分块模式下块 controller 存的是块内局部偏移，
    ///   全书搜索的程序化定位写的是宿主 controller。读块 controller 会得到
    ///   `TextSelection.invalid`，而期望值是整篇跨度。
    TextSelection editorSelection(WidgetTester tester) =>
        hostEditorController(tester).selection;

    Future<void> openFullTextSearch(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全文搜索'));
      await tester.pumpAndSettle();
    }

    /// 输入关键词并等待防抖（300ms）+ 搜索完成
    Future<void> typeQuery(WidgetTester tester, String q) async {
      await tester.enterText(sheetFields().first, q);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
    }

    test('buildSnippet 命中片段截取 + 省略号', () {
      // 短文本：首处命中前后各 20 字，不超界 → 不补省略号
      expect(buildSnippet('这是一个大雪纷飞的夜晚。', 4, 2), '这是一个大雪纷飞的夜晚。');
      // 长文本：命中在中间 → 前后截断 + 省略号 + 命中词完整保留
      final long = '${'甲' * 30}命中词${'乙' * 30}';
      final s = buildSnippet(long, 30, 3);
      expect(s.startsWith('…'), isTrue);
      expect(s.endsWith('…'), isTrue);
      expect(s, contains('命中词'));
      // 命中在开头 → 无前省略号
      final head = buildSnippet('命中词${'乙' * 40}', 0, 3);
      expect(head.startsWith('…'), isFalse);
      expect(head, contains('命中词'));
    });

    testWidgets('#96-11 ⋮ 菜单「全文搜索」→ 打开即全书视图（标题 + 查询框）', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await openFullTextSearch(tester);

      // 独立入口 → 标题「全文搜索」+ 全书视图查询框（hint「搜索全书」）
      expect(find.text('全文搜索'), findsOneWidget);
      expect(find.text('搜索全书'), findsOneWidget);
      // 全书视图只有查询框 1 个（无替换框）→ 空态提示
      expect(sheetFields(), findsOneWidget);
      expect(find.text('输入关键词搜索全书章节'), findsOneWidget);
    });

    testWidgets('#96-11 输入关键词 → 结果含命中片段（关键词高亮）', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openFullTextSearch(tester);

      await typeQuery(tester, '大雪');

      // 搜索结果 tile 限定在弹层内（编辑器标题/面包屑也有「第一章：启程」）
      final inSheet = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('第一章：启程'),
      );
      expect(inSheet, findsOneWidget);
      expect(find.text('1 处'), findsOneWidget);
      // 命中片段（Text.rich 以 plainText 匹配）→ 含原文「大雪纷飞」
      expect(find.textContaining('这是一个大雪纷飞的夜晚。'), findsWidgets);
    });

    testWidgets('#96-11 点击当前章结果 → 编辑器定位命中处', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openFullTextSearch(tester);

      await typeQuery(tester, '大雪');

      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('第一章：启程'),
        ),
      );
      await tester.pumpAndSettle();

      // sheet 关闭 + 编辑器选中命中词 [4,6)（「这是一个大雪纷飞的夜晚。」）
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        editorSelection(tester),
        const TextSelection(baseOffset: 4, extentOffset: 6),
      );
    });

    testWidgets('#96-11 标题命中 → 结果含标题命中的章节（片段=标题）', (tester) async {
      final chRepo = ChapterRepository(db);
      // 标题含「风雪」但正文不含 → 仅标题命中
      await chRepo.createChapter(
        manuscriptId,
        title: '第三章：风雪夜归人',
        content: '夜归人推开门，屋里炉火正旺。',
      );
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openFullTextSearch(tester);

      await typeQuery(tester, '风雪');

      // 标题命中 → 结果项含该章：标题行 Text + 片段行 Text.rich（同为该文本，共 2 处）
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('第三章：风雪夜归人'),
        ),
        findsNWidgets(2),
      );
      expect(find.text('1 处'), findsOneWidget);
      expect(find.textContaining('第三章：风雪夜归人'), findsWidgets);
    });

    testWidgets('#96-11 点击跨章结果 → onJumpToChapter 触发', (tester) async {
      final chRepo = ChapterRepository(db);
      final ch2Id = await chRepo.createChapter(
        manuscriptId,
        title: '第二章：风雪',
        content: '雪地里的灯笼亮着，大雪封山。',
      );
      String? jumpedId;
      String? jumpedTitle;
      await tester.pumpWidget(
        buildWritingPage(
          msId: manuscriptId,
          onJumpToChapter: (id, title) {
            jumpedId = id;
            jumpedTitle = title;
          },
        ),
      );
      await tester.pumpAndSettle();
      await openFullTextSearch(tester);

      await typeQuery(tester, '大雪');

      // 两章各命中 1 处（当前章 + 第二章）
      expect(find.text('1 处'), findsNWidgets(2));
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('第二章：风雪'),
        ),
      );
      await tester.pumpAndSettle();

      expect(jumpedId, ch2Id);
      expect(jumpedTitle, '第二章：风雪');
    });

    testWidgets('FIX-5 全书搜索当前章结果 → 用编辑器快照定位（未保存编辑不串位）', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      // 编辑器先输入未保存文本（「大雪」在 [10,12)；DB 原文里该词在 [4,6)）
      await tester.enterText(editorTextField(), '开头补了一段文字，大雪纷飞。');
      await tester.pumpAndSettle();
      await openFullTextSearch(tester);

      await typeQuery(tester, '大雪');

      // 命中 1 处（当前章，编辑器快照坐标系）
      expect(find.text('1 处'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('第一章：启程'),
        ),
      );
      await tester.pumpAndSettle();

      // sheet 关闭 + 编辑器选中编辑器文本里的命中词 [10,12)（非 DB 的 [4,6)）
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        editorSelection(tester),
        const TextSelection(baseOffset: 9, extentOffset: 11),
      );
    });

    testWidgets('FIX-5 越界 initialCursorOffset → 定位失败不置位（可重试、不越界崩溃）', (
      tester,
    ) async {
      // 构造越界 offset（999 > 内容 12 字）→ maybeLocateSearchCursor 拒绝定位
      // （失败不置位 searchCursorLocated → 内容变化后重试；不静默也不越界崩溃）
      await tester.pumpWidget(
        buildWritingPage(msId: manuscriptId, initialCursorOffset: 999),
      );
      await tester.pumpAndSettle();

      // 越界定位失败不抛异常；编辑器内容完整未损坏
      expect(tester.takeException(), isNull);
      // ★ 读宿主 controller（整篇真源；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '这是一个大雪纷飞的夜晚。');
    });
  });

  group('批次84-③：版本时光机差异对比（轻量版本回溯）', () {
    Future<void> openTimeMachine(WidgetTester tester) async {
      await openTimeMachineMenu(tester);
    }

    test('diffText：两版相同 → 整段 same', () {
      final segs = diffText('ABC', 'ABC');
      expect(segs.map((s) => (s.text, s.kind)).toList(), [
        ('ABC', DiffKind.same),
      ]);
    });

    test('diffText：版本尾部新增 → same + added', () {
      final segs = diffText('AB', 'ABC');
      expect(segs.map((s) => (s.text, s.kind)).toList(), [
        ('AB', DiffKind.same),
        ('C', DiffKind.added),
      ]);
    });

    test('diffText：版本删词 → same + removed + same', () {
      final segs = diffText('你好世界', '你世界');
      expect(segs.map((s) => (s.text, s.kind)).toList(), [
        ('你', DiffKind.same),
        ('好', DiffKind.removed),
        ('世界', DiffKind.same),
      ]);
    });

    test('diffText：当前为空 → 整段 added；版本为空 → 整段 removed', () {
      expect(diffText('', '新内容').map((s) => (s.text, s.kind)).toList(), [
        ('新内容', DiffKind.added),
      ]);
      expect(diffText('旧内容', '').map((s) => (s.text, s.kind)).toList(), [
        ('旧内容', DiffKind.removed),
      ]);
    });

    test('diffText：换行保留 + 无损重建（跳过 removed 得版本，跳过 added 得当前）', () {
      const current = '第一行\n第二行旧内容\n第三行';
      const version = '第一行\n第二行新内容\n第三行改';
      final segs = diffText(current, version);
      String rebuild({required bool skipAdded, required bool skipRemoved}) =>
          segs
              .where(
                (s) =>
                    !(skipAdded && s.kind == DiffKind.added) &&
                    !(skipRemoved && s.kind == DiffKind.removed),
              )
              .map((s) => s.text)
              .join();
      expect(rebuild(skipAdded: true, skipRemoved: false), current);
      expect(rebuild(skipAdded: false, skipRemoved: true), version);
    });

    testWidgets('#84-12 版本详情 → 差异对比：新增标绿 + 图例文案', (tester) async {
      // 当前内容 = 编辑器正文（setUp 预置）；版本 = 当前 + 尾部新增
      final repo = AppStateRepository(db);
      await repo.addChapterVersion(chapterId, '这是一个大雪纷飞的夜晚，他裹紧了衣领。');

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openTimeMachine(tester);

      // 列表 → 版本行 → 详情
      await tester.tap(find.text('这是一个大雪纷飞的夜晚，他裹紧了衣领。'));
      await tester.pumpAndSettle();

      expect(find.text('版本详情'), findsOneWidget);
      // 图例文案（有差异）
      expect(find.text('相对当前内容：新增标绿 · 删除划线'), findsOneWidget);
      // 全文预览（RichText）还原版本全文
      expect(
        find.text('这是一个大雪纷飞的夜晚，他裹紧了衣领。', findRichText: true),
        findsOneWidget,
      );
      // 差异正文 = 含「他裹紧了衣领」片段的 RichText（Text 内部也是 RichText，需按内容定位）
      final diffRich = tester
          .widgetList<RichText>(find.byType(RichText))
          .firstWhere((r) {
            final buf = StringBuffer();
            r.text.visitChildren((span) {
              if (span is TextSpan && span.text != null) buf.write(span.text);
              return true;
            });
            return buf.toString().contains('他裹紧了衣领');
          }, orElse: () => fail('未找到差异富文本'));
      // 新增段带绿底（successBg），且新增内容完整保留
      var addedText = '';
      diffRich.text.visitChildren((span) {
        if (span is TextSpan &&
            span.text != null &&
            span.style?.backgroundColor == AppColors.successBg) {
          addedText += span.text!;
        }
        return true;
      });
      expect(addedText, '，他裹紧了衣领');
    });

    testWidgets('#84-13 版本与当前一致 → 「与当前内容一致」', (tester) async {
      final repo = AppStateRepository(db);
      await repo.addChapterVersion(chapterId, '这是一个大雪纷飞的夜晚。');

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openTimeMachine(tester);

      // 版本行（编辑器正文与版本同串，find.text 会命中编辑器 EditableText → 限定弹层内）
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('这是一个大雪纷飞的夜晚。'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('与当前内容一致'), findsOneWidget);
      expect(find.text('相对当前内容：新增标绿 · 删除划线'), findsNothing);
    });
  });

  group('批次85：完成度徽标（P2 效率组①）', () {
    /// 编辑器正文 TextField（AppBar 标题也是 TextField，需限定编辑器容器内）
    Finder editorTextField() => editorTextFieldWidget();

    /// 完成度徽标内的文本（AppBar 标题 EditableText 可能与徽标同文 → 限定徽标内）
    Finder badgeText(String label) => find.descendant(
      of: find.byKey(const Key('completionBadge')),
      matching: find.text(label),
    );

    testWidgets('#85-1 未设目标 → 章节体量徽标「短章」+ 纯字数', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 默认 12 字 → 短章徽标 + 「12字」
      expect(badgeText('短章'), findsOneWidget);
      expect(find.text('12字'), findsOneWidget);
    });

    testWidgets('#85-2 设目标 + 未达标 → 徽标显示进度百分比', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await container
          .read(writingStoreProvider(chapterId).notifier)
          .setGoalWords(1000);
      await tester.pumpAndSettle();

      // 输入 650 字 → 徽标 65% + 字数区「650/1,000」
      await tester.enterText(editorTextField(), '雪' * 650);
      await tester.pumpAndSettle();

      expect(badgeText('65%'), findsOneWidget);
      expect(find.text('650/1,000'), findsOneWidget);

      // 收尾：快照/保存残留定时器清理
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('#85-3 达标 → 徽标「已达成」', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 目标 10 字 < 当前 12 字 → 已达成
      await container
          .read(writingStoreProvider(chapterId).notifier)
          .setGoalWords(10);
      await tester.pumpAndSettle();

      expect(badgeText('已达成'), findsOneWidget);
    });

    testWidgets('#85-4 章节体量徽标：中章（3000+ 字）', (tester) async {
      final chRepo = ChapterRepository(db);
      final ch2Id = await chRepo.createChapter(
        manuscriptId,
        title: '中章',
        content: '雪' * 3000,
      );

      await tester.pumpWidget(buildWritingPage(id: ch2Id, msId: manuscriptId));
      // 3000 字大章加载后存在持续排帧（pumpAndSettle 超时）→ 用有限 pump 推进
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(badgeText('中章'), findsOneWidget);
    });

    testWidgets('#85-5 章节体量徽标：长章（10000+ 字）', (tester) async {
      final chRepo = ChapterRepository(db);
      final ch3Id = await chRepo.createChapter(
        manuscriptId,
        title: '长章',
        content: '雪' * 10000,
      );

      await tester.pumpWidget(buildWritingPage(id: ch3Id, msId: manuscriptId));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(badgeText('长章'), findsOneWidget);
    });
  });

  group('批次85-②：行段聚焦（P2 效率组②）', () {
    /// 编辑器正文 TextField（AppBar 标题也是 TextField，需限定编辑器容器内）
    Finder editorTextField() => editorTextFieldWidget();

    test('currentSegmentRange：光标所在段区间', () {
      const text = '第一段。\n第二段。\n第三段。';
      // 光标在第一段（[0,4)，\n 在位置 4）
      expect(currentSegmentRange(text, 2), (start: 0, end: 4));
      // 光标在第二段（段首 5 / 段中 6 / 段尾 8）
      expect(currentSegmentRange(text, 5), (start: 5, end: 9));
      expect(currentSegmentRange(text, 6), (start: 5, end: 9));
      expect(currentSegmentRange(text, 8), (start: 5, end: 9));
      // 光标在第三段
      expect(currentSegmentRange(text, 10), (start: 10, end: 14));
      // 空文本 / 越界
      expect(currentSegmentRange('', 0), (start: 0, end: 0));
      expect(currentSegmentRange(text, -1), (start: 0, end: 4));
      expect(currentSegmentRange(text, 99), (start: 10, end: 14));
    });

    testWidgets('#85-6 排版设置 →「行段聚焦」开关 → 开启 + 控制器同步', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 打开菜单 → 排版设置（批次96-9：行段聚焦开关移入排版设置）
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tapMenuScrolled(tester, '排版设置');
      await tester.pumpAndSettle();

      // 排版设置内：行段聚焦开关默认关
      final sw = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '行段聚焦'),
      );
      expect(sw.value, isFalse);

      // 点击开关 → 开启
      await tester.tap(find.text('行段聚焦'));
      await tester.pumpAndSettle();

      // 开关状态更新 + 控制器已同步（淡化渲染即时生效）+ 编辑器内容不变
      final sw2 = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '行段聚焦'),
      );
      expect(sw2.value, isTrue);
      // ★ 读宿主 controller（见 [hostEditorController]）：行段聚焦淡化是宿主
      //   `FocusAwareEditingController` 的能力（`focusMode` / `buildTextSpan`），
      //   分块模式下块 controller 只是普通 `TextEditingController`。
      final ctrl = hostEditorController(tester);
      expect(ctrl.focusMode, isTrue);
      expect(ctrl.text, '这是一个大雪纷飞的夜晚。');
    });

    testWidgets('#85-7 预置开启 → 排版设置内「行段聚焦」默认开', (tester) async {
      await AppStateRepository(db).setValue('editor_focus_mode', '1');

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tapMenuScrolled(tester, '排版设置');
      await tester.pumpAndSettle();

      final sw = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '行段聚焦'),
      );
      expect(sw.value, isTrue);
    });

    testWidgets('#85-8 开启聚焦 → buildTextSpan 淡化光标段以外内容', (tester) async {
      final chRepo = ChapterRepository(db);
      final multiId = await chRepo.createChapter(
        manuscriptId,
        title: '多段',
        content: '第一段。\n第二段。\n第三段。',
      );
      await tester.pumpWidget(
        buildWritingPage(id: multiId, msId: manuscriptId),
      );
      await tester.pumpAndSettle();

      // ★ 读宿主 controller（见 [hostEditorController]）：行段聚焦淡化是宿主
      //   `FocusAwareEditingController` 的能力（`focusMode` / `buildTextSpan`），
      //   分块模式下块 controller 只是普通 `TextEditingController`。
      final ctrl = hostEditorController(tester);
      ctrl.focusMode = true;
      // 光标在第二段内
      ctrl.selection = const TextSelection.collapsed(offset: 6);
      final span = ctrl.buildTextSpan(
        context: tester.element(editorTextField()),
        style: const TextStyle(color: Colors.black, fontSize: 16),
        withComposing: false,
      );

      final children = span.children!.map((s) => s as TextSpan).toList();
      expect(children.length, 3);
      // 前缀/后缀淡化（alpha 0.32），当前段正常
      expect(children[0].text, '第一段。\n');
      expect(children[0].style?.color, Colors.black.withValues(alpha: 0.32));
      expect(children[1].text, '第二段。');
      expect(children[1].style?.color, isNull);
      expect(children[2].text, '\n第三段。');
      expect(children[2].style?.color, Colors.black.withValues(alpha: 0.32));
    });
  });

  group('批次85-③：快捷短语（P2 效率组③）', () {
    /// 快捷短语弹层内的输入框（编辑器 TextField 也在场，需限定 BottomSheet 内）
    Finder sheetField() => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );

    // ★ 本组的 `Finder editorTextField() => editorTextFieldWidget();` 本地别名已删除：
    //   相关断言切宿主口径（[hostEditorController]）后它零调用点 ⇒ 死代码。
    //   需要控件时直接用顶层 [editorTextFieldWidget]。

    Future<void> openQuickPhrases(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      // 批次96-6：菜单非全屏，「快捷短语」在滚动区外 → 滚动后点击
      await tapMenuScrolled(tester, '快捷短语');
      await tester.pumpAndSettle();
    }

    testWidgets('#85-9 ⋮ 菜单 → 快捷短语 → 弹层打开（标题 + 输入框 + 空态）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openQuickPhrases(tester);

      expect(find.text('快捷短语'), findsOneWidget);
      expect(sheetField(), findsOneWidget);
      expect(find.textContaining('还没有快捷短语'), findsOneWidget);
    });

    testWidgets('#85-10 输入 + 添加 → 列表显示 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openQuickPhrases(tester);

      await tester.enterText(sheetField(), '夜里的风很轻。');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();

      expect(find.text('夜里的风很轻。'), findsOneWidget);
      final list = await AppStateRepository(db).listQuickPhrases();
      expect(list, ['夜里的风很轻。']);
    });

    testWidgets('#85-11 点击短语 → 插入编辑器光标处 + 保存 + 轻提示', (tester) async {
      await AppStateRepository(db).addQuickPhrase('他紧了紧衣领。');

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openQuickPhrases(tester);

      await tester.tap(find.text('他紧了紧衣领。'));
      await tester.pumpAndSettle();

      // 光标默认在文末 → 追加；即时保存到 store
      // ★ 读宿主 controller（整篇真源；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '这是一个大雪纷飞的夜晚。他紧了紧衣领。');
      expect(
        container.read(writingStoreProvider(chapterId).notifier).currentContent,
        '这是一个大雪纷飞的夜晚。他紧了紧衣领。',
      );
      expect(find.text('已插入'), findsOneWidget);
      // 收尾：SnackBar 关闭
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('#85-12 删除短语 → 列表移除 + 落库', (tester) async {
      final repo = AppStateRepository(db);
      await repo.addQuickPhrase('短语一');
      await repo.addQuickPhrase('短语二');

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openQuickPhrases(tester);

      expect(find.text('短语一'), findsOneWidget);
      expect(find.text('短语二'), findsOneWidget);

      // 删除第一条（列表首行）
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();

      expect(find.text('短语一'), findsNothing);
      expect(find.text('短语二'), findsOneWidget);
      expect(await repo.listQuickPhrases(), ['短语二']);
    });
  });

  group('批次85-④：当前文风（P2 教学组④）', () {
    Future<void> openStyleProfile(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      // 批次96-6：菜单非全屏，「当前文风」在滚动区外 → 滚动后点击
      await tapMenuScrolled(tester, '当前文风');
      await tester.pumpAndSettle();
    }

    testWidgets('#85-13 无画像 → 当前文风空态', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openStyleProfile(tester);

      expect(find.text('当前文风'), findsOneWidget);
      expect(find.textContaining('还没有文风画像'), findsOneWidget);
    });

    testWidgets('#85-14 预置画像 → summary + 五维标签 + 置信度', (tester) async {
      // student_model.session_id 外键需先有 session
      final sid = await SessionRepository(db).createBlankSession(title: '文风测试');
      await StudentModelRepository(db).updateStyleProfile(
        sid,
        WritingStyleProfile(
          sensory: SensoryPreference.visual,
          rhythm: RhythmPreference.long,
          narrativeDistance: NarrativeDistance.intimate,
          toneTexture: ToneTexture.poetic,
          structure: StructureInstinct.linear,
          summary: '你擅长用画面推动故事，句子偏长但节奏稳。',
          confidence: 0.85,
          updatedAt: 1754995200,
        ),
      );

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openStyleProfile(tester);

      expect(find.text('你擅长用画面推动故事，句子偏长但节奏稳。'), findsOneWidget);
      // 五维标签
      expect(find.text('视觉型'), findsOneWidget);
      expect(find.text('长句型'), findsOneWidget);
      expect(find.text('贴身型'), findsOneWidget);
      expect(find.text('诗意型'), findsOneWidget);
      expect(find.text('线性型'), findsOneWidget);
      // 置信度 + 更新时间
      expect(find.textContaining('识别置信度 85%'), findsOneWidget);
      expect(find.textContaining('更新于'), findsOneWidget);
    });
  });

  group('批次85-⑤：写作统计（P2 教学组⑤）', () {
    Future<void> openWritingStats(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      // 批次96-6：菜单非全屏，「写作统计」在滚动区外 → 滚动后点击
      await tapMenuScrolled(tester, '写作统计');
      await tester.pumpAndSettle();
    }

    testWidgets('#85-15 无写作记录 → 写作统计空态', (tester) async {
      // 独立 db：不预置任何有字数的章节，确保曲线为空
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final container2 = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db2)],
      );
      addTearDown(() {
        container2.dispose();
        db2.close();
      });
      final msRepo2 = ManuscriptRepository(db2);
      final chRepo2 = ChapterRepository(db2);
      final ms2 = await msRepo2.createManuscript(title: '空作品');
      final ch2 = await chRepo2.createChapter(ms2, title: '空章', content: '');

      await pumpWithContainer(tester, container2, id: ch2);
      await openWritingStats(tester);

      expect(find.text('写作统计'), findsOneWidget);
      expect(find.text('还没有写作记录'), findsOneWidget);
      expect(find.textContaining('多写几天'), findsOneWidget);
    });

    testWidgets('#85-16 有写作记录 → 成长曲线 + 摘要行 + 今天高亮', (tester) async {
      // setUp 已预置章节「这是一个大雪纷飞的夜晚。」（12 字）
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openWritingStats(tester);

      expect(find.text('写作统计'), findsOneWidget);
      // 曲线卡片
      expect(find.text('写作成长曲线'), findsOneWidget);
      // 摘要行：总字数 / 诊断次数 / 活跃天数（限定在曲线卡片内，避免命中 AppBar 字数）
      expect(
        find.descendant(
          of: find.byType(WritingCurveChart),
          matching: find.text('12字'),
        ),
        findsOneWidget,
      );
      // 摘要行 + 图例各有「字数」「诊断」，故各 2 处
      expect(
        find.descendant(
          of: find.byType(WritingCurveChart),
          matching: find.text('字数'),
        ),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byType(WritingCurveChart),
          matching: find.text('诊断'),
        ),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byType(WritingCurveChart),
          matching: find.text('活跃天数'),
        ),
        findsOneWidget,
      );
      // 今天标签
      expect(find.text('今天'), findsOneWidget);
      // 鼓励文案
      expect(find.text('每天进步一点点，成长看得见。'), findsOneWidget);
    });

    testWidgets('#87-3 统计窗口：默认近14天 + 切换近7/30天重新加载', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openWritingStats(tester);

      ChoiceChip chip(int d) =>
          tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '近$d天'));

      // 默认近 14 天选中
      expect(chip(14).selected, isTrue);
      expect(find.text('今天'), findsOneWidget);

      // 切近 7 天
      await tester.tap(find.text('近7天'));
      await tester.pumpAndSettle();
      expect(chip(7).selected, isTrue);
      expect(chip(14).selected, isFalse);
      expect(find.text('今天'), findsOneWidget);

      // 切近 30 天
      await tester.tap(find.text('近30天'));
      await tester.pumpAndSettle();
      expect(chip(30).selected, isTrue);
      expect(find.text('今天'), findsOneWidget);
    });

    testWidgets('#87-3 空态下窗口切换可用', (tester) async {
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final container2 = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db2)],
      );
      addTearDown(() {
        container2.dispose();
        db2.close();
      });
      final msRepo2 = ManuscriptRepository(db2);
      final chRepo2 = ChapterRepository(db2);
      final ms2 = await msRepo2.createManuscript(title: '空作品');
      final ch2 = await chRepo2.createChapter(ms2, title: '空章', content: '');

      await pumpWithContainer(tester, container2, id: ch2);
      await openWritingStats(tester);
      expect(find.text('还没有写作记录'), findsOneWidget);

      await tester.tap(find.text('近7天'));
      await tester.pumpAndSettle();
      expect(find.text('还没有写作记录'), findsOneWidget);
    });
  });

  group('批次85-⑥：智能标点（P2 效率组⑥）', () {
    testWidgets('#85-17 输入「 → 自动补全「」且光标居中', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final editorFinder = editorTextFieldWidget();
      // 编辑器有预置内容，而 enterText 是整段替换 → 先清空，
      // 再输入单个左配对符（等价真实逐字符输入）→ 触发智能补全
      await tester.enterText(editorFinder, '');
      await tester.enterText(editorFinder, '「');
      await tester.pumpAndSettle();

      final controller = tester.widget<TextField>(editorFinder).controller!;
      expect(controller.text, '「」');
      // 光标停在一对引号中间，可继续书写
      expect(controller.selection.baseOffset, 1);
    });

    testWidgets('#85-18 普通输入不受智能标点影响', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final editorFinder = editorTextFieldWidget();
      await tester.tap(editorFinder);
      await tester.enterText(editorFinder, '你好');
      await tester.pumpAndSettle();

      final controller = tester.widget<TextField>(editorFinder).controller!;
      expect(controller.text, '你好');
    });
  });

  group('批次86-①：回收板（P2 工具组①）', () {
    Finder editorFinder() {
      return editorTextFieldWidget();
    }

    Future<void> openRecycleBin(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      // 批次96-6：菜单非全屏，「回收板」在滚动区外 → 滚动后点击
      await tapMenuScrolled(tester, '回收板');
      await tester.pumpAndSettle();
    }

    // ── extractRemovedText 纯函数单测 ──
    test('extractRemovedText：纯删除（中间段）→ 返回被删片段', () {
      expect(extractRemovedText('abcXYZdef', 'abcdef'), 'XYZ');
    });

    test('extractRemovedText：尾部删除 → 返回被删片段', () {
      expect(extractRemovedText('abcdefXYZ', 'abcdef'), 'XYZ');
    });

    test('extractRemovedText：插入 → null', () {
      expect(extractRemovedText('abcdef', 'abcXYZdef'), isNull);
    });

    test('extractRemovedText：替换（增删混合）→ null', () {
      expect(extractRemovedText('abcXYZdef', 'abc123def'), isNull);
    });

    test('extractRemovedText：等长 / 变长 → null', () {
      expect(extractRemovedText('abc', 'abc'), isNull);
      expect(extractRemovedText('abc', 'abcd'), isNull);
    });

    testWidgets('#86-1 ⋮ 菜单 → 回收板 → 弹层打开 + 空态', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      expect(find.text('回收板'), findsOneWidget);
      expect(find.textContaining('回收板是空的'), findsOneWidget);
    });

    testWidgets('#86-2 删除 ≥8 字片段 → 自动入回收板 + 列表可见', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      // 编辑器原文「这是一个大雪纷飞的夜晚。」→ 整段替换为前 2 字（等价删除 10 字）
      await tester.enterText(editor, '这是');
      await tester.pumpAndSettle();

      await openRecycleBin(tester);
      expect(find.text('一个大雪纷飞的夜晚。'), findsOneWidget);
    });

    testWidgets('#86-3 短删除（<8 字）不入回收板', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      // 只删句号（1 字）→ 不足阈值
      await tester.enterText(editor, '这是一个大雪纷飞的夜晚');
      await tester.pumpAndSettle();

      await openRecycleBin(tester);
      expect(find.textContaining('回收板是空的'), findsOneWidget);
    });

    testWidgets('#86-4 点击条目 → 恢复插入光标处 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      await tester.enterText(editor, '这是');
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      await tester.tap(find.text('一个大雪纷飞的夜晚。'));
      await tester.pumpAndSettle();

      final controller = tester.widget<TextField>(editor).controller!;
      expect(controller.text, '这是一个大雪纷飞的夜晚。');
    });

    testWidgets('#86-5 行尾删除 → 条目移除 + 回到空态', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      await tester.enterText(editor, '这是');
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byIcon(Icons.delete_outline),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('回收板是空的'), findsOneWidget);
    });

    testWidgets('#86-6 清空回收板 → 空态', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      await tester.enterText(editor, '这是');
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      await tester.tap(find.byIcon(Icons.delete_sweep_outlined));
      await tester.pumpAndSettle();

      expect(find.textContaining('回收板是空的'), findsOneWidget);
    });
  });

  group('批次86-②：自定义工具栏（P2 工具组②）', () {
    testWidgets('#86-2 预置标点配置 → 标点栏只渲染配置项', (tester) async {
      await AppStateRepository(db).setPunctuationBarConfig(['comma', 'period']);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final bar = find.byType(PunctuationBar);
      expect(
        find.descendant(of: bar, matching: find.text('，')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.text('。')),
        findsOneWidget,
      );
      expect(find.descendant(of: bar, matching: find.text('？')), findsNothing);
    });

    testWidgets('#86-2 未配置 → 标点栏渲染默认 15 项', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final bar = find.byType(PunctuationBar);
      final texts = tester.widgetList<Text>(
        find.descendant(of: bar, matching: find.byType(Text)),
      );
      expect(texts, hasLength(15));
      expect(
        find.descendant(of: bar, matching: find.text('缩进')),
        findsOneWidget,
      );
    });
  });

  group('批次87-②：回收板增强（收尾②）', () {
    Finder editorFinder() {
      return editorTextFieldWidget();
    }

    Future<void> openRecycleBin(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      // 批次96-6：菜单非全屏，「回收板」在滚动区外 → 滚动后点击
      await tapMenuScrolled(tester, '回收板');
      await tester.pumpAndSettle();
    }

    testWidgets('#87-2 恢复即移除开关：默认关 + 切换持久化', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      // 默认关
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

      // 打开开关 → 落库
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(
        await AppStateRepository(db).getRecycleBinRemoveOnRestore(),
        isTrue,
      );

      // 重开弹层 → 开关仍开（用户级持久化）
      Navigator.of(tester.element(find.byType(RecycleBinSheet))).pop();
      await tester.pumpAndSettle();
      await openRecycleBin(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('#87-2 默认关：恢复后条目保留', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      await tester.enterText(editor, '这是');
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      await tester.tap(find.text('一个大雪纷飞的夜晚。'));
      await tester.pumpAndSettle();
      final controller = tester.widget<TextField>(editor).controller!;
      expect(controller.text, '这是一个大雪纷飞的夜晚。');

      // 重开 → 条目仍在（默认保留，可手动删）
      await openRecycleBin(tester);
      expect(find.text('一个大雪纷飞的夜晚。'), findsOneWidget);
    });

    testWidgets('#87-2 开启开关：恢复后条目自动移除', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      await tester.enterText(editor, '这是');
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.text('一个大雪纷飞的夜晚。'));
      await tester.pumpAndSettle();
      final controller = tester.widget<TextField>(editor).controller!;
      expect(controller.text, '这是一个大雪纷飞的夜晚。');

      // 重开 → 空态（条目已随恢复移除）
      await openRecycleBin(tester);
      expect(find.textContaining('回收板是空的'), findsOneWidget);
    });

    testWidgets('#87-2 超龄条目自动清理（30 天）', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await AppStateRepository(db).setValue(
        'recycle_bin',
        jsonEncode([
          {'content': '三十天前的旧草稿', 'deletedAt': now - 31 * 24 * 3600},
          {'content': '刚删的新片段', 'deletedAt': now},
        ]),
      );
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await openRecycleBin(tester);

      expect(find.text('刚删的新片段'), findsOneWidget);
      expect(find.text('三十天前的旧草稿'), findsNothing);
    });
  });

  group('批次87-④：低成本小项打包（收尾④）', () {
    Finder editorFinder() {
      return editorTextFieldWidget();
    }

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
    }

    /// 打开 ⋮ 菜单并点击指定菜单项（先滚到可见）
    /// P1 重裁：先按 `menuTabOf` 切到该项所属 tab（未登记项保持默认 tab）。
    Future<void> tapMenuText(WidgetTester tester, String text) async {
      await openMenu(tester);
      final tab = menuTabOf[text];
      if (tab != null && tab != '写作工具') {
        await tester.tap(find.text(tab).first);
        await tester.pumpAndSettle();
      }
      final target = find.text(text);
      await tester.scrollUntilVisible(
        target,
        80,
        scrollable: find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> openOutline(WidgetTester tester) async {
      await tapMenuText(tester, '大纲');
    }

    // ── A 智能标点开关 ──
    testWidgets('#87-4 智能标点开关：默认开 + 关闭落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      // 批次96-9：智能标点开关移入排版设置
      await tapMenuScrolled(tester, '排版设置');
      await tester.pumpAndSettle();

      // 智能标点开关默认开
      final sw = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '智能标点'),
      );
      expect(sw.value, isTrue);

      // 点击关闭 → 落库 + 开关状态更新
      await tester.tap(find.text('智能标点'));
      await tester.pumpAndSettle();
      expect(
        await AppStateRepository(db).getSmartPunctuationEnabled(),
        isFalse,
      );
      final sw2 = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '智能标点'),
      );
      expect(sw2.value, isFalse);
    });

    testWidgets('#87-4 关闭智能标点后：输入「不再自动补全', (tester) async {
      await AppStateRepository(db).setSmartPunctuationEnabled(false);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      final editor = editorFinder();
      await tester.enterText(editor, '');
      await tester.enterText(editor, '「');
      await tester.pumpAndSettle();
      final controller = tester.widget<TextField>(editor).controller!;
      expect(controller.text, '「', reason: '关闭后输入左符不自动补右符');
    });

    // ── C 版本差异角标 ──
    test('diffCounts：新增 → (n,0)；删除 → (0,n)；相同 → (0,0)', () {
      expect(diffCounts('你好', '你好世界'), (2, 0));
      expect(diffCounts('你好世界', '你好'), (0, 2));
      expect(diffCounts('你好', '你好'), (0, 0));
    });

    testWidgets('#87-4 版本列表行显示差异角标', (tester) async {
      final repo = AppStateRepository(db);
      // 版本一相对当前（当前=初始正文「这是一个大雪纷飞的夜晚。」）新增「，雪很大」
      // （字符级 LCS 把句号匹配为 same）→ +4
      await repo.addChapterVersion(chapterId, '这是一个大雪纷飞的夜晚，雪很大。');
      // 版本二与当前一致 → 无角标
      await repo.addChapterVersion(chapterId, '这是一个大雪纷飞的夜晚。');

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await tapMenuText(tester, '版本时光机');

      expect(find.text('+4'), findsOneWidget);
    });

    // ── D 大纲抽屉快速确认/拒绝 ──
    testWidgets('#87-4 大纲抽屉快速确认实体 + 拒绝印象', (tester) async {
      final repo = OutlineRepository(db);
      await repo.insertEntity(
        manuscriptId: manuscriptId,
        entityType: 'character',
        entityKey: '林晚',
      );
      final entities = await repo.listEntities(manuscriptId);
      final linwan = entities.firstWhere((e) => e.entityKey == '林晚');
      await repo.insertImpression(
        entityId: linwan.id,
        impression: '怕黑',
        sourceChapterNo: 1,
      );

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();
      await openOutline(tester);

      // pending 实体「确认」 + pending 印象「确认/拒绝」→ 2 个待确认 + 1 个拒绝
      expect(find.text('待确认'), findsNWidgets(2));
      expect(find.text('拒绝'), findsOneWidget);

      // 拒绝印象 → 印象消失（实体确认按钮仍在）
      await tester.tap(find.text('拒绝'));
      await tester.pumpAndSettle();
      expect(find.text('怕黑'), findsNothing);
      expect(find.text('待确认'), findsOneWidget);
      expect(find.text('已拒绝这条梗概'), findsOneWidget);

      // 确认实体 → 实体待确认消失（active 实体仍在）
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(find.text('待确认'), findsNothing);
      expect(find.text('林晚'), findsOneWidget);
    });
  });

  group('批次88-2：对话按钮（FAB 可拖动/隐藏）', () {
    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
    }

    /// 打开 ⋮ 菜单并点击指定菜单项（先滚动到可见）
    /// P1 重裁：先按 `menuTabOf` 切到该项所属 tab（未登记项保持默认 tab）。
    Future<void> tapMenuText(WidgetTester tester, String text) async {
      await openMenu(tester);
      final tab = menuTabOf[text];
      if (tab != null && tab != '写作工具') {
        await tester.tap(find.text(tab).first);
        await tester.pumpAndSettle();
      }
      final target = find.text(text);
      await tester.scrollUntilVisible(
        target,
        80,
        scrollable: find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    testWidgets('#88-2 排版设置「显示对话按钮」→ 关闭隐藏 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 默认显示 FAB
      expect(find.byKey(const Key('aiChatFab')), findsOneWidget);

      // 批次96-9：对话按钮开关移入排版设置
      await tapMenuScrolled(tester, '排版设置');
      await tester.pumpAndSettle();

      // 显示对话按钮开关默认开
      final sw = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '显示对话按钮'),
      );
      expect(sw.value, isTrue);

      // 开关在弹层滚动区外 → 先滚动到可见再点击
      await tester.ensureVisible(find.text('显示对话按钮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('显示对话按钮'));
      await tester.pumpAndSettle();
      expect(await AppStateRepository(db).getFabVisible(), isFalse);
      expect(find.byKey(const Key('aiChatFab')), findsNothing);
      final sw2 = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '显示对话按钮'),
      );
      expect(sw2.value, isFalse);
    });

    testWidgets('#88-2 预置隐藏 → 页面无 FAB；排版设置「显示对话按钮」→ 恢复', (tester) async {
      await AppStateRepository(db).setFabVisible(false);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('aiChatFab')), findsNothing);

      // 批次96-9：对话按钮开关移入排版设置
      await tapMenuScrolled(tester, '排版设置');
      await tester.pumpAndSettle();

      // 显示对话按钮开关默认关
      final sw = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '显示对话按钮'),
      );
      expect(sw.value, isFalse);

      // 开关在弹层滚动区外 → 先滚动到可见再点击
      await tester.ensureVisible(find.text('显示对话按钮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('显示对话按钮'));
      await tester.pumpAndSettle();
      expect(await AppStateRepository(db).getFabVisible(), isTrue);
      expect(find.byKey(const Key('aiChatFab')), findsOneWidget);
    });

    testWidgets('#88-2 长按拖动 FAB → 位置变化 + 落库 fab_position', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final fabFinder = find.byKey(const Key('aiChatFab'));
      final before = tester.getTopLeft(fabFinder);

      // 长按 500ms 后拖动
      final gesture = await tester.startGesture(tester.getCenter(fabFinder));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 60));
      await gesture.moveBy(const Offset(-80, -120));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      final after = tester.getTopLeft(fabFinder);
      expect(after.dx, lessThan(before.dx), reason: 'FAB 应向左移动');
      expect(after.dy, lessThan(before.dy), reason: 'FAB 应向上移动');
      // 松手已持久化位置（saved 为 body 内局部坐标，与渲染 Positioned 参数一致）
      final saved = await AppStateRepository(db).getFabPosition();
      expect(saved, isNotNull);
      final positioned = tester.widget<Positioned>(
        find.ancestor(of: fabFinder, matching: find.byType(Positioned)).first,
      );
      expect(positioned.left, closeTo(saved!.dx, 1));
      expect(positioned.top, closeTo(saved.dy, 1));
    });

    testWidgets('#88-2 排版设置「恢复右下角位置」→ 清持久化 + FAB 回默认角', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final fabFinder = find.byKey(const Key('aiChatFab'));
      final defaultPos = tester.getTopLeft(fabFinder);

      // 先拖动换位
      final gesture = await tester.startGesture(tester.getCenter(fabFinder));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 60));
      await gesture.moveBy(const Offset(-100, -100));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(fabFinder), isNot(defaultPos));

      // 排版设置 → 恢复右下角位置（弹层较长，先滚动到可见）
      await tapMenuText(tester, '排版设置');
      final resetBtn = find.text('恢复右下角位置');
      await tester.scrollUntilVisible(
        resetBtn,
        80,
        scrollable: find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(fabFinder), defaultPos);
      expect(await AppStateRepository(db).getFabPosition(), isNull);
    });
  });

  group('批次88-4：段落格式（自动首行缩进 / 段间空行）', () {
    // 批次90：editorContainer 内有标题+正文两个 TextField → 正文用专用 key 定位
    Finder editorFinder() => editorTextFieldWidget();

    /// 打开排版设置弹层（菜单滚动 + 弹层内滚动到指定文本可见）
    Future<void> openSettings(WidgetTester tester, String label) async {
      await tapMenuScrolled(tester, '排版设置');
      final target = find.text(label);
      await tester.scrollUntilVisible(
        target,
        80,
        scrollable: find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }

    testWidgets('#88-4 默认缩进开：回车自动补两格缩进', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.enterText(editorFinder(), '第一段。\n');
      await tester.pumpAndSettle();

      // ★ 读宿主 controller（整篇真源，含块间 `\n`；见 [hostEditorController]）
      //   分块模式下 `editorFinder()` 命中的是**首块**的 TextField，其 controller
      //   不含块间换行 —— 换行只存在于 `_emitValue` 的拼接串（block_editable_view.dart:274-278）。
      expect(hostEditorController(tester).text, '第一段。\n\u3000\u3000');
    });

    testWidgets('#88-4 关闭缩进开关 → 回车不补 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await openSettings(tester, '自动首行缩进');
      await tester.tap(find.text('自动首行缩进'));
      await tester.pumpAndSettle();
      expect(
        await AppStateRepository(db).getValue('editor_indent_paragraph'),
        '0',
      );
      // 关闭弹层后回车不再补缩进
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();

      await tester.enterText(editorFinder(), '第一段。\n');
      await tester.pumpAndSettle();
      // ★ 读宿主 controller（整篇真源，含块间 `\n`；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '第一段。\n');
    });

    testWidgets('#88-4 开启段间空行 → 回车补空行 + 缩进 + 落库', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await openSettings(tester, '段间空行');
      await tester.tap(find.text('段间空行'));
      await tester.pumpAndSettle();
      expect(await AppStateRepository(db).getValue('editor_blank_line'), '1');
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();

      await tester.enterText(editorFinder(), '第一段。\n');
      await tester.pumpAndSettle();
      // ★ 读宿主 controller（整篇真源，含块间 `\n`；见 [hostEditorController]）
      //   段间空行开 ⇒ `_splitAtFirstNewline` 额外插入一个**空块**
      //   （block_editable_view.dart:259-261），三块以 `\n` 拼接 ⇒ **两个**块间换行。
      //   块 controller 自身永远看不到第二个 `\n`。
      expect(hostEditorController(tester).text, '第一段。\n\n\u3000\u3000');
    });

    testWidgets('#88-4 排版设置「应用到全文」：移除全文缩进 + 落库', (tester) async {
      // ★ 2026-10-07 夹具订正：原预置是 `enterText(editorFinder(), '一段。\n')`
      //   后再 `enterText(..., '一段。\n\u3000\u3000二段。')`，即**把多行整串塞进
      //   「首块那一个 TextField」**——这是生产**不可达**的写法（外部整串写入一律走
      //   `pushBlockEditorText → applyExternalText → _resetBlocks` 整块重建）。
      //   该写法下 `_splitAtFirstNewline`（block_editable_view.dart:239）只在首个
      //   `\n` 处拆左右两块、**不清理此前已存在的兄弟块** ⇒ 第一步残留的缩进块存活，
      //   「应用到全文」去掉缩进后得到 `'一段。\n二段。\n'`（多一个块间换行）。
      //   ⇒ 改为生产可达预置：建章时直接给两段内容（与 #96-8 同形）。
      final chRepo = ChapterRepository(db);
      final twoParaId = await chRepo.createChapter(
        manuscriptId,
        title: '两段章',
        content: '一段。\n\u3000\u3000二段。',
      );
      await tester.pumpWidget(
        buildWritingPage(id: twoParaId, msId: manuscriptId),
      );
      await tester.pumpAndSettle();

      // 关闭缩进开关 → 应用到全文 → 全文移除缩进
      await openSettings(tester, '自动首行缩进');
      await tester.tap(find.text('自动首行缩进'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('应用到全文'),
        80,
        scrollable: find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('应用到全文'));
      await tester.pumpAndSettle();

      // ★ 读宿主 controller（整篇真源，含块间 `\n`；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '一段。\n二段。');
      expect(find.text('已应用到全文'), findsOneWidget);
      // 落库（★ 查 twoParaId 而非全局 setUp 的 chapterId —— 预置已改为新建章，
      //   若仍查 chapterId 则断言的是另一章内容，绿了也验不到任何东西）
      final chapter = await chRepo.getChapter(twoParaId);
      expect(chapter?.content, '一段。\n二段。');
    });
  });

  group('批次91：编辑器P0双bug（保存debounce / 撤销历史解绑 / 标点栏undo-redo）', () {
    Finder editorFinder() => editorTextFieldWidget();

    testWidgets('#91-1 输入后 300ms 合并保存：窗口内不落库、到期落库一次', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 输入内容（300ms 合并窗口内）
      await tester.enterText(editorFinder(), '合并保存内容');
      await tester.pump(const Duration(milliseconds: 100));

      // 窗口未到 → DB 未更新
      var chapter = await ChapterRepository(db).getChapter(chapterId);
      expect(chapter?.content, '这是一个大雪纷飞的夜晚。');

      // 等待 300ms debounce 到期 → 落库
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      chapter = await ChapterRepository(db).getChapter(chapterId);
      expect(chapter?.content, '合并保存内容');

      // 收尾：清历史 debounce timer（1.5s）
      await tester.pump(const Duration(milliseconds: 1600));
    });

    testWidgets('#91-3 标点栏撤销图标 → 回退内容（撤销栈与保存独立）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 输入新内容 → 停 1.5s 落历史点
      await tester.enterText(editorFinder(), '新内容');
      await tester.pump(const Duration(milliseconds: 1600));

      // 标点栏撤销图标（AppBar 也有同图标 → 限定在 PunctuationBar 内）
      final undoInBar = find.descendant(
        of: find.byType(PunctuationBar),
        matching: find.byIcon(Icons.undo),
      );
      expect(undoInBar, findsOneWidget);
      await tester.tap(undoInBar);
      await tester.pump();

      // ★ 读宿主 controller（整篇真源；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '这是一个大雪纷飞的夜晚。');
    });

    testWidgets('#91-3 标点栏重做图标 → 恢复被撤销的内容', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.enterText(editorFinder(), '可重做的内容');
      await tester.pump(const Duration(milliseconds: 1600));

      final bar = find.byType(PunctuationBar);
      // 先撤销再重做
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.undo)),
      );
      await tester.pump();
      // ★ 读宿主 controller（整篇真源；见 [hostEditorController]）
      expect(hostEditorController(tester).text, '这是一个大雪纷飞的夜晚。');

      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.redo)),
      );
      await tester.pump();
      expect(hostEditorController(tester).text, '可重做的内容');
    });

    testWidgets('#91-5 撤销/重做不可用时标点栏置灰（canUndo/canRedo 接线）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 初始无历史 ⇒ 标点栏 canUndo/canRedo 均 false（旧行为：常驻可点、无禁用态）
      var bar = tester.widget<PunctuationBar>(find.byType(PunctuationBar));
      expect(bar.canUndo, isFalse, reason: 'canUndo 未接线 ⇒ 默认 true，本断言必红');
      expect(bar.canRedo, isFalse);

      // 编辑并停 1.5s 落历史点 ⇒ canUndo 变 true
      await tester.enterText(editorFinder(), '可撤销内容');
      await tester.pump(const Duration(milliseconds: 1600));
      bar = tester.widget<PunctuationBar>(find.byType(PunctuationBar));
      expect(bar.canUndo, isTrue, reason: '有历史后撤销按钮应恢复可用');
    });

    testWidgets('#91-6 撤销后光标恢复到快照位置（不再扔到文末）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();
      await tester.showKeyboard(editorFinder());

      // 第 1 段：在「中间」写完，光标停在 2（不是文末，才能区分文末回退）
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'abcdef',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1600)); // 提交点 1（光标=2）

      // 第 2 段：光标挪到 3 继续写
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'abXcdef',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1600)); // 提交点 2

      await tester.tap(
        find.descendant(
          of: find.byType(PunctuationBar),
          matching: find.byIcon(Icons.undo),
        ),
      );
      await tester.pump();

      final controller = hostEditorController(tester);
      expect(controller.text, 'abcdef');
      expect(controller.selection.isValid, isTrue);
      expect(
        controller.selection.baseOffset,
        2,
        reason: '应恢复快照光标 2；旧实现 controller.text= 会把光标落到文末 6（本断言必红）',
      );
    });

    testWidgets('#91-4 无效选区点击标点 → 不 RangeError，插入末尾', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 构造无效选区（ed-p2-3 防御场景：offset 为负 → selection.isValid false）
      // ★ 写宿主 controller（整篇真源；见 [hostEditorController]）：
      //   分块模式下块 controller 只是某一个块，而标点插入读的是宿主。
      final controller = hostEditorController(tester);
      controller.value = const TextEditingValue(
        text: '正文内容',
        selection: TextSelection.collapsed(offset: -1),
      );
      await tester.pump();

      // 点击标点 → 不抛 RangeError，插入到文本末尾
      await tester.tap(find.text('，'));
      await tester.pump();

      expect(hostEditorController(tester).text, '正文内容，');

      // 收尾：清保存/历史 timer
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
    });
  });

  group('批次94-4：暗夜编辑器背景联动取反', () {
    testWidgets('#94-4 暗夜背景 → AppBar 底色/标点栏取反', (tester) async {
      // 预置暗夜背景（用户级持久化，跨章节生效）
      await AppStateRepository(db).setValue('editor_background', 'dark');
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 编辑器容器背景（既有 #82-2 断言，保持）
      // ★ 2026-09-22（批次 M1）：值随编辑器轴改走 `AppPalette.dark.paper`；
      //   判据改为**引用 palette 令牌**而非字面量（见 #82-2 同处说明）。
      final editor = tester.widget<Container>(
        find.byKey(const Key('editorContainer')),
      );
      expect(editor.color, editorPaletteFor(editorBgDark).paper);

      // AppBar 底色取反（暗夜 ⇒ 该 palette 的 editorDarkSurface）
      final appBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(
        appBar.backgroundColor,
        editorPaletteFor(editorBgDark).editorDarkSurface,
        reason: '暗夜 AppBar 底色应取自编辑器轴 palette 的 editorDarkSurface',
      );

      // 标点栏容器底色取反（暗夜 ⇒ 该 palette 的 editorDarkPanel）
      final punctContainer = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(PunctuationBar),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        punctContainer.color,
        editorPaletteFor(editorBgDark).editorDarkPanel,
        reason: '暗夜标点栏底色应取自编辑器轴 palette 的 editorDarkPanel',
      );

      // 标点文字色取反（浅色 ⇒ 该 palette 的 editorDarkText）
      final commaText = tester.widget<Text>(find.text('，'));
      expect(
        commaText.style?.color,
        editorPaletteFor(editorBgDark).editorDarkText,
        reason: '暗夜标点文字色应取自编辑器轴 palette 的 editorDarkText',
      );
    });

    testWidgets('#94-4 亮色背景（默认米纸）→ 周边保持亮色令牌不变', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // ★ 2026-09-22（批次 M1）：判据由 `AppColors.background` 改为
      //   编辑器轴所选 palette（米纸 ⇒ AppPalette.light）的 background —— 同源化。
      final lightAxis = editorPaletteFor(editorBgPaper);
      final appBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(appBar.backgroundColor, lightAxis.background);

      final punctContainer = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(PunctuationBar),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(punctContainer.color, lightAxis.background);
    });
  });

  // ★ 2026-09-22（批次 M5）：「跟随主题」预设端到端 —— 本批的**核心行为**。
  //
  // 为何必须有这一组：上面的「对比度护栏」只证 `editorPaletteFor` 的纯函数行为；
  // 而本批真正的缺陷是「**接线**没到位」—— 若某个消费点忘了把 `globalIsDark`
  // 传下去，纯函数测试照样全绿，而设备上编辑器依旧亮底。故这里走**真实 widget**
  // 渲染路径（真 MaterialApp + buildDarkTheme），断言渲染结果。
  group('批次M5：编辑器「跟随主题」预设', () {
    testWidgets('#M5-1 全局暗 + 跟随主题 → 编辑器底色/字色为暗色（缺陷修复点）', (tester) async {
      // 显式预置 auto（而非依赖默认值）—— 使本用例只测「跟随」行为，
      // 不把「默认值是否正确」混进来（后者由 #M5-3 单独钉）。
      await AppStateRepository(db).setValue('editor_background', editorBgAuto);

      await tester.pumpWidget(buildWritingPage(theme: buildDarkTheme()));
      await tester.pumpAndSettle();

      final editor = tester.widget<Container>(
        find.byKey(const Key('editorContainer')),
      );
      // 底：应为暗色 paper（而非修复前的亮羊皮纸 0xFFF5F1E8）
      expect(
        editor.color,
        editorPaletteFor(editorBgAuto, globalIsDark: true).paper,
        reason: '全局暗 + 跟随主题 ⇒ 编辑器底应翻暗',
      );
      expect(
        editor.color,
        isNot(editorPaletteFor(editorBgPaper).paper),
        reason: '若仍等于米纸底 ⇒ 本缺陷未修复（这正是修复前的实测表现）',
      );

      // 字：应为浅色 textInk（与暗底成对，保证可读）
      final field = tester.widget<TextField>(editorTextFieldWidget());
      expect(
        field.style?.color,
        editorPaletteFor(editorBgAuto, globalIsDark: true).textInk,
      );

      // AppBar 前景亦须成对翻暗（R4 不变式：仍走 editorPaletteFor，不吃 context.palette）
      expect(
        editorPaletteFor(editorBgAuto, globalIsDark: true).textPrimary,
        isNot(editorPaletteFor(editorBgAuto, globalIsDark: false).textPrimary),
        reason: 'auto 预设的 AppBar 前景在两种全局主题下必须是不同色，否则未跟随',
      );
    });

    testWidgets('#M5-2 全局亮 + 跟随主题 → 与米纸预设渲染结果一致', (tester) async {
      await AppStateRepository(db).setValue('editor_background', editorBgAuto);
      await tester.pumpWidget(buildWritingPage(theme: buildAppTheme()));
      await tester.pumpAndSettle();

      final autoEditor = tester.widget<Container>(
        find.byKey(const Key('editorContainer')),
      );
      expect(autoEditor.color, editorPaletteFor(editorBgPaper).paper);
    });

    testWidgets('#M5-3 新用户默认预设为「跟随主题」', (tester) async {
      // 不预置任何 app_state —— 模拟全新用户
      await tester.pumpWidget(buildWritingPage(theme: buildDarkTheme()));
      await tester.pumpAndSettle();

      final editor = tester.widget<Container>(
        find.byKey(const Key('editorContainer')),
      );
      expect(
        editor.color,
        editorPaletteFor(editorBgAuto, globalIsDark: true).paper,
        reason: '新用户默认应为「跟随主题」，故全局暗下编辑器须翻暗',
      );
    });

    testWidgets('#M5-4 显式选「米纸」→ 全局暗仍保持米纸（R4 不变式，不被本批推翻）', (tester) async {
      await AppStateRepository(db).setValue('editor_background', editorBgPaper);
      await tester.pumpWidget(buildWritingPage(theme: buildDarkTheme()));
      await tester.pumpAndSettle();

      final editor = tester.widget<Container>(
        find.byKey(const Key('editorContainer')),
      );
      expect(
        editor.color,
        editorPaletteFor(editorBgPaper).paper,
        reason: '用户显式选米纸 ⇒ 必须尊重其选择，不随全局主题翻（R4 独立预设裁定）',
      );
    });
  });

  group('批次95-3：标题→正文焦点切换', () {
    testWidgets('#95-3 键盘「下一项」→ 聚焦正文', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 聚焦标题
      await tester.tap(find.byKey(const Key('chapterTitleField')));
      await tester.pumpAndSettle();

      // 键盘「下一项」动作 → onSubmitted 聚焦正文
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();

      final contentField = tester.widget<TextField>(editorTextFieldWidget());
      expect(contentField.focusNode?.hasFocus, isTrue);
    });
  });

  group('批次95-4：写作页面包屑', () {
    testWidgets('#95-4 卷内章节 → AppBar 显示「卷名 · 章名」', (tester) async {
      final volRepo = VolumeRepository(db);
      final v1 = await volRepo.createVolume(manuscriptId, title: '第一卷');
      await volRepo.setChapterVolume(chapterId, v1);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      expect(find.text('第一卷 · 第一章：启程'), findsOneWidget);
    });

    testWidgets('#95-4 未分卷 → 面包屑仅章名', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      // AppBar 面包屑 + 标题大区块 = 2 处
      expect(find.text('第一章：启程'), findsNWidgets(2));
    });
  });

  group('N4-1：面包屑提级为章节切换一级入口', () {
    testWidgets('#N4-1 点击面包屑 → 章节树抽屉打开（1 击，不经 ⋮）', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      // 前置：改造前面包屑是纯 Text（不可点）；现须为可点区且命中区 ≥48dp
      final target = find.byKey(WritingPageBreadcrumb.tapTargetKey);
      expect(target, findsOneWidget);
      expect(tester.getSize(target).height, greaterThanOrEqualTo(48));

      // 命中区与 leading 返回键不重叠（title 起点在 leading 之后）
      final backRect = tester.getRect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
      );
      final targetRect = tester.getRect(target);
      expect(targetRect.left, greaterThanOrEqualTo(backRect.right));

      // 1 击即达（改造前须 ⋮ →「章节列表」2 击）
      await tester.tap(target);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('章节列表')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text('第一章：启程')),
        findsOneWidget,
      );
      // 既有 ⋮ 入口保留（本批是新增更快路径，不是替换）
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
    });

    testWidgets('#N4-1 未分卷（volumeId 为 null）→ 面包屑同样可点', (tester) async {
      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      // 未分卷 ⇒ 面包屑仅章名，但 manuscriptId 仍在 ⇒ 必须同样可点（行为一致）
      expect(find.text('第一章：启程'), findsNWidgets(2));
      await tester.tap(find.byKey(WritingPageBreadcrumb.tapTargetKey));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsOneWidget);
    });

    testWidgets('#N4-1 无 manuscriptId → 提示且不打开抽屉、不崩（负例）', (tester) async {
      // 章节不存在 ⇒ 加载失败 ⇒ resolvedManuscriptId 反查亦无源（null）
      await tester.pumpWidget(buildWritingPage(id: '__missing__'));
      await tester.pumpAndSettle();

      // 面包屑不随 body 三态消失（AppBar 恒定渲染）
      final target = find.byKey(WritingPageBreadcrumb.tapTargetKey);
      expect(target, findsOneWidget);

      await tester.tap(target);
      await tester.pumpAndSettle();

      // 不静默失败：给出与既有范式一致的提示，且不打开空抽屉
      expect(find.text('章节加载中，请稍后再试'), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
    });
  });

  group('批次95-2：窄屏 AI 面板响应式', () {
    testWidgets('#95-2 窄屏(<600dp) → 底部抽屉覆盖 + 正文仍可见', (tester) async {
      // 逻辑视口 400x800（devicePixelRatio 3 → 物理 1200x2400）
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      // 预创建会话（面板 _initSession 复用，避免空 manuscript_id 外键失败）
      await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(manuscriptId, chapterId);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('aiChatFab')));
      await tester.pumpAndSettle();

      expect(find.byType(WritingCoachPanel), findsOneWidget);
      // 正文编辑器仍在（覆盖而非替换）
      expect(editorTextFieldWidget(), findsOneWidget);
      // 面板铺满屏宽（底部抽屉而非 280px 侧栏）
      final panelSize = tester.getSize(find.byType(WritingCoachPanel));
      expect(panelSize.width, 400);
    });

    testWidgets('#95-2 宽屏(≥600dp) → 保持 Row 并排侧栏', (tester) async {
      // 默认逻辑视口 800x600 → 宽屏路径
      await SessionRepository(
        db,
      ).getOrCreateSessionForChapter(manuscriptId, chapterId);

      await tester.pumpWidget(buildWritingPage(msId: manuscriptId));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('aiChatFab')));
      await tester.pumpAndSettle();

      expect(find.byType(WritingCoachPanel), findsOneWidget);
      // 侧栏宽 = (800*0.55).clamp(280,480) = 440（浮点容差）
      final panelSize = tester.getSize(find.byType(WritingCoachPanel));
      expect(panelSize.width, closeTo(440, 0.5));
      // 正文右边缘 ≤ 面板左边缘（Row 并排，正文不被覆盖）
      final contentRect = tester.getRect(editorTextFieldWidget());
      final panelRect = tester.getRect(find.byType(WritingCoachPanel));
      expect(contentRect.right, lessThanOrEqualTo(panelRect.left + 1));
    });
  });

  group('2026-11-22：系统选择菜单统一（复制/粘贴/引用诊断）', () {
    // 旧「批次95-1 划词菜单跟随选区」组测的是已移除的 WritingSelectionMenu
    // overlay 手写定位逻辑（_computeSelectionMenuPos）。2026-11-22 改为
    // TextField.contextMenuBuilder + AdaptiveTextSelectionToolbar——位置由
    // Flutter 框架用 contextMenuAnchors 自动计算并避让键盘，不再有手写位置可测。
    // 新判据落在：writing_selection_context_menu_test.dart（菜单项纯函数）
    // + 本组（长按弹出 / 项完整 / 长文本不溢出屏幕）。

    Finder contentEditable() => find.descendant(
      of: find.byKey(const Key('chapterContentField')),
      matching: find.byType(EditableText),
    );

    testWidgets('长按正文 → 系统菜单弹出且项完整', (tester) async {
      // 2026-12-02：标题即「项完整」⇒ 必须在真机竖屏窄宽下跑，否则默认 800×600
      // 画布上 6 项全放得下，任何「项不完整（被折进 ⋮）」都不会被发现。
      // 见 [useSelectionMenuNarrowViewport]。
      useSelectionMenuNarrowViewport(tester);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(const Key('chapterContentField')));
      await tester.pumpAndSettle();

      expect(find.text('引用诊断'), findsOneWidget);
      expect(find.text('存入设定库'), findsOneWidget);
    });

    testWidgets('长文本下长按 → 菜单仍弹出（分块编辑器多块场景）', (tester) async {
      // 2026-12-02：断言对象是「菜单项可见」⇒ 与宽度相关，同样走窄视口
      // （见 [useSelectionMenuNarrowViewport]）。多块接线本身不受宽度影响。
      useSelectionMenuNarrowViewport(tester);
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // 灌入长文本（触发分块编辑器多块渲染），长按仍应弹出统一菜单。
      // 菜单的屏幕避让由 AdaptiveTextSelectionToolbar 框架层保证（contextMenuAnchors），
      // 不在本仓测试范围；这里守的是「多块下 contextMenuBuilder 每块都生效」。
      final editable = tester.state<EditableTextState>(contentEditable());
      final longText = List.filled(40, '霜叶红于二月花，秋风起时满林金。').join();
      editable.updateEditingValue(TextEditingValue(text: longText));
      await tester.pump();

      // 长按首块（chapterContentField key 挂在首块）。
      // ★ 窄视口下**不能**用 `longPress(finder)`：该 finder 命中的是整块渲染盒，
      //   640 字在 320dp 宽下折行极多 ⇒ 盒子中心落到视口外
      //   （实测 `Offset(160.0, 778.0)` 超出 320×600 渲染树，日志
      //   `would not hit test … is outside the bounds of the root of the render tree`），
      //   长按不到任何控件 ⇒ 菜单不弹 ⇒ **假红**。
      //   ⇒ 落点改为「首块可见区域内的一个点」：同一控件、同一次手势，只换落点。
      final fieldTopLeft = tester.getTopLeft(
        find.byKey(const Key('chapterContentField')),
      );
      await tester.longPressAt(fieldTopLeft + const Offset(24, 16));
      await tester.pumpAndSettle();

      expect(find.text('引用诊断'), findsWidgets);
    });
  });

  group('批次96-7：菜单拖拽调整篇幅', () {
    testWidgets('#96-7 打开菜单读记忆高度 + 拖拽后落库', (tester) async {
      final repo = AppStateRepository(db);
      await repo.setEditorMenuHeight(0.70);

      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();

      // 初始高度 = 记忆值 0.70（用户级持久化生效）
      final dss = tester.widget<DraggableScrollableSheet>(
        find.byType(DraggableScrollableSheet),
      );
      expect(dss.initialChildSize, closeTo(0.70, 0.001));

      // 连续上推拖拽 → 高度变化 + 落库
      final scrollable = find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      for (var i = 0; i < 8; i++) {
        await tester.drag(scrollable, const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      final saved = await repo.getEditorMenuHeight();
      expect(saved, inInclusiveRange(0.30, 0.85));
      // 拖拽后高度吸附到档位，不再是初始 0.70
      expect(saved, isNot(closeTo(0.70, 0.01)));
    });

    testWidgets('#96-7 未设置时默认 0.55', (tester) async {
      expect(
        await AppStateRepository(db).getEditorMenuHeight(),
        closeTo(0.55, 0.001),
      );
    });
  });

  group('批次96-8：一键排版（原记灵感位置，参考百灵布局）', () {
    testWidgets('#96-8 AppBar 一键排版 → 按开关批量排版全文 + 落库', (tester) async {
      final chRepo = ChapterRepository(db);
      final id = await chRepo.createChapter(
        manuscriptId,
        title: '排版章',
        content: '第一段。\n第二段。',
      );
      await tester.pumpWidget(buildWritingPage(id: id, msId: manuscriptId));
      await tester.pumpAndSettle();

      // AppBar 一键排版按钮（原「记灵感」位置）
      expect(find.byIcon(Icons.format_align_left), findsOneWidget);
      expect(find.byIcon(Icons.lightbulb_outline), findsNothing);
      await tester.tap(find.byIcon(Icons.format_align_left));
      await tester.pumpAndSettle();

      // 默认开关（首行缩进开/段间空行关）：每段补两个全角空格
      // ★ 读宿主 controller（整篇真源，含块间 `\n`；见 [hostEditorController]）
      //   排版后两块 → 块 controller 只含单块，永远看不到块间那个 `\n`。
      expect(
        hostEditorController(tester).text,
        '\u3000\u3000第一段。\n\u3000\u3000第二段。',
      );
      expect(find.text('已应用到全文'), findsOneWidget);
      // 已落库
      final saved = await chRepo.getChapter(id);
      expect(saved!.content, '\u3000\u3000第一段。\n\u3000\u3000第二段。');

      // 再点 → 已是当前段落格式（无重复排版）
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.format_align_left));
      await tester.pumpAndSettle();
      expect(find.text('全文已是当前段落格式'), findsOneWidget);
    });
  });

  group('P4：写作页 AppBar 图标语义标签（T-20261126-07）', () {
    // ─────────────────────────────────────────────────────────────
    // 来历：硬件加速 AVD 走查（E1）在 `uiautomator dump` 的 `list_clickable`
    // 里发现写作页两个图标 `content-desc=''` ⇒ 读屏无法识别。
    // 根因是这两个 `IconButton` 没有 `tooltip`（Flutter 的 Tooltip semantics
    // 才是 Android `content-desc` 的来源；只加 `Semantics(label:)` 不保证进 dump）。
    //
    // 判据分两层，缺一不可：
    //   ① **源码层**（本组）：4 个 IconButton 全部有 tooltip，且文案逐字等于批准稿
    //   ② 设备层（AVD）：dump 里无 text/content-desc 双空的可点节点
    //      —— 源码绿但设备红 = 机制假设错；故设备层不得由本组代替。
    // ─────────────────────────────────────────────────────────────
    testWidgets('P4-1 AppBar 每个 IconButton 都有 tooltip（4 == 4）', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      final buttons = find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(IconButton),
      );
      expect(buttons, findsNWidgets(4), reason: 'AppBar 图标数变了 ⇒ 本判据需重核');

      for (final e in buttons.evaluate()) {
        final w = e.widget as IconButton;
        expect(
          w.tooltip,
          isNotNull,
          reason: 'AppBar 图标缺 tooltip ⇒ 读屏 content-desc 为空（P4 缺陷）',
        );
        expect(w.tooltip!.trim(), isNotEmpty);
      }
    });

    testWidgets('P4-2 新增的两条文案逐字等于批准稿：返回 / 更多', (tester) async {
      await tester.pumpWidget(buildWritingPage());
      await tester.pumpAndSettle();

      // R-027 批准逐字稿：leading → '返回'；more_vert → '更多'
      // ★ 逐字节相等，不许改字（改字 = 新的用户可见文本 = 越出本批批号）
      final leading = tester.widget<IconButton>(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
      );
      expect(leading.tooltip, '返回');

      final more = tester.widget<IconButton>(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.widgetWithIcon(IconButton, Icons.more_vert),
        ),
      );
      expect(more.tooltip, '更多');

      // 既有两条不许被顺改动
      expect(
        tester
            .widget<IconButton>(
              find.descendant(
                of: find.byType(AppBar),
                matching: find.widgetWithIcon(IconButton, Icons.copy_all),
              ),
            )
            .tooltip,
        '复制全文',
      );
      expect(
        tester
            .widget<IconButton>(
              find.descendant(
                of: find.byType(AppBar),
                matching: find.widgetWithIcon(
                  IconButton,
                  Icons.format_align_left,
                ),
              ),
            )
            .tooltip,
        '一键排版',
      );
    });

    testWidgets('P4-3 补标签未改变点击行为：返回键仍触发 onBack', (tester) async {
      var backCalled = false;
      await tester.pumpWidget(
        buildWritingPage(onBack: () => backCalled = true),
      );
      await tester.pumpAndSettle();

      // 加 tooltip 只是加语义，不得动 onPressed 绑定。
      // 干净页面点返回 → 直接退出（不弹未保存确认），且 onBack 必须被调用。
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
      );
      await tester.pumpAndSettle();

      // ★ 关键新增：用例名承诺的性质，之前一条断言都没测
      expect(backCalled, isTrue, reason: '点 ✕ 未触发 onBack ⇒ onPressed 绑定被改坏');

      // 未保存确认对话框不应出现（内容未改）
      expect(find.text('保存并返回'), findsNothing);
      expect(find.text('放弃修改'), findsNothing);
    });
  });

  group('P0-5 返回未保存确认', () {
    testWidgets('#P0-5 dirty 时点 ✕ → 弹确认；继续编辑不返回', (tester) async {
      final chRepo = ChapterRepository(db);
      final id = await chRepo.createChapter(
        manuscriptId,
        title: '确认章',
        content: '原文内容。',
      );
      bool backCalled = false;
      await tester.pumpWidget(
        buildWritingPage(
          id: id,
          msId: manuscriptId,
          onBack: () => backCalled = true,
        ),
      );
      await tester.pumpAndSettle();

      // 编辑正文触发 dirty（0ms：不进 300ms 自动保存窗口，保持「真有未保存内容」）
      await tester.enterText(editorTextFieldWidget(), '改过的内容。');
      await tester.pump();

      // 点 AppBar ✕ → 弹居中确认，未直接返回
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存修改？'), findsOneWidget);
      expect(backCalled, isFalse);

      // 点「继续编辑」→ 关确认，不返回
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(backCalled, isFalse);
      expect(find.text('放弃未保存修改？'), findsNothing);

      // 重新制造未保存（重置 300ms 窗口），再点 ✕ → 放弃修改 → 返回
      await tester.enterText(editorTextFieldWidget(), '又改了一句。');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(backCalled, isTrue);
    });

    testWidgets('#P0-5b 保存成功后 dirty 复位：点 ✕ 不再弹确认（提示诚实）', (tester) async {
      final chRepo = ChapterRepository(db);
      final id = await chRepo.createChapter(
        manuscriptId,
        title: '保存复位章',
        content: '原文。',
      );
      bool backCalled = false;
      await tester.pumpWidget(
        buildWritingPage(
          id: id,
          msId: manuscriptId,
          onBack: () => backCalled = true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(editorTextFieldWidget(), '改过并保存。');
      // 推进 300ms 自动保存 debounce → 落库 + isDirty 复位
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        container.read(writingStoreProvider(id)).isDirty,
        isFalse,
        reason: '自动保存成功后 isDirty 必须复位（旧行为从不复位）',
      );

      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('放弃未保存修改？'),
        findsNothing,
        reason: '旧行为：dirty 从不复位 ⇒ 每次返回都误弹确认（本断言必红）',
      );
      expect(backCalled, isTrue, reason: '无未保存改动时应直接返回');
    });

    testWidgets('#P0-5c 系统返回与 AppBar 返回走同一确认路径', (tester) async {
      final chRepo = ChapterRepository(db);
      final id = await chRepo.createChapter(
        manuscriptId,
        title: '系统返回章',
        content: '原文。',
      );
      bool backCalled = false;
      await tester.pumpWidget(
        buildWritingPage(
          id: id,
          msId: manuscriptId,
          onBack: () => backCalled = true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(editorTextFieldWidget(), '改过。');
      await tester.pump(); // dirty=true，尚未到 300ms 保存窗口

      // 模拟 Android 系统返回（物理键 / 手势）
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(
        find.text('放弃未保存修改？'),
        findsOneWidget,
        reason: '旧行为：写作页无 PopScope ⇒ 系统返回不弹确认（本断言必红）',
      );
      expect(backCalled, isFalse);

      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(backCalled, isTrue, reason: '系统返回也走同一条确认 + 返回路径');
    });
  });

  // ─────────────────────────────────────────────────────────────
  // 批次「选区缺陷」：手柄拖动 / 跨段选中 / 跨段复制
  //
  // 复现手段：真·长按选中 + 真·拖动手柄（取 RenderEditable 的选区端点），
  // 不是程序化 set selection —— 只有真拖动才能暴露「整页 setState 打断拖动」。
  // ─────────────────────────────────────────────────────────────
  group('选区层：手柄拖动 / 跨段选中', () {
    Finder contentEditable() => find.descendant(
      of: find.byKey(const Key('chapterContentField')),
      matching: find.byType(EditableText),
    );

    RenderEditable renderEditableOf(WidgetTester tester) {
      final RenderObject root = tester.renderObject(contentEditable());
      late RenderEditable result;
      void recursive(RenderObject child) {
        if (child is RenderEditable) {
          result = child;
          return;
        }
        child.visitChildren(recursive);
      }

      root.visitChildren(recursive);
      return result;
    }

    List<TextSelectionPoint> globalizePoints(
      Iterable<TextSelectionPoint> points,
      RenderBox box,
    ) => points
        .map((p) => TextSelectionPoint(box.localToGlobal(p.point), p.direction))
        .toList();

    Offset charPosition(WidgetTester tester, int offset) {
      final re = renderEditableOf(tester);
      final points = globalizePoints(
        re.getEndpointsForSelection(TextSelection.collapsed(offset: offset)),
        re,
      );
      return points.single.point + const Offset(0, -2);
    }

    /// 字符所在行的矩形中心（拖动到此处才能可靠跨行）。
    Offset caretCenter(WidgetTester tester, int offset) {
      final re = renderEditableOf(tester);
      final rect = re.getLocalRectForCaret(TextPosition(offset: offset));
      return re.localToGlobal(rect.center);
    }

    Future<void> longPressAt(WidgetTester tester, int offset) async {
      final gesture = await tester.startGesture(charPosition(tester, offset));
      await tester.pump(const Duration(seconds: 2));
      await gesture.up();
      await tester.pump();
      // 跳过分隔线（toolbar/handle）透明度为 0 的那一帧
      await tester.pump(const Duration(milliseconds: 200));
    }

    Future<void> dragRightHandle(
      WidgetTester tester,
      int toOffset, {
      int dragLinesDown = 0,
    }) async {
      // 取「右侧手柄」实际绘制盒的中心（_SelectionHandleOverlay 本身是整层，
      // 只有其内部 CustomPaint 才定位到手柄处）。
      final paintFinder = find.descendant(
        of: find.byWidgetPredicate(
          (w) => '${w.runtimeType}' == '_SelectionHandleOverlay',
        ),
        matching: find.byType(CustomPaint),
      );
      final centers =
          paintFinder
              .evaluate()
              .map((e) => tester.getCenter(find.byWidget(e.widget)))
              .toList()
            ..sort((a, b) => a.dx.compareTo(b.dx));
      expect(centers.length, 2, reason: '应存在左右两个选区手柄');
      final handlePos = centers.last;

      // ★ 必须分多步小位移拖动：单次 moveTo 大跳不会触发 PanGestureRecognizer
      //   的 onUpdate（实测选区不动），这是 widget 测试模拟真实拖动的关键。
      // ★ 跨行：框架 `_getHandleDy` 把纵向位移按 `preferredLineHeight` 取整
      //   （floor(dy / lineHeight)），不足一行不换行；且手柄拖动在越过 touch
      //   slop 后才开始记起点（DragStartBehavior.start）⇒ 实际有效下拖距离
      //   要再比目标行数多约一行才能可靠跨行。
      final caret = caretCenter(tester, toOffset);
      final target = dragLinesDown == 0
          ? caret
          : Offset(
              caret.dx,
              handlePos.dy +
                  renderEditableOf(tester).preferredLineHeight * dragLinesDown +
                  1,
            );
      final delta = target - handlePos;
      final gesture = await tester.startGesture(handlePos);
      const steps = 10;
      for (var i = 1; i <= steps; i++) {
        await gesture.moveTo(handlePos + delta * (i / steps));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> pumpContent(WidgetTester tester, String content) async {
      final id = await ChapterRepository(
        db,
      ).createChapter(manuscriptId, title: '选区章', content: content);
      await tester.pumpWidget(buildWritingPage(id: id, msId: manuscriptId));
      await tester.pumpAndSettle();
    }

    testWidgets('#sel-1 选区可从 5 字拖手柄扩到 8 字', (tester) async {
      await pumpContent(tester, 'abcde fghij klmno');
      final controller = hostEditorController(tester);

      // 长按 'c' → 选中单词 'abcde'（5 字）
      await longPressAt(tester, 2);
      expect(
        controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
        reason: '前置条件：长按应选中 5 字',
      );

      await dragRightHandle(tester, 8);
      expect(
        controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 8),
        reason: '旧行为：选区每变一次就 hostSetState 整页重建，重建打断手柄拖动 ⇒ 拖不动/回退（本断言必红）',
      );
    });

    testWidgets('#sel-2 可跨段选中并复制出完整原文', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map?;
            copied = args?['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      await pumpContent(tester, 'first line\nsecond line');
      final controller = hostEditorController(tester);

      await longPressAt(tester, 2);
      expect(
        controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
        reason: '前置条件：长按应选中第一段首词',
      );

      // 拖右手柄一路向下跨过换行到全文末尾 → 同时选中第一段与第二段
      // （dragLinesDown: 2：touch slop 会吃掉约一行的有效下拖距离，故多拖一行）
      await dragRightHandle(tester, 22, dragLinesDown: 2);
      final sel = controller.selection;
      expect(sel.start, 0);
      expect(sel.end, 22, reason: '旧行为：跨段拖手柄被整页重建打断 ⇒ 无法同时选中第一段和第二段（本断言必红）');

      final selected = controller.text.substring(sel.start, sel.end);
      expect(selected, 'first line\nsecond line');

      // 真·复制（Ctrl+C）→ 剪贴板应拿到跨段完整原文（含换行）
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(copied, selected, reason: '跨段复制必须得到包含换行的完整原文');
    });
  });
}
