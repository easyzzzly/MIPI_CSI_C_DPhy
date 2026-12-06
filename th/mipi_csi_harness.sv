`timescale 1ns/1ps

module mipi_csi_harness;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import mipi_csi_common_pkg::*;

    logic clk;
    logic rst_n;
    tri dphy_clk_p;
    tri dphy_clk_n;
    tri dphy_clk_hs_en;
    tri [3:0] dphy_data_p;
    tri [3:0] dphy_data_n;
    tri [3:0] dphy_data_hs_en;
    tri [5:0] cphy_a;          // 2*3-1：每 trio 2bit 电平
    tri [5:0] cphy_b;
    tri [5:0] cphy_c;
    tri [2:0] cphy_hs_en;
    string fsdb_file;

    // M5P1：PPI stall 值（默认 0）。来源优先级：test 的 config_db（首个 clk 沿后读，
    // 此时 UVM build 已完成）> +PPI_STALL_CLKS plusarg > 0。驱动给 stub 的 StallClksIn。
    logic [31:0] ppi_stall_clks = '0;
    logic ppi_stall_obs;
    int unsigned stall_cfg;

    initial begin
        void'($value$plusargs("PPI_STALL_CLKS=%d", ppi_stall_clks));
        @(posedge clk);   // t=clk 半周期：UVM build/run（t=0）已完成，test 的 config 可见
        if (uvm_config_db#(int unsigned)::get(null, "uvm_test_top", "ppi_stall_clks", stall_cfg)) begin
            ppi_stall_clks = 32'(stall_cfg);
        end
    end

    // stall 观测镜像：stub 的 stall_observed -> 包级全局（tc_ppi_stall 断言用）
    always @(posedge clk) begin
        if (ppi_stall_obs) mipi_csi_ppi_stall_observed = 1'b1;
    end

    // M5P2a：SVA 门控（默认 1=开；test 经 config_db 在首个 clk 沿后可关，负向用例置 0）
    logic sva_en_w = 1'b1;
    bit sva_cfg;
    initial begin
        @(posedge clk);
        if (uvm_config_db#(bit)::get(null, "uvm_test_top", "sva_en", sva_cfg)) begin
            sva_en_w = sva_cfg;
        end
    end

    mipi_csi_tx_if tx_vif (
        .clk(clk),
        .rst_n(rst_n),
        .dphy_clk_p(dphy_clk_p),
        .dphy_clk_n(dphy_clk_n),
        .dphy_clk_hs_en(dphy_clk_hs_en),
        .dphy_data_p(dphy_data_p),
        .dphy_data_n(dphy_data_n),
        .dphy_data_hs_en(dphy_data_hs_en),
        .cphy_a(cphy_a),
        .cphy_b(cphy_b),
        .cphy_c(cphy_c),
        .cphy_hs_en(cphy_hs_en)
    );

    // M4：PPI 理想 PHY 回环桩（VIP=PROTOCOL，stub=PHY）
    mipi_csi_phy_stub #(
        .NUM_LANES     (4),
        .WORD_PS       (8000),    // 8ns 字时钟
        .PREPARE_CLKS  (4)
    ) phy_stub_i (
        .TxRequestHS   (tx_vif.TxRequestHS),
        .TxWordValidHS (tx_vif.TxWordValidHS),
        .TxDataHS      (tx_vif.TxDataHS),
        .TxDataTransferEnHS (tx_vif.TxDataTransferEnHS),
        .Enable        (tx_vif.Enable),
        .StallClksIn   (ppi_stall_clks),
        .stall_observed(ppi_stall_obs),
        .Stopstate     (tx_vif.Stopstate),
        .TxWordClkHS   (tx_vif.TxWordClkHS),
        .TxReadyHS     (tx_vif.TxReadyHS),
        .RxWordClkHS   (rx_vif.RxWordClkHS),
        .RxActiveHS    (rx_vif.RxActiveHS),
        .RxValidHS     (rx_vif.RxValidHS),
        .RxDataHS      (rx_vif.RxDataHS),
        .RxSyncHS      (rx_vif.RxSyncHS)
    );

    // M5P2a：协议断言（D-PHY SoT/Sync、C-PHY 线级、PPI 握手；sva_en 门控）
    mipi_csi_assertions #(
        .NUM_LANES (4),
        .NUM_TRIOS (3),
        .UI_PS     (1000),
        .SETTLE_UI (6)
    ) sva_i (
        .vif   (tx_vif),
        .sva_en(sva_en_w)
    );

    mipi_csi_rx_if rx_vif (
        .clk(clk),
        .rst_n(rst_n),
        .dphy_clk_p(dphy_clk_p),
        .dphy_clk_n(dphy_clk_n),
        .dphy_clk_hs_en(dphy_clk_hs_en),
        .dphy_data_p(dphy_data_p),
        .dphy_data_n(dphy_data_n),
        .dphy_data_hs_en(dphy_data_hs_en),
        .cphy_a(cphy_a),
        .cphy_b(cphy_b),
        .cphy_c(cphy_c),
        .cphy_hs_en(cphy_hs_en)
    );

    initial begin
        clk = 1'b0;
        forever #5ns clk = ~clk;
    end

    initial begin
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n <= 1'b1;
    end

    initial begin
        if (!$value$plusargs("FSDB_FILE=%s", fsdb_file)) begin
            fsdb_file = "mipi_csi.fsdb";
        end
        uvm_config_db#(virtual mipi_csi_tx_if)::set(null,
            "uvm_test_top.env.tx_agent", "vif", tx_vif);
        uvm_config_db#(virtual mipi_csi_rx_if)::set(null,
            "uvm_test_top.env.rx_agent", "vif", rx_vif);
        $fsdbDumpfile(fsdb_file);
        $fsdbDumpvars(0, mipi_csi_harness, "+all");
        $fsdbDumpMDA(16, mipi_csi_harness);
        run_test();
    end
endmodule
