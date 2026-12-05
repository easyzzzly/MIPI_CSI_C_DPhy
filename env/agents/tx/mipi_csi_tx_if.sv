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
    inout wire [2*NUM_TRIOS-1:0] cphy_a,   // 每 trio 2bit 电平：0=low 1=mid 2=high
    inout wire [2*NUM_TRIOS-1:0] cphy_b,
    inout wire [2*NUM_TRIOS-1:0] cphy_c,
    inout wire [NUM_TRIOS-1:0] cphy_hs_en
);
    import mipi_csi_common_pkg::*;

    // ---- PPI HS 子集（M4；VIP=PROTOCOL，信号名按 D-PHY v2.5 Table 50 / C-PHY v2.1 Table 68）----
    // 16-bit 字导向：TxDataHS/RxDataHS 每 lane 16 bit。TxWordValidHS/RxValidHS 每 lane
    // 1 bit，语义随 phy_type：D-PHY=字节有效（用低 8 位，高 8 位 0）；C-PHY=16-bit word 有效。
    // 小端字节序：D-PHY 低 8 位先发；C-PHY word={b[2n+1],b[2n]}。
    // NUM_LANES 通用于 D-PHY lane 与 C-PHY trio（PPI 模式不区分）。
    // 协议驱动（PHY 输入侧；初始值 0 消除 X）：
    logic [NUM_LANES-1:0]       TxRequestHS = '0;         // 0->1 SoT / 1->0 EoT，仅 Stopstate=1 时拉高
    logic [NUM_LANES-1:0]       TxWordValidHS = '0;       // 本拍 TxDataHS 有效
    logic [NUM_LANES-1:0][15:0] TxDataHS = '0;            // 16-bit 数据通路
    logic [NUM_LANES-1:0]       TxDataTransferEnHS = '1;  // 起始节流（不需要，恒 1）
    logic                       Enable = 1'b0;            // 协议侧使能（配置级驱动）
    // 协议采样（PHY 输出侧）：
    logic [NUM_LANES-1:0]      Stopstate;      // 唯一"PHY 空闲"判据
    logic                      TxWordClkHS;    // 发送字时钟（PHY 产生，发送 lane 共用一个）
    logic [NUM_LANES-1:0]      TxReadyHS;      // 本拍 TxDataHS 被 PHY 接收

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

    // ---- C-PHY debug（TX 引擎驱动，FSDB 可见；标量 state 由 trio0 更新，各 trio 锁步）----
    mipi_csi_cphy_state_e cphy_tx_state = CPHY_ST_OFF;
    logic [15:0] cphy_tx_word [NUM_TRIOS];
    logic [2:0]  cphy_tx_sym  [NUM_TRIOS];
    logic [2:0]  cphy_tx_ws   [NUM_TRIOS];

    // ---- C-PHY TX 驱动侧变量（默认 LP-111：三线均电平 2）----
    logic [NUM_TRIOS-1:0]   drv_cphy_hs_en = '0;
    logic [2*NUM_TRIOS-1:0] drv_cphy_a = {NUM_TRIOS{2'd2}};
    logic [2*NUM_TRIOS-1:0] drv_cphy_b = {NUM_TRIOS{2'd2}};
    logic [2*NUM_TRIOS-1:0] drv_cphy_c = {NUM_TRIOS{2'd2}};

    // 仅 TX 驱动 C-PHY 线级（RX 接口只读不驱动）
    assign cphy_hs_en = drv_cphy_hs_en;
    assign cphy_a = drv_cphy_a;
    assign cphy_b = drv_cphy_b;
    assign cphy_c = drv_cphy_c;

    clocking mon_cb @(posedge clk);
        default input #1step;
        input Stopstate;
        input TxReadyHS;
    endclocking

    modport drv_mp (
        input clk, input rst_n,
        inout dphy_clk_p, inout dphy_clk_n, inout dphy_clk_hs_en,
        inout dphy_data_p, inout dphy_data_n, inout dphy_data_hs_en,
        inout cphy_a, inout cphy_b, inout cphy_c, inout cphy_hs_en,
        output TxRequestHS, output TxWordValidHS, output TxDataHS,
        output TxDataTransferEnHS, output Enable,
        input Stopstate, input TxWordClkHS, input TxReadyHS
    );

    modport mon_mp (
        input clk, input rst_n,
        clocking mon_cb,
        inout dphy_clk_p, inout dphy_clk_n, inout dphy_clk_hs_en,
        inout dphy_data_p, inout dphy_data_n, inout dphy_data_hs_en,
        inout cphy_a, inout cphy_b, inout cphy_c,
        input Stopstate, input TxWordClkHS, input TxReadyHS, input TxDataTransferEnHS
    );
endinterface
