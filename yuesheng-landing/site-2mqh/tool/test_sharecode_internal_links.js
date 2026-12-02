// 站内链接 sharecode 完整性验证（负向变异版）· 2026-12-02 新建
//
// 为什么要有这个判据：
//   本站网关按 ?sharecode= 门禁放行。首次访问时网关会种下 __wb_rsc Cookie（30 天），
//   浏览器带着它才能免码访问站内页面。于是出现一类"以前能开、现在打不开"的故障：
//   Cookie 过期 / 换浏览器 / 隐私模式 / 从微信内置浏览器跳出去 ⇒ 裸站内链接直接
//   403「链接不完整」。用户看到的是"站点坏了"，实际是链接没带码。
//
//   两层防线，缺一层都会重新破：
//     ① 静态层：HTML 里每个站内 .html 链接的 href 自带 ?sharecode=（无 JS 也生效，
//        且社交平台/爬虫抓到的就是它）；
//     ② 运行层：index.html 末尾的 IIFE 用访问者 URL 里的 sharecode **覆盖**静态值
//        —— 这样 sharecode 轮换后无需再改页面。
//
// 断言形状的关键点（容易写错的地方）：
//   带锚点的链接必须是 `path?query#anchor`，**不能是 `path#anchor?query`** ——
//   后者会让 sharecode 变成 hash 的一部分，网关根本读不到 ⇒ 照样 403。
//   所以 B 组专门用带锚点的链接做变异，只测无锚点的会漏掉这个坑。
//
// 负向变异：把运行层的 .html 分支去掉，C 组必须变红。

const fs = require('fs');
const path = require('path');
const vm = require('vm');

const ROOT = path.join(__dirname, '..');
const PAGES = ['index.html', 'diagnose.html'];

let pass = 0, fail = 0;
const rows = [];
function rec(n, ok, d) {
  if (ok) pass++; else fail++;
  rows.push(`${ok ? 'PASS' : 'FAIL'}  ${n}${d !== undefined ? '   [' + String(d).slice(0, 100) + ']' : ''}`);
}

// ══ 自证探针（PRACTICES A3c ③）═══════════════════════════════════════
// 「校验器 rc=0」不等于「我写的东西被看见了」。先证明解析器在这个文件上
// **能取到东西**，再看取到的东西对不对。否则一个空数组会让 every() 恒真。
(function () {
  const src = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const anchors = src.match(/<a\b[^>]*\bhref\s*=\s*"[^"]*"/g) || [];
  rec('P0 自证探针：能在 index.html 里抽到 <a href>',
    anchors.length > 10, anchors.length + ' 条');
  const withHtml = anchors.filter(function (a) { return /\.html/.test(a); });
  rec('P0b 自证探针：其中存在站内 .html 链接',
    withHtml.length >= 3, withHtml.length + ' 条');
})();

// ── A. 静态层：两个页面里每个站内 .html 链接都必须带 sharecode ─────────
// 只认"站内相对链接"：排除 http(s)://、//、#、mailto:、data:。
function internalHrefs(html) {
  const out = [];
  const re = /<a\b[^>]*?\bhref\s*=\s*"([^"]*)"/g;
  let m;
  while ((m = re.exec(html)) !== null) {
    const h = m[1];
    if (!h) continue;
    if (/^[a-zA-Z][a-zA-Z0-9+.\-]*:/.test(h)) continue;  // 绝对 URL / mailto / data
    if (h.indexOf('//') === 0) continue;
    if (h.charAt(0) === '#') continue;
    const pathPart = h.split('#')[0].split('?')[0];
    if (!/\.html$/.test(pathPart)) continue;
    out.push(h);
  }
  return out;
}

PAGES.forEach(function (pg) {
  const html = fs.readFileSync(path.join(ROOT, pg), 'utf8');
  // ★ 只分析「真标记」：先剥 HTML 注释、再剥 <script>/<style> 整块。
  //   2026-12-02 首跑在这里踩到：脚本注释里写了一句示例 `<a href="diagnose.html">`
  //   （就是为了解释本机制），被抽成"缺失 sharecode 的链接" ⇒ A2 假红。
  //   反过来更危险：注释里若写了一条**带码**链接，就会把真缺码的链接盖住 ⇒ 假绿。
  //   所以剥除是必须的，不是为了让测试变绿。
  const visible = html
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '')
    .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, '');
  const links = internalHrefs(visible);

  rec('A1 ' + pg + ' 存在站内 .html 链接（非空才谈得上合规）',
    links.length > 0, links.length + ' 条');

  const unkeyed = links.filter(function (h) { return !/[?&]sharecode=/.test(h); });
  rec('A2 ' + pg + ' 全部站内链接带 sharecode',
    unkeyed.length === 0,
    unkeyed.length ? '缺失: ' + JSON.stringify(unkeyed.slice(0, 3)) : links.length + '/' + links.length);

  // ★ A2 的自证：把其中一条真链接的 sharecode 抠掉，A2 必须变红。
  //   否则「unkeyed.length === 0」在"抽取器抽不到任何东西"时也是绿的。
  (function () {
    if (links.length === 0) { rec('A2s ' + pg + ' 自证：抽取器可见（无链接，跳过）', false); return; }
    const victim = links[0];
    const broken = visible.replace(victim, victim.split('?')[0]);
    const b = internalHrefs(broken).filter(function (h) { return !/[?&]sharecode=/.test(h); });
    rec('A2s ' + pg + ' 自证：抠掉一条码会被抓出（A2 有鉴别力）',
      b.length >= 1, JSON.stringify(b.slice(0, 2)));
  })();

  // 参数位置：sharecode 必须在 '#' 之前。`x.html#a?sharecode=` 是无效形态。
  const misplaced = links.filter(function (h) {
    const hi = h.indexOf('#');
    if (hi === -1) return false;
    return h.indexOf('sharecode=') > hi;
  });
  rec('A3 ' + pg + ' sharecode 在 # 之前（否则网关读不到）',
    misplaced.length === 0, JSON.stringify(misplaced.slice(0, 3)));

  // 必须是查询参数边界，不能是 `xsharecode=` 这种拼进别的参数名的形态
  const badBoundary = links.filter(function (h) { return /[^?&]sharecode=/.test(h); });
  rec('A4 ' + pg + ' sharecode 有正确的 ?/& 边界',
    badBoundary.length === 0, JSON.stringify(badBoundary.slice(0, 3)));
});

// ── A5. 盲区补测：写在 JS 字符串里、运行时 innerHTML 注入的链接 ─────────
// 上面剥 <script> 是为了排除注释噪音，但代价是**看不见运行时注入的链接**。
// diagnose.html 的 #hint 文案就是 `maint / needlogin / ready` 三个 JS 字符串，
// 每条里都嵌着 <a href="./index.html?sharecode=...#privacy">。
// 这些链接用户同样会点、同样受网关门禁约束 ⇒ 必须单独守，否则"剥除"会变成盲区。
// ★ 判定口径：剥注释后，script 块里出现 `<a ... href="...html...">` 形态就必须带码。
// 剥注释是必须的（否则解释性示例会造出假红），但剥完仍然要能抽到真链接 ——
// 这一条由 A5s 自证，防止"剥太狠 ⇒ 一条都抽不到 ⇒ 恒绿"。
(function () {
  let totalInjected = 0;
  PAGES.forEach(function (pg) {
    const html = fs.readFileSync(path.join(ROOT, pg), 'utf8');
    const scripts = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)]
      .map(function (m) { return m[1]; }).join('\n')
      // ★ 剥掉 JS 块注释：注释里的示例链接不是活链接。
      //   2026-12-02 首跑假红即此：本文件 index.html 的透传脚本注释里写着
      //   `站内 <a href="diagnose.html">` 用于解释机制，被当成"缺码链接"。
      //   只剥 /* */、不剥 // ：行注释里含 `https://`，按 `//` 切会误伤真链接。
      //   代价是行注释里的示例会被误判 ⇒ 约定：示例一律写在 /* */ 里。
      .replace(/\/\*[\s\S]*?\*\//g, '');
    // 只找"像真链接"的：带 .html 且带 href= （排除注释里的散文示例）
    const hits = [...scripts.matchAll(/href\\?=\\?["']([^"'\\]*\.html[^"'\\]*)/g)]
      .map(function (m) { return m[1]; });
    totalInjected += hits.length;
    const bad = hits.filter(function (h) { return !/[?&]sharecode=/.test(h); });
    rec('A5 ' + pg + ' JS 字符串里注入的 .html 链接也带 sharecode',
      bad.length === 0, hits.length + ' 条' + (bad.length ? ' 缺失:' + JSON.stringify(bad.slice(0, 3)) : ''));
  });
  // 自证：这一组必须真的抽到东西，否则 every/长度判定是空的
  rec('A5s 自证：确实存在运行时注入的站内链接（否则本组空转）',
    totalInjected > 0, totalInjected + ' 条');
})();
const htmlIdx = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
const inline = [...htmlIdx.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/g)]
  .map(function (m) { return m[1]; });
// 锚点与文案解耦：找"含 dl-btn 且含 querySelectorAll"的那块（§4-557 教训）
const relay = inline.find(function (s) {
  return /getElementById\(\s*'dl-btn'\s*\)/.test(s);
}) || '';

rec('B0 能定位透传脚本块', relay.length > 0, relay.length + ' chars');

// 极简 DOM 桩：只实现这段脚本用到的 API
function runRelay(script, search, anchors) {
  const attrs = anchors.map(function (h) { return { href: h }; });
  const nodes = attrs.map(function (a) {
    return {
      getAttribute: function (k) { return k === 'href' ? a.href : null; },
      setAttribute: function (k, v) { if (k === 'href') a.href = v; },
      get href() { return a.href; },
      set href(v) { a.href = v; },
    };
  });
  const btn = { href: 'downloads/yuesheng-v0.6.2-b4021-arm64.apk?sharecode=STATIC' };
  const sandbox = {
    console, URL, URLSearchParams,
    location: { search: search },
    document: {
      querySelectorAll: function (sel) { return sel === 'a[href]' ? nodes : []; },
      getElementById: function (id) { return id === 'dl-btn' ? btn : null; },
    },
  };
  sandbox.window = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(script, sandbox);
  return { links: attrs.map(function (a) { return a.href; }), btn: btn.href };
}

(function () {
  // B1 带锚点 + 无锚点 + 外链 + 纯锚点 混合；访问者带了另一个 sharecode
  const anchors = [
    'diagnose.html?sharecode=STATIC',              // 站内·无锚点
    './index.html?sharecode=STATIC#download',      // 站内·带锚点
    './index.html?sharecode=STATIC#privacy',       // 站内·带锚点
    'https://github.com/x/y/issues',               // 外链·不动
    '#download',                                   // 页内锚点·不动
    'downloads/a.apk?sharecode=STATIC',            // 非 .html·不动
  ];
  const r = runRelay(relay, '?sharecode=VISITOR', anchors);

  rec('B1 站内无锚点链接被换成访问者的码',
    r.links[0] === 'diagnose.html?sharecode=VISITOR', r.links[0]);
  rec('B2 带锚点链接：query 在 # 之前（关键坑）',
    r.links[1] === './index.html?sharecode=VISITOR#download', r.links[1]);
  rec('B3 第二个带锚点链接同样正确',
    r.links[2] === './index.html?sharecode=VISITOR#privacy', r.links[2]);
  rec('B4 外链一字未动', r.links[3] === 'https://github.com/x/y/issues', r.links[3]);
  rec('B5 页内纯锚点未动', r.links[4] === '#download', r.links[4]);
  rec('B6 非 .html 的下载直链未被本分支改写',
    r.links[5] === 'downloads/a.apk?sharecode=STATIC', r.links[5]);
  rec('B7 下载按钮改用访问者的码',
    r.btn === 'downloads/yuesheng-v0.6.2-b4021-arm64.apk?sharecode=VISITOR', r.btn);

  // B8 访问者 URL 无码 ⇒ 保留静态兜底，且不得把链接改成裸链
  const r2 = runRelay(relay, '', anchors);
  rec('B8 访问者无码 ⇒ 保留静态兜底（不制造裸链）',
    r2.links[0] === 'diagnose.html?sharecode=STATIC', r2.links[0]);

  // B9 访问者的码含特殊字符 ⇒ 必须被 encodeURIComponent 处理
  const r3 = runRelay(relay, '?sharecode=a%26b', anchors);
  rec('B9 特殊字符码被编码，不会截断查询串',
    r3.links[0] === 'diagnose.html?sharecode=a%26b', r3.links[0]);
})();

// ── C. 负向变异：证明 B 组不是恒真 ───────────────────────────────────
(function () {
  // C1 把 .html 分支的判定改成永不匹配 —— 等价于"只透传下载按钮"的旧版
  const m1 = relay.replace(/if\s*\(\s*!\/\\\.html\$\/\.test\(path\)\s*\)\s*continue\s*;/, 'continue;');
  rec('C1 变异体①确实改动了源码（去掉 .html 过滤）', m1 !== relay);
  const r1 = runRelay(m1, '?sharecode=VISITOR',
    ['diagnose.html?sharecode=STATIC', './index.html?sharecode=STATIC#download']);
  rec('C2 变异体①下站内链接不再被改写 ⇒ B1 能变红',
    r1.links[0] === 'diagnose.html?sharecode=STATIC', r1.links[0]);

  // C3 把锚点处理写错：query 塞到 hash 之后（B2/B3 守的就是这个）
  const m2 = relay.replace(
    /a\.setAttribute\(\s*'href'\s*,\s*path \+ q \+ hash\s*\)/,
    "a.setAttribute('href', path + hash + q)");
  rec('C3 变异体②确实改动了源码（锚点顺序写反）', m2 !== relay);
  const r2 = runRelay(m2, '?sharecode=VISITOR',
    ['diagnose.html?sharecode=STATIC', './index.html?sharecode=STATIC#download']);
  rec('C4 变异体②下 B2 会变红（证明 B2 有牙齿）',
    r2.links[1] === './index.html#download?sharecode=VISITOR', r2.links[1]);
})();

console.log(rows.join('\n'));
console.log(`\n=== PASS ${pass} / FAIL ${fail} ===`);
process.exit(fail === 0 ? 0 : 1);