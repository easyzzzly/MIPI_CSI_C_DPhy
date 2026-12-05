`timescale 1ns/1ps

module mipi_csi_harness;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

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
        .Stopstate     (tx_vif.Stopstate),
        .TxWordClkHS   (tx_vif.TxWordClkHS),
        .TxReadyHS     (tx_vif.TxReadyHS),
        .RxWordClkHS   (rx_vif.RxWordClkHS),
        .RxActiveHS    (rx_vif.RxActiveHS),
        .RxValidHS     (rx_vif.RxValidHS),
        .RxDataHS      (rx_vif.RxDataHS),
        .RxSyncHS      (rx_vif.RxSyncHS)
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
