interface mipi_csi_rx_if #(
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
    inout wire [2*NUM_TRIOS-1:0] cphy_a,   // 每 trio 2bit 电平：0=low 1=mid 2=high
    inout wire [2*NUM_TRIOS-1:0] cphy_b,
    inout wire [2*NUM_TRIOS-1:0] cphy_c,
    inout wire [NUM_TRIOS-1:0] cphy_hs_en
);
    import mipi_csi_common_pkg::*;

    // PPI 并行侧（M4 用，先保留）
    logic ppi_valid;
    logic ppi_ready;
    logic [PPI_DATA_WIDTH-1:0] ppi_data;

    // ---- 波形可读 debug 状态（RX 引擎驱动，FSDB 可见）----
    mipi_csi_dphy_state_e dphy_rx_state = DPHY_ST_OFF;
    mipi_csi_dphy_lp_e   dphy_rx_lp_state = DPHY_LP_11;
    logic [7:0] dphy_rx_byte [NUM_LANES];
    logic       dphy_rx_byte_valid [NUM_LANES];
    logic       dphy_rx_bit  [NUM_LANES];
    logic       dphy_rx_bit_valid [NUM_LANES];

    // RX 只读，不驱动线级：不加任何 assign。

    // ---- C-PHY debug（RX 引擎驱动，FSDB 可见；标量 state 由 trio0 更新，各 trio 锁步）----
    mipi_csi_cphy_state_e cphy_rx_state = CPHY_ST_OFF;
    logic [15:0] cphy_rx_word [NUM_TRIOS];
    logic [2:0]  cphy_rx_sym  [NUM_TRIOS];
    logic [2:0]  cphy_rx_ws   [NUM_TRIOS];
    logic        cphy_rx_sym_valid [NUM_TRIOS];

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
        inout cphy_a, inout cphy_b, inout cphy_c, inout cphy_hs_en,
        input ppi_valid, input ppi_data, output ppi_ready
    );

    modport mon_mp (
        input clk, input rst_n,
        clocking mon_cb,
        inout dphy_clk_p, inout dphy_clk_n, inout dphy_clk_hs_en,
        inout dphy_data_p, inout dphy_data_n, inout dphy_data_hs_en,
        inout cphy_a, inout cphy_b, inout cphy_c
    );
endinterface
