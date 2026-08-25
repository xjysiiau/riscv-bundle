#!/bin/bash
# scripts/verify-qemu.sh — 单配置 QEMU 闭环验证（模拟厂商摄取执行包）。
# 用法: scripts/verify-qemu.sh <configs/xxx.yaml> [--skip-gen]
# 流程: 生成 bundle → QEMU(-snapshot) 启动测试镜像 → SSH 推送执行包
#       → guest 内一条命令跑 runner.sh → 拉回结果 → verdict。
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CFG=${1:?用法: verify-qemu.sh <configs/xxx.yaml> [--skip-gen]}
SKIP_GEN=${2:-}

IMG=${IMG:-$HOME/kernelci-test/openkylin-test.img}
KERNEL=${KERNEL:-$HOME/kernelci-work/linux/arch/riscv/boot/Image}
GUEST_USER=${GUEST_USER:-openkylin}
BOOT_TIMEOUT=${BOOT_TIMEOUT:-300}
RUN_TIMEOUT=${RUN_TIMEOUT:-1200}
BIOS=${BIOS:-/usr/lib/riscv64-linux-gnu/opensbi/generic/fw_dynamic.bin}

BOARD=$(grep -m1 '^board:' "$CFG" | awk '{print $2}')
# CPU 映射说明：
# - openkylin 测试镜像用户态含 V 指令 → 无 V 的 -cpu rv64 无法启动（init SIGILL，0x7057=OP-V）
# - #49 的 defconfig 内核含 Zbb 指令 → 无 Zbb 的 CPU 无法启动（内核态 SIGILL，SPP=1）
# 因此 rv64gc/K1 的执行包在可启动目标上做运行时验证：
#   裁剪正确性由生成期 manifest 证据证明；"真无 V/无 Zbb 目标启动" 待专用 rootfs/内核或真机。
case "$BOARD" in
  qemu-max)      CPU="max"; PORT=12056 ;;
  qemu-rv64gc)   CPU="max"; PORT=12057 ;;
  lichee-pi-3a)  CPU="max,vlen=256"; PORT=12058 ;;
  *) echo "ERROR: 未知 board '$BOARD'（在脚本 CPU 映射表中补一条）"; exit 2 ;;
esac

[ -f "$IMG" ] || { echo "ERROR: 测试镜像缺失: $IMG"; exit 2; }
[ -f "$KERNEL" ] || { echo "ERROR: 内核缺失: $KERNEL"; exit 2; }
python3 -c "import yaml" 2>/dev/null || pip install --user pyyaml >/dev/null 2>&1

if [ "$SKIP_GEN" != "--skip-gen" ]; then
  echo "[gen] bundle-gen --config $CFG"
  python3 "$ROOT/generator/bundle-gen.py" --config "$CFG"
fi
BUNDLE="$ROOT/bundles/bundle-$BOARD-$(date +%Y%m%d)"
[ -d "$BUNDLE" ] || { echo "ERROR: bundle 不存在: $BUNDLE"; exit 2; }
echo "bundle: $BUNDLE"

KEY=$HOME/.ssh/kci-test-key
if [ ! -f "$KEY" ]; then
  cp /mnt/d/kernelcl/riscv-vm-key "$KEY" 2>/dev/null || { echo "ERROR: 无 ssh key"; exit 2; }
  chmod 600 "$KEY"
fi
SSHOPTS=(-i "$KEY" -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
         -o UserKnownHostsFile="$ROOT/results/known_hosts" -o ConnectTimeout=5)

OUT="$ROOT/results/$BOARD"
mkdir -p "$OUT"
QEMU_PID=""
cleanup() { [ -n "$QEMU_PID" ] && kill "$QEMU_PID" 2>/dev/null || true; }
trap cleanup EXIT

echo "[1/4] booting ($CPU, -snapshot, ssh port $PORT)..."
qemu-system-riscv64 \
  -machine virt -cpu "$CPU" -nographic -no-reboot \
  -m 4G -smp 4 -bios "$BIOS" \
  -kernel "$KERNEL" \
  -drive file="$IMG",format=raw,if=virtio \
  -device virtio-net-device,netdev=usernet \
  -netdev user,id=usernet,hostfwd=tcp:127.0.0.1:${PORT}-:22 \
  -append "root=/dev/vda2 rw console=ttyS0 earlycon=sbi" \
  -snapshot > "$OUT/qemu.log" 2>&1 &
QEMU_PID=$!

echo "[2/4] waiting for SSH (up to ${BOOT_TIMEOUT}s)..."
BOOT=0
for i in $(seq 1 $((BOOT_TIMEOUT / 5))); do
  if ssh "${SSHOPTS[@]}" -p "$PORT" "$GUEST_USER@127.0.0.1" true 2>/dev/null; then BOOT=1; break; fi
  sleep 5
done
[ "$BOOT" -eq 1 ] || { echo "BOOT FAIL"; tail -25 "$OUT/qemu.log"; exit 1; }
echo "    BOOT OK"

echo "[3/4] pushing bundle + running runner.sh (厂商摄取模拟)..."
ssh "${SSHOPTS[@]}" -p "$PORT" "$GUEST_USER@127.0.0.1" "rm -rf /tmp/riscv-bundle && mkdir -p /tmp/riscv-bundle"
scp "${SSHOPTS[@]}" -P "$PORT" -r "$BUNDLE"/. "$GUEST_USER@127.0.0.1:/tmp/riscv-bundle/"
ssh "${SSHOPTS[@]}" -p "$PORT" "$GUEST_USER@127.0.0.1" \
  "chmod -R +x /tmp/riscv-bundle/tests /tmp/riscv-bundle/runner.sh; cd /tmp/riscv-bundle && timeout $RUN_TIMEOUT bash runner.sh" \
  | tee "$OUT/guest-run.log" || true

echo "[4/4] pulling results..."
rm -rf "$OUT/returned" && mkdir -p "$OUT/returned"
scp "${SSHOPTS[@]}" -P "$PORT" -r "$GUEST_USER@127.0.0.1:/tmp/riscv-bundle/results"/. "$OUT/returned/" 2>/dev/null || true

echo "--- verdict ---"
if [ -f "$OUT/returned/results.json" ]; then
  python3 - "$OUT/returned/results.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print("OVERALL:", d["summary"]["overall"])
for t in d["tests"]:
    print(" -", t.get("test", "?"), "->", t.get("status", "?"))
PY
  grep -q '"overall": "PASS"' "$OUT/returned/results.json" && exit 0 || exit 1
else
  echo "NO RESULTS (bundle 摄取失败)"; exit 1
fi
