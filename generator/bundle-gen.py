#!/usr/bin/env python3
"""bundle-gen.py — 按硬件配置生成 RISC-V 测试执行包（riscv-bundle v0）

输入:  hw-config.yaml（硬件配置，isa 唯一必填）
输出:  bundles/bundle-<board>-<date>.tar.gz
       ├── manifest.yaml         测试清单（含每文件 sha256、裁剪摘要）
       ├── hw-config.yaml        生成时使用的配置（原样回执）
       ├── tests/                裁剪后的测试 + expect.env + groups.txt + .meta
       ├── runner.sh             厂商侧单入口
       └── results-schema.json   结果回传格式定义
"""
import argparse
import datetime
import hashlib
import re
import shutil
import sys
import tarfile
from pathlib import Path

try:
    import yaml
except ImportError:
    sys.exit("需要 PyYAML: pip install pyyaml")

SCHEMA_VERSION = "v1"
ISA_RE = re.compile(r"^rv(32|64)([a-z]+)(?:_[a-z0-9]+)*$")


def die(msg):
    print(f"[ERROR] {msg}", file=sys.stderr)
    sys.exit(1)


def parse_isa(isa):
    """返回 (单字母扩展集合, 多字母扩展集合)."""
    m = ISA_RE.match(isa)
    if not m:
        die(f"isa 格式非法: {isa!r}（期望 rv32|64<单字母>[_<多字母>]*）")
    singles = set(m.group(2))
    multis = set(isa.split("_")[1:]) if "_" in isa else set()
    return singles, multis


def load_hw_config(path):
    if not path.exists():
        die(f"hw-config 不存在: {path}")
    cfg = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
    if "isa" not in cfg:
        die("hw-config 缺少必填字段 isa")
    singles, multis = parse_isa(cfg["isa"])
    exts = singles | multis
    if "extensions" in cfg and cfg["extensions"] is not None:
        given = set(cfg["extensions"])
        if given != exts:
            die(f"extensions 与 isa 不一致: isa 解析出 {sorted(exts)}，"
                f"extensions 声明 {sorted(given)}")
    cfg["_exts"] = exts
    cfg["_singles"] = singles
    return cfg


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


TEXT_SUFFIXES = (".sh", ".py", ".env", ".txt", ".yaml", ".yml", ".json", ".md")


def copy_text(src, dst):
    """以 LF 行尾复制文本文件（杜绝 Windows CRLF 混入执行包，guest bash 无法解析 CRLF）。"""
    data = src.read_bytes().replace(b"\r\n", b"\n")
    dst.write_bytes(data)
    return dst


def included(requires, exts):
    return set(requires or []) <= exts


def main():
    ap = argparse.ArgumentParser(description="riscv-bundle 测试执行包生成器")
    ap.add_argument("--config", required=True, type=Path, help="hw-config YAML")
    ap.add_argument("--tests", default=Path("tests-src/tests.yaml"), type=Path)
    ap.add_argument("--src", default=Path("tests-src"), type=Path)
    ap.add_argument("--out", default=Path("bundles"), type=Path)
    ap.add_argument("--name", default=None, help="覆盖 bundle 名（默认 bundle-<board>-<date>）")
    args = ap.parse_args()

    repo_root = Path(__file__).resolve().parent.parent

    # 相对路径均以仓库根解析（支持在任意 cwd 下调用）
    config = args.config if args.config.is_absolute() else repo_root / args.config
    tests_yaml = args.tests if args.tests.is_absolute() else repo_root / args.tests
    src = args.src if args.src.is_absolute() else repo_root / args.src
    out = args.out if args.out.is_absolute() else repo_root / args.out

    cfg = load_hw_config(config)
    exts = cfg["_exts"]
    board = cfg.get("board") or config.stem

    tsrc = yaml.safe_load(tests_yaml.read_text(encoding="utf-8"))
    if (tsrc or {}).get("schema_version") != SCHEMA_VERSION:
        die("tests.yaml schema_version 必须是 v1")

    bundle_id = args.name or f"bundle-{board}-{datetime.date.today():%Y%m%d}"
    stage = out / bundle_id
    if stage.exists():
        shutil.rmtree(stage)
    (stage / "tests").mkdir(parents=True)

    manifest_items, excluded, groups = [], [], []

    for item in tsrc["items"]:
        req = item.get("requires") or []
        if not included(req, exts):
            excluded.append({"id": item["id"], "reason": f"requires {req} 不在配置扩展中"})
            continue
        tid = item["id"]
        tdir = stage / "tests" / tid
        tdir.mkdir(parents=True)
        files = []
        # 测试脚本
        script = src / item["path"]
        if not script.exists():
            die(f"测试脚本缺失: {script}")
        dst = tdir / script.name
        if script.suffix in TEXT_SUFFIXES:
            copy_text(script, dst)
        else:
            shutil.copy2(script, dst)
        files.append({"path": f"tests/{tid}/{script.name}", "sha256": sha256_file(dst)})
        # kselftest：整树拷贝预编译产物（build/ 下含各子目录二进制 + run_mmap.sh）
        if tid == "kselftest":
            tree = src / "build" / tid
            if not (tree / "hwprobe" / "hwprobe").exists():
                die(f"kselftest 预构建产物缺失: {tree}（先运行 scripts/build-tests.sh）")
            for f in sorted(tree.rglob("*")):
                if not f.is_file():
                    continue
                rel = f.relative_to(tree)
                fdst = tdir / "build" / rel
                fdst.parent.mkdir(parents=True, exist_ok=True)
                if f.suffix in TEXT_SUFFIXES:
                    copy_text(f, fdst)
                else:
                    shutil.copy2(f, fdst)
                files.append({"path": f"tests/{tid}/build/{rel.as_posix()}",
                              "sha256": sha256_file(fdst)})
        else:
            # 附带文件（预编译产物 / 辅助脚本）
            for fname in item.get("files") or []:
                fsrc = src / "build" / tid / fname
                if not fsrc.exists():
                    die(f"预构建产物缺失: {fsrc}（先运行 scripts/build-tests.sh）")
                (tdir / "build").mkdir(exist_ok=True)
                fdst = tdir / "build" / fname
                if fsrc.suffix in TEXT_SUFFIXES:
                    copy_text(fsrc, fdst)
                else:
                    shutil.copy2(fsrc, fdst)
                files.append({"path": f"tests/{tid}/build/{fname}", "sha256": sha256_file(fdst)})
        entry = {"id": tid, "requires": req, "files": files}
        if item.get("expect_exts_from_config"):
            entry["expect_exts_from_config"] = True
        # kselftest 子项裁剪 + run-table
        if tid == "kselftest":
            rows, kf = [], []
            sub_included, sub_excluded = [], []
            for si in item.get("items") or []:
                sreq = si.get("requires") or []
                if not included(sreq, exts):
                    sub_excluded.append({"id": si["id"], "reason": f"requires {sreq} 不在配置扩展中"})
                    continue
                sub_included.append(si)
                rows.append(f"{si['subdir']}|{si['bin']}|{si['timeout']}")
                if (si.get("expected_fail_when") or []) and included(si["expected_fail_when"], exts):
                    kf.append(f"{si['subdir']}/{si['bin']}")
            table = [f"KNOWN_FAILURES: {' '.join(kf)}"] + rows
            (tdir / "run-table.txt").write_text("\n".join(table) + "\n", encoding="utf-8")
            entry["sub_items"] = sub_included
            entry["sub_excluded"] = sub_excluded
            manifest_items.append(entry)
            groups.append((tid, 900))
        else:
            manifest_items.append(entry)
            groups.append((tid, 120))

    # expect.env：单字母扩展期望 + 预编译模式
    required_exts = ",".join(sorted(cfg["_singles"]))
    (stage / "tests" / "expect.env").write_text(
        f"REQUIRED_EXTS={required_exts}\nSKIP_BUILD=1\nKSELFTEST_BUILD=skip\n",
        encoding="utf-8")

    # groups.txt：runner 的执行表（组|超时秒）
    (stage / "tests" / "groups.txt").write_text(
        "\n".join(f"{g}|{t}" for g, t in groups) + "\n", encoding="utf-8")

    # hw-config 回执（原样复制输入）
    shutil.copy2(config, stage / "hw-config.yaml")
    hw_ref = sha256_file(stage / "hw-config.yaml")

    # runner 模板
    rsrc = Path(__file__).parent / "runner-template.sh"
    shutil.copy2(rsrc, stage / "runner.sh")
    (stage / "runner.sh").chmod(0o755)

    # results-schema 定义
    shutil.copy2(Path(__file__).parent / "results-schema.json", stage / "results-schema.json")

    # manifest（在 refs 计算前定稿）
    manifest = {
        "schema_version": SCHEMA_VERSION,
        "bundle_id": bundle_id,
        "generated": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "hw_config": {"isa": cfg["isa"], "board": board},
        "items": manifest_items,
        "excluded": excluded,
    }
    manifest_text = yaml.safe_dump(manifest, sort_keys=False, allow_unicode=True)
    (stage / "manifest.yaml").write_text(manifest_text, encoding="utf-8")
    manifest_ref = sha256_file(stage / "manifest.yaml")

    # tests/.meta：runner 结果回填所需的引用
    (stage / "tests" / ".meta").write_text(
        f"BUNDLE_ID={bundle_id}\nSCHEMA_VERSION={SCHEMA_VERSION}\n"
        f"TARGET={board}\nMANIFEST_REF={manifest_ref}\nHW_CONFIG_REF={hw_ref}\n",
        encoding="utf-8")

    # 打包
    out.mkdir(exist_ok=True)
    tarball = out / f"{bundle_id}.tar.gz"
    with tarfile.open(tarball, "w:gz") as tar:
        tar.add(stage, arcname=bundle_id)
    print(f"bundle: {tarball} ({tarball.stat().st_size} bytes)")
    print(f"manifest_ref: {manifest_ref}\nhw_config_ref: {hw_ref}")
    print(f"\n包含 {len(manifest_items)} 组 / 排除 {len(excluded)} 项:")
    for e in excluded:
        print(f"  - {e['id']}: {e['reason']}")
    if any("sub_excluded" in i and i["sub_excluded"] for i in manifest_items):
        print("子项裁剪:")
        for i in manifest_items:
            for se in i.get("sub_excluded") or []:
                print(f"  - {se['id']}: {se['reason']}")


if __name__ == "__main__":
    main()
