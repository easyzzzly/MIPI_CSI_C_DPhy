// ----------------------------------------------------------------------------
// mipi_csi_packetizer.sv
// 用途：CSI-2 打包器（TX 侧）。把 mipi_csi_item 组装成 D-PHY 字节流。
// 规范：CSI-2 v4.0.1 包头（§9.5 ECC / §9.6 CRC），字节序 LSB-first 见 02 文档。
// 依赖：mipi_csi_algo.svh（ecc_gen / crc16）与 mipi_csi_item（同 pkg）。
// ----------------------------------------------------------------------------
class mipi_csi_packetizer;
    function new();
    endfunction

    // 生成一条包的完整字节流。长包：头4 + payload + CRC2；短包：头4。
    function automatic void build(mipi_csi_item item, ref logic [7:0] bytes[]);
        logic [7:0]  di;
        logic [1:0]  vcx;
        logic [5:0]  ecc;
        logic [15:0] crc;
        int unsigned i;

        di  = {item.vc[1:0], item.dt};
        vcx = item.vc[3:2];
        ecc = mipi_csi_ecc_gen(di, item.wc, vcx);
        item.ecc = ecc;
        item.header = {vcx, ecc, item.wc[15:8], item.wc[7:0], di};

        if (item.pkt_kind == MIPI_CSI_LONG_PKT) begin
            crc = mipi_csi_crc16(item.payload);
            item.crc = crc;
            bytes = new[4 + item.wc + 2];
            bytes[0] = di;
            bytes[1] = item.wc[7:0];
            bytes[2] = item.wc[15:8];
            bytes[3] = {vcx, ecc};
            for (i = 0; i < item.wc; i++) bytes[4+i] = item.payload[i];
            bytes[4+item.wc] = crc[7:0];
            bytes[5+item.wc] = crc[15:8];
        end else begin
            item.crc = 16'h0;
            bytes = new[4];
            bytes[0] = di;
            bytes[1] = item.wc[7:0];
            bytes[2] = item.wc[15:8];
            bytes[3] = {vcx, ecc};
        end
    endfunction
endclass
