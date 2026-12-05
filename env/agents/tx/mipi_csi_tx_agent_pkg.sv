package mipi_csi_tx_agent_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import mipi_csi_common_pkg::*;

    typedef uvm_sequencer#(mipi_csi_item) mipi_csi_tx_sequencer;

    `include "mipi_csi_tx_config.sv"
    `include "mipi_csi_dphy_tx.sv"
    `include "mipi_csi_cphy_tx.sv"
    `include "mipi_csi_ppi_tx.sv"
    `include "mipi_csi_tx_driver.sv"
    `include "mipi_csi_tx_monitor.sv"
    `include "mipi_csi_tx_agent.sv"
endpackage
