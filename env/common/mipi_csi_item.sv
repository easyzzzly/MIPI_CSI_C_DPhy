class mipi_csi_item extends uvm_sequence_item;
    rand int unsigned transaction_id;
    rand mipi_csi_phy_e phy_type;
    rand mipi_csi_access_e access_mode;
    rand bit [3:0] vc;
    rand bit [5:0] dt;
    rand mipi_csi_pkt_kind_e pkt_kind;
    rand bit [15:0] wc;
    rand bit [7:0] payload[];

    // 计算/回检字段：TX 打包填充 ecc/crc/header；RX 解析填充 ecc_result/crc_ok/crc_calc
    logic [5:0]  ecc;
    logic [15:0] crc;
    logic [31:0] header;
    mipi_csi_ecc_result_t ecc_result;
    logic [15:0] crc_calc;
    bit          crc_ok;
    longint unsigned t_start_ps;
    longint unsigned t_end_ps;

    `uvm_object_utils(mipi_csi_item)

    constraint payload_size_c {
        if (pkt_kind == MIPI_CSI_LONG_PKT) {
            payload.size() inside {[1:4096]};
            wc == payload.size();
        } else {
            payload.size() == 0;
        }
    }

    function new(string name = "mipi_csi_item");
        super.new(name);
        vc = 4'd0;
        dt = DT_RAW8;
        pkt_kind = MIPI_CSI_LONG_PKT;
        wc = 16'd0;
        ecc = 6'd0;
        crc = 16'd0;
        header = 32'd0;
        ecc_result = '0;
        crc_calc = 16'd0;
        crc_ok = 1'b0;
        t_start_ps = 0;
        t_end_ps = 0;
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
        vc = rhs_item.vc;
        dt = rhs_item.dt;
        pkt_kind = rhs_item.pkt_kind;
        wc = rhs_item.wc;
        payload = new[rhs_item.payload.size()];
        foreach (rhs_item.payload[i]) payload[i] = rhs_item.payload[i];
        ecc = rhs_item.ecc;
        crc = rhs_item.crc;
        header = rhs_item.header;
        ecc_result = rhs_item.ecc_result;
        crc_calc = rhs_item.crc_calc;
        crc_ok = rhs_item.crc_ok;
        t_start_ps = rhs_item.t_start_ps;
        t_end_ps = rhs_item.t_end_ps;
    endfunction

    function bit do_compare(uvm_object rhs, uvm_comparer comparer);
        mipi_csi_item rhs_item;
        if (!$cast(rhs_item, rhs)) begin
            return 0;
        end
        return super.do_compare(rhs, comparer)
            && phy_type == rhs_item.phy_type
            && access_mode == rhs_item.access_mode
            && vc == rhs_item.vc
            && dt == rhs_item.dt
            && pkt_kind == rhs_item.pkt_kind
            && wc == rhs_item.wc
            && payload == rhs_item.payload;
    endfunction

    function string convert2string();
        return $sformatf("id=%0d vc=%0d dt=0x%02h %s wc=%0d payload=%p crc_ok=%0d phy=%s acc=%s",
            transaction_id, vc, dt, pkt_kind.name(), wc, payload, crc_ok,
            phy_type.name(), access_mode.name());
    endfunction
endclass
