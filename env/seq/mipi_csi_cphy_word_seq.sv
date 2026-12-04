// ----------------------------------------------------------------------------
// mipi_csi_cphy_word_seq.sv
// 用途：C-PHY 线级自环用确定性 16-bit word 序列（M3：word 级，不做 CSI-2 包打包）。
// 覆盖目标：word[15:10] 的 64 个 region 全遍历（distinct region 64/64），
//           对应 map_word 的 28 种 flip pattern 全覆盖（flip_by_region 共 28 个不同掩码）；
//           并强制含边界/特殊值 0x0000、0xFFFF、0x0001、0xE450。
// ----------------------------------------------------------------------------
class mipi_csi_cphy_word_seq extends uvm_object;
    int unsigned num_words = 65;   // 最少 65：64 region 扫描 + 1 边界（2-trio 时 33/32 尾字不齐）

    `uvm_object_utils(mipi_csi_cphy_word_seq)

    function new(string name = "mipi_csi_cphy_word_seq");
        super.new(name);
    endfunction

    // 生成确定性 word 列表：
    //   word[0..63] = region 扫描（i<<10 | 确定性低位），覆盖全部 64 region / 28 flip pattern；
    //   边界值叠加在与其同 region 的位置上（region 覆盖数不降）：
    //     word[0]=0x0000(region 0)、word[63]=0xFFFF(region 63)、word[57]=0xE450(region 57)；
    //   word[64] = 0x0001（第 65 个，region 0）。
    //   num_words > 65 时尾部追加 (i*16'h9E37 + 16'h1234)&16'hFFFF。
    function automatic void gen_words(ref logic [15:0] words[]);
        int unsigned n;
        int unsigned i;
        n = (num_words < 65) ? 65 : num_words;
        words = new[n];
        for (i = 0; i < n; i++) begin
            if (i < 64) begin
                // region 扫描：word = {region[5:0], 确定性低位[9:0]}
                words[i] = {i[5:0], 10'((i * 16'h9E37 + 16'h1234) & 16'h03FF)};
            end else begin
                words[i] = 16'((i * 16'h9E37 + 16'h1234) & 16'hFFFF);
            end
        end
        words[0]  = 16'h0000;   // region 0（与 sweep word[0] 同 region）
        words[63] = 16'hFFFF;   // region 63（与 sweep word[63] 同 region）
        words[57] = 16'hE450;   // region 57（与 sweep word[57] 同 region）
        words[64] = 16'h0001;   // 第 65 个 word，region 0
    endfunction
endclass
