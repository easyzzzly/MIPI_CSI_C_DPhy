# MIPI CSI C/D-PHY UVM VIP

SystemVerilog + UVM 1.2 的 MIPI CSI C/D-PHY TX/RX VIP 工程。

> 当前阶段仅完成工程结构、VCS/Verdi 流程和 dummy TLM 验证骨架。TX/RX 尚未驱动或解析真实 MIPI 信号，Lane/Trio 与 PPI 收发、CSI-2 协议功能、电气特性均未实现。协议版本和正式信号表待后续确认。

## 目录结构

```text
cfg/                 编译选项、总 filelist、宏与回归列表
env/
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

TX/RX 各自只通过 `mipi_csi_tx_agent.f`、`mipi_csi_rx_agent.f` 对外提供编译列表，内部 class 由 package 统一 `include`。harness 只互连两端的 D-PHY Lane 和 C-PHY Trio；PPI 保留为两端本地协议侧接口，不用 PPI 直连绕过 PHY。

## 工具环境

- VCS：`V-2023.12-SP2_Full64`
- Verdi：`V-2023.12-SP2`
- UVM：VCS 自带的 UVM 1.2，使用 `-ntb_opts uvm-1.2` 固定
- Git：`2.52.0`

本机工具路径由 shell 环境提供：

```bash
source ~/.bashrc
cd /home/cehua/MIPI_CSI_C_DPhy/sim
```

## 编译与运行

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

## 当前 dummy 数据通路

`tc_arch_smoke` 的 TX sequence 产生 4 个 dummy item，TX driver 接受后写入 RM；RM 将期望事务写入 expected analysis FIFO。测试直接调用 RX monitor 的 `publish()` 注入 actual item，再由 actual FIFO 和 checker 完成比较。

这条通路只用于验证 agent/env/RM/FIFO/checker 的 UVM 连接和判定逻辑，**不代表 Lane、Trio、PPI 或 CSI-2 协议闭环**。

负向自测通过独立目标运行：

```bash
make negative MODE=base_fun SEED=1
make negative MODE=base_fun NEGATIVE_TC=tc_extra_actual_negative SEED=1
```

`tc_checker_negative` 故意修改一个 payload 字节；`tc_extra_actual_negative` 额外注入一个无期望事务配对的 actual item。`negative` 目标要求底层仿真失败，并精确检查 `TEST FAILED`、`UVM_ERROR=1`、`UVM_FATAL=0` 和各用例专属错误签名。只有全部符合预期时，外层 `make negative` 才返回成功。它们均不加入正常 `regress.list`。

## 当前范围限制

本阶段不使用 dummy 事务覆盖率或 VCS 代码覆盖率评价协议质量。后续存在实际 RTL 和协议功能后，再根据需求定义覆盖率目标。

## 版本与进展

- 远程仓库（私有）：<https://github.com/easyzzzly/MIPI_CSI_C_DPhy>
- 阶段进展与验证证据：[docs/PROGRESS.md](docs/PROGRESS.md)
- 后续首先冻结 CSI-2、D-PHY、C-PHY 版本和正式信号/时序表，再分别实现 D-PHY、C-PHY 的 Lane/Trio 与本地 PPI 收发。
