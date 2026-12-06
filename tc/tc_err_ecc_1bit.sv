// ----------------------------------------------------------------------------
// tc_tc_err_ecc_1bit.sv（M5 Phase1 包级注入负向；共用基类 tc_err_pkt_base 在 tc_err_crc.sv）
// ----------------------------------------------------------------------------
class tc_err_ecc_1bit extends tc_err_pkt_base;
    `uvm_component_utils(tc_err_ecc_1bit)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        err_inject.ecc_en = 1'b1;
        err_inject.ecc_bit_pos0 = 5'd0;   // DI bit0
        err_inject.ecc_bit_pos1 = 5'd0;   // 未使用
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (env.checker.mismatch_count == 1 && env.rx_agent.mon.stats.ecc_corrected == 1) begin
            env.coverage.sample_err(MIPI_CSI_ERR_ECC_CORRECTED);   // M5P2a：err_cg 采样
            `uvm_info("TC_ERR_ECC_1BIT",
                "INJECT HIT MIPI_CSI_ERR_ECC_CORRECTED (mismatch=1, ecc_corrected=1)", UVM_NONE)
        end else begin
            `uvm_error("TC_ERR_ECC_1BIT", $sformatf(
                "INJECT MISS: expected mismatch=1 ecc_corrected=1, got mismatch=%0d ecc_corrected=%0d",
                env.checker.mismatch_count, env.rx_agent.mon.stats.ecc_corrected))
        end
    endfunction
endclass
