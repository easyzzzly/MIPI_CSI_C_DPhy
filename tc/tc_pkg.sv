package tc_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import mipi_csi_common_pkg::*;
    import mipi_csi_tx_agent_pkg::*;
    import mipi_csi_rx_agent_pkg::*;
    import mipi_csi_env_pkg::*;
    import mipi_csi_seq_pkg::*;

    `include "tc_base.sv"
    `include "tc_arch_smoke.sv"
    `include "tc_checker_negative.sv"
    `include "tc_extra_actual_negative.sv"
    // M1：规范测试向量自检（CRC16 / 包头 ECC / C-PHY 16<->7 映射）
    `include "tc_spec_vectors.sv"
    // M2：D-PHY 线级自环（1/2/4 lane）+ 完整帧格式
    `include "tc_dphy_loopback.sv"
    `include "tc_dphy_loopback_2lane.sv"
    `include "tc_dphy_loopback_4lane.sv"
    `include "tc_frame_formats.sv"
    // M2：CSI-2 包级单元自检（packetizer->parser round-trip，不经 PHY）
    `include "tc_packet_unit.sv"
    // M3：C-PHY 线级自环（1/2/3 trio，word 级）
    `include "tc_cphy_loopback.sv"
    `include "tc_cphy_loopback_2trio.sv"
    `include "tc_cphy_loopback_3trio.sv"
    // M4：PPI HS 通路自环（D-PHY 字节 / C-PHY word）
    `include "tc_ppi_loopback.sv"
    `include "tc_ppi_loopback_2lane.sv"
    `include "tc_ppi_loopback_4lane.sv"
    `include "tc_ppi_loopback_cphy.sv"
    // M5 Phase1：错误注入负向用例 + PPI stall 正向用例
    `include "tc_err_crc.sv"
    `include "tc_err_ecc_1bit.sv"
    `include "tc_err_ecc_2bit.sv"
    `include "tc_err_wc.sv"
    `include "tc_err_cphy_notrans.sv"
    `include "tc_err_cphy_illegal.sv"
    `include "tc_err_cphy_sync.sv"
    `include "tc_err_cphy_post.sv"
    `include "tc_ppi_stall.sv"
endpackage
