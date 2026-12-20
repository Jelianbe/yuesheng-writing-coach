#!/usr/bin/env bash
# ============================================================
# 月笙 Flutter 端 — 门禁统一入口 (gate-run)
#
# 【本文件刻意不做的事】
#   **不含任何门禁判据**。它只做三件不相干的事：选路 / 透传参数 / 记一笔运行流水。
#   任何「顺手在这里加一道检查」的想法都必须拒绝 —— 那会立刻造出第三份判据副本，
#   与 gate.sh / gate-fast.sh 必然漂移（本项目已因「同一事实多处表述」吃过多次亏）。
#
# 【为什么需要一个入口】
#   在此之前，人要在脑子里记住：收尾是 gate.sh、迭代是 gate-fast.sh、
#   快道还有 --all / --no-test / 显式路径 / --dry-run 四种形态，
#   而命中率报告是第三个脚本。**记不住 ⇒ 只用最简单那一个 ⇒ 收尾道被跳过**。
#   wrapper 把「该跑哪条道」变成一次选择。
#
# 用法:
#   bash scripts/gate-run.sh                # = 收尾道（22 道全量），默认即此项
#   bash scripts/gate-run.sh full           # 同上（显式）
#   bash scripts/gate-run.sh fast           # 迭代道 = 静态门禁 + 受影响测试 + 例数校验（目标 ≤180s）
#   bash scripts/gate-run.sh fast --all     # 同上但强制全量测试（**不是准出凭证**，仍记 fast.jsonl）
#   bash scripts/gate-run.sh quick          # = 快道 + 跳过测试（约 20s，只跑静态门禁）
#   bash scripts/gate-run.sh commit         # 三层别名 → quick（commit 层手动入口；非准出）
#   bash scripts/gate-run.sh pre-push       # 三层别名 → fast（pre-push 层；非准出）
#   bash scripts/gate-run.sh nightly        # 三层别名 → full（nightly 层；唯一准出）
#   （旧名 quick / fast / full 原样保留；别名只改入参路由，不改任何判据/阈值/测试选择，
#     账本 profile 仍记 quick / fast / full。commit 层自动入口 = pre-commit 钩子，本文件不碰它。）
#   bash scripts/gate-run.sh fast test/a_test.dart test/b/    # 透传给快道
#   bash scripts/gate-run.sh hits           # 命中率报告（透传给 gate_hits_report.py）
#   bash scripts/gate-run.sh hits --days 30
#
# ★ 2026-12-09 舰长批「门禁分两档」（硬规矩，逐条不可绕）：
#   ① **只有 full 写** `outputs/gate/runs.jsonl`；fast/quick 写 `outputs/gate/fast.jsonl`，
#      并在末尾**自报本轮漏跑了哪几道**（由 gate.sh / gate-fast.sh 的 `log_result` 名单差集算出，
#      不手写第二份清单 —— 手写清单必然漂移）。
#   ② fast **不得充当准出凭证**：不销卡、不作 push 依据、不作「完成」声明。
#   ③ `UPDATE_TEST_BASELINE=1` **只在 full 下生效**；fast/quick 遇到该变量直接拒跑（exit 2）。
#   ④ full 仍为强制：改判据 / 改 prompt·协议·schema / 发布前 / 销卡前最后一轮。
#   ⑤ 本文件仍**不含任何判据**：它只选路、透传、记流水、自报漏跑。判据真源在
#      gate.sh（22 道）与 gate-fast.sh（13 道静态+测试），本批**不新增第三份**。
#
# 约定:
#   · 参数里出现 full / fast / quick / hits 视为**选路**；其余一律视为**快道的透传参数**
#     （即 `gate-run.sh test/xxx_test.dart` 等价于 `gate-fast.sh test/xxx_test.dart`）。
#   · 退出码 = 被调用脚本的退出码，**不做任何改写**。
#   · 每次运行追加一行到 outputs/gate/runs.jsonl（本机累积、换机清零，同 hits.jsonl）。
# ============================================================
set -u

_SELF="${BASH_SOURCE[0]}"
case "$_SELF" in
  */*) _DIR="${_SELF%/*}" ;;
  *)   _DIR="." ;;
esac
ROOT="$(cd "$_DIR/.." && pwd)"
cd "$ROOT" || exit 1

OUT_DIR="$ROOT/outputs/gate"
mkdir -p "$OUT_DIR"
RUNS_LOG="$OUT_DIR/runs.jsonl"

# ---- 选路 ----
# 2026-12-16 T-20261214-15 S5 第一批：三层别名（只改入参路由，不改账本 profile 值）：
#   commit → quick（commit 层手动入口；自动入口 = pre-commit 钩子）
#   pre-push → fast（pre-push 层）
#   nightly → full（nightly 层，唯一准出）
# 旧名 full/fast/quick/hits 原样保留；未知首参仍按「快道透传」处理。
PROFILE="full"
ALIAS_FROM=""
if [ "$#" -gt 0 ]; then
  case "$1" in
    full)     PROFILE="full";  shift ;;
    nightly)  PROFILE="full";  ALIAS_FROM="nightly"; shift ;;
    fast)     PROFILE="fast";  shift ;;
    pre-push) PROFILE="fast";  ALIAS_FROM="pre-push"; shift ;;
    quick)    PROFILE="quick"; shift ;;
    commit)   PROFILE="quick"; ALIAS_FROM="commit"; shift ;;
    hits)     PROFILE="hits";  shift ;;
    *) PROFILE="fast" ;;   # 裸路径/裸参数 ⇒ 意图是快道
  esac
fi
[ -n "$ALIAS_FROM" ] && echo "[gate-run] 三层别名 ${ALIAS_FROM} → ${PROFILE}（账本 profile 仍记 ${PROFILE}；非 full 档不作准出凭证）"

case "$PROFILE" in
  full)
    CMD=(bash "$ROOT/scripts/gate.sh")
    ;;
  fast)
    # ★ 显式给了测试路径 ⇒ 不传 --all。原因：gate-fast.sh 的参数解析里
    #   `TEST_PATHS` 非空会**覆盖** MODE（见其 58-75 行）⇒ 传 `--all test/x` 时
    #   --all 会被静默吞掉，跑的是 x 而不是全量。此处不制造这个假象。
    # ★ 2026-12-09 舰长批「fast = 静态 + 受影响测试 + 例数校验 ≤180s」：
    #   无参数时**不再**默认 `--all`（那是全量测试，不是迭代道）。
    #   要强制全量请显式 `gate-run.sh fast --all`——但它仍只记 fast.jsonl、不作准出。
    if [ "$#" -gt 0 ]; then
      CMD=(bash "$ROOT/scripts/gate-fast.sh" "$@")
    else
      CMD=(bash "$ROOT/scripts/gate-fast.sh")
    fi
    ;;
  quick)
    # ★ 同上反向：--no-test 会被 TEST_PATHS 覆盖 ⇒ 带了参数就等于「不做 quick」。
    #   与其静默变成另一件事，不如直接拒绝。
    if [ "$#" -gt 0 ]; then
      echo "[FAIL] quick 模式不接受额外参数（--no-test 会被静默覆盖成 paths 模式）：$*" >&2
      echo "       要指定测试文件请用: bash scripts/gate-run.sh fast <路径...>" >&2
      exit 2
    fi
    CMD=(bash "$ROOT/scripts/gate-fast.sh" --no-test)
    ;;
  hits)
    PY_BIN=""
    # 2026-12-17：不能只看 command -v —— Windows 的 WindowsApps/python3 是应用商店占位桩，
    # command -v 能找到但执行退出 49（无输出）；必须实际执行探测，失败则回落 python。
    if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then PY_BIN=python3
    elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then PY_BIN=python
    fi
    if [ -z "$PY_BIN" ]; then
      echo "[FAIL] 需要 python3/python 才能出命中率报告" >&2
      exit 2
    fi
    exec "$PY_BIN" "$ROOT/scripts/gate_hits_report.py" "$@"
    ;;
esac

# ---- 跑，并记流水 ----
# ★ 2026-12-09 舰长批：**只有 full 写 runs.jsonl**（准出凭证的唯一账本）。
#   fast / quick 一律写 fast.jsonl，profile 字段区分；这样「准出凭证」不会被迭代轮稀释，
#   也不会出现「用 fast 那一轮的 runs 行去证明可 push」的假凭证。
if [ "$PROFILE" = "full" ]; then
  RUNS_LOG="$OUT_DIR/runs.jsonl"
  LEDGER_KIND="准出账本"
else
  RUNS_LOG="$OUT_DIR/fast.jsonl"
  LEDGER_KIND="迭代账本（不作准出）"
fi

HITS_LOG="$OUT_DIR/hits.jsonl"
HITS_BEFORE=0
[ -f "$HITS_LOG" ] && HITS_BEFORE=$(wc -l < "$HITS_LOG" 2>/dev/null || echo 0)

# 把实际档位透传给被调用脚本，使 hits.jsonl 的 profile 与 runs.jsonl 一致
# （否则 quick 在 runs 里叫 quick、在 hits 里却叫 fast，两份账对不上）。
export GATE_PROFILE_OVERRIDE="$PROFILE"

# ---- ★ 2026-12-09 舰长批 ③：UPDATE_TEST_BASELINE 只在 full 下生效 ----
# 【为什么拒跑而不是静默忽略】静默忽略会让施工方以为「我已经重钉了基线」，
#   而实际没有任何基线变化 —— 下一轮 full 才红，归因错一轮（本项目典型返工形态）。
if [ "$PROFILE" != "full" ] && [ -n "${UPDATE_TEST_BASELINE:-}" ]; then
  echo "[FAIL] UPDATE_TEST_BASELINE=1 只在 full 下生效；${PROFILE} 档**拒跑**。" >&2
  echo "       重钉例数基线请用: bash scripts/gate-run.sh full（并在回执里附指纹）" >&2
  exit 2
fi

T0=$(date +%s)

# ---- ★ T-20261220-01 判据退化①：整轮并发拒绝 + 本轮 run id 由本入口定 ----
# 【为什么在入口拒绝】同工作区两轮 full 并发时，hits.jsonl / 测试日志 / 快照 /
#   coverage 全在互相踩（2026-12-19 `-18` 那轮 3 次假红 + 1 次代提交即此）。
#   原先的保护只有 `_run_flutter_test.sh` 的测试锁：它只覆盖「测试执行」这一段，
#   静态门禁段完全裸奔；而且锁只在**测试那一段**存在，两轮的静态段可以重叠。
#   ⇒ 入口再加一把**整轮锁**，检测到另一轮 running 就**直接拒**（不排队、不等待）：
#     排队会把「两轮并发」变成「两轮串行」，看起来更无害，实际是让人等一轮
#     16 分钟而不知道自己在等谁。拒绝 + 明确报出持锁进程，人自己决定。
# 【退出码 2】与既有「拒跑」语义一致（如非 full 档遇到 UPDATE_TEST_BASELINE）。
#   不用 75：75 在本项目语义是「测试锁被占、本轮没跑测试」（gate.sh:446），
#   两者混用会让归因多一层猜测。
ROUND_LOCK="$OUT_DIR/.round.lock.d"
ROUND_OWNER="$ROUND_LOCK/owner"
# 本轮 run id：**由入口统一产生**，透传给 gate.sh / gate-fast.sh
# （它们改为 `${GATE_RUN_ID:-...}`）。这样 hits 行的 run 与 runs.jsonl 的
# failed_gates 反推用的是同一个身份，反推不再靠字节窗口猜。
if [ -z "${GATE_RUN_ID:-}" ]; then
  GATE_RUN_ID="$(date '+%Y%m%d-%H%M%S')-$$"
fi
export GATE_RUN_ID

# 进程探针（锁判据）：取不到 python ⇒ 探针不可用 ⇒ 调用方 fail-closed。
_PROBE_PY=""
if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then _PROBE_PY=python3
elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then _PROBE_PY=python
fi

# bash 的 pid 空间在 git-bash 下是 msys，进程表是 Windows ⇒ 先换算（Linux 无此文件则原样）。
_native_pid() {
  if [ -r "/proc/$1/winpid" ]; then cat "/proc/$1/winpid" 2>/dev/null || printf '%s' "$1"
  else printf '%s' "$1"; fi
}
# 本项目路径的 Windows 形式（match 用；取不到就退回 posix 形式）
_root_native() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -w "$ROOT" 2>/dev/null || printf '%s' "$ROOT"
  else printf '%s' "$ROOT"; fi
}
_probe_alive() {   # $1=msys pid ⇒ 0 存活 / 1 全死 / 2 探针不可用
  [ -n "$_PROBE_PY" ] || return 2
  "$_PROBE_PY" "$ROOT/scripts/lib/proc_probe.py" alive "$(_native_pid "$1")" >/dev/null 2>&1
}
_probe_match() {   # ⇒ 0 有本项目 flutter 测试进程 / 1 无 / 2 不可用
  [ -n "$_PROBE_PY" ] || return 2
  "$_PROBE_PY" "$ROOT/scripts/lib/proc_probe.py" match "$(_root_native)" "$ROOT" 2>/dev/null
}

_refuse_row() {  # $1=reason（写一行到 refused.jsonl，不改 runs.jsonl）
  printf '{"ts":"%s","profile":"%s","run":"%s","reason":"%s"}\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$PROFILE" "$GATE_RUN_ID" "$1" \
    >> "$OUT_DIR/refused.jsonl" 2>/dev/null || true
}

round_lock_acquire() {
  mkdir -p "$OUT_DIR" 2>/dev/null || return 0   # 建不了目录：让下游自己报错
  if mkdir "$ROUND_LOCK" 2>/dev/null; then
    printf '%s %s %s %s\n' "$$" "$(date '+%Y-%m-%dT%H:%M:%S')" "$PROFILE" "$GATE_RUN_ID" > "$ROUND_OWNER" 2>/dev/null || true
    return 0
  fi
  if [ ! -d "$ROUND_LOCK" ]; then return 0; fi   # 不是「被占用」⇒ 不拦（下游会报）
  OLD_PID="$(head -n 1 "$ROUND_OWNER" 2>/dev/null | cut -d' ' -f1)"
  OLD_REST="$(head -n 1 "$ROUND_OWNER" 2>/dev/null | cut -d' ' -f2-)"
  case "$OLD_PID" in ''|*[!0-9]*) OLD_PID="" ;; esac

  if [ -n "$OLD_PID" ]; then
    _probe_alive "$OLD_PID"
    case $? in
      0)
        echo "[ABORT] 同工作区已有另一轮在跑（pid=$OLD_PID；$OLD_REST）⇒ 直接拒，不排队。" >&2
        echo "        并发跑会让 hits/日志/快照/coverage 互相踩（-18 轮 3 次假红即此）。" >&2
        echo "        等那一轮结束再跑；确认它已死则清锁：rm -rf '$ROUND_LOCK'" >&2
        _refuse_row "round-lock-held"
        exit 2
        ;;
      2)
        echo "[ABORT] pid 死活探针不可用（无 python3/python）⇒ 无法证明无并发，拒绝起跑。" >&2
        echo "        锁：$ROUND_LOCK" >&2
        _refuse_row "round-lock-probe-unavailable"
        exit 2
        ;;
    esac
  fi

  # pid 不存活 ≠ 没人跑：持锁进程被强杀时子进程还活着（判据退化②的同一坑）。
  _probe_match >/dev/null 2>&1
  _orphan_rc=$?
  if [ "$_orphan_rc" -eq 0 ]; then
    echo "[ABORT] 整轮锁的 owner 已死，但本项目仍有 flutter 测试进程在跑 ⇒ 拒绝起跑。" >&2
    echo "        （持锁进程被强杀后子进程存活；此时起跑 = 两轮并发）" >&2
    echo "        看到的进程：" >&2
    _probe_match 2>/dev/null | sed 's/^/          /' >&2 || true
    _refuse_row "round-lock-orphan-children"
    exit 2
  elif [ "$_orphan_rc" -eq 2 ]; then
    echo "[WARN] 子进程探针不可用（无 python3/python）⇒ 无法证明无孤儿测试进程，按陈旧锁自愈继续。" >&2
  fi

  echo "[WARN] 整轮锁陈旧自愈：旧 owner=(pid=${OLD_PID:-?} $OLD_REST)" >&2
  rm -rf "$ROUND_LOCK"
  if mkdir "$ROUND_LOCK" 2>/dev/null; then
    printf '%s %s %s %s\n' "$$" "$(date '+%Y-%m-%dT%H:%M:%S')" "$PROFILE" "$GATE_RUN_ID" > "$ROUND_OWNER" 2>/dev/null || true
  fi
  return 0
}

round_lock_release() {
  if [ -d "$ROUND_LOCK" ] && [ "$(head -n 1 "$ROUND_OWNER" 2>/dev/null | cut -d' ' -f1)" = "$$" ]; then
    rm -rf "$ROUND_LOCK"
  fi
}

round_lock_acquire
trap round_lock_release EXIT INT TERM

# ---- P5：本轮**起跑时**的工作树脏度（文件计数，`git status --porcelain -uall`）----
# 【为什么记这个】runs.jsonl 已有的字段能回答「什么时候 / 多久 / 哪个提交 / 新增几条命中」，
#   但回答不了「**这条失败对应的树长什么样**」。同一个 head + 同一个 rc，
#   可能出自一棵干净的树，也可能出自一棵改了 12 个文件的树 —— 后者不可复现。
#
# 【为什么在起跑前测】要描述的是「我们基于什么树跑的」。跑完之后测试可能改文件/生成快照，
#   那时再测，记下的就不是起跑时的状态了。
#
# 【为什么是计数不是布尔】布尔脏度「几乎恒为 1」，信息量近零 —— 这个判断本身没错。
#   但**计数不是布尔**：0 / 3 / 27 能区分「干净树上的失败」与「改到一半的树上的失败」。
#   这也是字段名必须是 `dirty_count` 而不能缩成 `dirty` 的原因：改名等于把计数偷偷降回布尔。
#
# 【为什么落在这里（每轮一行）而不是 hits.jsonl（每道一行）】
#   hits.jsonl 是 20 行/轮，各跑一次 `git status`（本机实测约 111 ms）合计约 2 s，
#   而同一轮内这 20 个值**完全相同** ⇒ 重复 20 份，零信息增量。
#
# 【读不到写 `-1`】`git status` 失败时 `wc -l` 仍会输出 0，那样「读不到」会被写成
#   「干净」—— 正是本卡要治的假绿形态。用 -1 做哨兵，
#   **保持该列始终是整数**（`jq '.dirty_count > 0'` 这类查询不会因类型混用而炸），
#   同时 0 与 -1 永不混淆。
#   ⚠️ 2026-10-25 更正：本条原先举例「index.lock 被占」，**那个例子是错的**。
#   实测（独立复核 §3.2 + 本笔复现）：`touch .git/index.lock` 之后 `git status`
#   仍 **rc=0** —— `git status` 是只读操作，不抢写锁。真实可触发的路径是
#   ① `git` 不在 PATH；② cwd 不在任何 git 仓内（`fatal: not a git repository`，rc=128）。
#   两者都已实测写出 -1。删掉错误举例不是为了好看：留着一个**跑不到的例子**，
#   下一个人会照着它去构造判据，然后发现「构造不出来 ⇒ 这条判据是假的」。
#
# ★ 配套约束（主理人 2026-10-25 裁定，**用 `-1` 的必要条件**）：
#   **任何对 `dirty_count` 的聚合（均值 / 趋势 / 分布 / 排名）必须先过滤 `>= 0`。**
#   否则那个 -1 会被当成真实脏度算进去，把「读不到」稀释成「平均脏度略高」——
#   一个不报错、不出现在任何一行上的静默偏差。看到 `dirty_count < 0` 的行，
#   正确处置是**把它从统计里剔除并单独计数**，不是让它参与计算。
#   ⇒ 与 P4b 的 `cov_flag: "UNKNOWN"` 同一条原则：**「读不到」是一等结论，
#     不许被任何下游当成一个数值用掉。**
DIRTY_COUNT=-1
if DIRTY_STATUS="$(git status --porcelain -uall 2>/dev/null)"; then
  if [ -z "$DIRTY_STATUS" ]; then
    DIRTY_COUNT=0
  else
    DIRTY_COUNT=0
    while IFS= read -r _dirty_line; do
      DIRTY_COUNT=$((DIRTY_COUNT + 1))
    done <<< "$DIRTY_STATUS"
  fi
fi

# ---- P6：判据脚本的内容指纹（T-20261025-11 件3 · 2026-10-31）----
# 【回答什么】`head` + `dirty_count` 仍回答不了「这一轮的判据脚本是哪一份」——
#   同一个路径可以在 20 分钟内被改 4 次（已实证），同一个 head 的两轮可能跑的
#   不是同一份脚本。
# 【为什么在**起跑前**算】要回答「这一轮**实际启动**的是哪一份内容」。跑完再算，
#   若中途有人改了脚本，记下的是**改后**的字节，而执行的是改前 —— 正是本件要防的错。
# 【算法】唯一表达式 `b.replace(b'\r\n', b'\n')`（PRACTICES A3b 第 22 条，逐字照抄）。
#   工作区是 CRLF、索引是 LF ⇒ 归一后两侧同串，跨 checkout 可复核。
#   **不得**用 `tr -d '\r'` 之类「删所有 CR」的等价变体（对含孤立 CR 的文件会分叉）。
# 【读不到写 `null`】不写 `0`：0 是合法摘要值，「没算」与「算出来是零」必须可区分。
#   向后兼容：旧行没有这三个键 ⇒ JSON 消费方读到 `null`/`absent`，不会崩。
# 【覆盖】判据真源 `gate.sh` + 测试执行器 `_run_flutter_test.sh` + **记录器自身**
#   `gate-run.sh`（否则「记录装置自己变了」仍在盲区）。
# 【不影响结论】写失败一律吞掉（与 dirty_count 同），记录装置永不让门禁变红或变绿。
_PY_SHA=""
# 2026-12-17：与上方 hits 分支同因 —— WindowsApps/python3 占位桩 command -v 命中但执行退出 49，
# 旧写法会让指纹与 G0 六字段全落 null；先实际执行探测，失败回落 python（本机 python 可用）。
if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then _PY_SHA=python3
elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then _PY_SHA=python
fi
_sha256_lf_json() {
  if [ -z "$_PY_SHA" ] || [ ! -f "$1" ]; then printf 'null'; return; fi
  _h="$("$_PY_SHA" -c 'import sys,hashlib;b=open(sys.argv[1],"rb").read();print(hashlib.sha256(b.replace(b"\r\n",b"\n")).hexdigest())' "$1" 2>/dev/null)" || _h=""
  if [ -n "$_h" ]; then printf '"%s"' "$_h"; else printf 'null'; fi
}
SCRIPT_SHA_LF_JSON="$(_sha256_lf_json "$ROOT/scripts/_run_flutter_test.sh")"
GATE_SHA_LF_JSON="$(_sha256_lf_json "$ROOT/scripts/gate.sh")"
RUNNER_SHA_LF_JSON="$(_sha256_lf_json "$ROOT/scripts/gate-run.sh")"

"${CMD[@]}"
RC=$?
T1=$(date +%s)
DUR=$((T1 - T0))

HITS_AFTER=$HITS_BEFORE
[ -f "$HITS_LOG" ] && HITS_AFTER=$(wc -l < "$HITS_LOG" 2>/dev/null || echo 0)
HITS_ADDED=$((HITS_AFTER - HITS_BEFORE))

HEAD="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"

# ---- G0 失败现场留存：从本轮新增 hits 行派生失败道名单与归档目录（报批稿 §1.3）----
# 数据唯一来源 = HITS_BEFORE 之后的新增行，**且 run == 本轮 GATE_RUN_ID**。
# ★ T-20261220-01 判据退化①：原先只按字节窗口取行、不看 `run` 字段 ⇒ 同工作区
#   另一轮 full 并发时会把对方的行算进本轮 failed_gates（串台）。反推逻辑已抽到
#   scripts/lib/g0_derive.py（可单测：同一份 hits 夹具，带过滤=绿、--legacy-no-run-filter=红）。
# 「读不到」（0 条新增 / 本轮 0 行 / 解析失败 / python 不可用）一律写 null，不写 []。
_FAILED_GATES_JSON="null"
_DEGRADED_GATES_JSON="null"
_FAIL_ARCHIVE_JSON="null"
if [ -n "$_PY_SHA" ] && [ "$HITS_ADDED" -gt 0 ]; then
  _g0_derive="$(
    "$_PY_SHA" "$ROOT/scripts/lib/g0_derive.py" \
      "$HITS_LOG" "$HITS_BEFORE" "$GATE_RUN_ID" "$ROOT" 2>/dev/null || true
  )"
  if [ -n "$_g0_derive" ]; then
    mapfile -t _g0_lines <<< "$_g0_derive"
    # Windows 下 python 经管道输出 \r\n，命令替换只剥尾 LF；逐条去尾 \r，防 CR 混进 JSONL。
    for _g0_i in "${!_g0_lines[@]}"; do _g0_lines[$_g0_i]=${_g0_lines[$_g0_i]%$'\r'}; done
    [ "${#_g0_lines[@]}" -ge 1 ] && _FAILED_GATES_JSON="${_g0_lines[0]}"
    [ "${#_g0_lines[@]}" -ge 2 ] && _DEGRADED_GATES_JSON="${_g0_lines[1]}"
    [ "${#_g0_lines[@]}" -ge 3 ] && _FAIL_ARCHIVE_JSON="${_g0_lines[2]}"
  fi
fi

printf '{"ts":"%s","profile":"%s","rc":%d,"dur_s":%d,"head":"%s","hits_added":%d,"dirty_count":%d,"script_sha256_lf":%s,"gate_sha256_lf":%s,"runner_sha256_lf":%s,"failed_gates":%s,"degraded_gates":%s,"fail_archive":%s}\n' \
  "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$PROFILE" "$RC" "$DUR" "$HEAD" "$HITS_ADDED" "$DIRTY_COUNT" \
  "$SCRIPT_SHA_LF_JSON" "$GATE_SHA_LF_JSON" "$RUNNER_SHA_LF_JSON" \
  "$_FAILED_GATES_JSON" "$_DEGRADED_GATES_JSON" "$_FAIL_ARCHIVE_JSON" \
  >> "$RUNS_LOG" 2>/dev/null || true

echo "--------------------------------------------------"
if [ "$HITS_ADDED" -gt 0 ]; then
  echo "命中率流水: +${HITS_ADDED} 条 → bash scripts/gate-run.sh hits 查看累计命中率"
else
  echo "⚠️  命中率流水本次 0 条新增 —— 记录装置可能没生效，别当成「全部通过」"
fi

# ---- ★ 2026-12-09 舰长批 ①：非 full 档**自报本轮漏跑了哪几道** ----
# 【为什么用名单差集而不是手写清单】手写清单是第二份真源，改一道门就漂一次。
#   这里直接从两份脚本的 `log_result "<名字>"` 行取名单，按「(」前的首个词归一
#   （同一道在两份脚本里名字可能带不同的括注），再做差集。
if [ "$PROFILE" != "full" ]; then
  # 名单提取：`log_result "<名字>"` → 引号内文本 → 去掉首个「（」/「 (」及其后括注。
  # 只用 cut + sed 的**字面**替换，不做正则分组（跨 locale 的 sed 分组比想象中脆）。
  _names() {
    grep -o 'log_result "[^"]*"' "$1" 2>/dev/null \
      | cut -d'"' -f2 \
      | sed 's/（.*//' \
      | sed 's/ (.*//' \
      | sed 's/[[:space:]]*$//' \
      | sort -u
  }
  _FULL_NAMES="$(_names "$ROOT/scripts/gate.sh")"
  _FAST_NAMES="$(_names "$ROOT/scripts/gate-fast.sh")"
  _MISSED="$(printf '%s\n' "$_FULL_NAMES" | while IFS= read -r _n; do
               [ -z "$_n" ] && continue
               printf '%s\n' "$_FAST_NAMES" | grep -qxF "$_n" || printf '  · %s\n' "$_n"
             done)"
  echo ""
  echo "★ 本档（${PROFILE}）漏跑的道（相对 full 的 22 道，共 $(printf '%s\n' "$_FULL_NAMES" | grep -c . ) 道被核）："
  if [ -n "$_MISSED" ]; then printf '%s\n' "$_MISSED"; else echo "  （无：名单差集为空）"; fi
  # 只认「汇总」行里的 **N 未执行（门禁 2）** 计数，不认表格里「未执行（设计）」这类固定标注
  # （门禁 6 覆盖率按设计未跑，永远在表里出现 ⇒ 用 contains 判会恒报，属假警）。
  _NOTRUN=0
  _SUM_LINE="$(grep '汇总:' "$OUT_DIR/../gate-fast/gate-report.md" 2>/dev/null | head -n 1)"
  if [ -n "$_SUM_LINE" ]; then
    _NOTRUN="$(printf '%s\n' "$_SUM_LINE" | grep -o '[0-9][0-9]* 未执行' | head -n 1 | cut -d' ' -f1)"
    [ -z "$_NOTRUN" ] && _NOTRUN=0
  fi
  if [ "${_NOTRUN:-0}" -gt 0 ]; then
    echo "  ⚠️ 本轮有 ${_NOTRUN} 道「未执行」（含门禁 2 测试）⇒ **例数校验本轮没有读数**，别当已校验。"
  fi
  echo "  —— 另：fast 的单元测试只跑**受影响子集**（未推导出时整道 NOTRUN），"
  echo "     全量例数校验与收尾判定以 full 为准。"
  echo "★ ${PROFILE} 档**不得**充当准出凭证：不销卡、不作 push 依据、不作「完成」声明。"
fi
echo "本次: profile=${PROFILE} / rc=${RC} / ${DUR}s / 账本=${LEDGER_KIND}"
exit "$RC"
