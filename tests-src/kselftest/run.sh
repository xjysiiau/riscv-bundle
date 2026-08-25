#!/bin/bash
# tests/kselftest/run.sh — bundle 版
# 运行内核官方 selftests/riscv 的预编译产物。与 #49 版差异：
#   - 测试表从 run-table.txt 读取（生成器按 hw-config 裁剪后烘焙）；
#   - run_mmap.sh 随包携带（不再依赖 KERNEL_SRC）；
#   - 官方运行前提照旧：vector 测试在其构建目录内运行；mm 经 run_mmap.sh
#     （ulimit -s unlimited 才切 bottom-up 布局）。
set -u

SD=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$SD/build}
WORK="$OUT/kselftest-work"
ST_OUT="$SD/build"          # 预编译产物树（随包）
TABLE="$SD/run-table.txt"
mkdir -p "$WORK"

[ -f "$SD/../expect.env" ] && . "$SD/../expect.env"

# ------------------------------------------------------------ run table ----
# 格式: 首行可选 "KNOWN_FAILURES: abi/pointer_masking ..."；其余行 subdir|bin|timeout
KNOWN_FAILURES=""
while IFS= read -r line; do
  [ -z "$line" ] && continue
  case "$line" in
    \#*) continue ;;
    KNOWN_FAILURES:*) KNOWN_FAILURES="${line#KNOWN_FAILURES:}" ;;
  esac
done < "$TABLE"

is_known_fail() {
  local t="$1" k
  for k in $KNOWN_FAILURES; do
    [ "$t" = "$k" ] && return 0
  done
  return 1
}

# ------------------------------------------------------------ run one ----
# run_one <subdir> <bin> <timeout>
run_one() {
  local sub="$1" bin="$2" tmo="${3:-90}"
  local dir="$ST_OUT/$sub" log="$WORK/${sub}_${bin}.log"
  if [ ! -x "$dir/$bin" ]; then
    echo "$sub/$bin : SKIP (not built)"
    echo "{\"test\":\"kselftest/$sub/$bin\",\"status\":\"SKIP\",\"reason\":\"not built\"}" > "$WORK/${sub}_${bin}.json"
    return 0
  fi
  (cd "$dir" && timeout "$tmo" "./$bin") > "$log" 2>&1
  local rc=$?
  if [ $rc -eq 0 ] && ! grep -q '^not ok' "$log"; then
    if is_known_fail "$sub/$bin"; then
      echo "$sub/$bin : XPASS (known failure no longer reproduces - upstream may have fixed it)"
      echo "{\"test\":\"kselftest/$sub/$bin\",\"status\":\"XPASS\"}" > "$WORK/${sub}_${bin}.json"
    else
      echo "$sub/$bin : PASS"
      echo "{\"test\":\"kselftest/$sub/$bin\",\"status\":\"PASS\"}" > "$WORK/${sub}_${bin}.json"
    fi
  else
    if is_known_fail "$sub/$bin"; then
      echo "$sub/$bin : XFAIL (known failure, see docs/findings-pointer-masking.md)"
      grep -E '^(not ok|# FAILED|# Totals)' "$log" | head -3 | sed 's/^/    /'
      echo "{\"test\":\"kselftest/$sub/$bin\",\"status\":\"XFAIL\",\"rc\":$rc}" > "$WORK/${sub}_${bin}.json"
    else
      echo "$sub/$bin : FAIL (rc=$rc)"
      grep -E '^(not ok|# FAILED|# Totals)' "$log" | head -4 | sed 's/^/    /'
      echo "{\"test\":\"kselftest/$sub/$bin\",\"status\":\"FAIL\",\"rc\":$rc}" > "$WORK/${sub}_${bin}.json"
    fi
  fi
}

# ------------------------------------------------------------ mm 特例 ----
run_mm() {
  local tmo="$1"
  local MMLOG="$WORK/mm.log"
  if [ -x "$ST_OUT/mm/mmap_bottomup" ] && [ -f "$ST_OUT/run_mmap.sh" ]; then
    (cd "$ST_OUT/mm" && timeout "$tmo" bash "$ST_OUT/run_mmap.sh") > "$MMLOG" 2>&1
    if grep -q '^not ok' "$MMLOG"; then
      echo "mm (run_mmap.sh) : FAIL"
      echo '{"test":"kselftest/mm/run_mmap.sh","status":"FAIL"}' > "$WORK/mm.json"
    else
      echo "mm (run_mmap.sh) : PASS"
      echo '{"test":"kselftest/mm/run_mmap.sh","status":"PASS"}' > "$WORK/mm.json"
    fi
  else
    echo "mm (run_mmap.sh) : SKIP (not built)"
    echo '{"test":"kselftest/mm/run_mmap.sh","status":"SKIP","reason":"not built"}' > "$WORK/mm.json"
  fi
}

# ------------------------------------------------------------ 执行表 ----
echo
echo "[run] table: $TABLE"
while IFS= read -r line; do
  [ -z "$line" ] && continue
  case "$line" in
    \#*|KNOWN_FAILURES:*) continue ;;
  esac
  sub="${line%%|*}"; rest="${line#*|}"
  bin="${rest%%|*}"; tmo="${rest#*|}"
  if [ "$sub" = "mm" ] && [ "$bin" = "run_mmap.sh" ]; then
    run_mm "$tmo"
  else
    run_one "$sub" "$bin" "$tmo"
  fi
done < "$TABLE"

# ------------------------------------------------------------ aggregate ----
python3 - "$WORK" "$OUT" <<'PY'
import json, sys, glob, os
work, out = sys.argv[1], sys.argv[2]
items = []
for f in sorted(glob.glob(os.path.join(work, '*.json'))):
    try:
        items.append(json.load(open(f)))
    except Exception as e:
        items.append({"file": os.path.basename(f), "error": str(e)})
st = [i.get("status") for i in items]
executed = sum(1 for s in st if s in ("PASS", "FAIL", "XFAIL"))
if executed == 0:
    overall = "FAIL"
    reason = "no tests executed (missing binaries?)"
else:
    overall = "FAIL" if "FAIL" in st else "PASS"
    reason = ""
summary = {"test": "kselftest", "status": overall,
           "pass": st.count("PASS"), "fail": st.count("FAIL"), "skip": st.count("SKIP"),
           "xfail": st.count("XFAIL"), "xpass": st.count("XPASS"),
           "tests": items}
if reason:
    summary["reason"] = reason
json.dump(summary, open(os.path.join(out, "kselftest.json"), "w"), indent=2)
print("kselftest summary: %s (pass=%d fail=%d skip=%d xfail=%d xpass=%d)%s" % (
    overall, st.count("PASS"), st.count("FAIL"), st.count("SKIP"),
    st.count("XFAIL"), st.count("XPASS"),
    " - " + reason if reason else ""))
PY

grep -q '"status": "FAIL"' "$OUT/kselftest.json" && exit 1 || exit 0
