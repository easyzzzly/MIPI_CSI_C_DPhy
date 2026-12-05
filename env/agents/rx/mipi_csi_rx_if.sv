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

    // ---- PPI HS 子集（M4；VIP=PROTOCOL，PHY 驱动、协议采样）----
    // 16-bit 字导向：RxDataHS 每 lane 16 bit。无反压（no throttle）：协议必须接收
    // 每一个 RxValidHS 有效拍。RxValidHS 语义随 phy_type：D-PHY=低 8 位字节有效；
    // C-PHY=16-bit word 有效。NUM_LANES 通用于 D-PHY lane 与 C-PHY trio。
    logic [NUM_LANES-1:0]      RxWordClkHS;    // 接收字时钟（规范要求每 lane 一个）
    logic [NUM_LANES-1:0]      RxActiveHS;     // 正在接收 HS 数据
    logic [NUM_LANES-1:0]      RxValidHS;      // 本拍 RxDataHS 有效
    logic [NUM_LANES-1:0][15:0] RxDataHS;      // 16-bit 数据通路
    logic [NUM_LANES-1:0]      RxSyncHS;       // SoT 后同步完成指示（1 拍）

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
        input RxActiveHS;
        input RxValidHS;
    endclocking

    modport drv_mp (
        input clk, input rst_n,
        inout dphy_clk_p, inout dphy_clk_n, inout dphy_clk_hs_en,
        inout dphy_data_p, inout dphy_data_n, inout dphy_data_hs_en,
        inout cphy_a, inout cphy_b, inout cphy_c, inout cphy_hs_en,
        input RxWordClkHS, input RxActiveHS, input RxValidHS, input RxDataHS, input RxSyncHS
    );

    modport mon_mp (
        input clk, input rst_n,
        clocking mon_cb,
        inout dphy_clk_p, inout dphy_clk_n, inout dphy_clk_hs_en,
        inout dphy_data_p, inout dphy_data_n, inout dphy_data_hs_en,
        inout cphy_a, inout cphy_b, inout cphy_c,
        input RxWordClkHS, input RxActiveHS, input RxValidHS, input RxDataHS, input RxSyncHS
    );
endinterface
