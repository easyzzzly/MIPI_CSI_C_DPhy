package mipi_csi_rx_agent_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import mipi_csi_common_pkg::*;

    typedef uvm_sequencer#(mipi_csi_item) mipi_csi_rx_sequencer;

    `include "mipi_csi_rx_config.sv"
    `include "mipi_csi_dphy_rx.sv"
    `include "mipi_csi_cphy_rx.sv"
    `include "mipi_csi_ppi_rx.sv"
    `include "mipi_csi_rx_driver.sv"
    `include "mipi_csi_rx_monitor.sv"
    `include "mipi_csi_rx_agent.sv"
endpackage
