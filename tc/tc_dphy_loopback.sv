// ----------------------------------------------------------------------------
// tc_dphy_loopback.sv
// 用途：D-PHY 1 lane 线级自环最小闭环。短包 + 长包 RAW8 混合，逐包内容匹配。
// ----------------------------------------------------------------------------
class tc_dphy_loopback extends tc_base;
    int unsigned num_long = 8;
    int unsigned num_short = 4;

    `uvm_component_utils(tc_dphy_loopback)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b1;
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
