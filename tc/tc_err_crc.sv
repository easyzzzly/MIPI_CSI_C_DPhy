// ----------------------------------------------------------------------------
// tc_err_*.sv
// 用途：M5 Phase1 包级错误注入负向用例（D-PHY LANE 线级自环，en_phy=1）。
//       单个长包（num_short=0/num_long=1），err_inject 篡改 wire 上的字节流，
//       RM 期望不受影响 -> checker 报 1 个 mismatch + monitor 报对应 ECC/CRC 错。
//       check_phase 命中精确条件后打印 INJECT HIT 签名（供 make negative2 grep）。
// ----------------------------------------------------------------------------
// 共用基类：包级注入负向（run_phase 发 1 个长包，等 checker 消费）
class tc_err_pkt_base extends tc_base;
    int unsigned num_long = 1;
    int unsigned num_short = 0;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b1;                 // D-PHY 线级自环
        access_mode = MIPI_CSI_LANE;
        phy_type = MIPI_CSI_DPHY;
        lane_count = 1;
    endfunction

    task run_phase(uvm_phase phase);
        mipi_csi_pkt_seq seq;
        phase.raise_objection(this);
        seq = mipi_csi_pkt_seq::type_id::create("seq");
        seq.num_long = num_long;
        seq.num_short = num_short;
        seq.start(env.tx_agent.sqr);
        wait_checker_done(num_long + num_short);
        #100ns;
        phase.drop_objection(this);
    endtask
endclass

// CRC 注入：翻转 payload 某位（CRC 字段不动）-> RX crc_ok=0（ERR_CRC_DATA）
class tc_err_crc extends tc_err_pkt_base;
    `uvm_component_utils(tc_err_crc)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        err_inject.crc_en = 1'b1;
        err_inject.crc_byte_idx = 5;   // payload 第 5 字节
        err_inject.crc_bit_idx = 1;
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (env.checker.mismatch_count == 1 && env.rx_agent.mon.stats.crc_bad == 1) begin
            env.coverage.sample_err(MIPI_CSI_ERR_CRC_DATA);   // M5P2a：err_cg 采样
            `uvm_info("TC_ERR_CRC",
                "INJECT HIT MIPI_CSI_ERR_CRC_DATA (mismatch=1, crc_bad=1)", UVM_NONE)
        end else begin
            `uvm_error("TC_ERR_CRC", $sformatf(
                "INJECT MISS: expected mismatch=1 crc_bad=1, got mismatch=%0d crc_bad=%0d",
                env.checker.mismatch_count, env.rx_agent.mon.stats.crc_bad))
        end
    endfunction
endclass
