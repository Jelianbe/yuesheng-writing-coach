// ─────────────────────────────────────────────────────────────
// t20261216_04_diagnosis_repository_matrix_test — T-20261215-04 批 2 等价值矩阵
//
// 对象：`lib/data/repositories/diagnosis_repository.dart` 真分解为
//   ① diagnosis_row_views.dart — ActiveProblemView / SyndromeFlatEntry /
//      buildTopSyndromes / groupActiveProblems / toActiveProblemView
//   ② diagnosis_row_support.dart — parseSyndromes / parseExcludedList /
//      countSyndromeOccurrences / resolvePendingLifecycle
//
// 本夹具是「改前 = 改后」的手写金标准：期望值取自施工前探针读数
// （`.ai/tmp/t04b_pre_probe.txt`，21 行，跑在**未改动**实现上），
// 施工后同夹具复跑全绿 = 分解等价值。
//
// 分组：
//   A #A1–#A3  parseSyndromes（经宿主 latestSyndromeMaps 读回）
//   B #B1–#B4  parseExcludedList（经宿主 excludedOf 读回）
//   C #C1–#C2  buildTopSyndromes（经 commitDiagnosis → diagnosis_summary）
//   D #D1      groupActiveProblems / toActiveProblemView（经 listAllActiveProblems）
//   E #E1      countSyndromeOccurrences（经 commitDiagnosis → evidenceConfidence）
//   F #F1–#F3  resolvePendingLifecycle（经 commitDiagnosis 生命周期裁决）
//   G #G1–#G2  export 可达性 + 新库直调 buildTopSyndromes
//   S #S1–#S2  新库直调 countSyndromeOccurrences / resolvePendingLifecycle
//
// 负向判据（改坏哪一处本夹具会红）：
//   - parseSyndromes 去掉 catch 降级（改抛错）⇒ #A1 红
//   - parseExcludedList 去掉 null/空串短路 ⇒ #B1 红（jsonDecode('') 抛）
//   - buildTopSyndromes 的注册表反查回退成 p.syndromeName ⇒ #C1/#G2 红
//   - groupActiveProblems 的 putIfAbsent 改成后到者覆盖 ⇒ #D1 红
//   - countSyndromeOccurrences 去掉 removedAt.isNull() 过滤 ⇒ #E1 的 P017 变 0.7 红；
//     补上 status 过滤 ⇒ #E1 的 P034 变 0.55 红
//   - resolvePendingLifecycle 的 upgraded 三元写反 ⇒ #F1/#F2/#S2 红
//   - 宿主去掉 `export 'diagnosis_row_views.dart'` ⇒ #G1 编译失败
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_row_support.dart'
    as support;
import 'package:writingcoach/data/repositories/diagnosis_row_views.dart'
    as views;
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/syndrome_registry.dart'
    show syndromeNameOf;
import 'package:writingcoach/types/syndrome_name_resolver.dart'
    show installSyndromeNameResolver;

void main() {
  late AppDatabase db;
  late DiagnosisRepository repo;
  late SessionRepository sessionRepo;

  setUp(() {
    // 边界复位批（2026-12-18）：数据层症候名解析改为注入点（实现在 services，
    // 生产由 main.dart 注入）。#C1/#D1/#G2 守的正是「注册表反查不信用库内 name」
    // 这条行为，故夹具按生产装配方式注入真实现。
    installSyndromeNameResolver(syndromeNameOf);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DiagnosisRepository(db);
    sessionRepo = SessionRepository(db);
  });

  tearDown(() => db.close());

  Future<void> insertDiagnosisRow({
    required String sessionId,
    String? messageId,
    String syndromes = '[]',
    String? excludedJson,
    String status = 'confirmed',
    int timestamp = 100,
  }) async {
    await db
        .into(db.diagnosisResults)
        .insert(
          DiagnosisResultsCompanion.insert(
            id: generateUuid(),
            sessionId: sessionId,
            messageId: messageId ?? 'msg-${generateUuid()}',
            syndromes: Value(syndromes),
            status: Value(status),
            timestamp: Value(timestamp),
            createdAt: Value(timestamp),
            excludedJson: Value(excludedJson),
          ),
        );
  }

  Future<void> insertActive({
    required String id,
    required String sessionId,
    required String syndromeId,
    required String name,
    required String severity,
    String status = 'active',
    String confirmationStatus = 'suspected',
    int createdAt = 100,
    int? resolvedAt,
    int? removedAt,
  }) async {
    await db
        .into(db.activeProblems)
        .insert(
          ActiveProblemsCompanion.insert(
            id: id,
            sessionId: sessionId,
            syndromeId: syndromeId,
            syndromeName: Value(name),
            severity: Value(severity),
            status: Value(status),
            confirmationStatus: Value(confirmationStatus),
            createdAt: Value(createdAt),
            resolvedAt: Value(resolvedAt),
            removedAt: Value(removedAt),
          ),
        );
  }

  // ════════════ A · parseSyndromes ════════════

  group('A · parseSyndromes（经宿主 latestSyndromeMaps 读回）', () {
    test('#A1 "[]" / "null" / 非数组 / 畸形 JSON / 空串 → 空表（不抛）', () async {
      const bads = ['[]', 'null', '{"a":1}', 'not-json', ''];
      for (final raw in bads) {
        final sid = await sessionRepo.createBlankSession();
        await insertDiagnosisRow(sessionId: sid, syndromes: raw);
        expect(
          await repo.latestSyndromeMaps(sid),
          isEmpty,
          reason: 'raw="$raw" 必须降级为空表（边界层 try/catch 不得抛出）',
        );
      }
    });

    test('#A2 合法对象数组原样返回（未知键不裁剪）', () async {
      final sid = await sessionRepo.createBlankSession();
      const raw =
          '[{"syndrome_id":"P001","name":"甲","severity":"L2",'
          '"evidence":["x"],"unknown_key":7}]';
      await insertDiagnosisRow(sessionId: sid, syndromes: raw);
      final got = await repo.latestSyndromeMaps(sid);
      expect(got, hasLength(1));
      expect(got.single, const {
        'syndrome_id': 'P001',
        'name': '甲',
        'severity': 'L2',
        'evidence': ['x'],
        'unknown_key': 7,
      }, reason: 'decode 结果必须逐键原样透传（不做键白名单裁剪）');
    });

    test('#A3 数组内非对象元素被 whereType 过滤：[1,"x",{}] → [{}]', () async {
      final sid = await sessionRepo.createBlankSession();
      await insertDiagnosisRow(sessionId: sid, syndromes: '[1,"x",{}]');
      final got = await repo.latestSyndromeMaps(sid);
      expect(got, hasLength(1));
      expect(got.single, isEmpty, reason: '非 Map 元素不得混入结果（whereType 过滤）');
    });
  });

  // ════════════ B · parseExcludedList ════════════

  group('B · parseExcludedList（经宿主 excludedOf 读回）', () {
    test('#B1 null / 空串 / "[]" → 空表（存量行 NULL 读回不崩）', () async {
      for (final raw in [null, '', '[]']) {
        final sid = await sessionRepo.createBlankSession();
        await insertDiagnosisRow(sessionId: sid, excludedJson: raw);
        final rows = await repo.listDiagnosisHistory(sid);
        expect(rows, hasLength(1));
        expect(repo.excludedOf(rows.single), isEmpty, reason: 'raw=$raw');
      }
    });

    test('#B2 非数组 / 畸形 JSON → 空表（留痕降级，不抛）', () async {
      for (final raw in ['{"x":1}', 'bad']) {
        final sid = await sessionRepo.createBlankSession();
        await insertDiagnosisRow(sessionId: sid, excludedJson: raw);
        final rows = await repo.listDiagnosisHistory(sid);
        expect(repo.excludedOf(rows.single), isEmpty, reason: 'raw="$raw"');
      }
    });

    test('#B3 合法对象数组解码为 ParsedExclusion（reason 逐字保留）', () async {
      final sid = await sessionRepo.createBlankSession();
      await insertDiagnosisRow(
        sessionId: sid,
        excludedJson: '[{"syndrome_id":"P011","reason":"x"}]',
      );
      final rows = await repo.listDiagnosisHistory(sid);
      final got = repo.excludedOf(rows.single);
      expect(got, hasLength(1));
      expect(got.single.syndromeId, 'P011');
      expect(got.single.reason, 'x');
      expect(got.single.toJson(), {'syndrome_id': 'P011', 'reason': 'x'});
    });

    test('#B4 数组内非对象元素被过滤：[1,"x",{"syndrome_id":"P017"}] → 1 条', () async {
      final sid = await sessionRepo.createBlankSession();
      await insertDiagnosisRow(
        sessionId: sid,
        excludedJson: '[1,"x",{"syndrome_id":"P017"}]',
      );
      final rows = await repo.listDiagnosisHistory(sid);
      final got = repo.excludedOf(rows.single);
      expect(got, hasLength(1));
      expect(got.single.syndromeId, 'P017');
      expect(got.single.reason, '');
      expect(got.single.toJson(), {'syndrome_id': 'P017'});
    });
  });

  // ════════════ C · buildTopSyndromes ════════════

  group('C · buildTopSyndromes（经 commitDiagnosis → diagnosis_summary）', () {
    Future<Map<String, dynamic>> commitFour(String sid) async {
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'm-c-$sid',
          syndromes: const [
            {'syndrome_id': 'P001', 'name': '错名A', 'severity': 'L1'},
            {'syndrome_id': 'P002', 'name': '错名B', 'severity': 'L3'},
            {'syndrome_id': 'P999', 'name': '未知名', 'severity': 'L2'},
            {'syndrome_id': 'P003', 'name': '更低', 'severity': 'L1'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
        ),
      );
      final row = await (db.select(
        db.sessions,
      )..where((t) => t.id.equals(sid))).getSingle();
      return jsonDecode(row.diagnosisSummary) as Map<String, dynamic>;
    }

    test('#C1 top_syndromes：L3>L2>L1 取前 3（4 进 3 出）+ 注册表反查覆盖库内名', () async {
      final sid = await sessionRepo.createBlankSession();
      final summary = await commitFour(sid);
      final top = (summary['top_syndromes'] as List)
          .cast<Map<String, dynamic>>();
      expect(top, const [
        {'syndrome_id': 'P002', 'name': '信息倾泻', 'severity': 'L3'},
        {'syndrome_id': 'P999', 'name': '未知名', 'severity': 'L2'},
        {'syndrome_id': 'P001', 'name': '情绪标签化', 'severity': 'L1'},
      ], reason: '注册表已知 id 用注册表名（覆盖入库的「错名B/错名A」）；未知 id 回退库内名');
    });

    test('#C2 total_problems / resolved_problems 计数', () async {
      final sid = await sessionRepo.createBlankSession();
      final summary = await commitFour(sid);
      expect(summary['total_problems'], 4);
      expect(summary['resolved_problems'], 0);
    });
  });

  // ════════════ D · groupActiveProblems / toActiveProblemView ════════════

  group(
    'D · groupActiveProblems / toActiveProblemView（经 listAllActiveProblems）',
    () {
      test('#D1 跨会话聚合：同症候取最新 + severity DESC + 注册表名/库内名回退', () async {
        final s1 = await sessionRepo.createBlankSession();
        final s2 = await sessionRepo.createBlankSession();
        final s3 = await sessionRepo.createBlankSession();
        await insertActive(
          id: 'ap1',
          sessionId: s1,
          syndromeId: 'P001',
          name: '错名A',
          severity: 'L2',
          confirmationStatus: 'confirmed',
          createdAt: 300,
        );
        await insertActive(
          id: 'ap2',
          sessionId: s2,
          syndromeId: 'P002',
          name: '错名B',
          severity: 'L3',
          createdAt: 250,
        );
        await insertActive(
          id: 'ap3',
          sessionId: s3,
          syndromeId: 'P001',
          name: '错名C',
          severity: 'L1',
          createdAt: 200,
        );
        await insertActive(
          id: 'ap4',
          sessionId: s1,
          syndromeId: 'P999',
          name: '无名',
          severity: 'L1',
          createdAt: 100,
        );

        final got = await repo.listAllActiveProblems();
        expect(
          got
              .map(
                (v) =>
                    '${v.syndromeId}|${v.syndromeName}|${v.severity}|'
                    '${v.confirmationStatus}',
              )
              .toList(),
          const [
            'P002|信息倾泻|L3|suspected',
            'P001|情绪标签化|L2|confirmed',
            'P999|无名|L1|suspected',
          ],
          reason:
              '同症候 P001 取 created_at 最新一条（L2 confirmed，不是 L1 那条）；'
              'severity 排序 L3>L2>L1；P999 不在注册表 ⇒ 回退库内名「无名」',
        );
      });
    },
  );

  // ════════════ E · countSyndromeOccurrences ════════════

  group(
    'E · countSyndromeOccurrences（经 commitDiagnosis → evidenceConfidence）',
    () {
      test('#E1 复现只数「未移除」历史行（resolved 计入 / removed 不计）', () async {
        final prior = await sessionRepo.createBlankSession();
        // prior P034：resolved 且 removed_at IS NULL ⇒ 计入（SQL 不筛 status）
        await insertActive(
          id: 'pr-p034',
          sessionId: prior,
          syndromeId: 'P034',
          name: '零回指过载',
          severity: 'L2',
          status: 'resolved',
          resolvedAt: 20,
        );
        // prior P017：removed_at 有值 ⇒ 不计
        await insertActive(
          id: 'pr-p017',
          sessionId: prior,
          syndromeId: 'P017',
          name: '跳跃叙事/过度概括',
          severity: 'L2',
          removedAt: 111,
        );
        // prior P005：正常 active 一条 ⇒ 计入
        await insertActive(
          id: 'pr-p005',
          sessionId: prior,
          syndromeId: 'P005',
          name: '句式节奏单一',
          severity: 'L2',
        );

        final sid = await sessionRepo.createBlankSession();
        await repo.commitDiagnosis(
          DiagnosisInput(
            sessionId: sid,
            messageId: 'm-e1',
            syndromes: const [
              {
                'syndrome_id': 'P005',
                'name': 'a',
                'severity': 'L2',
                'evidence': ['她把手缩回了袖子里'],
              },
              {
                'syndrome_id': 'P017',
                'name': 'b',
                'severity': 'L2',
                'evidence': ['他忽然出现在城门口'],
              },
              {
                'syndrome_id': 'P034',
                'name': 'c',
                'severity': 'L2',
                'evidence': ['他把那封信递给了她'],
              },
            ],
            suggestedActions: const [],
            confidence: 0.8,
          ),
        );

        final got = await repo.listActiveProblems(sid);
        final byId = {for (final v in got) v.syndromeId: v.evidenceConfidence};
        expect(byId['P005'], 0.7, reason: 'prior 1 → occ 2 → 0.55 + 0.15');
        expect(
          byId['P017'],
          0.55,
          reason: 'removed 行不计 → occ 1 → 0.55（去过滤 ⇒ 0.7 红）',
        );
        expect(byId['P034'], 0.7, reason: 'resolved 未移除仍计入 → occ 2 → 0.70');
      });
    },
  );

  // ════════════ F · resolvePendingLifecycle ════════════

  group('F · resolvePendingLifecycle（经 commitDiagnosis 生命周期裁决）', () {
    const p034 = {'syndrome_id': 'P034', 'name': 'n1', 'severity': 'L2'};
    const p017 = {'syndrome_id': 'P017', 'name': 'n2', 'severity': 'L2'};
    const p005 = {'syndrome_id': 'P005', 'name': 'n3', 'severity': 'L2'};

    Future<Map<String, String>> statusesByMessage(String sid) async {
      final rows = await repo.listAllDiagnosisHistory(sid);
      return {for (final r in rows) r.messageId: r.status};
    }

    test('#F1 pending ⊆ confirmed → 旧 pending 行升 confirmed', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'm1p',
          syndromes: const [p034, p017],
          suggestedActions: const [],
          confidence: 0.8,
          isTeachingRound: true,
        ),
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'm1c',
          syndromes: const [p034, p017],
          suggestedActions: const [],
          confidence: 0.8,
        ),
      );
      expect(
        await statusesByMessage(sid),
        {'m1p': 'confirmed', 'm1c': 'confirmed'},
        reason: 'pending 症候集 ⊆ confirmed 症候集 ⇒ 升级（三元写反 ⇒ 红）',
      );
    });

    test('#F2 pending ⊄ confirmed → 旧 pending 行变 replaced', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'm2p',
          syndromes: const [p034],
          suggestedActions: const [],
          confidence: 0.8,
          isTeachingRound: true,
        ),
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'm2c',
          syndromes: const [p005],
          suggestedActions: const [],
          confidence: 0.8,
        ),
      );
      expect(
        await statusesByMessage(sid),
        {'m2p': 'replaced', 'm2c': 'confirmed'},
        reason: 'pending 症候集不在新 confirmed 内 ⇒ 置 replaced（不删行）',
      );
    });

    test('#F3 教学轮（写 pending）不触发裁决：旧 pending 行保持 pending', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'm3p',
          syndromes: const [p034],
          suggestedActions: const [],
          confidence: 0.8,
          isTeachingRound: true,
        ),
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'm3p2',
          syndromes: const [p017],
          suggestedActions: const [],
          confidence: 0.8,
          isTeachingRound: true,
        ),
      );
      final statuses = await statusesByMessage(sid);
      expect(statuses['m3p'], 'pending', reason: '教学轮路径不调裁决（pending 行互相不升级）');
    });
  });

  // ════════════ G · export 可达性 + 新库直调 ════════════

  group('G · export 可达性与新库直调', () {
    test('#G1 ActiveProblemView / SyndromeFlatEntry 经宿主 export 仍可取', () {
      final v = ActiveProblemView(
        syndromeId: 'P001',
        syndromeName: '情绪标签化',
        severity: 'L1',
        confirmationStatus: 'suspected',
        teachingState: 'identified',
        confirmedAt: 10,
        evidenceConfidence: 0.55,
        formFactCount: 2,
        formStructure: 'narrative',
      );
      expect(v, isA<views.ActiveProblemView>());
      expect(v.syndromeId, 'P001');
      expect(v.syndromeName, '情绪标签化');
      expect(v.severity, 'L1');
      expect(v.confirmationStatus, 'suspected');
      expect(v.teachingState, 'identified');
      expect(v.confirmedAt, 10);
      expect(v.evidenceConfidence, 0.55);
      expect(v.formFactCount, 2);
      expect(v.formStructure, 'narrative');

      final e = SyndromeFlatEntry(
        syndromeId: 'P002',
        syndromeName: '信息倾泻',
        severity: 'L3',
        timestamp: 7,
        sessionId: 's-x',
      );
      expect(e, isA<views.SyndromeFlatEntry>());
      expect(e.syndromeId, 'P002');
      expect(e.syndromeName, '信息倾泻');
      expect(e.severity, 'L3');
      expect(e.timestamp, 7);
      expect(e.sessionId, 's-x');
    });

    test('#G2 新库直调 buildTopSyndromes：截断 3 条 + severity 排序 + 注册表反查', () async {
      final sid = await sessionRepo.createBlankSession();
      await insertActive(
        id: 'g1',
        sessionId: sid,
        syndromeId: 'P001',
        name: '错名A',
        severity: 'L1',
      );
      await insertActive(
        id: 'g2',
        sessionId: sid,
        syndromeId: 'P002',
        name: '错名B',
        severity: 'L3',
      );
      await insertActive(
        id: 'g3',
        sessionId: sid,
        syndromeId: 'P999',
        name: '未知名',
        severity: 'L2',
      );
      await insertActive(
        id: 'g4',
        sessionId: sid,
        syndromeId: 'P003',
        name: '更低',
        severity: 'L1',
      );
      final rows = await (db.select(
        db.activeProblems,
      )..where((t) => t.sessionId.equals(sid))).get();

      final out = views.buildTopSyndromes(rows);
      expect(out, const [
        {'syndrome_id': 'P002', 'name': '信息倾泻', 'severity': 'L3'},
        {'syndrome_id': 'P999', 'name': '未知名', 'severity': 'L2'},
        {'syndrome_id': 'P001', 'name': '情绪标签化', 'severity': 'L1'},
      ]);
      expect(
        rows.first.syndromeId,
        'P002',
        reason: '入参 list 被原地 sort（改前既有副作用，保留对照）',
      );
    });
  });

  // ════════════ S · 新库直调 row_support ════════════

  group('S · 新库诊断直调 row_support', () {
    test(
      '#S1 countSyndromeOccurrences：removed 不计 / resolved 未移除计 / 空入参',
      () async {
        final sid = await sessionRepo.createBlankSession();
        await insertActive(
          id: 'x1',
          sessionId: sid,
          syndromeId: 'P034',
          name: 'n',
          severity: 'L2',
          status: 'resolved',
          resolvedAt: 20,
        );
        await insertActive(
          id: 'x2',
          sessionId: sid,
          syndromeId: 'P017',
          name: 'n',
          severity: 'L2',
          removedAt: 111,
        );
        await insertActive(
          id: 'x3',
          sessionId: sid,
          syndromeId: 'P005',
          name: 'n',
          severity: 'L2',
        );
        await insertActive(
          id: 'x4',
          sessionId: sid,
          syndromeId: 'P011',
          name: 'n',
          severity: 'L2',
        );

        final got = await support.countSyndromeOccurrences(db, const [
          {'syndrome_id': 'P034'},
          {'syndrome_id': 'P017'},
          {'syndrome_id': 'P005'},
          {'syndrome_id': ''},
          {'name': 'no-id'},
        ]);
        expect(
          got,
          {'P034': 1, 'P005': 1},
          reason:
              'P017 removed 不计；P034 resolved 未移除计；空 id / 无 id 跳过；'
              '未问到的 P011 不出现',
        );
        expect(await support.countSyndromeOccurrences(db, const []), isEmpty);
      },
    );

    test(
      '#S2 resolvePendingLifecycle：升级 / 替换 / 非 pending 与别 session 不动',
      () async {
        final s1 = await sessionRepo.createBlankSession();
        final s2 = await sessionRepo.createBlankSession();
        await insertDiagnosisRow(
          sessionId: s1,
          messageId: 'p-up',
          status: 'pending',
          syndromes: '[{"syndrome_id":"P034"},{"syndrome_id":"P017"}]',
        );
        await insertDiagnosisRow(
          sessionId: s1,
          messageId: 'p-rep',
          status: 'pending',
          syndromes: '[{"syndrome_id":"P011"}]',
        );
        await insertDiagnosisRow(
          sessionId: s1,
          messageId: 'c-old',
          status: 'confirmed',
          syndromes: '[{"syndrome_id":"P005"}]',
        );
        await insertDiagnosisRow(
          sessionId: s2,
          messageId: 'p-other',
          status: 'pending',
          syndromes: '[{"syndrome_id":"P034"}]',
        );

        await support.resolvePendingLifecycle(db, s1, const [
          {'syndrome_id': 'P034'},
          {'syndrome_id': 'P017'},
        ]);

        final s1rows = await repo.listAllDiagnosisHistory(s1);
        final byMsg = {for (final r in s1rows) r.messageId: r.status};
        expect(byMsg['p-up'], 'confirmed');
        expect(byMsg['p-rep'], 'replaced');
        expect(byMsg['c-old'], 'confirmed', reason: '非 pending 行不动');

        final s2rows = await repo.listAllDiagnosisHistory(s2);
        expect(s2rows.single.status, 'pending', reason: '跨 session 不串');
      },
    );
  });
}
