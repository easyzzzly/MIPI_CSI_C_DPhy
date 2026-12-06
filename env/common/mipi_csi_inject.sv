// ----------------------------------------------------------------------------
// mipi_csi_inject.sv
// 用途：包级错误注入（D-PHY / PPI 通用）。在 packetizer.build 之后、发送之前
//       对字节流做位/字段篡改。只改 bytes、不碰 item 原字段——RM 侧仍独立计算
//       ecc/crc（期望不受影响），checker 端能抓到 mismatch。
// 依据：m5_phase1_inject_contract §2；注入位映射 CSI-2 v4.0.1 §9.5（26-bit 包头）。
// 限制：ecc_bit_pos1==0 是"无第二处注入"的哨兵值，因此两处注入时第二处不能选 bit0。
// ----------------------------------------------------------------------------
// 包头 26-bit 数据位映射（ECC 覆盖范围）：
//   pos 0..7   = bytes[0] DI 位 0..7
//   pos 8..15  = bytes[1] WC 低字节位 0..7
//   pos 16..23 = bytes[2] WC 高字节位 0..7
//   pos 24..25 = bytes[3][6 + (pos-24)] VCX[0]/VCX[1]（注意是 VCX 字段而非 ECC 字段）
function automatic void flip_header_bit(ref logic [7:0] bytes[], input int unsigned pos);
    if (pos <= 23) begin
        bytes[pos/8][pos%8] ^= 1'b1;
    end else if (pos <= 25) begin
        // VCX：bytes[3][7:6]；若按 pos%8 会翻到 ECC 字段（status=2 校验位错），特判纠正
        bytes[3][6 + (pos-24)] ^= 1'b1;
    end
endfunction

function automatic void mipi_csi_inject_packet(input mipi_csi_err_inject_cfg cfg,
                                                ref logic [7:0] bytes[]);
    logic [15:0] wc;
    int unsigned crc_off;

    // ---- CRC：翻转 payload 某位（CRC 字段不动 -> RX crc_ok=0 -> ERR_CRC_DATA）----
    //      越界保护：读包头 WC，要求 crc_byte_idx < WC（长包 payload 内），
    //      非法配置显式 uvm_error（不静默跳过）；crc_off 再确认 < bytes.size() 才翻转。
    if (cfg.crc_en && bytes.size() >= 4) begin
        wc = {bytes[2], bytes[1]};
        if (cfg.crc_byte_idx >= wc) begin
            `uvm_error("MIPI_CSI_INJECT", $sformatf(
                "crc_en: crc_byte_idx=%0d out of payload range (wc=%0d, bytes=%0d)",
                cfg.crc_byte_idx, wc, bytes.size()))
        end else begin
            crc_off = 4 + cfg.crc_byte_idx;
            if (crc_off < bytes.size()) begin
                bytes[crc_off][cfg.crc_bit_idx % 8] ^= 1'b1;
            end
        end
    end

    // ---- ECC：翻转 26-bit 包头中的数据位（pos 0..25，见上方位映射）----
    //      单处翻转 -> RX 单比特可纠（status=1）；两处翻转 -> status=3 不可纠
    //      （ecc_bit_pos1 == 0 表示第二处未使用；pos 24/25 走 VCX 特判）
    if (cfg.ecc_en) begin
        if (cfg.ecc_bit_pos0 <= 5'd25) begin
            flip_header_bit(bytes, cfg.ecc_bit_pos0);
        end
        if (cfg.ecc_bit_pos1 != 5'd0 && cfg.ecc_bit_pos1 <= 5'd25) begin
            flip_header_bit(bytes, cfg.ecc_bit_pos1);
        end
    end

    // ---- WC：包头 WC 字段加 wc_delta -> RX 长度/校验失配 ----
    if (cfg.wc_en && bytes.size() >= 4) begin
        wc = {bytes[2], bytes[1]};
        wc = wc + 16'(cfg.wc_delta);
        bytes[1] = wc[7:0];
        bytes[2] = wc[15:8];
    end
endfunction
