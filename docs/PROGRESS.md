# 开发进展

## M3（2026-12-05）：C-PHY 线级自环 ✅

### 当前状态

完成 C-PHY 线级引擎 cphy_tx / cphy_rx：LP-111/001/000 → 锚点 +x → Preamble → Sync(3,4,4,4,4,4,3) → data → Post 的完整 burst，16↔7 symbol 编解码（复用 M1 algo 纯函数），RX 自同步采样（无时钟）；tx_if / rx_if 扩 2-bit 三线电平 + cphy_hs_en + per-trio debug；tc_cphy_loopback 1/2/3 trio 全部通过。

### 新增/修改

- 引擎（env/agents/{tx,rx}）：mipi_csi_cphy_tx.sv（每 trio：LP 状态机 + 锚点 +x(settle_ui) + Preamble 14UI + Sync + map_word→encode_symbol→state_lines 驱动三线 + Post）、mipi_csi_cphy_rx.sv（自同步采样：本 trio 三线跳变→decode_symbol→7-symbol 组→demap_word；Sync 6 深滑窗判据；EoT 完整性校验 synced/saw_post/组残留；per-trio 错误码 sync/post/no_transition/illegal 均可检出）。
- 接口：tx_if/rx_if 的 cphy_a/b/c 扩为 [2*NUM_TRIOS-1:0]（每 trio 2bit 电平 0=low/1=mid/2=high），新增 cphy_hs_en[NUM_TRIOS]；debug：cphy_tx/rx_state（标量，trio0 更新）、cphy_tx/rx_word/sym/ws（per-trio unpacked 数组）、cphy_rx_sym_valid；harness 同步扩线宽并连 cphy_hs_en。
- 序列/测试：mipi_csi_cphy_word_seq（64 region 全遍历 + 边界 0x0000/0xFFFF/0x0001/0xE450，28 flip pattern 全覆盖）；tc_cphy_loopback{,_2trio,_3trio}（word 级自环逐词比对 + synced/saw_post/lane_error 结构性校验 + 2-trio 33/32 尾字不齐断言）。
- 算法层：mipi_csi_algo.svh 新增 CPHY_* burst 结构常量（PREAMBLE/SYNC/POST，TX 序列与 RX 判据共用一份）。

### 验证证据（VM VCS V-2023.12-SP2 + UVM 1.2）

| 检查项 | 结果 |
| --- | --- |
| make compile MODE=phy_fun | 0 error / 0 warning（Verdi KDB） |
| tc_cphy_loopback（1 trio，65 word） | TEST PASSED，checks=66 mismatches=0 |
| tc_cphy_loopback_2trio（33/32 尾字不齐 + ceil/floor 断言） | TEST PASSED，checks=66 mismatches=0 |
| tc_cphy_loopback_3trio（22/22/21） | TEST PASSED，checks=66 mismatches=0 |
| make regress MODE=phy_fun | 9/9 passed, 0 failed（M2 基线 checks 数不变：134633/3876） |
| make regress MODE=base_fun | 2/2 passed（老用例零回归） |
| make negative（checker / extra actual） | 精确签名命中 |
| synced/saw_post 观测（make sim 默认 UVM_MEDIUM） | 每 trio "sync hit, post hit, error=OK" |
| 提交 | 2d65640 M3: C-PHY line-level loopback + cphy_tx/rx engines |

### 评审修复

- round1（关键 bug）：C-PHY Flip 符号在线上是 1xx（bits[1:0] 无意义，decode_symbol 恒返回 3'b101）——RX 首版按字面 ==3'd4 匹配 Sync/Post 永不命中（0 word、无错误标志的静默失败）；改为按 flip 位（sym[2]）匹配后 3 个测试全过。
- round2（9 项）：
  1. EoT 完整性校验：正常退出必须 synced && saw_post && 组内无残留 symbol（!synced→ERR_CPHY_SYNC、!saw_post/组不完整→ERR_CPHY_POST）；
  2. per-trio 错误码 lane_error[]（mipi_csi_err_e，首个错误优先）+ lane_synced/lane_saw_post 曝光，ok = 所有 lane_error==OK 且 merge 正常；
  3. Sync 判据改规范 6 深滑窗：5 个连续 flip + 尾随 sym==3（docs/04 §5.6.3）；
  4. burst 结构常量集中 mipi_csi_algo.svh（CPHY_*），TX/RX 共用，消除两份硬编码；
  5. Preamble 7→14 UI（t3-PREBEGIN + t3-PREEND，规范最小 14UI）；锚点 +x 保持 1UI→settle_ui=6 UI 可配（建模 t3-SETTLE）；
  6. RX 采样事件收窄到本 trio part-select + negedge cphy_hs_en 防挂起（VCS 支持，无需回退）；
  7. word 序列 64 region 全遍历 + 28 flip pattern 全覆盖 + 边界值叠加（覆盖同 region 的 sweep 位，覆盖数不降）；
  8. num_words=65：2-trio 33/32 尾字不齐（check_phase 断言 ceil/floor）；
  9. 注释/契约引用 §4.1→§5.1/§5.2（§4.1 是 16→7 映射，burst 序列在 §5.1/§5.2）。

### 推迟到 M4

- CSI-2 包→C-PHY word 打包 + filler（mipi_csi_cphy_filler 已在 M1 验证，待接线）；
- C-PHY 引擎进 agent（driver/monitor 的 C-PHY 数据通路）；
- trio_count 接线（cfg→engine）。

### 推迟到 M5

- NO_TRANSITION 看门狗 / 采样超时；
- C-PHY 负向注入（0x60 非法组 / NO_TRANSITION / Post 缺失 / Sync 缺失）；
- C-PHY 时序检查（ns + UI 两套计数）；
- covergroup（6 wire state / 30 跳变 / 28 region）；
- per-trio skew 测试、odd ui_ps 测试。

---

## M2（2026-12-05）：D-PHY + CSI-2 线级自环 ✅

### 当前状态

完成 D-PHY 线级发送/采样引擎 + CSI-2 打包/解析/分 lane，1/2/4 lane 与完整帧自环全部通过，phy_fun 回归 5/5，base_fun 老用例零回归。

### 新增/修改

- 协议层（env/common）：mipi_csi_item.sv（扩展 vc/dt/pkt_kind/wc/payload + ecc/crc/header + ecc_result/crc_ok）、mipi_csi_packetizer.sv（打包）、mipi_csi_parser.sv（解析+ECC/CRC 回检）、mipi_csi_lane_map.sv（round-robin 分发/合并）、mipi_csi_stats.sv（统计）、mipi_csi_algo.svh（新增 mipi_csi_dt_is_short）。
- PHY 层（env/agents/{tx,rx}）：mipi_csi_dphy_tx.sv（LP/HS 状态机 + 8'hB8 sync + 字节 LSB-first）、mipi_csi_dphy_rx.sv（时钟上升沿采样 + sync 对齐 + 字节组装）；tx_if/rx_if 扩展 dphy_{clk,data}_hs_en 与波形可读 debug 状态（dphy_tx_state/rx_state、dphy_tx_lp_state、dphy_tx_byte/bit、dphy_rx_byte/byte_valid）；driver/monitor 重写（en_phy 开关）。
- 测试：tc_dphy_loopback{,_2lane,_4lane}、tc_frame_formats；序列 mipi_csi_pkt_seq、mipi_csi_frame_seq；tc_base 增加 en_phy/lane_count/ui_ps 与 wait_checker_done。

### 验证证据（VM VCS V-2023.12-SP2 + UVM 1.2）

| 检查项 | 结果 |
| --- | --- |
| make compile MODE=phy_fun | 0 error / 0 warning（Verdi KDB） |
| tc_spec_vectors（M1 基线） | TEST PASSED，checks=134633 mismatches=0 |
| tc_dphy_loopback（1 lane，短包+RAW8 长包） | TEST PASSED |
| tc_dphy_loopback_2lane / _4lane | TEST PASSED |
| tc_frame_formats（FS/LS/LE/FE + RAW8） | TEST PASSED |
| make regress MODE=phy_fun | 5/5 passed, 0 failed |
| make regress MODE=base_fun | 2/2 passed（老用例零回归） |
| make negative（checker / extra actual） | 精确签名命中 |

### 波形可读性

- 线级 dphy_data_p/n + dphy_data_hs_en 直接反映 LP-11/01/00 与 HS 突发；
- dphy_tx_state / dphy_rx_state（enum）标注 HS-ZERO/SYNC/DATA/TRAIL 各阶段；
- dphy_tx_byte/bit、dphy_rx_byte 标注当前收发字节与位，可对照协议逐字节核对。

### 评审修复（三份评审去重，2026-12-05）

1. 时钟半周期精确：奇数 ui_ps 时前半 ui_ps/2、后半 ui_ps-ui_ps/2，整周期严格=ui_ps；
2. mipi_csi_dt_is_short 补 0x04（End of Transmission）与 0x0C~0x0F（Generic Short 5~8），short=0x00~0x04、0x08~0x0F，0x05~0x07（Reserved）按 long（Python 黄金模型同步对齐）；
3. parser.parse 显式设置 rx_item 的 phy_type / access_mode；
4. 帧序列 LS/LE 行号从 1 起（wc=ln+1，LS/LE 同值）；
5. pkt_seq 短包合法配对：每 4 个一组 FS/FE/LS/LE，wc 从 1 起非零；
6. 老架构用例（arch_seq / send_arch_items）显式 vc/dt/pkt_kind/wc 字段，不靠枚举默认值；
7. RM 独立重算 ECC/CRC/包头（黄金值），driver 先打包再发 accepted_ap；
8. merge_dphy 越界保护（output ok，越界置空提前返回，monitor 报错）；
9. RX 采样 bit_val 用 logic + $isunknown 检出 X/Z（置该 lane 无效并跳出）；
10. 2/4 lane 尾字节不齐覆盖：长包 payload_len 偶=16/奇=15 交替。

### 推迟到 M5

- 负向错误注入（CRC/ECC/WC 三条）；
- D-PHY 时序检查；
- trail 收尾清理 + 精确 per-lane 字节数断言；
- transaction_id 匹配；
- 负向用例进回归流水线；
- covergroup / SVA；
- VCX/DT 覆盖；
- packetizer/parser 黄金向量比对；
- harness 线宽 localparam 化；
- modport 清理；
- item 时戳完善。

---

## M1（2026-12-05）：协议基础包 + 规范向量自检 ✅

- 文件：mipi_csi_defs.svh、mipi_csi_algo.svh（CRC16/包头 ECC/C-PHY 16↔7 映射）、mipi_csi_common_pkg.sv、tc_spec_vectors.sv、tools/golden/。
- 证据：tc_spec_vectors TEST PASSED，checks=134633 mismatches=0。
- 提交：6ecb234 M1: protocol base package + spec vectors。

---

## M0（2026-12-04）：UVM 架构骨架 ✅

- 建立 cfg/env/th/tc/sim/docs 工程结构，TX/RX agent + interface + config + driver/monitor/sequencer，env + RM + checker + analysis FIFO，harness 双 interface 共享网络。
- sim/Makefile 支持 compile/sim/regress/wave/negative；tc_arch_smoke 2 seed 通过；两个负向用例精确签名；FIFO used() 检查未消费事务。

### 下一阶段（M3~M6）

1. M3：C-PHY 线级（cphy_tx/rx、preamble/sync/post、symbol 编解码）+ tc_cphy_loopback（1/2/3 trio）。
2. M4：PPI 通路（ppi_tx/rx、phy_stub、ppi_hookup）+ tc_ppi_loopback。
3. M5：debug（trace/trigger/stats 汇总）、covergroup、SVA、20 项错误注入 + 负向 case、多种子回归。
4. M6：README/PROGRESS/CODE_ATTRIBUTION、debug 手册、最终验收归档。
