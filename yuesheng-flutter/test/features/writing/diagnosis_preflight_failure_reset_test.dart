// ─────────────────────────────────────────────────────────────
// 步骤① 故障路径复位回归：诊断前置写库逃逸时，诊断中标志 / 流式必须收敛复位
//
// 背景：诊断入口在置位 `isDiagnosing=true` 之后、链路编排之前，前置写库
// （saveNow / updateChapterDiagnosedAt）若逃逸，旧码没有 finally 收敛 ⇒
// 标志常驻，再入守卫静默吞掉后续点击，用户视角「点下去没反应」。
//
// 注入面：WritingStore 子类覆写 saveNow 直接抛异常（绕过 saveNow 内部
// 既有兜底 catch——那层兜底正是前置写库逃逸点在生产侧不复现的原因）。
//
// 断言：逃逸后 store 错误横幅落位、流式复位；宿主诊断中标志 / 阶段标签
// 随 finally 复位（state 直读 + 占位 widget 双观测面）。
//
// A/B 两臂读数（摘 finally 红臂 / 恢复绿臂）见回执 §6；本文件只保留绿臂
// 常驻断言，红臂取证为临时摘码、跑完即恢复，不留半态。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/ai_account_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/writing_providers.dart';
import 'package:writingcoach/features/writing/thinking_placeholder.dart';
import 'package:writingcoach/features/writing/writing_coach_panel.dart';

import '../../helpers/mock_secure_storage.dart';

/// 覆写 saveNow 抛异常的测试替身：模拟前置写库在落库阶段被阻断。
class _ThrowingSaveNowStore extends WritingStore {
  _ThrowingSaveNowStore(super.db, super.chapterId);

  @override
  Future<void> saveNow() async {
    throw Exception('injected: chapter write blocked (preflight fault)');
  }
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late String chapterId;
  late String msId;

  const longContent =
      '这是一个大雪纷飞的夜晚，北风呼啸着穿过空旷的原野，'
      '远处的山峦在暮色中显得格外孤寂。一位旅人独自走在雪地里，'
      '身后留下一串深深浅浅的脚印，很快又被新雪覆盖。'
      '他裹紧了身上的斗篷，目光投向远方那点若隐若现的灯火。';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final secureStorage = MockSecureStorage()..install();
    addTearDown(secureStorage.uninstall);
    await AIAccountRepository(db).createAccount(
      name: 'test',
      baseUrl: 'https://api.example.com',
      model: 'test-model',
      apiKey: 'sk-test-key',
    );
    msId = await ManuscriptRepository(db).createManuscript(title: '测试作品');
    chapterId = await ChapterRepository(
      db,
    ).createChapter(msId, title: '第一章：启程', content: longContent);

    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        writingStoreProvider.overrideWith(
          (ref, id) => _ThrowingSaveNowStore(db, id),
        ),
      ],
    );
    await container
        .read(writingStoreProvider(chapterId).notifier)
        .loadChapter();
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Widget _buildPanel() => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: WritingCoachPanel(
          chapterId: chapterId,
          manuscriptId: msId,
          chapterTitle: '第一章：启程',
          onClose: () {},
        ),
      ),
    ),
  );

  testWidgets('前置写库逃逸 → 错误横幅落位 + 流式复位，不再常驻诊断中态', (tester) async {
    await tester.pumpWidget(_buildPanel());
    await tester.pumpAndSettle();

    await tester.tap(find.text('诊断本章'));
    await tester.pump();
    await tester.pumpAndSettle();

    final state = container.read(writingCoachStoreProvider(chapterId));
    expect(state.isStreaming, isFalse, reason: '逃逸后流式必须复位');
    expect(state.error, isNotNull, reason: '前置写库逃逸必须落可见错误横幅，不得静默死端');

    // 错误横幅可见（图标 + 文案容器）
    expect(find.byIcon(Icons.error_outline), findsOneWidget);

    // 宿主诊断中态收敛：state 直读标志 + 占位 widget / 阶段标签文案不残留。
    // 红臂（摘 finally）下 isDiagnosing 仍为 true、标签仍为「正在诊断本章…」，
    // 此处断言会红；绿臂（finally 复位）下三者全部收敛。
    final panelState = tester.state(find.byType(WritingCoachPanel)) as dynamic;
    expect(panelState.isDiagnosing, isFalse, reason: '逃逸后诊断中标志必须随 finally 复位');
    expect(find.byType(ThinkingPlaceholder), findsNothing);
    expect(find.text('正在诊断本章…'), findsNothing);
  });
}
