// ----------------------------------------------------------------------------
// tc_err_wc.sv（M5 Phase1 包级注入负向；共用基类 tc_err_pkt_base 在 tc_err_crc.sv）
// WC 注入：WC+1 -> RX 长度失配（payload 多读/错位）+ WC 位属 ECC 覆盖 -> ecc 可纠。
// 精确签名：checker mismatch=1（wc/payload 失配）+ monitor ecc_corrected=1。
// ----------------------------------------------------------------------------
class tc_err_wc extends tc_err_pkt_base;
    `uvm_component_utils(tc_err_wc)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        err_inject.wc_en = 1'b1;
        err_inject.wc_delta = 1;
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (env.checker.mismatch_count == 1 && env.rx_agent.mon.stats.ecc_corrected == 1) begin
            env.coverage.sample_err(MIPI_CSI_ERR_WC_RANGE);   // M5P2a：err_cg 采样
            `uvm_info("TC_ERR_WC",
                "INJECT HIT MIPI_CSI_ERR_WC_RANGE (mismatch=1, ecc_corrected=1)", UVM_NONE)
        end else begin
            `uvm_error("TC_ERR_WC", $sformatf(
                "INJECT MISS: expected mismatch=1 ecc_corrected=1, got mismatch=%0d ecc_corrected=%0d",
                env.checker.mismatch_count, env.rx_agent.mon.stats.ecc_corrected))
        end
    endfunction
endclass
