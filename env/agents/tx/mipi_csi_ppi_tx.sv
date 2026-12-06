// ----------------------------------------------------------------------------
// mipi_csi_ppi_tx.sv
// 用途：PPI HS 发送引擎（TX 侧，VIP=PROTOCOL）。把各 lane 的 16-bit word 流按
//       TxRequestHS/TxReadyHS/Stopstate 握手打到 TxDataHS/TxWordValidHS。
// 依据：D-PHY v2.5 Table 50 / C-PHY v2.1 Table 68；docs/05 §3.2/§3.3/§5.1。
//       TxRequestHS 0->1 启动（仅 Stopstate=1 时）、1->0 结束；首字随 request 预载；
//       TxReadyHS=1 的字时钟沿为采样沿，沿后才推进下一字（每 lane 独立按自己的 ready 推进）。
// 数据语义：16-bit 字导向。D-PHY=字节装低 8 位（高 8 位 0）；C-PHY=16-bit word。
// 依赖：mipi_csi_tx_if 的 PPI HS 子集（协议驱动 PHY 输入、采样 PHY 输出）。
// ----------------------------------------------------------------------------
class mipi_csi_ppi_tx;
    virtual mipi_csi_tx_if vif;
    int unsigned lane_count;

    function new(virtual mipi_csi_tx_if vif, int unsigned lane_count);
        this.vif = vif;
        this.lane_count = lane_count;
    endfunction

    // D-PHY 辅助：字节流按 idx % lanes 分发，每字节装进 16-bit word 低 8 位（高 8 位 0）
    function automatic void bytes_to_lane_words_dphy(input logic [7:0] bytes[],
                                                     input int unsigned lanes,
                                                     ref logic [15:0] lane_words[][]);
        int unsigned i;
        int unsigned l;
        lane_words = new[lanes];
        for (l = 0; l < lanes; l++) lane_words[l] = new[0];
        for (i = 0; i < bytes.size(); i++) begin
            l = i % lanes;
            push_word(lane_words[l], {8'h00, bytes[i]});
        end
    endfunction

    // C-PHY 辅助：字节流拼 16-bit word（{b[2n+1], b[2n]}，奇数字节流补 0）
    //   -> word idx % lanes 分发。与 ppi_rx.merge_cphy_words / words_to_bytes 互逆。
    function automatic void bytes_to_lane_words_cphy(input logic [7:0] bytes[],
                                                     input int unsigned lanes,
                                                     ref logic [15:0] lane_words[][]);
        int unsigned nw;
        int unsigned w;
        int unsigned l;
        lane_words = new[lanes];
        for (l = 0; l < lanes; l++) lane_words[l] = new[0];
        nw = (bytes.size() + 1) / 2;
        for (w = 0; w < nw; w++) begin
            l = w % lanes;
            push_word(lane_words[l],
                {(2*w+1 < bytes.size()) ? bytes[2*w+1] : 8'h00, bytes[2*w]});
        end
    endfunction

    function automatic void push_word(ref logic [15:0] arr[], input logic [15:0] w);
        arr = new[arr.size()+1](arr);
        arr[arr.size()-1] = w;
    endfunction

    // 等 used lanes 的 Stopstate 全 1（未用 lane 恒 IDLE，只看低 lane_count 位）。
    // 用字时钟沿轮询重查（无漏事件、无挂起；至多晚 1 拍）。
    task automatic wait_stopstate();
        bit done;
        done = 1'b0;
        while (!done) begin
            done = 1'b1;
            for (int unsigned l = 0; l < lane_count; l++) begin
                if (vif.Stopstate[l] !== 1'b1) done = 1'b0;
            end
            if (!done) @(posedge vif.TxWordClkHS);
        end
    endtask

    // 等本 lane 的就绪采样沿：TxReadyHS=1 的 posedge（该沿 PHY 采样当前 TxDataHS）
    task automatic wait_ready_edge(int unsigned lane);
        forever begin
            @(posedge vif.TxWordClkHS);
            if (vif.TxReadyHS[lane] === 1'b1) break;
        end
    endtask

    // 发送一条包：等 Stopstate -> 首字随 TxRequestHS 预载 -> 各 lane 并行
    // "按 ready 推进"发送 -> 撤 request -> 等收尾。
    // 推进规则：TxReadyHS=0 时保持 TxDataHS/TxWordValidHS 不变；
    //           TxReadyHS=1 的采样沿过后（negedge）才换下一字（避开同沿驱动/采样竞态）。
    // Enable 为配置级驱动（tc_base 置 1），本引擎不翻转。
    task automatic send_packet(ref logic [15:0] lane_words[][]);
        int unsigned l;
        wait_stopstate();
        // M5P2a：request 对齐 negedge 拉起——首个 posedge 采到 request=0，
        // SVA 的 $rose/$past 在检测沿有前一拍历史（否则首拍 $past=x 误报）
        @(negedge vif.TxWordClkHS);
        // 首字随 request 预载
        for (l = 0; l < lane_count; l++) begin
            if (lane_words[l].size() > 0) begin
                vif.TxDataHS[l]      = lane_words[l][0];
                vif.TxWordValidHS[l] = 1'b1;
            end else begin
                vif.TxWordValidHS[l] = 1'b0;
            end
            vif.TxRequestHS[l] = 1'b1;
        end
        // 各 lane 并行、各自按自己的 TxReadyHS 推进
        for (l = 0; l < lane_count; l++) begin
            automatic int unsigned lane = l;
            fork
                send_lane(lane, lane_words[lane]);
            join_none
        end
        wait fork;
        for (l = 0; l < lane_count; l++) vif.TxRequestHS[l] = 1'b0;
        wait_stopstate();   // burst 完整收尾（回到 Stopstate）
    endtask

    // 单 lane 发送：首字已预载；从第 2 字起，每个就绪采样沿过后（negedge）换下一字；
    // 最后一字采样沿过后（negedge）撤 valid。TxReadyHS=0 期间数据保持不变。
    task automatic send_lane(int unsigned lane, logic [15:0] words[]);
        int unsigned i;
        for (i = 1; i < words.size(); i++) begin
            wait_ready_edge(lane);
            @(negedge vif.TxWordClkHS);
            vif.TxDataHS[lane] = words[i];
        end
        // 等最后一字的采样沿，然后 negedge 撤 valid（避开同沿竞态）
        wait_ready_edge(lane);
        @(negedge vif.TxWordClkHS);
        vif.TxWordValidHS[lane] = 1'b0;
    endtask
endclass
