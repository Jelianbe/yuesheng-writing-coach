// ─────────────────────────────────────────────────────────────
// T-20261024-05 批 2 · excluded 字段全链 —— 判据 5「快照可对账」
//
// 本测试不重跑装配（既有 chat_service_message_sequence_anchor_test /
// skill_prompt_anchor_test / prompt_const_anchor_test 三套件负责「重冻后跑绿」），
// 只做**快照文件本身的逐键对账**：施工方重冻三份快照后，断言新基线
// 与报批稿 ④ 的先验逐键吻合。
//
// 钉值依据（锚点基线，02-前置实测 §1 现场实测）：
//   · message_sequence 对照组 8 组 user = (22, e44e287a4ac8d8f) —— suffix 只进诊断场景
//     （T-20261027-05 A1 起诊断注入组为 3 case：fulltext / nofulltext / attachment）
//   · fulltext user 旧值 (1583, 100f00a384794e7d) / nofulltext 旧值 (1521, 49d7de888531ca6d)
//   · prompt_const_anchor kDiagnosisProtocolSuffix 旧值 (977, 609c7814d5bcc86d)
//   · skill_prompt diagnosis_p1_yuesheng 旧 fnv 4b6d0c4dc911feec
//   · skill_prompt diagnosis_yuesheng 旧 fnv 6eb12916ae7346a1
//   · skill_prompt beginner_p3_yuesheng_forceSceneFirst 旧 fnv 59d41af06ebfcd7f（force 组红线）
//
// 随动规则（报批稿 ④ 注 [5]）：若施工实测 force 组/对照组 7 组读数也变，
//   以实测为准一并上移钉值并逐键对账 —— 先验落空即登记偏离，不硬保旧值。
//
// 假绿纪律：isNot(旧 fnv) 与旧值距离非 0（16 位 hex 全量）⇒ 等值否定有效（⑦）；
//   每条「必变」断言同时钉 len>1000 下界做双保险（防退化成对照组 22 也蒙混）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../helpers/pins.dart';

/// `pins.json` 的只读视图（T-20261204-12/-13：期望值单一真源）。
Pins get _pins => Pins.instance;

// 锚点基线钉值（02-前置实测 §1 旧基线 + 施工方写模式重冻后 E1 新基线，
// 见 04-三面对账表.md 逐键 old→new）。
//
// ★ 2026-12-04（T-20261204-12/-13 · 舰长 §12-③）**字面锚保留**（4 处之一）：
//   这一对值与「被测集合」无关 —— 它钉的是**对照 case 的 user 消息不得变化**
//   （suffix 只注入诊断三 case；一旦扩散到对照 case 即为红）。
//   若把它也改成读 `pins.json`，改真源时「锚」与「被测值」会同源同变 ⇒
//   这条负对照条件失效（`DECISIONS §4-148`：期望值与被测值同函数算出 = 两边同错同对）。
//   ⇒ 它必须留在测试源码里当**独立的第三方读数**。
const int kControlUserLen = 22;
const String kControlUserFnv = 'e44e287a4ac8d8f';

// 诊断两 case user 消息新基线（重冻后钉死；未来任何漂移即红）。
// 诊断三 case user 消息基线沿革：1644/1582（excluded 行 +61，设计批）→
// 1689/1627 = +45（2026-11-12 协议后缀人格约束批，suffix +45 同因同步）→
// 1747/1685 = +58（2026-11-12 批十一：100 字基线边界句定稿，suffix +58 同因同步）。
// 值来源 = UPDATE_SNAPSHOTS=true 重冻 message_sequence_anchor.json（与门禁 18 实测互证）。
// ★ 2026-12-04（T-20261204-12/-13）：以下 4 条的**期望值改取 `pins.json`**
//   （唯一数值真源），不再手抄；被测值仍由 lib 当次算出（`message_sequence_anchor`
//   的计算臂）。键名即「哪一个事实」，值一律来自真源 ⇒ 重冻后无需改本文件。
String get kFulltextUserFnv =>
    _pins.fnv('message_sequence.p2_yuesheng_diagnosis_fulltext[3]');
int get kFulltextUserLen =>
    _pins.len('message_sequence.p2_yuesheng_diagnosis_fulltext[3]');
String get kNoFulltextUserFnv =>
    _pins.fnv('message_sequence.p2_yuesheng_diagnosis_nofulltext[3]');
int get kNoFulltextUserLen =>
    _pins.len('message_sequence.p2_yuesheng_diagnosis_nofulltext[3]');

// kDiagnosisProtocolSuffix 基线沿革：977→1038 = +61（excluded 行，设计批）；
// 1038→1083 = +45（2026-11-12 协议后缀人格约束报批落地单：追加「结构化卡只向
// 学习者显示问题名称」边界句，舰长已批）；
// 1083→1135 = +52（2026-11-12 批十一首版 100 字边界句，行为实测仍出卡，即行修订）；
// 1135→1141 = +58（定稿：显式豁免「不输出诊断块」，舰长批语义内收严）。
// 值来源 = UPDATE_SNAPSHOTS=true
// flutter test test/services/prompt_const_anchor_test.dart 写模式打印（len=1141）。
int get kSuffixLen => _pins.len('prompt_const.kDiagnosisProtocolSuffix');
String get kSuffixFnv => _pins.fnv('prompt_const.kDiagnosisProtocolSuffix');

// skill_prompt 受控组新基线（index 模板 +107 落 diagnosis 两组）。
// ★ 2026-10-31 随 `T-20261024-17` 去症清扫重冻**同步下移**（删字符方向，非提额）：
//   diagnosis_p1 55921/7908a114a2935bb0 → 55897/184222cc0eac22e4（−24）
//   diagnosis     57704/3d9b44d264788d0d → 57680/60ce814da2333ce9（−24）
//   force         66329/59d41af06ebfcd7f → 66306/37644edbf2af71a8（−23）
//   —— L2 索引 / coaching-actions-v2 / training-templates-index 三个派生面随
//   注册表现行名去「症」下移 ⇒ 三组同源同降。值来源 = UPDATE_SNAPSHOTS=true
//   重冻后的 `test/snapshots/skill_prompt_anchor.json`（与 `tool/check_prompt_volume.py`
//   REDLINE 第十八次重贴逐键互证；两表若分家，S4/S5 与本脚本必有一红）。
// ★ 2026-10-31（T-20261031-11 件①③④）再重钉：diagnosis 两组各 **−42**
//   （55897/184222cc0eac22e4 → 55855/6a2191b7c2f91422；
//     57680/60ce814da2333ce9 → 57638/75704fcaea75e1eb）
//   = 索引面 −59（P022+P031 两行）**叠加** coaching-actions-v2 +17。
//   ⚠️ **force 组 = 不动项，本批不重钉**：`37644edbf2af71a8` 与 66306 逐字节不变，
//   因为该组 `loadedSkillIds` 不含 `coaching-actions-v2` 也不含 L2 索引 ⇒ 天然负对照。
//   若哪天 force 的 fnv 变了，说明改动打到了不该碰的面，**先怀疑越界，不要顺手重钉**。
// ★ 2026-10-31（T-20261031-17 · F9「P031 的 v2 动作映射表行退出注入面」）再重钉：
//   diagnosis 两组各 **−41**（55855/6a2191b7c2f91422 → **55814/356f25a9f384c841**；
//     57638/75704fcaea75e1eb → **57597/53f8ec0e7c537702**）。
//   方向 = **注入点剔除一行**（`coaching-actions-v2` 正文里的
//   `| P031 题材边界感缺失 | A007 一句话冲突 | A003 五问法 |`：行本体 40 + 行间 \n 1）。
//   ★ **库常量零漂移**（本批核心不变式）：剔除只发生在注入点，`skillContent` 子树
//   漂移键 = 0（`skillContent['coaching-actions-v2']` 仍 3847 / 46dec3e2b4b76fd）。
//   ⚠️ **force 组 = 不动项，本批仍不重钉**：`37644edbf2af71a8` 与 66306 逐字节不变
//   （该组 `loadedSkillIds` 不含 `coaching-actions-v2` ⇒ 天然负对照）。
//   fnv 取自 `UPDATE_SNAPSHOTS=true` 重冻时**运行时打印串**，16 位**不补零**。
// ★ 2026-11-02（T-20261102-01 B1c 批 1 · R-027 舰长 2026-11-02 23:21「都批」）再重钉：
//   diagnosis 两组各 **+23**（55814/356f25a9f384c841 → **55837/5c9cdb65bb28f27d**；
//     57597/53f8ec0e7c537702 → **57620/6c53633dadd89816**）。
//   方向 = `syndrome_registry.dart` P018 oneLine/trainingLine 各插
//   「错别字误字（同音/形近致非词）、误插结构助词；」（+23 码元）随 L2 诊断索引进两组。
//   ⚠️ **force 组 = 不动项，本批仍不重钉**：`37644edbf2af71a8` 与 66306 逐字节不变
//   （该组 `loadedSkillIds` 不含 L2 索引 ⇒ 天然负对照）。
// ★ 2026-11-11（稿 B 施工批 · R-027 舰长 2026-11-11「都批」）再重钉：
//   diagnosis 两组各 **+999**（55837/5c9cdb65bb28f27d → **56836/733fca071d0f1a31**；
//     57620/6c53633dadd89816 → **58619/4febb8cc9f320272**）。
//   方向 = 稿 B 十块动作（A017–A026）+ P022 乙-2 + 12 条 P 码 actions 映射随 L2 索引进两组。
//   实测 +999 ≠ E2 预测 +1321（偏差 −322，归因见 tool/check_prompt_volume.py 第二十六次重贴注）。
//   ⚠️ **force 组 = 不动项，本批仍不重钉**：`37644edbf2af71a8` 与 66306 逐字节不变
//   （该组 loadedSkillIds 不含 coaching-actions-v2/L2 索引 ⇒ 天然负对照；本批实测守住）。
// ★ 2026-11-15 第二十七次重钉（三组同 −16）：`T-20261115-05` 注入面释放批
//   （示范句原则化 +3 / 删 confidence 门槛 −19）。⚠️ 上一批的「force 组不动」
//   已随本批失效 —— 本次改动**逐字落在 L1 常驻面**，force 组同样 −16，保留旧注释作沿革。
//   值来源 = 重冻后 test/snapshots/skill_prompt_anchor.json 实测。
// ★ 2026-12-04 第二十八次重钉（`T-20261204-08` A003 方法句「3 必答 + 2 进阶」）：
//   diagnosis 两组各 **+17**（56820/1a984b57e552cbc8 → **56837/7f38bad60d1a0a05**；
//     58603/25d6846731b12cd5 → **58620/10d97fd329993a6e**）。
//   force 组实测**零漂移**（66290/44c4d94fad3de839 逐字节不变，天然负对照仍成立）。
//   值来源 = UPDATE_SNAPSHOTS=true 重冻 `message_sequence_anchor.json` 后实测（16 值全 +17）。
//   ⚠️ 附注（不属本文件钉值）：同批 `message_sequence_anchor.json` 里 `p3_sensei_advanced`
//   的 fnv 打印串是 **15 位** `7ef35a2cc2ee64f`（前导零被剥），从打印串抄值时**不补零**。
String get kDiagP1Fnv => _pins.fnv('skill_prompt.prompt.diagnosis_p1_yuesheng');
String get kDiagYueFnv => _pins.fnv('skill_prompt.prompt.diagnosis_yuesheng');
// force 组红线：先验 +0 只对**当时那一批**成立；本批是正文清扫 ⇒ 随组同降。
String get kForceFnv =>
    _pins.fnv('skill_prompt.prompt.beginner_p3_yuesheng_forceSceneFirst');

const String kFulltextCase = 'p2_yuesheng_diagnosis_fulltext';
const String kNoFulltextCase = 'p2_yuesheng_diagnosis_nofulltext';
// T-20261027-05 A1：附件例同样注入协议后缀（文本 len 与 nofulltext 逐值相同），
// ⇒ 必须从对照组移出、并入诊断注入组（否则 S1 会把 1582 当成「22 的对照组漂移」）。
const String kAttachmentCase = 'p2_yuesheng_diagnosis_attachment';
const String kP1Case = 'p1_yuesheng_diagnosis';

Map<String, dynamic> _readJson(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

/// 从一条消息序列里取出 role=='user' 的条目（恰好 1 条，结构自洽断言）。
Map<String, dynamic> _userMsg(List<dynamic> seq, String caseName) {
  final users = seq
      .whereType<Map<String, dynamic>>()
      .where((m) => m['role'] == 'user')
      .toList();
  expect(users, hasLength(1), reason: '$caseName 的消息序列应恰好 1 条 user 消息（结构自洽）');
  return users.single;
}

void main() {
  group('判据 5 · 快照可对账（三份快照新基线逐键断言）', () {
    late Map<String, dynamic> msgSeq;
    late Map<String, dynamic> promptConst;
    late Map<String, dynamic> skillPrompt;

    setUpAll(() {
      msgSeq = _readJson('test/snapshots/message_sequence_anchor.json');
      promptConst = _readJson('test/snapshots/prompt_const_anchor.json');
      skillPrompt = _readJson('test/snapshots/skill_prompt_anchor.json');
    });

    test('S0 快照结构自洽：三份文件存在、键集合齐全', () {
      expect(msgSeq.containsKey(kFulltextCase), isTrue);
      expect(msgSeq.containsKey(kNoFulltextCase), isTrue);
      expect(promptConst.containsKey('kDiagnosisProtocolSuffix'), isTrue);
      final prompt = skillPrompt['prompt'] as Map<String, dynamic>;
      expect(prompt.containsKey('diagnosis_p1_yuesheng'), isTrue);
      expect(prompt.containsKey('diagnosis_yuesheng'), isTrue);
      expect(
        prompt.containsKey('beginner_p3_yuesheng_forceSceneFirst'),
        isTrue,
      );
    });

    test('S1 对照组红线：7 组非诊断 case 的 user 消息零漂移 (22, e44e287a4ac8d8f)', () {
      final controlCases = msgSeq.keys
          .where((k) => k != 'meta')
          .where(
            (k) =>
                k != kFulltextCase &&
                k != kNoFulltextCase &&
                k != kAttachmentCase,
          )
          .toList();
      // ★ 2026-12-04（T-20261204-12/-13 · 舰长 §12-③）**字面锚保留**（4 处之一）：
      //   这个 8 与 `pins.json` 无关 —— 它锚的是「对照集合的**组数**」（11 case −
      //   3 个注入 case），属于集合元素计数，不属任何 pin 键。改成从真源读就成了
      //   「自己跟自己比」（`DECISIONS §4-148`），故必须留字面量。
      expect(
        controlCases,
        hasLength(8),
        reason:
            '对照组应为 8 组（11 case − 诊断注入 3 case：fulltext / nofulltext / '
            'attachment；p1/p2 普通诊断 case 的 user 消息实测仍 22 —— '
            'suffix 只注入带诊断注入的 case）',
      );
      for (final c in controlCases) {
        final user = _userMsg(
          (msgSeq[c] as List).cast<Map<String, dynamic>>(),
          c,
        );
        expect(
          user['len'],
          kControlUserLen,
          reason:
              '$c user 消息 len 必须仍为 $kControlUserLen '
              '（suffix 只进诊断场景 —— 红线：注入扩散即红）',
        );
        expect(
          user['fnv'],
          kControlUserFnv,
          reason: '$c user 消息 fnv 必须仍为 $kControlUserFnv',
        );
      }
    });

    test('S2 诊断三 case：user 消息钉死新基线（重冻后逐键等值）', () {
      for (final entry in {
        kFulltextCase: (kFulltextUserLen, kFulltextUserFnv),
        kNoFulltextCase: (kNoFulltextUserLen, kNoFulltextUserFnv),
        kAttachmentCase: (kNoFulltextUserLen, kNoFulltextUserFnv),
      }.entries) {
        final user = _userMsg(
          (msgSeq[entry.key] as List).cast<Map<String, dynamic>>(),
          entry.key,
        );
        expect(
          user['len'],
          entry.value.$1,
          reason:
              '${entry.key} user len 钉死新基线 ${entry.value.$1} '
              '（施工重冻后实测；未来漂移即红）',
        );
        expect(
          user['fnv'],
          entry.value.$2,
          reason: '${entry.key} user fnv 钉死新基线 ${entry.value.$2}',
        );
        expect(
          user['len'],
          greaterThan(1000),
          reason: '${entry.key} user 必须仍是含后缀的长消息（防退化成对照组短输入）',
        );
      }
    });

    test('S3 prompt_const_anchor：kDiagnosisProtocolSuffix 钉死新基线', () {
      final suffix =
          promptConst['kDiagnosisProtocolSuffix'] as Map<String, dynamic>;
      expect(
        suffix['len'],
        kSuffixLen,
        reason: 'suffix len 钉死 $kSuffixLen（沿革：旧 1083 → 100 字基线边界句定稿 +58）',
      );
      expect(suffix['fnv'], kSuffixFnv, reason: 'suffix fnv 钉死 $kSuffixFnv');
    });

    test('S4 skill_prompt_anchor：diagnosis 两组钉死新基线，force 组红线零漂移', () {
      final prompt = skillPrompt['prompt'] as Map<String, dynamic>;
      // index 新格式落点：diagnosis 两组逐键钉死（04-对账表面二）。
      expect(
        (prompt['diagnosis_p1_yuesheng'] as Map)['fnv'],
        kDiagP1Fnv,
        reason: 'diagnosis_p1_yuesheng fnv 钉死 $kDiagP1Fnv',
      );
      expect(
        (prompt['diagnosis_yuesheng'] as Map)['fnv'],
        kDiagYueFnv,
        reason: 'diagnosis_yuesheng fnv 钉死 $kDiagYueFnv',
      );
      // force 组红线：先验 +0，实测维持旧值。
      expect(
        (prompt['beginner_p3_yuesheng_forceSceneFirst'] as Map)['fnv'],
        kForceFnv,
        reason: 'force 组红线：误伤即红（04-对账表面二对照组全 0 已证）',
      );
    });

    test(
      'S5 跨快照同源对账：message_sequence 诊断组 system[0] 与 skill_prompt diagnosis 组同源相等',
      () {
        final prompt = skillPrompt['prompt'] as Map<String, dynamic>;
        // 防「只重冻一处」：两快照同源协议文本必须同步变化后仍相等。
        final p1System0 = (msgSeq[kP1Case] as List)
            .cast<Map<String, dynamic>>()
            .first;
        expect(
          p1System0['fnv'],
          (prompt['diagnosis_p1_yuesheng'] as Map)['fnv'],
          reason:
              '${kP1Case} system[0] 与 diagnosis_p1_yuesheng 同源，'
              '两快照必须同步重冻（漏冻任一侧即红）',
        );
        final fulltextSystem0 = (msgSeq[kFulltextCase] as List)
            .cast<Map<String, dynamic>>()
            .first;
        expect(
          fulltextSystem0['fnv'],
          (prompt['diagnosis_yuesheng'] as Map)['fnv'],
          reason:
              '$kFulltextCase system[0] 与 diagnosis_yuesheng 同源，'
              '两快照必须同步重冻',
        );
      },
    );
  });
}
