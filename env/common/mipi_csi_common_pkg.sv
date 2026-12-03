package mipi_csi_common_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    typedef enum bit {
        MIPI_CSI_DPHY,
        MIPI_CSI_CPHY
    } mipi_csi_phy_e;

    typedef enum bit {
        MIPI_CSI_LANE,
        MIPI_CSI_PPI
    } mipi_csi_access_e;

    `include "mipi_csi_item.sv"
endpackage
