interface mipi_csi_tx_if #(
    parameter int NUM_LANES = 4,
    parameter int NUM_TRIOS = 3,
    parameter int PPI_DATA_WIDTH = 32
) (
    input logic clk,
    input logic rst_n,
    inout wire dphy_clk_p,
    inout wire dphy_clk_n,
    inout wire dphy_clk_hs_en,
    inout wire [NUM_LANES-1:0] dphy_data_p,
    inout wire [NUM_LANES-1:0] dphy_data_n,
    inout wire [NUM_LANES-1:0] dphy_data_hs_en,
    inout wire [NUM_TRIOS-1:0] cphy_a,
    inout wire [NUM_TRIOS-1:0] cphy_b,
    inout wire [NUM_TRIOS-1:0] cphy_c
);
    import mipi_csi_common_pkg::*;

    // PPI 并行侧（M4 用，先保留）
    logic ppi_valid;
    logic ppi_ready;
    logic [PPI_DATA_WIDTH-1:0] ppi_data;

    // ---- 波形可读 debug 状态（TX 引擎驱动，FSDB 可见）----
    mipi_csi_dphy_state_e dphy_tx_state = DPHY_ST_OFF;
    mipi_csi_dphy_lp_e   dphy_tx_lp_state = DPHY_LP_11;
    logic [7:0] dphy_tx_byte [NUM_LANES];
    logic       dphy_tx_bit  [NUM_LANES];
    logic       dphy_tx_byte_valid [NUM_LANES];

    // ---- TX 驱动侧变量（默认 LP-11 停止态）----
    logic drv_dphy_clk_hs_en = 1'b0;
    logic drv_dphy_clk_p = 1'b1;
    logic drv_dphy_clk_n = 1'b1;
    logic [NUM_LANES-1:0] drv_dphy_data_hs_en = '0;
    logic [NUM_LANES-1:0] drv_dphy_data_p = '1;
    logic [NUM_LANES-1:0] drv_dphy_data_n = '1;

    // 仅 TX 驱动线级：连续 assign 到 inout（RX 接口只读不驱动）
    assign dphy_clk_hs_en  = drv_dphy_clk_hs_en;
    assign dphy_clk_p      = drv_dphy_clk_p;
    assign dphy_clk_n      = drv_dphy_clk_n;
    assign dphy_data_hs_en = drv_dphy_data_hs_en;
    assign dphy_data_p     = drv_dphy_data_p;
    assign dphy_data_n     = drv_dphy_data_n;

    clocking mon_cb @(posedge clk);
        default input #1step;
        input ppi_valid;
        input ppi_ready;
        input ppi_data;
    endclocking

    modport drv_mp (
        input clk, input rst_n,
        inout dphy_clk_p, inout dphy_clk_n, inout dphy_clk_hs_en,
        inout dphy_data_p, inout dphy_data_n, inout dphy_data_hs_en,
        inout cphy_a, inout cphy_b, inout cphy_c,
        output ppi_valid, output ppi_data, input ppi_ready
    );

    modport mon_mp (
        input clk, input rst_n,
        clocking mon_cb,
        inout dphy_clk_p, inout dphy_clk_n, inout dphy_clk_hs_en,
        inout dphy_data_p, inout dphy_data_n, inout dphy_data_hs_en,
        inout cphy_a, inout cphy_b, inout cphy_c
    );
endinterface
