// ----------------------------------------------------------------------------
// mipi_csi_frame_seq.sv
// 用途：完整 CSI-2 帧序列：FS -> (LS -> 长包 xN -> LE) xM -> FE。
// ----------------------------------------------------------------------------
class mipi_csi_frame_seq extends uvm_sequence#(mipi_csi_item);
    int unsigned num_lines = 2;
    int unsigned pkts_per_line = 2;
    int unsigned payload_len = 12;
    int unsigned frame_num = 1;

    `uvm_object_utils(mipi_csi_frame_seq)

    function new(string name = "mipi_csi_frame_seq");
        super.new(name);
    endfunction

    function mipi_csi_item mk(string name);
        return mipi_csi_item::type_id::create(name);
    endfunction

    task body();
        mipi_csi_item item;
        int tid = 0;
        int ln;
        int p;
        int j;

        // Frame Start
        item = mk($sformatf("fs_%0d", frame_num));
        item.transaction_id = tid++;
        item.pkt_kind = MIPI_CSI_SHORT_PKT;
        item.dt = DT_FRAME_START;
        item.vc = 0;
        item.wc = frame_num;
        item.payload = new[0];
        start_item(item); finish_item(item);

        for (ln = 0; ln < num_lines; ln++) begin
            // Line Start
            item = mk($sformatf("ls_%0d", ln));
            item.transaction_id = tid++;
            item.pkt_kind = MIPI_CSI_SHORT_PKT;
            item.dt = DT_LINE_START;
            item.vc = 0;
            item.wc = ln + 1;   // 行号非零；LS/LE 同值
            item.payload = new[0];
            start_item(item); finish_item(item);

            for (p = 0; p < pkts_per_line; p++) begin
                item = mk($sformatf("l%0d_p%0d", ln, p));
                item.transaction_id = tid++;
                item.pkt_kind = MIPI_CSI_LONG_PKT;
                item.dt = DT_RAW8;
                item.vc = 0;
                item.payload = new[payload_len];
                for (j = 0; j < payload_len; j++) item.payload[j] = (ln * 64 + p * 16 + j) & 8'hff;
                item.wc = payload_len;
                start_item(item); finish_item(item);
            end

            // Line End
            item = mk($sformatf("le_%0d", ln));
            item.transaction_id = tid++;
            item.pkt_kind = MIPI_CSI_SHORT_PKT;
            item.dt = DT_LINE_END;
            item.vc = 0;
            item.wc = ln + 1;   // 行号非零；LS/LE 同值
            item.payload = new[0];
            start_item(item); finish_item(item);
        end

        // Frame End
        item = mk($sformatf("fe_%0d", frame_num));
        item.transaction_id = tid++;
        item.pkt_kind = MIPI_CSI_SHORT_PKT;
        item.dt = DT_FRAME_END;
        item.vc = 0;
        item.wc = frame_num;
        item.payload = new[0];
        start_item(item); finish_item(item);
    endtask
endclass
