// ─────────────────────────────────────────────────────────────
// safe_run_logging_test — CR-53 [SafeRun] 降级统一留痕契约
//
// 背景：message_injector / chat_service 的「不阻断主流程」降级路径
// 此前只有 debugPrint（release 不输出→生产静默、无法归因），
// 与诊断编排（captureError 正确形态）形成实现分歧。
// 修复：抽 _logSafeRun helper + 替换全部降级点（CR-53）。
//
// 覆盖：
//   1. 源码契约：两文件各定义 _logSafeRun helper
//   2. 源码契约：降级点全部经 _logSafeRun（无裸 debugPrint('[SafeRun]）
//   3. 源码契约：catch 形态带 st（捕获栈传给 helper）
//   4. 行为契约：captureError 真实落 error_logs（level/category 归一）
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/services/error_handler.dart';

void main() {
  group('CR-53 [SafeRun] 统一留痕契约', () {
    test('1. chat_service 与 message_injector 各定义 _logSafeRun helper', () {
      for (final f in [
        'lib/services/chat_service.dart',
        'lib/services/message_injector.dart',
      ]) {
        final src = File(f).readAsStringSync();
        expect(
          src,
          contains('void _logSafeRun(String stage, Object e, StackTrace s)'),
          reason: '$f 必须定义统一留痕 helper（CR-53）',
        );
      }
    });

    test('2. 降级点全部经 _logSafeRun，无裸 debugPrint([SafeRun])', () {
      for (final f in [
        'lib/services/chat_service.dart',
        'lib/services/message_injector.dart',
        // ★ C1-5 第 1 批（2026-12-12）：message_injector 设定注入支下沉 ——
        //   原在 message_injector.dart 的 11 处降级点随方法迁至这两个文件，
        //   各自定义同名 helper。**纳入而非豁免**（同 B5 甲-1 / ADR-0004 步 5
        //   批 1 口径：换了归属、总数不变、覆盖面扩大）。
        'lib/services/message_injector_profile.dart',
        'lib/services/message_injector_setting.dart',
        // ★ C1-5 第 2 批（2026-12-12）：世界事实闸门 + 章节观察支下沉 ——
        //   原在 message_injector.dart 的 8 处降级点随方法迁至这三个文件，
        //   各自定义同名 helper。**纳入而非豁免**（同第 1 批口径：换了归属、
        //   总数不变、覆盖面扩大）。
        'lib/services/message_injector_world.dart',
        'lib/services/message_injector_fact.dart',
        'lib/services/message_injector_observation.dart',
        // ★ C1-5 第 3 批（2026-12-12）：消息装配支下沉 ——
        //   原在 message_injector.dart 的降级点随方法迁至这三个文件，
        //   各自定义同名 helper。**纳入而非豁免**（同前两批口径：换了归属、
        //   总数不变、覆盖面扩大）。尾部提示支 / 复习调度支本批无降级点，
        //   无 SafeRun 面可覆盖，故不入本扫描清单。
        'lib/services/message_injector_reference.dart',
        'lib/services/message_injector_diagnosis.dart',
        'lib/services/message_injector_training.dart',
        // ★ B5 甲-1（2026-10-06）：新纳入 —— 该文件承载原
        //   `ChatServiceDiagnosisFocus` 的降级 catch，其降级点走**注入的
        //   `onSafeRun` 回调**（宿主传 `_logSafeRun` 的引用）。
        //   ⚠️ 纳入而非豁免：本用例的意图是「降级点全部经统一留痕通道」，
        //   只扫老文件等于让新文件的降级点**不受契约覆盖**（漏检）。
        'lib/services/chat_service_diagnosis_focus.dart',
        // ★ ADR-0004 步 5 批 1（2026-10-07）：诊断簇（独立类 + DI）——
        //   其降级点经构造注入的 `_logSafeRun` 函数参数。**纳入而非豁免**
        //   （同 B5 甲-1 口径：只扫老文件等于让新文件的降级点漏检）。
        // ★ ADR-0024 A 刀（2026-12-19）：注入装配簇（Q2+Q3）抽独立类后，
        //   **本清单随降级点走**：2 处 fading 降级点（装配失败 + 资格裁决失败）
        //   迁入 assembler ⇒ assembler 入清单、父类退出清单（父类已成纯转发壳，
        //   0 处降级点、下面 `calls > 0` 不可能成立）。父类的「不得长出裸
        //   debugPrint」护栏由紧随其后的 delegator 清单继续守，覆盖面只扩不缩。
        'lib/services/diagnosis_injection_assembler.dart',
      ]) {
        final src = File(f).readAsStringSync();
        // helper 定义内 1 处 debugPrint('[SafeRun] $stage: $e') 合法
        final bare = RegExp(r"debugPrint\('\[SafeRun\]").allMatches(src).length;
        expect(
          bare,
          lessThanOrEqualTo(1),
          reason: '$f 中降级点必须走 _logSafeRun，不允许裸 debugPrint（允许 helper 内 1 处）',
        );
        // ★ 降级调用有两种合法形态（口径随 B5 的依赖注入而扩展）：
        //   ① `_logSafeRun(` —— 直接调宿主私有 helper（原有两个文件）
        //   ② `onSafeRun(`   —— 独立类的注入回调（B5 新增的那个文件）
        //   两条通道最终都落到同一个 `ErrorHandler.captureError`，
        //   故按「两者出现数之和」计总数点。
        // ⚠️ 不写成 `(_logSafeRun|onSafeRun)\(` 单正则：那会把字段声明
        //   `final void Function(...) onSafeRun;` 与构造参数 `required this.onSafeRun`
        //   一并计入，与「调用数」语义不符。
        // ★ C1-5 第 1 批：定义处不再按文件名特判 `-1`，改为按**helper 函数签名
        //   实际出现次数**扣减 —— 文件一分为三后按名特判会漏扣（多文件各有一份定义）。
        final defs = RegExp(
          r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
        ).allMatches(src).length;
        final calls =
            RegExp(r"_logSafeRun\(").allMatches(src).length +
            RegExp(
              r"(?<!this\.)(?<!final )onSafeRun\(",
            ).allMatches(src).length -
            defs;
        expect(calls, greaterThan(0), reason: '$f 至少一个降级点调用留痕通道');
      }
      // ★ ADR-0024 A 刀：**纯转发壳**清单 —— 这些文件已无降级点（故不进上面的
      //   `calls > 0` 清单），但仍是诊断注入链的一环，裸 debugPrint 护栏必须继续
      //   覆盖它，否则「搬空后往这里加一处静默 catch」不受任何判据约束。
      for (final f in const ['lib/services/diagnosis_injection_service.dart']) {
        final src = File(f).readAsStringSync();
        expect(
          RegExp(r"debugPrint\('\[SafeRun\]").allMatches(src).length,
          lessThanOrEqualTo(1),
          reason: '$f 是纯转发壳，不得长出裸 debugPrint（降级点须走注入通道）',
        );
      }
      // 全量：message_injector 36 + chat_service 2 + diagnosis_focus 1 = 39 处降级点
      // （批次 E1-b 新增 1 处：设定层观察注入的降级 catch；
      //  2026-09-16 设定资料库第一批新增 1 处：拒绝记忆聚合降级 catch；
      //  2026-09-17 设定资料库第二批新增 1 处：负断言聚合降级 catch；
      //  2026-09-17 设定资料库第二批新增 1 处：设定命中展开降级 catch；
      //  2026-09-17 设定资料库第二批新增 1 处：钉选名片注入降级 catch；
      //  2026-09-17 设定资料库第二批新增 1 处：热度名片注入降级 catch）。
      // 注：审查文档估算 30（含诊断编排 helper 或重复计数），
      // 实际全仓 grep 无裸 debugPrint('[SafeRun] 残留。
      // ⚠️ 本用例是**纯文本计数**型护栏：注释里若写出 helper 的完整调用串
      //    也会被计入（C92-6b 同款教训），故本文件注释一律不写完整调用形式。
      // ADR-C116 A2（v2）2026-10-01 新增 2 处：学员焦点解析失败留痕（序数/
      // 别名多命中/P 码不在集）+ 读取最近 assistant 清单失败 catch。
      // ADR-C134 批 2（2026-10-02）新增 2 处 fading 降级点（chat_service）：
      // _buildFadingBlock 装配失败 + _resolveFadingEligibility 资格裁决失败。
      // ★ B5 甲-1（2026-10-06）：总数 **39 不变** —— 不是放宽，而是**换了归属**：
      //   原属chat_service 的 1 处（升级阀诊断次数统计失败）随
      //   `ChatServiceDiagnosisFocus` 迁至 `chat_service_diagnosis_focus.dart`，
      //   通道由 `_logSafeRun` 直调改为 `onSafeRun` 回调注入。
      //   ⇒ 覆盖面**扩大**（多扫一个文件），总数逐处可追溯。
      // ★ C1-5 第 1 批（2026-12-12）：message_injector 设定注入支一分为三。
      //   字面计数（扣除各自 helper 定义 1 处）：mi 25 + profile 2 + setting 9
      //   = **36**，与 HEAD 的 mi 单文件 36 处**逐分相等**；故总数 40 不变，
      //   只是归属变了（换了归属，不是放宽；覆盖面由 4 文件扩到 6 文件）。
      // ★ C1-5 第 2 批（2026-12-12）：世界事实闸门 + 章节观察支再下沉。
      //   字面计数：mi 17 + profile 2 + setting 9 + wd 1 + ft 4 + ob 3
      //   = **36**（mi 面 36 处逐分相等）；叠加 cs 2 + df 1 + dis 1，总数 40 不变。
      // ★ C1-5 第 3 批（2026-12-12）：消息装配支下沉。
      //   字面计数：mi 1 + profile 2 + setting 9 + wd 1 + ft 4 + ob 3
      //   + reference 5 + diagnosis 4 + training 7 = **36**（mi 面 36 处逐分相等）；
      //   叠加 cs 2 + df 1 + dis 1，总数 40 不变。尾部提示 / 复习调度两支无降级点，
      //   无 SafeRun 面可覆盖，未入本扫描清单。
      //   覆盖面由 6 文件扩到 9 文件，换归属不放宽。
      final mi = File('lib/services/message_injector.dart').readAsStringSync();
      final pr = File(
        'lib/services/message_injector_profile.dart',
      ).readAsStringSync();
      final st = File(
        'lib/services/message_injector_setting.dart',
      ).readAsStringSync();
      final wd = File(
        'lib/services/message_injector_world.dart',
      ).readAsStringSync();
      final ft = File(
        'lib/services/message_injector_fact.dart',
      ).readAsStringSync();
      final ob = File(
        'lib/services/message_injector_observation.dart',
      ).readAsStringSync();
      final rf = File(
        'lib/services/message_injector_reference.dart',
      ).readAsStringSync();
      final dg = File(
        'lib/services/message_injector_diagnosis.dart',
      ).readAsStringSync();
      final tr = File(
        'lib/services/message_injector_training.dart',
      ).readAsStringSync();
      final cs = File('lib/services/chat_service.dart').readAsStringSync();
      final df = File(
        'lib/services/chat_service_diagnosis_focus.dart',
      ).readAsStringSync();
      final miCalls =
          '_logSafeRun('.allMatches(mi).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(mi).length;
      final prCalls =
          '_logSafeRun('.allMatches(pr).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(pr).length;
      final stCalls =
          '_logSafeRun('.allMatches(st).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(st).length;
      final wdCalls =
          '_logSafeRun('.allMatches(wd).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(wd).length;
      final obCalls =
          '_logSafeRun('.allMatches(ob).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(ob).length;
      final ftCalls =
          '_logSafeRun('.allMatches(ft).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(ft).length;
      final rfCalls =
          '_logSafeRun('.allMatches(rf).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(rf).length;
      final dgCalls =
          '_logSafeRun('.allMatches(dg).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(dg).length;
      final trCalls =
          '_logSafeRun('.allMatches(tr).length -
          RegExp(
            r"void _logSafeRun\(String stage, Object e, StackTrace s\)",
          ).allMatches(tr).length;
      final csCalls = '_logSafeRun('.allMatches(cs).length - 1;
      final dfCalls = RegExp(r"(?<!this\.)onSafeRun\(").allMatches(df).length;
      // ★ ADR-0004 步 5 批 1（2026-10-07）：诊断簇新归属文件。原属
      //   chat_service 的 2 处降级点（ADR-C134 批 2 的 fading 装配失败 +
      //   资格裁决失败）随 DiagnosisInjectionService 迁出，通道仍是
      //   `_logSafeRun`（经构造注入的函数参数）⇒ **总数 39 不变，换了归属**，
      //   覆盖面**扩大**（多扫一个文件），不是放宽。
      // ★ ADR-0006 批（2026-10-12）：message_injector 新增结构画像注入
      //   `_injectStoryStructureProfile` 的降级点（异常不阻断主流程，
      //   经 _logSafeRun 留痕）⇒ 总数 39 → 40。新降级点与 F07 因果观察
      //   同款守卫形态（契约 3 已验 catch 带栈传入 helper）。
      // ★ 2026-12-13 G-17 批：message_injector_diagnosis 新增证据回读旁路
      //   `_loadDiagnosisEvidenceMap` 的降级点（回读失败静默、不阻断主注入链，
      //   经 _logSafeRun 留痕）⇒ 总数 40 → 41（dg：4 → 5）。**口径未放宽**：
      //   仍是「每个降级点都必须经 _logSafeRun」，只是清点多了一处；该点默认
      //   不参与装配（kEnableDiagnosisEvidenceInjection=false）。
      // ★ 2026-12-27 章号口径批：`message_injector_fact` 新增 `_chapterNoMapOf`
      //   的读库失败降级点（退回旧章号口径、不阻断注入）⇒ 总数 41 → 42（mi +1）。
      final dis = File(
        'lib/services/diagnosis_injection_service.dart',
      ).readAsStringSync();
      // ★ ADR-0024 A 刀（2026-12-19）：2 处 fading 降级 catch 随 Q2+Q3 迁至
      //   `DiagnosisInjectionAssembler`。合计仍 **4 处**（cs 1 + df 1 + dis 0
      //   + asm 2），换归属不放宽。
      final asm = File(
        'lib/services/diagnosis_injection_assembler.dart',
      ).readAsStringSync();
      final disCalls = '_logSafeRun('.allMatches(dis).length;
      final asmCalls = '_logSafeRun('.allMatches(asm).length;
      expect(
        miCalls +
            prCalls +
            stCalls +
            wdCalls +
            ftCalls +
            obCalls +
            rfCalls +
            dgCalls +
            trCalls +
            csCalls +
            dfCalls +
            disCalls +
            asmCalls,
        42,
        reason:
            'CR-53 应覆盖全部降级点'
            '（实际 mi=$miCalls pr=$prCalls st=$stCalls wd=$wdCalls '
            'ft=$ftCalls ob=$obCalls rf=$rfCalls dg=$dgCalls tr=$trCalls '
            'cs=$csCalls df=$dfCalls dis=$disCalls asm=$asmCalls）',
      );
    });

    test('3. catch 形态带栈：降级 catch 均捕获 st 并传入 helper', () {
      final cs = File('lib/services/chat_service.dart').readAsStringSync();
      final mi = File('lib/services/message_injector.dart').readAsStringSync();
      final df = File(
        'lib/services/chat_service_diagnosis_focus.dart',
      ).readAsStringSync();
      // ★ ADR-0004 步 5 批 1（2026-10-07）：诊断簇新归属文件（原 chat_service
      //   的 2 处 fading 降级 catch 随 DiagnosisInjectionService 迁出）。
      final dis = File(
        'lib/services/diagnosis_injection_service.dart',
      ).readAsStringSync();
      // ★ ADR-0024 A 刀（2026-12-19）：Q2+Q3 迁至独立类，2 处 fading 降级
      //   catch 随之落到此处（dis 2 → 0，asm 0 → 2，合计仍 4 处）。
      final asm = File(
        'lib/services/diagnosis_injection_assembler.dart',
      ).readAsStringSync();
      // 降级点应形如 catch (e, st) { <留痕调用>('...', e, st); }
      // ★ B5：留痕调用有两种合法形态（直调 / 注入回调），用交替匹配。
      //   用分隔符 `(?:\(\?|)` 会误配（`(` 是量词组开头）—— 改用非捕获组。
      final pattern = RegExp(
        r"catch \(e, st\) \{\s*(?:_logSafeRun|onSafeRun)\('[^']*', e, st\);",
      );
      // ADR-C134 批 2：chat_service 新增 2 处 fading 降级 catch
      // （_buildFadingBlock / _resolveFadingEligibility），带栈形态合规 2→4。
      // ★ B5 甲-1：chat_service 的升级阀降级 catch 迁至 diagnosis_focus
      //   （4 → 3），新增文件补 1 处（3 → 1），**两文件合计仍 4 处**。
      // ★ ADR-0004 步 5 批 1：同一口径 —— chat_service 的 2 处 fading 降级
      //   catch 迁至 diagnosis_injection_service，**合计仍 4 处**（换了归属，
      //   不是放宽）。
      expect(
        pattern.allMatches(cs).length +
            pattern.allMatches(df).length +
            pattern.allMatches(dis).length +
            pattern.allMatches(asm).length,
        4,
        reason:
            'chat_service + diagnosis_focus + diagnosis_injection_service '
            '+ diagnosis_injection_assembler '
            '合计 4 处降级点必须带栈（CR-53）'
            '（实际 cs=${pattern.allMatches(cs).length} '
            'df=${pattern.allMatches(df).length} '
            'dis=${pattern.allMatches(dis).length} '
            'asm=${pattern.allMatches(asm).length}）',
      );
      // ★ C1-5 第 1 批（2026-12-12）：设定注入支下沉后，带栈 catch 的「mi 面」
      //   横跨三文件（HEAD mi 35 处 → 拆后 mi + profile + setting 仍 **35** 处）。
      //   门槛 24 不动：分母不是「单文件」而是「message_injector 面」，
      //   只换归属、不放宽。
      // ★ C1-5 第 2 批（2026-12-12）：世界事实闸门 + 章节观察支再下沉 ——
      //   mi 面扩到六文件：mi 16 + pr 2 + st 9 + wd 1 + ft 4 + ob 3 = **35** 处逐分相等。
      // ★ C1-5 第 3 批（2026-12-12）：消息装配支下沉 ——
      //   mi 面扩到九文件：mi 0 + pr 2 + st 9 + wd 1 + ft 4 + ob 3
      //   + rf 5 + dg 4 + tr 7 = **35** 处逐分相等。
      final pr = File(
        'lib/services/message_injector_profile.dart',
      ).readAsStringSync();
      final st = File(
        'lib/services/message_injector_setting.dart',
      ).readAsStringSync();
      final wd = File(
        'lib/services/message_injector_world.dart',
      ).readAsStringSync();
      final ft = File(
        'lib/services/message_injector_fact.dart',
      ).readAsStringSync();
      final ob = File(
        'lib/services/message_injector_observation.dart',
      ).readAsStringSync();
      final rf = File(
        'lib/services/message_injector_reference.dart',
      ).readAsStringSync();
      final dg = File(
        'lib/services/message_injector_diagnosis.dart',
      ).readAsStringSync();
      final tr = File(
        'lib/services/message_injector_training.dart',
      ).readAsStringSync();
      final miFace =
          pattern.allMatches(mi).length +
          pattern.allMatches(pr).length +
          pattern.allMatches(st).length +
          pattern.allMatches(wd).length +
          pattern.allMatches(ft).length +
          pattern.allMatches(ob).length +
          pattern.allMatches(rf).length +
          pattern.allMatches(dg).length +
          pattern.allMatches(tr).length;
      expect(
        miFace,
        greaterThanOrEqualTo(24),
        reason:
            'message_injector 面降级点必须带栈（实测 $miFace 处：'
            'mi=${pattern.allMatches(mi).length} '
            'pr=${pattern.allMatches(pr).length} '
            'st=${pattern.allMatches(st).length} '
            'wd=${pattern.allMatches(wd).length} '
            'ft=${pattern.allMatches(ft).length} '
            'ob=${pattern.allMatches(ob).length} '
            'rf=${pattern.allMatches(rf).length} '
            'dg=${pattern.allMatches(dg).length} '
            'tr=${pattern.allMatches(tr).length}）',
      );
    });
  });

  group('CR-53 行为：captureError 落库', () {
    test('captureError 经真实 ErrorLogRepository 落 error_logs', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      ErrorHandler.instance.resetForTesting();
      ErrorHandler.instance.attachRepository(ErrorLogRepository(db));

      ErrorHandler.instance.captureError(
        level: 'error',
        category: 'database',
        message: '[SafeRun] 测试降级留痕: boom',
        stack: 'test stack trace',
      );

      // flush 为异步（unawaited _persist）——轮询等待落库
      var rows = <ErrorLog>[];
      for (var i = 0; i < 50; i++) {
        rows = await db.select(db.errorLogs).get();
        if (rows.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(rows, hasLength(1), reason: 'captureError 应落库');
      expect(rows.single.message, contains('测试降级留痕'));
      expect(rows.single.level, 'error');
      expect(rows.single.category, 'database');
    });
  });
}
