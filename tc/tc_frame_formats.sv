// ----------------------------------------------------------------------------
// tc_frame_formats.sv
// 用途：完整 CSI-2 帧自环（FS/LS/LE/FE + RAW8 长包），逐包顺序匹配。
// ----------------------------------------------------------------------------
class tc_frame_formats extends tc_base;
    int unsigned num_lines = 2;
    int unsigned pkts_per_line = 2;
    int unsigned payload_len = 12;

    `uvm_component_utils(tc_frame_formats)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b1;
        lane_count = 1;
    endfunction

    task run_phase(uvm_phase phase);
        mipi_csi_frame_seq seq;
        int unsigned total;
        phase.raise_objection(this);
        seq = mipi_csi_frame_seq::type_id::create("seq");
        seq.num_lines = num_lines;
        seq.pkts_per_line = pkts_per_line;
        seq.payload_len = payload_len;
        total = 2 + num_lines * (2 + pkts_per_line);   // FS + FE + N*(LS + LE + 长包)
        seq.start(env.tx_agent.sqr);
        wait_checker_done(total);
        #100ns;
        phase.drop_objection(this);
    endtask
endclass
