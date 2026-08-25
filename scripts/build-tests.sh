#!/bin/bash
# scripts/build-tests.sh — 在 WSL(x86) 上交叉构建测试静态产物。
# 产出树（bundle-gen.py 打包时读取）:
#   tests-src/build/vector/vector_add          （rv64gcv 静态）
#   tests-src/build/kselftest/                 （selftests/riscv OUTPUT 整树 + run_mmap.sh）
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
KERNEL_SRC=${KERNEL_SRC:-$HOME/kernelci-work/linux}
CROSS=riscv64-linux-gnu-
BUILD="$ROOT/tests-src/build"
mkdir -p "$BUILD/vector" "$BUILD/kselftest"

echo "[1/2] vector_add (static, rv64gcv)..."
${CROSS}gcc -static -O2 -march=rv64gcv \
  "$ROOT/tests-src/vector/vector_add.c" -o "$BUILD/vector/vector_add"
file "$BUILD/vector/vector_add"

echo "[2/2] kselftest/riscv (ARCH=riscv, 交叉编译)..."
[ -d "$KERNEL_SRC/tools/testing/selftests/riscv" ] || {
  echo "ERROR: 内核源码树缺失: $KERNEL_SRC（用 KERNEL_SRC 指定）"; exit 2; }
if [ ! -d "$KERNEL_SRC/usr/include/linux" ]; then
  echo "  installing uapi headers..."
  make -C "$KERNEL_SRC" ARCH=riscv headers > "$BUILD/headers.log" 2>&1
fi
make -C "$KERNEL_SRC/tools/testing/selftests/riscv" \
  ARCH=riscv CROSS_COMPILE="$CROSS" \
  OUTPUT="$BUILD/kselftest" -j"$(nproc)" > "$BUILD/kselftest-build.log" 2>&1 \
  || echo "  (note: 部分子目标构建失败属已知现象，见 $BUILD/kselftest-build.log)"
cp "$KERNEL_SRC/tools/testing/selftests/riscv/mm/run_mmap.sh" "$BUILD/kselftest/run_mmap.sh"
chmod +x "$BUILD/kselftest/run_mmap.sh"

echo "done. 产物树: $BUILD"
ls "$BUILD/kselftest" | head -20
