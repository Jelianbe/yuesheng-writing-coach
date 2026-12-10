// ─────────────────────────────────────────────────────────────
// VolumeRepository 约束路线（T-20261210-04 卡 A · 舰长 2026-12-10 裁）
//
// 空卷表 + NULL 归属章的页面假设已在小部件用例里**证伪**（页面不造「第X卷」壳，
// 见 `test/widgets/manuscript_detail_empty_volumes_test.dart`），故按已裁路线施工：
//   「createVolume 内事务 + 按 title 查重并复用」，**不是** UNIQUE 迁移。
//
// H6 现场（空库手插造出来的，与用户库 0 卷不同场景）仍是真缺陷，这里锁定：
//   H6-A 连续两次显式 '第二卷' ⇒ 库里只有一卷、两次返回同一 id（复用）；
//   H6-B 并发两次不带 title ⇒ 两卷、标题各自唯一、order 不撞号（事务串行化）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/volume_repository.dart';

void main() {
  late AppDatabase db;
  late VolumeRepository volRepo;
  late String msId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    volRepo = VolumeRepository(db);
    msId = await ManuscriptRepository(db).createManuscript(title: '书');
  });

  tearDown(() async => db.close());

  Future<List<String>> titles() async =>
      (await volRepo.listVolumes(msId)).map((v) => v.title).toList();

  test('H6-A 同 title 连建两次 ⇒ 复用同一卷，库里只有 1 行', () async {
    final first = await volRepo.createVolume(msId, title: '第二卷');
    final second = await volRepo.createVolume(msId, title: '第二卷');

    expect(second, first, reason: '同名卷没复用 ⇒ 满屏同名卷');
    expect(await titles(), ['第二卷']);
    final rows = await db.select(db.volumes).get();
    expect(rows, hasLength(1));
  });

  test('H6-A 变体：title 前后带空格视为同名（trim 后复用）', () async {
    final first = await volRepo.createVolume(msId, title: '第二卷');
    final second = await volRepo.createVolume(msId, title: '  第二卷  ');

    expect(second, first);
    expect(await titles(), ['第二卷']);
  });

  test('不同 title 正常各建一卷（复用不越界）', () async {
    await volRepo.createVolume(msId, title: '第一卷');
    await volRepo.createVolume(msId, title: '第二卷');

    expect(await titles(), ['第一卷', '第二卷']);
  });

  test('H6-B 并发两次不带 title ⇒ 两卷、标题唯一、order 不撞号', () async {
    final ids = await Future.wait([
      volRepo.createVolume(msId),
      volRepo.createVolume(msId),
    ]);

    expect(ids.toSet(), hasLength(2), reason: '两次并发建卷被吞成一次');
    final volumes = await volRepo.listVolumes(msId);
    expect(volumes, hasLength(2));
    expect(
      volumes.map((v) => v.title).toSet(),
      hasLength(2),
      reason: '并发各自读旧 MAX(sort_order) ⇒ 双「第一卷」（H6-B 原症状）',
    );
    expect(
      volumes.map((v) => v.sortOrder).toSet(),
      hasLength(2),
      reason: '同序 ⇒ 列表顺序不确定，且后续推导标题会重名',
    );
  });

  test('并发同名 title ⇒ 只留一行，两次返回同一 id', () async {
    final ids = await Future.wait([
      volRepo.createVolume(msId, title: '第二卷'),
      volRepo.createVolume(msId, title: '第二卷'),
    ]);

    expect(ids.toSet(), hasLength(1));
    expect(await titles(), ['第二卷']);
  });

  test('CR-11 语义不回退：删末卷后新卷序号按 MAX+1，标题不撞', () async {
    final v1 = await volRepo.createVolume(msId, title: '第一卷');
    await volRepo.createVolume(msId, title: '第二卷');
    await volRepo.deleteVolume(v1);
    // 删卷后用自动命名：MAX(sort_order)=1 ⇒ 「第三卷」，不与被删的「第一卷」撞。
    final nid = await volRepo.createVolume(msId);
    expect(nid, isNotEmpty);
    final t = await titles();
    expect(t.toSet(), hasLength(t.length), reason: '标题出现重复');
    expect(t.contains('第一卷'), isFalse);
  });
}
