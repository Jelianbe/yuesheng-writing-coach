// T-20261215-04 批 1 · message_assembly_service 真分解等价值矩阵夹具
//
// 判据（E1）：抽取前后逐字段 / 逐输出读数完全一致。
// 本夹具为**独立金标准**：期望值手写（取自改前实测基线读数），不调用被测实现推导。
//
// 改前基线读数来源：施工前用临时探针（MessageAssemblyService 原版公开方法 +
// 同组输入）实跑落盘，逐行读数固定为本文件的 expected 常量；施工后以
// 「新独立类 MessageFlowWindow / 纯函数库 message_history_filter」+ 宿主薄委派
// 同输入复跑，须逐字段一致。
//
// 覆盖（对应报批稿 §3.1）：
//   #M01–M03 kHistoryExcludedMessageTypes / excludeFromLlmHistory / 宿主别名方法
//   #M04–M07 shapeHistoryForLlm（返回值 + 分组计数日志 + 无剔除日志 + 原表不动）
//   #M08–M09 collectPriorUserTextsFrom（5 组输入）/ 宿主 collectPriorUserTexts 转发
//   #M10–M12 MessageFlowWindow.observeBridgeEntry
//   #M13     resolveFlowWindow 真值表（14 行：消息心流 / 编辑活跃 / 求助 / 升级阀）
//   #M14     observeAndResolveFlow（case A / case B，含调用序与日志）
//   #M15     宿主 E 簇薄委派 ≡ 直接调用 MessageFlowWindow（真值表逐行）
//   #M16     宿主 export 入口：kHistoryExcludedMessageTypes / excludeFromLlmHistory
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/database/database.dart' show Message;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart'
    show ActiveProblemView, DiagnosisRepository;
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/chat_service_diagnosis_focus.dart';
import 'package:writingcoach/services/message_assembly_service.dart' as host;
import 'package:writingcoach/services/message_flow_window.dart';
import 'package:writingcoach/services/message_history_filter.dart';
import 'package:writingcoach/services/prompt_assembly_service.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 唯一标记串：模拟「上一轮诊断卡里逐字引用的学员原文证据句」。
const String _oldEvidenceMarker = '他很悲伤地离开了。';

/// 诊断卡 payload JSON（形态照 message_card_service.insertDiagnosisResultCard）。
String _diagnosisCardJson() {
  return '{"syndromeCount":1,"syndromes":[{"syndromeId":"P011",'
      '"name":"信息倾泻","severity":"L2",'
      '"evidence":["$_oldEvidenceMarker"],"evidenceCount":1}],'
      '"suggestedActions":[],"confidence":0.8,"diagnosisId":"d1"}';
}

Message _msg(String role, String content, {String type = 'chat', int ts = 0}) =>
    Message(
      id: 'm-$ts-$role-$content',
      sessionId: 's1',
      role: role,
      content: content,
      timestamp: ts,
      messageType: type,
      truncated: 0,
    );

List<ActiveProblemView> _problems(int n) => [
  for (var i = 0; i < n; i++)
    ActiveProblemView(
      syndromeId: 'P01$i',
      syndromeName: '症候$i',
      severity: 'L2',
      confirmationStatus: 'confirmed',
    ),
];

/// 7 条混合列表：保留 3 条（chat user / chat assistant / teacher_suggestion），
/// 剔除 4 条（novice_chat / diagnosis_result / diagnosis_summary / diagnosis_failed）。
List<Message> _mixedRaw() => [
  _msg('user', '我改完了，再帮我看看', ts: 1),
  _msg('user', '我完全不会写，从零开始教我吧', type: 'novice_chat', ts: 2),
  _msg('system', _diagnosisCardJson(), type: 'diagnosis_result', ts: 3),
  _msg('system', '{"summary":"x"}', type: 'diagnosis_summary', ts: 4),
  _msg('assistant', '{"failureCount":1}', type: 'diagnosis_failed', ts: 5),
  _msg('assistant', '你这一段的开头钩子很弱。', ts: 6),
  _msg('user', '老师再给点建议', type: 'teacher_suggestion', ts: 7),
];

List<String> _contents(List<Message> rows) =>
    rows.map((m) => m.content).toList();

List<String> _types(List<Message> rows) =>
    rows.map((m) => m.messageType).toList();

// ── 测试替身（只实现被点到的成员；其余走 noSuchMethod） ──────────────

class _StubSessionRepo implements SessionRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SessionRepository.${invocation.memberName}');
}

class _StubDiagnosisRepo implements DiagnosisRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('DiagnosisRepository.${invocation.memberName}');
}

class _StubRef implements ReferenceCapability {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('ReferenceCapability.${invocation.memberName}');
}

class _StubPrompt implements PromptAssemblyService {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'PromptAssemblyService.${invocation.memberName}',
  );
}

class _FakeFocus implements ChatServiceDiagnosisFocus {
  _FakeFocus(this.bypass, this.events);
  final bool bypass;
  final List<String> events;
  int calls = 0;
  String? lastArgs;

  @override
  Future<bool> shouldBypassFlowWindow(
    String sessionId,
    List<ActiveProblemView> activeProblems,
  ) async {
    calls++;
    lastArgs = '$sessionId/${activeProblems.length}';
    events.add('focus');
    return bypass;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'ChatServiceDiagnosisFocus.${invocation.memberName}',
  );
}

/// 同时装「新独立类」与「宿主服务」两臂（同配置、各自独立记录）。
class _Harness {
  _Harness({required bool bypass, int? lastSend}) : lastSendAt = lastSend {
    focus = _FakeFocus(bypass, events);
    window = MessageFlowWindow(
      diagnosisFocus: focus,
      readLastSendAt: _read,
      writeLastSendAt: _write,
    );
    service = host.MessageAssemblyService(
      sessionRepo: _StubSessionRepo(),
      diagnosisRepo: _StubDiagnosisRepo(),
      referenceRepo: _StubRef(),
      diagnosisFocus: focus,
      promptService: _StubPrompt(),
      prepareTeachingState: (_, _, _) async => throw UnimplementedError(),
      readLastSendAt: _read,
      writeLastSendAt: _write,
    );
  }

  final int? lastSendAt;
  final List<String> events = [];
  final List<String> writes = [];
  final List<String> reads = [];
  late final _FakeFocus focus;
  late final MessageFlowWindow window;
  late final host.MessageAssemblyService service;

  int? _read(String sid) {
    reads.add('$sid:${lastSendAt == null ? 'null' : 'int'}');
    return lastSendAt;
  }

  void _write(String sid, int now) {
    events.add('write');
    writes.add('$sid:$now');
  }
}

host.LoadedContextResult _loaded({
  required List<Message> history,
  TeachingSubphase? subphase,
  TeachingPhase phase = TeachingPhase.p2PracticeLoop,
  List<ActiveProblemView> activeProblems = const [],
}) => (
  history: history,
  userMessageId: 'u-1',
  currentSubphase: subphase,
  isBeginner: false,
  beginnerLevel: null,
  effectivePhase: phase,
  activeProblems: activeProblems,
  isOutlineContext: false,
  hasPriorDiagnosis: null,
);

FlowWindowSnapshot _snapshot({
  TeachingSubphase? subphase,
  TeachingPhase phase = TeachingPhase.p2PracticeLoop,
  List<ActiveProblemView> activeProblems = const [],
}) => (
  currentSubphase: subphase,
  effectivePhase: phase,
  activeProblems: activeProblems,
);

List<String> _captureSync(void Function() body) {
  final logs = <String>[];
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logs.add(message);
  };
  try {
    body();
  } finally {
    debugPrint = original;
  }
  return logs;
}

Future<List<String>> _captureAsync(Future<void> Function() body) async {
  final logs = <String>[];
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logs.add(message);
  };
  try {
    await body();
  } finally {
    debugPrint = original;
  }
  return logs;
}

void main() {
  // ── 1. 白名单常量 + 过滤纯函数 ────────────────────────────────────────
  group('kHistoryExcludedMessageTypes / excludeFromLlmHistory', () {
    test('#M01 白名单内容逐项固定（单一真源），chat 不得入内', () {
      expect(kHistoryExcludedMessageTypes, {
        'novice_chat',
        'diagnosis_result',
        'diagnosis_summary',
        'diagnosis_failed',
      });
      expect(kHistoryExcludedMessageTypes.length, 4);
      expect(kHistoryExcludedMessageTypes.contains('chat'), isFalse);
    });

    test('#M02 excludeFromLlmHistory：保序、只剔白名单、原表不动、返回新表', () {
      final raw = _mixedRaw();
      final before = raw.length;
      // 负向前提：过滤前标记串确实在原表里（否则「过滤后不在」是恒真空断言）。
      expect(
        raw.map((m) => m.content).join('\n').contains(_oldEvidenceMarker),
        isTrue,
      );
      final kept = excludeFromLlmHistory(raw);
      expect(_contents(kept), ['我改完了，再帮我看看', '你这一段的开头钩子很弱。', '老师再给点建议']);
      expect(_types(kept), ['chat', 'chat', 'teacher_suggestion']);
      expect(
        kept.map((m) => m.content).join('\n').contains(_oldEvidenceMarker),
        isFalse,
      );
      // 原表未被修改；返回值是新 List。
      expect(raw.length, before);
      expect(raw.length, 7);
      expect(identical(kept, raw), isFalse);
    });

    test(
      '#M03 宿主别名方法 excludeNoviceMessages / excludeDiagnosisCardMessages 同口径',
      () {
        final h = _Harness(bypass: false);
        final raw = _mixedRaw();
        final expected = _contents(excludeFromLlmHistory(raw));
        expect(_contents(h.service.excludeNoviceMessages(raw)), expected);
        expect(
          _contents(h.service.excludeDiagnosisCardMessages(raw)),
          expected,
        );
        expect(h.writes, isEmpty);
        expect(h.reads, isEmpty);
      },
    );
  });

  // ── 2. shapeHistoryForLlm ─────────────────────────────────────────────
  group('shapeHistoryForLlm', () {
    test('#M04 有剔除：返回值 + 分组计数日志逐字一致', () {
      final raw = _mixedRaw();
      var kept = <Message>[];
      final logs = _captureSync(() {
        kept = shapeHistoryForLlm(raw);
      });
      expect(_contents(kept), ['我改完了，再帮我看看', '你这一段的开头钩子很弱。', '老师再给点建议']);
      const expectedLog =
          '[ChatService] 步骤2: 历史消息 3 条'
          '（已剔除 novice_chat 1 条 + diagnosis_result 1 条 + '
          'diagnosis_summary 1 条 + diagnosis_failed 1 条）';
      expect(logs, [expectedLog]);
    });

    test('#M05 无剔除：日志为（无剔除）且保留原表全部', () {
      final raw = [_msg('user', 'u1', ts: 1), _msg('assistant', 'a1', ts: 2)];
      var kept = <Message>[];
      final logs = _captureSync(() {
        kept = shapeHistoryForLlm(raw);
      });
      expect(_contents(kept), ['u1', 'a1']);
      expect(logs, ['[ChatService] 步骤2: 历史消息 2 条（无剔除）']);
    });

    test('#M06 同类型多条：分组计数按类型首次出现顺序累加', () {
      final raw = [
        _msg('user', 'a', ts: 1),
        _msg('system', 'r1', type: 'diagnosis_result', ts: 2),
        _msg('system', 'r2', type: 'diagnosis_result', ts: 3),
        _msg('user', 'n1', type: 'novice_chat', ts: 4),
        _msg('user', 'n2', type: 'novice_chat', ts: 5),
        _msg('user', 'n3', type: 'novice_chat', ts: 6),
      ];
      var kept = <Message>[];
      final logs = _captureSync(() {
        kept = shapeHistoryForLlm(raw);
      });
      expect(_contents(kept), ['a']);
      const expectedLog =
          '[ChatService] 步骤2: 历史消息 1 条'
          '（已剔除 diagnosis_result 2 条 + novice_chat 3 条）';
      expect(logs, [expectedLog]);
    });

    test('#M07 原表不动，返回新表', () {
      final raw = _mixedRaw();
      final kept = shapeHistoryForLlm(raw);
      expect(raw.length, 7);
      expect(identical(kept, raw), isFalse);
      expect(raw[2].content, _diagnosisCardJson());
    });
  });

  // ── 3. collectPriorUserTextsFrom / 宿主转发 ─────────────────────────
  group('collectPriorUserTextsFrom / collectPriorUserTexts', () {
    test('#M08 五组输入：跳过末条 user（本轮）后反序回填为时间正序', () {
      expect(collectPriorUserTextsFrom(const []), isEmpty);
      expect(collectPriorUserTextsFrom([_msg('user', '本轮', ts: 5)]), isEmpty);
      expect(
        collectPriorUserTextsFrom([
          _msg('user', 'u1', ts: 1),
          _msg('assistant', 'a1', ts: 2),
          _msg('user', 'u2', ts: 3),
          _msg('system', 's1', ts: 4),
          _msg('user', '本轮', ts: 5),
        ]),
        ['u1', 'u2'],
      );
      expect(
        collectPriorUserTextsFrom([
          _msg('user', 'u1', ts: 1),
          _msg('user', 'u2', ts: 2),
          _msg('assistant', 'a2', ts: 3),
        ]),
        ['u1'],
      );
      expect(
        collectPriorUserTextsFrom([
          _msg('assistant', 'a1', ts: 1),
          _msg('system', 's1', ts: 2),
        ]),
        isEmpty,
      );
    });

    test('#M09 宿主 collectPriorUserTexts 与 collectPriorUserTextsFrom 逐项相同', () {
      final h = _Harness(bypass: false);
      final histories = <List<Message>>[
        const [],
        [_msg('user', '本轮', ts: 5)],
        [
          _msg('user', 'u1', ts: 1),
          _msg('assistant', 'a1', ts: 2),
          _msg('user', 'u2', ts: 3),
          _msg('user', '本轮', ts: 5),
        ],
        [
          _msg('user', 'u1', ts: 1),
          _msg('user', 'u2', ts: 2),
          _msg('assistant', 'a2', ts: 3),
        ],
      ];
      for (final history in histories) {
        expect(
          h.service.collectPriorUserTexts(_loaded(history: history)),
          collectPriorUserTextsFrom(history),
        );
      }
    });
  });

  // ── 4. MessageFlowWindow.observeBridgeEntry ──────────────────────────
  group('MessageFlowWindow.observeBridgeEntry', () {
    test('#M10 practice：恰 1 行逐字日志，不写发送时刻', () {
      final h = _Harness(bypass: false);
      final logs = _captureSync(() {
        h.window.observeBridgeEntry(
          's1',
          TeachingSubphase.practice,
          TeachingPhase.p2PracticeLoop,
          _problems(2),
        );
      });
      const expectedLog =
          '[Bridge] 训练阶段进入 | sessionId=s1 | phase=P2_PRACTICE_LOOP '
          '| subphase=practice | activeProblems=2';
      expect(logs, [expectedLog]);
      expect(h.writes, isEmpty);
      expect(h.focus.calls, 0);
    });

    test('#M11 非 practice（diagnosis / feedback / null）：零日志', () {
      for (final subphase in <TeachingSubphase?>[
        TeachingSubphase.diagnosis,
        TeachingSubphase.feedback,
        null,
      ]) {
        final h = _Harness(bypass: false);
        final logs = _captureSync(() {
          h.window.observeBridgeEntry(
            's1',
            subphase,
            TeachingPhase.p2PracticeLoop,
            _problems(2),
          );
        });
        expect(logs, isEmpty, reason: 'subphase=$subphase 不应打日志');
        expect(h.writes, isEmpty);
      }
    });

    test('#M12 practice + 0 活跃 + 另一 phase 值：日志逐字', () {
      final h = _Harness(bypass: false);
      final logs = _captureSync(() {
        h.window.observeBridgeEntry(
          'sess-9',
          TeachingSubphase.practice,
          TeachingPhase.p4Review,
          _problems(0),
        );
      });
      const expectedLog =
          '[Bridge] 训练阶段进入 | sessionId=sess-9 | phase=P4_REVIEW '
          '| subphase=practice | activeProblems=0';
      expect(logs, [expectedLog]);
    });
  });

  // ── 5. MessageFlowWindow.resolveFlowWindow 真值表 ────────────────────
  // 行 = (id, lastSendAtSec, lastEditorEditAtSec, bypass, content,
  //       期望 flowBypassed, 期望 rapidFire)。nowAtSec 固定 1000。
  const rows = <(String, int?, int?, bool, String, bool, bool)>[
    ('R01', null, null, false, '我写了一段风景描写', false, false),
    ('R02', 990, null, false, '我写了一段风景描写', false, true),
    ('R03', 940, null, false, '我写了一段风景描写', false, false),
    ('R04', 941, null, false, '我写了一段风景描写', false, true),
    ('R05', null, 900, false, '我写了一段风景描写', false, true),
    ('R06', null, 880, false, '我写了一段风景描写', false, false),
    ('R07', null, 881, false, '我写了一段风景描写', false, true),
    ('R08', 990, null, false, '我不会写，怎么办', false, false),
    ('R09', null, 900, false, '怎么开头', false, false),
    ('R10', 990, 900, false, '卡住了', false, false),
    ('R11', 990, 900, false, '没思路', false, false),
    ('R12', 990, 900, true, '我写了一段风景描写', true, false),
    ('R13', null, null, true, '我写了一段风景描写', true, false),
    ('R14', null, null, false, '', false, false),
  ];

  group('MessageFlowWindow.resolveFlowWindow · 真值表', () {
    test('#M13 14 行逐行：返回两字段 + 焦点实参 + 读次数 + 不写', () async {
      for (final (id, lastSend, editor, bypass, content, expBypass, expRapid)
          in rows) {
        final h = _Harness(bypass: bypass, lastSend: lastSend);
        final r = await h.window.resolveFlowWindow(
          's1',
          _problems(3),
          editor,
          1000,
          content,
        );
        expect(r.flowBypassed, expBypass, reason: '$id flowBypassed');
        expect(r.rapidFire, expRapid, reason: '$id rapidFire');
        expect(h.focus.calls, 1, reason: '$id shouldBypassFlowWindow 恰调 1 次');
        expect(h.focus.lastArgs, 's1/3', reason: '$id 焦点实参');
        expect(h.reads, [
          's1:${lastSend == null ? 'null' : 'int'}',
        ], reason: '$id 读上次发送时刻恰 1 次');
        expect(h.writes, isEmpty, reason: '$id 判定本身不写发送时刻');
      }
    });
  });

  // ── 6. MessageFlowWindow.observeAndResolveFlow ───────────────────────
  group('MessageFlowWindow.observeAndResolveFlow', () {
    test('#M14a case A：practice + 心流窗口命中 → 先焦点后写时刻', () async {
      final h = _Harness(bypass: false, lastSend: 990);
      late ({bool flowBypassed, bool rapidFire}) r;
      final logs = await _captureAsync(() async {
        r = await h.window.observeAndResolveFlow(
          sessionId: 's1',
          content: '我写了一段风景描写',
          options: SendMessageOptions(
            phase: TeachingPhase.p2PracticeLoop,
            attitude: AttitudeLevel.yuesheng,
            lastEditorEditAtSec: 900,
          ),
          loaded: _snapshot(
            subphase: TeachingSubphase.practice,
            phase: TeachingPhase.p2PracticeLoop,
            activeProblems: _problems(2),
          ),
          nowAtSec: 1000,
        );
      });
      expect(r.flowBypassed, isFalse);
      expect(r.rapidFire, isTrue);
      expect(h.events, ['focus', 'write']);
      expect(h.writes, ['s1:1000']);
      expect(h.reads, ['s1:int']);
      const expectedLog =
          '[Bridge] 训练阶段进入 | sessionId=s1 | phase=P2_PRACTICE_LOOP '
          '| subphase=practice | activeProblems=2';
      expect(logs, [expectedLog]);
    });

    test('#M14b case B：非 practice + bypass 升级阀 → 日志空、时刻照写', () async {
      final h = _Harness(bypass: true, lastSend: 999);
      late ({bool flowBypassed, bool rapidFire}) r;
      final logs = await _captureAsync(() async {
        r = await h.window.observeAndResolveFlow(
          sessionId: 's-2',
          content: '我不会写',
          options: SendMessageOptions(
            phase: TeachingPhase.p3Training,
            attitude: AttitudeLevel.gentle,
          ),
          loaded: _snapshot(
            subphase: TeachingSubphase.feedback,
            phase: TeachingPhase.p3Training,
            activeProblems: _problems(0),
          ),
          nowAtSec: 2000,
        );
      });
      expect(r.flowBypassed, isTrue);
      expect(r.rapidFire, isFalse);
      expect(h.events, ['focus', 'write']);
      expect(h.writes, ['s-2:2000']);
      expect(h.reads, ['s-2:int']);
      expect(h.focus.lastArgs, 's-2/0');
      expect(logs, isEmpty);
    });
  });

  // ── 7. 宿主薄委派与 export 入口 ──────────────────────────────────────
  group('宿主 message_assembly_service · 薄委派与 export 入口', () {
    test('#M15 宿主 E 簇委派与 MessageFlowWindow 直接调用逐行同读数', () async {
      for (final (id, lastSend, editor, bypass, content, expBypass, expRapid)
          in rows) {
        final direct = _Harness(bypass: bypass, lastSend: lastSend);
        final delegated = _Harness(bypass: bypass, lastSend: lastSend);
        final a = await direct.window.resolveFlowWindow(
          's1',
          _problems(3),
          editor,
          1000,
          content,
        );
        final b = await delegated.service.resolveFlowWindow(
          's1',
          _problems(3),
          editor,
          1000,
          content,
        );
        expect(b.flowBypassed, a.flowBypassed, reason: id);
        expect(b.rapidFire, a.rapidFire, reason: id);
        expect(b.flowBypassed, expBypass, reason: id);
        expect(b.rapidFire, expRapid, reason: id);
        expect(delegated.writes, direct.writes, reason: '$id writes');
        expect(delegated.reads, direct.reads, reason: '$id reads');
      }
      // observeBridgeEntry 委派
      final a = _Harness(bypass: false);
      final b = _Harness(bypass: false);
      final logsA = _captureSync(() {
        a.window.observeBridgeEntry(
          's1',
          TeachingSubphase.practice,
          TeachingPhase.p2PracticeLoop,
          _problems(2),
        );
      });
      final logsB = _captureSync(() {
        b.service.observeBridgeEntry(
          's1',
          TeachingSubphase.practice,
          TeachingPhase.p2PracticeLoop,
          _problems(2),
        );
      });
      expect(logsB, logsA);
      // observeAndResolveFlow 委派
      final c = _Harness(bypass: false, lastSend: 990);
      final d = _Harness(bypass: false, lastSend: 990);
      final loaded = _loaded(
        history: const [],
        subphase: TeachingSubphase.practice,
        activeProblems: _problems(2),
      );
      final options = SendMessageOptions(
        phase: TeachingPhase.p2PracticeLoop,
        attitude: AttitudeLevel.yuesheng,
        lastEditorEditAtSec: 900,
      );
      final rc = await c.service.observeAndResolveFlow(
        sessionId: 's1',
        content: '我写了一段风景描写',
        options: options,
        loaded: loaded,
        nowAtSec: 1000,
      );
      final rd = await d.window.observeAndResolveFlow(
        sessionId: 's1',
        content: '我写了一段风景描写',
        options: options,
        loaded: _snapshot(
          subphase: loaded.currentSubphase,
          phase: loaded.effectivePhase,
          activeProblems: loaded.activeProblems,
        ),
        nowAtSec: 1000,
      );
      expect(rc.flowBypassed, rd.flowBypassed);
      expect(rc.rapidFire, rd.rapidFire);
      expect(c.writes, d.writes);
      expect(c.events, d.events);
    });

    test(
      '#M16 宿主 export：kHistoryExcludedMessageTypes / excludeFromLlmHistory 可由宿主库取得',
      () {
        // 经 host. 前缀编译通过即证明宿主库 export 了这两个符号。
        expect(
          host.kHistoryExcludedMessageTypes,
          equals(kHistoryExcludedMessageTypes),
        );
        final raw = _mixedRaw();
        expect(_contents(host.excludeFromLlmHistory(raw)), [
          '我改完了，再帮我看看',
          '你这一段的开头钩子很弱。',
          '老师再给点建议',
        ]);
      },
    );
  });
}
