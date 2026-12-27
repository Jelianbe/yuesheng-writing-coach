// ─────────────────────────────────────────────────────────────
// 会话记录导出 v1.1：单元测试
//
// 覆盖：
//   buildSessionsExportJson（纯函数）：
//     #1 完整数据 → meta/session/diagnoses 全字段透传
//     #2 剔除原文开关 → 消息 / 练习 / 引文换占位
//     #3 坏 JSON 字符串 → 防御性降级为空值
//     #4 文件名 → 非法字符过滤 + 单/多会话回退
//   collectSessionExport（IO 编排，内存库）：
//     #5 多会话组装 → sessions 数组 + 计数
//     #6 错误日志按 context.sessionId 匹配 + 脱敏
//     #7 llmStats 聚合 llm_call 埋点
//     #8 空选择 → null；#9 collectLatestSessionExport 取最新
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/services/session_export_io.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => db.close());

  /// 作品 + 会话 s1（2 消息 / 1 诊断 / 1 训练 / 2 角色事实）+ 会话 s2（1 消息）。
  Future<void> seedFullSession() async {
    await db
        .into(db.manuscripts)
        .insert(
          ManuscriptsCompanion.insert(id: 'm1', title: const Value('测试作品')),
        );
    await db
        .into(db.chapters)
        .insert(ChaptersCompanion.insert(id: 'c1', manuscriptId: 'm1'));
    await db
        .into(db.sessions)
        .insert(
          SessionsCompanion.insert(
            id: 's1',
            title: const Value('新书打磨'),
            manuscriptId: const Value('m1'),
            chapterId: const Value('c1'),
            pinned: const Value(1),
            updatedAt: const Value(1700000100),
          ),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'msg1',
            sessionId: 's1',
            role: 'user',
            content: '雨落在青瓦上，她想起父亲。',
            timestamp: const Value(1700000000),
          ),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'msg2',
            sessionId: 's1',
            role: 'assistant',
            content: '这句场景与情绪贴得很近。',
          ),
        );
    await db
        .into(db.diagnosisResults)
        .insert(
          DiagnosisResultsCompanion.insert(
            id: 'd1',
            sessionId: 's1',
            messageId: 'msg1',
            syndromes: Value(
              jsonEncode([
                {
                  'syndrome_id': 'P001',
                  'severity': 'L2',
                  'evidence': ['雨砸在瓦上，父亲的脸在雨里碎了。'],
                },
              ]),
            ),
            suggestedActions: const Value('["rewrite"]'),
            feedbackSummary: const Value('情绪表达依赖直陈'),
            confidence: const Value(0.82),
            timestamp: const Value(1700000005),
            targetRefType: const Value('chapter'),
            targetRefId: const Value('c1'),
            status: const Value('confirmed'),
            modelId: const Value('test-model'),
            promptVersion: const Value('pv1'),
            ruleVersion: const Value('rv1'),
            temperatureTier: const Value('balanced'),
            rawSyndromeIds: const Value('["P001"]'),
          ),
        );
    await db
        .into(db.trainingResults)
        .insert(
          TrainingResultsCompanion.insert(
            id: 't1',
            sessionId: 's1',
            syndromeId: 'P001',
            taskType: 'rewrite',
            userContent: '雨砸在瓦上，父亲的脸在雨里碎了。',
            result: 'passed',
            score: const Value(0.9),
          ),
        );
    await db
        .into(db.characterFacts)
        .insert(
          CharacterFactsCompanion.insert(
            id: 'c1',
            manuscriptId: 'm1',
            name: '林晚',
            assertions: Value(
              jsonEncode([
                {'attribute': '身份', 'value': '修表匠', 'source': 'user'},
              ]),
            ),
            aliases: const Value('["晚晚"]'),
          ),
        );
    await db
        .into(db.sessions)
        .insert(
          SessionsCompanion.insert(
            id: 's2',
            title: const Value('自由对话'),
            updatedAt: const Value(1700000000),
          ),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'msg3',
            sessionId: 's2',
            role: 'user',
            content: '随便聊聊。',
          ),
        );
  }

  Future<List<SessionExportBundle>> buildBundles(
    List<SessionRow> sessions, {
    bool redactContent = false,
  }) async {
    final result = await collectSessionExport(
      db,
      sessions: sessions,
      redactContent: redactContent,
    );
    expect(result, isNotNull);
    final out = <SessionExportBundle>[];
    // 直接从库重建 bundle，供纯函数断言用。
    final sessionRepo = SessionRepository(db);
    final diagnosisRepo = DiagnosisRepository(db);
    final trainingRepo = TrainingResultRepository(db);
    final factRepo = CharacterFactRepository(db);
    for (final s in sessions) {
      final messages = await sessionRepo.listMessages(s.id);
      final diagnoses = await diagnosisRepo.getAllDiagnosisRows(
        sessionId: s.id,
      );
      final training = await trainingRepo.queryBySession(s.id);
      final facts = s.manuscriptId == null
          ? const <CharacterFact>[]
          : await factRepo.listCharacters(s.manuscriptId!);
      out.add(
        SessionExportBundle(
          session: s,
          messages: messages,
          diagnoses: diagnoses,
          trainingResults: training,
          characterFacts: facts,
          rangeRuns: const [],
          crossChapter: const [],
          errors: const [],
          llmStats: const {},
        ),
      );
    }
    return out;
  }

  test('#1 完整数据 → meta 1.1 / session 新字段 / diagnosis 全字段透传', () async {
    await seedFullSession();
    final sessions = await SessionRepository(db).listSessions();
    final bundles = await buildBundles(sessions);

    final json = buildSessionsExportJson(
      bundles: bundles,
      appVersion: '0.6.5',
      appBuild: '1',
      platform: 'android',
      exportedAt: 1700000200,
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;

    final meta = decoded['meta'] as Map;
    expect(meta['exportVersion'], '1.1');
    expect(meta['appVersion'], '0.6.5');
    expect(meta['appBuild'], '1');
    expect(meta['platform'], 'android');
    expect(meta['redactContent'], isFalse);

    final list = decoded['sessions'] as List;
    expect(list.length, 2);
    final s1 = (list[0] as Map)['session'] as Map;
    expect(s1['id'], 's1');
    expect(s1['title'], '新书打磨');
    expect(s1['manuscriptId'], 'm1');
    expect(s1['chapterId'], 'c1');
    expect(s1['pinned'], isTrue);
    expect(s1['diagnosisSummary'], isA<Map<String, dynamic>>());

    final dx = ((list[0] as Map)['diagnoses'] as List)[0] as Map;
    expect(dx['targetRefType'], 'chapter');
    expect(dx['targetRefId'], 'c1');
    expect(dx['status'], 'confirmed');
    expect(dx['modelId'], 'test-model');
    expect(dx['promptVersion'], 'pv1');
    expect(dx['ruleVersion'], 'rv1');
    expect(dx['temperatureTier'], 'balanced');
    expect(dx['rawSyndromeIds'], ['P001']);
    expect(dx['excludedJson'], isEmpty);
  });

  test('#2 剔除原文 → 消息 / 练习 / 引文换占位', () async {
    await seedFullSession();
    final sessions = await SessionRepository(db).listSessions();
    final bundles = await buildBundles(sessions, redactContent: true);

    final json = buildSessionsExportJson(
      bundles: bundles,
      appVersion: '0.6.5',
      platform: 'android',
      redactContent: true,
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    final s1 = decoded['sessions'][0] as Map;

    final msg0 = (s1['messages'] as List)[0] as Map;
    expect(msg0['content'], '[已剔除·13 字]');

    final tr = (s1['trainingResults'] as List)[0] as Map;
    expect(tr['userContent'], '[已剔除·16 字]');

    final dx = (s1['diagnoses'] as List)[0] as Map;
    final ev = ((dx['syndromes'] as List)[0] as Map)['evidence'] as List;
    expect(ev[0], '[已剔除·16 字]');
  });

  test('#3 坏 JSON 字符串 → 降级为空值，不抛出', () async {
    await db.into(db.sessions).insert(SessionsCompanion.insert(id: 's1'));
    await db
        .into(db.diagnosisResults)
        .insert(
          DiagnosisResultsCompanion.insert(
            id: 'd1',
            sessionId: 's1',
            messageId: 'msg1',
            syndromes: const Value('not-json'),
            suggestedActions: const Value('{broken'),
            excludedJson: const Value(']]]'),
            rawSyndromeIds: const Value('??'),
          ),
        );
    final sessions = await SessionRepository(db).listSessions();
    final bundles = await buildBundles(sessions);

    final json = buildSessionsExportJson(
      bundles: bundles,
      appVersion: '0.6.5',
      platform: 'android',
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    final dx = (decoded['sessions'][0] as Map)['diagnoses'][0] as Map;
    expect(dx['syndromes'], isEmpty);
    expect(dx['suggestedActions'], isEmpty);
    expect(dx['excludedJson'], isEmpty);
    expect(dx['rawSyndromeIds'], isEmpty);
  });

  test('#4 文件名 → 非法字符过滤 + 单/多会话回退', () {
    final one = sessionExportFileName(sessionLabel: '新书/打磨:第一章?');
    expect(one.contains('/'), isFalse);
    expect(one.contains(':'), isFalse);
    expect(one.startsWith('会话记录-新书打磨第一章-'), isTrue);

    final multi = sessionExportFileName(sessionLabel: null, sessionCount: 2);
    expect(multi.startsWith('多会话-'), isTrue);
  });

  test('#5 多会话组装 → sessions 数组 + 计数', () async {
    await seedFullSession();
    final sessions = await SessionRepository(db).listSessions();
    final result = await collectSessionExport(db, sessions: sessions);

    expect(result!.sessionCount, 2);
    expect(result.messageCount, 3);
    expect(result.diagnosisCount, 1);
    final decoded = jsonDecode(result.json) as Map<String, dynamic>;
    expect((decoded['sessions'] as List).length, 2);
  });

  test('#6 错误日志按 context.sessionId 匹配，且脱敏不出现 token', () async {
    await seedFullSession();
    await db
        .into(db.errorLogs)
        .insert(
          ErrorLogsCompanion.insert(
            id: 'e1',
            level: const Value('error'),
            category: const Value('api'),
            message: '调用失败 Authorization: Bearer sk-secret-abc',
            context: Value(jsonEncode({'sessionId': 's1', 'event': 'x'})),
          ),
        );
    await db
        .into(db.errorLogs)
        .insert(
          ErrorLogsCompanion.insert(
            id: 'e2',
            level: const Value('error'),
            category: const Value('api'),
            message: '别的会话错误',
            context: Value(jsonEncode({'sessionId': 's2'})),
          ),
        );

    final s1 = (await SessionRepository(
      db,
    ).listSessions()).firstWhere((r) => r.id == 's1');
    final result = await collectSessionExport(db, sessions: [s1]);
    final decoded = jsonDecode(result!.json) as Map<String, dynamic>;
    final errors = (decoded['sessions'][0] as Map)['errors'] as List;
    expect(errors.length, 1);
    final msg = (errors[0] as Map)['message'] as String;
    expect(msg.contains('sk-secret-abc'), isFalse, reason: 'token 必须被脱敏');
    expect(msg.contains('***'), isTrue);
  });

  test('#7 llmStats 聚合 llm_call 埋点', () async {
    await seedFullSession();
    await db
        .into(db.errorLogs)
        .insert(
          ErrorLogsCompanion.insert(
            id: 'l1',
            level: const Value('info'),
            category: const Value('api'),
            message: '[llm_call] diagnosis/chat',
            context: Value(
              jsonEncode({
                'event': 'llm_call',
                'session_id': 's1',
                'prompt_tokens': 100,
                'completion_tokens': 50,
                'cached_tokens': 20,
                'miss_tokens': 80,
                'reasoning_tokens': 10,
              }),
            ),
          ),
        );

    final s1 = (await SessionRepository(
      db,
    ).listSessions()).firstWhere((r) => r.id == 's1');
    final result = await collectSessionExport(db, sessions: [s1]);
    final decoded = jsonDecode(result!.json) as Map<String, dynamic>;
    final stats = (decoded['sessions'][0] as Map)['llmStats'] as Map;
    expect(stats['calls'], 1);
    expect(stats['promptTokens'], 100);
    expect(stats['completionTokens'], 50);
    expect(stats['cachedTokens'], 20);
    expect(stats['missTokens'], 80);
    expect(stats['reasoningTokens'], 10);
  });

  test('#7b 未匹配到 llm_call 埋点 → unavailable，不补零', () async {
    await seedFullSession();
    // s2 无任何 llm_call 埋点：不得输出 calls:0 / token 零读数。
    final s2 = (await SessionRepository(
      db,
    ).listSessions()).firstWhere((r) => r.id == 's2');
    final result = await collectSessionExport(db, sessions: [s2]);
    final decoded = jsonDecode(result!.json) as Map<String, dynamic>;
    final stats = (decoded['sessions'][0] as Map)['llmStats'] as Map;
    expect(stats['unavailable'], isTrue);
    expect(stats['reason'], contains('llm_call 埋点'));
    expect(stats.containsKey('calls'), isFalse);
    expect(stats.containsKey('promptTokens'), isFalse);
  });

  test('#8 空选择 → null', () async {
    expect(await collectSessionExport(db, sessions: []), isNull);
  });

  test('#9 collectLatestSessionExport → 取 updatedAt 最新', () async {
    await seedFullSession();
    final result = await collectLatestSessionExport(db);
    expect(result!.sessionCount, 1);
    final decoded = jsonDecode(result.json) as Map<String, dynamic>;
    final sid = (decoded['sessions'][0] as Map)['session']['id'];
    expect(sid, 's1');
  });

  test('#10 剔除原文 → 累加卡行引文也换占位（rangeRuns.rows.evidence）', () async {
    await seedFullSession();
    final session = (await SessionRepository(db).listSessions()).first;
    final messages = await SessionRepository(db).listMessages(session.id);
    const quote = '原文引文一段';
    final bundle = SessionExportBundle(
      session: session,
      messages: messages,
      diagnoses: const [],
      trainingResults: const [],
      characterFacts: const [],
      rangeRuns: const [
        {
          'run': {'status': 'completed', 'fromNo': 1, 'toNo': 3},
          'rows': [
            {
              'syndromeId': 'P002',
              'name': '信息倾泻',
              'severity': 'L2',
              'chapterOrders': [1, 2],
              'evidence': quote,
            },
          ],
        },
      ],
      crossChapter: const [],
      errors: const [],
      llmStats: const {},
    );

    final kept =
        jsonDecode(
              buildSessionsExportJson(
                bundles: [bundle],
                appVersion: '0.6.5',
                platform: 'android',
                exportedAt: 1700000300,
              ),
            )
            as Map<String, dynamic>;
    final keptRuns = (kept['sessions'][0] as Map)['rangeRuns'] as List;
    expect(((keptRuns[0] as Map)['rows'][0] as Map)['evidence'], quote);

    final redacted =
        jsonDecode(
              buildSessionsExportJson(
                bundles: [bundle],
                appVersion: '0.6.5',
                platform: 'android',
                redactContent: true,
                exportedAt: 1700000301,
              ),
            )
            as Map<String, dynamic>;
    final runs = (redacted['sessions'][0] as Map)['rangeRuns'] as List;
    final row = (runs[0] as Map)['rows'][0] as Map;
    expect(row['evidence'], '[已剔除·${quote.length} 字]');
    // 结构列（章号 / 症候 id）不受剔除影响，仍可读。
    expect(row['chapterOrders'], [1, 2]);
    expect(row['syndromeId'], 'P002');
  });
}
