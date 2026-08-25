#!/bin/bash
# runner.sh — 厂商侧单入口（由 bundle-gen 烘焙进执行包）
# 依次执行 tests/groups.txt 里的每个组（continue-on-fail，单项超时），
# 最后把各组 json 汇总为 results.json（含 manifest_ref / hw_config_ref）。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
RESULTS=${RESULTS_DIR:-$HERE/results}
mkdir -p "$RESULTS"

. "$HERE/tests/.meta"
# 导出 expect.env（SKIP_BUILD/KSELFTEST_BUILD/REQUIRED_EXTS），子进程可见
set -a
. "$HERE/tests/expect.env"
set +a

echo "===== riscv-bundle runner ====="
echo "bundle : $BUNDLE_ID"
echo "target : $TARGET"
echo "results: $RESULTS"

overall=PASS
while IFS= read -r line; do
  [ -z "$line" ] && continue
  case "$line" in \#*) continue ;; esac
  g="${line%%|*}"; tmo="${line#*|}"
  echo
  echo "===================== group: $g (timeout ${tmo}s) ====================="
  if OUT="$RESULTS" timeout "$tmo" bash "$HERE/tests/$g/run.sh"; then
    echo "[$g] OK"
    if [ ! -f "$RESULTS/$g.json" ]; then
      echo "{\"test\":\"$g\",\"status\":\"ERROR\",\"reason\":\"组通过但未产出结果文件\"}" > "$RESULTS/$g.json"
      echo "[$g] WARNING: no json output (recorded as ERROR)"
    fi
  else
    echo "[$g] FAILED"
    overall=FAIL
    if [ ! -f "$RESULTS/$g.json" ]; then
      echo "{\"test\":\"$g\",\"status\":\"ERROR\",\"reason\":\"组退出非零且未产出结果文件\"}" > "$RESULTS/$g.json"
    fi
  fi
done < "$HERE/tests/groups.txt"

# ------------------------------------------------------------ aggregate ----
python3 - "$RESULTS" "$BUNDLE_ID" "$TARGET" "$SCHEMA_VERSION" "$MANIFEST_REF" "$HW_CONFIG_REF" <<'PY'
import json, sys, glob, os, datetime
results, bundle_id, target, schema_version, manifest_ref, hw_ref = sys.argv[1:7]
items = []
# cpuinfo.json / vector.json 是单项；kselftest.json 含嵌套 tests 列表
for f in sorted(glob.glob(os.path.join(results, '*.json'))):
    base = os.path.basename(f)
    if base == 'results.json':
        continue
    try:
        d = json.load(open(f))
    except Exception as e:
        items.append({"test": base, "status": "ERROR", "error": str(e)})
        continue
    if isinstance(d.get("tests"), list):
        items.extend(d["tests"])
    else:
        items.append(d)
st = [i.get("status") for i in items]
executed = sum(1 for s in st if s in ("PASS", "FAIL", "XFAIL"))
if executed == 0:
    overall = "FAIL"
else:
    overall = "FAIL" if ("FAIL" in st or "ERROR" in st) else "PASS"
out = {
    "schema_version": schema_version,
    "bundle_id": bundle_id,
    "target": target,
    "date": datetime.datetime.now().strftime("%Y%m%d-%H%M%S"),
    "manifest_ref": manifest_ref,
    "hw_config_ref": hw_ref,
    "tests": items,
    "summary": {
        "total": len(items),
        "pass": st.count("PASS"), "fail": st.count("FAIL"), "skip": st.count("SKIP"),
        "xfail": st.count("XFAIL"), "xpass": st.count("XPASS"),
        "overall": overall,
    },
}
json.dump(out, open(os.path.join(results, "results.json"), "w"), indent=2)
print("results.json:", overall, "(pass=%d fail=%d skip=%d xfail=%d xpass=%d)" % (
    out["summary"]["pass"], out["summary"]["fail"], out["summary"]["skip"],
    out["summary"]["xfail"], out["summary"]["xpass"]))
PY

FINAL=$(grep -o '"overall": "[A-Z]*"' "$RESULTS/results.json" | head -1 | cut -d'"' -f4)
echo "OVERALL: ${FINAL:-FAIL}"
grep -q '"overall": "PASS"' "$RESULTS/results.json" && exit 0 || exit 1
