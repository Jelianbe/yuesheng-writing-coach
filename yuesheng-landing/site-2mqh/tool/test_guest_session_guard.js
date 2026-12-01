// test_guest_session_guard.js — 未登录态不得凭空造会话（2026-12-01 · R-027 报批 · 舰长「批」）
//
// ═══════════════════════════════════════════════════════════════════════
// 【为什么要有这套测试】
// ═══════════════════════════════════════════════════════════════════════
// 舰长 2026-12-01 12:30 报障：「疑似跳转到 sso 登录的时候会出现一个请求 id 的临时会话」。
// 侦察结论（E1）：diagnose.html 的 boot() 在 `if (!l.length)` 分支里**无条件**
// 调用 newConversation(true) ⇒ 未登录用户每次打开诊断页都凭空得到一条标题
// 「新对话」的空会话，id 形如 `m3k8f2a1x9`（时间戳36进制+5位随机），
// 正是舰长看到的那串「请求 id」。登录成功后 onSignedIn() 也不清理它。
//
// 【本测试的性质：源码文本断言】
// 它证明「条件写对了」，**不证明**「运行时确实没建会话」。
// 行为层验收（清 localStorage → 未登录打开 → 查 localStorage 无 convos 键）
// 属 E3 未跑，须真机。⇒ 本文件全绿**不得**被引用成「缺陷已修」，
// 只能报「静态面已改」。这条边界写在这里，防止下游误读。
//
// 【设计纪律：每条正向断言都配一条负向变异】
// 只断言「代码里有 gate 判断」是弱的 —— 那个判断可能被写在永远不执行的分支里。
// ⇒ 对 G1/G2 各配一条变异：把 gate 条件删掉后原断言**必须变红**。
// 若变异后仍绿，说明断言恒真、没有守东西（假绿）。

'use strict';

const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const HTML_PATH = path.join(ROOT, 'diagnose.html');
const SRC = fs.readFileSync(HTML_PATH, 'utf8');

let pass = 0, fail = 0;
const failures = [];
function rec(name, ok, detail) {
  if (ok) { pass++; console.log('PASS  ' + name + (detail !== undefined ? '   [' + detail + ']' : '')); }
  else { fail++; failures.push(name + (detail !== undefined ? ' [' + detail + ']' : '')); console.log('FAIL  ' + name + (detail !== undefined ? '   [' + detail + ']' : '')); }
}

// ═══════════════════════════════════════════════════════════════════════
// 工具：从源码里抽一段「以某标志开头、到某个稳定边界结束」的文本
// ═══════════════════════════════════════════════════════════════════════
// ★ 为什么不用「数行数」定位：行号会随改动漂移，写死行号 = 判据很快失效。
//   这里一律用**语义锚点**（函数名 / 唯一注释 / 唯一语句）切段。
function sliceBetween(src, startMarker, endMarker, label) {
  const i = src.indexOf(startMarker);
  if (i < 0) return null;
  const j = src.indexOf(endMarker, i + startMarker.length);
  if (j < 0) return null;
  return src.slice(i, j);
}

// ★ 2026-12-01 首跑踩到的坑（自拦截，如实登记）：G1b 初版直接对含注释的原文做
//   indexOf，结果命中了**注释里**的 "原实现无条件 newConversation(true)"
//   （那句是解释缺陷的历史文本），于是报出「newConversation 出现在 gate 之前」。
//   那是**假红**：产品的真实调用其实在 gate 之内，错的是断言。
//   ⇒ 凡「某标识出现的位置」类断言，必须先剥注释再定位，否则注释会伪装成代码。
//   本文件注释风格统一为整行 // 开头，故整行剥离即可（不处理字符串内 // ——
//   本文件内无此形态，且真出现时下面的正向断言会先红，不会静默）。
function stripLineComments(s) {
  return s.split('\n').filter(function (line) { return !/^\s*\/\//.test(line); }).join('\n');
}

console.log('=== 未登录态会话守卫 · 正向断言 ===');

// ── G1：boot 里的 newConversation 必须被 gate === 'ready' 包裹 ──────────
// 锚点：从「var l = listConvos();」到 selfreport（boot 内该段唯一）
const bootBlockRaw = sliceBetween(SRC, 'var l = listConvos();\n    var act = getActiveId();', 'selfreport({ where: \'boot\'');
const bootBlock = bootBlockRaw ? stripLineComments(bootBlockRaw) : null;
rec('G1a 能定位 boot 的会话初始化段', bootBlock !== null, bootBlock ? bootBlock.length : 'null');

if (bootBlock) {
  // 正例：该段必须出现 gate === 'ready' 守卫
  const hasGate = /if\s*\(\s*gate\s*===\s*'ready'\s*\)/.test(bootBlock);
  rec("G1 boot 会话初始化有 gate === 'ready' 守卫", hasGate);

  // 关键：newConversation 必须**在** gate 判断之内，不能是独立无条件调用
  const newConvoIdx = bootBlock.indexOf('newConversation(true)');
  const gateIdx = bootBlock.indexOf("gate === 'ready'");
  rec('G1b newConversation 出现在 gate 判断之后（不在判断之前无条件跑）',
    newConvoIdx > 0 && gateIdx > 0 && newConvoIdx > gateIdx,
    'gate@' + gateIdx + ' newConvo@' + newConvoIdx);

  // 未登录分支必须走 showGuestHint（不落盘），而不是 greet（落盘）
  const elseIdx = bootBlock.indexOf('} else {', gateIdx > 0 ? gateIdx : 0);
  const guestIdx = bootBlock.indexOf('showGuestHint()');
  rec('G1c 未登录分支调 showGuestHint 而非 greet', guestIdx > 0 && guestIdx > (gateIdx < 0 ? 0 : gateIdx),
    'guest@' + guestIdx);
}

// ── G2：session_opened 埋点必须被「已登录且已有会话」包裹 ───────────────
// 锚点：从埋点注释到文件末尾的 next 语句
const beaconBlock = sliceBetween(SRC, "sendEvent('session_opened'", 'if (SELFTEST) setTimeout(runSelfTest');
// 取埋点前 400 字符做条件判断（条件写在调用之前）
const beaconIdx = SRC.indexOf("sendEvent('session_opened'");
const beaconBefore = beaconIdx > 0 ? SRC.slice(Math.max(0, beaconIdx - 600), beaconIdx) : '';
rec('G2a 能定位 session_opened 埋点', beaconIdx > 0, 'idx=' + beaconIdx);

if (beaconIdx > 0) {
  // 正例：调用前必须紧邻 gate === 'ready' && curId 的条件
  const hasCond = /if\s*\(\s*gate\s*===\s*'ready'\s*&&\s*curId\s*\)/.test(beaconBefore);
  rec("G2 session_opened 被 gate === 'ready' && curId 包裹", hasCond);

  // 负例守卫：不得存在「无条件」的 sendEvent('session_opened') —— 即裸调用后面紧跟分号
  // 且前面 600 字符内没有任何 if 包裹。用正则找裸调用形态。
  const bareCall = /^\s{4}sendEvent\('session_opened',\s*\{\}\);/m.test(SRC);
  rec('G2b 不存在顶格的裸 session_opened 调用（防回退成无条件）', !bareCall);
}

// ── G3：CSS 必须有 #newConvo / #convoList 的 ready 守卫 ─────────────────
const hasCssGuard = /html:not\(\[data-gate="ready"\]\)\s*#convoList/.test(SRC) &&
                     /html:not\(\[data-gate="ready"\]\)\s*#newConvo/.test(SRC);
rec('G3 CSS 含 html:not([data-gate="ready"]) #convoList/#newConvo 隐藏规则', hasCssGuard);

// ── G4：**不得**整块隐藏 #sidebar（防误删下载 / 回首页入口）─────────────
// 判据：不存在 html:not([data-gate="ready"]) #sidebar 或 .sidebar 形式的整块隐藏
const hidesWholeSidebar = /html:not\(\[data-gate="ready"\]\)\s*#sidebar\b(?!\s*\])/.test(SRC) ||
                          /html\[data-gate="needlogin"\]\s+#sidebar\s*\{\s*display\s*:\s*none/.test(SRC);
rec('G4 未整块隐藏 #sidebar（保住下载与回首页入口）', !hidesWholeSidebar);

// #sidebar 内仍保留 .brand 与 .side-dl（正向确认没被连带删掉）
rec('G4b #sidebar 仍含 .brand 回首页入口', /<aside id="sidebar">[\s\S]{0,400}\.brand|class="brand"/.test(SRC));
rec('G4c #sidebar 仍含 .side-dl 下载入口', /class="side-dl"/.test(SRC));

// ── G5：newConvo.onclick 入口必须有 gate 守卫 ──────────────────────────
const onclickBlock = sliceBetween(SRC, "document.getElementById('newConvo').onclick", '};');
rec('G5a 能定位 newConvo.onclick', onclickBlock !== null);

if (onclickBlock) {
  const hasGuard = /if\s*\(\s*gate\s*!==\s*'ready'\s*\)\s*return/.test(onclickBlock);
  rec("G5 newConvo.onclick 入口含 if (gate !== 'ready') return", hasGuard);
}

// ── G6：showGuestHint 必须存在且**不落盘** ──────────────────────────────
const guestFn = sliceBetween(SRC, 'function showGuestHint()', '\n  }');
rec('G6a showGuestHint() 存在', guestFn !== null);

if (guestFn) {
  const writesState = /saveConvoState|newConversation\s*\(|localStorage\.setItem|curId\s*=/.test(guestFn);
  rec('G6 showGuestHint 内不写 localStorage / 不调 newConversation / 不赋 curId', !writesState,
    writesState ? '发现落盘调用' : 'clean');
  // 但它必须真的渲染了气泡（否则「不落盘」是靠什么都不做实现的）
  const renders = /addBubble\s*\(/.test(guestFn);
  rec('G6b showGuestHint 确实渲染气泡（不是空函数）', renders);
}

console.log('');
console.log('=== 负向变异：断言真的有牙齿 ===');

// ═══════════════════════════════════════════════════════════════════════
// 负向变异（M1）：把 boot 里的 gate 判断删掉 ⇒ G1 必须变红
// ═══════════════════════════════════════════════════════════════════════
// 手法：对源码做**纯文本变异**（不动磁盘文件），再把变异体交给同一套断言函数。
// ★ 为什么必须做：如果删掉 gate 判断后 G1 仍绿，说明 G1 断的是别的东西，
//   实际没守住这个缺陷 —— 那是假绿，比没有测试更危险。
function checkG1(srcVariant) {
  const blk = sliceBetween(srcVariant, 'var l = listConvos();\n    var act = getActiveId();', 'selfreport({ where: \'boot\'');
  if (!blk) return false;
  // 同样先剥注释：变异体里注释还在，不剥会把注释里的 gate 字样算成真守卫（假绿）
  return /if\s*\(\s*gate\s*===\s*'ready'\s*\)/.test(stripLineComments(blk));
}

const m1 = SRC.replace(/if\s*\(\s*gate\s*===\s*'ready'\s*\)\s*\{\s*\n\s*newConversation\(true\);/, '{ newConversation(true);');
const m1Changed = m1 !== SRC;
rec('M1 变异体确实改动了源码（否则下面的红是假的）', m1Changed);
rec("M1 删掉 gate === 'ready' 后 G1 变红", m1Changed && checkG1(m1) === false);

// ═══════════════════════════════════════════════════════════════════════
// 负向变异（M2）：把 session_opened 改回无条件 ⇒ G2 必须变红
// ═══════════════════════════════════════════════════════════════════════
function checkG2(srcVariant) {
  const idx = srcVariant.indexOf("sendEvent('session_opened'");
  if (idx < 0) return false;
  const before = srcVariant.slice(Math.max(0, idx - 600), idx);
  return /if\s*\(\s*gate\s*===\s*'ready'\s*&&\s*curId\s*\)/.test(before);
}

// 变异：把条件块拆掉，恢复成裸调用
const m2 = SRC.replace(/if\s*\(\s*gate\s*===\s*'ready'\s*&&\s*curId\s*\)\s*\{\s*\n\s*sendEvent\('session_opened',\s*\{\}\);\s*\n\s*\}/,
  "sendEvent('session_opened', {});");
const m2Changed = m2 !== SRC;
rec('M2 变异体确实改动了源码', m2Changed);
rec('M2 改回无条件后 G2 变红', m2Changed && checkG2(m2) === false);

// ═══════════════════════════════════════════════════════════════════════
// 负向变异（M3）：把 CSS 守卫删掉 ⇒ G3 必须变红
// ═══════════════════════════════════════════════════════════════════════
function checkG3(srcVariant) {
  return /html:not\(\[data-gate="ready"\]\)\s*#convoList/.test(srcVariant) &&
         /html:not\(\[data-gate="ready"\]\)\s*#newConvo/.test(srcVariant);
}
const m3 = SRC.replace(/html:not\(\[data-gate="ready"\]\)\s*#convoList,\s*\n\s*html:not\(\[data-gate="ready"\]\)\s*#newConvo\s*\{\s*display:\s*none;\s*\}/, '');
const m3Changed = m3 !== SRC;
rec('M3 变异体确实改动了源码', m3Changed);
rec('M3 删掉 CSS 守卫后 G3 变红', m3Changed && checkG3(m3) === false);

// ═══════════════════════════════════════════════════════════════════════
// 负向变异（M4）：把 onclick 守卫删掉 ⇒ G5 必须变红
// ═══════════════════════════════════════════════════════════════════════
function checkG5(srcVariant) {
  const blk = sliceBetween(srcVariant, "document.getElementById('newConvo').onclick", '};');
  if (!blk) return false;
  return /if\s*\(\s*gate\s*!==\s*'ready'\s*\)\s*return/.test(blk);
}
const m4 = SRC.replace(/if\s*\(\s*gate\s*!==\s*'ready'\s*\)\s*return;\s*\n\s*newConversation\(false\);/, 'newConversation(false);');
const m4Changed = m4 !== SRC;
rec('M4 变异体确实改动了源码', m4Changed);
rec('M4 删掉 onclick 守卫后 G5 变红', m4Changed && checkG5(m4) === false);

console.log('');
console.log('=== 第二条路径：旧版迁移必须先删后建，未登录不得执行 ===');

// ── G7：legacy 迁移块必须被 gate === 'ready' 包裹 ──────────────────────
// ★ 为什么单独测：这是**侦察时漏掉、施工时才发现**的第二条造会话路径。
//   它比第一条更危险 —— 块内是「先 removeItem(LEGACY_KEY) 再建会话」，
//   只拦 newConversation 而放过这里，未登录用户的老数据会被删掉却无处安放
//   ⇒ 数据丢失，比多一条空会话严重得多。
const legacyIdx = SRC.indexOf("if (legacy && gate === 'ready')");
rec("G7 legacy 迁移块被 gate === 'ready' 包裹", legacyIdx > 0, 'idx=' + legacyIdx);

if (legacyIdx > 0) {
  // ★ 这里又踩到同一个坑（与 G1b 同型，第二次）：直接对原文 indexOf('removeItem(LEGACY_KEY)')
  //   会先命中 :1748 的**注释**「下面的 removeItem(LEGACY_KEY) 在创建之前执行」，
  //   于是报出「removeItem 在 gate 之前」——那是假红，代码实际在 gate 之内。
  //   ⇒ 统一改成：先在**剥注释后的全文**上定位，再比较顺序。
  //   （第一次踩在 G1b，第二次踩在这里 ⇒ 已记入台账：凡「标识位置」类断言必须剥注释。）
  const codeOnly = stripLineComments(SRC);
  const removeInCode = codeOnly.indexOf('removeItem(LEGACY_KEY)');
  const gateInCode = codeOnly.indexOf("if (legacy && gate === 'ready')");
  rec('G7b removeItem(LEGACY_KEY) 在 gate 判断之内（未登录不会丢老数据）',
    removeInCode > 0 && gateInCode > 0 && removeInCode > gateInCode,
    'remove@' + removeInCode + ' gate@' + gateInCode);
}

// 负向变异 M5：去掉 legacy 的 gate 条件 ⇒ G7 必须变红
function checkG7(srcVariant) { return srcVariant.indexOf("if (legacy && gate === 'ready')") > 0; }
const m5 = SRC.replace("if (legacy && gate === 'ready')", 'if (legacy)');
const m5Changed = m5 !== SRC;
rec('M5 变异体确实改动了源码', m5Changed);
rec('M5 去掉 legacy 的 gate 后 G7 变红', m5Changed && checkG7(m5) === false);

console.log('');
console.log('=== PASS ' + pass + ' / FAIL ' + fail + ' ===');
if (fail > 0) {
  console.log('失败项：');
  failures.forEach(function (f) { console.log('  - ' + f); });
  process.exit(1);
}