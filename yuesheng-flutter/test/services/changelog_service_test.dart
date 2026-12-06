// changelog_service_test — T-20261206-07 更新公告判定的可单测判据。
//
// 覆盖 AC1 / AC2 / AC3 / AC4 / AC5：
//   AC1 版本变化后首次展示一次、关闭后再启动不展示
//   AC2 同版本不展示
//   AC3 公告内容只从 assets/changelog.json 读（载荷由入参提供，代码无第二份文案）
//   AC4 写回是唯一去重依据：删掉写回 ⇒ 第二次仍展示（见 AC1 用例注释）
//   AC5 空 changelog / 缺失版本 ⇒ 不弹、不崩
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/services/changelog_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late AppStateRepository appState;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    appState = AppStateRepository(db);
  });

  tearDown(() async => db.close());

  Changelog changelogOf(Map<String, List<String>> releases) =>
      Changelog(releases);

  test('AC2：同版本不展示（lastSeen == current）', () async {
    await appState.setValue(kChangelogSeenVersion, '0.6.2');
    var calls = 0;
    final shown = await maybeShowChangelogOnce(
      appState: appState,
      changelog: changelogOf({
        '0.6.2': ['条目A'],
      }),
      currentVersion: '0.6.2',
      onShow: (_) async => calls++,
    );
    expect(shown, isFalse);
    expect(calls, 0);

    final decision = resolveChangelog(
      currentVersion: '0.6.2',
      lastSeenVersion: '0.6.2',
      changelog: changelogOf({
        '0.6.2': ['条目A'],
      }),
    );
    expect(decision.shouldShow, isFalse);
  });

  test('AC1：版本变化后首次展示一次，第二次不展示（AC4 变异靶）', () async {
    await appState.setValue(kChangelogSeenVersion, '0.6.1');
    var calls = 0;
    List<String> shownItems = const [];

    Future<bool> run() => maybeShowChangelogOnce(
      appState: appState,
      changelog: changelogOf({
        '0.6.2': ['条目A', '条目B'],
      }),
      currentVersion: '0.6.2',
      onShow: (items) async {
        calls++;
        shownItems = items;
      },
    );

    final first = await run();
    expect(first, isTrue);
    expect(calls, 1);
    expect(shownItems, ['条目A', '条目B']);
    // 写回断言：AC4 —— 若删掉 changelog_service 里的 setValue 写回行，
    // 下面第二次调用仍会读到旧版本 '0.6.1' ⇒ calls 变 2 ⇒ 本用例转红。
    expect(await appState.getValue(kChangelogSeenVersion), '0.6.2');

    final second = await run();
    expect(second, isFalse);
    expect(calls, 1, reason: '写回生效后第二次启动不得重复弹');
  });

  test('AC1 边界：lastSeen 为 null（从未见过）⇒ 有当前版本条目则展示一次', () async {
    var calls = 0;
    final shown = await maybeShowChangelogOnce(
      appState: appState,
      changelog: changelogOf({
        '0.6.2': ['条目A'],
      }),
      currentVersion: '0.6.2',
      onShow: (_) async => calls++,
    );
    expect(shown, isTrue);
    expect(calls, 1);
    expect(await appState.getValue(kChangelogSeenVersion), '0.6.2');
  });

  test('AC4：不做写回（lastSeen 保持旧值）⇒ 判定持续展示，证明写回是唯一去重依据', () {
    final changelog = changelogOf({
      '0.6.2': ['条目A'],
    });
    final first = resolveChangelog(
      currentVersion: '0.6.2',
      lastSeenVersion: '0.6.1',
      changelog: changelog,
    );
    final again = resolveChangelog(
      currentVersion: '0.6.2',
      lastSeenVersion: '0.6.1',
      changelog: changelog,
    );
    expect(first.shouldShow, isTrue);
    expect(again.shouldShow, isTrue);
  });

  test('AC5：空 changelog ⇒ 不弹、不崩', () async {
    await appState.setValue(kChangelogSeenVersion, '0.6.1');
    var calls = 0;
    final shown = await maybeShowChangelogOnce(
      appState: appState,
      changelog: const Changelog.empty(),
      currentVersion: '0.6.2',
      onShow: (_) async => calls++,
    );
    expect(shown, isFalse);
    expect(calls, 0);
    // 未展示 ⇒ 不写回，保持「待公告」状态，将来补条目仍可命中
    expect(await appState.getValue(kChangelogSeenVersion), '0.6.1');
  });

  test('AC5：当前版本无条目（只有别的版本）⇒ 不弹、不崩', () {
    final decision = resolveChangelog(
      currentVersion: '0.6.2',
      lastSeenVersion: '0.6.1',
      changelog: changelogOf({
        '0.5.0': ['旧条目'],
      }),
    );
    expect(decision.shouldShow, isFalse);
    expect(decision.items, isEmpty);
  });

  test('AC5：资产 JSON 语法错误 ⇒ 解析为空表，不抛', () {
    final changelog = Changelog.fromJsonString('{ 这不是合法 JSON ');
    expect(changelog.releases, isEmpty);
    expect(changelog.entryFor('0.6.2'), isEmpty);
  });

  test('AC5：结构不合规（releases 非 Map）⇒ 空表，不抛', () {
    final changelog = Changelog.fromJson({'releases': 'oops'});
    expect(changelog.releases, isEmpty);
    expect(Changelog.fromJson(null).releases, isEmpty);
    expect(Changelog.fromJson(const []).releases, isEmpty);
  });

  test('解析：过滤空串与非字符串条目，保留有效条目', () {
    final changelog = Changelog.fromJson({
      'releases': {
        '0.6.2': ['条目A', '', '   ', 123, '条目B'],
      },
    });
    expect(changelog.entryFor('0.6.2'), ['条目A', '条目B']);
  });

  test('AC3：assets/changelog.json 为单一真源，可被 loadChangelog 读取并解析', () async {
    final changelog = await loadChangelog();
    expect(changelog.releases, isNotEmpty, reason: '真源文件应至少登记一个版本');
    expect(
      changelog.entryFor('0.6.2'),
      isNotEmpty,
      reason: '当前版本条目应由 assets/changelog.json 提供，而非代码内常量',
    );
  });
}
