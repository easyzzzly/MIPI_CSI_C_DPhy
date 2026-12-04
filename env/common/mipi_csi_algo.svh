// ============================================================================
// 文件名   : env/common/mipi_csi_algo.svh
// 用途     : MIPI CSI-2 / C-PHY VIP 的纯算法函数库，供 scoreboard / driver /
//            monitor / reference model 共用：
//              1. CRC16          (CSI-2 v4.0.1  §9.6)
//              2. 包头 ECC       (CSI-2 v4.0.1  §9.5, 26-bit (32,26) Hamming-modified)
//              3. C-PHY 16↔7bit 映射与符号编解码 (C-PHY v2.1 §6.1.3, Figure 19 / Table 7)
//              4. Lane / word 分发辅助
// 规范出处 : MIPI Alliance Specification for Camera Serial Interface 2 (CSI-2)
//            v4.0.1 §9.5 / §9.6；
//            MIPI C-PHY v2.1 §6.1.3 (16bit ↔ 7 symbol 映射)。
// 黄金模型 : 本文件算法与 Python 黄金模型 tools/golden/mipi_ref 中的
//            crc16.py / ecc.py / cphy_map.py / lane_dist.py 逐比特对应
//            (函数名一致：crc16 ↔ mipi_csi_crc16、ecc_gen/ecc_check ↔
//            mipi_csi_ecc_gen/check、map_word/demap_word ↔ mipi_csi_cphy_map/
//            demap_word 等)。任何本文件改动必须同步修改黄金模型并通过
//            一致性比对脚本回归。
// 说明     : 本文件被 env/common/mipi_csi_common_pkg.sv 在 package 内部
//            `include，故不含 package/module/interface 声明，不 include 其它
//            文件，不依赖 UVM；所有函数均为 automatic。
// ============================================================================
// ---------------------------------------------------------------------------
// 1) CRC16 (CSI-2 v4.0.1 §9.6)
//    多项式 x^16+x^12+x^5+x^0 (反向表示 16'h8408)，初值 0xFFFF，
//    无 final XOR，LSB first。
// ---------------------------------------------------------------------------
function automatic logic [15:0] mipi_csi_crc16_byte(input logic [15:0] crc_in, input logic [7:0] data);
    logic [15:0] crc;
    logic [7:0] d;
    crc = crc_in;
    d = data;
    for (int i = 0; i < 8; i++) begin
        if (crc[0] ^ d[0]) crc = (crc >> 1) ^ 16'h8408;
        else               crc = (crc >> 1);
        d = d >> 1;
    end
    return crc;
endfunction

function automatic logic [15:0] mipi_csi_crc16(input logic [7:0] data[]);
    logic [15:0] crc = 16'hFFFF;
    foreach (data[i]) crc = mipi_csi_crc16_byte(crc, data[i]);
    return crc;
endfunction

// ---------------------------------------------------------------------------
// 2) 包头 ECC (CSI-2 v4.0.1 §9.5, 26-bit (32,26) Hamming-modified)
//    位映射: D[7:0]=DI[7:0]; D[15:8]=WC[7:0](低字节); D[23:16]=WC[15:8];
//            D[25:24]=VCX[1:0]
// ---------------------------------------------------------------------------
typedef struct packed {
    logic       valid;
    logic [1:0] status;    // 0=ok 1=corrected 2=parity-bit error 3=uncorrectable
    logic [7:0] di;
    logic [15:0] wc;
    logic [1:0] vcx;
    logic [5:0] syndrome;
    logic [5:0] bitpos;    // corrected bit position, 6'h3F if none
} mipi_csi_ecc_result_t;

// 每个位位置的 8-bit syndrome (Table 12, 下标即 D 位号)
function automatic logic [7:0] mipi_csi_ecc_syndrome_of_bit(input int pos);
    case (pos)
        0:  return 8'h07;   1:  return 8'h0B;   2:  return 8'h0D;   3:  return 8'h0E;
        4:  return 8'h13;   5:  return 8'h15;   6:  return 8'h16;   7:  return 8'h19;
        8:  return 8'h1A;   9:  return 8'h1C;   10: return 8'h23;   11: return 8'h25;
        12: return 8'h26;   13: return 8'h29;   14: return 8'h2A;   15: return 8'h2C;
        16: return 8'h31;   17: return 8'h32;   18: return 8'h34;   19: return 8'h38;
        20: return 8'h1F;   21: return 8'h2F;   22: return 8'h37;   23: return 8'h3B;
        24: return 8'h3D;   25: return 8'h3E;   26: return 8'h46;   27: return 8'h49;
        28: return 8'h4A;   29: return 8'h4C;   30: return 8'h51;   31: return 8'h52;
        32: return 8'h54;   33: return 8'h58;   34: return 8'h61;   35: return 8'h62;
        36: return 8'h64;   37: return 8'h68;   38: return 8'h70;   39: return 8'h83;
        40: return 8'h85;   41: return 8'h86;   42: return 8'h89;   43: return 8'h8A;
        44: return 8'h43;   45: return 8'h45;   46: return 8'h4F;   47: return 8'h57;
        48: return 8'h8C;   49: return 8'h91;   50: return 8'h92;   51: return 8'h94;
        52: return 8'h98;   53: return 8'hA1;   54: return 8'hA2;   55: return 8'hA4;
        56: return 8'hA8;   57: return 8'hB0;   58: return 8'hC1;   59: return 8'hC2;
        60: return 8'hC4;   61: return 8'hC8;   62: return 8'hD0;   63: return 8'hE0;
        default: return 8'h00;
    endcase
endfunction

// 取 26-bit 包头中第 pos 位的值 (D 位号, 见上方位映射)
function automatic logic mipi_csi_ecc_header_bit(input logic [7:0] di, input logic [15:0] wc, input logic [1:0] vcx, input int pos);
    if (pos >= 0 && pos <= 7) begin
        return di[pos];
    end else if (pos >= 8 && pos <= 23) begin
        return wc[pos - 8];
    end else if (pos == 24 || pos == 25) begin
        return vcx[pos - 24];
    end else begin
        return 1'b0;
    end
endfunction

// 对 D[25:0] 中为 1 的位按位异或其 syndrome, 取低 6 bit 作为 ECC
function automatic logic [5:0] mipi_csi_ecc_gen(input logic [7:0] di, input logic [15:0] wc, input logic [1:0] vcx);
    logic [7:0] acc;
    acc = 8'h00;
    for (int pos = 0; pos <= 25; pos++) begin
        if (mipi_csi_ecc_header_bit(di, wc, vcx, pos)) begin
            acc = acc ^ mipi_csi_ecc_syndrome_of_bit(pos);
        end
    end
    return acc[5:0];
endfunction

// ECC 校验与 1-bit 纠错
function automatic mipi_csi_ecc_result_t mipi_csi_ecc_check(input logic [7:0] di, input logic [15:0] wc, input logic [1:0] vcx, input logic [5:0] recv_ecc);
    mipi_csi_ecc_result_t res;
    logic [5:0] syndrome;
    logic [7:0] di_c;
    logic [15:0] wc_c;
    logic [1:0] vcx_c;
    int corr_pos;

    di_c  = di;
    wc_c  = wc;
    vcx_c = vcx;
    syndrome = recv_ecc ^ mipi_csi_ecc_gen(di, wc, vcx);

    res.valid    = 1'b1;
    res.di       = di;
    res.wc       = wc;
    res.vcx      = vcx;
    res.syndrome = syndrome;
    res.bitpos   = 6'h3F;

    if (syndrome == 6'h00) begin
        res.status = 2'd0;    // ok
    end else begin
        corr_pos = -1;
        for (int pos = 0; pos <= 25; pos++) begin
            if (corr_pos < 0 && (mipi_csi_ecc_syndrome_of_bit(pos) == {2'b00, syndrome})) begin
                corr_pos = pos;
            end
        end
        if (corr_pos >= 0) begin
            // 单比特数据错: 翻转该位并重组 26-bit 包头字段
            res.status = 2'd1;
            res.bitpos = 6'(corr_pos);
            if (corr_pos <= 7) begin
                di_c[corr_pos] = ~di_c[corr_pos];
            end else if (corr_pos <= 23) begin
                wc_c[corr_pos - 8] = ~wc_c[corr_pos - 8];
            end else begin
                vcx_c[corr_pos - 24] = ~vcx_c[corr_pos - 24];
            end
            res.di  = di_c;
            res.wc  = wc_c;
            res.vcx = vcx_c;
        end else if ($countones(syndrome) == 1) begin
            res.status = 2'd2;    // ECC 奇偶位本身错
        end else begin
            res.status = 2'd3;    // 不可纠正
        end
    end
    return res;
endfunction

// 组装 32-bit D-PHY 长包头: bit[7:0]=DI, bit[15:8]=WC[7:0], bit[23:16]=WC[15:8],
// bit[29:24]=ECC[5:0], bit[31:30]=VCX[1:0] (即 {di, wc[7:0], wc[15:8], vcx, ecc})
function automatic logic [31:0] mipi_csi_build_pheader_dphy(input logic [3:0] vc, input logic [5:0] dt, input logic [15:0] wc);
    logic [7:0] di;
    logic [1:0] vcx;
    logic [5:0] ecc;
    di  = {vc[1:0], dt};
    vcx = vc[3:2];
    ecc = mipi_csi_ecc_gen(di, wc, vcx);
    return {vcx, ecc, wc[15:8], wc[7:0], di};
endfunction

// ---------------------------------------------------------------------------
// 3) C-PHY 16↔7bit 映射与符号编解码 (C-PHY v2.1 §6.1.3, Figure 19 / Table 7)
// ----------------------------------------------------------------------------
// C-PHY burst 结构常量（TX 发送序列与 RX 判据共用，集中一处消除两份硬编码）。
// 注意：Flip 符号在线上是 1xx（bits[1:0] 无意义），TX 侧用 *_FLIP_SYM 的值发送，
//       RX 侧判据一律用 sym[2]（flip 位）。
localparam int         CPHY_PREAMBLE_SYM_N = 14;   // Preamble 总 UI：t3-PREBEGIN 7 + t3-PREEND 7（规范最小 14 UI）
localparam logic [2:0] CPHY_PREAMBLE_SYM   = 3'd3; // Preamble symbol（rotation）
localparam logic [2:0] CPHY_SYNC_SYM       = 3'd3; // Sync 首尾 rotation symbol
localparam int         CPHY_SYNC_FLIP_N    = 5;    // Sync 中间 Flip 个数
localparam logic [2:0] CPHY_SYNC_FLIP_SYM  = 3'd4; // TX 侧 Sync/Post 发送的 Flip symbol 值
localparam int         CPHY_SYNC_WIN       = 6;    // RX Sync 滑窗深：5 个 flip + 尾随 sym==3（docs/04 §5.6.3）
localparam int         CPHY_POST_SYM_N     = 7;    // Post symbol 个数
localparam logic [2:0] CPHY_POST_SYM       = 3'd4; // Post symbol（线上 Flip 1xx）

// region = w[15:10] -> flip 掩码 (bit k=1 表示 symbol k 为 Flip 符号)
function automatic logic [6:0] mipi_csi_cphy_flip_by_region(input logic [5:0] region);
    case (region) inside
        [6'h00:6'h0F]: return 7'h00;
        [6'h10:6'h13]: return 7'h01;
        [6'h14:6'h17]: return 7'h02;
        [6'h18:6'h1B]: return 7'h04;
        [6'h1C:6'h1F]: return 7'h08;
        [6'h20:6'h23]: return 7'h10;
        [6'h24:6'h27]: return 7'h20;
        [6'h28:6'h2B]: return 7'h40;
        6'h2C: return 7'h03;
        6'h2D: return 7'h05;
        6'h2E: return 7'h09;
        6'h2F: return 7'h11;
        6'h30: return 7'h21;
        6'h31: return 7'h41;
        6'h32: return 7'h06;
        6'h33: return 7'h0A;
        6'h34: return 7'h12;
        6'h35: return 7'h22;
        6'h36: return 7'h42;
        6'h37: return 7'h0C;
        6'h38: return 7'h14;
        6'h39: return 7'h24;
        6'h3A: return 7'h44;
        6'h3B: return 7'h18;
        6'h3C: return 7'h28;
        6'h3D: return 7'h48;
        6'h3E: return 7'h30;
        6'h3F: return 7'h50;
        default: return 7'h00;
    endcase
endfunction

function automatic int mipi_csi_cphy_popcount7(input logic [6:0] v);
    int n;
    n = 0;
    for (int i = 0; i < 7; i++) begin
        if (v[i]) n++;
    end
    return n;
endfunction

// 16-bit word -> 7 个 symbol; symbol k 位于返回值 bits [3*k +: 3] (s0 最低 3 bit)
// symbol 编码: bit[2]=Flip 标志; bit[1]=Rotation 数据位; bit[0]=Polarity 数据位
function automatic logic [20:0] mipi_csi_cphy_map_word(input logic [15:0] word);
    logic [5:0] region;
    logic [6:0] flip;
    int nflip;
    int ndata;
    logic [15:0] mask;
    logic [13:0] data;
    logic [20:0] symbols;
    logic [2:0] s;
    int bit_idx;

    region = word[15:10];
    flip = mipi_csi_cphy_flip_by_region(region);
    nflip = mipi_csi_cphy_popcount7(flip);
    if (nflip == 2) begin
        ndata = 10;
        mask = 16'h03FF;
    end else if (nflip == 1) begin
        ndata = 12;
        mask = 16'h0FFF;
    end else begin
        ndata = 14;
        mask = 16'h3FFF;
    end
    data = word & mask;

    bit_idx = ndata - 1;
    symbols = 21'h0;
    for (int k = 6; k >= 0; k--) begin
        s = 3'b000;
        if (flip[k]) begin
            s = 3'b100;
        end else begin
            s[1] = data[bit_idx];   // Rotation
            bit_idx--;
            s[0] = data[bit_idx];   // Polarity
            bit_idx--;
        end
        symbols[3*k +: 3] = s;
    end
    return symbols;
endfunction

// 7 个 symbol -> 16-bit word (map_word 的逆过程)
// legal: Flip 符号必须恰为 3'b100 (bit[2]=1 时 bit[1]/bit[0] 必须为 0);
//        popcount(flip) > 2 非法; 否则合法。
function automatic logic [15:0] mipi_csi_cphy_demap_word(input logic [20:0] symbols, output logic legal);
    logic [6:0] flip;
    logic [2:0] s;
    logic [13:0] data;
    int nflip;
    int ndata;
    int bit_idx;
    logic [5:0] first_region;
    logic [5:0] rr;
    logic [15:0] out;
    logic       region_found;

    legal = 1'b1;
    flip = 7'h00;
    // 说明：Flip 符号在 wire 上是 1xx（C-PHY Table 6），Rotation/Polarity 位无意义；
    // 因此这里只取 bit[2] 作为 flip 标志，不能因 bit[1:0] 非零判非法。
    for (int k = 0; k < 7; k++) begin
        s = symbols[3*k +: 3];
        flip[k] = s[2];
    end
    nflip = mipi_csi_cphy_popcount7(flip);
    if (nflip > 2) begin
        legal = 1'b0;
    end

    if (!legal) begin
        return 16'h0000;
    end

    if (nflip == 2) begin
        ndata = 10;
    end else if (nflip == 1) begin
        ndata = 12;
    end else begin
        ndata = 14;
    end

    data = 14'h0;
    bit_idx = ndata - 1;
    for (int k = 6; k >= 0; k--) begin
        s = symbols[3*k +: 3];
        if (!flip[k]) begin
            data[bit_idx] = s[1];
            bit_idx--;
            data[bit_idx] = s[0];
            bit_idx--;
        end
    end

    // region 取该 flip 掩码对应的第一个 (最小) region
    first_region = 6'h00;
    region_found = 1'b0;
    for (int r = 0; r < 64; r++) begin
        rr = r[5:0];
        if (mipi_csi_cphy_flip_by_region(rr) == flip) begin
            first_region = rr;
            region_found = 1'b1;
            break;
        end
    end
    if (!region_found) begin
        // 例如 flip=7'h60（symbol 5/6 同时 Flip）不是合法映射区域
        legal = 1'b0;
        return 16'h0000;
    end

    out = (16'(first_region) >> (ndata - 10)) << ndata;
    out = out | 16'(data);
    return out;
endfunction

// 符号 -> 新 wire state。
// wire state 编码: +x=0, -x=1, +y=2, -y=3, +z=4, -z=5
// phase 编码: 0=x, 1=z, 2=y (CCW 顺序 +1: x→z→y→x; CW 为 +2)
// sym: bit[2]=Flip, bit[1]=rot (0=CCW/+1, 1=CW/+2), bit[0]=pol (极性翻转)
function automatic logic [2:0] mipi_csi_cphy_encode_symbol(input logic [2:0] sym, input logic [2:0] prev_ws);
    logic [1:0] prev_phase;
    logic [1:0] cur_phase;
    logic cur_pol;
    logic [2:0] base;

    // prev wire state -> phase: state[2:1] 0=x, 1=y, 2=z -> phase x=0, z=1, y=2
    case (prev_ws[2:1])
        2'd0:    prev_phase = 2'd0;    // x
        2'd1:    prev_phase = 2'd2;    // y
        default: prev_phase = 2'd1;    // z
    endcase

    if (sym[2]) begin
        // Flip: phase 不变, 极性取反
        cur_phase = prev_phase;
        cur_pol = ~prev_ws[0];
    end else begin
        // Rotation: rot=0 CCW (+1), rot=1 CW (+2); pol 位决定极性是否取反
        cur_phase = 2'((prev_phase + (sym[1] ? 2 : 1)) % 3);
        cur_pol = prev_ws[0] ^ sym[0];
    end

    // phase+polarity -> wire state 编码
    case (cur_phase)
        2'd0:    base = 3'd0;    // +x / -x
        2'd1:    base = 3'd4;    // +z / -z
        default: base = 3'd2;    // +y / -y
    endcase
    return base | {2'b00, cur_pol};
endfunction

// wire state 跳变 -> 符号。
// 同 state 返回 3'b100 (非法跳变由上层报错);
// flip=(prev phase==cur phase); pol=极性变化;
// 非 flip 时 rot = (prev phase 的 CCW 下一 phase == cur phase) ? 0 : 1
function automatic logic [2:0] mipi_csi_cphy_decode_symbol(input logic [2:0] prev_ws, input logic [2:0] cur_ws);
    logic [1:0] prev_phase;
    logic [1:0] cur_phase;
    logic pol;

    if (prev_ws == cur_ws) begin
        return 3'b100;
    end

    case (prev_ws[2:1])
        2'd0:    prev_phase = 2'd0;    // x
        2'd1:    prev_phase = 2'd2;    // y
        default: prev_phase = 2'd1;    // z
    endcase
    case (cur_ws[2:1])
        2'd0:    cur_phase = 2'd0;     // x
        2'd1:    cur_phase = 2'd2;     // y
        default: cur_phase = 2'd1;     // z
    endcase

    pol = cur_ws[0] ^ prev_ws[0];
    if (prev_phase == cur_phase) begin
        return {1'b1, 1'b0, pol};
    end else begin
        return {1'b0, (((prev_phase + 1) % 3) == cur_phase) ? 1'b0 : 1'b1, pol};
    end
endfunction

// wire state -> 三线电平 {A[1:0],B[1:0],C[1:0]}, 电平编码 0=low 1=mid 2=high
// +x: A=H,B=L,C=M;  -x: A=L,B=H,C=M;  +y: A=M,B=H,C=L;
// -y: A=M,B=L,C=H;  +z: A=L,B=M,C=H;  -z: A=H,B=M,C=L
function automatic logic [5:0] mipi_csi_cphy_state_lines(input logic [2:0] ws);
    case (ws)
        3'd0:    return 6'b10_00_01;    // +x
        3'd1:    return 6'b00_10_01;    // -x
        3'd2:    return 6'b01_10_00;    // +y
        3'd3:    return 6'b01_00_10;    // -y
        3'd4:    return 6'b00_01_10;    // +z
        3'd5:    return 6'b10_01_00;    // -z
        default: return 6'b10_00_01;
    endcase
endfunction

// 三线电平 -> wire state; 与上表逐项比较, 未命中则 legal=0 且返回 0
function automatic logic [2:0] mipi_csi_cphy_lines_to_state(input logic [5:0] levels, output logic legal);
    case (levels)
        6'b10_00_01: begin legal = 1'b1; return 3'd0; end    // +x
        6'b00_10_01: begin legal = 1'b1; return 3'd1; end    // -x
        6'b01_10_00: begin legal = 1'b1; return 3'd2; end    // +y
        6'b01_00_10: begin legal = 1'b1; return 3'd3; end    // -y
        6'b00_01_10: begin legal = 1'b1; return 3'd4; end    // +z
        6'b10_01_00: begin legal = 1'b1; return 3'd5; end    // -z
        default: begin legal = 1'b0; return 3'd0; end
    endcase
endfunction

// ---------------------------------------------------------------------------
// 4) Lane / word 分发辅助
// ---------------------------------------------------------------------------
// 字节 idx 在 D-PHY lanes 条 lane 上的分发: 返回所在 lane 编号
function automatic int mipi_csi_dphy_lane_of_byte(input int idx, input int lanes);
    return idx % lanes;
endfunction

// C-PHY: 两个字节拼成 16-bit word
function automatic logic [15:0] mipi_csi_cphy_make_word(input logic [7:0] lsb, input logic [7:0] msb);
    return {msb, lsb};
endfunction

// C-PHY filler 字节数 (与黄金模型 lane_dist.py 的公式一致):
// (wc % 2) + ((lanes - (((wc + 2 + (wc % 2)) / 2) % lanes)) % lanes) * 2
function automatic int mipi_csi_cphy_filler(input int wc, input int lanes);
    return (wc % 2) + ((lanes - (((wc + 2 + (wc % 2)) / 2) % lanes)) % lanes) * 2;
endfunction

// ---------------------------------------------------------------------------
// 5) 数据类型辅助：短包判定 (CSI-2 v4.0.1 Table 10)
// ---------------------------------------------------------------------------
function automatic bit mipi_csi_dt_is_short(input logic [5:0] dt);
    // short = 0x00~0x04、0x08~0x0F；0x05~0x07 (Reserved) 按 long。
    // 0x00~0x03: FS/FE/LS/LE；0x04: End of Transmission；0x08~0x0B: Generic Short 1~4；
    // 0x0C~0x0F: Generic Short 5~8。
    if (dt <= 6'h04) return 1'b1;
    if (dt >= 6'h08 && dt <= 6'h0F) return 1'b1;
    return 1'b0;
endfunction
