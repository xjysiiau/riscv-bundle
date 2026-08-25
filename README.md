# riscv-bundle

RISC-V 裸机测试执行包生成器 —— 输入一份硬件配置 YAML，输出可交给外部厂商在真实硬件上运行的测试执行包（bundle）。

对应 SOW：[riscv-admin/dev-partners#48 — Baremetal Framework: Statement of Work](https://github.com/riscv-admin/dev-partners/issues/48)

v0 状态：QEMU 三配置闭环验证中。设计决策全量留档见 [docs/design.md](docs/design.md)，schema 规范见 [docs/hw-config-schema.md](docs/hw-config-schema.md)。

## 核心思路

```
hw-config.yaml（硬件配置，isa 唯一必填）
        │  bundle-gen.py（校验 → 按扩展裁剪 → 打包 → sha256）
        ▼
bundle-<board>-<date>.tar.gz
├── manifest.yaml          测试清单（每文件 sha256 + 裁剪摘要）
├── hw-config.yaml         生成时配置回执（厂商可核对）
├── tests/                 裁剪后的测试（预编译静态产物）+ expect.env
├── runner.sh              厂商侧单入口
└── results-schema.json    结果回传格式
        │  厂商在真机/guest 上：解包 → bash runner.sh
        ▼
results.json（含 manifest_ref / hw_config_ref，可直接入回归趋势）
```

- 裁剪规则：测试项 `requires` 扩展集合 ⊆ hw-config 扩展集合才进包（AND 语义）
- 结果格式：数组结构（兼容 #49 KernelCI 线），K1 真机线 map 结构可经
  `check-results.py --convert-li3a` 转换
- 无硬件也能开发验证：QEMU 三配置闭环（`-cpu max` / rv64gc / K1 同款近似）

## 快速开始（WSL2 x86）

```bash
# 1. 交叉构建测试静态产物（需要 riscv64 工具链 + 内核源码树）
scripts/build-tests.sh                       # KERNEL_SRC 默认 ~/kernelci-work/linux

# 2. 生成执行包
python3 generator/bundle-gen.py --config configs/qemu-max.yaml

# 3. QEMU 闭环验证（模拟厂商摄取；需已播种的测试镜像 + SSH key）
scripts/verify-qemu.sh configs/qemu-max.yaml
```

## 三配置验证矩阵（v0 DoD）

| hw-config | QEMU CPU | 预期裁剪 | 预期结果 |
|---|---|---|---|
| `configs/qemu-max.yaml` | `-cpu max` | 无裁剪 | 全过；pointer_masking 因上游矛盾记 XFAIL |
| `configs/qemu-rv64gc.yaml` | `-cpu rv64` | vector 组 + 4 个 vector selftests + pointer_masking 被裁 | 剩余项全过 |
| `configs/lichee-pi-3a.yaml` | `rv64,v=true,vlen=256,...`（近似） | 同上裁剪，VLEN=256 | 剩余项全过 |

## 目录

| 路径 | 作用 |
|---|---|
| `generator/` | bundle-gen.py（生成器）、runner-template.sh（厂商 runner 模板）、check-results.py（结果对比/转换）、results-schema.json |
| `configs/` | 三份 hw-config 示例 |
| `tests-src/` | 测试源码与清单 tests.yaml（requires/expected_fail_when 声明） |
| `scripts/` | build-tests.sh（交叉构建）、verify-qemu.sh（QEMU 闭环） |
| `bundles/` | 生成的执行包（tar.gz 不入库） |
| `results/` | 各配置验证结果 |
| `docs/` | 设计留档 + schema 规范 |

## 许可

Apache-2.0（见 LICENSE）。测试源码源自 GPL-2.0 的
[xjysiiau/kernelci-riscv](https://github.com/xjysiiau/kernelci-riscv)（selftests 派生自内核树），
其文件各自保留原许可。
