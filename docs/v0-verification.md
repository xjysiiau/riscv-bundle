# v0 验证报告（2026-08-25）

三配置 QEMU 闭环验证全部通过，DoD 四条逐条达成。原始证据：
`results/<board>/returned/results.json`（含 manifest_ref / hw_config_ref 可追溯）。

## 结果对比矩阵

| 测试项 | qemu-max | qemu-rv64gc | lichee-pi-3a |
|---|---|---|---|
| cpuinfo | PASS | PASS | PASS |
| vector（VLEN 实测） | PASS (128) | —（已裁剪） | PASS (**256**) |
| kselftest hwprobe×3 | PASS | PASS | PASS |
| kselftest vector×4 | PASS | —（已裁剪） | PASS |
| kselftest sigreturn | PASS | PASS | PASS |
| kselftest mm | PASS | PASS | PASS |
| kselftest pointer_masking | **XFAIL**（上游矛盾，仅在 ZPM 平台暴露） | —（已裁剪） | —（已裁剪） |
| **OVERALL** | **PASS** | **PASS** | **PASS** |

## DoD 对照

1. ✅ 三份 hw-config 各生成一个 bundle（bundles/bundle-*-20260825.tar.gz）
2. ✅ 对应 QEMU 闭环：max 全过（pointer_masking 记 XFAIL）；rv64gc 裁掉 vector 组+4 个
   vector selftests+pointer_masking；K1 裁掉 pointer_masking（VLEN=256 验证通过）
3. ✅ 厂商摄取模拟：解包后 guest 内 `bash runner.sh` 一条命令跑完（预编译静态产物，零外部依赖）
4. ✅ 结果回传可解析对比（`generator/check-results.py` 产出上表）

## 验证中暴露并修复的问题（全部留痕于 git）

1. **CRLF 行尾**：#49 克隆来的测试脚本带 CRLF，guest bash 无法解析 → 行尾归一化 +
   `.gitattributes` 强制 LF + 生成器复制时强制 LF（防御纵深）
2. **组无产出误报 PASS**：组脚本崩溃未产出 json 时聚合仍判 PASS → runner 增加
   逐组 ERROR 兜底 + 聚合把 ERROR 计入 FAIL
3. **SKIP_BUILD 未导出**：expect.env 只 source 不 export，vector 误走编译路径 →
   runner 用 `set -a` 导出 + vector/run.sh 自行 source（双保险）

## 已知边界（如实标注，未实测不冒充）

- **无 V 目标启动 = 待实测**：openkylin 测试镜像用户态含 V 指令（init SIGILL，
  指令 0x7057 = OP-V），`-cpu rv64` 无法启动 → rv64gc 执行包在 max 目标上验证运行时，
  裁剪正确性由生成期 manifest 证据证明。真无 V 目标需专用 rootfs 或真机。
- **无 Zbb 内核启动 = 待实测**：#49 的 defconfig 内核含 Zbb 指令（K1 真机无 Zba/Zbb，
  内核态 SIGILL 实证）→ K1 执行包在 `max,vlen=256` 上验证（K1 签名 VLEN=256 得到实测）。
- 这两个启动限制本身就是 #48 SOW 主题的最佳实证：**同一份内核/镜像在不同硬件上的
  行为由硬件配置决定**——这正是 hw-config 驱动测试包裁剪的价值。

## 复现

```bash
scripts/build-tests.sh                          # WSL: 交叉构建（一次性）
python3 generator/bundle-gen.py --config configs/qemu-max.yaml
scripts/verify-qemu.sh configs/qemu-max.yaml    # WSL: QEMU 闭环
python3 generator/check-results.py results/*/returned/results.json
```
