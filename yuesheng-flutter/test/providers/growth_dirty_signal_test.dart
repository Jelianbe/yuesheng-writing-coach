// ─────────────────────────────────────────────────────────────
// growth_dirty_signal_test — 成长面「写后置脏」写入侧（T-20261201-02 D1-c）
//
// 姊妹文件 `growth_refresh_test.dart` 覆盖**读侧**（信号 ⇒ 重载）。
// 本文件覆盖**写入侧**（落库 ⇒ 信号自增）。两侧合起来才是闭环；
// 只有任一侧单独存在时，切 Tab 依旧停在旧数字。
//
// ⚠️ 口径分级（务必按级引用读数，勿混用）：
//   ① 行为级 ·真链路：AC1/AC2/AC3 —— 用**真实** DiagnosisFlowHandler + 真 DB
//      （`AppDatabase.forTesting(NativeDatabase.memory())`）+ 真实
//      `growthDirtyTrainingCallback` 包装，走 `handleTrainingResult` 全链：
//      `_recordTrainingFeedback` 真落库 → `callbacks.onTrainingResult` → 置脏。
//      **未覆盖**：控制器里那一行接线本身（`chat_teaching_controller.dart:164`、
//      `writing_coach_panel_chat_runner.dart:136`）—— 构造这两个控制器需要
//      宿主 State + BuildContext + 会话 bootstrap，属集成层，本文件不伪造。
//      那两行由 AC4 的静态断言钉住**存在性与数量**，行为不由静态断言冒充。
//   ② 行为级 ·诊断侧：**AC 未覆盖**（原因见 AC4 注释）：诊断落库入口在
//      `ChatService.commitDiagnosisFromContent` 之后，构造 ChatService 需
//      整条 LLM/注入链；故诊断侧只做到静态层。
//   ③ 静态级：AC4 —— 写入侧唯一入口、生产者层零污染、置脏调用点计数。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/growth_dirty_signal.dart';
import 'package:writingcoach/providers/growth_providers.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks;
import 'package:writingcoach/services/chat_training_parser.dart'
    show parseTrainingProtocol;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 训练反馈路径不应触达 LLM；一旦触达即 fail（而非静默发真实请求）。
class _UnusedLlmClient extends LlmClient {
  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    fail('handleTrainingResult 不应发起 LLM 调用');
  }
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late SessionRepository sessionRepo;
  late TrainingResultRepository trainingRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    sessionRepo = SessionRepository(db);
    trainingRepo = TrainingResultRepository(db);
    sessionId = await sessionRepo.createBlankSession();
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  /// 手工组装 DiagnosisFlowHandler（仅训练反馈路径所需依赖）。
  ///
  /// 与 `test/services/training_result_persistence_test.dart` 的 buildHandler
  /// 同构（那边已证明装配后 `_persistTrainingResult` 真的落库 1 行）。
  DiagnosisFlowHandler buildHandler() {
    DiagnosisCommitter committer() => DiagnosisCommitter(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
    );

    MessageInjector injector() => MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: committer(),
      material: const MaterialCapabilityImpl(),
    );

    return DiagnosisFlowHandler(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      teacherSuggestionRepo: TeacherSuggestionRepository(db),
      llmClient: _UnusedLlmClient(),
      diagnosisCommitter: committer(),
      messageInjector: injector(),
      diagnosis: const DiagnosisCapabilityImpl(),
      genUi: const GenUiParser(),
      trainingResultRepo: trainingRepo,
    );
  }

  /// 取得一个**挂在真实 widget 树上的** `WidgetRef`。
  ///
  /// 为什么必须走 widget：`markGrowthDirty` 的形参类型是 `WidgetRef`
  /// （`ProviderContainer` 不是 `WidgetRef`），仓储/服务层也拿不到它 ——
  /// 这正是「置脏只能落在控制器层」这条约束的直接后果，本 helper 是它的测试侧镜像。
  ///
  /// 为什么返回 `WidgetRef` 而不是 `ref.read` 结果：包装器
  /// [growthDirtyTrainingCallback] 会把它捕获进闭包，须保活到回调触发之后。
  Future<WidgetRef> mountRef(WidgetTester tester) async {
    late WidgetRef captured;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              captured = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    return captured;
  }

  /// 卸载 widget 树，让 `WidgetRef` 先失效再 `container.dispose()`
  /// （反序会在 tearDown 里触发「used after dispose」断言）。
  Future<void> unmount(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox.shrink());

  const rawWithProtocol =
      '这次改得还是太急。\n[YS_TRAINING]\n'
      '{"result":"partial","reason":"方向对了，细节还要打磨"}\n'
      '[/YS_TRAINING]';

  group('AC1 行为级 · 真链路：训练落库 ⇒ 成长面信号自增', () {
    testWidgets('装配 growthDirtyTrainingCallback ⇒ handler 落库后 signal 恰好 +1', (
      tester,
    ) async {
      final ref = await mountRef(tester);
      expect(
        container.read(growthRefreshSignalProvider),
        0,
        reason: '前置：信号初值 0',
      );

      // 监听器**只装一次**，否则测的是「新建监听器收到的历史」而非增量。
      final seen = <int>[];
      container.listen<int>(
        growthRefreshSignalProvider,
        (prev, next) => seen.add(next),
        fireImmediately: true,
      );
      seen.clear(); // 丢掉 fireImmediately 播的初值

      final handler = buildHandler();
      final resolved = parseTrainingProtocol(rawWithProtocol)!.result;
      expect(resolved, TrainingResult.partial, reason: '前置：协议块可解析');

      await handler.handleTrainingResult(
        sessionId: sessionId,
        currentSubphase: TeachingSubphase.feedback,
        displayContent: '这次改得还是太急。',
        userContent: '他攥紧拳头，指节发白。',
        trainingSyndromeId: 'P001',
        activeProblems: const [],
        callbacks: SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, _) {},
          onError: (_) {},
          // 生产接线形态：控制器把 ref 与原回调交给包装器
          onTrainingResult: growthDirtyTrainingCallback(ref, null),
        ),
        trainingResult: resolved,
      );

      // 前置确认：本次确实是「落库之后」才置的脏
      final rows = await trainingRepo.queryBySession(sessionId);
      expect(rows.length, 1, reason: '前置：training_results 真的落了 1 行');

      expect(seen, [1], reason: '训练落库后必须恰好自增一次 —— 漏了则成长页停在旧数字');
      expect(container.read(growthRefreshSignalProvider), 1);

      await unmount(tester);
    });
  });

  group('AC2 行为级 · 负向对照：不该置脏的路径必须一动不动', () {
    testWidgets('非 feedback 子阶段 ⇒ 早退，signal 不变', (tester) async {
      final ref = await mountRef(tester);
      final seen = <int>[];
      container.listen<int>(
        growthRefreshSignalProvider,
        (prev, next) => seen.add(next),
      );

      await buildHandler().handleTrainingResult(
        sessionId: sessionId,
        // 生产上只有 FEEDBACK 才走训练回落；其它子阶段的早退不得产生刷新信号
        currentSubphase: TeachingSubphase.practice,
        displayContent: '这次改得还是太急。',
        userContent: '他攥紧拳头，指节发白。',
        trainingSyndromeId: 'P001',
        activeProblems: const [],
        callbacks: SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, _) {},
          onError: (_) {},
          onTrainingResult: growthDirtyTrainingCallback(ref, null),
        ),
        trainingResult: TrainingResult.partial,
      );

      expect(
        seen,
        isEmpty,
        reason: '未落库却置脏 ⇒ 成长页会被无意义地重载（11 项 Future.wait 白跑）',
      );
      expect(container.read(growthRefreshSignalProvider), 0);
      expect(await trainingRepo.queryBySession(sessionId), isEmpty);

      await unmount(tester);
    });

    testWidgets('只有 signal 被读、没有任何置脏调用 ⇒ 不变（防「反正都绿」）', (tester) async {
      final ref = await mountRef(tester);
      // 同上接好包装器但**根本不触发**回调：证明绿灯来自置脏、不是来自挂载
      growthDirtyTrainingCallback(ref, null);
      await tester.pump();

      expect(
        container.read(growthRefreshSignalProvider),
        0,
        reason: '构造包装器不得有副作用 —— 副作用必须发生在回调被调用时',
      );

      await unmount(tester);
    });
  });

  group('AC3 行为级 · 包装器语义：先转交、等写入、再置脏', () {
    testWidgets('inner 被原样调用且收到同一 result；置脏晚于 inner 完成', (tester) async {
      final ref = await mountRef(tester);
      final order = <String>[];
      TrainingResult? forwarded;

      container.listen<int>(growthRefreshSignalProvider, (prev, next) {
        order.add('dirty');
      });

      final wrapped = growthDirtyTrainingCallback(ref, (result) {
        order.add('inner');
        forwarded = result;
      });
      wrapped(TrainingResult.passed);
      // D1′：置脏被推到 inner 的 Future 完成之后 ⇒ 必须让 microtask 跑完。
      // 不 pump 会读到「只有 inner」的中间态，误判成「置脏丢了」。
      await tester.pump();

      expect(
        forwarded,
        TrainingResult.passed,
        reason: '包装器不得吞掉或替换原回调 —— 上层 practiceStore 的展示依赖它',
      );
      expect(
        order,
        ['inner', 'dirty'],
        reason:
            '顺序必须是先 inner 完成、再置脏：置脏会触发重载，'
            '置脏早于写入就会读到写入前的快照（F1 原缺陷）',
      );

      await unmount(tester);
    });

    testWidgets('inner 为 null（无训练回调的入口）⇒ 仍置脏，且不抛', (tester) async {
      final ref = await mountRef(tester);

      // 典型场景：诊断链 / 未挂练习的普通发送，onTrainingResult 缺省
      growthDirtyTrainingCallback(ref, null)(TrainingResult.partial);
      // 同上：置脏在异步体里，须放行 microtask 才能读到。
      await tester.pump();

      expect(
        container.read(growthRefreshSignalProvider),
        1,
        reason: 'inner 可空不代表置脏可省 —— 落库与回调有无无关',
      );

      await unmount(tester);
    });

    testWidgets('inner 抛异常 ⇒ 仍置脏、不上抛（主链与 R-009 都靠这条）', (tester) async {
      final ref = await mountRef(tester);

      // 这条是 D1′ 引入的新路径：置脏改到 await 之后，inner 一旦抛错，
      // 若不在 finally 里置脏，成长面会永远停在旧数字；若上抛，会飘到
      // chat_service.dart:841 的 _handleSendError → setError() 抹掉已上屏文字。
      growthDirtyTrainingCallback(ref, (TrainingResult r) async {
        throw StateError('模拟落库失败');
      })(TrainingResult.passed);
      await tester.pump();

      expect(
        container.read(growthRefreshSignalProvider),
        1,
        reason: '写入失败也必须置脏 —— 部分写入同样需要刷新',
      );
      expect(tester.takeException(), isNull, reason: '不得上抛：上抛会清空用户已看到的字');

      await unmount(tester);
    });
  });

  group('AC4 静态级 · 接线形态（不是行为证据，只钉存在性与数量）', () {
    /// 收集 lib/ 下全部 .dart 源文件（跳过生成文件与 build 产物）。
    ///
    /// 一律返回 **POSIX 分隔符**路径：Windows 上 `Directory.listSync` 给的是
    /// `lib\features\...`，拿它跟 `lib/features/...` 比会**恒假**——
    /// 正向断言会假红，`isEmpty` 类负向断言会**假绿**（更危险，等于没测）。
    Iterable<File> libSources() sync* {
      for (final e in Directory('lib').listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        if (e.path.endsWith('.g.dart') || e.path.endsWith('.freezed.dart')) {
          continue;
        }
        yield e;
      }
    }

    String rel(File f) => f.path.replaceAll(r'\', '/');

    test('刷新信号只有一个写入入口（不得有第二处 state++ 绕过）', () {
      final hits = [
        for (final f in libSources())
          if (f.readAsStringSync().contains(
            'growthRefreshSignalProvider.notifier',
          ))
            rel(f),
      ];
      expect(
        hits,
        ['lib/providers/growth_dirty_signal.dart'],
        reason:
            '写入侧必须收敛到单一入口（markGrowthDirty）：'
            '多点各写一份 ⇒ 再改语义时会漏掉某些点',
      );
    });

    test('生产者层零污染：data/ 与 services/ 不得 import 置脏件', () {
      // 先自证判据本身有牙：造一个「应命中」的探针，否则 isEmpty 恒绿。
      expect(
        rel(File('lib/data/database/database.dart')),
        contains('/data/'),
        reason: '前置：判据在 Windows/POSIX 两种分隔符下都必须能识别 data/ 层',
      );

      final hits = [
        for (final f in libSources())
          if (rel(f).contains('/data/') || rel(f).contains('/services/'))
            if (f.readAsStringSync().contains('growth_dirty_signal')) rel(f),
      ];
      expect(
        hits,
        isEmpty,
        reason:
            '仓储/服务层全仓 0 处 import providers/（实测基线）。'
            '置脏必须留在控制器层，否则依赖方向被打穿',
      );
    });

    test('置脏调用点计数：训练 2 处 + 诊断 2 处', () {
      final training = <String>[];
      final diagnosis = <String>[];
      for (final f in libSources()) {
        final src = f.readAsStringSync();
        for (final line in const LineSplitter().convert(src)) {
          if (line.trimLeft().startsWith('//')) continue; // 排除注释
          if (line.contains('growthDirtyTrainingCallback(') &&
              !line.contains('void Function(TrainingResult)')) {
            training.add(rel(f));
          }
          if (line.contains('markGrowthDirty(') &&
              !line.contains('void markGrowthDirty')) {
            if (rel(f) == 'lib/providers/growth_dirty_signal.dart') {
              continue; // 包装器内部的自调用，不是接线点
            }
            diagnosis.add(rel(f));
          }
        }
      }

      // 训练：chat 域控制器 + 教练面板发送器（两条入口各一处）
      expect(training.toSet(), {
        'lib/features/chat/chat_teaching_controller.dart',
        'lib/features/writing/writing_coach_panel_chat_runner.dart',
      }, reason: '训练落库后置脏必须同时覆盖 chat 页与教练面板两条发送入口');
      expect(training.length, 2, reason: '每处入口恰 1 个置脏点，不得重复包装');

      // 诊断：chat 页自动诊断 + 教练面板诊断执行器
      expect(diagnosis.toSet(), {
        'lib/features/chat/chat_diagnosis_controller.dart',
        'lib/features/writing/writing_coach_panel_diagnosis_runner.dart',
      }, reason: '诊断落库后置脏必须同时覆盖两条诊断链路');
      expect(diagnosis.length, 2);
    });

    test('诊断置脏点位于落库之后（顺序判据）', () {
      // chat 页：置脏在 `await _runDiagnosis(...)` 之后
      final chatSrc = File(
        'lib/features/chat/chat_diagnosis_controller.dart',
      ).readAsStringSync();
      final runAt = chatSrc.indexOf('await _runDiagnosis(chapter, bootstrap);');
      final dirtyAt = chatSrc.indexOf('markGrowthDirty(host.ref);');
      expect(runAt, greaterThan(0), reason: '前置：诊断调用点应存在');
      expect(dirtyAt, greaterThan(runAt), reason: '置脏必须在诊断落库返回之后');

      // 教练面板：置脏在 handleComplete 内（两条诊断链的汇聚点），
      // 而 handleComplete 只在 commitDiagnosisFromContent / onComplete 之后被调。
      final panelSrc = File(
        'lib/features/writing/writing_coach_panel_diagnosis_runner.dart',
      ).readAsStringSync();
      final completeAt = panelSrc.indexOf('Future<void> handleComplete(');
      final panelDirtyAt = panelSrc.indexOf('markGrowthDirty(_ref);');
      expect(completeAt, greaterThan(0));
      expect(
        panelDirtyAt,
        greaterThan(completeAt),
        reason: '置脏必须落在 handleComplete 体内（两条诊断链汇聚处）',
      );
      // 反向守卫：置脏不得退回到只覆盖分块链的 _commitProgressive 内
      final commitAt = panelSrc.indexOf('Future<void> _commitProgressive(');
      final commitEnd = panelSrc.indexOf('/// 单次诊断 sendMessage');
      expect(commitAt, greaterThan(0));
      expect(
        panelDirtyAt,
        greaterThan(commitEnd),
        reason:
            '置脏若留在 _commitProgressive 内则单次短链漏置脏 —— '
            '卡要求的「凡 await 落库成功之后都要置脏」未被满足',
      );
      expect(commitEnd, greaterThan(commitAt));
    });
  });
}
