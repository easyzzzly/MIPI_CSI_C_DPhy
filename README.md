# MIPI CSI C/D-PHY UVM VIP

SystemVerilog + UVM 1.2 的 MIPI CSI C/D-PHY TX/RX VIP 工程。

**接新 DUT 请使用 [R1 接入与调试指南](docs/R1_USAGE.md)**。R1 实现 CSI-2 v4.0.1 选定数字数据通路，支持 D-PHY v2.5、C-PHY v2.1 引脚和不依赖 PHY 的单向 PPI。方向以控制器为准：`RX` 由 VIP 送数据，`TX` 由 VIP 采集并在 PPI 上提供时钟与应答。未接真实 DUT 时结果仅属于 `VIP_SELF`，不代表电气或全协议认证。

```bash
# 在包含 env/r1 的工程根目录
source ~/.bashrc
cd sim
make r1_reference
make r1 R1_PROFILE=P-C2-64-RX
make r1 R1_PROFILE=P-D2-32-TX R1_CASE=crc
make r1 R1_PROFILE=L-C3-TX R1_CASE=pixel
```

## 目录结构

```text
cfg/                 编译选项、总 filelist、宏与回归列表
env/
  r1/                R1 单向端点、协议层、帧检查、UVM agent 与分层自测
  agents/tx/         TX interface、agent package 及 UVM 组件
  agents/rx/         RX interface、agent package 及 UVM 组件
  common/            共同 transaction 与枚举
  rm/                事务级参考模型
  checker/           expected/actual 比较与统计
  seq/               公共 sequences
  mipi_csi_env.sv    env 与两个 analysis FIFO
th/                  逻辑 harness、Lane/Trio 互连和 config DB
tc/                  tc_base 及继承它的测试用例
sim/                 Makefile 和各 mode 的生成目录
docs/PROGRESS.md     已验证进展、阻塞和后续计划
```

R1 的 `cfg/r1_ppi.f`、`cfg/r1_dphy.f`、`cfg/r1_cphy.f` 分别提供独立接入清单。`base_fun`/`phy_fun` 继续使用原始 Agent 和 Harness 作兼容回归，后者的理想 PHY 桩不属于 R1 纯 PPI。

## 工具环境

- VCS：`V-2023.12-SP2_Full64`
- Verdi：`V-2023.12-SP2`
- UVM：VCS 自带的 UVM 1.2，使用 `-ntb_opts uvm-1.2` 固定
- Git：`2.52.0`
- R1 回归：Python 3.9+（标准库）、`fsdbreport`，环境须提供 `VCS_HOME` 和 `VERDI_HOME`

本机工具路径由 shell 环境提供：

```bash
source ~/.bashrc
cd "$(git rev-parse --show-toplevel)/sim"
```

## 兼容模式编译与运行

```bash
make clean MODE=base_fun
make compile MODE=base_fun
make sim MODE=base_fun TC=tc_arch_smoke SEED=1
make regress MODE=base_fun
```

`regress` 读取 `../cfg/modes/base_fun/regress.list` 并逐条运行正常用例。当前没有 RTL，默认编译、仿真和回归不启用代码覆盖率，也不调用 URG。

打开指定用例的 FSDB：

```bash
make wave MODE=base_fun TC=tc_arch_smoke SEED=1
```

清理单个 mode 的全部生成物：

```bash
make clean MODE=base_fun
```

## 生成物

所有生成物均不纳入 Git，路径固定为：

| 内容 | 路径 |
| --- | --- |
| 仿真可执行文件和编译数据库 | `sim/<MODE>/exec/` |
| 编译日志 | `sim/<MODE>/log/compile.log` |
| 用例日志 | `sim/<MODE>/log/<TC>_<SEED>.log` |
| FSDB 波形 | `sim/<MODE>/wave/<TC>_<SEED>.fsdb` |

## base_fun 的 dummy 数据通路

`tc_arch_smoke` 的 TX sequence 产生 4 个 dummy item，TX driver 接受后写入 RM；RM 将期望事务写入 expected analysis FIFO。测试直接调用 RX monitor 的 `publish()` 注入 actual item，再由 actual FIFO 和 checker 完成比较。

这条通路只用于验证 agent/env/RM/FIFO/checker 的 UVM 连接和判定逻辑，**不代表 Lane、Trio、PPI 或 CSI-2 协议闭环**。

负向自测通过独立目标运行：

```bash
make negative MODE=base_fun SEED=1
make negative MODE=base_fun NEGATIVE_TC=tc_extra_actual_negative SEED=1
```

`tc_checker_negative` 故意修改一个 payload 字节；`tc_extra_actual_negative` 额外注入一个无期望事务配对的 actual item。`negative` 目标要求底层仿真失败，并精确检查 `TEST FAILED`、`UVM_ERROR=1`、`UVM_FATAL=0` 和各用例专属错误签名。只有全部符合预期时，外层 `make negative` 才返回成功。它们均不加入正常 `regress.list`。

## 当前范围限制

R1 首批覆盖普通 LP/HS、单包单突发、RAW8/10/12、嵌入数据和多 VC。未实现完整 Escape/ULPS、ALP、加扰、LRTE、全速率校准及模拟建模。不使用 dummy 事务或单一覆盖率百分比评价协议一致性。

## 版本与进展

- 远程仓库（私有）：<https://github.com/easyzzzly/MIPI_CSI_C_DPhy>
- 阶段进展与验证证据：[docs/PROGRESS.md](docs/PROGRESS.md)
- [R1 接入、回归与证据](docs/R1_USAGE.md)
