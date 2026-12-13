// test_engine_phase_normalize.js — AC4「同一 P3_TRAINING 两端阶段结论」归一判据
//
// 【为什么必须有这个测试】
//   协议侧（App `TeachingPhase`）落长枚举 P0_ENGAGE…P4_REVIEW，web FSM 只认短码。
//   diagnose.html 原先只 `replace('P2_PRACTICE_LOOP','P2')` ⇒ 模型报 P3_TRAINING 时
//   归一结果为 null ⇒ **静默丢弃**：不迁移、也不进拦截分支，模型报什么都是白报。
//   这类缺陷不会报错、不会崩、界面看着一切正常 —— 只有判据能拦住。
//
// 【为什么判据要同时钉「engine.js 有表」与「diagnose.html 调它」】
//   只测 engine.js：页面可以依旧走自己的旧特判 ⇒ 表写了不生效（本项目 §4-557 同型坑）。
//   只测 diagnose.html 文本：映射内容可以对，但值可以是抄错的第二份真源。
//   ⇒ 两侧都钉：单点定义在 engine.js（可执行验证），页面只出现「调用」不出现映射。
//
// 【为什么要有负向变异】
//   「五个长码都映射对」这种断言，在**归一函数退化成只认 P2** 时同样会红 —— 但只有在
//   变异体上真的跑红，才能证明断言不是恒真。G 组即为此。
//
// 运行：node site/tool/test_engine_phase_normalize.js

const fs = require('fs');
const path = require('path');
const vm = require('vm');

const SITE = path.join(__dirname, '..');
const ENGINE_PATH = path.join(SITE, 'js', 'engine.js');
const DIAG_PATH = path.join(SITE, 'diagnose.html');

const engineSrc = fs.readFileSync(ENGINE_PATH, 'utf8');
const diag = fs.readFileSync(DIAG_PATH, 'utf8');

let pass = 0, fail = 0;
function ok(name, cond, extra) {
  if (cond) { pass++; console.log('PASS  ' + name + (extra !== undefined ? '   [' + extra + ']' : '')); }
  else { fail++; console.log('FAIL  ' + name + (extra !== undefined ? '   [' + extra + ']' : '')); }
}

// ── 在最小沙箱里执行 engine.js，取回顶层函数声明 ──
function loadEngine(src) {
  const sandbox = { console };
  vm.createContext(sandbox);
  vm.runInContext(src, sandbox, { filename: ENGINE_PATH });
  return sandbox;
}
const E = loadEngine(engineSrc);

// ── A. 函数在场（缺了整组断言都无意义，必须先红在这里）──
ok('A1 engine.js 暴露 normalizePhaseSuggestion', typeof E.normalizePhaseSuggestion === 'function');
ok('A2 engine.js 暴露 applyPhaseSuggestion（对照组仍在）', typeof E.applyPhaseSuggestion === 'function');
if (typeof E.normalizePhaseSuggestion !== 'function') {
  console.log('\n=== PASS ' + pass + ' / FAIL ' + fail + ' ===');
  process.exit(1);
}
const norm = E.normalizePhaseSuggestion;

// ── B. 五个长枚举 ⇄ 短码（本卡核心）──
const PAIRS = [
  ['P0_ENGAGE', 'P0'],
  ['P1_WORLD', 'P1'],
  ['P2_PRACTICE_LOOP', 'P2'],
  ['P3_TRAINING', 'P3'],
  ['P4_REVIEW', 'P4'],
];
PAIRS.forEach(function (p, i) {
  ok('B' + (i + 1) + ' ' + p[0] + ' → ' + p[1], norm(p[0]) === p[1], String(norm(p[0])));
});

// ── C. 短码原样 + 大小写/空白容忍（模型常带空白或小写）──
ok('C1 短码 P3 原样返回', norm('P3') === 'P3');
ok('C2 小写长码 p3_training → P3', norm('p3_training') === 'P3');
ok('C3 首尾空白 " P1_WORLD " → P1', norm(' P1_WORLD ') === 'P1');

// ── D. 非法值落 null（归一后不在 PHASE_ORDER 内 = 不是合法阶段）──
ok('D1 未知码 P9 → null', norm('P9') === null, String(norm('P9')));
ok('D2 垃圾串 FOO → null', norm('FOO') === null, String(norm('FOO')));
ok('D3 空串 → null', norm('') === null, String(norm('')));
ok('D4 null → null', norm(null) === null);
ok('D5 undefined → null', norm(undefined) === null);
// 防原型链误命中：'constructor' 不得被 PHASE_ALIAS 的 hasOwnProperty 之外的查法捞到
ok('D6 原型链键 constructor → null', norm('constructor') === null, String(norm('constructor')));

// ── E. 页面侧：只调用、不留旧特判（单点真源）──
ok('E1 diagnose.html 调用 normalizePhaseSuggestion(sug)',
  /normalizePhaseSuggestion\s*\(\s*sug\s*\)/.test(diag));
ok('E2 diagnose.html 不再残留 replace(\'P2_PRACTICE_LOOP\'…) 特判',
  !/replace\(\s*['"]P2_PRACTICE_LOOP['"]/.test(diag));
ok('E3 diagnose.html 不再自建 PHASE_ORDER.includes 归一',
  !/PHASE_ORDER\.includes\(\s*sug\s*\)/.test(diag));

// ── F. 缓存版本号：engine.js 改了但页面还用旧 token ⇒ 浏览器走缓存，改动等于没发 ──
// （§4-557/§4-559 同型坑：改了没生效，外观与改错了完全相同）
const engineTag = (diag.match(/engine\.js\?v=([\w.\-]+)/) || [])[1];
ok('F1 engine.js 脚本标签带缓存版本号', !!engineTag, engineTag || '无');
ok('F2 版本号已从旧值 557j1iRP 递增（防读到缓存旧 engine）',
  !!engineTag && engineTag !== '557j1iRP', engineTag || '无');

// ── G. 负向变异：还原「只认 P2」的旧实现 ⇒ B4(P3_TRAINING) 必须变红 ──
// 手法：从源码里抹掉 P3_TRAINING 那一条映射，重新加载，断言 P3 落 null。
// 这一步证明 B4 不是恒真断言 —— 表项在，B4 才绿。
const mutated = engineSrc.replace(/\n\s*P3_TRAINING:\s*'P3',/, '\n');
ok('G0 变异体确实改动了源码（表项被移除）', mutated !== engineSrc);
const Em = loadEngine(mutated);
ok('G1 变异体下 P3_TRAINING 落 null（证明 B4 有牙齿）',
  Em.normalizePhaseSuggestion('P3_TRAINING') === null,
  String(Em.normalizePhaseSuggestion('P3_TRAINING')));
ok('G2 变异体下其余四条仍绿（证明变异是局部的，不是把整函数打坏）',
  Em.normalizePhaseSuggestion('P0_ENGAGE') === 'P0' &&
  Em.normalizePhaseSuggestion('P1_WORLD') === 'P1' &&
  Em.normalizePhaseSuggestion('P2_PRACTICE_LOOP') === 'P2' &&
  Em.normalizePhaseSuggestion('P4_REVIEW') === 'P4');

// ── H. 与 FSM 的集成语义（归一结果真的能驱动迁移）──
// P2 → P3 属正常递进：validatePhaseTransition 应放行。
const h1 = E.applyPhaseSuggestion('P2', norm('P3_TRAINING'));
ok('H1 P2 + P3_TRAINING → 迁移到 P3（changed）',
  h1.phase === 'P3' && h1.changed === true && h1.note === null,
  JSON.stringify(h1));
// 非法值归一为 null ⇒ applyPhaseSuggestion 早退，不迁移不编造（行为与改动前一致）。
const h2 = E.applyPhaseSuggestion('P2', norm('P9'));
ok('H2 P2 + 非法值 → 不迁移、无提示（与原行为一致）',
  h2.phase === 'P2' && h2.changed === false && h2.note === null,
  JSON.stringify(h2));
// 归一后的合法但跨格值仍走既有拦截分支（不新增文案，沿用 engine 现成 note）。
const h3 = E.applyPhaseSuggestion('P0', norm('P4_REVIEW'));
ok('H3 P0 + P4_REVIEW → 落拦截 note（沿用既有文案，未新增串）',
  h3.phase === 'P0' && h3.changed === false && typeof h3.note === 'string' && h3.note.indexOf('已拦截') !== -1,
  JSON.stringify(h3));

console.log('\n=== PASS ' + pass + ' / FAIL ' + fail + ' ===');
process.exit(fail ? 1 : 0);
