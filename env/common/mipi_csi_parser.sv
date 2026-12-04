// ----------------------------------------------------------------------------
// mipi_csi_parser.sv
// 用途：CSI-2 解析器（RX 侧）。把一条包的 D-PHY 字节流还原成 mipi_csi_item，
//       并回填 ECC 校验结果（ecc_result）与 CRC 校验结果（crc_ok/crc_calc）。
// 规范：CSI-2 v4.0.1 包头（§9.5 ECC / §9.6 CRC）。
// ----------------------------------------------------------------------------
class mipi_csi_parser;
    function new();
    endfunction

    function automatic void parse(input logic [7:0] bytes[], output mipi_csi_item item);
        logic [7:0]  di;
        logic [15:0] wc;
        logic [1:0]  vcx;
        logic [5:0]  ecc;
        int unsigned i;
        int unsigned expected_len;

        item = mipi_csi_item::type_id::create("rx_item");
        // 显式声明线级 D-PHY lane 模式（不靠枚举默认值巧合通过）
        item.phy_type = MIPI_CSI_DPHY;
        item.access_mode = MIPI_CSI_LANE;
        item.t_start_ps = 0;
        item.t_end_ps = 0;

        if (bytes.size() < 4) begin
            item.dt = 6'h3F;
            item.pkt_kind = MIPI_CSI_SHORT_PKT;
            item.crc_ok = 1'b0;
            return;
        end

        di   = bytes[0];
        wc   = {bytes[2], bytes[1]};
        vcx  = bytes[3][7:6];
        ecc  = bytes[3][5:0];

        item.vc     = {vcx, di[7:6]};
        item.dt     = di[5:0];
        item.wc     = wc;
        item.ecc    = ecc;
        item.header = {bytes[3], bytes[2], bytes[1], bytes[0]};
        item.ecc_result = mipi_csi_ecc_check(di, wc, vcx, ecc);

        if (mipi_csi_dt_is_short(item.dt)) begin
            item.pkt_kind = MIPI_CSI_SHORT_PKT;
            item.payload = new[0];
            item.crc = 16'h0;
            item.crc_calc = 16'h0;
            item.crc_ok = 1'b1;   // 短包无 CRC
        end else begin
            item.pkt_kind = MIPI_CSI_LONG_PKT;
            expected_len = 4 + wc + 2;
            if (bytes.size() < expected_len) begin
                item.crc_ok = 1'b0;
                item.crc = 16'h0;
                item.crc_calc = 16'h0;
                return;
            end
            item.payload = new[wc];
            for (i = 0; i < wc; i++) item.payload[i] = bytes[4+i];
            item.crc = {bytes[5+wc], bytes[4+wc]};
            item.crc_calc = mipi_csi_crc16(item.payload);
            item.crc_ok = (item.crc == item.crc_calc);
        end
    endfunction
endclass
