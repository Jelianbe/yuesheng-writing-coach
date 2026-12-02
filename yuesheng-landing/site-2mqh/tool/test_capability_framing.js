// test_capability_framing.js — 落地页以「能力」而非「版本流水账」呈现功能（2026-12-01）
//
// ═══════════════════════════════════════════════════════════════════════
// 【为什么要有这套测试】
// ═══════════════════════════════════════════════════════════════════════
// 舰长 2026-12-01：「把版本更新内容转化成『我们有什么功能』。更新内容已经很多了，
// 再多就丢失简洁性，反而直接写出来会更好。」
//
// 现象：index.html 的功能区曾用 `v0.4.0 新` / `v0.4.1 新` / `v0.5.3 新` 作小标题。
// 问题不是「写得不好」，是**视角错了**：版本号是内部节奏，访客只关心「它能帮我做什么」。
// 每发一版就往上堆一块，页面迟早变成 changelog —— 那正是舰长说的「丢失简洁性」。
//
// 【本测试守什么】
// 1. 功能区的 sec-kicker 必须是**能力名**，不是版本号（C1）
// 2. 不再出现「vX.Y.Z 新」这种发布流水账标记（C2）
// 3. 但**保留**产品版本信息本身 —— 下载区必须让用户知道下的是什么版本（C3）
//    ★ 这条是防「矫枉过正」：C1/C2 不该把用户真正需要的信息一起删掉。
// 4. SEO 关键词不丢：三个能力块的标题关键词必须仍在（C4）
//
// 【边界】
// 这是**源码文本断言**。它证明「文案改对了」，不证明「访客读起来更清楚」——
// 后者要真人阅读测试，本文件不自宣。
// ⇒ 全绿只能报「文案已按能力面改写」，不得报「转化率提升」。

'use strict';

const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const HTML_PATH = path.join(ROOT, 'index.html');
const SRC = fs.readFileSync(HTML_PATH, 'utf8');

let pass = 0, fail = 0;
const failures = [];
function rec(name, ok, detail) {
  if (ok) { pass++; console.log('PASS  ' + name + (detail !== undefined ? '   [' + detail + ']' : '')); }
  else { fail++; failures.push(name + (detail !== undefined ? ' [' + detail + ']' : '')); console.log('FAIL  ' + name + (detail !== undefined ? '   [' + detail + ']' : '')); }
}

// ★ 剥 HTML 注释：注释里会保留历史说明（例如「原来是 v0.4.0 新」），
//   不剥会把注释当成页面内容 —— 与本批 diagnose.html 的 G1b/G7b 同一个坑，
//   那边踩了两次，这里预先防住。
function stripHtmlComments(s) { return s.replace(/<!--[\s\S]*?-->/g, ''); }

const VISIBLE = stripHtmlComments(SRC);

// 取出所有 sec-kicker 的文本
function kickers(src) {
  const out = [];
  const re = /<div class="sec-kicker">([\s\S]*?)<\/div>/g;
  let m;
  while ((m = re.exec(src)) !== null) out.push(m[1].trim());
  return out;
}

console.log('=== 能力面呈现 · 正向断言 ===');

// ── C1：三个能力块的 kicker 必须是能力名 ───────────────────────────────
const ks = kickers(VISIBLE);
rec('C1a 能取到 sec-kicker', ks.length > 0, ks.length + ' 个');

const EXPECTED = ['教练人格', '资料库', '诊断精度'];
EXPECTED.forEach(function (k) {
  rec('C1 kicker 含能力名「' + k + '」', ks.indexOf(k) >= 0, ks.join(' / '));
});

// ── C2：不得出现「vX.Y.Z 新」这种发布流水账标记 ─────────────────────────
// 判据形态：一个 sec-kicker 里同时出现版本号与「新」字
const versionKickers = ks.filter(function (k) { return /v?\d+\.\d+(\.\d+)?/.test(k) && /新/.test(k); });
rec('C2 无「版本号 + 新」型 kicker', versionKickers.length === 0,
  versionKickers.length ? versionKickers.join(' / ') : 'none');

// 更宽的守卫：整页可见文本里不得出现「vX.Y.Z 新」连写
const releaseTagPattern = /v\d+\.\d+(\.\d+)?\s*新/g;
const releaseTags = VISIBLE.match(releaseTagPattern) || [];
rec('C2b 全页无「vX.Y.Z 新」连写', releaseTags.length === 0,
  releaseTags.length ? releaseTags.join(' / ') : 'none');

// ── C3：版本号本身不能一起删掉（防矫枉过正）──────────────────────────
// 下载按钮与 APK 文件名必须仍带真实版本号，否则用户不知道下的是什么
// ★ 2026-12-02 订正：原正则为 `v\d+.\d+(\.\d+)?-arm64`，**不接受构建号段**。
//   而自 0.6.1-b4020 起包名带构建号（如 `yuesheng-v0.6.2-b4021-arm64.apk`）
//   ⇒ 换到 0.6.2 后 C3 恒红、M2 联带红。那是**判据过窄**，不是页面丢了版本号。
//   现统一放行可选 `-bNNNN` 段，并让 C3 / M2 共用同一常量（防两处漂移）。
// ★ 只存**源字符串**，用到时按需加 /g：
//   `test()` 用无标志版；`replace()` / `match()` 必须用 /g 版，否则只命中第一处
//   （M2 首跑 residual=1 就是这个坑：replace 用了无 /g 的正则，两处链接只换掉一处）。
const APK_NAME_SRC = 'downloads\\/yuesheng-v\\d+\\.\\d+(?:\\.\\d+)?(?:-b\\d+)?-arm64\\.apk';
const hasApkVersion = new RegExp(APK_NAME_SRC).test(VISIBLE);
rec('C3 APK 链接仍带真实版本号（用户要知道下的是哪版）', hasApkVersion);

const dlBtnText = /下载\s*v\d+\.\d+(\.\d+)?\s*APK/.test(VISIBLE);
rec('C3b 下载按钮文字仍显示版本号', dlBtnText);

// ── C4：SEO 关键词不丢 ─────────────────────────────────────────────────
// 三块 h2 的核心关键词必须仍在（这是静态页面的可检索内容）
const KEYWORDS = ['教练', '资料库', '症候'];
KEYWORDS.forEach(function (w) {
  rec('C4 关键词「' + w + '」仍在页面中', VISIBLE.indexOf(w) >= 0);
});

// ── C5：hero 徽章不得是「版本号 + 日期」型发布说明 ─────────────────────
const badgeMatch = VISIBLE.match(/<div class="hero-badge">([\s\S]*?)<\/div>/);
rec('C5a 能定位 hero-badge', badgeMatch !== null);
if (badgeMatch) {
  const badge = badgeMatch[1];
  const isReleaseNote = /v\d+\.\d+/.test(badge) && /\d{4}-\d{2}-\d{2}/.test(badge);
  rec('C5 hero 徽章不是「版本号 + 日期」型发布说明', !isReleaseNote, badge.slice(0, 40));
}

// ── C6：下载区 version-tag 不得含日期 ─────────────────────────────────
const tagMatch = VISIBLE.match(/<div class="version-tag">([\s\S]*?)<\/div>/);
rec('C6a 能定位 version-tag', tagMatch !== null);
if (tagMatch) {
  const hasDate = /\d{4}-\d{2}-\d{2}/.test(tagMatch[1]);
  rec('C6 version-tag 不含发布日期', !hasDate, tagMatch[1].replace(/<[^>]*>/g, '').slice(0, 40));
}

console.log('');
console.log('=== 负向变异：断言真的有牙齿 ===');

// ═══════════════════════════════════════════════════════════════════════
// M1：把某个 kicker 改回版本号形态 ⇒ C2 必须变红
// ═══════════════════════════════════════════════════════════════════════
function checkC2(srcVariant) {
  const v = stripHtmlComments(srcVariant);
  const vs = kickers(v).filter(function (k) { return /v?\d+\.\d+(\.\d+)?/.test(k) && /新/.test(k); });
  return vs.length === 0;
}
const m1 = SRC.replace('<div class="sec-kicker">教练人格</div>', '<div class="sec-kicker">v0.4.0 新</div>');
const m1Changed = m1 !== SRC;
rec('M1 变异体确实改动了源码', m1Changed);
rec('M1 换回版本号后 C2 变红', m1Changed && checkC2(m1) === false);

// ═══════════════════════════════════════════════════════════════════════
// M2：把 APK 版本号删掉 ⇒ C3 必须变红（防「为去版本号而误删必要信息」）
// ═══════════════════════════════════════════════════════════════════════
function checkC3(srcVariant) {
  return new RegExp(APK_NAME_SRC).test(stripHtmlComments(srcVariant));
}
// ★ 首跑 M2 假绿（自拦截，如实登记）：初版用 String.replace(正则, ...) 只替换**第一处**，
//   而 APK 路径在 index.html 里有**两处**（:467 静态 href + :665 JS 动态拼接）。
//   结果变异体里还残留一处带版本号的链接 ⇒ C3 仍绿 ⇒ M2 报「变红失败」。
//   那不是断言没牙，是**变异体本身没造干净**。⇒ 必须用全局替换 /g。
//   （这与本批另一文件里「注释伪装成代码」是同一个教训的两面：
//     变异自证时，先确认变异真的生效到**所有**出现点。）
const m2 = SRC.replace(new RegExp(APK_NAME_SRC, 'g'), 'yuesheng-arm64.apk');
const m2Changed = m2 !== SRC;
const m2Residual = (m2.match(new RegExp(APK_NAME_SRC, 'g')) || []).length;
rec('M2 变异体确实改动了源码且无残留', m2Changed && m2Residual === 0,
  'changed=' + m2Changed + ' residual=' + m2Residual);
rec('M2 删掉 APK 版本号后 C3 变红', m2Changed && checkC3(m2) === false);

// ═══════════════════════════════════════════════════════════════════════
// M3：把关键词全换成空话 ⇒ C4 必须变红
// ═══════════════════════════════════════════════════════════════════════
function checkC4(srcVariant) {
  const v = stripHtmlComments(srcVariant);
  return ['教练', '资料库', '症候'].every(function (w) { return v.indexOf(w) >= 0; });
}
const m3 = SRC.replace(/资料库/g, '内容区').replace(/症候/g, '问题');
const m3Changed = m3 !== SRC;
rec('M3 变异体确实改动了源码', m3Changed);
rec('M3 换掉关键词后 C4 变红', m3Changed && checkC4(m3) === false);

console.log('');
console.log('=== PASS ' + pass + ' / FAIL ' + fail + ' ===');
if (fail > 0) {
  console.log('失败项：');
  failures.forEach(function (f) { console.log('  - ' + f); });
  process.exit(1);
}