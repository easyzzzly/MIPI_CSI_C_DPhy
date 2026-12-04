# 开发进展

## 2026-12-04：UVM 架构骨架

### 当前状态

已完成可编译、可仿真的 UVM dummy TLM 骨架及 Git 基线。正常回归的两个 seed 均通过，checker 负向自测按预期失败，Verdi 已加载实际 FSDB。

**当前没有实现任何真实 MIPI 协议收发功能。** 本阶段没有 RTL，不收集代码覆盖率，也不运行 URG。

### 已完成

- 建立 `cfg/env/th/tc/sim/docs` 工程结构，所有用例继承 `tc_base`。
- TX/RX 各自提供 interface、package、config、driver、monitor、sequencer 和 agent；每个 agent 只有一个对外 `.f`。
- harness 例化两个 interface，通过共享网络连接 D-PHY Lane 和 C-PHY Trio，并用 config DB 将 virtual interface 传给对应 agent。
- env 创建 TX/RX agent、RM、checker 及 expected/actual `uvm_tlm_analysis_fifo`。
- transaction 实现深拷贝、比较和字符串诊断；RM 克隆 TX 已接受事务，checker 比较 ID、PHY 类型、访问类型和 payload。
- `sim/Makefile` 支持 `compile`、`sim`、`regress`、`wave` 和按 mode 清理；编译固定使用 UVM 1.2。
- 用例日志和 FSDB 均按 `<TC>_<SEED>` 命名，生成目录由 Git 忽略。
- `tc_checker_negative` 证明 checker 能捕获故意注入的 payload 错误，且不进入正常回归列表。
- 根据当前无 RTL 的阶段范围，移除编译/仿真覆盖率选项、VDB 路径、URG 目标和局部兼容库设置。

### 验证证据

| 检查项 | 实际结果 |
| --- | --- |
| 干净 VCS 编译、elaboration | 通过；Verdi KDB 为 0 error、0 warning |
| `tc_arch_smoke`，seed 1 | `TEST PASSED`，`UVM_ERROR=0`，`UVM_FATAL=0` |
| `tc_arch_smoke`，seed 2 | `TEST PASSED`，`UVM_ERROR=0`，`UVM_FATAL=0` |
| 完整 `make regress MODE=base_fun` | `REGRESSION: 2/2 passed, 0 failed`，命令返回成功 |
| `tc_checker_negative`，seed 1 | 恰好 1 个 checker mismatch，`UVM_ERROR=1`，`TEST FAILED`，符合负向预期 |
| Verdi 波形流程 | Novas 进程实际启动，KDB 加载 0 error、0 warning，命令日志包含 `debLoadSimResult` 和对应 FSDB |

移除覆盖率流程后，已从干净的 `sim/base_fun/` 重新执行编译和完整正常回归。生成物已确认存在且非空：`simv` 和两个 smoke FSDB。

### 明确未实现

- D-PHY LP/HS、同步、Lane 编解码及错误处理。
- C-PHY Trio/symbol 编解码及错误处理。
- TX/RX 在 Lane/Trio 或本地 PPI 上的真实发送、接收与 monitor 重建。
- CSI-2 包格式、ECC/CRC、虚拟通道、数据类型及协议检查。
- 电气特性、模拟波形、信号完整性和真实模拟延迟。
- 代码/功能覆盖率；后续存在实际 RTL 和协议功能后，再按需求定义有意义的覆盖率目标。

### 下一阶段入口

1. 讨论并冻结 CSI-2、D-PHY、C-PHY 版本，以及 Lane/Trio/PPI 的正式信号和时序表。
2. 先实现 D-PHY TX/RX 的 Lane 与 PPI 通路及定向测试，再复用共同 env/RM/checker 扩展 C-PHY。
3. 每个协议功能同步增加独立参考模型、协议检查、负向用例和多种子回归，不以 dummy 闭环替代协议正确性验证。
