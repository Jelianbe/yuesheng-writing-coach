// ─────────────────────────────────────────────────────────────
// diagnosis_contract_test — B29 诊断解析 + 系统提示契约测试
//
// 锁定三类不应随重构漂移的行为：
//   1. DiagnosisParser 往返：合法 [YS_DIAGNOSIS] 块解析 → 字段齐全；
//      重建成协议文本再解析 → 关键字段一致（解析稳定）。
//   2. 失败降级：非法 JSON / 残缺块 / 无块 → diagnosis=null 但 displayContent 保留。
//   3. buildSystemPromptV2：L1 常驻核心 skill 必在、位置判断引导语必在、
//      L2 按需组按 mode 注入；[YS_ENTITY] 大纲协议块必注入。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/shared_constants.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/services/diagnosis_parser.dart';
import 'package:writingcoach/services/diagnosis_validator.dart';
import 'package:writingcoach/services/outline_service.dart';
import 'package:writingcoach/services/skill_dispatcher.dart';
import 'package:writingcoach/services/skill_layers.dart';
import 'package:writingcoach/services/skill_registry.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart';
import 'package:writingcoach/types/teaching_types.dart';

const String _kValidDiagnosisJson = '''
{
  "syndromes": [
    {
      "syndrome_id": "P005",
      "name": "句式单一",
      "severity": "L2",
      "evidence": ["他跑了", "她笑了"],
      "explanation": "句式重复缺乏变化"
    },
    {
      "syndrome_id": "P008",
      "name": "OC平面化",
      "severity": "L3",
      "evidence": ["两人对峙"],
      "explanation": "缺少张力与层次"
    }
  ],
  "suggested_actions": ["A003", "A004"],
  "confidence": 0.85,
  "root_cause_analysis": "结构层面缺乏变化",
  "next_focus": "P005",
  "feedback_summary": "建议先做句式练习",
  "suggested_phase": "P2_PRACTICE_LOOP",
  "suggested_beginner_level": "N2_SCENE",
  "teaching_mode": "socratic"
}
''';

String buildRaw(String innerJson, {String prefix = '', String suffix = ''}) =>
    '$prefix[YS_DIAGNOSIS]\n$innerJson[/YS_DIAGNOSIS]$suffix';

void main() {
  group('DiagnosisParser 往返一致性', () {
    test('合法块：解析字段齐全 + displayContent 剥离协议块', () {
      final raw = buildRaw(
        _kValidDiagnosisJson,
        prefix: '这是诊断说明文字。\n',
        suffix: '\n继续加油。',
      );
      final result = parseDiagnosis(raw);

      expect(result.diagnosis, isNotNull);
      final d = result.diagnosis!;
      expect(d.syndromes.length, 2);
      expect(d.syndromes[0].syndromeId, 'P005');
      expect(d.syndromes[0].severity, Severity.l2);
      expect(d.syndromes[0].evidence, ['他跑了', '她笑了']);
      expect(d.suggestedActions, ['A003', 'A004']);
      expect(d.confidence, closeTo(0.85, 1e-9));
      expect(d.suggestedPhase, TeachingPhase.p2PracticeLoop);
      expect(d.suggestedBeginnerLevel, BeginnerLevel.n2Scene);
      expect(d.teachingMode, TeachingMode.socratic);

      // displayContent 必须剥离 [YS_DIAGNOSIS] 块，仅保留前后自然语言
      expect(result.displayContent, contains('这是诊断说明文字。'));
      expect(result.displayContent, contains('继续加油。'));
      expect(result.displayContent, isNot(contains('[YS_DIAGNOSIS]')));
      expect(result.displayContent, isNot(contains('syndrome_id')));
    });

    test('重建往返：从解析结果重建协议块再解析 → 关键字段一致', () {
      final first = parseDiagnosis(buildRaw(_kValidDiagnosisJson)).diagnosis!;
      // 从 ParsedDiagnosis 重建一份协议 JSON（仅取契约关心的字段）
      final rebuilt = {
        'syndromes': first.syndromes
            .map(
              (s) => {
                'syndrome_id': s.syndromeId,
                'name': s.name,
                'severity': s.severity.value,
                'evidence': s.evidence,
                'explanation': s.explanation,
              },
            )
            .toList(),
        'suggested_actions': first.suggestedActions,
        'confidence': first.confidence,
      };
      final second = parseDiagnosis(buildRaw(jsonEncode(rebuilt))).diagnosis!;

      expect(second.syndromes.length, first.syndromes.length);
      expect(
        second.syndromes.map((s) => s.syndromeId).toList(),
        first.syndromes.map((s) => s.syndromeId).toList(),
      );
      expect(second.suggestedActions, first.suggestedActions);
      expect(second.confidence, first.confidence);
    });
  });

  group('DiagnosisParser 失败降级', () {
    test('非法 JSON 块 → diagnosis=null 但 displayContent 保留', () {
      final raw = '正常文本\n[YS_DIAGNOSIS]\n{ 这不是合法 json \n[/YS_DIAGNOSIS]\n尾部说明';
      final result = parseDiagnosis(raw);
      expect(result.diagnosis, isNull);
      expect(result.displayContent, contains('正常文本'));
      expect(result.displayContent, contains('尾部说明'));
      // 协议块被剥离，不泄漏原始 JSON
      expect(result.displayContent, isNot(contains('[YS_DIAGNOSIS]')));
    });

    test('无诊断块 → diagnosis=null，原文原样返回', () {
      final raw = '今天想聊聊开头怎么写';
      final result = parseDiagnosis(raw);
      expect(result.diagnosis, isNull);
      expect(result.displayContent, raw);
    });

    test('confidence 越界 → 校验失败 diagnosis=null', () {
      const bad = '''
      {
        "syndromes": [{"syndrome_id":"P005","name":"x","severity":"L2","evidence":["a"],"explanation":"e"}],
        "suggested_actions": ["A003"],
        "confidence": 1.5
      }''';
      final result = parseDiagnosis(buildRaw(bad));
      expect(result.diagnosis, isNull);
    });
  });

  group('confidence 可选口径一致性（T-20261219-01 AC-1）', () {
    /// 同一份缺 `confidence` 的合法诊断 JSON（坏值用例再叠加 confidence 键）。
    Map<String, dynamic> diagnosisJsonWithoutConfidence() => {
      'syndromes': [
        {
          'syndrome_id': 'P005',
          'name': '句式单一',
          'severity': 'L2',
          'evidence': ['他跑了', '她笑了'],
          'explanation': '句式重复缺乏变化',
        },
      ],
      'suggested_actions': ['A003'],
      'root_cause_analysis': '结构层面缺乏变化',
      'next_focus': 'P005',
    };

    test('marker 形态缺 confidence ⇒ 诊断保留、confidence=0.0、warning 留痕', () {
      // ★ 修复前可红：改动前 marker 形态走第二层 validator，`conf is! num`
      //   ⇒ 加 error ⇒ jsonValidation.valid=false ⇒ diagnosis=null，整块诊断被丢。
      //   本夹具在修复前必红（diagnosis==null）；修复后缺失只产观测级 warning。
      final result = validateDiagnosisOutput(
        '自然语言说明',
        diagnosisJsonWithoutConfidence(),
      );
      expect(result.diagnosis, isNotNull);
      expect(result.diagnosis!.confidence, 0.0);
      expect(result.jsonValidation.valid, isTrue);
      expect(
        result.jsonValidation.warnings,
        contains(kConfidenceMissingWarning),
      );
    });

    test('围栏形态缺 confidence ⇒ parser 诊断保留、confidence=0.0（与 marker 一致）', () {
      // 围栏形态（```diagnosis ... ```，无 marker）不经第二层 validator，走
      // parser 链；parser 侧 `_validateConfidence` 对缺失本就缺省 0.0——
      // 本条修复前即非 null，**不是**「修复前可红」用例，勿误写。两形态结果
      // 一致（都非 null、confidence=0.0）才是本卡判据。
      final json = diagnosisJsonWithoutConfidence();
      final fenced = '自然语言前缀\n```diagnosis\n${jsonEncode(json)}\n```\n后缀';
      final result = parseDiagnosis(fenced);
      expect(result.diagnosis, isNotNull);
      expect(result.diagnosis!.confidence, 0.0);
    });

    test('坏值 confidence（1.5 / -0.1 / "0.8"）仍拒，且不出现缺失 warning', () {
      for (final bad in [1.5, -0.1, '0.8']) {
        final json = <String, dynamic>{
          ...diagnosisJsonWithoutConfidence(),
          'confidence': bad,
        };
        final result = validateDiagnosisOutput('自然语言说明', json);
        expect(
          result.jsonValidation.valid,
          isFalse,
          reason: '坏值 $bad 必须仍按 error 拒',
        );
        expect(
          result.jsonValidation.warnings,
          isNot(contains(kConfidenceMissingWarning)),
        );
      }
    });

    test('parser 层缺失 confidence ⇒ 缺省 0.0（marker 形态守卫）', () {
      final raw = buildRaw(jsonEncode(diagnosisJsonWithoutConfidence()));
      final result = parseDiagnosis(raw);
      expect(result.diagnosis, isNotNull);
      expect(result.diagnosis!.confidence, 0.0);
    });
  });

  group('buildSystemPromptV2 契约', () {
    test('diagnosis 模式：L1 核心 + 位置引导 + L2 诊断组 全部注入', () {
      final result = buildSystemPromptV2(
        SkillLoadContext(
          phase: TeachingPhase.p2PracticeLoop,
          subphase: TeachingSubphase.diagnosis,
          attitude: AttitudeLevel.gentle,
        ),
      );

      expect(result.systemPrompt, isNotEmpty);
      // 位置判断引导语始终注入末尾
      expect(result.systemPrompt, contains('内容位置判断（必读）'));

      // L1 常驻核心 skill：已注册项必须出现在 system prompt 中
      for (final id in l1SkillIds) {
        final skill = getSkill(id);
        if (skill != null) {
          expect(
            result.systemPrompt.contains(skill.content),
            isTrue,
            reason: 'L1 核心 skill 缺失: $id',
          );
        }
      }

      // L2 diagnosis 组：已注册项必须出现。
      // 索引 skill 自 T-20261028-06（B 包）起由 dispatcher 按「用户禁用集 +
      // 短链排除并集」动态重建，不再逐字等于静态注册内容 ⇒ 比对重建后的正文。
      // ★ T-20261031-11 件①：并集真源 = kShortChainExcludedSyndromeIds（P022 + P031），
      //   期望串与装配点**必须用同一常量**，不许各写一份 spread。
      // ★ T-20261101-03：本段的 `reason:` 文案已与判据能力边界对齐 ——
      //   断言钉住的是**同源不变式**「注入面逐字 == excludeNonDiagnosableActionRows(库常量)」
      //   （期望值与注入面走**同一**过滤函数），**不是**「这条 skill 有没有被注入」。
      //   ⇒ 红驱动去处二选一：M3-a 变异**注入点** `skill_dispatcher.dart:391`
      //     （注入面不再过滤）／ M3-b 变异**本护栏侧期望值**（改回未过滤的 `expected`）。
      //   ⚠️ 本护栏**不是**「过滤是否真的发生」的判据 —— 两侧同源 ⇒ 同源平移即恒绿
      //     （M3-c 变异过滤函数为恒等时本段仍绿）；那个判据在
      //     `v2_action_table_filter_test.dart`（N1/N4）。
      for (final ref in getL2SkillIds(L2Mode.diagnosis)) {
        final skill = getSkill(ref.skillId);
        if (skill != null) {
          final expected = ref.skillId == 'syndrome-diagnosis-index'
              ? buildSyndromeIndexContent(kShortChainExcludedSyndromeIds)
              : skill.content;
          expect(
            result.systemPrompt.contains(
              ref.skillId == 'coaching-actions-v2'
                  ? excludeNonDiagnosableActionRows(expected)
                  : expected,
            ),
            isTrue,
            reason:
                'L2 注入面 ≠ 过滤后库常量（${ref.skillId}）—— '
                '钉住的是同源不变式「注入面逐字 == '
                'excludeNonDiagnosableActionRows(库常量)」，'
                '不是「该 skill 有没有被注入」；'
                '红驱动去处 = M3-a 变异注入点 skill_dispatcher.dart:391 '
                '/ M3-b 变异本护栏侧期望值',
          );
        }
      }
    });

    test('attitude 档位随 context 注入（态度档位 skill 生效）', () {
      final result = buildSystemPromptV2(
        SkillLoadContext(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.sensei,
        ),
      );
      expect(result.loadedSkillIds, contains('attitude-sensei'));
    });

    // N29 防复发护栏（A.12.25）：「必附加：哪怕只有一段」与
    // 「不附加：从零构建」在 0-200 字草稿上正面撞车且无优先级——
    // L1 常驻的 3.9 诊断输出协议必须含撞车裁决段（任何模式都注入 L1）。
    test('N29 护栏：3.9 诊断协议含 0-200 字撞车裁决', () {
      final result = buildSystemPromptV2(
        SkillLoadContext(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
          isBeginner: true,
        ),
      );
      expect(result.systemPrompt, contains('撞车裁决'));
      expect(result.systemPrompt, contains('从零构建优先，不附加'));
      // 用户主权：主动请求评价时必附加（R-009）
      expect(result.systemPrompt, contains('主动请求评价/诊断** → 必附加'));
    });

    // N30 防复发护栏（A.12.27）：P1 阶段诊断块怎么办，两处表述打架——
    // L1 常驻说「可开始隐性诊断（诊断块中附 syndromes）」，beginner 侧却说
    // 「不给诊断块」，且「隐性标注」全文无定义 → 模型只能猜。
    // 现在统一为：诊断块照常附加、只填 syndromes，且「隐性诊断」带可操作定义。
    test('N30 护栏：隐性诊断有定义，且不再要求不给诊断块', () {
      final result = buildSystemPromptV2(
        SkillLoadContext(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.gentle,
          isBeginner: true,
        ),
      );
      expect(result.systemPrompt, contains('隐性诊断'));
      // 「不给诊断块」与 §3.9 必附加正面冲突，不得回归
      expect(result.systemPrompt, isNot(contains('不给诊断块')));
      // 定义必须可操作：说清只填 syndromes、不训练
      expect(result.systemPrompt, contains('只填 `syndromes`'));
    });

    // N34 防复发护栏（A.12.27）：跳阶段阈值三处打架——旧文案
    // 「用户主动请求评价时可跳过前两阶段」无条件跳两级，与 beginner 侧
    // 「200+ 字并请求评价才跳过 P0」条件与目标阶段都不一致；态度档位侧的
    // 「100+ 字」则被混为同一维度（实际是 gentle→yuesheng 的升档信号）。
    test('N34 护栏：跳级裁决分级 + 态度档位维度已区分', () {
      final result = buildSystemPromptV2(
        SkillLoadContext(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
          isBeginner: true,
        ),
      );
      // 无条件跳过两级 / 跳过阶段二的旧措辞不得回归
      expect(result.systemPrompt, isNot(contains('可跳过前两阶段')));
      expect(result.systemPrompt, contains('任何情况下都不跳过'));
      // 分级裁决：有 200+ 字或自带明确问题 → 可进 P2；否则停在 P1
      expect(result.systemPrompt, contains('停在阶段二，用提问引导帮学员自己发现问题'));
      // 态度档位（100+ 字）与阶段跳级（200+ 字）维度区分
      expect(result.systemPrompt, contains('维度区分'));
      expect(result.systemPrompt, contains('不要拿它判断阶段迁移'));
    });

    // N38 防复发护栏（A.12.27）：suggested_phase 挂在「可选字段」标题下，
    // 与「迁移动作」的必做身份冲突——gp-13 三次全按可选项处理而漏填，
    // 且代码侧入口守卫因此整条迁移路径都不进入，迁移静默丢失无任何痕迹。
    test('N38 护栏：suggested_phase 声明为条件必填', () {
      final result = buildSystemPromptV2(
        SkillLoadContext(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.gentle,
        ),
      );
      expect(result.systemPrompt, contains('条件必填'));
      // 「系统不会替你补」——同时封住 beginner_p3 侧「phase-mapper 会标记」的误导
      expect(result.systemPrompt, contains('系统只校验你填的值，不会替你补'));
      // 旧的「仅在阶段迁移信号出现时填」弱措辞不得回归
      expect(result.systemPrompt, isNot(contains('仅在阶段迁移信号出现时填')));
    });

    // E.3 防复发护栏（A.12.28）：L1 常驻新增「冲突时的裁决顺序」元规则。
    // 本轮审阅确认的 6 处跨 Skill 冲突（C2/C35/C36/C45 + teaching-strategy
    // §3.6 vs §3.8）此前无一处定义优先级；而 C63/C64/C66/N29 的修法其实都已
    // 隐式应用了这套顺序——现在显式化为元规则，并补上 E.3 原文漏列的 V-10。
    test('E.3 护栏：L1 常驻含冲突裁决顺序元规则且顺序不可重排', () {
      final result = buildSystemPromptV2(
        SkillLoadContext(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.yuesheng,
        ),
      );
      final p = result.systemPrompt;
      expect(p, contains('冲突时的裁决顺序'));
      // 第 1 条产品底线——含 E.3 原文漏列的 V-10（C66 的裁决依据就是它）
      expect(p, contains('V-10 判断必须锚定学员原文'));
      // 第 2 条用户主权（C63 / N29 的裁决依据）
      expect(p, contains('用户主权（R-009）'));
      // 第 6 条示例不是格式（26 条 P1 里有 12 条的根因在此）
      expect(p, contains('都不是格式要求'));

      // 顺序断言：序号小的必须出现在序号大的之前——防止有人重排优先级
      final order = [
        p.indexOf('产品底线'),
        p.indexOf('用户主权（R-009）'),
        p.indexOf('当前阶段规则'),
        p.indexOf('L2 当前组的 Skill'),
        p.indexOf('建议级条目'),
        p.indexOf('示例话术'),
      ];
      for (var i = 0; i < order.length; i++) {
        expect(order[i], greaterThan(-1), reason: '第 ${i + 1} 条缺失');
      }
      for (var i = 1; i < order.length; i++) {
        expect(
          order[i - 1],
          lessThan(order[i]),
          reason: '第 $i 条必须排在第 ${i + 1} 条之前',
        );
      }
    });
  });

  group('[YS_ENTITY] 大纲协议块契约', () {
    test('实体协议说明包含 [YS_ENTITY] 开闭标记与输出顺序约束', () {
      // OutlineService.buildEntityProtocolContext 为纯函数（不触 repo），
      // 仅需一个占位 repo 构造实例。
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final service = OutlineService(OutlineRepository(db));
      final ctx = service.buildEntityProtocolContext();

      expect(ctx, contains('[YS_ENTITY]'));
      expect(ctx, contains('[/YS_ENTITY]'));
      // 强约束：实体块优先级高于自然语言诊断说明（防 max_tokens 截断丢失）
      expect(ctx, contains('宁可压缩自然语言诊断说明也不得省略'));
    });
  });

  group('临场输出约束契约', () {
    test('kLiveOutputConstraints 锁定关键指令不被误删', () {
      expect(kLiveOutputConstraints, contains('临场输出约束'));
      expect(kLiveOutputConstraints, contains('一次只抛一个点'));
      expect(kLiveOutputConstraints, contains('表达密度'));
      expect(kLiveOutputConstraints, contains('不堆叠'));
    });
  });
}
