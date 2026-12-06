// ----------------------------------------------------------------------------
// mipi_csi_assertions.sv
// 用途：M5 Phase 2a 协议断言（module，harness 例化，接 tx_vif）。
//   D-PHY：LP-01 之后必须进 LP-00（SoT 序列 LP-11->LP-01->LP-00 的步进）；
//          HS-Sync 序列 00011101（hs_en 上升后前 8 个字时钟上升沿逐位核对 8'hB8）。
//   C-PHY：HS 期间三线电平互异（合法 6 状态）；相邻 UI wire state 必须不同
//          （mid-UI 采样时钟 + $past 电平比较；锚点 settle 静置期由连续 UI 计数裕量排除）。
//   PPI  ：TxRequestHS 0->1 仅当上一拍 Stopstate==1（$past：本拍 NBA 已清 Stopstate，
//          直接查当前值会假失败）。
// 开关：sva_en 输入（harness 经 config_db 由 test 驱动，负向用例构造里置 0）。
// 依据：m5_phase2a_coverage_contract §2。
// ----------------------------------------------------------------------------
`timescale 1ns/1ps

module mipi_csi_assertions #(
    parameter int NUM_LANES = 4,          // D-PHY lane / PPI lane
    parameter int NUM_TRIOS = 3,          // C-PHY trio
    parameter int unsigned UI_PS = 1000,  // C-PHY UI 周期（ps）
    parameter int SETTLE_UI = 6           // C-PHY 锚点静置 UI 数（与 cphy_tx 默认一致）
)(
    mipi_csi_tx_if vif,
    input logic sva_en
);
    // D-PHY HS-Sync：B8（1011_1000），LSB-first 线序 00011101；
    // 移位寄存器左移装入后按线序比较（b0 最先进 sr[7]）
    localparam logic [7:0] DPHY_SYNC_SEQ  = 8'hB8;
    localparam logic [7:0] DPHY_SYNC_WIRE = 8'b0001_1101;   // B8 位反转 = 线序

    // C-PHY mid-UI 采样时钟（相位 ui/2：burst 起点均为 ui 整数倍时采样落在 UI 中点，
    // 避开边界竞态）
    logic ui_clk;
    initial begin
        ui_clk = 1'b0;
        forever begin
            #((UI_PS/2) * 1ps);
            ui_clk = 1'b1;
            #((UI_PS - UI_PS/2) * 1ps);
            ui_clk = 1'b0;
        end
    end

    function automatic bit lvls_distinct(logic [5:0] lv);
        // 三线电平互异（A/B/C 各不相同 -> 合法 6 wire state 之一）
        return (lv[5:4] != lv[3:2]) && (lv[3:2] != lv[1:0]) && (lv[5:4] != lv[1:0]);
    endfunction

    // ---- D-PHY：每 lane（procedural 检查：事件语义确定，不受 property 采样区影响）----
    for (genvar l = 0; l < NUM_LANES; l++) begin : g_dphy
        wire [1:0] lp_lvl = {vif.dphy_data_p[l], vif.dphy_data_n[l]};

        // SoT 步进：LP 相位里 LP-01 出现后，下一个电平变化必须是 LP-00。
        // HS 期间不查（差分位 (p,n)=(0,1) 与 LP-01 同貌，非 LP 语义）。
        bit lp01_pending;
        initial lp01_pending = 1'b0;
        always @(lp_lvl) begin
            if (sva_en && !vif.dphy_data_hs_en[l]) begin
                if (lp01_pending && (lp_lvl != 2'b00)) begin
                    $error("[SVA] D-PHY lane %0d: LP-01 not followed by LP-00 (got %b)",
                        l, lp_lvl);
                end
                lp01_pending = (lp_lvl == 2'b01);
            end else begin
                lp01_pending = 1'b0;
            end
        end

        // HS-Sync：每个 HS burst 必须包含 sync 字 00011101（B8 LSB-first 线序）。
        // 字时钟上升沿落在数据位中点（与 RX 采样同相）：移位寄存器左移逐位装入
        //（与线序常量 0001_1101 比较）；was_hs 追踪"上一拍在 HS"，离开 HS 的首拍
        // 核对本 burst 至少命中一次（与 HS-ZERO 长度无关）。
        logic [7:0] sync_sr;
        bit sync_seen;
        bit was_hs;
        initial begin
            sync_sr = 8'h0;
            sync_seen = 1'b0;
            was_hs = 1'b0;
        end
        always @(posedge vif.dphy_clk_p) begin
            if (vif.dphy_data_hs_en[l]) begin
                if ({sync_sr[6:0], vif.dphy_data_p[l]} == DPHY_SYNC_WIRE) begin
                    sync_seen = 1'b1;
                end
                sync_sr <= {sync_sr[6:0], vif.dphy_data_p[l]};
                was_hs <= 1'b1;
            end else begin
                if (was_hs && sva_en && !sync_seen) begin
                    $error("[SVA] D-PHY lane %0d: HS burst without sync word 00011101 (B8)", l);
                end
                sync_sr <= 8'h0;
                sync_seen <= 1'b0;
                was_hs <= 1'b0;
            end
        end
    end

    // ---- C-PHY：每 trio ----
    for (genvar t = 0; t < NUM_TRIOS; t++) begin : g_cphy
        wire [5:0] cphy_lvls = {vif.cphy_a[2*t +: 2], vif.cphy_b[2*t +: 2], vif.cphy_c[2*t +: 2]};

        // 三线电平互异：HS 期间每次电平变化处检查
        a_cphy_distinct : assert property (@(cphy_lvls) disable iff (!sva_en)
            vif.cphy_hs_en[t] |-> lvls_distinct(cphy_lvls))
            else $error("[SVA] C-PHY trio %0d: line levels not distinct (%b)", t, cphy_lvls);

        // 相邻 UI wire state 不同：mid-UI 采样，$past 电平比较；
        // 锚点 settle 静置期用"连续在 HS 的 UI 计数 > SETTLE_UI"排除（首个 preamble
        // UI 也不查，其后每对相邻 UI 必须换电平）。
        int unsigned hs_cnt;
        initial hs_cnt = 0;
        always @(posedge ui_clk) begin
            hs_cnt <= vif.cphy_hs_en[t] ? (hs_cnt + 1) : 0;
        end
        a_cphy_ui_change : assert property (@(posedge ui_clk) disable iff (!sva_en)
            (vif.cphy_hs_en[t] && $past(vif.cphy_hs_en[t]) && ($past(hs_cnt) > SETTLE_UI))
            |-> (cphy_lvls != $past(cphy_lvls)))
            else $error("[SVA] C-PHY trio %0d: wire state unchanged across UI (same-state run)", t);
    end

    // ---- PPI：每 lane ----
    for (genvar l = 0; l < NUM_LANES; l++) begin : g_ppi
        // TxRequestHS 0->1 仅当 Stopstate==1：查 $past（本沿 stub 的 NBA 已清 Stopstate，
        // 当前值必然为 0，直接比较会假失败）
        a_ppi_request_stopstate : assert property (@(posedge vif.TxWordClkHS) disable iff (!sva_en)
            $rose(vif.TxRequestHS[l]) |-> ($past(vif.Stopstate[l]) === 1'b1))
            else $error("[SVA] PPI lane %0d: TxRequestHS 0->1 while Stopstate!=1", l);
    end
endmodule
