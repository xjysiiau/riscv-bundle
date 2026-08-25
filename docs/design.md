# riscv-bundle 设计留档（grilling 确认版）

> 对应 SOW：riscv-admin/dev-partners#48 "Baremetal Framework: Statement of Work"
> 仓库：https://github.com/xjysiiau/riscv-bundle
> 确认日期：2026-08-25（经 grilling 技能三轮审问后由用户逐项确认）

## 已确认的设计决策

| # | 决策 | 结论 |
|---|---|---|
| Q1 | hw-config schema 策略 | 自创精简 schema；ISA 表达锁定业界 ISA 串惯例（与 riscv-config/UDB/`/proc/cpuinfo` 同构）；显式扩展段；自创 platform 段；Phase 3 写 hw-config→UDB/rvmodel 映射适配器对接 ACT4 |
| Q2 | v0 交付边界 | 测试资产包（测试+manifest+runner+结果格式），容器环境箱后续加 |
| Q3 | 测试来源 | #49 三件套（cpuinfo/vector/kselftest），manifest 预留 ACT 兼容 |
| Q4 | 技术栈 | Python 3 + PyYAML 生成器；runner 用 shell |
| Q5 | 代码位置 | 本地起步，现已在 GitHub 建仓 xjysiiau/riscv-bundle |
| Q6 | QEMU 验证矩阵 | 三配置：`-cpu max` / rv64gc / K1 同款近似 |
| Q7 | 裁剪粒度 | 单项级 requires，组级默认聚合 |
| Q8 | Baremetal 边界 | 最小 Linux rootfs 起步，`os` 字段预留裸机扩展 |
| Q9 | bundle 结构 | manifest.yaml + hw-config.yaml + tests/ + runner.sh + results-schema.json |
| Q10 | 结果格式 | 沿用 #49 数组结构 + manifest_ref + hw-config_ref |
| Q11 | 执行环境 | WSL2（QEMU/交叉工具链/测试镜像均在其内） |
| Q12 | v0 DoD | ①三配置各出一 bundle ②对应 QEMU 闭环（max 全过/rv64gc 裁掉 vector/K1 裁掉 pointer_masking）③解包一条命令跑通 ④结果回传可解析对比 |
| Q13 | requires 语义 | 仅 AND；通过条件 `requires ⊆ extensions`；不做 NOT |
| Q14 | 未知字段 | 缺失即未知；isa 唯一必填；extensions 缺失时从 isa 解析 |
| Q15 | runner 失败语义 | continue-on-fail + 单项超时（默认 120s，可环境变量覆盖） |
| Q16 | 可追溯性 | manifest/hw-config 的 sha256 写入 results 的 *_ref；schema_version 字段 |
| Q17 | 版本管理 | git（已建仓并推送远端） |
| Q18 | 结果兼容 | 数组结构定稿，K1 真机线（map 结构）合并时用转换脚本 |

## 实现默认细节（用户默许）

- cpuinfo 断言改为"期望从 hw-config 注入"（REQUIRED_EXTS），不再硬编码 V/H
- kselftest 改造为"从 run-table.txt 读取测试项"，生成器按 requires 过滤出表
- kselftest/abi/pointer_masking：`requires: [zpm]` + `expected_fail_when: [zpm]`
  （上游测试↔内核语义矛盾仅在 ZPM 平台暴露，QEMU max 配置下记为 XFAIL）
- QEMU K1 同款近似：`-cpu rv64,v=true,vlen=256,sstc=true,svpbmt=true,zicbom=true,zicboz=true,zicbop=true,zihintpause=true`
- zpm 为 Smnpm+Ssnpm 的伞形 token（K1 无此扩展 → 无此 token）

## 调研事实依据（子代理报告）

1. riscv-config 已归档废弃（官方指向 ACT4 + riscv-unified-db）；其价值仅剩 ISA 串表达惯例。
2. riscv-arch-test 默认分支 act4（领先 main 630 提交），新贡献必须基于 act4。
3. K1 精确事实（Acidmoon/kernelci-riscv-li3a 仓库原文佐证）：
   - ISA 全串：`rv64imafdcv_sscofpmf_sstc_svpbmt_zicbom_zicboz_zicbop_zihintpause`
   - 8× X60 @1.6GHz，VLEN=256（RVV 1.0），sv39，无 H、无 ZPM、无 Zba/Zbb
   - 串口 ttyS0@115200；U-Boot→OpenSBI→内核；eMMC root=mmcblk2p6；无 IOMMU
   - 内存容量未采集（hw-config 记 null，"缺失即未知"原则的活例子）
