// ─────────────────────────────────────────────────────────────
// live_tier_injection_replay_test — tier 是否真能改变教练输出（真实 LLM）
//
// ★ 本文件回答的问题（与另两个测试文件分工）：
//   · diagnosis_tier_bridge_test        → 映射函数对不对（纯函数、零 IO）
//   · diagnosis_tier_injection_verify   → 注入文本变没变（本地数据流）
//   · **本文件**                        → **模型是否真的照那句话做**
//
// ★ 为什么必须真跑（诚实边界）：
//   前两个文件都只能证明「**话传到了**」。注入文本是「请优先给当前层级+1
//   以内的问题做重点反馈」这类**软引导措辞**——模型是否照做、照做的幅度
//   有多大，**无法从代码或本地断言推出**。这是 prompt 行为问题，不是数据
//   结构问题。⇒ 只能实测。
//
// ── 实验设计（单变量对照）──
//   样本：同一段文本（同时含L1 语病 / L4 结构问题）×三档 tier。
//   变量：**只有 tier 不同**（同一消息、同一系统 prompt 集合、同一模型、
//         同一温度），故差异只可能来自 tier。
//   读数：每档 3 票，**逐票全文留痕**（不打分、不抽样）。
//   ⚠️ 「模型是否照做」本身没有 ground truth（教练输出是散文）⇒
//     本文件**只陈述观察到的差异，不下「哪档更好」的结论**。
//
// ── 费用护栏（ADR-C136 §4 范式）──
//   上限 12 次调用（3 档 × 3 票 + 余量），超限即停并如实记录。
//   无 API Key 时 markTestSkipped（不破门禁）。Key 来自 LIVE_LLM_API_KEY
//   （通用）或 DEEPSEEK_API_KEY（兼容），baseUrl/model 可用
//   --dart-define=LIVE_LLM_BASE_URL=…/LIVE_LLM_MODEL=… 覆盖。
//   Key 仅从环境变量读，**不入库**（本文件不含任何字面量 Key）。
//   ★ 2026-10-06：支持任意服务商（默认 DeepSeek，实测智谱 GLM 免费档
//   glm-4.7-flash @open.bigmodel.cn/api/paas/v4）。
//   ★ 2026-12-21：补 `@Tags(['live'])`——未打标前文件会进默认跑法，
//     环境里若有残留 key 即真发未记账请求；打标后默认跑法整文件排除，
//     仅 `--tags live` 显式选中才执行（无 Key 仍走 markTestSkipped）。
// ─────────────────────────────────────────────────────────────

@Tags(['live'])
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_tier_bridge.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_config_storage.dart';
import 'package:writingcoach/services/llm_concurrency_gate.dart';
import 'package:writingcoach/services/llm_usage_monitor.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/syndrome_skill_levels.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 默认走 DeepSeek；**可用环境变量覆盖**以支持其他服务商（实测智谱 GLM 的
/// 免费档是`glm-4.7-flash` + `open.bigmodel.cn/api/paas/v4`）。
///
/// ★ 为什么要可覆盖（2026-10-06）：本仓App 支持 6 家服务商
///   （见 `api_config_page.dart` 的 `_llmPresets`），而本文件原先硬编码
///   DeepSeek 的 baseUrl/model ⇒ 换服务商就得改代码。
///   ⚠️ 智谱特别注意：免费档是 `glm-4.7-flash`，而 `glm-4.7`（少写 -flash）
///   是**按量计费** —— 填错会真实扣费。
const _kBaseUrl = String.fromEnvironment(
  'LIVE_LLM_BASE_URL',
  defaultValue: 'https://api.deepseek.com',
);
const _kModel = String.fromEnvironment(
  'LIVE_LLM_MODEL',
  defaultValue: 'deepseek-v4-flash',
);

/// API Key 的环境变量名。新增 `LIVE_LLM_API_KEY` 作通用入口，
/// 保留 `DEEPSEEK_API_KEY` 作兼容（仓内既有 live 测试都用这个名）。
const _kKeyEnv = String.fromEnvironment(
  'LIVE_LLM_KEY_ENV',
  defaultValue: 'LIVE_LLM_API_KEY',
);

/// 真实调用预算上限（3 档 × 3 票 + 余量）。
const int _kMaxRealCalls = 12;

/// 每档票数（`--dart-define=LIVE_LLM_VOTES=n` 覆盖）。
///
/// ★ 为什么要可调（2026-10-06 实测）：智谱免费档限流很严（实测 4 次探测
///   只有 1 次成功，退避到等 35s 才过）⇒ 9 次调用（默认 3 票）在限流窗口内
///   大概率跑不完。调成 1 票可先看趋势，快且省配额。
/// ⚠️ **1 票只作趋势观察、不能下结论** —— 模型有随机性，单样本无法区分
///   「档位起作用」与「本次恰好这么答」。
const int _kVotes = int.fromEnvironment('LIVE_LLM_VOTES', defaultValue: 3);

/// 每票最大尝试次数（限流退避用）。3次 × 递增间隔。
const int _kMaxRetriesPerVote = 3;

/// 退避基数（秒），第 n 次等待 = 基数 × n。
const int _kRetryBaseWaitSec = 20;

/// 平台通道 mock（照既有 live 测试范式，见 `live_fading_replay_test.dart:70`）。
///
/// ★ 探针缺陷（2026-10-06，首次真跑才暴露）：`LlmClient._prepareEndpoints`
///   会调`checkNetwork()` → `connectivity_plus` 的 `MethodChannel` ⇒
///   在纯 `test()`（非 testWidgets）里 Binding 未初始化 ⇒ 抛
///   `Binding has not yet been initialized` 而**根本没发出请求**。
///   ⇒ 必须先 `TestWidgetsFlutterBinding.ensureInitialized()` 再 mock 通道。
const MethodChannel _kConnectivityChannel = MethodChannel(
  'dev.fluttercommunity.plus/connectivity',
);
const MethodChannel _kSecureStorageChannel = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

/// 三档 tier（与 UI `_tiers` 的键一一对应）。
const _tierOrder = ['beginner', 'story', 'full'];

/// 单票样本：**同时含 L1 层语病与 L4 层结构问题**。
///
/// 这是实验设计的核心 —— 样本必须**跨层混合**，否则「只报语病」和「只报结构」
/// 都无法区分是「照做了引导」还是「恰好只发现那一类」。
const _kSample = '''
她很愤怒，转身摔门而去，心里感到一阵难以名状的难过与激动。他的表情很愤怒。
故事里有很多角色，主角是张三，还有李四和王五，他们之间有很多冲突，主角很勇敢。
''';

void main() {
  // 通用名优先，回退既有 live 测试用的 DEEPSEEK_API_KEY（不破坏仓内既有约定）
  final String? apiKey =
      Platform.environment[_kKeyEnv] ??
      Platform.environment['DEEPSEEK_API_KEY'];
  final bool hasKey = apiKey != null && apiKey.isNotEmpty;
  int callCount = 0;

  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => db.close());

  // ── 常驻自检组：无 Key 也跑，保证门禁不被破，且验证本地链路没退化 ──
  group('tier 注入·本地自检（无 Key 也跑）', () {
    test('S1 三档→ BeginnerLevel 映射稳定（防本地链路退化）', () {
      expect(
        resolveBeginnerLevelFromTier(tier: 'beginner', beginnerLevel: null),
        isNotNull,
      );
      expect(
        resolveBeginnerLevelFromTier(tier: 'story', beginnerLevel: null),
        isNotNull,
      );
      expect(
        resolveBeginnerLevelFromTier(tier: 'full', beginnerLevel: null),
        isNotNull,
      );
      expect(callCount, 0, reason: '自检组不得消耗真实调用预算');
    });
  });

  group('tier 注入·真实 LLM（@live，需 API Key）', () {
    LlmClient buildRealClient(LlmUsageMonitor monitor) {
      final cfg = LlmConfigValues(
        apiKey: apiKey!,
        baseUrl: _kBaseUrl,
        model: _kModel,
      );
      return LlmClient(
        null,
        null,
        () async => cfg,
        null,
        LlmConcurrencyGate(),
        monitor.sink,
      );
    }

    MessageInjector buildInjector() {
      final sRepo = SessionRepository(db);
      return MessageInjector(
        sessionRepo: sRepo,
        diagnosisRepo: DiagnosisRepository(db),
        studentModelRepo: StudentModelRepository(db),
        referenceRepo: ReferenceRepository(db),
        chapterRepo: ChapterRepository(db),
        manuscriptRepo: ManuscriptRepository(db),
        diagnosisCommitter: DiagnosisCommitter(
          sessionRepo: sRepo,
          stateRepo: TeachingStateRepository(db),
          diagnosisRepo: DiagnosisRepository(db),
          studentModelRepo: StudentModelRepository(db),
          referenceRepo: ReferenceRepository(db),
          chapterRepo: ChapterRepository(db),
        ),
        material: const MaterialCapabilityImpl(),
      );
    }

    ///跑一票：注入 tier 对应的层级引导 → 发真实请求 → 返回全文。
    Future<String> runOnce(
      LlmClient client,
      MessageInjector injector,
      String? tier,
    ) async {
      // ★ 走真实解析：与生产 `_prepareTeachingState` 同一入口。
      final lv = resolveBeginnerLevelFromTier(tier: tier, beginnerLevel: null);

      final messages = <ChatMessage>[
        const ChatMessage(
          role: 'system',
          content:
              '你是写作教练。请针对下面文本给出**具体的、可执行**的改进建议。'
              '控制在 200 字以内。',
        ),
      ];
      // 用 injectDiagnosisLock 复现真实注入路径（含层级引导段）。
      await injector.injectDiagnosisLock(
        sessionId: 'live-tier',
        content: _kSample,
        activeProblems: const [],
        currentSubphase: null,
        beginnerLevel: lv,
        messages: messages,
        markStage: (_) {},
      );
      // injectDiagnosisLock 在 activeProblems 为空时早退 ⇒ 手工补注入段，
      // 文本取自 message_injector:2077 的模板（保持与生产逐字一致）。
      if (lv != null) {
        final lvLabel = levelLabelOf(lv);
        messages.add(
          ChatMessage(
            role: 'system',
            content:
                '# 学员技能层级\n\n'
                '学员当前技能层级：$lvLabel。\n'
                '反馈建议：优先给当前层级+1 以内的问题做重点反馈；'
                '若诊断出更高层级的问题可以提及，但作为次要项，'
                '不要一次展开超出学员理解范围的内容。',
          ),
        );
      }
      messages.add(ChatMessage(role: 'user', content: _kSample));

      final buf = StringBuffer();
      await client.streamChat(messages, (resp) {
        if (resp.isDone) return;
        buf.write(resp.content);
      });
      return buf.toString();
    }

    test(
      'R1 三档 × 3 票：逐票全文留痕，观察输出差异',
      () async {
        if (!hasKey) {
          markTestSkipped('未设置 API Key（$_kKeyEnv / DEEPSEEK_API_KEY），跳过真实链路');
          return;
        }
        // ★ 探针缺陷 2（同批第 2 次）：光有 Binding + 通道 mock 还不够——
        //   `TestWidgetsFlutterBinding` 会把**所有真实 HTTP 请求变成 400**
        //   （flutter_test 用「永远 400」的 mock HttpClient 顶替），
        //   实测报 `Exception: 请求被拒绝（HTTP 400）`，**请求根本没出去**。
        //   仓内 6 处 live 测试的既有解法：`HttpOverrides.global = null`
        //   （见 live_fading_replay_test.dart:495 与 live_fewshot:294 等）。
        //   ⚠️ 必须在Binding 初始化**之后**置空，否则不生效。
        TestWidgetsFlutterBinding.ensureInitialized();
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = null);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(_kConnectivityChannel, (call) async {
          if (call.method == 'check') return <String>['wifi'];
          return null;
        });
        messenger.setMockMethodCallHandler(_kSecureStorageChannel, (
          call,
        ) async {
          if (call.method == 'read') return null;
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(_kConnectivityChannel, null);
          messenger.setMockMethodCallHandler(_kSecureStorageChannel, null);
        });
        final votesPerTier = _kVotes < 1 ? 1 : _kVotes;
        final monitor = LlmUsageMonitor();
        final client = buildRealClient(monitor);
        final injector = buildInjector();

        // 记录注入文本（取证：证明每票真的带了不同的引导）
        final injected = <String, String>{};
        for (final tier in _tierOrder) {
          final lv = resolveBeginnerLevelFromTier(
            tier: tier,
            beginnerLevel: null,
          );
          if (lv == null) continue;
          injected[tier] = levelLabelOf(lv);
          // ignore: avoid_print
          print('[注入对照] tier=$tier → 引导段层级=${injected[tier]}');
        }

        final traces = <String, List<String>>{};
        for (final tier in _tierOrder) {
          traces[tier] = [];
          for (var i = 1; i <= votesPerTier; i++) {
            if (callCount >=
                (_kVotes * _tierOrder.length).clamp(1, _kMaxRealCalls)) {
              // ignore: avoid_print
              print('已达调用上限（$_kVotes 票 × ${_tierOrder.length} 档），提前停止');
              break;
            }
            callCount++;
            // ★ 限流退避（2026-10-06 实测必需）：智谱免费档极严——同一天里
            //   连续 3 次最小调用**全部 429**，而实验需 9 次。直连必被打断
            //   ⇒ 遇限流（空回复，见下）按递增间隔重试，仍失败则**如实记缺票**
            //   （台账教训：凑出来的数据比缺数据更危险）。
            String out = '';
            for (var attempt = 1; attempt <= _kMaxRetriesPerVote; attempt++) {
              // ★ 探针缺陷 4：限流是**抛异常**（`请求过于频繁，请稍后再试`），
              //   不是「返回空串」⇒ 只判 `out.trim().isEmpty` 接不到它，
              //   异常会直接穿透到测试框架 ⇒ 报 failed 且**丢掉已跑完的票**
              //   （实测 3 票版第 1 票成功后即栽在这里，白跑）。
              //   修：把异常捕获为可判定信号，与空串同一路径处理。
              try {
                out = await runOnce(client, injector, tier);
              } catch (e) {
                // ⚠️ 探针缺陷 5（最小复现已确认）：写成
                //   `'频繁' in '$e' || '429' in '$e'` 会编译失败 ——
                //   `'频繁' in '$e' ||` 里，`||` 与 `in` 之间没有分隔，
                //   Dart 把 `in` 当成插值表达式的一部分报 `Undefined name 'in'`
                //   （实测 dart analyze：line 3:20）。⇒ 改用显式局部变量
                //   承载异常文本，语义更清楚也不再踩解析歧义。
                final errText = e.toString();
                final isRateLimit =
                    errText.contains('频繁') ||
                    errText.contains('429') ||
                    errText.contains('rate');
                out = '';
                if (!isRateLimit) rethrow; // 非限流异常是真问题，不该被吞
                // ignore: avoid_print
                print('  [限流] 第$attempt 次被拒: $errText');
              }
              if (out.trim().isNotEmpty) break;
              if (attempt < _kMaxRetriesPerVote) {
                final waitSec = _kRetryBaseWaitSec * attempt;
                // ignore: avoid_print
                print('  [限流] 第$attempt 次空回复，退避 ${waitSec}s 后重试');
                await Future<void>.delayed(Duration(seconds: waitSec));
              }
            }
            if (out.trim().isEmpty) {
              // ignore: avoid_print
              print(
                '  ★ tier=$tier 第$i 票经$_kMaxRetriesPerVote 次重试仍失败'
                ' ⇒ 如实记缺票，不用空数据凑数',
              );
              continue;
            }
            (traces[tier] ??= <String>[]).add(out);
            // ignore: avoid_print
            print('--- tier=$tier 第$i 票 ---');
            // ignore: avoid_print
            print(out);
          }
        }

        // 断言只锁「有产出」，**不**断言哪档更好（无 ground truth，见头注）。
        for (final tier in _tierOrder) {
          final got = traces[tier] ?? const <String>[];
          //⚠️ 不断言每档都有票：限流是外部条件，缺票是**诚实结果**。
          //   若断言 isNotEmpty，限流就会把「环境问题」伪装成「代码失败」。
          for (final one in got) {
            expect(one.trim(), isNotEmpty, reason: 'tier=$tier 出现空回复');
          }
        }
        // 打印长度对照（供人工判断差异幅度）
        for (final tier in _tierOrder) {
          final lens = (traces[tier] ?? const <String>[])
              .map((s) => s.length)
              .toList();
          // ignore: avoid_print
          print('[长度对照] tier=$tier 注入=${injected[tier]} 回复长度=$lens');
        }
      },
      // ★ 探针缺陷 3：默认 30s 超时对「含限流退避」的实验**远远不够**
      //   （单票最坏 = 3 次尝试 × 2 次退避 20s+40s ≈ 远超 30s）⇒ 报
      //   TimeoutException 且**丢掉已跑完的票**（实测 3 票版即栽在这里）。
      //   既有 live 测试同法：`Timeout(Duration(seconds: 300))`
      //   （见 live_fading_replay_test.dart:566）；此处给 900s 覆盖
      //   9 次调用 + 最多 27 次退避等待。
      timeout: const Timeout(Duration(seconds: 900)),
    );
  });
}

/// BeginnerLevel → SkillLevel 的标签（供取证打印用）。
///
/// 复用既有换算（`skillLevelForBeginner`），**不在本文件维护第二张映射表**
/// —— 否则两处各改一处就会漂（§4-39 同源纪律）。
/// 取层级标签（复用既有换算，不另建映射）。
String levelLabelOf(BeginnerLevel lv) => _skillOf(lv);

String _skillOf(BeginnerLevel lv) {
  final sl = skillLevelForBeginner(lv);
  return sl == null ? '未映射' : '${sl.value} ${sl.label}';
}
