#!/usr/bin/env python3
"""check-results.py — 解析厂商回传的 results.json，产出对比表（DoD 第 4 条）。

用法:
  python3 generator/check-results.py results/a/results.json results/b/results.json
  python3 generator/check-results.py --convert-li3a k1-results.json > k1-v1-results.json
"""
import argparse
import json
import sys
from pathlib import Path


def to_v1(d, path):
    """把任意已知格式归一化到 v1 数组结构。"""
    if isinstance(d.get("tests"), list):
        return d
    if isinstance(d.get("tests"), dict):
        # K1 真机线（Acidmoon）map 结构 → v1
        items = []
        for name, val in d["tests"].items():
            if isinstance(val, dict):
                items.append({"test": name, **val})
            else:
                items.append({"test": name, "status": val})
        st = [i.get("status") for i in items]
        return {
            "schema_version": "v1",
            "bundle_id": None,
            "target": d.get("target"),
            "date": d.get("date"),
            "manifest_ref": None,
            "hw_config_ref": None,
            "tests": items,
            "summary": {"total": len(items),
                        "pass": st.count("PASS"), "fail": st.count("FAIL"),
                        "skip": st.count("SKIP"), "xfail": st.count("XFAIL"),
                        "xpass": st.count("XPASS"),
                        "overall": d.get("overall") or ("FAIL" if "FAIL" in st else "PASS")},
        }
    sys.exit(f"[ERROR] {path}: 无法识别的结果格式")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results", nargs="*", help="results.json 路径")
    ap.add_argument("--convert-li3a", action="store_true",
                    help="仅把 K1 线 map 结构转成 v1 并打印（不生成对比表）")
    args = ap.parse_args()

    docs = []
    for p in args.results:
        raw = json.loads(Path(p).read_text(encoding="utf-8"))
        docs.append((p, to_v1(raw, p)))

    if args.convert_li3a and len(docs) == 1:
        json.dump(docs[0][1], sys.stdout, ensure_ascii=False, indent=2)
        return

    # 对比表：所有结果里出现过的测试名并集
    names = []
    for _, d in docs:
        for t in d["tests"]:
            if t["test"] not in names:
                names.append(t["test"])

    header = ["result"] + names + ["overall"]
    print(" | ".join(header))
    print(" | ".join(["---"] * len(header)))
    for path, d in docs:
        by_name = {t["test"]: t.get("status", "?") for t in d["tests"]}
        row = [f"{d.get('bundle_id') or d.get('target') or path}"]
        row += [by_name.get(n, "—") for n in names]
        row += [d["summary"]["overall"]]
        print(" | ".join(row))
    print()
    print("状态语义: PASS/FAIL/SKIP/XFAIL(已知上游失败)/XPASS(上游已修复)/—(该包不含此测试)")


if __name__ == "__main__":
    main()
