// ─────────────────────────────────────────────────────────────
// C1-5 第 0 步：MessageInjector 装配级用例（改完必须不变的网）
//
// 背景：lib/services/message_injector.dart 是仓内最大的服务文件，本轮正在被改
// （WorldFactGate 接入），后续三批拆分目标 = 设定注入 / 世界事实注入 / 消息装配。
// 本文件只补装配级用例：从公开入口入参一路断言到最终 messages 列表，不看内部
// 私有方法调用；外部依赖（仓储）走内存库真实装配，不 mock 被测装配逻辑本身。
//
// 断言口径：golden（钉住当前行为）。若认为某段当前行为是缺陷，不在本文件迁就
// 判断，另在交付说明单列。
//
// 覆盖：
//   组 1 设定注入：人物名片 / 自定义设定段在诊断轮进 messages；纯教学轮反证。
//   组 2 世界事实注入：gate 放行（不一致块进上下文）/ 拦下（evidence 核不上
//       正文则不参与冲突检测）两条路径的 messages 差异。
//   组 3 其余公开入口装配形状：引用 / 事实协议 / 画像 / 尾部提示。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/setting_entry_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/data/repositories/world_fact_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/character_types.dart';

/// 章节正文：断言 evidence 取自其中逐字句（gate 放行路径）。
const String _chapterContent =
    '他站在窗前，望着远处连绵的山峦。\n'
    '夜色渐深，街灯次第亮起。\n'
    '她合上那封信，转身走向书桌。\n'
    '窗外的风停了。\n';

/// 诊断请求（含 marker「写作诊断分析」）。
String _diag(String body) => '请对以下内容进行写作诊断分析：\n\n$body';

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late String sessionId;
  late String chapterId;
  late String manuscriptId;
  late CharacterFactRepository factRepo;
  late WorldFactRepository worldRepo;
  late SettingEntryRepository settingRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    sessionId = await sessionRepo.createBlankSession();
    factRepo = CharacterFactRepository(db);
    worldRepo = WorldFactRepository(db);
    settingRepo = SettingEntryRepository(db);

    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    final refRepo = ReferenceRepository(db);
    manuscriptId = await msRepo.createManuscript(title: '测试稿');
    chapterId = await chRepo.createChapter(
      manuscriptId,
      title: '第一章',
      content: _chapterContent,
    );
    await refRepo.addReference(
      sessionId,
      'chapter',
      chapterId,
      isPrimary: true,
    );
  });

  tearDown(() async => db.close());

  MessageInjector buildInjector() => MessageInjector(
    sessionRepo: sessionRepo,
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: StudentModelRepository(db),
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    manuscriptRepo: ManuscriptRepository(db),
    diagnosisCommitter: DiagnosisCommitter(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
    ),
    characterFactRepo: factRepo,
    worldFactRepo: worldRepo,
    settingEntryRepo: settingRepo,
    material: const MaterialCapabilityImpl(),
  );

  /// 种子一个人物「林晚」：confirmed 断言 + 身份值。
  Future<void> seedLinwan() => factRepo.upsertCharacter(
    manuscriptId: manuscriptId,
    name: '林晚',
    firstSeenChapter: 1,
    assertions: const [
      CharacterAssertion(
        attribute: '身份',
        value: '女捕快',
        chapter: 1,
        timestamp: 1,
        status: 'confirmed',
      ),
    ],
  );

  /// 种子一条勾选「参与诊断」的自定义设定「聚灵阵」。
  Future<void> seedParticipatingSetting() async {
    final id = await settingRepo.createEntry(
      manuscriptId: manuscriptId,
      category: '阵法',
      name: '聚灵阵',
      description: '聚灵之阵，方圆十里灵气汇聚',
    );
    await settingRepo.setParticipate(id, true);
  }

  /// 种子世界观主题「灵气体系」：同属性两条跨章断言。
  /// [secondEvidence] 为第二条断言的 evidence —— 放行路径传逐字落在正文里的
  /// 句子；拦下路径传正文里不存在的杜撰摘录。
  Future<void> seedWorld({required String secondEvidence}) =>
      worldRepo.upsertWorld(
        manuscriptId: manuscriptId,
        name: '灵气体系',
        assertions: [
          const CharacterAssertion(
            attribute: '浓度',
            value: '稀薄',
            chapter: 1,
            timestamp: 1,
            status: 'confirmed',
            evidence: '窗外的风停了',
          ),
          CharacterAssertion(
            attribute: '浓度',
            value: '充沛',
            chapter: 2,
            timestamp: 2,
            status: 'confirmed',
            evidence: secondEvidence,
          ),
        ],
      );

  /// 走装配链：引用 → 章节观察（设定 / 世界事实注入都在这条链上）。
  Future<List<ChatMessage>> runChapterObservations(String content) async {
    final injector = buildInjector();
    final messages = <ChatMessage>[];
    final refs = await injector.injectReferences(
      sessionId: sessionId,
      messages: messages,
      markStage: (_) {},
    );
    await injector.injectChapterObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: refs.primaryRef,
      messages: messages,
      markStage: (_) {},
    );
    return messages;
  }

  // ════════════════════════════════════════════════════════════════
  // 组 1 · 设定注入（人物名片 / 自定义设定 → system 消息）
  // ════════════════════════════════════════════════════════════════

  test('1.1 诊断轮：人物名片经命中展开段进 messages', () async {
    await seedLinwan();

    final messages = await runChapterObservations(_diag('林晚和这一章的节奏怎么样？'));

    // 锁（设定注入支）：注入段全部落 system 角色，不产 user/assistant。
    expect(messages.every((m) => m.role == 'system'), isTrue);
    final joined = messages.map((m) => m.content).join('\n');
    // 锁（设定注入支）：人物名片经「正文命中展开」通道装配进上下文，
    // 含人物名与属性=值片段。
    expect(joined, contains('## 设定资料库（正文命中展开）'));
    expect(joined, contains('人物「林晚」：身份=女捕快'));
  });

  test('1.2 诊断轮：勾选参与诊断的自定义设定整条进 messages', () async {
    await seedParticipatingSetting();

    final messages = await runChapterObservations(_diag('这一章的阵法设定合不合理？'));

    final joined = messages.map((m) => m.content).join('\n');
    // 锁（设定注入支）：用户勾选的自定义设定整条进上下文（类别 + 名称 + 正文）。
    expect(joined, contains('【作品自定义设定（用户勾选参与诊断）】'));
    expect(joined, contains('聚灵阵'));
    expect(joined, contains('聚灵之阵，方圆十里灵气汇聚'));
  });

  test('1.3 纯教学轮（无 marker）：设定段零注入（反证诊断轮守卫）', () async {
    await seedLinwan();
    await seedParticipatingSetting();
    await seedWorld(secondEvidence: '夜色渐深');

    // 中性闲聊，不含「写作诊断分析」marker。
    final messages = await runChapterObservations('今天写得有点卡，不知道怎么往下接。');

    final joined = messages.map((m) => m.content).join('\n');
    // 锁（设定注入支）：hit / pinned / participating / world 各段统一受诊断轮
    // 守卫；纯教学轮这些段都不出现。引用段不守卫，仍可在 messages 里。
    expect(joined, isNot(contains('## 设定资料库（正文命中展开）')));
    expect(joined, isNot(contains('【作品自定义设定（用户勾选参与诊断）】')));
    expect(joined, isNot(contains('## 设定资料库（世界观·正文命中）')));
  });

  // ════════════════════════════════════════════════════════════════
  // 组 2 · 世界事实注入（WorldFactGate 放行 / 拦下）
  // ════════════════════════════════════════════════════════════════

  test('2.1 gate 放行：evidence 逐字在本章正文 → 设定不一致块进 messages', () async {
    await seedWorld(secondEvidence: '夜色渐深');

    final messages = await runChapterObservations(_diag('灵气体系这一章的节奏怎么样？'));

    final joined = messages.map((m) => m.content).join('\n');
    // 锁（世界事实支）：命中主题展开段在。
    expect(joined, contains('## 设定资料库（世界观·正文命中）'));
    expect(joined, contains('主题「灵气体系」：浓度=稀薄；浓度=充沛'));
    // 锁（世界事实支）：两条跨章断言都通过 evidence 门禁 ⇒ 不一致观察装配进
    // 上下文，含主题、属性、前后值与章节序数。
    expect(joined, contains('命中主题存在设定不一致'));
    expect(joined, contains('「灵气体系」浓度：第1章「稀薄」→ 第2章「充沛」'));
  });

  test('2.2 gate 拦下：evidence 不在本章正文 → 不产冲突行（仅留命中展开）', () async {
    await seedWorld(secondEvidence: '一句根本不在本章正文里的杜撰摘录');

    final messages = await runChapterObservations(_diag('灵气体系这一章的节奏怎么样？'));

    final joined = messages.map((m) => m.content).join('\n');
    // 防假绿：命中主题展开段仍在（golden：排除只作用于冲突检测，不删展开行）。
    expect(joined, contains('主题「灵气体系」：浓度=稀薄；浓度=充沛'));
    // 锁（世界事实支）：第二条断言 evidence 核不上本章正文 ⇒ 不参与冲突检测，
    // messages 里不出现不一致块，也不出现第2章取值的冲突行。
    expect(joined, isNot(contains('命中主题存在设定不一致')));
    expect(joined, isNot(contains('第2章「充沛」')));
  });

  // ════════════════════════════════════════════════════════════════
  // 组 3 · 其余公开入口装配形状（消息装配支 · 入口侧）
  // ════════════════════════════════════════════════════════════════

  test('3.1 injectReferences：有引用 → 引用上下文进 messages；空引用 → 不增消息', () async {
    final injector = buildInjector();

    // 有引用：会话已挂章节主引用。
    final seeded = <ChatMessage>[];
    final refs = await injector.injectReferences(
      sessionId: sessionId,
      messages: seeded,
      markStage: (_) {},
    );
    // 锁（消息装配支）：主引用被解析出来，引用上下文装配进 system 消息。
    expect(refs.primaryRef?.refType, 'chapter');
    expect(seeded, hasLength(1));
    expect(seeded.first.role, 'system');
    expect(seeded.first.content, contains('## 引用内容'));

    // 空引用：另开会话，仓储无任何引用。
    final emptySession = await sessionRepo.createBlankSession();
    final fresh = buildInjector();
    final emptyMessages = <ChatMessage>[];
    final emptyRefs = await fresh.injectReferences(
      sessionId: emptySession,
      messages: emptyMessages,
      markStage: (_) {},
    );
    // 锁（消息装配支）：无引用时不增消息、主引用为 null（零成本降级）。
    expect(emptyRefs.primaryRef, isNull);
    expect(emptyMessages, isEmpty);
  });

  test('3.2 injectOutlineFactsAndFiles：空事实库 → 事实协议段按当前行为装配', () async {
    final injector = buildInjector();
    final messages = <ChatMessage>[];
    final refs = await injector.injectReferences(
      sessionId: sessionId,
      messages: messages,
      markStage: (_) {},
    );

    final before = messages.length;
    await injector.injectOutlineFactsAndFiles(
      content: '随便写点',
      primaryRef: refs.primaryRef,
      messages: messages,
      markStage: (_) {},
    );

    // 锁（消息装配支，golden）：空事实库下当前仍追加一条 YS_FACT 事实协议提示；
    // 行为若日后变更（无事实则不注入），本断言先变红再谈拆分。
    expect(messages, hasLength(before + 1));
    expect(messages.last.role, 'system');
    expect(messages.last.content, contains('## 时序知识图谱事实沉淀（输出顺序约束）'));
  });

  test('3.3 injectProfileAndIntents：空 DB 中性内容 → 不增消息、不产非 system 角色', () async {
    final injector = buildInjector();
    final messages = <ChatMessage>[];

    await injector.injectProfileAndIntents(
      sessionId: sessionId,
      content: '他推开门，风灌了进来。',
      messages: messages,
      markStage: (_) {},
    );

    // 锁（消息装配支）：无画像 / 无教学计划延续记录时零注入；不产 user/assistant。
    expect(messages, isEmpty);
  });

  test('3.4 injectTrailingHints：中性 compose → 尾部提示零注入', () async {
    final injector = buildInjector();
    final messages = <ChatMessage>[];

    injector.injectTrailingHints(
      sessionId: sessionId,
      content: '他推开门，风灌了进来，桌上的信纸被吹落在地。',
      messages: messages,
    );

    // 锁（消息装配支）：中性内容不命中意图向量 / 颗粒度提示 / 前提教学，尾部
    // 不增消息；不产 user/assistant。
    expect(messages, isEmpty);
  });
}
