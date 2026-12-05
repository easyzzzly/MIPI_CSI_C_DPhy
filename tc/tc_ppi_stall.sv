// ----------------------------------------------------------------------------
// tc_ppi_stall.sv
// 用途：M5 Phase1 PPI 反压（stall）正向用例。stub 在 ACTIVE 前 N 拍拉低
//       TxReadyHS（+PPI_STALL_CLKS=<n> 运行时传入；默认 0=不 stall），
//       协议侧 ppi_tx 按 ready 保持数据 -> 最终 payload 全匹配（反压不丢数据）。
//       走 env 链路（pkt_seq 12 包 + checker 逐包匹配）。
// ----------------------------------------------------------------------------
class tc_ppi_stall extends tc_base;
    `uvm_component_utils(tc_ppi_stall)

    int unsigned num_long = 8;
    int unsigned num_short = 4;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b0;                       // PPI 通路，不经线级引擎
        access_mode = MIPI_CSI_PPI;
        phy_type = MIPI_CSI_DPHY;
    endfunction

    task run_phase(uvm_phase phase);
        mipi_csi_pkt_seq seq;
        phase.raise_objection(this);
        seq = mipi_csi_pkt_seq::type_id::create("seq");
        seq.num_long = num_long;
        seq.num_short = num_short;
        seq.start(env.tx_agent.sqr);
        wait_checker_done(num_long + num_short);
        `uvm_info("TC_PPI_STALL",
            "PPI stall loopback done: checker matched all 12 packets (no data loss under backpressure)",
            UVM_NONE)
        #100ns;
        phase.drop_objection(this);
    endtask
endclass
