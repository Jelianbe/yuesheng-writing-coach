// ─────────────────────────────────────────────────────────────
// diagnosis_noop_chapter_gate_test — confirmed 路径 replace 语义（2026-12-12）
//
// 背景：修前 commitDiagnosis 在 confirmed 路径做 NO_OP 记忆合并——同
// syndrome_id + 同 severity 即整批剔除，行内 syndromes 被剔空；同章改稿
// 后重诊，面板全空（真机实测上屏条数 5,0,5,0… 交替）。
//
// 修法（只动仓储落库路径）：confirmed 去掉 NO_OP 过滤，input.syndromes 全量
// 写入；同 session + 同章作用域内，事务里先删旧 confirmed 行再插本轮新行
// （replace，不是累加）。教学轮（pending）分支不动。章标识为 null 的 legacy
// 退化路径不删旧行、只全量写。schema / rawSyndromeIdsOf 取值 / 上屏条数不动。
//
// 本组钉四条：
//   ① 同章连跑两次：作用域行数 1，落库 5 条，raw 与期望全量一致
//   ② 同章连跑三次：作用域行数 1，每行 5 条，raw 三次完全一致（replace 非累加）
//   ③ 换章不串：另一章行不删除不改写，条数 / 章 id / raw ids 一字未变
//   ④ 反向闸：chapterHash == null 退化路径不删旧行、只全量写（不拿 null 判等删别章）
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_fingerprint.dart';
import 'package:writingcoach/types/diagnosis_fingerprint.dart';
import 'package:writingcoach/services/diagnosis_run_store.dart';

/// 固定两章归因键（直连构造，确定性；不走 buildDiagnosisFingerprint 正文哈希）。
DiagnosisFingerprint _fp(String chapterHash) => DiagnosisFingerprint(
  chapterHash: chapterHash,
  promptVersion: 'pv-replace-gate',
  ruleVersion: 'rv-replace-gate',
);

const _chapterA = 'chapter-hash-alpha-0001';
const _chapterB = 'chapter-hash-beta-0002';

const _expectedIds = ['P001', 'P002', 'P017', 'P018', 'P026'];

/// 与真机现场同形状的 5 条症候（P001/P002/P017/P018/P026 · L2）。
List<Map<String, dynamic>> _fiveSyndromes() => [
  for (final sid in _expectedIds)
    {'syndrome_id': sid, 'name': '症候$sid', 'severity': 'L2'},
];

int _syndromeCount(DiagnosisRow row) =>
    (jsonDecode(row.syndromes) as List).length;

Set<String> _rawIds(DiagnosisRow row) =>
    (jsonDecode(row.rawSyndromeIds!) as List).map((e) => e as String).toSet();

void main() {
  late AppDatabase db;
  late DiagnosisRepository repo;
  late SessionRepository sessionRepo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DiagnosisRepository(db);
    sessionRepo = SessionRepository(db);
  });

  tearDown(() => db.close());

  group('confirmed 路径 replace', () {
    test('① 同章连跑两次：作用域行数 1，落库 5 条，raw 全量一致', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-1',
          syndromes: _fiveSyndromes(),
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: _fp(_chapterA),
        ),
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-2',
          syndromes: _fiveSyndromes(),
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: _fp(_chapterA),
        ),
      );

      final rows = await repo.listDiagnosisHistory(sid);
      expect(rows, hasLength(1), reason: 'replace：同章两轮只留本轮一行，旧行事务内删除，不累加');
      final latest = rows.single;
      expect(_syndromeCount(latest), 5, reason: '本轮全量 5 条，不被剔空、不膨胀');
      expect(latest.syndromes, isNot('[]'), reason: '不得出现空行');
      expect(
        _rawIds(latest),
        _expectedIds.toSet(),
        reason: 'raw_syndrome_ids 与期望全量完全一致',
      );
    });

    test('② 同章连跑三次：行数 1，每行 5 条，raw 三次完全一致', () async {
      final sid = await sessionRepo.createBlankSession();
      for (var i = 1; i <= 3; i++) {
        await repo.commitDiagnosis(
          DiagnosisInput(
            sessionId: sid,
            messageId: 'msg-$i',
            syndromes: _fiveSyndromes(),
            suggestedActions: const [],
            confidence: 0.8,
            fingerprint: _fp(_chapterA),
          ),
        );
      }

      final rows = await repo.listDiagnosisHistory(sid);
      expect(rows, hasLength(1), reason: '三次连跑后作用域仍只有一行（replace）');
      final latest = rows.single;
      expect(_syndromeCount(latest), 5, reason: '单行 5 条，不膨胀到 10/15');
      expect(
        _rawIds(latest),
        _expectedIds.toSet(),
        reason: 'raw_syndrome_ids 三次连跑完全一致',
      );
    });

    test('③ 换章不串：另一章行不删除不改写，条数 / 章 id / raw ids 未变', () async {
      final sid = await sessionRepo.createBlankSession();
      // 第 2 章：P001 + P002（L2）
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-ch2',
          syndromes: [
            {'syndrome_id': 'P001', 'name': '口语化', 'severity': 'L2'},
            {'syndrome_id': 'P002', 'name': '信息倾泻', 'severity': 'L2'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: _fp(_chapterB),
        ),
      );
      // 第 1 章：P001 + P017（L2）——不得回删 / 改写第 2 章行
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-ch1',
          syndromes: [
            {'syndrome_id': 'P001', 'name': '口语化', 'severity': 'L2'},
            {'syndrome_id': 'P017', 'name': '论证跳跃', 'severity': 'L2'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: _fp(_chapterA),
        ),
      );

      final rows = await repo.listDiagnosisHistory(sid);
      expect(rows, hasLength(2), reason: '两章各留一行，跨章互不替换');

      final ch2 = rows.firstWhere((r) => r.messageId == 'msg-ch2');
      final ch1 = rows.firstWhere((r) => r.messageId == 'msg-ch1');

      // 第 2 章行原样保留：章 id、条数、raw ids 一字未变
      expect(ch2.chapterHash, _chapterB);
      expect(_syndromeCount(ch2), 2);
      expect(_rawIds(ch2), {'P001', 'P002'});
      // 第 1 章行写自己的全量症候
      expect(ch1.chapterHash, _chapterA);
      expect(_syndromeCount(ch1), 2);
      expect(_rawIds(ch1), {'P001', 'P017'});
    });

    test('④ 反向闸：chapterHash=null 退化路径不删旧行、只全量写', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-legacy-1',
          syndromes: [
            {'syndrome_id': 'P002', 'name': '信息倾泻', 'severity': 'L2'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
          // 不带 fingerprint ⇒ chapterHash 落库 NULL
        ),
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-legacy-2',
          syndromes: [
            {'syndrome_id': 'P002', 'name': '信息倾泻', 'severity': 'L2'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
        ),
      );

      final rows = await repo.listDiagnosisHistory(sid);
      expect(rows, hasLength(2), reason: 'null 章不进删除路径：旧行保留，新行全量 append');
      for (final row in rows) {
        expect(_syndromeCount(row), 1, reason: 'legacy 行全量写入，不被剔空');
        expect(row.chapterHash, isNull, reason: '未给指纹 ⇒ 章哈希恒 NULL');
      }
    });
  });

  // G10（2026-12-12）：归因键两列落库。修前 handler 只传 chapterText，
  // model_id / temperature_tier 恒 NULL ⇒ attributionComplete 恒 false，
  // 归组把「不同模型 / 不同温度档」当成同一次测量。
  group('G10 归因键落库', () {
    test('⑤ 指纹带 model / tier ⇒ 两列写实值，归组可得完整归因', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-attr',
          syndromes: _fiveSyndromes(),
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: DiagnosisFingerprint(
            chapterHash: _chapterA,
            promptVersion: 'pv-g10',
            ruleVersion: 'rv-g10',
            modelId: 'deepseek-flash',
            temperatureTier: 'steady',
          ),
        ),
      );

      final rows = await repo.listDiagnosisHistory(sid);
      final latest = rows.single;
      expect(latest.modelId, 'deepseek-flash', reason: 'model_id 必须写实，不得 NULL');
      expect(latest.temperatureTier, 'steady', reason: 'temperature_tier 必须写实');
      expect(latest.chapterHash, _chapterA);
      final group = groupDiagnoses(diagnosisRunsFrom(rows)).single;
      expect(
        group.attributionComplete,
        isTrue,
        reason: '章哈希 + 模型 + 温度档齐 ⇒ 归因完整',
      );
    });

    test('⑥ 指纹缺 model / tier ⇒ 两列 NULL（不写空串、不写假值）', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-noattr',
          syndromes: _fiveSyndromes(),
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: _fp(_chapterA),
        ),
      );

      final rows = await repo.listDiagnosisHistory(sid);
      final latest = rows.single;
      expect(latest.modelId, isNull, reason: '未传 ⇒ NULL，不是空串');
      expect(latest.temperatureTier, isNull);
      final group = groupDiagnoses(diagnosisRunsFrom(rows)).single;
      expect(group.attributionComplete, isFalse, reason: '缺键 = 不可判，不得冒充完整归因');
    });
  });

  // 裁 1（2026-12-12）：replace 由「删旧行」改为「标 status='replaced' 不删行」。
  // 旧行留给读数面（效果追踪 / 归组 / 观察窗口），面板与计数只看有效行。
  group('裁1 标 replaced 不删行', () {
    test('7 同章两次：全部行 2（1 confirmed + 1 replaced），有效行恒 1，面板条数 5→5', () async {
      final sid = await sessionRepo.createBlankSession();
      for (var i = 1; i <= 2; i++) {
        await repo.commitDiagnosis(
          DiagnosisInput(
            sessionId: sid,
            messageId: 'msg-r$i',
            syndromes: _fiveSyndromes(),
            suggestedActions: const [],
            confidence: 0.8,
            fingerprint: _fp(_chapterA),
          ),
        );
      }

      final all = await repo.listAllDiagnosisHistory(sid);
      expect(all, hasLength(2), reason: '旧行仍在（标 replaced），不是删除');
      expect(
        all.map((r) => r.status).toList(),
        ['confirmed', 'replaced'],
        reason: 'DESC：本轮 confirmed 在前，上一轮 replaced 在后',
      );
      expect(
        all.map(_syndromeCount).toList(),
        [5, 5],
        reason: '两行各持本轮全量 5 条 => 全量 10；不删行也不改写旧行内容',
      );

      final effective = await repo.listDiagnosisHistory(sid);
      expect(effective, hasLength(1), reason: '有效行（面板/计数面）恒 1');
      final latest = effective.single;
      expect(latest.status, 'confirmed');
      expect(_syndromeCount(latest), 5, reason: '面板条数 5->5，不进 replaced 行');
      expect(
        (await repo.getLatestDiagnosis(sid))!.id,
        latest.id,
        reason: '最新有效行就是本轮',
      );
    });

    test('8 效果追踪仍取得到上一次（getAllDiagnoses 含 replaced 行）', () async {
      final sid = await sessionRepo.createBlankSession();
      for (var i = 1; i <= 2; i++) {
        await repo.commitDiagnosis(
          DiagnosisInput(
            sessionId: sid,
            messageId: 'msg-eff-$i',
            syndromes: _fiveSyndromes(),
            suggestedActions: const [],
            confidence: 0.8,
            fingerprint: _fp(_chapterA),
          ),
        );
      }
      final flat = await repo.getAllDiagnoses(sessionId: sid);
      expect(flat, hasLength(10), reason: '5 症候 × 2 轮（旧行仍在）=> 效果追踪有 >=2 条可比');
      final p001 = flat.where((e) => e.syndromeId == 'P001').toList();
      expect(
        p001,
        hasLength(2),
        reason: '同症候两次出现，calculateEffectiveness 才能取 [0]/[1] 比严重度',
      );
    });
  });
}
