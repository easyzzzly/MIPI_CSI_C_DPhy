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

`regress` 读取 `../cfg/modes/base_fun/regress.list`，逐条运行正常用例，然后调用 URG 合并覆盖率。**当前两条仿真用例通过，但 URG 客户端崩溃，所以整个 `make regress` 仍返回失败，详见下文和 `docs/PROGRESS.md`。**

打开指定用例的 FSDB：

```bash
make wave MODE=base_fun TC=tc_arch_smoke SEED=1
```

生成覆盖率报告：

```bash
make ccov MODE=base_fun
```

`ccov` 为 URG 自带 GDB 配置了仅包含 `libncursesw.so.5` 和 `libtinfo.so.5` 的局部兼容目录，避免污染其他动态库解析；该设置只解决 GDB 启动依赖，尚未解决 URG 主进程崩溃。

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
| 用例覆盖率数据库 | `sim/<MODE>/ccov/<TC>_<SEED>.vdb` |
| URG 报告（待工具阻塞解除） | `sim/<MODE>/ccov/urgReport/` |

## 当前 dummy 数据通路

`tc_arch_smoke` 的 TX sequence 产生 4 个 dummy item，TX driver 接受后写入 RM；RM 将期望事务写入 expected analysis FIFO。测试直接调用 RX monitor 的 `publish()` 注入 actual item，再由 actual FIFO 和 checker 完成比较。

这条通路只用于验证 agent/env/RM/FIFO/checker 的 UVM 连接和判定逻辑，**不代表 Lane、Trio、PPI 或 CSI-2 协议闭环**。

checker 负向自测可单独运行：

```bash
make sim MODE=base_fun TC=tc_checker_negative SEED=1 VERBOSITY=UVM_LOW
```

该用例故意修改一个 payload 字节，预期产生恰好一个 `MIPI_CSI_CHECKER` mismatch、`UVM_ERROR=1` 和 `TEST FAILED`，因此 `make` 返回失败是正确结果。它不加入正常 `regress.list`。

## 已知工具阻塞

URG 在读取单个或多个 VDB 时均在 `scl_lc_checkout` / `covdb_get_license` 调用路径崩溃，堆栈同时涉及 `libucapi.so` 和 `libsnpsmalloc.so`。许可证服务处于 UP 状态，日志显示 `VCSTools_Net` 成功签出并归还，且相关 license 有空闲数量，因此目前不能归因于 license 不足。

在确认官方修复补丁、受支持的兼容环境或 Synopsys 支持方案之前，不删除回归中的 URG 阶段，也不将仿真 2/2 通过表述为完整回归通过。诊断日志位于 `sim/base_fun/log/urg.log` 和 `urg_single.log`，均为 Git 忽略的生成物。

## 版本与进展

- 远程仓库（私有）：<https://github.com/easyzzzly/MIPI_CSI_C_DPhy>
- 阶段进展与验证证据：[docs/PROGRESS.md](docs/PROGRESS.md)
- 后续首先冻结 CSI-2、D-PHY、C-PHY 版本和正式信号/时序表，再分别实现 D-PHY、C-PHY 的 Lane/Trio 与本地 PPI 收发。
