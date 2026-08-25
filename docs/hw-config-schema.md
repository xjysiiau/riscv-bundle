# hw-config schema v1（riscv-bundle）

硬件配置文件（hw-config.yaml）是 bundle 生成器的唯一事实输入。设计原则：**缺失即未知，isa 唯一必填**；ISA 表达采用业界 ISA 串惯例（与 riscv-config 的 `ISA:` 字段、UDB、`/proc/cpuinfo` 的 `isa` 行同构）。

## 字段总表

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `isa` | string | **是** | ISA 字符串，格式 `rv{32\|64}<单字母>[_<多字母>]*`，如 `rv64imafdcv_sstc_zicbom` |
| `extensions` | list[string] | 否 | 显式扩展清单（裁剪依据）。缺失时从 isa 解析；提供时必须与 isa 解析结果一致，不一致报错 |
| `board` | string | 否 | 板卡代号，用于 bundle 命名 |
| `model` | string | 否 | 设备树/官方型号 |
| `soc` | string | 否 | SoC 名称 |
| `vlen` | int | 否 | 向量寄存器位宽（bits），缺失=未知 |
| `cores` | int | 否 | hart 数量，缺失=未知 |
| `memory` | any | 否 | 内存描述（容量/类型），缺失=未知 |
| `serial` | map | 否 | 如 `{device: ttyS0, baud: 115200}`，缺失=未知 |
| `boot` | string | 否 | 启动链，如 `uboot->opensbi->kernel` |
| `load_address` | any | 否 | 测试加载地址，缺失=未知 |
| `os` | string | 否 | `linux`（v0）预留 `baremetal` 扩展点 |

## ISA 解析规则

- 基串 `rv{64|32}` 之后的连续小写字母 = 单字母扩展（i,m,a,f,d,c,v,h...）
- `_` 分隔的多字母 token = 多字母扩展（sstc, svpbmt, zicbom, zicboz, zicbop, zihintpause, sscofpmf, ...）
- 伞形 token：`zpm` = Smnpm+Ssnpm（pointer masking 家族）；出现即视为目标有 ZPM
- 未在 isa 中出现的扩展 = 目标没有（"缺失即无"，不需要否定语法）

## 裁剪规则

- manifest 中测试项声明 `requires: [ext...]`，AND 语义
- 该项进入 bundle ⇔ `requires ⊆ 该 hw-config 的扩展集合`
- `expected_fail_when: [ext...]`：项被包含且配置含这些扩展时，预期该测试失败
  （登记为 XFAIL，不算回归；意外通过记 XPASS 提醒上游可能已修复）

## 示例（三份随仓库配置）

见 `configs/qemu-max.yaml`、`configs/qemu-rv64gc.yaml`、`configs/lichee-pi-3a.yaml`。
