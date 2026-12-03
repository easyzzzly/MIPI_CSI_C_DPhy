class mipi_csi_item extends uvm_sequence_item;
    rand int unsigned transaction_id;
    rand mipi_csi_phy_e phy_type;
    rand mipi_csi_access_e access_mode;
    rand bit [7:0] payload[];

    `uvm_object_utils(mipi_csi_item)

    constraint payload_size_c {
        payload.size() inside {[1:256]};
    }

    function new(string name = "mipi_csi_item");
        super.new(name);
    endfunction

    function void do_copy(uvm_object rhs);
        mipi_csi_item rhs_item;
        super.do_copy(rhs);
        if (!$cast(rhs_item, rhs)) begin
            `uvm_fatal("MIPI_CSI_ITEM", "do_copy type mismatch")
        end
        transaction_id = rhs_item.transaction_id;
        phy_type = rhs_item.phy_type;
        access_mode = rhs_item.access_mode;
        payload = new[rhs_item.payload.size()];
        foreach (rhs_item.payload[i]) begin
            payload[i] = rhs_item.payload[i];
        end
    endfunction

    function bit do_compare(uvm_object rhs, uvm_comparer comparer);
        mipi_csi_item rhs_item;
        if (!$cast(rhs_item, rhs)) begin
            return 0;
        end
        return super.do_compare(rhs, comparer)
            && transaction_id == rhs_item.transaction_id
            && phy_type == rhs_item.phy_type
            && access_mode == rhs_item.access_mode
            && payload == rhs_item.payload;
    endfunction

    function string convert2string();
        return $sformatf("id=%0d phy=%s access=%s payload=%p",
            transaction_id, phy_type.name(), access_mode.name(), payload);
    endfunction
endclass
