class mipi_csi_arch_seq extends uvm_sequence#(mipi_csi_item);
    int unsigned base_id = 100;
    int unsigned item_count = 4;

    `uvm_object_utils(mipi_csi_arch_seq)

    function new(string name = "mipi_csi_arch_seq");
        super.new(name);
    endfunction

    task body();
        for (int unsigned i = 0; i < item_count; i++) begin
            req = mipi_csi_item::type_id::create($sformatf("arch_item_%0d", i));
            req.transaction_id = base_id + i;
            req.phy_type = MIPI_CSI_DPHY;
            req.access_mode = MIPI_CSI_LANE;
            req.payload = new[4];
            for (int unsigned j = 0; j < req.payload.size(); j++) begin
                req.payload[j] = (base_id + i + j) & 8'hff;
            end
            // 显式字段（不靠默认值巧合），与 payload.size()==4 一致
            req.vc = 4'd0;
            req.dt = DT_RAW8;
            req.pkt_kind = MIPI_CSI_LONG_PKT;
            req.wc = 16'd4;
            start_item(req);
            finish_item(req);
        end
    endtask
endclass
