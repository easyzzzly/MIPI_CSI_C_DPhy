interface mipi_csi_tx_if #(
    parameter int NUM_LANES = 4,
    parameter int NUM_TRIOS = 3,
    parameter int PPI_DATA_WIDTH = 32
) (
    input logic clk,
    input logic rst_n,
    inout wire dphy_clk_p,
    inout wire dphy_clk_n,
    inout wire [NUM_LANES-1:0] dphy_data_p,
    inout wire [NUM_LANES-1:0] dphy_data_n,
    inout wire [NUM_TRIOS-1:0] cphy_a,
    inout wire [NUM_TRIOS-1:0] cphy_b,
    inout wire [NUM_TRIOS-1:0] cphy_c
);
    logic ppi_valid;
    logic ppi_ready;
    logic [PPI_DATA_WIDTH-1:0] ppi_data;

    clocking mon_cb @(posedge clk);
        default input #1step;
        input ppi_valid;
        input ppi_ready;
        input ppi_data;
    endclocking

    modport drv_mp (
        input clk,
        input rst_n,
        inout dphy_clk_p,
        inout dphy_clk_n,
        inout dphy_data_p,
        inout dphy_data_n,
        inout cphy_a,
        inout cphy_b,
        inout cphy_c,
        output ppi_valid,
        output ppi_data,
        input ppi_ready
    );

    modport mon_mp (
        input clk,
        input rst_n,
        clocking mon_cb,
        inout dphy_clk_p,
        inout dphy_clk_n,
        inout dphy_data_p,
        inout dphy_data_n,
        inout cphy_a,
        inout cphy_b,
        inout cphy_c
    );
endinterface
