# 开发进展

## R1｜控制器独立 PPI、D/C 引脚和包帧验证

**已跑通所选数字数据面 `VIP_SELF`，不是 DUT 互通或全协议签核。** 开发基线 `c3c745e`，下列结果对应代码 `cd499b6cc51dc45f50df5566d4e0371a5412e72a`。接入、复跑和波形定位见 [R1 使用说明](R1_USAGE.md)。本文下方 M0–M5 是旧模式的历史记录。

| 证据 | 结果与含义 |
|---|---|
| `make r1_reference` | 固定 D/C 头、RAW10、两种 CRC 结果、VC 高位、边界与原模型自测通过。VC5 和 VC21 不再被截为同一 C 头。 |
| `make r1_unit R1_JOBS=2` | 33/33 次仿真。协议单测 2706 项检查，覆盖 16/32 个 VC、32 个单错、496 个双错、冗余、长度、帧和像素。含不启用自测发送器的双控制器接线，以及外部时钟、停钟、缺路、超时隔离和恢复。 |
| `make r1_matrix R1_CASE=acceptance R1_JOBS=4` | 24 个构建、48 个接口方向配置、286/286 个运行键。96 次基本帧流，48 次 CRC 损坏，48 次 CRC 正确但像素错误，48 次尾拍，24 次十帧压力，8 次宽行，8 次最大包，6 次非连续时钟。 |
| `python3 -B ../tools/r1.py --audit r1/run-aipq3ohd`（在 `sim` 下） | 286 项归档复核通过。每项有配置、输入、观测、日志、SVA 或过程检查及 FSDB 活动证据。`run-aipq3ohd` 为本次 VM 的实际运行目录；单测为 `unit-mslu7f27`。 |
| 旧模式 | 在隔离基线重跑 `phy_fun` 22/22、`base_fun` 2/2、`negative2` 8 项和 `negative` 两项签名均符合预期。 |

**一条可复查的反例**：`P-C2-64-RX/1000/crc/1` 在 110232000 ps 采到第 0 路、第 2 拍、槽 1 的错误，110260000 ps 检出 `CRC_DATA`（实收 `A98E`、重算 `B807`）和 `PIXEL_MISMATCH`（VC5，首行 x=0，`000→001`）。同配置 `pixel` 变体只报像素错。两者都完成后续帧的核对。外层只在指定错误与次数匹配时记通过，底层 UVM_ERROR 是这两类试验的预期证据。

**仍需独立签核**：真实 DUT 的业务端数据和状态/IRQ、具体时钟与端口变体、所有时序极限组合和逐条需求覆盖豁免。当前 bin 汇总不是完整的 46 条需求签字表。未覆盖模拟、电气及 R1 延后特性，不应外推到全速率或完整 CSI-2 合规。

## M5 Phase 1（2026-12-05）：错误注入 + 负向用例 ✅

### 当前状态

mipi_csi_err_inject_cfg 接入 tx_config/rx_config/tc_base/driver；包级注入（CRC payload 位翻转 / ECC 1&2bit 包头位翻转 / WC 篡改，M5 收尾补修 pos24/25 的 VCX 位映射特判）；C-PHY 线级注入（NO_TRANSITION + RX 看门狗 / 0x60 非法 flip 组 / sync 破坏 / post 缺失）；PPI stall 反压（stub STALL_CLKS + plusarg）；新增 env/common/mipi_csi_inject.sv helper 与 make negative2 签名目标。

### 新增/修改

- 注入配置接线：tx/rx_config.err_inject（默认全 0）、tc_base.err_inject 透传、driver 在 pktz.build 后调 mipi_csi_inject_packet（LANE/PPI 通用，只改 bytes 不碰 item，RM 期望不受影响）。
- 包级注入（mipi_csi_inject.sv）：crc_en 翻 payload 位（CRC 字段不动）、ecc_en 翻 26-bit 包头位（pos0/pos1；pos 24/25 特判 VCX bytes[3][7:6]，避免误翻 ECC 字段）、wc_en 篡改 WC 字段。
- C-PHY 线级注入（cphy_tx 构造加 err_inject 参）：notrans（数据期第 N 符号重复 wire state）、illegal（word 0 换 flip=7'h60 双翻转）、sync（flip 位改 3）、post（跳过收尾）。
- C-PHY RX 看门狗（cphy_rx）：数据期每符号 fork join_any（三线跳变 vs 1.5*UI 超时）+ disable fork；>1.5 UI 无跳变 -> ERR_CPHY_NO_TRANSITION；锚点期（settle 静态）不开狗防误报。
- PPI stall（phy_stub）：STALL_CLKS 参数 + 运行时 +PPI_STALL_CLKS 覆盖；ACTIVE 前 N 拍 TxReadyHS 拉低（数据保持不采样），验证 ppi_tx 按 ready 保持/推进不丢数据。
- 负向用例：tc_err_crc / tc_err_ecc_1bit / tc_err_ecc_2bit / tc_err_wc（D-PHY LANE 单包注入 + checker/stats 精确断言 + INJECT HIT 签名）；tc_err_cphy_notrans / _illegal / _sync / _post（直驱引擎 + lane_error 断言）；正向 tc_ppi_stall（进回归）。sim/Makefile 新增 negative2 目标（TEST FAILED + 精确 UVM_ERROR 计数 + 签名 grep）。

### 验证证据（VM VCS V-2023.12-SP2 + UVM 1.2）

| 检查项 | 结果 |
| --- | --- |
| make compile MODE=phy_fun | 0 error / 0 warning（Verdi KDB，含 VCX 修复后复验） |
| tc_err_crc | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_CRC_DATA（2 UVM_ERROR） |
| tc_err_ecc_1bit | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_ECC_CORRECTED（2） |
| tc_err_ecc_2bit | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_ECC_UNCORRECTABLE（2） |
| tc_err_wc | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_WC_RANGE（2） |
| tc_err_cphy_notrans | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_CPHY_NO_TRANSITION（1，看门狗命中） |
| tc_err_cphy_illegal | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL（1） |
| tc_err_cphy_sync | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_CPHY_SYNC（1） |
| tc_err_cphy_post | EXPECTED FAIL，INJECT HIT MIPI_CSI_ERR_CPHY_POST（1） |
| tc_ppi_stall（+PPI_STALL_CLKS=5 反压） | PASS，checker matched=12 mismatch=0（反压无丢字） |
| make regress MODE=phy_fun | 14/14 passed, 0 failed（看门狗未误伤 M3 测试） |
| make regress MODE=base_fun | 2/2 passed（老用例零回归） |
| make negative（base checker / extra actual） | 精确签名命中 |
| 提交 | d3b8425 M5 phase1: error injection + 9 negative/stall cases |

### 推迟到 Phase 2

- 时序检查器（D-PHY/C-PHY ns+UI 两套计数）；
- covergroup（6 wire state/30 跳变/28 region/DT/VC/WC）、SVA；
- stats/debug 汇总、多种子回归；
- 负向用例进回归流水线；
- D-PHY clock lane 建模、C-PHY filler 打包、PPI 与线级引擎串联；
- VCX 注入测试（pos 24/25，位映射已修，测试待补）。

---

## M4（2026-12-05）：PPI 通路（HS 数据自环）✅

### 当前状态

完成 PPI HS 通路：tx_if/rx_if 换上 Table 50/68 原名的 PPI HS 子集（TxRequestHS / TxWordValidHS / TxDataHS[15:0] / TxDataTransferEnHS / Enable / Stopstate / TxWordClkHS / TxReadyHS + RxWordClkHS / RxActiveHS / RxValidHS / RxDataHS[15:0] / RxSyncHS，16-bit 字导向）；mipi_csi_ppi_tx / mipi_csi_ppi_rx 引擎 + th/mipi_csi_phy_stub 理想 PHY 桩（自由字时钟 + 握手 + 打拍直通）；driver/monitor 按 access_mode=PPI 接线（D-PHY 8-bit 字节装低 8 位 / C-PHY 16-bit word）；tc_ppi_loopback 1/2/4 lane + tc_ppi_loopback_cphy 全部通过。

### 新增/修改

- 引擎（env/agents/{tx,rx}）：mipi_csi_ppi_tx.sv（首字随 TxRequestHS 预载 + 各 lane 按 TxReadyHS 推进/保持；bytes_to_lane_words_dphy / bytes_to_lane_words_cphy 打包辅助）、mipi_csi_ppi_rx.sv（电平敏感布防 + RxSyncHS 检查 + 16-bit 采样；merge_dphy_bytes / merge_cphy_words / words_to_bytes 合并辅助；lane_error/lane_synced 曝光）。
- PHY 桩（th/）：mipi_csi_phy_stub.sv（同源自由字时钟 WORD_PS；IDLE/PREPARE/ACTIVE/CLOSE 四态握手；Enable 门控；PREPARE_CLKS==0 特判；16-bit 打拍直通）；harness 例化并就近连线。
- 接口：tx_if/rx_if 的占位 ppi_* 换成 PPI HS 子集（协议驱动/协议采样方向清晰，初始值 0 消除 X；TxDataTransferEnHS 恒 1 不节流）。
- agent：tx_driver / rx_monitor 新增 access_mode==PPI 分支（D-PHY 字节 / C-PHY word 打包-合并-还原），共用 process_packet（parse + ECC/CRC 完整性 + ap.write）；LANE+CPHY+en_phy 不支持组合 uvm_fatal 早报错。
- 测试：tc_ppi_loopback{,_2lane,_4lane}（pkt_seq 12 包经 env 全链路 + checker 逐包匹配）、tc_ppi_loopback_cphy（word seq -> RAW8 长包 env 链路 + checker；另自建只读 ppi_rx 旁路逐 word 比对）。

### 验证证据（VM VCS V-2023.12-SP2 + UVM 1.2）

| 检查项 | 结果 |
| --- | --- |
| make compile MODE=phy_fun | 0 error / 0 warning（Verdi KDB） |
| tc_ppi_loopback（D-PHY，1 lane） | TEST PASSED，checker matched=12 mismatch=0 |
| tc_ppi_loopback_2lane / _4lane（尾字不齐） | TEST PASSED，checker matched=12 mismatch=0 |
| tc_ppi_loopback_cphy（C-PHY 16-bit word） | TEST PASSED，checks=69 mismatches=0（68 word + 1 字数），checker matched=1 |
| make regress MODE=phy_fun | 13/13 passed, 0 failed（M1/M2/M3 基线 checks 数不变） |
| make regress MODE=base_fun | 2/2 passed（老用例零回归） |
| make negative（checker / extra actual） | 精确签名命中 |
| 提交 | e87b892 M4: PPI HS loopback (phy_stub + ppi_tx/rx, D-PHY 8-bit / C-PHY 16-bit) |

### 评审修复（两轮）

- round1（关键项）：C-PHY 初版用 8-bit×2 拍传 16-bit word 偏离 PPI 16-bit 语义；TX 只在开始前等一次全 lane ready、未按 ready 逐字推进；RxSyncHS 未采样（同步完成指示丢失不可检）；等全向量 TxReadyHS 会因未用 lane 恒 IDLE 挂起。
- round2（9 项）：
  1. 数据通路改 16-bit（TxDataHS/RxDataHS [15:0]，D-PHY 字节装低 8 位、C-PHY 整 word）；
  2. 首字随 TxRequestHS 预载（request 拉高同时数据/valid 就位）；
  3. TX 按 ready 推进/保持（TxReadyHS=0 保持数据不变，=1 的采样沿过后才换字；每 lane 独立推进）；
  4. RX 检查 RxSyncHS（缺失 -> lane_error=ERR_CPHY_SYNC、ok=0）；
  5. PREPARE_CLKS==0 特判（request 后立即 ACTIVE 不计数）；
  6. PPI 协议侧信号初始值 0 消除 X（TxDataTransferEnHS 恒 1）；
  7. Enable 门控（stub：Enable==0 输出回默认 inactive；tc_base 配置级驱动 Enable，不逐 burst 翻转）；
  8. RX 电平敏感布防（while(!RxActiveHS) 时钟沿轮询，替代沿触发布防）；
  9. 不支持组合（LANE+CPHY+en_phy）driver/monitor 双侧 uvm_fatal 早报错 + 2/4-lane 覆盖（尾字不齐场景）。
- 实现期自防的两类竞态（推演验证，未返工）：协议侧 negedge 换字 / posedge 被 PHY 采样；stub NBA 打拍 + RX 同沿阻塞读 = 确定性流水不丢拍。

### 推迟到 M5

- D-PHY clock lane PPI 建模（TxRequestHS/TxReadyHS clock lane 同名不同义）；
- PPI 时序断言 / covergroup；
- 看门狗（超时采样）；
- 负向注入（stall / 非法请求 / 无 sync / partial valid / lane skew）；
- C-PHY filler 打包规则（mipi_csi_cphy_filler 已验证待接）；
- PPI 与线级引擎串联（PPI -> 真实 PHY 引擎）。

---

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
