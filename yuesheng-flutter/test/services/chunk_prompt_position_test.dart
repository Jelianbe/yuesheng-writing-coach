// ─────────────────────────────────────────────────────────────
// T-20261202-07 O5 · 跨章症候在分块 prompt 里的**落点护栏**（AC2 载体）
//
// 锁的是「手册点名跨章的那 7 条，在 buildChunkSystemPrompt() 产物里各自
// 落到哪个面」。这是 `T-20261202-07` 立项时的实况表机器化：
//   手册 `syndrome_kb_content.dart:309` 点名 7 条
//   （P020/P022/P023/P027/P030/P031/P033）；
//   代码实际只拦 4 条，P023/P027/P030 **照常进判定要点清单**。
//
// ⚠️ 本文件锁定的是**当前既成事实**，不是「应该如此」。
//    P023/P027/P030 进判定要点清单这件事**尚待裁定**（AC1）。
//    裁定若改变口径（例如把 P023 移入降级集合），**本文件必然变红** ——
//    这是设计意图，不是缺陷：改口径必须同批改这里，否则口径会静默漂移。
//
// 判据设计成**能变红**（逐条列明变异方式）：
//   S1 注册表总数变动（新增/删除症候）           ⇒ 红（39 这条基线要重钉）
//   S2 判定要点 + 降级 + 两链不报 ≠ 注册表总数   ⇒ 红（某个面漏了/重复了）
//   S3 判定要点与降级节有交集                     ⇒ 红（同一 ID 两处都出现 = 串段）
//   S4/S5 七条落点表逐格断言（5 条负向 + 7 条正向）⇒ 红
//         —— 把 'P023' 加进 kChunkDegradedCriteriaIds ⇒ S4 的
//            「P023 在判定要点清单」与 S5 的「P023 不在降级节」**同时**红
//   S6 七条 position 值实测锁定                  ⇒ 红（改注册表位置字段）
//   S7 position 不产生过滤（band 四档全放行）     ⇒ 红（改 allowedPositionsForBand）
//   S8 降级节解析器自证（能解析出非空）           ⇒ 红（解析口径失效 ⇒ 后面全是假绿）
//   S9 判定要点正则不被例外行 / 降级行误命中      ⇒ 红（正则放松）
//
// S8/S9 是**自证探针**（`PRACTICES A3c` ②「段跨文件切分时静态量段必然串段」）：
// 解析器一旦失配，S4/S5 会退化成「全部不在」或「全部在」的恒真断言 ⇒ 必须先证明
// 解析器本身能看见东西。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chunk_prompt.dart';
import 'package:writingcoach/services/position_semantics.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart';
import 'package:writingcoach/services/syndrome_registry.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 手册点名的 7 条跨章/整弧类症候（`syndrome_kb_content.dart:309`）。
const List<String> _kManualNamed = [
  'P020',
  'P022',
  'P023',
  'P027',
  'P030',
  'P031',
  'P033',
];

// ── 解析器 ───────────────────────────────────────────────────

/// 判定要点行：`- <ID> <病名>（<关键词>）：<要点>`。
///
/// **必须带全角括号 + 冒号**。只写 `^- (P\d+) ` 会把降级节的
/// `- P020 追读动力不足`（无括号、无冒号）一并吃进来 —— 两类行同前缀，
/// 这是 `T-20261202-07` 探针 bug ② 的确切形态。
// 关键词括号允许一层嵌套（如 P017「关键事件被概括（剔除静态描写后）」）：
// 外层括号内 = 非括号字符 或 一对内层括号。
final RegExp _criteriaLineRe = RegExp(r'^- (P\d+) [^（]*（(?:[^（）]|（[^（）]*）)*）：');

/// 降级节的首行标记。
const String _degradedStart = '跨章依赖判据（片段内不可判定';

List<String> _splitLines(String prompt) => prompt.split('\n');

List<String> _criteriaIds(String prompt) => _splitLines(prompt)
    .map((l) => _criteriaLineRe.firstMatch(l)?.group(1))
    .whereType<String>()
    .toList();

/// 降级节区间：从首行标记到下一个空行（节末）。
List<String> _degradedIds(String prompt) {
  final start = prompt.indexOf(_degradedStart);
  if (start == -1) return const [];
  final end = prompt.indexOf('\n\n', start);
  final seg = prompt.substring(start, end == -1 ? prompt.length : end);
  return RegExp(
    r'^- (P\d+) ',
    multiLine: true,
  ).allMatches(seg).map((m) => m.group(1)!).toList();
}

/// ⚠️ `buildChunkSystemPrompt` 是**三个可选位置参数**
/// `[disabled, teachingMode, positionBand]`，不是命名参数。
/// 只传一个 band 会把它当 `disabled` 吞掉（类型不同会报错，但顺序错位
/// 同类型时不报）⇒ 这里三个逐位写全，杜绝错位。
String _promptFor(String? band) =>
    buildChunkSystemPrompt(const {}, TeachingMode.socratic, band);

void main() {
  final prompt = buildChunkSystemPrompt();
  final criteria = _criteriaIds(prompt);
  final degraded = _degradedIds(prompt);
  final registryIds = kSyndromeIds;

  group('S1–S3 自证：三个面拼起来恰好覆盖注册表', () {
    test('S1 注册表总数与七条落点表的基数前提', () {
      // 39 是当前真源；变红说明注册表增删过症候 ⇒ 本文件的落点表须重跑重钉。
      expect(registryIds.length, 39);
      expect(_kManualNamed.every(registryIds.contains), isTrue);
    });

    test('S2 判定要点 + 降级 + 两链不报 == 注册表总数（无遗漏无重复）', () {
      final accounted = <String>{
        ...criteria,
        ...degraded,
        ...kNonDiagnosableSyndromeIds,
      };
      final missing = registryIds
          .where((id) => !accounted.contains(id))
          .toList();
      final extra = accounted.where((id) => !registryIds.contains(id)).toList();
      expect(missing, isEmpty, reason: '这些症候不在任何注入面/不报面上');
      expect(extra, isEmpty, reason: '这些 ID 出现在注入面但不在注册表里');
      // 分量同时给出（口径纪律：只给合计等于把口径藏起来）。
      expect(
        criteria.length + degraded.length + kNonDiagnosableSyndromeIds.length,
        registryIds.length,
      );
    });

    test('S3 判定要点与降级节无交集（同一 ID 不得两面俱在）', () {
      expect(criteria.toSet().intersection(degraded.toSet()), isEmpty);
      expect(
        criteria.toSet().intersection(kNonDiagnosableSyndromeIds),
        isEmpty,
      );
      expect(
        degraded.toSet().intersection(kNonDiagnosableSyndromeIds),
        isEmpty,
      );
    });

    test('S8 解析器自证：三个面都能看见东西（防解析失效 ⇒ 后续恒真）', () {
      // 若解析器失配，criteria 会是空表，S4/S5 的 contains 断言全 false
      // 看起来「都符合」—— 那是假绿。这里先证明解析器看得见。
      expect(criteria, isNotEmpty);
      expect(degraded, isNotEmpty);
      expect(kNonDiagnosableSyndromeIds, isNotEmpty);
      // 逐条样本：每条必须真的出现在产物里（正向对照，不是只看表非空）。
      expect(prompt, contains('- ${criteria.first} '));
      expect(prompt, contains(_degradedStart));
    });

    test('S9 判定要点正则不被降级行 / 例外行误命中', () {
      // 降级行样本：`- P020 追读动力不足`（无括号无冒号）⇒ 不得被判定要点正则吃下。
      expect(_criteriaLineRe.firstMatch('- P020 追读动力不足'), isNull);
      // 例外行样本：`- P020例外（须指认）：...` ⇒ ID 后紧跟文字，也不得命中。
      expect(_criteriaLineRe.firstMatch('- P020例外（须指认）：切换前一条'), isNull);
      // 正向对照：真的判定要点行必须命中。同一模式走阳性样本，
      // 证明上面的 isNull 不是「正则根本不匹配任何东西」。
      final m = _criteriaLineRe.firstMatch('- P001 视角漂移（视角乱跳）：某句要点');
      expect(m?.group(1), 'P001');
    });
  });

  group('S4–S5 七条落点表（手册点名 vs 代码实际处置）', () {
    // 正向：这 4 条**必须**在各自面上。
    test('S4 落在判定要点清单的：P023 / P027 / P030', () {
      for (final id in ['P023', 'P027', 'P030']) {
        expect(criteria, contains(id), reason: '$id 当前照常进判定要点清单（待裁定，见 AC1）');
      }
    });

    test('S4 落在降级节的：P020 / P033', () {
      for (final id in ['P020', 'P033']) {
        expect(degraded, contains(id), reason: '$id 走 uncertain 降级节');
      }
    });

    test('S4 落在两链不报的：P022 / P031', () {
      for (final id in ['P022', 'P031']) {
        expect(kNonDiagnosableSyndromeIds, contains(id));
      }
    });

    // 负向：不得同时出现在别的面（这是「把 P023 挪进降级集合 ⇒ 变红」的钩子）。
    test('S5 三条照常判的，不得出现在降级节或两链不报里', () {
      for (final id in ['P023', 'P027', 'P030']) {
        expect(degraded, isNot(contains(id)), reason: '$id 不在降级节');
        expect(
          kNonDiagnosableSyndromeIds,
          isNot(contains(id)),
          reason: '$id 不在两链不报集合',
        );
      }
    });

    test('S5 两条降级的，不得进判定要点清单（含"照常判"三字都不该有）', () {
      for (final id in ['P020', 'P033']) {
        expect(criteria, isNot(contains(id)));
      }
    });

    test('S5 两条两链不报的，任何注入面都不得出现', () {
      for (final id in ['P022', 'P031']) {
        expect(criteria, isNot(contains(id)));
        expect(degraded, isNot(contains(id)));
        // 强判据：整份 prompt 里连 ID 都不该出现（不进 prompt 才是真不报）。
        // 注：仅断言「不在本 ID 的行首」不足，故用整段 contains 的负向。
        expect(
          prompt,
          isNot(contains('- $id ')),
          reason: '$id 在 prompt 里出现了行首条目',
        );
      }
    });

    test('S4b 手册点名的 7 条，落点互不重叠且合计 = 7', () {
      final inCriteria = _kManualNamed.where(criteria.contains).toList();
      final inDegraded = _kManualNamed.where(degraded.contains).toList();
      final inNonDiag = _kManualNamed
          .where(kNonDiagnosableSyndromeIds.contains)
          .toList();
      // 分量同时给出（2 + 2 + 3 = 7），不只给合计。
      expect(inDegraded, ['P020', 'P033']);
      expect(inNonDiag, ['P022', 'P031']);
      expect(inCriteria, ['P023', 'P027', 'P030']);
      expect(
        inCriteria.length + inDegraded.length + inNonDiag.length,
        _kManualNamed.length,
      );
    });
  });

  group('S6 七条的 position 实测锁定', () {
    test('注册表位置字段逐条锁定（改字段即红）', () {
      const expected = {
        'P020': 'serial',
        'P022': 'serial',
        'P023': 'global',
        'P027': 'serial',
        'P030': 'global',
        'P031': 'global',
        'P033': 'serial',
      };
      for (final e in expected.entries) {
        final rec = syndromeRecordOf(e.key);
        expect(rec, isNotNull, reason: '${e.key} 必须在注册表');
        expect(rec!.position, e.value, reason: '${e.key} position 变了');
      }
    });
  });

  group('S7 position 字段不产生过滤效果（O6 推论的机器化）', () {
    test('四个 band 下七条的 position 全在放行集里', () {
      // 这条断言是 T-20261202-07 的核心结论：`serial` 不是「跨章开关」。
      // allowedPositionsForBand 对三个 band **都**放行 serial 与 global
      // ⇒ 无论位次如何，这 7 条的注入与否只由两个人为名单决定。
      for (final band in ['beginning', 'middle', 'end', null]) {
        final allowed = allowedPositionsForBand(band);
        for (final id in _kManualNamed) {
          final pos = syndromeRecordOf(id)!.position;
          expect(
            allowed,
            contains(pos),
            reason: 'band=$band 竟然过滤掉了 $id（position=$pos）',
          );
        }
      }
    });

    test('serial 三个位次 band 全放行（不是"单章记为不可判"的实现）', () {
      for (final band in ['beginning', 'middle', 'end']) {
        expect(
          allowedPositionsForBand(band),
          contains('serial'),
          reason:
              '$band 若排除 serial，说明真的按 position 过滤了 —— '
              '那是改变 39 条行为的改动，必须单独报批，不得顺手改',
        );
      }
    });

    test('对照：位次轴本身**确实**产生过滤（证明上面的"全放行"不是空断言）', () {
      // 自证：如果 allowedPositionsForBand 对所有输入都返回全集，
      // 上面两条就是恒真的废断言。这里用 beginning 证明它真的会排除。
      expect(allowedPositionsForBand('middle'), isNot(contains('beginning')));
      expect(allowedPositionsForBand('beginning'), isNot(contains('end')));
    });
  });

  group('S10 band 变化不改变这 7 条的落点归属', () {
    test('四个 band 下 7 条落点表逐格相同', () {
      // 依据 S7：position 不产生过滤 ⇒ 换 band 后 7 条仍落同一面。
      // 这同时是「落点表不是巧合」的反证：若某条被 band 过滤掉，
      // 落点表会在不同 band 下漂移，此处必红。
      for (final band in ['beginning', 'middle', 'end', null]) {
        final p = _promptFor(band);
        final c = _criteriaIds(p);
        final d = _degradedIds(p);
        for (final id in ['P020', 'P033']) {
          expect(d, contains(id), reason: 'band=$band 丢了 $id 的降级行');
        }
        for (final id in ['P023', 'P027', 'P030']) {
          expect(c, contains(id), reason: 'band=$band 丢了 $id 的判定要点');
        }
        for (final id in ['P022', 'P031']) {
          expect(c, isNot(contains(id)));
          expect(d, isNot(contains(id)));
        }
      }
    });
  });

  group('S11 手册散文与名单一致（AC4 判据）', () {
    // 手册 `syndrome_kb_content.dart` 的跨章句（`## 诊断执行指引` 段内）是**纯文档**，
    // 不进任何注入面（四条路径实测 false，见裁定稿 §七-补）。但它是接手方读到的
    // 唯一口径说明 ⇒ 必须与两个名单**逐字对应**，否则又是「散文比代码更自信」。
    //
    // 变异方式（能变红）：
    //   ① 把某 ID 加入 `kChunkDegradedCriteriaIds` ⇒ 期望串变 ⇒ 红（同时触发 S4/S5）
    //   ② 把散文改回旧口径「在单章窗口默认不报」 ⇒ 红
    //   ③ 删掉句中某个手册点名 ID ⇒ 红
    test('跨章句的成员点名 == 常量实况，且旧口径已消失', () {
      // ⚠️ 取「段」而不是「首行」：本段目前是一整行，但抽取按「到空行为止」做 ——
      // 首版按首行取，在散文改回多行形态时曾漏掉成员、得到假红（已订正，勿改回去）。
      const marker = '跨章/整弧类症候';
      final start = kSyndromeManualContent.indexOf(marker);
      expect(start, isNot(-1), reason: '找不到「跨章/整弧类症候」⇒ 解析口径失效');
      final blank = kSyndromeManualContent.indexOf('\n\n', start);
      final line = kSyndromeManualContent.substring(
        start,
        blank == -1 ? kSyndromeManualContent.length : blank,
      );

      final nonDiag = (kNonDiagnosableSyndromeIds.toList()..sort()).join('/');
      final degraded = (kChunkDegradedCriteriaIds.toList()..sort()).join('/');
      expect(line, contains('不报 $nonDiag'), reason: '散文的不报名单与常量不一致');
      expect(line, contains('把 $degraded 记作「片段内不可判」'), reason: '散文的降级名单与常量不一致');

      // 短链协议无 `pending` / `uncertain` 字段（`b3a_prompt_guard_test` ③ 全文件禁）：
      // 散文不得在手册里要求模型输出协议外字段 —— 那会让模型「先别报」，制造漏报。
      for (final banned in ['uncertain', 'pending']) {
        expect(
          line,
          isNot(contains(banned)),
          reason: '手册出现短链协议外的字段名「$banned」⇒ 触发 b3a 护栏',
        );
      }

      // 旧口径「7 条一律默认不报」是被本轮推翻的命题，回归即红。
      expect(
        line,
        isNot(contains('在单章窗口默认不报')),
        reason: '旧口径复活：手册说 7 条都不报，代码实际只拦 4 条',
      );

      // 手册点名的 7 条必须仍被逐条点名（少一条就无法与注册表对账）。
      for (final id in _kManualNamed) {
        expect(line, contains(id), reason: '$id 未在散文里被点名');
      }
    });
  });

  // ── S12：B-2 双层补语（R-027 批文逐字锁定）────────────────────
  //
  // 背景：P023/P027/P030 的判据是**双层**（片内可判局部 / 跨卷才可判全局），
  // 而注入面原先只有一句笼统判定要点 ⇒ 没有任何文本告诉模型「跨卷层该标 uncertain」。
  // B-2 在这三条判定要点**行内**各追加一段补语（`.ai/reports/2026-12-02-报批稿-B2-…` §2）。
  //
  // 为什么断言用**硬编码逐字串**而不是读记录字段：
  //   R-027 批的是**文本本身**。若断言从字段派生，改字段 ⇒ 期望值同步平移 ⇒ 恒真
  //   （`PRACTICES A3c` ①：同源判据的负向变异只能落单侧）。硬编码后，任何改措辞的动作
  //   都必须同批改本文件 —— 那正是「改注入面须重新报批」的机器牙。
  //
  // 变异方式（能变红）：
  //   ① 删掉某条补语（置 null）              ⇒ 「恰 1 次」计数降到 0、带「〔」行数降到 2 ⇒ 红
  //   ② 改措辞（含三条共用一句）              ⇒ 逐字断言 ⇒ 红
  //   ③ 把某条 ID 加进 kChunkDegradedCriteriaIds ⇒ 该行离开判定要点段 ⇒ 红（同时 S4/S5）
  //   ④ 补语插值位置写错（如插到行首）        ⇒ 「行首必须是 - Pxxx 」⇒ 红
  group('S12 双层补语（B-2）只落三条判定要点行内', () {
    const approved = <String, String>{
      'P023': '〔局部接缝矛盾本片即判；跨卷历史矛盾不可判，标 uncertain〕',
      'P027': '〔本片只判支线是否离主线；全书支线涣散不可判，标 uncertain〕',
      'P030': '〔本片只判句内声线走样；全书声线漂移不可判，标 uncertain〕',
    };

    test('三条补语各出现恰 1 次，且该次所在行是判定要点行', () {
      for (final e in approved.entries) {
        // 计数而非 contains：`contains` 在「补语被插进降级节」时照样绿。
        final hits = _splitLines(
          prompt,
        ).where((l) => l.contains(e.value)).toList();
        expect(
          hits,
          hasLength(1),
          reason: '${e.key} 补语出现 ${hits.length} 次（期望恰 1）',
        );
        final line = hits.single;
        final head = line.length > 20 ? line.substring(0, 20) : line;
        expect(
          line.startsWith('- ${e.key} '),
          isTrue,
          reason: '补语没落在 ${e.key} 判定要点行内，实际行首：$head',
        );
        expect(
          _criteriaLineRe.firstMatch(line)?.group(1),
          e.key,
          reason: '${e.key} 带补语的行不再被判定要点正则认出 ⇒ 合并侧会漏读这条',
        );
      }
    });

    test('补语没串到别的行：全产物带「〔」的行恰 3 行', () {
      final bracketed = _splitLines(
        prompt,
      ).where((l) => l.contains('〔')).toList();
      expect(
        bracketed,
        hasLength(3),
        reason: '带补语的行数 = ${bracketed.length}（期望 3）',
      );
    });

    test('降级节与两链不报面都不含这三条、也不含补语（甲方案：只在一处）', () {
      final start = prompt.indexOf(_degradedStart);
      expect(start, isNot(-1), reason: '找不到降级节首行标记 ⇒ 本判据的段切分失效');
      final end = prompt.indexOf('\n\n', start);
      final seg = prompt.substring(start, end == -1 ? prompt.length : end);
      expect(
        seg.contains('〔'),
        isFalse,
        reason: '降级节出现补语 ⇒ 同一条判据收到两条相反指令（乙方案形态，未经报批）',
      );
      for (final id in approved.keys) {
        expect(degraded, isNot(contains(id)), reason: '$id 不得进降级节');
      }
    });

    test('带补语的记录恰 3 条，ID 与文本双锁（成员/措辞漂移即红）', () {
      final withClause =
          kSyndromeRegistry
              .where((s) => s.chunkDualLayerClause != null)
              .map((s) => s.id)
              .toList()
            ..sort();
      expect(
        withClause.join('/'),
        (approved.keys.toList()..sort()).join('/'),
        reason: '带 chunkDualLayerClause 的集合漂移 ⇒ 未经报批改了注入面',
      );
      for (final s in kSyndromeRegistry) {
        final want = approved[s.id];
        if (want == null) continue;
        expect(
          s.chunkDualLayerClause,
          want,
          reason: '${s.id} 的补语与 R-027 批文不逐字相同',
        );
      }
    });
  });
}
