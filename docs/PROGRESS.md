# 开发进展

## 2026-12-04：UVM 架构骨架

### 当前状态

已完成可编译、可仿真的 UVM dummy TLM 骨架及本地 Git 基线。正常冒烟用例的两个 seed 均通过，checker 负向自测按预期失败，Verdi 已加载实际 FSDB。

**完整回归尚未通过：URG 覆盖率汇总阶段发生客户端崩溃。当前也没有实现任何真实 MIPI 协议收发功能。**

### 已完成

- 建立 `cfg/env/th/tc/sim/docs` 工程结构，所有用例继承 `tc_base`。
- TX/RX 各自提供 interface、package、config、driver、monitor、sequencer 和 agent；每个 agent 只有一个对外 `.f`。
- harness 例化两个 interface，通过共享网络连接 D-PHY Lane 和 C-PHY Trio，并用 config DB 将 virtual interface 传给对应 agent。
- env 创建 TX/RX agent、RM、checker 及 expected/actual `uvm_tlm_analysis_fifo`。
- transaction 实现深拷贝、比较和字符串诊断；RM 克隆 TX 已接受事务，checker 比较 ID、PHY 类型、访问类型和 payload。
- `sim/Makefile` 支持 `compile`、`sim`、`regress`、`ccov`、`wave` 和按 mode 清理；编译固定使用 UVM 1.2。
- 用例日志、FSDB 和 VDB 均按 `<TC>_<SEED>` 命名，生成目录由 Git 忽略。
- `tc_checker_negative` 证明 checker 能捕获故意注入的 payload 错误，且不进入正常回归列表。

### 验证证据

| 检查项 | 实际结果 |
| --- | --- |
| 干净 VCS 编译、elaboration | 通过；Verdi KDB 为 0 error、0 warning |
| `tc_arch_smoke`，seed 1 | `TEST PASSED`，`UVM_ERROR=0`，`UVM_FATAL=0` |
| `tc_arch_smoke`，seed 2 | `TEST PASSED`，`UVM_ERROR=0`，`UVM_FATAL=0` |
| 正常回归仿真部分 | `REGRESSION: 2/2 passed, 0 failed` |
| `tc_checker_negative`，seed 1 | 恰好 1 个 checker mismatch，`UVM_ERROR=1`，`TEST FAILED`，符合负向预期 |
| Verdi 波形流程 | Novas 进程实际启动，KDB 加载 0 error、0 warning，命令日志包含 `debLoadSimResult` 和对应 FSDB |
| 完整 `make regress MODE=base_fun` | **失败**：仿真通过后，URG 阶段崩溃 |
| URG 单 VDB / 多 VDB | 均在许可证获取调用路径崩溃，未生成报告 |

生成物已确认存在且非空：`simv`、两个 smoke FSDB 和两个 smoke VDB。Verdi 的 FSDB reader 日志指向 `sim/base_fun/wave/tc_arch_smoke_1.fsdb`。

### URG 阻塞详情

环境为 Rocky Linux 9.8，VCS/Verdi `V-2023.12-SP2`。URG 自带 GDB 起初缺少 `libncursesw.so.5`、`libtinfo.so.5`；`ccov` 目标现已在 `sim/<MODE>/exec/compat` 创建仅含这两个库的局部链接并设置 `LD_LIBRARY_PATH`，GDB 因而可以启动。

URG 主进程随后在以下路径崩溃：

```text
scl_lc_checkout
vcs_checkout
covdb_get_license_internal
covdb_get_license
```

已确认：

- 单个 `tc_arch_smoke_1.vdb` 与多个 VDB 的失败路径一致，不是特定合并输入导致。
- `lmgrd` / `snpslmd` 正常运行，`CoverMeter`、`VCSTools_Net` 等 feature 有空闲 license。
- 服务日志记录每次 `VCSTools_Net` 的 OUT/IN，说明签出和归还动作已发生；目前证据指向 URG 客户端运行时，而不是 license 数量不足。

下一步应检查 VCS 官方修复补丁、受支持的运行环境或联系 Synopsys 支持。保留 `regress -> ccov` 依赖，不用跳过覆盖率来制造通过状态。

### 明确未覆盖

- D-PHY LP/HS、同步、Lane 编解码及错误处理。
- C-PHY Trio/symbol 编解码及错误处理。
- TX/RX 在 Lane/Trio 或本地 PPI 上的真实发送、接收与 monitor 重建。
- CSI-2 包格式、ECC/CRC、虚拟通道、数据类型及协议检查。
- 电气特性、模拟波形、信号完整性和真实模拟延迟。
- 功能覆盖率与有意义的协议代码覆盖率目标；当前 VDB 只证明覆盖率采集流程已接入。

### 下一阶段入口

1. 解决 URG 客户端崩溃并重跑完整正常回归。
2. 讨论并冻结 CSI-2、D-PHY、C-PHY 版本，以及 Lane/Trio/PPI 的正式信号和时序表。
3. 先实现 D-PHY TX/RX 的 Lane 与 PPI 通路及定向测试，再复用共同 env/RM/checker 扩展 C-PHY。
4. 每个协议功能同步增加独立参考模型、协议检查、负向用例和多种子回归，不以 dummy 闭环替代协议正确性验证。
