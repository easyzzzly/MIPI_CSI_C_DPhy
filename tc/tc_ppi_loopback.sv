// ----------------------------------------------------------------------------
// tc_ppi_loopback.sv
// 用途：PPI HS 通路自环（D-PHY 8-bit 字节导向）。VIP=PROTOCOL 经 phy_stub（理想
//       PHY）回环：driver -> ppi_tx -> stub -> ppi_rx -> monitor -> parser -> checker。
//       复用 mipi_csi_pkt_seq（短包 + RAW8 长包）与 checker 逐包匹配。
// ----------------------------------------------------------------------------
class tc_ppi_loopback extends tc_base;
    `uvm_component_utils(tc_ppi_loopback)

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
        #100ns;
        phase.drop_objection(this);
    endtask
endclass
