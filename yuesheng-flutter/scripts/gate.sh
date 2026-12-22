#!/usr/bin/env bash
# ============================================================
# 月笙写作教练 Flutter 端 — 二十二道门禁 (R-027 + 宪法 §二)
#
# ★ 统一入口：`bash scripts/gate-run.sh`（默认即本脚本）。
#   本文件仍是**判据真源**；gate-run.sh 只做选路 / 透传 / 记运行流水，**不含任何判据**。
#
# 【2026-10-05 新增·三档分组标注】——★ **只标注、不改调度逻辑**
#   分档依据 = 2026-10-05 成本审计实测的逐道耗时
#   （报告：.ai/reports/2026-10-05-门禁合并去重调研.md）
#
#   ┌ 档位 │ 道次│ 实测耗时 │ 说明
#   ├──────┼────────────┼──────────────────────────────────────
#   │ 主力 │ 2       │ 303.1s │ **占全轮 96.7%**，单道决定总时长
#   │ 次要 │ 1       │   5.9s │ 静态分析
#   │ 次要 │ 0       │   ≈4s  │ 格式校验
#   │ 轻量 │ 3       │   1.7s │ 循环依赖
#   │ 轻量 │ 5/ 7 / 9 │ 各 ≤1.2s │ R-019 / Prompt / 交互回归
#   │ 轻量 │ 4/ 6/ 8 / 10 / 11 / 12 / 13 │ 各 ≤0.3s │ 七道合计 ≈1.0s
#   └──────┴────────────┴──────────────────────────────────────
#   ⚠️ 【口径注 2026-10-14，T-20261014-05】上表 = **道 0–13 时期（14 道口径）的实测**；
#      道 14–18 于后续批次新增（flag 契约 / ADR 悬空 / hook 副本 / 台账新鲜度 /
#      prompt 体积），**无独立逐道耗时实测**，均为轻量脚本（估 ≤1s/道）。
#      本表现行总道数 = **22 道（0–21）**，与下方 echo「门禁 X/22」一致。
#      （2026-11-09 接入 L0-b 静态审计为第 20 道；2026-12-18 舰长批 R-027 将结构声明闸两守卫
#      升为门禁 20/22、21/22（check A/check B）。
#      上表耗时实测仍是 14 道时期口径，未重测）。
#   ⇒ 14 道时期：13 道（除主力）合计 ≈12.6s（4.1%），故：
#     · 「合并去重」若按「减少道数」做，**收益上限 4%** —— 不做
#     · 「加并行提速」不是可选项（实测可用内存仅 5.8 GiB/ 32 核，内存优先）
#     · 快道分层（gate-fast.sh）已存在且有效，本批实测命中 3 文件 / 11 通过
#
#   ⚠️ **分档 ≠ 可以少跑**。三档只用于「定位失败在哪一档」与「估算收尾时间」，
#      **绝不可据此跳过任何一道**（既有纪律：绝不用「减少检查项」换速度）。
#
#   ⚠️ **与 CI 的口径分叉（事实登记，非待办；2026-10-14 按 19 道口径订正，
#      2026-11-09 第 20 道接入后同步为 20 道口径；2026-12-18 第 20/21 道结构声明闸升阻断后同步为 22 道口径）**：
#      本文件 **22 道全跑**；
#      仓库根 `.github/workflows/flutter_ci.yaml` **只跑其中 6 道**
#      （0/1/2/3/4 + 6）+ CI 独有的依赖健康，
#      **门禁 5/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21 从不在 CI 出现**
#      ⇒ **「本地全绿」才是收尾；「CI 全绿」≠ 二十二道全绿**。
#      分叉理由与成本实测见该文件同处注释（头部口径已随第 22 道接入同步）。
#
# 门禁 0: 代码格式 (dart format --set-exit-if-changed lib test integration_test tool)
#         ⚠️ 2026-09-17 扩范围：原为 `lib`，**test/ 从未被格式检查**——实测 325 个
#            test 文件里 35 个格式不符，其中 27 个与本批改动无关（纯存量无人管）。
# 门禁 1: 静态分析 (dart analyze lib integration_test tool test) — 类型检查 + Lint
#         ⚠️ 2026-09-17 扩范围（两段）：原为 `dart analyze lib`，只覆盖 lib/ ⇒
#            integration_test/ · tool/ · test/ 从未被静态分析。实证代价：
#            ① integration_test/ 内一个**编译级 error**（FakeLlmClient 未跟进
#               LlmClient.extraBody）躺了整整一个月无人察觉；
#            ② test/ 内另有一个**编译级 error**（archive_export_service_test.dart
#               在 strict-casts 下 dynamic→Object 报 argument_type_not_assignable）
#               ＋ 47 warning ＋ 40 info，同样无人察觉。
#            test/ 已于本批清零（88 → 0）并纳入。
#         ⚠️ fatal 语义：`dart analyze` 默认 --fatal-warnings=on / --fatal-infos=off，
#            故 info 级风格问题不阻断（那是门禁 0 的职责）。
#            **复现门禁请用 `dart analyze`，勿用 `flutter analyze`**——
#            后者 infos 也 fatal，会得到 rc=1 的假红（2026-09-17 实测踩过）。
# 门禁 2: 单元测试 (scripts/_run_flutter_test.sh → flutter test --coverage
#            --exclude-tags live,external) — 同时产出 coverage/lcov.info
#         ⚠️ 固定参数以 scripts/_run_flutter_test.sh 为**单一真源**，此处不复述。
#            其中 --exclude-tags live,external 于 2026-09-17 补齐：此前**只有 CI**
#            有标签排除、本地门禁 2 没有 ⇒ 同一仓库两套口径。CI 注释写明该参数是
#            「双保险：即使某条 live 测试的 markTestSkipped 位置没提前到
#            LlmClient() 构造之前，也不会触发出站网络调用」。本地同样需要。
#         ⚠️ 快道（gate-fast.sh）置 RUN_FLUTTER_TEST_COVERAGE=0 关掉 --coverage：
#            窄范围测试若写了 lcov，会盖掉 coverage/lcov.info，使收尾门禁 6 假红。
# 门禁 3: 循环依赖扫描 (scripts/check_circular.py) — 宪法 §二.4 / R-020
#         **全量卡口**：2026-09-03 ADR-C70 解开全部 3 个存量环后已撤除豁免基线
#         ⚠️ 本门禁曾长期假绿（路径不可解析 + lib 缺失时 return 0 放行 +
#            裸相对导入不进图），2026-09-03 修复，详见下方门禁 3 注释
# 门禁 4: 安全/密钥扫描 (scripts/check_secrets.sh) — R-029
# 门禁 5: R-019 函数行数 (tool/check_r019.py --baseline) — 宪法 §二.3 硬上限
#         止血模式：以 tool/r019_baseline.json 为基线，存量豁免、只卡新增
# 门禁 6: 覆盖率 (scripts/check_coverage.py) — R-013 口径补全
#         T1 = 整体行覆盖率 ≥ 65%（±2% 容差，< 63% 才 FAIL）
#         T2 = 五个核心文件各自 85% 硬门槛
#         ⚠️ **必须**读取门禁 2 刚产出的 coverage/lcov.info（门禁 2 已带
#            --coverage）。覆盖率不能独立跑测试：陈旧 lcov 会假绿
#            （查的是旧代码），单文件测试产出的 lcov 会假红（T1 仅 0.83%）。
# 门禁 7: Prompt 反模式 (scripts/check_prompt_antipattern.py --diff-baseline) — R-025
# 门禁 8: 内容元数据 (scripts/check_content_metadata.py --strict) — R-025
# 门禁 9: 交互回归 (scripts/check_interaction_regression.py) — 仅 P0 阻断
# 门禁 10: 伪拆分形态 (scripts/check_split_shape.py --baseline) — R-019 §2
#          A 类纯常量知识库按文件名豁免（见 R-019:57-60）
# 门禁 11: A 类豁免准入 (scripts/check_a_class_exemption.py --baseline) — R-019:57-60
#          把 A 类豁免的**前提**变成可执行判据（内容级），堵住门禁 10 的 fail-open
#          基线 tool/a_class_exemption_baseline.json，止血模式：只卡新增
# 门禁 12: Skill 公共库链接 (scripts/check_skills_links.py) — ADR-C115
#          「单一真源 .agents/skills + 工作台 Junction」结构守卫：① Junction 目标
#          必须存在（防悬空死链）② 公共库 SKILL.md frontmatter 合法（name/description）
#          ③ 旧代 skill 必须带作废标注（防误迁入公共库被助手误加载）
# 门禁 13: extension 单块行数 (scripts/check_extension_shape.py) — ADR-0004 §2 R-2
#          给「减行数不得用 extension」补机器执行点（此前零执行点）；
#          阈值 300 与 R-019 文件级同值。
# ★ 批 4（2026-10-07）：由「基线豁免、只卡新增」**升为全量卡口**——
#   ChatServiceSend 已拆至 292 行（1193 → 292，三批递减 901 行），
#   tool/extension_shape_baseline.json 的最后一条豁免随之删除。
#   ⇒ 现在**任何** extension 块超 300 行都会阻断提交（收紧）。
set -u

# ============================================================================
# 道次清单（只读声明 · T-20261219-02 AC-3）
# ----------------------------------------------------------------------------
# 【这是什么】22 道门禁的 id / key / name / blocking / ondemand 单一真源登记表。
#   仅供 `bash scripts/gate.sh --list-checks` 渲染机器可读清单、以及 CI 差集比对
#   （scripts/check_gate_coverage.py）使用。
# 【不许做什么】本表**不改**任何 `log_result` 调用顺序 / 判据 / 阈值 / rc 语义；
#   道次真执行体仍在下方各 check_* 与 log_result 调用点。新增第 23 道时：
#   ① 先在本表登记一行；② 再在下方接判据与 log_result（R-027 面，须另批）。
# 【key 口径】key 必须与下方各 `log_result` / `record_hit` 调用点第 3 参数实值
#   逐字一致（用 `grep -n 'log_result \|record_hit ' scripts/gate.sh` 核对，不猜）。
# 【字段】id=0..21 · key=ASCII slug · name=展示名（与 log_result 首参一致）·
#   blocking=1 表示该道失败/未执行会使退出码非 0 · ondemand=1 表示按需触发，
#   未命中改动面时记「SKIP-按需」（ondemand=true，不计 degraded）。
# ============================================================================
GATE_CHECK_DEFS=(
  "0|format|格式校验 (dart format)|1|0"
  "1|analyze|静态分析 (analyze lib+integration_test+tool+test)|1|0"
  "2|test|单元测试 (flutter test)|1|0"
  "3|circular|循环依赖扫描|1|0"
  "4|secrets|安全/密钥扫描|1|0"
  "5|r019|R-019 函数行数|1|0"
  "6|coverage|覆盖率检查|1|1"
  "7|prompt_antipattern|Prompt 反模式|1|0"
  "8|content_metadata|内容元数据|1|0"
  "9|interaction|交互回归|1|0"
  "10|split_shape|伪拆分形态|1|0"
  "11|a_class_exemption|A 类豁免准入|1|0"
  "12|skills_links|Skill 公共库链接|1|1"
  "13|extension_shape|extension 单块行数|1|0"
  "14|flag_contract|flag 契约同步|1|1"
  "15|adr_dangling|ADR 悬空引用|1|1"
  "16|hook_sync|hook 副本同步|1|1"
  "17|ledger_fresh|台账新鲜度|1|1"
  "18|prompt_volume|prompt 体积红线|1|1"
  "19|l0b|L0-b 分片外依赖静态审计|1|1"
  "20|struct_consumption|结构声明闸·判据-消费（check A）|1|0"
  "21|struct_irreversible|结构声明闸·不可逆声明（check B）|1|0"
)

# JSON 字符串转义（反斜杠 + 双引号；name 实测只含中文/空格/括号/加号/斜杠/·）。
_list_checks_json_escape() {
  local _s="$1"
  _s=${_s//\\/\\\\}
  _s=${_s//\"/\\\"}
  printf '%s' "$_s"
}

# 渲染清单为 JSON 数组到 stdout；不触碰任何判据、不写盘。
list_checks() {
  local _def _id _key _name _blocking _ond _first=1
  printf '['
  for _def in "${GATE_CHECK_DEFS[@]}"; do
    IFS='|' read -r _id _key _name _blocking _ond <<< "$_def"
    [ "$_first" = "1" ] && _first=0 || printf ','
    printf '{"id":%s,"key":"%s","name":"%s","blocking":%s,"ondemand":%s}' \
      "$_id" \
      "$(_list_checks_json_escape "$_key")" \
      "$(_list_checks_json_escape "$_name")" \
      "$([ "$_blocking" = "1" ] && printf true || printf false)" \
      "$([ "$_ond" = "1" ] && printf true || printf false)"
  done
  printf ']\n'
}

# 只读清单分支：在真正执行任何门之前 exit 0（不得触发 format/analyze/test）。
case "${1:-}" in
  --list-checks | -l) list_checks; exit 0 ;;
esac

# ★ Python 子进程输出编码：Windows 中文 locale 下 python 的 stdout 是 GBK，打「✓」即崩 ⇒ 该道假红。
#   同 gate-fast.sh（2026-09-21 实证：pre-commit 快道 5 道 FAIL，而收尾门禁经带 UTF-8 的桥跑 12/12）。
#   已有显式设定则不覆盖。
export PYTHONIOENCODING="${PYTHONIOENCODING:-utf-8}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

OUT_DIR="$ROOT/outputs/gate"
mkdir -p "$OUT_DIR"
REPORT="$OUT_DIR/gate-report.md"

# 日志落盘
FORMAT_LOG="$OUT_DIR/format.txt"
TYPECHECK_LOG="$OUT_DIR/typecheck.txt"
# ⚠️ TEST_LOG **不在这里定义**：它的文件名含 `$GATE_RUN_ID`（见下方「测试日志命名与保留策略」）。
#   顺序不可反 —— 本文件 `set -u` 在生效，提前展开未定义变量会当场 abort。
CIRCULAR_LOG="$OUT_DIR/circular.txt"
SECURITY_LOG="$OUT_DIR/security.txt"
R019_LOG="$OUT_DIR/r019.txt"
COVERAGE_LOG="$OUT_DIR/coverage.txt"
PROMPT_LINT_LOG="$OUT_DIR/prompt_lint.txt"
META_LOG="$OUT_DIR/content_metadata.txt"
INTERACTION_LOG="$OUT_DIR/interaction.txt"
SPLIT_LOG="$OUT_DIR/split_shape.txt"
A_CLASS_LOG="$OUT_DIR/a_class_exemption.txt"
SKILLS_LINKS_LOG="$OUT_DIR/skills_links.txt"
EXT_SHAPE_LOG="$OUT_DIR/extension_shape.txt"
FLAG_CONTRACT_LOG="$OUT_DIR/flag_contract.txt"
ADR_DANGLING_LOG="$OUT_DIR/adr_dangling.txt"
HOOK_SYNC_LOG="$OUT_DIR/hook_sync.txt"
LEDGER_FRESH_LOG="$OUT_DIR/ledger_freshness.txt"
PROMPT_VOLUME_LOG="$OUT_DIR/prompt_volume.txt"
# 门禁 18 尾部第二步（pins 派生复现臂）的日志。T-20261204-18 · 2026-12-04 舰长「按你说的走」。
# 单独一份，不与 prompt_volume.txt 混写：两者的红要能分开指认（一个管「体积红线」，
# 一个管「快照/pins 与 lib 是否脱钩」），混写后只能看见红、看不见是谁红的。
PINS_CHECK_LOG="$OUT_DIR/pins_check.txt"
L0B_LOG="$OUT_DIR/l0b.txt"
L0B_JSON="$OUT_DIR/l0b_audit.json"
WIRING_LOG="$OUT_DIR/wiring.txt"
SURFACE_LOG="$OUT_DIR/surface_visibility.txt"
SURFACE_SELFTEST_LOG="$OUT_DIR/surface_visibility_selftest.txt"
SOURCE_EXIT_LOG="$OUT_DIR/source_exit.txt"
# 证据链判据自测的日志（WARN 级守卫，不计入二十二道）。输出的落点必须固定，
# 否则「自测跑过」与「自测没跑」在事后看只差一个没人读的 stdout。
SELFTEST_EVID_LOG="$OUT_DIR/selftest_gate_evidence.txt"

# 记忆准入守卫的日志（WARN 级守卫，不计入二十二道）。T-20261127-02。
MEMORY_ADMISSION_LOG="$OUT_DIR/memory_admission.txt"

# 锚点可核验守卫的日志（WARN 级守卫，不计入二十二道）。2026-12-04 舰长「先接闸」。
# ★ 判据在台账仓：`.ai/tools/check_anchor_verifiable.py`（跨仓引用，与 S6 同款）。
# ★ 判什么：凡报批稿/判定留痕表里写了「文件:行」锚点，该锚点必须是真的
#   （文件可定位 + 行号在界 + 给了内容指纹则必须真在该行）。
# ★ 口径①：`--baseline` 只判**新增/变更**锚点，存量按内容指纹登记豁免
#   （存量条数 = `anchor_baseline.json` 的 count，本文不复述）。
#   ★ 存量行内容一改 ⇒ 指纹变 ⇒ 豁免失效 ⇒ 报红（fail-closed）。
ANCHOR_VERIFY_LOG="$OUT_DIR/anchor_verify.txt"

# 判据体内嵌样本守卫的日志（WARN 级守卫，不计入二十二道）。2026-12-22 舰长裁定「只挂 WARN 层」。
# ★ 判据在本仓：`tool/check_criteria_no_embedded_sample.py`（不是 `.ai/tools/`，故不适用跨仓 SKIP 条件）。
# ★ 判什么：`lib/services/*.dart` 判据体里若**逐字**含某盲判样本的整句 ⇒ 该样本不得再作盲判样本
#   （判据对着样本自答 = 循环证明）。已裁定保留的 2 条走白名单（无行号签名），只卡新增。
# ★ 只报**新增**：白名单 + `--strict` 为零容忍终局模式（另跑，不在此处）。
CRITERIA_GUARD_LOG="$OUT_DIR/criteria_guard.txt"

# 层依赖方向契约 v1（ADR-0026）的日志（约定层守卫 S9，WARN 级，不计入二十二道）。2026-12-22 舰长批「可以」。
# ★ 判据在本仓：`scripts/check_layer_direction.py`；存量豁免 `tool/layer_direction_baseline.json`（首批 35 组 / 45 条）。
# ★ 判什么：`lib/` 下 import/export 跨层且目标层不在 ADR-0026 §2 允许矩阵内 ⇒ 违例；
#   只卡**基线外新增**（棘轮：新组或条数超基线 ⇒ rc=1；减少不报错）。
# ★ fail-closed：lib 缺 / 0 个 dart 文件 / 0 条 import 行 / 基线缺失或坏 / 未登记新层 ⇒ rc=2
#   （当 WARN 喊出来，不当 SKIP）。
LAYER_DIR_LOG="$OUT_DIR/layer_direction.txt"

# 结构声明闸（T-20261215-03；2026-12-18 R-027 升阻断为门禁 20/22、21/22）的日志。
# check A 判据-消费闸 · check B 不可逆声明闸，两道共用一份基线 structure_declarations_baseline.json。
STRUCT_CONSUMPTION_LOG="$OUT_DIR/structure_criterion_consumption.txt"
STRUCT_IRREVERSIBLE_LOG="$OUT_DIR/structure_irreversible_fields.txt"

# P4b 证据文件：由 scripts/_run_flutter_test.sh 在决定 COV_FLAG 之后写入（T-20261025-04）。
# 放在 OUT_DIR（已被 .gitignore 忽略）⇒ 不污染 git status。
# ⚠️ 起跑时**立刻删掉**上一轮留下的那一份，本轮的证据只能由本轮的 wrapper 产生。
#    不删的后果：wrapper 因为版本旧/中途 abort 而没写时，门禁会读到**上一轮的值**
#    ⇒ 把「不知道」显示成「--coverage」= 拿旧事实给新结论作证 —— 这正是本卡要治的病。
#    ⇒ 删了之后，「缺失」才是本轮的缺失，UNKNOWN 才有意义。
#    副作用（有意接受）：门禁 0/1 这两行记录的 cov_flag 会是 UNKNOWN，
#    因为那时 wrapper 确实还没跑。「本轮此刻开了覆盖率吗」的诚实答案是「还不知道」，
#    比填一个上一轮的 `--coverage` 更接近事实。
COV_FLAG_FILE="$OUT_DIR/cov_flag.txt"
rm -f "$COV_FLAG_FILE"

# 判据库（门禁 2 的 P1/P2/P3、门禁 6 的 P4a/P4b 共用同一份定义）。
# **只 source 一次**：两处各 source 一遍，早晚会出现「一处 source 了、另一处没 source」
# 而某一侧判据静默变成 command not found 的分叉。库内无副作用（不打印、不写盘）。
EV_LIB_OK=0
if . "$ROOT/scripts/lib_gate_evidence.sh" 2>/dev/null; then
  EV_LIB_OK=1
fi

# ★ 2026-12-09 舰长批「门禁单源」：11 道静态共用检查 + 7 道按需检查的实现体
#   唯一真源在 scripts/lib/gate_checks.sh；本文件只保留 log_result 名单与顺序。
#   库不可读 = 判据实现体消失（fail-closed）：下面各 check 会因命令未定义而
#   当场报错，不静默放行。
. "$ROOT/scripts/lib/gate_checks.sh" || echo "  [FAIL] 门禁判据库 scripts/lib/gate_checks.sh 不可读"

# 按需触发：起跑时收集一次改动文件集合（八道谓词共用同一份集合）。
gate_load_changed

pass=0
fail=0
degraded=0   # 因环境缺失而**未真正执行**的门禁数（fail-closed：计入退出码）

# ---------- 命中率流水（2026-10-20 新增 · 汇总见 scripts/gate_hits_report.py）----------
#
# 【要解决的问题】22 道门禁里，**没有任何一处记录「它上次真的失败是什么时候」**。
#   于是「这道门重要」全靠记忆与感觉，而「这道门从没拦住过任何东西」这个事实
#   **完全不可见** —— 零命中与一直很稳，在现有输出里长得一模一样。
#   ⇒ 每道结果追加一行 JSONL，让「命中率」变成可查事实，而不是印象。
#
# 【落点与边界 · 必须如实知道】outputs/gate/hits.jsonl
#   · `yuesheng-flutter/.gitignore` 有 `outputs/` 规则 ⇒ 本文件**不在版本控制内**：
#     **本机累积、换机清零**。故任何报告都必须打印数据区间，不得当成全量历史。
#   · gate-fast.sh **写入同一份文件**（用 profile 字段区分），否则快道与收尾道的
#     命中率会分裂成两套互不可见的账。
#
# 【记录什么 / 不记录什么】
#   · 记：ts / run / profile / seq / name / result / dur_s / head / cov_flag
#     `dur_s` = 与**上一次 log_result** 的间隔 ⇒ 免去在 19 处门禁体内各插一次计时，
#     且天然就是「本道耗时」（首道除外，它含 python 探测等前置开销，报告中会标注）。
#     `cov_flag` = 本轮 wrapper **实际生效**的 COV_FLAG（见下方 P4b）。
#   · 本文件**不记** dirty：hits.jsonl 是**每道一行**，22 道各跑一次 `git status`
#     （本机实测 111 ms）合计约 2 s，而同一轮内这 19 个值**完全相同** ⇒ 重复 19 份，
#     零信息增量。这是「不值得在每道门禁上各测一次」，**不是**「脏度不值得记」。
#     ⚠️ 2026-10-25 修正（T-20261025-04 P5）：原注释只论证了**布尔**脏度「几乎恒为 1、
#     信息量近零」，并据此不记。但 P5 要的是**计数**（本轮有几个文件在飞）：
#     0 / 3 / 27 能区分「干净树上的失败」与「改到一半的树上的失败」，后者不可复现。
#     ⇒ 计数落在 `gate-run.sh` 的 **runs.jsonl（每轮一行）**，字段名 `dirty_count`。
#     **不许缩写成 `dirty`** —— 改名等于把「计数」偷偷降回「布尔」，这条修正就白做了。
#     `head` 仍用 `git rev-parse`（74 ms）保留，它能回答「这条 FAIL 对应哪个提交」。
#   · `seq` 从 1 起、按调用序递增；**不是**门禁编号（编号在 echo 里，不在这里重复）。
#
# 【失败策略】记录装置**永不影响门禁结论**：写失败一律 `|| true`。
#   记录坏了不该让门禁变红（那是假红），更不该让它变绿。
HITS_LOG="$OUT_DIR/hits.jsonl"
# ★ T-20261220-01 判据退化①：run id 优先取**入口（gate-run.sh）下发的值**。
#   为什么：run id 是「这一轮」的身份，runs.jsonl 的 failed_gates 反推要用它过滤
#   hits 行。若 gate.sh 自己再造一个，入口那边就不知道本轮的真实 run id，
#   只能退回按字节窗口猜（= 并发串台的根因）。直跑 gate.sh 时该变量为空 ⇒ 行为不变。
GATE_RUN_ID="${GATE_RUN_ID:-$(date '+%Y%m%d-%H%M%S')-$$}"
# profile 默认 full；经 gate-run.sh 调用时由 GATE_PROFILE_OVERRIDE 透传（quick / fast），
# 使 hits.jsonl 与 runs.jsonl **同一套标签**，否则两份流水的 profile 对不上、无法互相校验。
GATE_PROFILE="full"
[ -n "${GATE_PROFILE_OVERRIDE:-}" ] && GATE_PROFILE="$GATE_PROFILE_OVERRIDE"
GATE_SEQ=0
GATE_T_LAST=$(date +%s)
# P4a 的比对基准：**本轮起跑时刻**（秒级 epoch）。
# 直接复用 GATE_T_LAST 的初值，不再多起一次 `date`（本机 fork 约 75-90 ms）。
# 与 RUN_ID（`YYYYmmdd-HHMMSS`）同源同一秒或早一秒；P4a 用 `>=` 比较，
# 同秒相等不会假红（§4-295④）。GATE_T_LAST 后续会被 record_hit 改写，
# 所以这里必须**拷一份**，不能直接引用它。
GATE_RUN_START_TS="$GATE_T_LAST"
GATE_HEAD="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"

# ---------- 测试日志命名与保留策略（甲方案 · T-20261027-04 §7）----------
# 【为什么名字里必须带 run id】固定名 `test.txt` 全仓唯一 ⇒ 两轮必争同一文件：后一轮的
#   截断会把前一轮日志抹掉，出现「截断型混写」（前轮汇总行已写、后轮未写汇总行即被截断）
#   ⇒ 新老一致假绿。乙方案（bf8b7176）只把截断搬进锁内，名字仍唯一 ⇒ 下一轮仍会合法覆盖。
#   带 run id 才是根因消灭：两轮永不写同一文件。
# 【为什么定义放在这里】本文件 `set -u` 在生效，`$GATE_RUN_ID` 在上一段才算出来；
#   提前展开 = 引用未定义变量 = 当场 abort。
TEST_LOG="$OUT_DIR/test-$GATE_RUN_ID.txt"

# 【保留策略】按轮累积会无限增长（单份实测 ≈14 MB）⇒ 磁盘终态只留 PRUNE_KEEP 份（**含本轮**）。
#   ★ 为什么清掉的是 KEEP-1 份历史：本段**早于本轮文件创建**（文件由门禁 2 的 wrapper
#     在拿到锁之后才建），所以 `ls` 此刻只看得到历史文件。若按 KEEP 清历史，
#     磁盘终态会是 KEEP+1（7 份历史清到 5 份 + 本轮新建 1 份 = 6 份）
#     ⇒ 甲-3 判据「只剩 5 份（含本轮）」必红。
#     ⇒ 语义定死：`PRUNE_KEEP` = **磁盘终态份数（含本轮）**，启动时只保留 `PRUNE_KEEP-1` 份历史。
#   · 通配**只匹配 `test-2*-*.txt`**：同目录下有历史样本 `test_run_full.txt`（14.4 MB，
#     手工留档、不可再生）与 `test_v46.json` 等，写成 `test*` 会把它们一起删掉。
#   · 排除本轮自身：此刻文件还没创建，理论上不会命中；显式比对是防 GATE_RUN_ID 撞名。
#   · 本轮 abort（rc=75，另一轮持锁）时不会创建文件 ⇒ 磁盘终态是 `PRUNE_KEEP-1` 份，属预期。
#   · 失败不得让门禁失败（这是顺手维护，不是判据）⇒ 打一行 [WARN]，不空吞。
PRUNE_KEEP=5                                  # 磁盘终态份数（含本轮）
PRUNE_KEEP_HIST=$((PRUNE_KEEP - 1))           # 启动时保留的历史份数
PRUNE_OLD_LOGS="$(ls -1t "$OUT_DIR"/test-2*-*.txt 2>/dev/null | tail -n +$((PRUNE_KEEP_HIST + 1)) || true)"
while IFS= read -r _old_log; do
  [ -n "$_old_log" ] || continue
  [ "$_old_log" = "$TEST_LOG" ] && continue
  rm -f -- "$_old_log" || echo "  [WARN] 旧测试日志清理失败（不影响门禁结论）: $_old_log"
done <<< "$PRUNE_OLD_LOGS"

record_hit() {
  local name="$1"; local ok="$2"
  # G0 失败现场留存（报批稿 §1.4）：key = 该道 ASCII slug，调用点就地声明；
  # ondemand=1 仅用于按需跳过（不计 degraded），真跑过的门（含环境缺失 SKIP）为 0。
  local key="${3:-}"; local ondemand="${4:-0}"
  local now; now=$(date +%s)
  local dur=$((now - GATE_T_LAST)); GATE_T_LAST=$now
  local result
  case "$ok" in
    0)    result="PASS" ;;
    SKIP) result="SKIP" ;;
    *)    result="FAIL" ;;
  esac
  GATE_SEQ=$((GATE_SEQ + 1))
  # 门禁名实测只含中文/空格/括号/加号/斜杠，均无需转义；仅防御双引号与反斜杠。
  local esc=${name//\\/\\\\}; esc=${esc//\"/\\\"}
  local key_json="null"
  if [ -n "$key" ]; then
    local key_esc=${key//\\/\\\\}; key_esc=${key_esc//\"/\\\"}
    key_json="\"$key_esc\""
  fi
  local ond_json="false"
  [ "$ondemand" = "1" ] && ond_json="true"
  # P4b：记录**本轮 wrapper 实际生效的 COV_FLAG**，不是 gate.sh 导出的环境变量。
  #   取值来源 = wrapper 写的 cov_flag.txt（`_ev_p4b_read` 用内建 read，零 fork；
  #   本函数每轮要跑 20 次，用 `$(…)` 会白送 20 个进程）。
  #   文件缺失 ⇒ `UNKNOWN`（**不是**空串、**不许**省略字段）：
  #     空串 = wrapper 跑了且明确没开覆盖率；UNKNOWN = 不知道跑没跑 / 哪版 wrapper。
  #     把这两态压成同一态，就又造了一个不可证伪的 PASS（P4b 要求 3）。
  #   ⚠️ 判据库读不到时不能直接调 `_ev_p4b_read`：`set -u` 下 `EV_P4B_VALUE` 未定义
  #     会**让 record_hit 当场退出**，进而把 log_result 的计数也带停（门禁自己先崩）。
  #      库不可用本来就会在门禁 2/6 报 FAIL，这里只需要别把记录装置变成新的故障点。
  local cov="UNKNOWN"
  if [ "$EV_LIB_OK" = "1" ]; then
    _ev_p4b_read "$COV_FLAG_FILE"
    cov="$EV_P4B_VALUE"
  fi
  cov="${cov//\\/\\\\}"; cov=${cov//\"/\\\"}
  printf '{"ts":"%s","run":"%s","profile":"%s","seq":%d,"name":"%s","result":"%s","dur_s":%d,"head":"%s","cov_flag":"%s","key":%s,"ondemand":%s}\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$GATE_RUN_ID" "$GATE_PROFILE" "$GATE_SEQ" \
    "$esc" "$result" "$dur" "$GATE_HEAD" "$cov" "$key_json" "$ond_json" >> "$HITS_LOG" 2>/dev/null || true
}

emit() { printf '%s\n' "$1"; }
# 记录一道门禁的结果。
#   ok=0    → PASS
#   ok=SKIP → SKIP（未真正执行）；不是 PASS，计入 degraded，使退出码非 0
#   其他    → FAIL
log_result() {
  local name="$1"; local ok="$2"
  local key="${3:-}"; local ondemand="${4:-0}"
  if [ "$ok" = "0" ]; then
    emit "[PASS] $name"
    pass=$((pass + 1))
  elif [ "$ok" = "SKIP" ]; then
    emit "[SKIP] $name（未真正执行 → 计入 DEGRADED，退出码非 0）"
    degraded=$((degraded + 1))
  else
    emit "[FAIL] $name"
    fail=$((fail + 1))
  fi
  record_hit "$name" "$ok" "$key" "$ondemand"
}

echo "=================================================="
echo "月笙 Flutter 二十二道门禁 @ $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================="

# ---------- 公共：定位 python（实现体在 lib/gate_checks.sh 单源）----------
gate_detect_python

# ---------- 门禁 0: 格式（宪法 §二.2）----------
echo "--> 门禁 0/22: 格式校验 (增量：仅本轮改动 .dart；GATE_FULL_FORMAT=1 全量四目录)"
check_format
log_result "格式校验 (dart format)" "$RC_FORMAT" "format" 0

# ---------- 门禁 1: 静态分析 ----------
echo "--> 门禁 1/22: 静态分析 (dart analyze lib integration_test tool test)"
check_analyze
log_result "静态分析 (analyze lib+integration_test+tool+test)" "$RC_ANALYZE" "analyze" 0

# ---------- 门禁 2: 测试 ----------
echo "--> 门禁 2/22: 单元测试 (flutter test)"
# V4.18：会话注入的 HTTP_PROXY 会劫持 Dart VM ↔ flutter_tester 的
# localhost WebSocket，导致全量测试加载失败（错误行同样带 [E]，
# 看起来每个测试都失败）。门禁脚本必须主动清空代理环境变量，
# 否则整道门禁在某些会话环境下会假红。
#
# V4.22（2026-09-04 批次 I 实证）：AI 沙箱会话缺 PROGRAMFILES(X86)，
# flutter.bat → update_engine_version.ps1 报错退出，表现
# 「%PROGRAMFILES(X86)% environment variable not found.」且被 `| tail`
# 吞掉退出码后**假绿**。注入兜底统一放在 _run_flutter_test.sh：
#   原值优先，仅缺时注入 Windows 标准值；其他环境完全不变。
if TEST_LOG_PATH="$TEST_LOG" bash scripts/_run_flutter_test.sh; then
  RC_TEST=0
else
  rc_ev=$?          # ★ 必须先取：`RC_TEST=1` 是赋值，会把 $? 冲成 0
  RC_TEST=1
  if [ "$rc_ev" = "75" ]; then
    # 75 = lock_abort（另一轮持锁）⇒ 本轮**没跑**测试，本轮的 test-<run>.txt **不存在**
    # （甲方案起日志名带 run id ⇒ 不会再把上一轮内容显示成本轮）。
    # 不截断任何日志：截断会摧毁正在持锁那一轮的日志 —— 那正是 T-20261027-04 要治的混写。
    echo "  [NOTE] 门禁 2 未执行：另一轮 flutter test 持锁（rc=75）⇒ 本轮无测试日志（不展示上一轮内容）"
  else
    # ★ T-20261220-02：先给**决定性归因**（真红 / 门禁 2 自身 / 证据缺失），再附 tail 当证据。
    #   旧写法只有 `tail -n 40`：三种病因长得差不多，读日志的人只能猜。
    if [ "$EV_LIB_OK" = "1" ]; then
      ev_test_verdict "$TEST_LOG"
    else
      echo "  [FAIL] 门禁 2 判定：判据库不可读 ⇒ 无法归因（fail-closed）"
    fi
    tail -n 40 "$TEST_LOG"
  fi
fi

# ---------- 门禁 2 证据链（P1/P2/P3 · T-20261025-04）----------
# 【要解决的问题】本道的 PASS 在结构上不依赖任何例数证据 ⇒「跑 1 例通过」与
#   「跑 5295 例通过」在全部产物上完全同形 ⇒ **不可证伪**。这三条判据就是补证据。
#
# 【为什么只在 rc=0 时校验】证据是 PASS 的**必要条件**，不是 FAIL 的补充说明。
#   rc≠0 本身已经 FAIL，此时再叠 P1/P3 只会让归因更糊（红了两处，说不清是哪一处）。
#   ⇒ 「只破坏 P1 不动测试本身」时，唯一的红点就是 P1 —— 这正是单点归因的前提。
#
# 【为什么不新开道】三条判据讲的都是「本道的 PASS 有没有证据」，语义上就属于本道。
#   本批已新开第 20 道并同步口径文案（2026-11-09）；本道三条判据仍不另开道。
#
# 【判据实现在哪】scripts/lib_gate_evidence.sh。自测 scripts/_selftest_gate_evidence.py
#   直接调用**同一份**函数（44 条探针）—— 不是另写一份实现，所以测的就是上线的逻辑。
#
# 【归因判据】`grep -c '\[FAIL\] P1' <本轮 stdout>` = 1（另两条 = 0）。
#   所以每条判据的失败行**必须以 `[FAIL] P<n>` 开头**，格式变更会静默废掉归因。
#
# 【为什么只调一个入口】缓存是 shell 变量，逐条 `msg="$(ev_p<n> …)"` 会各起一个子 shell
#   ⇒ 缓存全废、14 MB 日志被扫 3 遍（实测 1632 ms vs 单遍）。`ev_check_p123` 先建缓存
#   再串起三条判据，全流程只读日志一次。
if [ "$RC_TEST" = "0" ]; then
  TEST_EVID_FAIL=0
  if [ "$EV_LIB_OK" = "1" ]; then
    EVID_OUT="$(ev_check_p123 "$TEST_LOG" "$ROOT/tool/test_count_baseline.json")"
    EVID_RC=$?
    # 【为什么把 P1/P2/P3 结论落盘】结论原先只进 stdout ⇒ outputs/gate/ 零承载、
    #   gate-report.md 零证据原文 ⇒ 读报告的人无法知道这条 PASS 是哪个 run 的；
    #   一旦代码被改坏，唯一正解是全量重跑（5~6 min），人不会重跑 ⇒ 默认采信。
    # 【为什么 stdout 形态一个字节都不许动】本道归因判据是 grep -c '[FAIL] P1' = 1
    #   （另两条 = 0），每行必须以 '[FAIL] P<n>' 开头；[run=…] 只许进文件，不许进 stdout。
    # 【为什么用 while + 内建 printf】逐行 sed/tee 会让 3 行输出各起子进程；双写零 fork，
    #   且 stdout 与 sed 's/^/  /' 逐字节等价（两个空格 + 原行 + 换行）。
    # 【这个文件会无限增长】append-only（每轮 3 行，量级可忽略），但别当可清空的临时文件。
    # 【空输出必须先判】set -u 在生效、无 set -e；here-string 对空串会喂一行空，
    #   不判空就会多打一行空行 + 多写一条空记录。
    if [ -n "$EVID_OUT" ]; then
      while IFS= read -r ev_line; do
        printf '  %s\n' "$ev_line"
        printf '[run=%s][rc=%s] %s\n' "$GATE_RUN_ID" "$EVID_RC" "$ev_line" >> "$OUT_DIR/evidence_p123.txt"
      done <<< "$EVID_OUT"
    fi
    [ "$EVID_RC" = "0" ] || TEST_EVID_FAIL=1
    # F2-C（T-20261027-03）：基线陈旧提醒（跨自然日 **且** head 与当前不同 ⇒ WARN，当日一次）。
    # ★ 为什么单独一段、不进 ev_check_p123：后者的输出行数被自测断言为**恰好 3 行**
    #   （S10/S12 探针），把提醒塞进去会让行数变 4 ⇒ 探针全红而判据没坏。
    # ★ 为什么这行不破坏本道的归因判据：归因只 grep `[FAIL] P1`（另两条计数为 0），
    #   而本行是 `[WARN] P2` 前缀、不含 `[FAIL]`。
    STALE_HINT="$(ev_p2_stale_hint "$ROOT/tool/test_count_baseline.json" 2>/dev/null || true)"
    if [ -n "$STALE_HINT" ]; then
      echo "  $STALE_HINT"
      printf '[run=%s] %s\n' "$GATE_RUN_ID" "$STALE_HINT" >> "$OUT_DIR/evidence_p123.txt"
    fi
  else
    echo "  [FAIL] 证据链判据库 scripts/lib_gate_evidence.sh 不可读 ⇒ 无法验证 PASS 的证据"
    TEST_EVID_FAIL=1
  fi
  if [ "$TEST_EVID_FAIL" != "0" ]; then
    RC_TEST=1
    echo "  [FAIL] 门禁 2 翻红：上方出现 [FAIL] P<n> ⇒ PASS 缺证据，按 FAIL 计"
    echo "         （归因看 [FAIL] P 前缀，不要靠 tail -n 40 猜）"
  fi
fi
log_result "单元测试 (flutter test)" "$RC_TEST" "test" 0

# ---------- 门禁 3: 循环依赖（调用独立脚本 scripts/check_circular.py）----------
#
# ⚠️ 传参必须能被 Windows 原生 python 解析（2026-09-03 实证）：
#    旧写法传 "$ROOT"（Git Bash 的 `/d/ai-teacher/...`），python 侧拼出
#    `lib not found`，而 check_circular.py 当时 **return 0 静默放行**，
#    结果门禁 3 长期假绿、一次都没真正扫过。现两处都已修：
#    传 "."（gate.sh 已 cd 至 ROOT）+ 脚本侧 lib 缺失时失败关闭（退出码 2）。
#
# ⚠️ 修好后的第二层问题：建图时**裸相对导入**（`import 'x.dart';`）不进图，
#    而本项目有 177 条这样的边（占内部边 21.7%）——等于在缺了五分之一边的
#    图上做环检测。修复后暴露出 3 个真实存量环（Dart 允许循环 import，
#    故此前从未出过问题）。
#
# ✅ 2026-09-03 ADR-C70：3 个存量环已全部解开，**转为全量卡口**
#    （去掉 --baseline，任何环一律拦截）。这正是 V4.14 设定的终点——
#    豁免基线只是让门禁先落地的过渡手段，债务清零后就必须撤掉，
#    否则门禁会一直停留在「只卡新增」的弱化状态。
#    tool/circular_baseline.json 已重生成空数组并保留在库中，
#    供将来确需临时豁免时按同一格式使用（届时必须同时登记清偿计划）。
echo "--> 门禁 3/22: 循环依赖扫描 (lib import 图，全量卡口)"
check_circular
# 统一在分支外记录：真正执行过记其退出码，跳过则记 SKIP（fail-closed，非 PASS）
log_result "循环依赖扫描" "$RC_CIRCULAR" "circular" 0

# ---------- 门禁 4: 安全 / 密钥（调用独立脚本 scripts/check_secrets.sh）----------
echo "--> 门禁 4/22: 安全/密钥扫描"
check_secrets
log_result "安全/密钥扫描" "$RC_SECRETS" "secrets" 0

# ---------- 门禁 5: R-019 函数行数（止血模式：存量豁免，只卡新增）----------
#
# 背景：R-019 规定「函数 ≤ 50 行（硬上限）」，但此前四道门禁**没有一道检查它**，
# 债务已累积到 264 个（手写 237 个）却无人察觉。本门禁不追溯存量——
# 以 tool/r019_baseline.json 为基线，只阻止**新增**超限，避免一次性阻塞所有提交。
# 待债务按期清偿后，可去掉 --baseline 改为全量卡口。
echo "--> 门禁 5/22: R-019 函数行数（基线豁免，只卡新增）"
check_r019
# 统一在分支外记录：跳过记 SKIP（fail-closed，非 PASS）
log_result "R-019 函数行数" "$RC_R019" "r019" 0

# ---------- 门禁 6: 覆盖率（调用独立脚本 scripts/check_coverage.py）----------
#
# 背景（R-013 口径缺口）：门禁 0-5 中**没有**任何覆盖率检查——只有 CI
# （.github/workflows/flutter_ci.yaml:96-104）有。于是本地提交前发现不了
# 覆盖率跌破，只能等 CI 失败，反馈链路过长。本门禁把 CI 的口径原样搬回本地。
#
# ⚠️ 为什么覆盖率**不能**独立成门禁自己跑测试（2026-09 实证）：
#    - 复用仓库里陈旧的 coverage/lcov.info → **假绿**（查的是旧代码；
#      实测仓库内文件停在 2026-08-28，66.37% 已失真）；
#    - 若本门禁自行只跑个别测试文件 → 产出的 lcov 只含那几个文件，
#      整体行覆盖率仅 0.83%，T1 必然 FAIL → **假红**。
#    ⇒ 因此门禁 2 的测试包装器（_run_flutter_test.sh）已固定加 `--coverage`，
#      本门禁只**读取门禁 2 刚产出的新鲜 lcov**，二者构成一条流水线。
#      **顺序依赖**：门禁 6 必须在门禁 2 之后。
#
# ⚠️ lcov 缺失时记 FAIL 而非 SKIP（QA 审计 2026-09-12 裁定）：
#    前置守卫写 `[ -f lcov ]` 曾把脚本自身的 exit 2 保护**架空**——lcov 不在
#    就直接记 SKIP，而 SKIP 只是「不计入通过」，不会像 FAIL 那样把原因钉在
#    报告上。实测中 lcov 会被**并发运行的 flutter test --coverage** 抽走
#    （dart 每次跑完都要重写该文件），于是门禁 6 会在「其实该查」的情况下
#    常态 SKIP（qa 实测：2026-09-12 上午 lcov 两次消失又重生成）。
#    现在改为：门禁 2 通过而 lcov 仍缺失 ⇒ FAIL，并提示查并发。
#    仅当 python 不可用或门禁 2 本身没跑成功时才保留 SKIP。
#
# ⚠️ 传参必须与 CI 完全一致（对齐 flutter_ci.yaml:96-104），
#    否则本地与 CI 口径分叉，又会出现「本地绿、CI 红」的落差。
#    --expect-t2-count 5 是本地额外的**静默降级护栏**：CI 那条命令写死了
#    5 条 --t2，若将来有人删掉一条，剩下 4 条仍可能全 PASS → CI 假绿、
#    实际少守一个文件。加了这条护栏，数量不符一律 FAIL。
#    刻意**不传** --warn-event-file：那是 CI 的跨 run WARN 计数机制，本地无需。
#
# 退出码语义（check_coverage.py）：0 = T1 PASS/WARN 且 T2 全过；
#    1 = T1 FAIL 或任一 T2 FAIL/缺失 或 T2 数量不符护栏；
#    2 = 环境错误（lcov 缺失 / 解析 0 记录 / --t2 语法错）。
echo "--> 门禁 6/22: 覆盖率检查 (T1 整体 ≥65%，T2 五个核心文件各 ≥85%)"
# ★ 按需触发（2026-12-09 舰长批）：仅当本轮改动命中 lib/**.dart 或 test/**.dart
#   才跑；未命中记「按需跳过」，不计通过数、不进 degraded，汇总点名。
if gate_ondemand_run "覆盖率检查" "未改动 lib/**.dart / test/**.dart（覆盖率只受代码与测试改动影响）" pred_coverage; then

# ---------- P4b：本轮实际生效的 COV_FLAG（T-20261025-04）----------
# 【判据】读 wrapper 写的 cov_flag.txt，**不读 gate.sh 自己导出的 env** ——
#   环境变量只说明「要求了什么」，文件才说明「wrapper 实际用了什么」。
# 【三态，不许压成两态】
#   `--coverage`  ⇒ PASS（与门禁 6 的前提一致）
#   `''`（空串）  ⇒ **FAIL**：wrapper 跑了、且明确没开覆盖率 ⇒ 本道无可信 lcov 可消费。
#                    这不是「没有输入」，是「有输入且输入说没有」。
#   `UNKNOWN`     ⇒ **WARN，不判 PASS 也不判 FAIL**：只说明读不到（旧版 wrapper / 被删），
#                    不说明覆盖率没开。按卡 §P4b 要求 3「首轮 WARN 过渡并明写」。
#                    ⚠️ WARN 不得计入「通过」——下面会明确打出它没有算作 PASS。
COV_FLAG_ACTUAL="UNKNOWN"
COV_FLAG_KNOWN=0
if [ "$EV_LIB_OK" = "1" ]; then
  _ev_p4b_read "$COV_FLAG_FILE"
  COV_FLAG_ACTUAL="$EV_P4B_VALUE"
  [ "$EV_P4B_MISSING" = "0" ] && COV_FLAG_KNOWN=1
fi
if [ "$COV_FLAG_KNOWN" = "0" ]; then
  echo "  [WARN] P4b 实际 COV_FLAG：UNKNOWN（$COV_FLAG_FILE 不存在）⇒ 不知道本轮 wrapper 跑没跑 / 哪一版"
  echo "         ⇒ 本条**未计入通过**：它只说明读不到，不说明覆盖率开了。首轮按 WARN 过渡。"
elif [ "$COV_FLAG_ACTUAL" = "--coverage" ]; then
  echo "  [PASS] P4b 实际 COV_FLAG：--coverage（覆盖率开启，与门禁 6 前提一致）"
else
  echo "  [FAIL] P4b 实际 COV_FLAG：'$COV_FLAG_ACTUAL'（空串 = 本轮明确未开覆盖率）⇒ 本道无可信 lcov 可消费"
fi

if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3 / python，跳过覆盖率检查"
  echo "SKIP: (NOT EXECUTED) python not available" > "$COVERAGE_LOG"
  RC_COVERAGE=SKIP
elif [ "${RC_TEST:-1}" != "0" ]; then
  # 门禁 2 没通过 ⇒ lcov 可能只写了一半甚至没写，覆盖率无从判定。
  # 此时不该报 FAIL（会把「测试挂了」误报成「覆盖率挂了」），记 SKIP。
  echo "  [WARN] 门禁 2 未通过，未产出可信 lcov，跳过覆盖率检查"
  echo "SKIP: (NOT EXECUTED) gate 2 did not pass" > "$COVERAGE_LOG"
  RC_COVERAGE=SKIP
elif [ "$COV_FLAG_KNOWN" = "1" ] && [ "$COV_FLAG_ACTUAL" != "--coverage" ]; then
  # 覆盖率**明确没开** ⇒ 后面即便有 lcov 也是上一轮/别人的，不能拿它判覆盖率。
  # 必须先于 `-f lcov` 判：否则报出来的是「lcov 不存在」，把真实原因
  # （wrapper 被 RUN_FLUTTER_TEST_COVERAGE=0 关掉了）藏在一句误导性的话后面。
  echo "  [FAIL] 门禁 6 前提不成立：本轮 COV_FLAG='$COV_FLAG_ACTUAL'，wrapper 没开覆盖率"
  echo "         查是不是有人导出了 RUN_FLUTTER_TEST_COVERAGE=0（快道会，收尾道不许）"
  echo "FAIL: coverage disabled for this run (COV_FLAG='$COV_FLAG_ACTUAL')" > "$COVERAGE_LOG"
  RC_COVERAGE=1
elif [ ! -f "$ROOT/coverage/lcov.info" ]; then
  # V4.28（QA 实测 2026-09-12）：门禁 2 跑成功却没留下 lcov —— 最常见的
  # 原因是**另一个会话正在并发跑 flutter test --coverage**，dart 收尾时
  # 会重写/删除 coverage/ 目录。这不是「无法检查」，是「本该检查却没东西
  # 可查」，按 fail-closed 记 FAIL，逼出真实原因而不是静默放行。
  echo "  [FAIL] 门禁 2 已通过但 coverage/lcov.info 不存在 —— 疑似并发 flutter test --coverage 将其抽走"
  echo "FAIL: lcov missing although gate 2 passed (concurrent flutter test --coverage?)" > "$COVERAGE_LOG"
  RC_COVERAGE=1
elif [ "$EV_LIB_OK" != "1" ]; then
  echo "  [FAIL] P4a 无法校验：判据库 scripts/lib_gate_evidence.sh 不可读（fail-closed）"
  echo "FAIL: evidence lib unreadable, cannot verify lcov freshness" > "$COVERAGE_LOG"
  RC_COVERAGE=1
elif ! P4A_MSG="$(ev_p4a_fresh "$ROOT/coverage/lcov.info" "$GATE_RUN_START_TS")"; then
  # P4a：lcov 的 mtime 必须 >= 本轮起跑时刻。
  #   **必须排在上面的 `-f` 分支之后**：文件不存在时 `stat` 会往 stderr 喷错，
  #   那行错会被读成「环境故障」，而真实原因是上一行已经说清的「lcov 不存在」。
  echo "  $P4A_MSG"
  echo "FAIL: lcov stale (mtime < run_start $GATE_RUN_START_TS)" > "$COVERAGE_LOG"
  RC_COVERAGE=1
else
  echo "  $P4A_MSG"
  if "$PY_BIN" scripts/check_coverage.py \
    --lcov coverage/lcov.info \
    --t1-target 65.0 --t1-margin 2.0 \
    --t2 "lib/services/training_evaluator.dart:85" \
    --t2 "lib/services/evaluation_service.dart:85" \
    --t2 "lib/data/repositories/diagnosis_repository.dart:85" \
    --t2 "lib/services/chat_service.dart:85" \
    --t2 "lib/services/focus_resolver.dart:85" \
    --expect-t2-count 5 > "$COVERAGE_LOG" 2>&1; then
    RC_COVERAGE=0
  else
    RC_COVERAGE=1
    cat "$COVERAGE_LOG"
  fi
fi
  log_result "覆盖率检查" "$RC_COVERAGE" "coverage" 0
else
  RC_COVERAGE="SKIP-按需"
  record_hit "覆盖率检查" "SKIP" "coverage" 1
fi

# ---------- 门禁 7: Prompt 反模式（调用 scripts/check_prompt_antipattern.py）----------
#
# 背景（ADR-C92）：该脚本早已写好、能跑，却**从未接入任何门禁**——它真正能拦到
# 的 prompt 话术反模式（强制触发 / 固定格式 / 断言式下结论）被静默放过。
#
# ⚠️ 接入前必须先修假阳性（2026-09-12 实测）：修复前 12 条命中里 11 条是假阳性
#    （92%）——`report-tone` 把月笙**核心协议字段「诊断置信度」**错当报告腔，
#    `assert-conclude` 把 `❌` 标注的反例说明当断言，`cross-dup` 把**有意的
#    跨文件教学规则一致性**当重复缺陷。带着这些假阳性接门禁，结果是「正常改
#    prompt 就假红」→ 门禁被当噪音绕过。现已修复，并**不能反过来改 prompt 去
#    迎合检查器**（违反 R-009/R-010）。
#
# ⚠️ 用 --diff-baseline 而非全量：存量 1 条真阳性（force-trigger）走基线祖父，
#    只卡**新增**，与门禁 5/6 的先例一致（门禁 5 止血基线 / 门禁 6 T2 守卫）。
#    cross-dup 已降级为信息型，不参与 FAIL 判定。
#
# ⚠️ --expect-rule-count 4 是**静默降级护栏**（类比门禁 6 的 --expect-t2-count）：
#    若将来有人删掉一条 KEYWORD_RULES，剩余规则仍可能全 PASS → 假绿、
#    实际少守一类反模式。加了这条护栏，规则数不符一律 FAIL。
#
# 退出码语义（check_prompt_antipattern.py）：0 = 无新增（diff 模式）；
#    1 = 有新增命中 / 规则数不符护栏。
echo "--> 门禁 7/22: Prompt 反模式（diff-baseline，只卡新增）"
check_prompt_antipattern
log_result "Prompt 反模式" "$RC_PROMPT" "prompt_antipattern" 0

# ---------- 门禁 8: 内容元数据（调用 scripts/check_content_metadata.py）----------
#
# 背景（ADR-C92）：同为「已写未接入」脚本。检查内容增减规范要求的元数据头
# （体积/定位/来源/loadWhen）是否齐备。内置存量豁免，只卡新增头缺失。
#
# ⚠️ 必须用 --strict：非 strict 模式下有 finding 也是 rc=0（advisory），
#    接为门禁会恒绿、零价值。--strict 才有「有 finding → 1」的阻断语义。
echo "--> 门禁 8/22: 内容元数据（--strict，只卡新增缺失）"
check_content_metadata
log_result "内容元数据" "$RC_META" "content_metadata" 0

# ---------- 门禁 9: 交互回归（调用 scripts/check_interaction_regression.py）----------
#
# 背景（ADR-C92）：拦截会导致**运行时崩溃**的交互/导航缺陷（P0 级）。
# 仅 P0 命中才 FAIL；P1 候选只报告不阻断（避免误报海啸淹没门禁）。
#
# ⚠️ 空 lib 扫描会假绿（2026-09-12 规格验证）：若 lib 下无 .dart 文件，
#    脚本会 rc=0「什么都没扫到」——这不是「通过」，是「没检查」。故 wrapper
#    先判 lib 下有 .dart，否则记 SKIP（fail-closed，绝不记 PASS）。
echo "--> 门禁 9/22: 交互回归（仅 P0 阻断，P1 报告）"
check_interaction_regression
log_result "交互回归" "$RC_INTERACTION" "interaction" 0

# ---------- 门禁 10: 伪拆分形态（调用 scripts/check_split_shape.py）----------
#
# 背景（舰长质询 2026-09-12 / docs/audits/pseudo-split-legacy-inventory-2026-09-12.md）：
# **R-019 的「文件 ≤300 行」与「禁止 part/extension 伪拆分」两条从来没有机器
# 执行点**——tool/check_r019.py 只统计**函数**行数（limit=50），基线里没有
# 任何文件行数字段。⇒ 伪拆分是**唯一一种七道门禁全绿也无法察觉**的劣化形态。
# 本门禁补上这个执行点。
#
# 判据（三条，实测 S1=3 / S2=5 / S3=4）：
#   S1 宿主>300 且家族内有 part>300 ⇒ 伪拆分（宿主没变小，还多造一个超限文件）
#   S2 宿主>300（含「拆了没拆动」形态）
#   S3 家族内任一 part>300
#   A 类豁免（R-019:57-60）：skills_*.dart / skill_registry.dart /
#     *_knowledge_base.dart / {syndrome,technique,training}_kb_content*.dart
#     —— 纯常量知识库，part 与内容领域边界一致，不触发伪拆分审查。
#
# ⚠️ 基线止血模式（同门禁 5）：存量 12 条违规走基线祖父，只卡**新增**。
#    否则本门禁一上线就红灯、阻塞所有提交，会被当噪音绕过。
#    基线一旦生成不会自动变严 ⇒ **每清偿一条必须重生成基线**：
#      python scripts/check_split_shape.py --json tool/split_shape_baseline.json
#    **重生成时绝不能带 --baseline**（脚本已内置防护：同传 → exit 2）。
#
# 退出码语义（check_split_shape.py）：0 = 通过/无新增；1 = 有违规/新增；
#    2 = 环境错误（lib 缺失 / 0 个 dart / --json 与 --baseline 同传）。
echo "--> 门禁 10/22: 伪拆分形态（基线豁免，只卡新增）"
check_split_shape
log_result "伪拆分形态" "$RC_SPLIT" "split_shape" 0

# ---------- 门禁 11: A 类豁免准入守卫（调用 scripts/check_a_class_exemption.py）----------
#
# 背景（2026-09-12 侦察，docs/recon-reports/RECON-P3-knowledge-relief-2026-09-12.md）：
# 门禁 10 的 A 类豁免是**纯按文件名**（`_A_CLASS_PATTERNS`）的——它豁免「A 类纯常量
# 知识库」，却**从不校验文件内容是否真的满足豁免前提**。⇒ 豁免是 fail-open 的，
# 存在一条完全绕过门禁 10 的路径（代码直读）：
#     建 `foo.dart` 声明 `part 'skills_data.dart';`，`skills_data.dart` 装 800 行逻辑
#     ⇒ 宿主行数没超（S1/S2 不报），分片 basename 命中豁免（S3 不报）。
# 本门禁把 R-019:57-60 的豁免**前提**变成可执行判据。
#
# 判据（四条，每条锚定 R-019 一处前提）：
#   A1  **分片**不得声明 class/extension/mixin（前提②「纯常量」）
#   A2  **任何 A 类文件**不得含 @override（前提③「无 override 契约」）
#   A3  **分片**顶层函数须逐名登记在基线内（前提②「无逻辑耦合」）
#   A4  **任何 A 类文件**必须是 part 家族成员（守住豁免适用范围，防命名滥用）
#   ⚠️ 宿主不做 A1/A3 断言：宿主按设计保留「检索/渲染逻辑」（批次 96-26/96-27），
#      对其施加「无函数」会与既定分离设计冲突（越权改规则）。宿主仍受 A2/A4 约束。
#
# ⚠️ 基线止血模式（同门禁 5/10）：存量漂移 2 个分片 / 5 个函数（Phase 3 阶段裁剪
#    入口）走基线 `allowedFunctions` **透明登记**，只卡**新增**。
#    基线一旦生成不会自动变严 ⇒ **每清偿一条必须重生成基线**：
#       python scripts/check_a_class_exemption.py --json tool/a_class_exemption_baseline.json
#    **重生成时绝不能带 --baseline**（脚本已内置防护：同传 → exit 2）。
#    另：分片数由 `minPartCount` 守（G1）——把分片改名移出豁免集会触发 FAIL。
#
# 退出码语义（check_a_class_exemption.py）：0 = 通过/无新增；1 = 有违规/新增/守卫失败；
#    2 = 环境错误（lib 缺失 / 0 个 dart / 0 个豁免文件 / 真源缺失或载入失败 /
#    基线结构非法 / --json 与 --baseline 同传）。
echo "--> 门禁 11/22: A 类豁免准入守卫（基线豁免，只卡新增）"
check_a_class_exemption
log_result "A 类豁免准入" "$RC_ACLASS" "a_class_exemption" 0

# ---------- 门禁 12: Skill 公共库链接（ADR-C115）----------
echo "--> 门禁 12/22: Skill 公共库链接校验 (scripts/check_skills_links.py)"
# ★ 按需触发：仅当改动命中 SKILL.md / .agents 公共库 / skill 注册表与知识库分片。
if gate_ondemand_run "Skill 公共库链接" "未改动 **/SKILL.md、.agents/**、lib/services/skills_*、skill_registry.dart 或 *kb_content*" \
  pred_skills_links; then
  check_skills_links
  log_result "Skill 公共库链接" "$RC_SKILLS_LINKS" "skills_links" 0
else
  RC_SKILLS_LINKS="SKIP-按需"
  record_hit "Skill 公共库链接" "SKIP" "skills_links" 1
fi

# ---------- 门禁 13: extension 单块行数（ADR-0004 §2 R-2）----------
# 背景（2026-10-07 对抗性审查 P1-3 + ADR-0004）：本仓红线「减行数不得用
# part / extension」此前**零机器执行点** —— 门禁 10 只对已声明 part 的家族
# 求值、门禁 11 只对文件名匹配 A 类 pattern 的文件求值，而
# lib/services/chat_service.dart 两者都不属于 => 两条门禁都看不见它，
# 而它恰是全仓最大问题块（extension ChatServiceSend 实测 1193 行）。
# 判据：E1 = 任一顶格 extension 块行数 > 300 => 违规（阈值与 R-019 文件级
#   上限同值：extension 是同文件的第二层分块，可读单元心智成本相同）。
# 基线止血（同门禁 5/10/11）：存量 1 条超限走 tool/extension_shape_baseline.json
#   透明登记，只卡**新增**。★ 按**块名 + 宿主路径**登记，**不按行号** ——
#   行数会漂：同一块实测曾出现 1173 / 1172 / 1193 三个值。
#   ★ 生命周期终点：由「拆 ChatServiceSend 为独立类 + DI」的那一批关闭，
#   该批须同批删豁免、把 E1 升为全量卡口并做负向验证。
# 退出码：0 通过 / 1 有新增或失效豁免 / 2 环境或基线非法。
#   ⚠️ rc=2 一律判 FAIL 不当 SKIP —— 空扫等于没检查（守卫内建 G1）。
echo "--> 门禁 13/22: extension 单块行数（基线豁免，只卡新增；ADR-0004 R-2）"
check_extension_shape
log_result "extension 单块行数" "$RC_EXTENSION_SHAPE" "extension_shape" 0

# ---------- 门禁 14: flag 契约同步（scripts/check_flag_contract.py）----------
# 背景（2026-10-07 P0 事故 7d245a75）：该提交把 kBlockEditorEnabled 由 false 翻为
# true，提交信息自述「+ 同步测试契约」，实际只同步了 block_readonly_view_test.dart、
# **漏了 writing_page_test.dart** ⇒ 收尾门禁 54 例红，且事故当时零台账登记。
# 根因不是「忘了」，而是「自述已同步 ≠ 已同步」**没有机器执行点**。
# 判据（守卫内建）：G1 空扫 fail-closed / G2 登记完整性 / G3 值变更时受影响测试
#   必须**同批**改动。基线 tool/flag_contract_baseline.json。
# 退出码：0 通过 / 1 有未同步或登记缺失 / 2 环境不可判定（rc=2 判 FAIL 不当 SKIP）。
echo "--> 门禁 14/22: flag 变更须同步测试契约（ADR-0002 事故 7d245a75 遗留）"
# ★ 按需触发：flag 声明在 lib、受影响测试在 test、契约登记在基线 json。
if gate_ondemand_run "flag 契约同步" "未改动 lib/**.dart（flag 声明）、test/**.dart（契约测试）或 tool/flag_contract_baseline.json" \
  pred_flag_contract; then
  check_flag_contract
  log_result "flag 契约同步" "$RC_FLAG_CONTRACT" "flag_contract" 0
else
  RC_FLAG_CONTRACT="SKIP-按需"
  record_hit "flag 契约同步" "SKIP" "flag_contract" 1
fi

# ---------- 门禁 15: ADR 悬空引用 ----------
# 背景：.ai/adr/ 的编号↔实体对应关系此前**只靠人记**，无机器执行点。实测
# ADR-0001 被 .ai 文档引 9 处（代码侧零引用）而 .ai/adr/ 下无 0001 实体文件。
# 判据：G1 空扫 fail-closed / G2 悬空引用须补实体或**显式登记豁免**（EXEMPT 表
#   只认裸 4 位数字键）/ G3 索引陈旧提醒（排除已豁免）。
# ⚠️ 跨仓判据：它读仓库根的 .ai/ 与 yuesheng-flutter/（本仓是 monorepo 子目录，
#   git 仓库根是 D:/ai-teacher 而非 yuesheng-flutter/）—— 路径错配会静默零扫描，
#   故守卫内建 G1 空扫 fail-closed。
echo "--> 门禁 15/22: ADR 悬空引用（编号↔实体必须有实文件）"
# ★ 按需触发：ADR 编号↔实体关系只被 .ai/** 下的 Markdown 引用与登记触动。
if gate_ondemand_run "ADR 悬空引用" "未改动任何 **/*.md（ADR 引用与登记只存在于台账/文档 Markdown）" \
  pred_adr; then
  check_adr_dangling
  log_result "ADR 悬空引用" "$RC_ADR_DANGLING" "adr_dangling" 0
else
  RC_ADR_DANGLING="SKIP-按需"
  record_hit "ADR 悬空引用" "SKIP" "adr_dangling" 1
fi

# ---------- 门禁 16: git hook 副本同步 ----------
# 背景（2026-10-07 实踩）：scripts/git-hooks/pre-commit 是**源文件**（受版本控制），
# 而 git 实际执行的是 <git-dir>/hooks/pre-commit（**安装副本**，不受版本控制）。
# 二者只靠手工跑 install-git-hooks.ps1 同步 —— 改了源文件提交后**不生效**，而
# 一切检查都绿（源文件本身没问题）⇒ 静默失效。
# 判据：git rev-parse --absolute-git-dir 取生效目录 → 比 md5；不一致报红并给出
#   修复命令。副本未安装判 SKIP/0（首次 clone 常见，非漂移）。
echo "--> 门禁 16/22: hook 副本↔源文件同步（防改了不生效）"
# ★ 按需触发：只有 hook 源副本 / 安装脚本 / 本判据自身改动才会造成副本漂移。
if gate_ondemand_run "hook 副本同步" "未改动 scripts/git-hooks/**、install-git-hooks.ps1 或 check_hook_sync.py" \
  pred_hook_sync; then
  check_hook_sync
  log_result "hook 副本同步" "$RC_HOOK_SYNC" "hook_sync" 0
else
  RC_HOOK_SYNC="SKIP-按需"
  record_hit "hook 副本同步" "SKIP" "hook_sync" 1
fi

# ---------- 门禁 17: 台账新鲜度（防「复述即漂移」） ----------
# 背景（2026-10-07 实测）：`.ai/STATE.md` 一天内查出 **9 处失真**，形态一致 ——
#   「用过期快照或窄口径当现状」。四类根因：① 台账表头写「当前值」却锁死在
#   2026-09-19 的读数；② 「收尾道十二道」实为十八道；③ 「三条守卫未接入门禁」
#   而它们已接入为 14/15/16；④ 「未给生产防御」而防御已补。
#   ⇒ 门禁道数 / 测试例数 / 行数这类**会漂的数值**，登记处是**手写**的 ⇒必然漂。
# 判据：F1 gate.sh 运行时标签的**分母必须唯一**（混用即口径漂移）；编号连续 0..N-1；
#      F2 台账声明的「N 道」须与 gate.sh 实测一致；
#      F3 近 24h 新增的 lib 文件须在 `.ai/` 有登记（防「代码做了台账没记」）。
#   ★ 门禁 17 自身也遵守：不硬编码 17，真实道数从标签集合实测取。
echo "--> 门禁 17/22: 台账新鲜度（防复述即漂移）"
# ★ 按需触发：台账声明数 vs 实测，触动面是 .ai 台账、新增 lib 文件、或门禁道次标签脚本。
if gate_ondemand_run "台账新鲜度" "未改动 .ai/**（台账登记）、lib/**.dart（新文件登记义务）或 scripts/gate*.sh（道次标签）" \
  pred_ledger; then
  check_ledger_freshness
  log_result "台账新鲜度" "$RC_LEDGER_FRESH" "ledger_fresh" 0
else
  RC_LEDGER_FRESH="SKIP-按需"
  record_hit "台账新鲜度" "SKIP" "ledger_fresh" 1
fi

# ---------- 门禁 18: prompt 体积红线（tool/check_prompt_volume.py）----------
# 背景（2026-10-12 D1 实测批）：ADR-0003 §5 判据 9「diagnosis 组体积不得回涨」
# 的执行体，但长期**不在门禁里** ⇒ 18/18 全绿的门禁从未跑过它；甲-1 之后
# 7 个改 prompt 的批次重冻锚点、无一回跑，存量越线 +572 无人发现
# （根因：纪律「重冻后立刻回跑」只写在脚本头注，无机器执行点）。
# 判据：受控组 diagnosis 两组不超 REDLINE（贴实测、不留余量）+ 对照组零增长。
# 退出码：0 通过 / 1 超红线或有增长 / 2 环境不可判定（按守卫惯例 rc≠0 即 FAIL）。
# ⚠️ 覆盖缺口（已在 D1 报告登记）：本脚本量的是**锚定 system prompt**；
#    运行时 system 消息注入通道（message_injector.dart F07 因果上下文 / 后续
#    D2 结构画像）不经 skill dispatcher ⇒ 不在计量面内，其增量须在触该通道的
#    批次单独实测报批，不得以「红线没超」代替。
echo "--> 门禁 18/22: prompt 体积红线（ADR-0003 判据 9；D1 实证此前无执行点）"
# ★ 按需触发：计量面是 skill/知识库分片、锚点快照与 pins 派生臂；未触动则跳过。
if gate_ondemand_run "prompt 体积红线" "未改动 lib/services/skills_*、*kb_content*、skill_registry.dart、test/snapshots/** 或 tool/pins*" \
  pred_prompt_volume; then
  check_prompt_volume
  log_result "prompt 体积红线" "$RC_PROMPT_VOLUME" "prompt_volume" 0
else
  RC_PROMPT_VOLUME="SKIP-按需"
  record_hit "prompt 体积红线" "SKIP" "prompt_volume" 1
fi

# ---------- 门禁 19: L0-b 判据条款分片外依赖静态审计（tool/check_l0b.py）----------
# 背景（2026-11-09 B0c 前半件 → 本批接门禁）：L0-b 判据要求「判据若依赖分片外
#   信息，在分块链上不得作为豁免」，此前只有工具、无门禁执行点（同 D1 教训）。
# 四问准入（T-20261024-13 A 块：先裁后写，不得先写脚本再补裁定；2026-11-09 舰长
#   「都做，按最优方案走」授权接线）：
#   ① 量什么 = 手册 6 ID / 24 条例外条款的「分片外依赖」标志词命中集 + 条款数 + 序号连续；
#   ② 上限 = 与 C 册 §4.E4 底表**严格相等**（容差 0，新增高危例外未登记即红）；
#   ③ 真源 = C 册 §4.E4 底表（oracle）+ syndrome_kb_content_manual_{4,5,6}.dart；
#   ④ 接不接 = 接，第 20 道（本道编号 19），rc≠0 即 FAIL（含 rc=2 空分母 fail-closed）。
# 退出码：0 一致 / 1 漂移 / 2 空分母（没测到 ≠ 通过）。
echo "--> 门禁 19/22: L0-b 分片外依赖静态审计（C 册 §4.E4 底表；B0c 前半件）"
# ★ 按需触发：判据真源 = C 册 §4.E4 底表（.ai Markdown）+ syndrome_kb_content_manual_{4,5,6}.dart。
if gate_ondemand_run "L0-b 分片外依赖静态审计" "未改动 syndrome_kb_content_manual_*.dart / syndrome_kb_content.dart 或 .ai/** 内 C 册底表 Markdown" \
  pred_l0b; then
  check_l0b
  log_result "L0-b 分片外依赖静态审计" "$RC_L0B" "l0b" 0
else
  RC_L0B="SKIP-按需"
  record_hit "L0-b 分片外依赖静态审计" "SKIP" "l0b" 1
fi

# ---------- 门禁 20/22: 结构声明闸·判据-消费（check A；2026-12-18 R-027 升阻断）----------
# 判据真源 = tool/check_criterion_consumption.py（--baseline --strict-discovery；U2-C1 口径）。
# 失败/判据异常/脚本或基线缺失 = FAIL/SKIP（fail-closed）；不再 WARN 放行。
echo "--> 门禁 20/22: 结构声明闸·判据-消费（check A；R-027 2026-12-18 升阻断）"
RC_STRUCT_CONSUMPTION="SKIP"
if [ -z "$PY_BIN" ]; then
  echo "  [SKIP] 未找到 python3/ python，判据-消费闸未执行（fail-closed）"
  echo "SKIP: (NOT EXECUTED) python not available" > "$STRUCT_CONSUMPTION_LOG"
elif [ ! -f "$ROOT/tool/check_criterion_consumption.py" ]; then
  echo "  [SKIP] 判据脚本缺失（tool/check_criterion_consumption.py）——接线漂移，fail-closed"
  echo "SKIP: (NOT EXECUTED) check script missing (wiring drift)" > "$STRUCT_CONSUMPTION_LOG"
elif [ ! -f "$ROOT/tool/structure_declarations_baseline.json" ]; then
  echo "  [SKIP] 基线缺失（tool/structure_declarations_baseline.json）"
  echo "SKIP: (NOT EXECUTED) baseline missing" > "$STRUCT_CONSUMPTION_LOG"
elif "$PY_BIN" tool/check_criterion_consumption.py --baseline tool/structure_declarations_baseline.json --strict-discovery > "$STRUCT_CONSUMPTION_LOG" 2>&1; then
  RC_STRUCT_CONSUMPTION=0
  echo "  [PASS] 判据-消费闸（无新增零消费判据模块；strict-discovery 无清单外候选）"
else
  RC_STRUCT_CONSUMPTION=1
  echo "  [FAIL] 判据-消费闸报红/判据异常——当场处置，详见 $STRUCT_CONSUMPTION_LOG"
  tail -n 8 "$STRUCT_CONSUMPTION_LOG"
fi
log_result "结构声明闸·判据-消费（check A）" "$RC_STRUCT_CONSUMPTION" "struct_consumption" 0

# ---------- 门禁 21/22: 结构声明闸·不可逆声明（check B；2026-12-18 R-027 升阻断）----------
# 判据真源 = tool/check_irreversible_fields.py（--baseline；不启 --strict-discovery，见 R-027 §4 风险 1）。
# 失败/判据异常/脚本或基线缺失 = FAIL/SKIP（fail-closed）；不再 WARN 放行。
echo "--> 门禁 21/22: 结构声明闸·不可逆声明（check B；R-027 2026-12-18 升阻断）"
RC_STRUCT_IRREVERSIBLE="SKIP"
if [ -z "$PY_BIN" ]; then
  echo "  [SKIP] 未找到 python3/ python，不可逆声明闸未执行（fail-closed）"
  echo "SKIP: (NOT EXECUTED) python not available" > "$STRUCT_IRREVERSIBLE_LOG"
elif [ ! -f "$ROOT/tool/check_irreversible_fields.py" ]; then
  echo "  [SKIP] 判据脚本缺失（tool/check_irreversible_fields.py）——接线漂移，fail-closed"
  echo "SKIP: (NOT EXECUTED) check script missing (wiring drift)" > "$STRUCT_IRREVERSIBLE_LOG"
elif [ ! -f "$ROOT/tool/structure_declarations_baseline.json" ]; then
  echo "  [SKIP] 基线缺失（tool/structure_declarations_baseline.json）"
  echo "SKIP: (NOT EXECUTED) baseline missing" > "$STRUCT_IRREVERSIBLE_LOG"
elif "$PY_BIN" tool/check_irreversible_fields.py --baseline tool/structure_declarations_baseline.json > "$STRUCT_IRREVERSIBLE_LOG" 2>&1; then
  RC_STRUCT_IRREVERSIBLE=0
  echo "  [PASS] 不可逆声明闸（无新增无声明列）"
else
  RC_STRUCT_IRREVERSIBLE=1
  echo "  [FAIL] 不可逆声明闸报红/判据异常——当场处置，详见 $STRUCT_IRREVERSIBLE_LOG"
  tail -n 8 "$STRUCT_IRREVERSIBLE_LOG"
fi
log_result "结构声明闸·不可逆声明（check B）" "$RC_STRUCT_IRREVERSIBLE" "struct_irreversible" 0

# ---------- 约定层守卫（WARN 级 · 不计道数 · 不阻断）: DB 列活性 ----------
# 背景（2026-10-18 T-20261018-01 全链路活性审查）：确证 6 死列——既有护栏
#   全部验证「代码跑起来做什么」，没有护栏验证「生产有没有真的走到它」。
#   coverage ≠ liveness。本守卫只报**新增**死列（基线豁免 tool/wiring_baseline.json，
#   逐条带精核 reason）；负向验证已做（注入假列必报红 + 字节级恢复）。
# 定性：**约定层守卫，非门禁**（与 check_extension_shape.py 首接形态同款）。
#   报红 ⇒ 当场处置（补读侧或登记豁免），不阻断收尾；升阻断须用户裁定。
echo "--> 约定层守卫: DB 列活性（只报新增死列；WARN 级，2026-10-18 审查批起接）"
# 结论进报告用（**不进 pass/fail 计数**）：`SKIP` = 未真正执行，`WARN` = 当场要处置。
WIRING_VERDICT="SKIP"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3/ python，跳过 DB 列活性守卫"
  echo "SKIP: (NOT EXECUTED) python not available" > "$WIRING_LOG"
elif [ ! -f "$ROOT/tool/wiring_baseline.json" ]; then
  echo "  [WARN] 基线缺失（tool/wiring_baseline.json），跳过"
  echo "SKIP: (NOT EXECUTED) baseline missing" > "$WIRING_LOG"
else
  if "$PY_BIN" scripts/check_wiring.py --baseline tool/wiring_baseline.json > "$WIRING_LOG" 2>&1; then
    WIRING_VERDICT="PASS"
    echo "  [PASS] DB 列活性（无新增死列）"
  else
    # WARN 级：打印但不置 RC_ 变量、不进 pass/fail 计数
    WIRING_VERDICT="WARN"
    echo "  [WARN] 新增死列/基线异常——当场处置（补读侧或登记豁免），详见 $WIRING_LOG"
    cat "$WIRING_LOG"
  fi
fi

# ---------- 约定层守卫：诊断链字段三级贯通（S1 · 2026-10-21 起接）----------
# 定性：**约定层守卫，非门禁**（与 check_wiring.py 同款）。
#   报红 ⇒ 当场处置（补读侧或登记带到期日的豁免），不阻断收尾；升阻断须用户裁定。
# ★ 判据对象（2026-10-21 修正至 v4，此前经四次实测推翻）：
#   L1 产出（真源 prompt schema，**自动派生**不硬编码）
#     → L2 诊断卡 payload（卡片 DTO 类）
#     → L3 呈现面**有效读点**（X.field 形态，宿主非 payload/this ⇒ 排除「搬运即露出」）
#   字段族**从真源派生** ⇒ 真源加字段守卫自动多判一行 ⇒ 清单不会腐化。
# ★ 为什么是「链」：用户看不见一个字段，断在 L2（没上卡）与断在 L3（上了卡没渲染）
#   **责任卡不同、补救方式不同** ⇒ 必须报出断在哪一级。
# ★ 与 check_wiring / S4 的分工：wiring 判「有人消费吗」· S4 判「真源有没有出口」
#   · S1 判「造出来的东西用户在诊断卡上看得见吗」⇒ 三道互补，都不可互相替代。
#   同一字段可同时「活」（被评分端消费）与「死」（UI 零引用）⇒ 三道必须都跑。
echo "--> 约定层守卫: 诊断链字段三级贯通（S1，WARN 级，2026-10-21 起接）"
# 结论进报告用（**不进 pass/fail 计数**）。
SURFACE_VERDICT="SKIP"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3/ python，跳过可见性守卫"
  echo "SKIP: (NOT EXECUTED) python not available" > "$SURFACE_LOG"
elif [ ! -f "$ROOT/tool/surface_baseline.json" ]; then
  echo "  [WARN] 基线缺失（tool/surface_baseline.json），跳过"
  echo "SKIP: (NOT EXECUTED) baseline missing" > "$SURFACE_LOG"
else
  if "$PY_BIN" scripts/check_surface_visibility.py --baseline tool/surface_baseline.json > "$SURFACE_LOG" 2>&1; then
    SURFACE_VERDICT="PASS"
    echo "  [PASS] 诊断链字段三级贯通（在阈值内或豁免期内）"
  else
    # WARN 级：打印但不置 RC_ 变量、不进 pass/fail 计数
    SURFACE_VERDICT="WARN"
    echo "  [WARN] 诊断链字段断链（没上卡 / 上了卡没渲染）或豁免到期——当场处置，详见 $SURFACE_LOG"
    cat "$SURFACE_LOG"
  fi
  # ★ 自测探针同批跑：证明本守卫**非恒绿**（恒绿 = 静音 = 守卫头号死法）。
  #   6 探针覆盖「真源加字段 / DTO 加字段 / 呈现面接上 / 渲染被禁字段 / 豁免到期 / 复原」。
  if [ -f "$ROOT/scripts/_selftest_surface_visibility.py" ]; then
    if "$PY_BIN" scripts/_selftest_surface_visibility.py > "$SURFACE_SELFTEST_LOG" 2>&1; then
      # ★★ 前缀是 [INFO] 而不是 [PASS]（2026-10-30 T-20261025-16，与 :1111 证据链自测同处理）：
      #   本层是 WARN 级守卫、不计入门禁道数；[PASS] 的既定含义是「判定通过并计入 tally」。
      #   断言只保留可观测的一件事：rc=0。旧版那行声称「非恒绿非恒红」——实测自测层被
      #   强制绿（m1）或删掉探针（m2）时它一字不变 ⇒ 把结论写进输出 = 在没有证据处盖章。
      echo "  [INFO] S1 守卫自测 rc=0（守卫对 6 类输入有反应；自测层是否可静默不在本行证明范围）"
    else
      echo "  [WARN] S1 守卫负向验证失败——守卫可能已恒绿或恒红，详见 $SURFACE_SELFTEST_LOG"
      cat "$SURFACE_SELFTEST_LOG"
    fi
  fi
fi

# ---------- 约定层守卫：真源 → 出口对账（S4 · 2026-10-21 起接）----------
# 定性：**约定层守卫，非门禁**（与 S1 同级）。
# ★ 为什么要单独一道（2026-10-21 实测逼出来的）：
#   S1 的 MAKER_SOURCES 是**硬编码 9 个文件** ⇒ 第 10 个真源出现时它天然看不见。
#   实测：training_kb_content_1..4 + training_few_shot_library 共 **1279 代码行**
#   从未进入 S1 视野 ⇒ **守卫的判据集合本身静默腐化，且腐化时零输出**。
#   S4 判据对象是**关系**（真源是否至少有一条出口通向 prompt 或产品面），
#   且真源**自动发现** ⇒ 新增真源未登记即报红（防清单腐化）。
#   分工：S1 量「判据语言词频」· S4 验「真源→出口关系」。两道都要跑。
echo "--> 约定层守卫: 真源→出口对账（S4，WARN 级，2026-10-21 起接）"
# 结论进报告用（**不进 pass/fail 计数**）。
SOURCE_EXIT_VERDICT="SKIP"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3/ python，跳过真源出口守卫"
  echo "SKIP: (NOT EXECUTED) python not available" > "$SOURCE_EXIT_LOG"
elif [ ! -f "$ROOT/tool/source_exit_baseline.json" ]; then
  echo "  [WARN] 基线缺失（tool/source_exit_baseline.json），跳过"
  echo "SKIP: (NOT EXECUTED) baseline missing" > "$SOURCE_EXIT_LOG"
else
  if "$PY_BIN" scripts/check_source_exit.py --baseline tool/source_exit_baseline.json > "$SOURCE_EXIT_LOG" 2>&1; then
    SOURCE_EXIT_VERDICT="PASS"
    echo "  [PASS] 真源→出口关系自洽（全部登记在册）"
  else
    SOURCE_EXIT_VERDICT="WARN"
    echo "  [WARN] 真源出口断裂 / 新真源未登记 / 基线腐烂——当场处置，详见 $SOURCE_EXIT_LOG"
    cat "$SOURCE_EXIT_LOG"
  fi
fi

# ---------- 约定层守卫：证据链判据自测（S5 · 2026-10-25 起接，WARN 级）----------
#
# 【为什么必须挂进来】`_selftest_gate_evidence.py` 在第 1–4 笔期间只能**手工跑**。
#   「有自测」与「自测会在交付前自动跑」是两件事 —— 不挂载的探针等于零覆盖，
#   而它测的是「35 条负向探针 + 清单自断言是否仍全部符合预期」。判据坏掉时门禁照样全绿，
#   所以这层自测一旦静默，整套证据链就退回「不可证伪」。
#   ⚠️ 边界（别把这句读大）：元探针 S7/S8 **只覆盖 P1**，P2–P5 与自测层自身都没有元探针。
#
# 【为什么是 WARN 不是 FAIL】它是**元判据**：测的是判据本身，不是产品。
#   让它阻断收尾，会让「自测脚本自己的 bug」挡住产品交付 —— 与 S1/S4 同级处理。
#   但**必须喊出来且必须进报告**（见报告「详细日志」段）：静默的 WARN 等于没跑。
#
# 【为什么不挂快道（gate-fast.sh）】**不是漏了，是决定**：快道是 pre-commit 用的，
#   预算约 17 s；这套探针要起 30+ 次 bash 子进程（本机单次 fork 约 75-90 ms），
#   会显著拖长 every-commit 的等待。快道本来也不跑门禁 6（P4a/P4b 的另一半），
#   挂一半的自测比不挂更容易被误读成「已经覆盖了」。**别顺手补全。**
#
# 【归因】WARN 行以 `[WARN]` 开头且带脚本路径，与门禁的 `[FAIL] P<n>` 不同前缀
#   ⇒ 不会污染门禁 2 的单点归因判据（`grep -c '\[FAIL\] P1'`）。
echo "--> 约定层守卫: 证据链判据自测（S5，WARN 级，2026-10-25 起接）"
SELFTEST_EVID_VERDICT="SKIP"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3 / python，跳过证据链判据自测"
  echo "SKIP: (NOT EXECUTED) python not available" > "$SELFTEST_EVID_LOG"
elif [ ! -f "$ROOT/scripts/_selftest_gate_evidence.py" ]; then
  echo "  [WARN] 自测脚本缺失（scripts/_selftest_gate_evidence.py），跳过"
  echo "SKIP: (NOT EXECUTED) selftest script missing" > "$SELFTEST_EVID_LOG"
else
  "$PY_BIN" scripts/_selftest_gate_evidence.py > "$SELFTEST_EVID_LOG" 2>&1
  SELFTEST_EVID_RC=$?
  if [ "$SELFTEST_EVID_RC" = "0" ]; then
    SELFTEST_EVID_VERDICT="PASS"          # ← 变量不动：`:1121` 汇总行读它，表达的是 rc 判定
    # ★★ 前缀是 `[INFO]` 而不是 `[PASS]`（2026-10-25 改判，主理人裁定 + 独立复核机器侧核查）：
    #   ① `[PASS]` 在全套判据里的既定含义是「**该道判据判定通过并计入 tally**」
    #      （见本文件 `:252` 的 `emit "[PASS] $name"`）。而本层**不计入二十二道、也不阻断**。
    #      两个语义共用一个前缀 —— 这**就是**「措辞过度断言」的生成机制：
    #      不是这次写错，是那个前缀一直在邀请人这么写。
    #   ② 机器侧核查：全仓没有任何脚本用 `grep` 统计 `[PASS]` 行；
    #      `SELFTEST_EVID_VERDICT` 只有 `:1037` 赋值、`:1121` 读取 ⇒ 改前缀零连带风险。
    # ★ 断言只保留**可观测**的一件事：rc=0。不陈述「判据已通过元探针验证」那种结论。
    #   依据：变异审计 m10/m17 实测——自测层被强制绿、或某条探针被删掉时，
    #   上一版那行输出**一字不变**。把结论写进输出，就是在没有证据的地方盖了章。
    echo "  [INFO] 证据链判据自测 rc=0（元探针 S7/S8 仅覆盖 P1，不构成「非恒绿」证明）"
    # ★ 覆盖面边界必须自己说出来（别指望读者去翻脚本）：
    echo "         覆盖面边界：S7/S8 元探针**只覆盖 P1**（ev_p1_summary），能抓的是「P1 单点恒绿 /"
    echo "         单点恒红」；P2/P3/P4a/P4b/P5 **没有**对应元探针。"
    echo "         自测层自身的兜底是脚本内 _probe_can_report_failure() 哨兵（probe() 恒真 ⇒ rc=1）；"
    echo "         残余风险由此降级为「**必须同时改坏 probe() 与哨兵**才会静默」，见脚本头部 R2。"
  elif [ "$SELFTEST_EVID_RC" = "2" ]; then
    # ★ rc=2 = **没跑**（T-20261220-02）。它与「判据退化」是两件不同的事，必须分开喊：
    #   退化 ⇒ 判据坏了；没跑 ⇒ 判据**本轮零覆盖**。旧写法把两者压进同一行
    #   「自测失败」，CI run 50420810391 上就是这样：bash 找不到 ⇒ 裸 traceback ⇒
    #   一行 WARN ⇒ 门禁全绿，而证据链的元层**从未真正跑过**。
    #   ⚠️ 为什么仍是 WARN 不是 FAIL：约定层守卫按设计不阻断产品交付（见本节开头），
    #      把它升成 FAIL 等于新增断道判据，属判据面决策，得舰长批。这里的义务是
    #      **不许让它看起来像通过**——所以打的是「未执行」而不是「失败 / 通过」。
    SELFTEST_EVID_VERDICT="NOTRUN"
    echo "  [WARN] 证据链判据自测**未执行**（rc=2）：本机/CI 找不到 bash 也找不到 sh"
    echo "         ⇒ 判据层本轮**零覆盖**。这是「没跑」，既不许当通过，也不许读成「判据退化」。"
    echo "         CI 侧根因已实证（run 50420810391）：S2l 探针用 PATH=<空目录> 起子进程，"
    echo "         POSIX 上 bash 按**子进程** env 的 PATH 解析 argv[0] ⇒ 旧写法直接 FileNotFoundError。"
    echo "         现写法解析 bash 绝对路径；仍报这一行 ⇒ runner 真的没有 bash（ubuntu 自带 /bin/bash）。"
    tail -n 20 "$SELFTEST_EVID_LOG"
  else
    SELFTEST_EVID_VERDICT="WARN"
    # 各类失败分开喊，因为它们的处置完全不同（不得共用同一个输出位置）：
    echo "  [WARN] 证据链判据自测失败——详见 $SELFTEST_EVID_LOG"
    echo "         可能是：① 某条判据退化（恒绿/恒红/归因错）② 清单自断言不通过（有人"
    echo "         增删探针但没同笔改 EXPECTED_PROBE_*）③ 脚本自身报错"
    echo "         ④ 哨兵报警（probe() 已不能报告失败 ⇒ 本次「全绿」无意义）。"
    echo "         四种都不许当「测试挂了」略过：除 ③ 外都意味着判据层已不可信。"
    tail -n 20 "$SELFTEST_EVID_LOG"
  fi
fi

# ---------- 约定层守卫：记忆准入（S6 · 2026-11-26 起接，WARN 级）----------
#
# 【为什么必须挂进来】`check_memory_admission.py` 建成后只能**手工跑**。
#   「有闸」与「闸会在交付前自动落」是两件事 —— 不挂载的判据等于零覆盖。
#   本项目已实测过一次代价：用户级记忆从 2614 字符长回 22863（+775%），
#   其中 306 行是过期数字沿革，导致跨会话反复引用失效读数（`DECISIONS §4-580`）。
#   记忆包是「活文档」，没有机器闸就一定重新膨胀。
#
# 【为什么是 WARN 不是 FAIL】与 S5 同理：它守的是**协作者的记忆包**，
#   不是产品。让它阻断交付，会让「我的记忆写超了」挡住产品上线。
#   但**必须喊出来且必须进报告**：静默的 WARN 等于没跑。
#
# 【为什么可以「不判」】记忆文件在用户目录（仓外），干净 clone / CI 上没有。
#   ⇒ 读不到就 SKIP，**不许**当成 PASS，也不许 FAIL（那是环境差异不是缺陷）。
#   这条边界写在判据自己的输出里，不靠读者去猜。
#
# 【归因】前缀 `[WARN] 记忆准入` 且不带 `[FAIL] P<n>` ⇒ 不污染门禁 2 的单点归因。
echo "--> 约定层守卫: 记忆准入（S6，WARN 级，2026-11-26 起接）"
MEMORY_ADMISSION_VERDICT="SKIP"
MEM_SCRIPT="$ROOT/../.ai/tools/check_memory_admission.py"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3 / python，跳过记忆准入守卫"
  echo "SKIP: (NOT EXECUTED) python not available" > "$MEMORY_ADMISSION_LOG"
elif [ ! -f "$MEM_SCRIPT" ]; then
  echo "  [SKIP] 记忆准入判据不在（$MEM_SCRIPT）——台账仓未挂载时属正常，非漂移"
  echo "SKIP: (NOT EXECUTED) check_memory_admission.py not found" > "$MEMORY_ADMISSION_LOG"
else
  # --strict：有硬伤即 rc=1。判据自身失败（rc=2）也归 WARN，不当 SKIP ——
  #   空扫等于没检查（与门禁 11 的 G1 同族纪律）。
  if "$PY_BIN" "$MEM_SCRIPT" --strict > "$MEMORY_ADMISSION_LOG" 2>&1; then
    MEMORY_ADMISSION_VERDICT="PASS"
    echo "  [INFO] 记忆准入 rc=0（只证明本次检查无硬伤，不证明记忆内容长期有效）"
    sed -n 's/^  体量：/         体量：/p' "$MEMORY_ADMISSION_LOG" | head -n 2
  else
    MEMORY_ADMISSION_VERDICT="WARN"
    echo "  [WARN] 记忆准入失败——详见 $MEMORY_ADMISSION_LOG"
    echo "         处置：按判据逐条修（E1 压缩 / E2 补「去哪跑」/ W1 并列日期改一句结论）"
    echo "         命令：python .ai/tools/check_memory_admission.py --strict"
    tail -n 12 "$MEMORY_ADMISSION_LOG"
  fi
fi

# ---------- 约定层守卫：锚点可核验（S7 · 2026-12-04 起接，WARN 级）----------
#
# 背景（三次误判的机器执行点）：
#   2026-12-04 一天内出现 3 次 R-027 射程判错，共同点是「规则定义四处都在、措辞一致，
#   我一次都没去查原文」。补「第三视角审查者」不解决 —— 它同样要「去查」，会同样漏；
#   且 2026-11-22 扩展方案稿 §三 已裁定「不建个体、建关卡」（实测：关卡救场、加人没救场）。
#
# 【四问准入】
#   ① 量什么 = 报批稿与判定留痕表里每一个「文件:行」锚点，逐个核验：
#       文件可定位 / 行号在界 / 给了内容指纹则必须真在该行；
#   ② 上限 = **待处置锚点数必须 = 0**（容差 0，新增一个编造锚点即报红）；
#   ③ 真源 = 文件系统本身（四仓索引：仓根顶层 + .ai/ + yuesheng-flutter/ + .trae/）
#       + 判定域 = `.ai/AUDIT-LOG.md` + `.ai/reports/*报批稿*.md`；
#   ④ 接不接 = 接，**约定层 WARN 级**（不计道次、不阻断收尾），理由见下。
#
# 【为什么是 WARN 不是 FAIL（第 21 道）】与 S5/S6 同理：它守的是**台账里的引文可信度**，
#   不是产品。让它阻断产品交付，会让「某份三个月前的报批稿里一个锚点行号漂了」挡住上线。
#   但**必须喊出来且必须进报告**：静默的 WARN 等于没跑。
#   ★ 升阻断须舰长另裁 —— 加道 = 改门禁语义 = R-027 面二。
#
# 【为什么可以「不判」】判据在台账仓 `.ai/tools/`，干净 clone / CI 上没有。
#   ⇒ 读不到就 SKIP，**不许**当成 PASS，也不许 FAIL（那是环境差异不是缺陷）。
#   ★ 判据自身失败（rc=2，如基线缺失）归 **WARN 不当 SKIP** —— 空扫等于没检查。
#
# 【归因】前缀 `[WARN] 锚点可核验` 且不带 `[FAIL] P<n>` ⇒ 不污染门禁 2 的单点归因。
#
# 【口径① 的诚实边界（必须一起读）】
#   `--baseline` 让它只判**新增/变更**锚点，存量按内容指纹登记豁免。
#   ⇒ `待处置 = 0` 只说明**没有新增不可核验锚点**，**不说明存量是对的**；
#   存量还剩多少以 `anchor_baseline.json` 的 count 为准（本文不复述该数字）。
#   它们是已知债，不是已清偿。基线重生成时**勿**把新发现项顺手写进来 ——
#   那正是本守卫要拦的行为（基线文件 `_note` 已写死此句）。
echo "--> 约定层守卫: 锚点可核验（S7，WARN 级，2026-12-04 起接）"
ANCHOR_VERIFY_VERDICT="SKIP"
ANCHOR_SCRIPT="$ROOT/../.ai/tools/check_anchor_verifiable.py"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3 / python，跳过锚点可核验守卫"
  echo "SKIP: (NOT EXECUTED) python not available" > "$ANCHOR_VERIFY_LOG"
elif [ ! -f "$ANCHOR_SCRIPT" ]; then
  echo "  [SKIP] 锚点可核验判据不在（$ANCHOR_SCRIPT）——台账仓未挂载时属正常，非漂移"
  echo "SKIP: (NOT EXECUTED) check_anchor_verifiable.py not found" > "$ANCHOR_VERIFY_LOG"
else
  # --scope reports --baseline：口径①（存量按指纹豁免，只判增量）。
  #   判据自身失败（rc=2，如基线缺失）也归 WARN，不当 SKIP —— 空扫等于没检查。
  if "$PY_BIN" "$ANCHOR_SCRIPT" --scope reports --baseline > "$ANCHOR_VERIFY_LOG" 2>&1; then
    ANCHOR_VERIFY_VERDICT="PASS"
    # ★ 2026-12-04 批4：此处原先每次都 echo 一句写死存量数字的 INFO，已按舰长口径删除
    #   （存量账看 anchor_baseline.json 的 count，本文不复述）。
    #   下面 sed 打的是守卫**当次实测**的读数（真值），不写死任何数字。
    sed -n 's/^  ★ 待处置/         待处置/p;s/^  ⏸ 基线豁免/         存量豁免/p' "$ANCHOR_VERIFY_LOG"
  else
    ANCHOR_VERIFY_VERDICT="WARN"
    echo "  [WARN] 锚点可核验失败——详见 $ANCHOR_VERIFY_LOG"
    echo "         处置：给该行补「文件:行「首几字」」的真锚点，或确认它不是锚点则加 【锚点不核验】"
    echo "         命令：python .ai/tools/check_anchor_verifiable.py --scope reports --baseline"
    tail -n 12 "$ANCHOR_VERIFY_LOG"
  fi
fi

# ---------- 约定层守卫：判据体不得内嵌盲判样本（S8 · 2026-12-22 起接，WARN 级）----------
#
# 【为什么必须挂进来】`check_criteria_no_embedded_sample.py` 建成后只能**手工跑**（S1 落码当批）。
#   它守的是**判据的独立性**：判据体里若逐字含某条盲判样本的整句，该样本的读数就是
#   「判据对着样本自答」，是循环证明 —— 这种读数会反过来污染「判据改好没改好」的结论。
#   与 S6/S7 同一条病根：不挂载的判据等于零覆盖。
#
# 【为什么是 WARN 不是 FAIL（第 23 道）】与前六项同理：它守的是**判据/样本库的卫生**，
#   不是产品行为。让它挡住产品交付，代价与收益不对称。
#   但**必须喊出来且必须进报告**：静默的 WARN 等于没跑。
#   ★ 升阻断须舰长另裁 —— 加道 = 改门禁语义 = R-027 面二。**舰长 2026-12-22 裁定：只挂 WARN 层。**
#
# 【为什么不适用跨仓 SKIP】判据在本仓 `tool/`（不像 S6/S7 在 `.ai/tools/`）。
#   ⇒ 脚本缺失**不是**「台账仓未挂载」的正常态，而是接线漂移 ⇒ 报 WARN 不报 SKIP。
#   python 缺失则照 S6/S7 记 SKIP（那是环境差异，不是缺陷）。
#
# 【判据自身失败（rc=2：样本面/源面找不到）】归 WARN 不当 SKIP —— 空扫等于没检查。
#
# 【口径边界（必须一起读）】默认档只报**新增**（已裁定保留的 2 条走白名单、无行号签名）；
#   `--strict` 是零容忍终局模式，**不在此处跑**（会让存量 2 条直接把报告刷红）。
#   ⇒ 本守卫「PASS」只说明没有新增，不说明存量 2 条是对的。
#
# 【归因】前缀 `[WARN] 判据内嵌样本` 且不带 `[FAIL] P<n>` ⇒ 不污染门禁 2 的单点归因。
echo "--> 约定层守卫: 判据体内嵌样本（S8，WARN 级，2026-12-22 起接）"
CRITERIA_GUARD_VERDICT="SKIP"
CRITERIA_GUARD_SCRIPT="$ROOT/tool/check_criteria_no_embedded_sample.py"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3 / python，跳过判据内嵌样本守卫"
  echo "SKIP: (NOT EXECUTED) python not available" > "$CRITERIA_GUARD_LOG"
elif [ ! -f "$CRITERIA_GUARD_SCRIPT" ]; then
  CRITERIA_GUARD_VERDICT="WARN"
  echo "  [WARN] 判据内嵌样本守卫脚本不在（$CRITERIA_GUARD_SCRIPT）——接线漂移，不是环境差异"
  echo "WARN: (MISSING) check_criteria_no_embedded_sample.py not found" > "$CRITERIA_GUARD_LOG"
else
  if "$PY_BIN" "$CRITERIA_GUARD_SCRIPT" > "$CRITERIA_GUARD_LOG" 2>&1; then
    CRITERIA_GUARD_VERDICT="PASS"
    echo "  [INFO] 判据内嵌样本 rc=0（只证明本次无**新增**内嵌样本，不证明存量 2 条是对的）"
    sed -n 's/^\[OK\]/         /p' "$CRITERIA_GUARD_LOG" | head -n 1
  else
    CRITERIA_GUARD_VERDICT="WARN"
    echo "  [WARN] 判据内嵌样本失败——详见 $CRITERIA_GUARD_LOG"
    echo "         处置：把该逐字句从判据体移出（改判据措辞或换样本），或移出盲判样本池（见 .ai 排除清单）"
    echo "         命令：python tool/check_criteria_no_embedded_sample.py（--strict 为零容忍终局）"
    tail -n 12 "$CRITERIA_GUARD_LOG"
  fi
fi

# ---------- 约定层守卫：层依赖方向契约 v1（S9 · 2026-12-22 舰长批「可以」起接，WARN 级）----------
#
# 【为什么挂进来】尺子（`scripts/check_layer_direction.py` + `.ai/adr/0026-层依赖方向契约-v1.md`）
#   建成后只能**手工跑**；不挂载的判据等于零覆盖（同 S6/S7/S8 的病根）。
#   它守的是**层依赖方向**：`lib/` 下 import/export 不得指向 ADR-0026 §2 允许矩阵之外的上层。
#
# 【为什么是 WARN 不是加道】与前七项同理：它守的是**代码结构的卫生**，不是产品行为；
#   且存量已有违例（首批 35 组 / 45 条，见基线文件；基线豁免、零业务改动）⇒ 让它挡住产品交付不对称。
#   但**必须喊出来且必须进报告**：静默的 WARN 等于没跑。
#   ★ 升阻断须舰长另裁 —— 加道 = 改门禁语义 = R-027 面二。**舰长 2026-12-22 裁定：只挂 WARN 层。**
#
# 【为什么不适用跨仓 SKIP】判据与基线都在本仓（`scripts/` + `tool/`，不像 S6/S7 在 `.ai/tools/`）。
#   ⇒ 脚本缺失**不是**「台账仓未挂载」的正常态，而是接线漂移 ⇒ 报 WARN 不报 SKIP。
#   python 缺失则照 S6/S7/S8 记 SKIP（环境差异，不是缺陷）。
#
# 【判据自身失败（rc=2：lib 缺 / 0 个 dart 文件 / 0 条 import 行 / 基线缺失或坏 / 未登记新层）】
#   归 WARN 不当 SKIP —— 空扫等于没检查（fail-closed）。
#
# 【口径边界（必须一起读）】默认档只卡**基线外新增**（棘轮：新组或条数超基线 ⇒ rc=1；减少不报错）；
#   存量违例走 `tool/layer_direction_baseline.json` 豁免（首批 35 组 / 45 条）。
#   ⇒ 本守卫「PASS」只说明没有基线外新增，不说明存量违例是对的。
#   v1 只扫 `lib/` 下 `import`/`export` 的首个 URI（相对路径按 Dart URI 语义在 lib 根钳制；
#   `package:writingcoach/` 映射到 `lib/`；`dart:` 与其它包不计；同层不计）。
#
# 【归因】前缀 `[WARN] 层依赖方向` 且不带 `[FAIL] P<n>` ⇒ 不污染门禁 2 的单点归因。
echo "--> 约定层守卫: 层依赖方向契约 v1（S9，WARN 级，2026-12-22 起接）"
LAYER_DIR_VERDICT="SKIP"
LAYER_DIR_SCRIPT="$ROOT/scripts/check_layer_direction.py"
if [ -z "$PY_BIN" ]; then
  echo "  [WARN] 未找到 python3 / python，跳过层依赖方向契约守卫"
  echo "SKIP: (NOT EXECUTED) python not available" > "$LAYER_DIR_LOG"
elif [ ! -f "$LAYER_DIR_SCRIPT" ]; then
  LAYER_DIR_VERDICT="WARN"
  echo "  [WARN] 层依赖方向契约脚本不在（$LAYER_DIR_SCRIPT）——接线漂移，不是环境差异"
  echo "WARN: (MISSING) check_layer_direction.py not found" > "$LAYER_DIR_LOG"
else
  if "$PY_BIN" "$LAYER_DIR_SCRIPT" > "$LAYER_DIR_LOG" 2>&1; then
    LAYER_DIR_VERDICT="PASS"
    echo "  [INFO] 层依赖方向契约 rc=0（只证明本次无**基线外新增**违例，不证明基线内的存量条目是对的）"
    sed -n 's/^\[层依赖方向\] /         /p' "$LAYER_DIR_LOG" | head -n 1
    sed -n 's/^  基线：/         基线：/p' "$LAYER_DIR_LOG" | head -n 1
  else
    _ld_rc=$?
    LAYER_DIR_VERDICT="WARN"
    if [ "$_ld_rc" -eq 2 ]; then
      echo "  [WARN] 层依赖方向契约不可判定（rc=2，fail-closed）——详见 $LAYER_DIR_LOG"
      echo "         处置：核 lib/ 是否在、基线 tool/layer_direction_baseline.json 是否可读、是否出现未登记的新层"
    else
      echo "  [WARN] 层依赖方向契约有基线外新增违例（rc=$_ld_rc）——详见 $LAYER_DIR_LOG"
      echo "         处置：把反向依赖改掉；确属合理的新存量须另批改 .ai/adr/0026 §2 / MATRIX + tool/layer_direction_baseline.json"
    fi
    echo "         命令：python scripts/check_layer_direction.py（--list 逐条；--selftest 自测；--print-matrix 矩阵）"
    tail -n 20 "$LAYER_DIR_LOG"
  fi
fi

# ---------- 汇总报告 ----------
#
# 判定一律以**退出码**为准（2026-09-03 实证）：旧版对循环依赖用
# `grep -q 'OK:'` 判定，而脚本在 lib 找不到时打印的是 `SKIP:`，
# 于是同一份日志里「汇总 6 通过 / 0 失败」却显示「循环依赖 FAIL」——
# 报告自相矛盾，且掩盖了门禁其实没跑的事实。
# 口诀：**报告里的一切判定都要回到退出码，别二次解读日志文本。**
verdict() {
  case "$1" in
    0) printf 'PASS' ;;
    SKIP) printf 'SKIP' ;;
    "SKIP-按需") printf '按需跳过' ;;
    *) printf 'FAIL' ;;
  esac
}

# 按需跳过名单（2026-12-09 舰长批「八道降为按需」）：单独占一个数、单列名单，
# 绝不并进 pass/degraded，也绝不允许汇总呈现成「22/22 全绿」。
# ★ 不用 `IFS='、'; echo "${arr[*]}"` 拼接：本仓 MSYS bash 的 IFS 多字节分隔符
#   只插入首字节（实测 、=E3 80 81 被截成 E3），名单分隔符会写成乱码。
#   改用循环 `+=` 逐段拼接，字符串拼接不经 IFS，UTF-8 字节原样保留。
ONDEMAND_SKIP_LIST=""
for _skip_name in "${ONDEMAND_SKIP_NAMES[@]:-}"; do
  [ -z "$_skip_name" ] && continue
  [ -n "$ONDEMAND_SKIP_LIST" ] && ONDEMAND_SKIP_LIST+="、"
  ONDEMAND_SKIP_LIST+="$_skip_name"
done
[ -z "$ONDEMAND_SKIP_LIST" ] && ONDEMAND_SKIP_LIST="无"

# 顶部 DEGRADED 横幅：任一 SKIP 门禁都必须在报告最显眼处点名，
# 防止「跳过」被埋在表格里、而汇总行仍写着「全绿」。
DEGRADED_BANNER=""
if [ "$degraded" -gt 0 ]; then
  DEGRADED_BANNER="> ⚠️ **DEGRADED: ${degraded} 门未真正执行**（见下表 SKIP 项）——\
报告**不可**视为全绿；请补齐环境后重跑。

"
fi

cat > "$REPORT" <<EOF
# 二十二道门禁报告

${DEGRADED_BANNER}- 时间: $(date '+%Y-%m-%d %H:%M:%S')
- 项目: yuesheng-flutter

| 门禁 | 结果 |
|------|------|
| 格式校验 (dart format) | $(verdict "${RC_FORMAT:-SKIP}") |
| 静态分析 (analyze lib+integration_test+tool+test) | $(verdict "${RC_ANALYZE:-SKIP}") |
| 单元测试 (flutter test) | $(verdict "${RC_TEST:-SKIP}") |
| 循环依赖扫描 | $(verdict "${RC_CIRCULAR:-SKIP}") |
| 安全/密钥扫描 | $(verdict "${RC_SECRETS:-SKIP}") |
| R-019 函数行数（只卡新增） | $(verdict "${RC_R019:-SKIP}") |
| 覆盖率检查 | $(verdict "${RC_COVERAGE:-SKIP}") |
| Prompt 反模式（只卡新增） | $(verdict "${RC_PROMPT:-SKIP}") |
| 内容元数据（--strict） | $(verdict "${RC_META:-SKIP}") |
| 交互回归（仅 P0） | $(verdict "${RC_INTERACTION:-SKIP}") |
| 伪拆分形态（只卡新增） | $(verdict "${RC_SPLIT:-SKIP}") |
| A 类豁免准入（只卡新增） | $(verdict "${RC_ACLASS:-SKIP}") |
| Skill 公共库链接 | $(verdict "${RC_SKILLS_LINKS:-SKIP}") |
| extension 单块行数（只卡新增） | $(verdict "${RC_EXTENSION_SHAPE:-SKIP}") |
| flag 契约同步 | $(verdict "${RC_FLAG_CONTRACT:-SKIP}") |
| ADR 悬空引用 | $(verdict "${RC_ADR_DANGLING:-SKIP}") |
| hook 副本同步 | $(verdict "${RC_HOOK_SYNC:-SKIP}") |
| 台账新鲜度 | $(verdict "${RC_LEDGER_FRESH:-SKIP}") |
| Prompt 体积红线（ADR-0003 判据 9） | $(verdict "${RC_PROMPT_VOLUME:-SKIP}") |
| L0-b 分片外依赖静态审计（C 册 §4.E4） | $(verdict "${RC_L0B:-SKIP}") |
| 结构声明闸·判据-消费（check A；R-027 升阻断） | $(verdict "${RC_STRUCT_CONSUMPTION:-SKIP}") |
| 结构声明闸·不可逆声明（check B；R-027 升阻断） | $(verdict "${RC_STRUCT_IRREVERSIBLE:-SKIP}") |

汇总: ${pass} 通过 / ${fail} 失败 / ${degraded} 未执行（SKIP） / 按需跳过 ${ondemand_skip} 道（${ONDEMAND_SKIP_LIST}）

> 按需跳过 = 本轮改动面未命中该道触发谓词，**未执行、不计入通过**；不是 PASS，也不是环境缺失 SKIP。
> 名单：${ONDEMAND_SKIP_LIST}。全量判定以收尾道为准，按需跳过的道次在命中对应改动面时须回跑。

## 约定层守卫（WARN 级 · **不计入**上方二十二道 · 不阻断收尾）

| 守卫 | 结果 | 日志 |
|:--|:--|:--|
| DB 列活性（只报新增死列） | ${WIRING_VERDICT} | outputs/gate/wiring.txt |
| S1 诊断链字段三级贯通 | ${SURFACE_VERDICT} | outputs/gate/surface_visibility.txt |
| S4 真源→出口对账 | ${SOURCE_EXIT_VERDICT} | outputs/gate/source_exit.txt |
| S5 证据链判据自测 | ${SELFTEST_EVID_VERDICT} | outputs/gate/selftest_gate_evidence.txt |
| S6 记忆准入（用户级记忆包） | ${MEMORY_ADMISSION_VERDICT} | outputs/gate/memory_admission.txt |
| S7 锚点可核验（报批稿引文真伪） | ${ANCHOR_VERIFY_VERDICT} | outputs/gate/anchor_verify.txt |
| S8 判据体内嵌盲判样本（只报新增） | ${CRITERIA_GUARD_VERDICT} | outputs/gate/criteria_guard.txt |
| S9 层依赖方向契约 v1（只报基线外新增） | ${LAYER_DIR_VERDICT} | outputs/gate/layer_direction.txt |

> 这 8 项**不是**二十二道之一，**不进**上方「汇总」的 pass/fail/SKIP 计数。
> 「不进道数」不等于「不用看」：任一「WARN」都表示对应守卫当场要处置（补读侧 / 登记豁免 / 查判据是否退化）。
> 「SKIP」表示**未真正执行**（缺 python 或基线），与门禁道数里的 SKIP 同义。
>
> 沿革（2026-11-08 修）：本报告此前「详细日志」只列了 DB 列活性 与 S5 两项，
> **S1 与 S4 完全不可见** ⇒ 报告写着「19 通过」、读者无从知道另外两道守卫红没红。
> 该缺陷在「§一.214 六⑵」登记为「既有真缺陷」，本次补成一张表并给三项补上结论变量。
> **本次只改呈现，未改任何判定与计数**：新增的 3 个「*_VERDICT」变量不参与 pass/fail/SKIP 计算。
> ★ 说明文字里**禁止使用反引号**：本段落落在未加引号的 heredoc（EOF 无引号）内，
>   反引号会被 bash 当命令替换执行 ⇒ 术语被吞成空、同时打出 command not found
>   （2026-11-08 实测：6 处反引号 ⇒ 报告缺字 + 6 条报错）。强调一律用「」。

## 详细日志
- 格式: outputs/gate/format.txt
- 静态分析: outputs/gate/typecheck.txt
- 测试: outputs/gate/test-$GATE_RUN_ID.txt
- 循环依赖: outputs/gate/circular.txt
- 安全扫描: outputs/gate/security.txt
- R-019 函数行数: outputs/gate/r019.txt
- 覆盖率: outputs/gate/coverage.txt
- Prompt 反模式: outputs/gate/prompt_lint.txt
- 内容元数据: outputs/gate/content_metadata.txt
- 交互回归: outputs/gate/interaction.txt
- 伪拆分形态: outputs/gate/split_shape.txt
- A 类豁免准入: outputs/gate/a_class_exemption.txt
- Skill 公共库链接: outputs/gate/skills_links.txt
- extension 单块行数: outputs/gate/extension_shape.txt
- flag 契约同步: outputs/gate/flag_contract.txt
- ADR 悬空引用: outputs/gate/adr_dangling.txt
- hook 副本同步: outputs/gate/hook_sync.txt
- 台账新鲜度: outputs/gate/ledger_freshness.txt
- Prompt 体积红线: outputs/gate/prompt_volume.txt
- pins 派生复现臂（门禁 18 尾部 · T-20261204-18）: outputs/gate/pins_check.txt
- L0-b 分片外依赖静态审计: outputs/gate/l0b.txt
- 结构声明闸·判据-消费（门禁 20/22）: outputs/gate/structure_criterion_consumption.txt
- 结构声明闸·不可逆声明（门禁 21/22）: outputs/gate/structure_irreversible_fields.txt
- 约定层守卫·DB 列活性（WARN 级，不计道数）: outputs/gate/wiring.txt — 结果: ${WIRING_VERDICT}
- 约定层守卫·S1 诊断链字段三级贯通（WARN 级，不计道数）: outputs/gate/surface_visibility.txt — 结果: ${SURFACE_VERDICT}
- 约定层守卫·S4 真源→出口对账（WARN 级，不计道数）: outputs/gate/source_exit.txt — 结果: ${SOURCE_EXIT_VERDICT}
- 约定层守卫·证据链判据自测（WARN 级，不计道数）: outputs/gate/selftest_gate_evidence.txt — 结果: ${SELFTEST_EVID_VERDICT}
EOF

# ---------- G0 失败现场留存（归档段 · 记录装置，永不参与判定）----------
# 口径（报批稿 §1.1–§1.5）：fail>0 或 degraded>0 才归档；rc=0 一律不建目录。
# 本段任何失败只打 [WARN] / || true：不改 pass/fail/degraded 计数，不改末尾退出码表达式。
PRUNE_FAIL_KEEP=20
G0_FAIL_DIR=""
G0_FILES_TSV=""
G0_FILES_BODY=""

if [ "$fail" -gt 0 ] || [ "$degraded" -gt 0 ]; then
  G0_FAIL_DIR="$OUT_DIR/fails/$GATE_RUN_ID"
  G0_FILES_TSV="$G0_FAIL_DIR/.g0_files.tsv"
  mkdir -p "$G0_FAIL_DIR" 2>/dev/null || { echo "  [WARN] 归档目录创建失败（不影响门禁结论）: $G0_FAIL_DIR"; G0_FAIL_DIR=""; G0_FILES_TSV=""; }
fi

g0_archive_one() {
  local src="$1"
  [ -n "$G0_FAIL_DIR" ] || return 0
  [ -f "$src" ] || return 0
  local name bytes lines truncated dest
  name="$(basename "$src")"
  bytes=$(wc -c < "$src" 2>/dev/null || echo 0)
  [ -n "$bytes" ] || bytes=0
  dest="$G0_FAIL_DIR/$name"
  truncated=0
  if [ "$bytes" -gt 4194304 ]; then
    lines=$(wc -l < "$src" 2>/dev/null || echo 0)
    { head -n 200 "$src"
      printf '[G0] 截断：原件 %s 字节 / %s 行；本文件仅存首 200 行与末 3000 行\n' "$bytes" "$lines"
      tail -n 3000 "$src"
    } > "$dest" 2>/dev/null || { echo "  [WARN] 归档复制失败（不影响门禁结论）: $name"; rm -f "$dest" 2>/dev/null || true; return 0; }
    truncated=1
  else
    cp "$src" "$dest" 2>/dev/null || { echo "  [WARN] 归档复制失败（不影响门禁结论）: $name"; rm -f "$dest" 2>/dev/null || true; return 0; }
  fi
  G0_FILES_BODY="${G0_FILES_BODY}${name}|${bytes}|${truncated}
"
}

if [ -n "$G0_FAIL_DIR" ]; then
  # 只归档本轮写过的日志，是防「陈旧日志被当本轮红因」：按需跳过的门本轮不写日志，
  # 目录里那份同名旧文本不能混进 fails/<本轮>/。mtime 口径 = ≥ GATE_RUN_START_TS（秒级，
  # 复用脚本已有起跑时刻，不再新起 date）；test-*.txt 再按 run id 双保险只留本轮那一个。
  _g0=""
  for _g0 in "$OUT_DIR"/*.txt; do
    [ -f "$_g0" ] || continue
    _g0_base="$(basename "$_g0")"
    case "$_g0_base" in
      test-*.txt) [ "$_g0_base" = "$(basename "$TEST_LOG")" ] || continue ;;
    esac
    _g0_mt=$(stat -c %Y "$_g0" 2>/dev/null || echo 0)
    [ "$_g0_mt" -ge "$GATE_RUN_START_TS" ] || continue
    g0_archive_one "$_g0"
  done
  g0_archive_one "$REPORT"
  printf '%s' "$G0_FILES_BODY" > "$G0_FILES_TSV" 2>/dev/null || echo "  [WARN] 归档清单落盘失败（不影响门禁结论）"

  G0_TS="$(date '+%Y-%m-%dT%H:%M:%S%z')"
  G0_RC=1
  [ "$fail" -eq 0 ] && [ "$degraded" -eq 0 ] && G0_RC=0
  if [ -n "$PY_BIN" ]; then
    "$PY_BIN" - "$HITS_LOG" "$GATE_RUN_ID" "$G0_FAIL_DIR" "$G0_FILES_TSV" \
      "$pass" "$fail" "$degraded" "$G0_RC" "$GATE_PROFILE" "$GATE_HEAD" "$G0_TS" <<'PYG0' 2>/dev/null || echo "  [WARN] manifest.json 生成失败（不影响门禁结论）"
import json, os, sys
hits, run, adir, tsv = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
pass_n, fail_n, deg_n = int(sys.argv[5]), int(sys.argv[6]), int(sys.argv[7])
rc, profile, head, ts = int(sys.argv[8]), sys.argv[9], sys.argv[10], sys.argv[11]
failed, degraded, ondemand, rows = [], [], [], []
try:
    with open(hits, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                r = json.loads(line)
            except Exception:
                continue
            if r.get("run") == run:
                rows.append(r)
except Exception:
    rows = []
rows.sort(key=lambda r: r.get("seq", 0))
for r in rows:
    k = r.get("key")
    if not k:
        continue
    res = r.get("result")
    od = bool(r.get("ondemand", False))
    if res == "FAIL":
        failed.append(k)
    elif res == "SKIP" and not od:
        degraded.append(k)
    elif od:
        ondemand.append(k)
files = []
try:
    with open(tsv, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            n, b, t = line.split("|")
            files.append({"name": n, "bytes": int(b), "truncated": t == "1"})
except Exception:
    files = []
manifest = {"run": run, "ts": ts, "profile": profile, "head": head,
            "pass": pass_n, "fail": fail_n, "degraded": deg_n, "rc": rc,
            "failed_gates": failed, "degraded_gates": degraded,
            "ondemand_skips": ondemand, "files": files}
with open(os.path.join(adir, "manifest.json"), "w", encoding="utf-8") as fh:
    json.dump(manifest, fh, ensure_ascii=False)
PYG0
  else
    # python 不可用：最小手写 JSON（报批稿 §1.5 回退），门禁名单记 null，不冒充「无失败」。
    printf '{"run":"%s","ts":"%s","profile":"%s","head":"%s","pass":%d,"fail":%d,"degraded":%d,"rc":%d,"failed_gates":null,"degraded_gates":null,"ondemand_skips":null,"files":[],"writer":"fallback"}\n' \
      "$GATE_RUN_ID" "$G0_TS" "$GATE_PROFILE" "$GATE_HEAD" "$pass" "$fail" "$degraded" "$G0_RC" \
      > "$G0_FAIL_DIR/manifest.json" 2>/dev/null || echo "  [WARN] manifest.json 手写回退失败（不影响门禁结论）"
  fi
  rm -f "$G0_FILES_TSV" 2>/dev/null || true

  # 保留份数：磁盘终态含本轮共 PRUNE_FAIL_KEEP 份；只删目录，失败打 [WARN] 不空吞。
  if [ -d "$OUT_DIR/fails" ]; then
    _g0_old="$(ls -1t "$OUT_DIR/fails" 2>/dev/null | tail -n +$((PRUNE_FAIL_KEEP + 1)) || true)"
    while IFS= read -r _g0_d; do
      [ -n "$_g0_d" ] || continue
      rm -rf -- "$OUT_DIR/fails/$_g0_d" 2>/dev/null || echo "  [WARN] 旧归档清理失败（不影响门禁结论）: $_g0_d"
    done <<< "$_g0_old"
  fi
fi

echo "=================================================="
if [ "$degraded" -gt 0 ]; then
  echo "⚠️  DEGRADED: ${degraded} 门未真正执行（SKIP）——不计入通过"
fi
echo "汇总: $pass 通过 / $fail 失败 / $degraded 未执行 / 按需跳过 $ondemand_skip 道（$ONDEMAND_SKIP_LIST）"
echo "报告: $REPORT"
echo "=================================================="

# fail-closed：任一 FAIL 或任一 SKIP（未真正执行）都使退出码非 0。
# 「全绿」= fail==0 且 degraded==0，此时才确信二十二道都真的跑过。
[ "$fail" -eq 0 ] && [ "$degraded" -eq 0 ]
