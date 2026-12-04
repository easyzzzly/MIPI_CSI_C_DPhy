package mipi_csi_seq_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import mipi_csi_common_pkg::*;

    `include "mipi_csi_arch_seq.sv"
    `include "mipi_csi_pkt_seq.sv"
    `include "mipi_csi_frame_seq.sv"
    // M3：C-PHY 线级自环用确定性 word 序列
    `include "mipi_csi_cphy_word_seq.sv"
endpackage
