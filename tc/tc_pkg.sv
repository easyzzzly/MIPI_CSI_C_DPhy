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
endpackage
