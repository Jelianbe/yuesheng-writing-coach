#!/usr/bin/env bash
# ============================================================
# 月笙 Flutter 端 — 门禁判据实现体公共库（单源）
#
# ★ 2026-12-09 舰长批「门禁单源」：gate.sh（20 道）与 gate-fast.sh（12 道）
#   之间**禁止复制粘贴**同一道检查的实现体。本库是 11 道静态共用检查 + 7 道
#   按需检查实现体的**唯一真源**；两个入口脚本只做：source 本库 → 调对应
#   check_<名字>() → 用各自脚本里的 log_result 记结果。
#
# 【边界 · 不许越界】
#   · 本库**不含 log_result 调用**：gate-run.sh 靠 grep 两份入口脚本里的
#     `log_result "<名字>"` 行做名单差集自报漏跑；名字与顺序必须留在入口脚本。
#   · 本库**不打印道次标签**（`--> 门禁 N/20`）：标签是入口脚本的呈现层。
#   · 每个 check 函数只负责：跑判据、把结果写进对应 RC_* 全局变量；
#     记 PASS/FAIL/SKIP 计数与写 hits.jsonl 仍由调用方完成。
#   · 依赖的全局（调用方必须先备好）：ROOT / PY_BIN / 各 *_LOG 日志路径。
# ============================================================

# ---------- 公共：定位 python（门禁 3 / 5 / 7 / 8 / 9 / 10 / 11 / 13 共用）----------
# Windows 兼容：优先 python3，fallback python；两者都不可用时置空，
# 各 check 自行记 SKIP（fail-closed，不当 PASS）。
gate_detect_python() {
  PY_BIN=""
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY_BIN=python3
  elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY_BIN=python
  else
    echo "  [WARN] 未找到可用的 python3 / python —— 依赖 python 的门禁将跳过"
  fi
}

# ---------- 公共：本轮改动 .dart 清单（check_format / derive_tests 单源）----------
# T-20261214-17：改动集只算一次，两处复用。此前 check_format 有「上次准出 head...HEAD」
# 第三路，而 gate-fast.sh 的 derive_tests 只看 `git status --porcelain`，改动一旦 commit
# 工作区即干净 ⇒ 测试选取为空、门禁 2 静默 NOTRUN。现归并为下面这一份采集口径。
#
# 三路并集：① git diff --name-only HEAD（工作区 + 索引相对 HEAD）
#          ② git ls-files --others --exclude-standard（未跟踪）
#          ③ git diff --name-only <上次准出 head>...HEAD（head 取 outputs/gate/runs.jsonl
#             最后一条 rc=0 行的 head 字段；不读 OUT_DIR，路径自行拼）
# 归一化：剥工程前缀；只留 lib/ test/ integration_test/ tool/ 下存在的 .dart；去重。
#
# 输出全局（调用方只读）：
#   G_CHANGED_DART      归一化后路径数组（相对工程目录，cwd 相对）
#   G_CHANGED_BASE_OK   base_head 可否判定（1/0）；0 ⇒ 调用方 fail-closed，不得记空集
#   G_CHANGED_BASE_HEAD 上次准出 head（不可判定为空）
#   G_CHANGED_FILT_*    过滤计数（非 .dart / 不在四目录 / 已删除或不存在 / 重复）
# 幂等：已收集过直接复用，不重复调 git（零 fork 约束）。
gate_collect_changed_dart() {
  if [ "${G_CHANGED_DART_DONE:-0}" = "1" ]; then return 0; fi
  G_CHANGED_DART=()
  G_CHANGED_BASE_OK=0
  G_CHANGED_BASE_HEAD=""
  G_CHANGED_FILT_NONDART=0 G_CHANGED_FILT_OUTSIDE=0 G_CHANGED_FILT_MISSING=0 G_CHANGED_FILT_DUP=0

  local prefix base_head="" base_head_ok=0
  local runs_log="$ROOT/outputs/gate/runs.jsonl"
  local line f rc_json head_json
  local -A seen=()

  prefix="$(git rev-parse --show-prefix 2>/dev/null || true)"

  if [ -f "$runs_log" ]; then
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      rc_json=""; head_json=""
      if [[ $line =~ \"rc\":[[:space:]]*([0-9]+) ]]; then rc_json="${BASH_REMATCH[1]}"; fi
      if [[ $line =~ \"head\":[[:space:]]*\"([^\"]*)\" ]]; then head_json="${BASH_REMATCH[1]}"; fi
      if [ "$rc_json" = "0" ] && [ -n "$head_json" ]; then base_head="$head_json"; fi
    done < "$runs_log"
  fi
  if [ -n "$base_head" ] && git rev-parse --verify -q "$base_head^{commit}" >/dev/null 2>&1; then
    base_head_ok=1
  else
    base_head=""
  fi
  G_CHANGED_BASE_OK=$base_head_ok
  G_CHANGED_BASE_HEAD=$base_head

  _changed_push() {
    local cand="$1"
    [ -z "$cand" ] && return 0
    case "$cand" in *" -> "*) cand="${cand##* -> }" ;; esac
    cand="${cand#"$prefix"}"
    [ -n "$cand" ] || return 0
    case "$cand" in
      lib/* | test/* | integration_test/* | tool/*) ;;
      *) G_CHANGED_FILT_OUTSIDE=$((G_CHANGED_FILT_OUTSIDE+1)); return 0 ;;
    esac
    case "$cand" in *.dart) ;; *) G_CHANGED_FILT_NONDART=$((G_CHANGED_FILT_NONDART+1)); return 0 ;; esac
    [ -f "$cand" ] || { G_CHANGED_FILT_MISSING=$((G_CHANGED_FILT_MISSING+1)); return 0; }
    [ -n "${seen[$cand]:-}" ] && { G_CHANGED_FILT_DUP=$((G_CHANGED_FILT_DUP+1)); return 0; }
    seen[$cand]=1
    G_CHANGED_DART+=("$cand")
  }

  if [ "$base_head_ok" = "1" ]; then
    while IFS= read -r f; do [ -z "$f" ] && continue; _changed_push "$f"; done < <(git -c core.quotepath=false diff --name-only "$base_head...HEAD" 2>/dev/null)
  fi
  while IFS= read -r f; do [ -z "$f" ] && continue; _changed_push "$f"; done < <(git -c core.quotepath=false diff --name-only HEAD 2>/dev/null)
  while IFS= read -r f; do [ -z "$f" ] && continue; _changed_push "$f"; done < <(git -c core.quotepath=false ls-files --others --exclude-standard 2>/dev/null)

  G_CHANGED_DART_DONE=1
}

# ---------- 门禁 0: 代码格式 (dart format) ----------
# ★ T-20261214-16：判据语义 / 命令 / 参数一字不改，只收窄「查哪些文件」。
#   · 默认（GATE_FULL_FORMAT ≠ 1）只查本轮改动的 .dart，改动集由 gate_collect_changed_dart()
#     单源采集（三路并集，口径见上方公共函数）；第三路 head 取不到 ⇒ fail-closed 回落全量四目录。
#   · GATE_FULL_FORMAT=1 ⇒ 与旧行为完全一致：lib test integration_test tool。
#   全量与增量复用同一条命令：目标先装进数组，最后只调用一次。
check_format() {
  local mode="incremental"
  local target=()
  local base_head_ok=0 base_head=""
  local target_n fmt_n

  if [ "${GATE_FULL_FORMAT:-0}" = "1" ]; then
    mode="full（GATE_FULL_FORMAT=1，全量四目录）"
    target=(lib test integration_test tool)
  else
    gate_collect_changed_dart
    base_head_ok=$G_CHANGED_BASE_OK
    base_head=$G_CHANGED_BASE_HEAD
    target=("${G_CHANGED_DART[@]}")

    # fail-closed：第 3 路不可判定 ⇒ 回落全量四目录，不放空集。
    if [ "$base_head_ok" != "1" ]; then
      mode="fail-closed fallback full（上次准出 head 不可判定：runs.jsonl 缺失/无 rc=0/head 空/verify 失败）"
      target=(lib test integration_test tool)
    fi
  fi

  # 结果日志：(a) 本次模式；(b) 三来源清单 + 过滤结果；(c) 空集跳过行。
  {
    echo "[format] 模式：$mode"
    if [ "${GATE_FULL_FORMAT:-0}" = "1" ] || [ "$base_head_ok" != "1" ]; then
      echo "[format] 目标：全量四目录 lib test integration_test tool"
    else
      echo "[format] 改动集：三路并集（工作区/未跟踪/上次准出 head=${base_head}...HEAD），单源 gate_collect_changed_dart"
      echo "[format] 本轮改动 .dart 清单：${target[*]:-（无）}"
      echo "[format] 过滤：入目标 ${#target[@]} 个；滤掉 $((G_CHANGED_FILT_NONDART+G_CHANGED_FILT_OUTSIDE+G_CHANGED_FILT_MISSING)) 个（非 .dart: ${G_CHANGED_FILT_NONDART} / 不在四目录: ${G_CHANGED_FILT_OUTSIDE} / 已删除或不存在: ${G_CHANGED_FILT_MISSING}；重复去重: ${G_CHANGED_FILT_DUP}）"
      if [ ${#target[@]} -eq 0 ]; then
        echo "无改动文件，跳过（GATE_FULL_FORMAT=0）"
      fi
    fi
  } > "$FORMAT_LOG"

  # 增量且改动集为空 ⇒ 记 PASS，不调判据。
  if [ "${GATE_FULL_FORMAT:-0}" != "1" ] && [ "$base_head_ok" = "1" ] && [ ${#target[@]} -eq 0 ]; then
    RC_FORMAT=0
    return 0
  fi

  target_n="${#target[@]}"
  if dart format --set-exit-if-changed -o none "${target[@]}" >> "$FORMAT_LOG" 2>&1; then
    RC_FORMAT=0
  else
    RC_FORMAT=1
  fi

  # 补丁① 扫描数守卫（增量文件目标）：dart 实际格式化文件数必须等于传入目标数。
  # 防「前缀/路径处理错 ⇒ 一个文件都没查 ⇒ rc=0 假绿」；Formatted no files / 解析不到
  # 同样判失败。全量目录目标不适用本条（目标是目录而非文件）。
  if [ "${GATE_FULL_FORMAT:-0}" != "1" ] && [ "$base_head_ok" = "1" ] && [ "$target_n" -gt 0 ]; then
    fmt_n="$(sed -n 's/.*Formatted \([0-9][0-9]*\) file\(s\)\?.*/\1/p' "$FORMAT_LOG" | tail -n 1)"
    if [ -z "$fmt_n" ]; then
      RC_FORMAT=1
      echo "扫描数不匹配：目标 ${target_n} 个 / 实际格式化 N 个（解析不到 Formatted <N> files；含 Formatted no files）" >> "$FORMAT_LOG"
    elif [ "$fmt_n" -ne "$target_n" ]; then
      RC_FORMAT=1
      echo "扫描数不匹配：目标 ${target_n} 个 / 实际格式化 ${fmt_n} 个" >> "$FORMAT_LOG"
    fi
  fi

  if [ "$RC_FORMAT" = "1" ]; then
    tail -n 40 "$FORMAT_LOG"
  fi
}

# ---------- 门禁 1: 静态分析 (dart analyze) ----------
check_analyze() {
  if dart analyze lib integration_test tool test > "$TYPECHECK_LOG" 2>&1; then
    RC_ANALYZE=0
  else
    RC_ANALYZE=1
    tail -n 30 "$TYPECHECK_LOG"
  fi
}

# ---------- 门禁 3: 循环依赖扫描 (全量卡口) ----------
check_circular() {
  if [ -n "$PY_BIN" ]; then
    if "$PY_BIN" scripts/check_circular.py . > "$CIRCULAR_LOG" 2>&1; then
      RC_CIRCULAR=0
    else
      RC_CIRCULAR=1
      cat "$CIRCULAR_LOG"
    fi
    # 门禁 3 子检查（边界复位批 2026-12-18）：分层依赖方向。
    # ★ 不新开道次：并入本道判定（22 道口径不变），同门禁 17 的 V 系列子检查形态。
    #   0 通过 / 1 越界或白名单过期 / 2 环境不可判定（rc≠0 一律判 FAIL，不当 SKIP）。
    local _lay_log="${LAYERING_LOG:-$OUT_DIR/layering.txt}"
    if "$PY_BIN" scripts/check_layering.py . --baseline tool/layering_baseline.json \
        > "$_lay_log" 2>&1; then
      echo "  [LOK] 分层判据（data↛services / services↛features,widgets / providers,widgets↛features）"
    else
      RC_CIRCULAR=1
      echo "  [LFAIL] 分层判据红（判据见 $_lay_log 末 20 行）"
      tail -n 20 "$_lay_log" | sed 's/^/        /'
    fi
  else
    echo "  [WARN] 未找到 python3 / python，跳过循环依赖扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$CIRCULAR_LOG"
    RC_CIRCULAR=SKIP
  fi
}

# ---------- 门禁 4: 安全 / 密钥扫描 ----------
check_secrets() {
  if bash scripts/check_secrets.sh "$ROOT" > "$SECURITY_LOG" 2>&1; then
    RC_SECRETS=0
  else
    RC_SECRETS=1
    cat "$SECURITY_LOG"
  fi
}

# ---------- 门禁 5: R-019 函数行数（基线豁免，只卡新增）----------
check_r019() {
  if [ -n "$PY_BIN" ] && [ -f "$ROOT/tool/r019_baseline.json" ]; then
    if "$PY_BIN" tool/check_r019.py --baseline tool/r019_baseline.json > "$R019_LOG" 2>&1; then
      RC_R019=0
    else
      RC_R019=1
      tail -n 30 "$R019_LOG"
    fi
  else
    echo "  [WARN] python 不可用或基线缺失（tool/r019_baseline.json），跳过 R-019 扫描"
    echo "SKIP: (NOT EXECUTED)" > "$R019_LOG"
    RC_R019=SKIP
  fi
}

# ---------- 门禁 7: Prompt 反模式（diff-baseline，只卡新增）----------
check_prompt_antipattern() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过 prompt 反模式扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$PROMPT_LINT_LOG"
    RC_PROMPT=SKIP
  elif [ ! -d "$ROOT/lib/services" ]; then
    echo "  [WARN] lib/services 不存在，跳过 prompt 反模式扫描"
    echo "SKIP: (NOT EXECUTED) lib/services missing" > "$PROMPT_LINT_LOG"
    RC_PROMPT=SKIP
  else
    if "$PY_BIN" scripts/check_prompt_antipattern.py \
      --diff-baseline --expect-rule-count 4 > "$PROMPT_LINT_LOG" 2>&1; then
      RC_PROMPT=0
    else
      RC_PROMPT=1
      cat "$PROMPT_LINT_LOG"
    fi
  fi
}

# ---------- 门禁 8: 内容元数据（--strict，只卡新增缺失）----------
check_content_metadata() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过内容元数据检查"
    echo "SKIP: (NOT EXECUTED) python not available" > "$META_LOG"
    RC_META=SKIP
  else
    if "$PY_BIN" scripts/check_content_metadata.py --strict > "$META_LOG" 2>&1; then
      RC_META=0
    else
      RC_META=1
      cat "$META_LOG"
    fi
  fi
}

# ---------- 门禁 9: 交互回归（仅 P0 阻断，P1 报告）----------
check_interaction_regression() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过交互回归扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$INTERACTION_LOG"
    RC_INTERACTION=SKIP
  elif ! ls "$ROOT"/lib/**/*.dart >/dev/null 2>&1 \
    && ! find "$ROOT/lib" -name '*.dart' -print -quit 2>/dev/null | grep -q .; then
    echo "  [WARN] lib 下未找到 .dart 文件，跳过交互回归扫描（空扫会假绿）"
    echo "SKIP: (NOT EXECUTED) no .dart under lib" > "$INTERACTION_LOG"
    RC_INTERACTION=SKIP
  else
    if "$PY_BIN" scripts/check_interaction_regression.py > "$INTERACTION_LOG" 2>&1; then
      RC_INTERACTION=0
    else
      RC_INTERACTION=1
      cat "$INTERACTION_LOG"
    fi
  fi
}

# ---------- 门禁 10: 伪拆分形态（基线豁免，只卡新增）----------
check_split_shape() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过伪拆分扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$SPLIT_LOG"
    RC_SPLIT=SKIP
  elif [ ! -f "$ROOT/tool/split_shape_baseline.json" ]; then
    echo "  [WARN] 伪拆分基线缺失（tool/split_shape_baseline.json），跳过"
    echo "SKIP: (NOT EXECUTED) baseline missing" > "$SPLIT_LOG"
    RC_SPLIT=SKIP
  else
    if "$PY_BIN" scripts/check_split_shape.py \
      --baseline tool/split_shape_baseline.json \
      --expect-rule-count 3 > "$SPLIT_LOG" 2>&1; then
      RC_SPLIT=0
    else
      RC_SPLIT=1
      cat "$SPLIT_LOG"
    fi
  fi
}

# ---------- 门禁 11: A 类豁免准入守卫（基线豁免，只卡新增）----------
check_a_class_exemption() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过 A 类豁免准入扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$A_CLASS_LOG"
    RC_ACLASS=SKIP
  elif [ ! -f "$ROOT/tool/a_class_exemption_baseline.json" ]; then
    echo "  [WARN] A 类豁免基线缺失（tool/a_class_exemption_baseline.json），跳过"
    echo "SKIP: (NOT EXECUTED) baseline missing" > "$A_CLASS_LOG"
    RC_ACLASS=SKIP
  elif [ ! -f "$ROOT/scripts/check_split_shape.py" ]; then
    echo "  [WARN] 豁免模式真源缺失（scripts/check_split_shape.py），跳过"
    echo "SKIP: (NOT EXECUTED) exemption source missing" > "$A_CLASS_LOG"
    RC_ACLASS=SKIP
  else
    if "$PY_BIN" scripts/check_a_class_exemption.py \
      --baseline tool/a_class_exemption_baseline.json \
      --expect-rule-count 4 > "$A_CLASS_LOG" 2>&1; then
      RC_ACLASS=0
    else
      RC_ACLASS=1
      cat "$A_CLASS_LOG"
    fi
  fi
}

# ---------- 门禁 13: extension 单块行数（全量卡口；ADR-0004 R-2 批 4 升）----------
check_extension_shape() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过 extension 分块扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$EXT_SHAPE_LOG"
    RC_EXTENSION_SHAPE=SKIP
  elif [ ! -f "$ROOT/tool/extension_shape_baseline.json" ]; then
    echo "SKIP: (NOT EXECUTED) baseline missing" > "$EXT_SHAPE_LOG"
    RC_EXTENSION_SHAPE=SKIP
  else
    if "$PY_BIN" scripts/check_extension_shape.py > "$EXT_SHAPE_LOG" 2>&1; then
      RC_EXTENSION_SHAPE=0
    else
      RC_EXTENSION_SHAPE=1
      cat "$EXT_SHAPE_LOG"
    fi
  fi
}

# ---------- 快道专属: 注入匹配面护栏（5 条匹配头与 lib 源 / 代理逻辑一致）----------
# ★ 2026-12-13 第七批口径变更：本道**只接入 fast**，准出 gate.sh 不调本函数。
#   判据实现体仍在本库单源；RC 变量 RC_INJECT_MATCH，日志 INJECT_MATCH_LOG。
#   观察窗口记法（第八批口径）：连续 2 批 fast 全绿且 SKIP=0 记一档；满两档再议升准出
#   （须主理人复核 / 单批裁定；升准出前本道必须已是 fail-closed —— 第八批已改）。
check_inject_match() {
  # ★ fail-closed（2026-12-13 第八批）：环境不可判定（python 不可用 / 真源缺失）
  #   一律记 FAIL（RC=1），不再记 SKIP 放行。空扫 = 没检查，不能判绿。
  if [ -z "$PY_BIN" ]; then
    echo "  [FAIL] 注入匹配面护栏：未找到可用的 python3 / python，无法执行（fail-closed，不放行）"
    echo "FAIL: (NOT EXECUTED) python3/python not available — fail-closed" > "$INJECT_MATCH_LOG"
    RC_INJECT_MATCH=1
  elif [ ! -f "$ROOT/tool/inject_match_headers.json" ]; then
    echo "  [FAIL] 注入匹配面护栏：匹配头真源缺失 tool/inject_match_headers.json（fail-closed，不放行）"
    echo "FAIL: headers json missing: tool/inject_match_headers.json — fail-closed" > "$INJECT_MATCH_LOG"
    RC_INJECT_MATCH=1
  else
    if "$PY_BIN" scripts/check_inject_match.py > "$INJECT_MATCH_LOG" 2>&1; then
      RC_INJECT_MATCH=0
    else
      RC_INJECT_MATCH=1
      cat "$INJECT_MATCH_LOG"
    fi
  fi
}

# ============================================================================
# 按需触发层（2026-12-09 舰长批「八道降为按需」）
#
# 【纪律】八道**一道不删**，只按「改动面命中」决定本轮跑不跑：
#   · 命中 ⇒ 正常执行，结果进 pass/fail/degraded；
#   · 未命中 ⇒ 打 `[SKIP-按需]` 行，**不计入通过数**，单独计入 `ondemand_skip`，
#     汇总必须显式列出「按需跳过 N 道（名单）」——绝不允许出现「20/20 全绿」
#     却实际跳过的形态。
#   · 按需跳过 ≠ 环境缺失 SKIP：它不阻断退出码（准出仍以 fail/degraded 为准），
#     但在报告与 stdout 上必须可见、可点名。
# ============================================================================

# 收集本轮改动文件集合（仓库根相对 → 剥掉本工程前缀，得到工程相对路径）。
# 覆盖未暂存 / 已暂存 / 未跟踪；rename 取箭头右侧的新路径。
# ★ 2026-12-09 主理人复核补丁：**只读 `git status` 会让准出轮恒跳过**——本仓工作流是
#   「先提交、再跑 full」，准出轮工作树必然干净，于是 8 道按需**永远不跑**。
#   故集合 = `git status`（工作树）+ 未推送提交（`git diff <base>...HEAD`），
#   base 优先 `origin/main`（推送前正好是本批改动全量），取不到再退 `HEAD~1`。
#   读不到 git 时置空集合（此时谓词一律不命中 ⇒ 八道全跳过并点名，fail-closed
#   的反面是「不可判定就不许假装跑过」，可见性由汇总名单兜住）。
GATE_CHANGED=()
gate_base_ref() {
  if git rev-parse --verify -q origin/main >/dev/null 2>&1; then
    printf '%s\n' origin/main
  elif git rev-parse --verify -q HEAD~1 >/dev/null 2>&1; then
    printf '%s\n' HEAD~1
  fi
}
gate_push_one() {
  local f="$1" prefix="$2"
  case "$f" in *" -> "*) f="${f##* -> }" ;; esac
  f="${f#"$prefix"}"
  [ -n "$f" ] && GATE_CHANGED+=("$f")
}
gate_load_changed() {
  GATE_CHANGED=()
  local prefix=""
  prefix="$(git rev-parse --show-prefix 2>/dev/null || true)"
  local line f base
  base="$(gate_base_ref)"
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    gate_push_one "${line#?? }" "$prefix"
  done < <(git -c core.quotepath=false status --porcelain -uall 2>/dev/null)
  if [ -n "$base" ]; then
    while IFS= read -r f; do
      [ -z "$f" ] && continue
      gate_push_one "$f" "$prefix"
    done < <(git -c core.quotepath=false diff --name-only "$base...HEAD" 2>/dev/null)
  fi
  GATE_CHANGED_BASE="${base:-none}"
}

# 谓词：改动集合是否命中任一 glob（$@ = 一组工程相对 glob）。命中返回 0。
gate_changed_hit() {
  local f pat
  for f in "${GATE_CHANGED[@]}"; do
    for pat in "$@"; do
      case "$f" in $pat) return 0 ;; esac
    done
  done
  return 1
}

# 按需调度：$1=道次名 $2=未命中原因 $3=谓词函数名（在本库 pred_* 单源定义）。
# 命中 ⇒ 返回 0（调用方正常跑判据）；未命中 ⇒ 记账 + 打跳过行，返回 1。
ONDEMAND_SKIP_NAMES=()
ondemand_skip=0
gate_ondemand_run() {
  local name="$1"; local reason="$2"; local pred="$3"
  if "$pred"; then
    return 0
  fi
  ondemand_skip=$((ondemand_skip + 1))
  ONDEMAND_SKIP_NAMES+=("$name")
  echo "[SKIP-按需] $name：改动面未命中（$reason）"
  return 1
}

# ── 八道按需谓词（改动面 → 命中 glob；定义单源在此，gate.sh 只传道次名）──
# 改动路径已剥掉本工程前缀（工程相对）；仓库根级目录（.ai / .agents）保持原样。
pred_coverage() {
  gate_changed_hit "lib/*.dart" "test/*.dart"
}
pred_skills_links() {
  gate_changed_hit "**/SKILL.md" ".agents/*" "lib/services/skills_*" \
    "lib/services/skill_registry.dart" "lib/services/*kb_content*" \
    "scripts/link_skills.py" "scripts/check_skills_links.py"
}
pred_flag_contract() {
  gate_changed_hit "lib/*.dart" "test/*.dart" "tool/flag_contract_baseline.json"
}
pred_adr() {
  gate_changed_hit "*.md" "**/*.md"
}
pred_hook_sync() {
  gate_changed_hit "scripts/git-hooks/*" "scripts/install-git-hooks.ps1" \
    "scripts/check_hook_sync.py"
}
pred_ledger() {
  # 2026-12-09 主理人复核：原来只认 `scripts/gate.sh` / `scripts/gate-fast.sh` 两个确切路径，
  # 抽库后脚本改动落在 `scripts/lib/**` 就漏判 ⇒ 改成 `scripts/*`（case 的 * 可跨 /）。
  gate_changed_hit ".ai/*" "lib/*.dart" "scripts/*"
}
pred_prompt_volume() {
  gate_changed_hit "lib/services/skills_*" "lib/services/*kb_content*" \
    "lib/services/skill_registry.dart" "test/snapshots/*" \
    "lib/services/agent_skills.dart" \
    "pins.json" "tool/pins.json" "tool/pins_derive.py" "tool/check_prompt_volume.py" \
    "tool/approved_baseline.json"
}
pred_l0b() {
  gate_changed_hit "lib/services/syndrome_kb_content_manual_*.dart" \
    "lib/services/syndrome_kb_content.dart" ".ai/**/*.md"
}

# ---------- 门禁 12: Skill 公共库链接（ADR-C115）----------
check_skills_links() {
  if [ -n "$PY_BIN" ]; then
    if "$PY_BIN" scripts/check_skills_links.py . > "$SKILLS_LINKS_LOG" 2>&1; then
      RC_SKILLS_LINKS=0
    else
      RC_SKILLS_LINKS=1
      cat "$SKILLS_LINKS_LOG"
    fi
  else
    echo "  [WARN] 未找到 python3 / python，跳过 Skill 公共库链接校验"
    echo "SKIP: (NOT EXECUTED) python not available" > "$SKILLS_LINKS_LOG"
    RC_SKILLS_LINKS=SKIP
  fi
}

# ---------- 门禁 14: flag 变更须同步测试契约 ----------
check_flag_contract() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3/ python，跳过 flag 契约扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$FLAG_CONTRACT_LOG"
    RC_FLAG_CONTRACT=SKIP
  elif [ ! -f "$ROOT/tool/flag_contract_baseline.json" ]; then
    echo "  [WARN] flag 基线缺失（tool/flag_contract_baseline.json），跳过"
    echo "SKIP: (NOT EXECUTED) baseline missing" > "$FLAG_CONTRACT_LOG"
    RC_FLAG_CONTRACT=SKIP
  else
    if "$PY_BIN" scripts/check_flag_contract.py > "$FLAG_CONTRACT_LOG" 2>&1; then
      RC_FLAG_CONTRACT=0
    else
      RC_FLAG_CONTRACT=1
      cat "$FLAG_CONTRACT_LOG"
    fi
  fi
}

# ---------- 门禁 15: ADR 悬空引用 ----------
check_adr_dangling() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过 ADR 悬空扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$ADR_DANGLING_LOG"
    RC_ADR_DANGLING=SKIP
  elif [ ! -d "$ROOT/../.ai/adr" ]; then
    echo "  [WARN] 未找到 ADR 目录（$ROOT/../.ai/adr），跳过"
    echo "SKIP: (NOT EXECUTED) adr dir missing" > "$ADR_DANGLING_LOG"
    RC_ADR_DANGLING=SKIP
  else
    if "$PY_BIN" scripts/check_adr_dangling.py > "$ADR_DANGLING_LOG" 2>&1; then
      RC_ADR_DANGLING=0
    else
      RC_ADR_DANGLING=1
      cat "$ADR_DANGLING_LOG"
    fi
  fi
}

# ---------- 门禁 16: hook 副本↔源文件同步 ----------
# 退出码契约（2026-12-18 统一）：0 一致 / 1 漂移 / 2 环境不可判定（副本未安装）
#   / 3 源 hook 缺失。**rc=2 记 SKIP 而非 FAIL**（首次 clone 未装 hook 不是漂移），
#   rc=1/3 记 FAIL（漂移 / 真源缺失都是真缺陷）。
#   ★ 多 hook 聚合优先级 3 > 1 > 2 > 0（实现见 scripts/check_hook_sync.py
#   aggregate_rc）：任一 1/3 即 FAIL，仅全 2 或 0+2 混合才 SKIP。
#   旧实现 max() 会把「漂移(1)+未安装(2)」误聚合成 2 ⇒ 漂移被降级成 SKIP。
check_hook_sync() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过 hook 同步扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$HOOK_SYNC_LOG"
    RC_HOOK_SYNC=SKIP
  else
    "$PY_BIN" scripts/check_hook_sync.py > "$HOOK_SYNC_LOG" 2>&1
    local _hs_rc=$?
    case "$_hs_rc" in
      0) RC_HOOK_SYNC=0 ;;
      2) RC_HOOK_SYNC=SKIP; cat "$HOOK_SYNC_LOG" ;;
      *) RC_HOOK_SYNC=1; cat "$HOOK_SYNC_LOG" ;;
    esac
  fi
}

# ---------- 门禁 17: 台账新鲜度（含 V 系列子检查，并入本道判定）----------
check_ledger_freshness() {
  VS_FAIL=""
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过台账新鲜度扫描"
    echo "SKIP: (NOT EXECUTED) python not available" > "$LEDGER_FRESH_LOG"
    RC_LEDGER_FRESH=SKIP
  else
    if "$PY_BIN" scripts/check_ledger_freshness.py > "$LEDGER_FRESH_LOG" 2>&1; then
      RC_LEDGER_FRESH=0
    else
      RC_LEDGER_FRESH=1
      cat "$LEDGER_FRESH_LOG"
    fi
    # V 系列并入门禁 17（本道子检查，不新开道次）。
    local _vchk _vlog
    for _vchk in check_v7_gate_count.py check_v1_layering.py \
                 check_v3_model_branch.py check_v3_vendor_literal.py; do
      _vlog="$OUT_DIR/sub_${_vchk%.py}.txt"
      if "$PY_BIN" "scripts/$_vchk" > "$_vlog" 2>&1; then
        echo "  [VOK] $_vchk"
      else
        VS_FAIL="$VS_FAIL $_vchk"
        echo "  [VFAIL] $_vchk（判据见 $OUT_DIR/sub_${_vchk%.py}.txt 末 20 行）"
        tail -n 20 "$_vlog" | sed 's/^/        /'
      fi
    done
    if [ -n "$VS_FAIL" ]; then
      echo "  V 系列子检查未过：$VS_FAIL（并入本道判定，不新开道次）"
      RC_LEDGER_FRESH=1
    fi
  fi
}

# ---------- 门禁 18: prompt 体积红线 + pins 派生复现臂 ----------
check_prompt_volume() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过 prompt 体积检查"
    echo "SKIP: (NOT EXECUTED) python not available" > "$PROMPT_VOLUME_LOG"
    RC_PROMPT_VOLUME=SKIP
  elif [ ! -f "$ROOT/test/snapshots/skill_prompt_anchor.json" ]; then
    echo "  [WARN] 锚点快照缺失（先跑 UPDATE_SNAPSHOTS=true flutter test test/services/skill_prompt_anchor_test.dart），跳过"
    echo "SKIP: (NOT EXECUTED) anchor snapshot missing" > "$PROMPT_VOLUME_LOG"
    RC_PROMPT_VOLUME=SKIP
  else
    if "$PY_BIN" tool/check_prompt_volume.py > "$PROMPT_VOLUME_LOG" 2>&1; then
      RC_PROMPT_VOLUME=0
    else
      RC_PROMPT_VOLUME=1
      cat "$PROMPT_VOLUME_LOG"
    fi
    # pins 派生复现臂（T-20261204-18）：只置同一个 RC_PROMPT_VOLUME，不新开道次。
    # ★ 2026-12-18 归因修正：本臂内部跑 `flutter test`（pins_derive.py 的 6 个
    #   anchor 测试），**隐性依赖 Flutter**，此前未声明 ⇒ 无 Flutter 环境下本臂
    #   必然失败，却被记成「prompt 体积红」（误报成内容回涨）。现先判 Flutter：
    #   · 不可用 ⇒ 归因**环境缺失**，记 SKIP（不冒充 PASS、不计入 prompt 体积红）；
    #     已在前面判红的体积红线**保持红**（不被 SKIP 覆盖）。
    #   · 可用 ⇒ 照旧跑，锚点真实不一致仍判红。
    if [ -f "$ROOT/tool/pins_derive.py" ]; then
      if ! command -v flutter >/dev/null 2>&1; then
        echo "  [SKIP] 未找到 flutter ⇒ pins 派生复现臂环境不可判定（不归因为 prompt 体积红）"
        echo "SKIP: (NOT EXECUTED) flutter not available" > "$PINS_CHECK_LOG"
        if [ "$RC_PROMPT_VOLUME" = "0" ]; then
          RC_PROMPT_VOLUME=SKIP
        fi
      elif "$PY_BIN" tool/pins_derive.py --check > "$PINS_CHECK_LOG" 2>&1; then
        echo "  $(tail -n 1 "$PINS_CHECK_LOG")"
      else
        RC_PROMPT_VOLUME=1
        echo "  [FAIL] pins 派生复现臂红（pins_derive.py --check）⇒ 快照 / pins.json 与 lib 脱钩"
        cat "$PINS_CHECK_LOG"
      fi
    else
      RC_PROMPT_VOLUME=1
      echo "  [FAIL] tool/pins_derive.py 缺失 ⇒ 复现臂无法执行（fail-closed）"
    fi
  fi
}

# ---------- 门禁 19: L0-b 分片外依赖静态审计 ----------
check_l0b() {
  if [ -z "$PY_BIN" ]; then
    echo "  [WARN] 未找到 python3 / python，跳过 L0-b 审计"
    echo "SKIP: (NOT EXECUTED) python not available" > "$L0B_LOG"
    RC_L0B=SKIP
  else
    if "$PY_BIN" tool/check_l0b.py --root "$ROOT" --out "$L0B_JSON" > "$L0B_LOG" 2>&1; then
      RC_L0B=0
    else
      RC_L0B=1
      cat "$L0B_LOG"
    fi
  fi
}
