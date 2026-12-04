// ----------------------------------------------------------------------------
// mipi_csi_pkt_seq.sv
// 用途：线级自环用包序列。生成短包(FS/FE/LS/LE) + 长包(RAW8) 的确定性混合。
// ----------------------------------------------------------------------------
class mipi_csi_pkt_seq extends uvm_sequence#(mipi_csi_item);
    int unsigned num_long = 8;
    int unsigned num_short = 4;
    int unsigned payload_len = 16;

    `uvm_object_utils(mipi_csi_pkt_seq)

    function new(string name = "mipi_csi_pkt_seq");
        super.new(name);
    endfunction

    task body();
        mipi_csi_item item;
        int tid = 0;
        int i;
        int j;
        int unsigned plen;

        // 短包合法配对：每 4 个一组 FS/FE/LS/LE；FS/FE 同 wc、LS/LE 同 wc，
        // 值从 1 起非零（按 i/4 递增）
        for (i = 0; i < num_short; i++) begin
            item = mipi_csi_item::type_id::create($sformatf("short_%0d", i));
            item.transaction_id = tid++;
            item.pkt_kind = MIPI_CSI_SHORT_PKT;
            item.vc = i & 4'h3;
            case (i % 4)
                0: item.dt = DT_FRAME_START;
                1: item.dt = DT_FRAME_END;
                2: item.dt = DT_LINE_START;
                3: item.dt = DT_LINE_END;
            endcase
            item.wc = 16'((i / 4) + 1);
            item.payload = new[0];
            start_item(item);
            finish_item(item);
        end

        // 长包长度按包号变化：偶数包=16、奇数包=15，使 4+len+2 出现奇数总长，
        // 2-lane 出现 11/10、4-lane 出现 6/5 等尾字节不齐场景（帧测试 payload_len=12 不变）
        for (i = 0; i < num_long; i++) begin
            plen = (i % 2 == 0) ? payload_len : payload_len - 1;
            item = mipi_csi_item::type_id::create($sformatf("long_%0d", i));
            item.transaction_id = tid++;
            item.pkt_kind = MIPI_CSI_LONG_PKT;
            item.vc = i & 4'h3;
            item.dt = DT_RAW8;
            item.payload = new[plen];
            for (j = 0; j < plen; j++) item.payload[j] = (i * 32 + j * 7 + j) & 8'hff;
            item.wc = plen;
            start_item(item);
            finish_item(item);
        end
    endtask
endclass
