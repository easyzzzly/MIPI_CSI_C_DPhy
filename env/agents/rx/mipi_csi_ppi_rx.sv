// ----------------------------------------------------------------------------
// mipi_csi_ppi_rx.sv
// 用途：PPI HS 接收引擎（RX 侧，VIP=PROTOCOL）。每 lane 在 RxWordClkHS 上升沿
//       采样 RxActiveHS/RxValidHS/RxDataHS，把有效拍 16-bit word 收进 per-lane 列表；
//       RxActiveHS 撤销后返回。无反压（no throttle）：每有效拍都收。
// 依据：D-PHY v2.5 Table 50 / C-PHY v2.1 Table 68；docs/05 §3.3/§5.1。
// 结构性检查（仿 M3）：布防用电平敏感轮询；Active 拉起后检查 RxSyncHS（缺失
//       -> lane_error=ERR_CPHY_SYNC、ok=0）；lane_error[]/lane_synced[] 曝光。
// 竞态说明：stub 用 NBA 在时钟沿打拍输出，本引擎同沿阻塞读到的正是上一拍
//       写入值（确定性流水，天然无竞态、不丢拍）。
// 数据语义：16-bit 字导向。C-PHY 收整 16-bit word；D-PHY 由 merge 取低 8 位字节。
// 依赖：mipi_csi_rx_if 的 PPI HS 子集（PHY 驱动、协议采样）。
// ----------------------------------------------------------------------------
class mipi_csi_ppi_rx;
    virtual mipi_csi_rx_if vif;
    int unsigned lane_count;
    logic [15:0] lane_words[][];    // per-lane 16-bit word 采样缓冲（sample_lane 内部追加）
    mipi_csi_err_e lane_error[];    // 每 trio/lane 错误码（调用方在 capture 后读取）
    bit lane_synced[];              // 每 lane RxSyncHS 是否命中

    function new(virtual mipi_csi_rx_if vif, int unsigned lane_count);
        this.vif = vif;
        this.lane_count = lane_count;
    endfunction

    // 首个错误优先：仅在仍为 OK 时记录
    function automatic void set_err(int unsigned lane, mipi_csi_err_e code);
        if (lane_error[lane] == MIPI_CSI_OK) lane_error[lane] = code;
    endfunction

    // 采样一条 burst：各 lane 并行，返回 per-lane 16-bit word 列表。
    // ok = 所有 lane_error==OK（RxSyncHS 缺失 -> ERR_CPHY_SYNC -> ok=0）。
    task automatic capture_burst(ref logic [15:0] out_lane_words[][], output bit ok);
        int unsigned l;
        ok = 1'b1;
        lane_words  = new[lane_count];
        lane_error  = new[lane_count];
        lane_synced = new[lane_count];
        for (l = 0; l < lane_count; l++) begin
            lane_words[l]  = new[0];
            lane_error[l]  = MIPI_CSI_OK;
            lane_synced[l] = 1'b0;
        end
        for (l = 0; l < lane_count; l++) begin
            automatic int unsigned lane = l;
            fork
                sample_lane(lane);
            join_none
        end
        wait fork;
        // 复制到调用方数组
        out_lane_words = new[lane_count];
        for (l = 0; l < lane_count; l++) begin
            out_lane_words[l] = new[lane_words[l].size()](lane_words[l]);
        end
        for (l = 0; l < lane_count; l++) begin
            if (lane_error[l] != MIPI_CSI_OK) ok = 1'b0;
        end
    endtask

    // 单 lane 采样：电平敏感布防（RxActiveHS 拉起后可见）-> 检查 RxSyncHS（1 拍）
    // -> 沿采 RxValidHS/RxDataHS -> RxActiveHS 撤（下一拍可见）后返回
    task automatic sample_lane(int unsigned lane);
        // 电平敏感布防：时钟沿轮询等 RxActiveHS 拉起（NBA 打拍，下一沿可见）
        while (!vif.RxActiveHS[lane]) begin
            @(posedge vif.RxWordClkHS[lane]);
        end
        // Active 拉起后检查 RxSyncHS（stub 置 1 拍；本沿读到的正是该拍）
        if (vif.RxSyncHS[lane] !== 1'b1) begin
            lane_synced[lane] = 1'b0;
            set_err(lane, MIPI_CSI_ERR_CPHY_SYNC);
        end else begin
            lane_synced[lane] = 1'b1;
        end
        while (vif.RxActiveHS[lane]) begin
            @(posedge vif.RxWordClkHS[lane]);
            if (!vif.RxActiveHS[lane]) break;   // RxActiveHS 撤（NBA 打拍，本沿读到撤销值）
            if (vif.RxValidHS[lane]) begin
                lane_words[lane] = new[lane_words[lane].size()+1](lane_words[lane]);
                lane_words[lane][lane_words[lane].size()-1] = vif.RxDataHS[lane];
            end
        end
    endtask

    // D-PHY 合并：per-lane 16-bit 流取低 8 位，按 byte idx % lanes round-robin
    //（与 ppi_tx.bytes_to_lane_words_dphy 的字节级分发互逆）
    function automatic void merge_dphy_bytes(input logic [15:0] in_lane_words[][],
                                             ref logic [7:0] bytes[],
                                             output bit ok);
        int unsigned lanes;
        int unsigned total;
        int unsigned idx;
        int unsigned l;
        ok = 1'b1;
        lanes = in_lane_words.size();
        total = 0;
        for (l = 0; l < lanes; l++) total += in_lane_words[l].size();
        bytes = new[0];
        for (idx = 0; idx < total; idx++) begin
            l = idx % lanes;
            if (idx / lanes >= in_lane_words[l].size()) begin
                ok = 1'b0;
                bytes = new[0];
                return;
            end
            bytes = new[idx+1](bytes);
            bytes[idx] = in_lane_words[l][idx / lanes][7:0];
        end
    endfunction

    // C-PHY 合并（与 ppi_tx.bytes_to_lane_words_cphy 互逆）：
    // word idx % lanes round-robin，直接取 16-bit word
    function automatic void merge_cphy_words(input logic [15:0] in_lane_words[][],
                                             ref logic [15:0] words[],
                                             output bit ok);
        int unsigned lanes;
        int unsigned total;
        int unsigned w;
        int unsigned l;
        ok = 1'b1;
        lanes = in_lane_words.size();
        total = 0;
        for (l = 0; l < lanes; l++) total += in_lane_words[l].size();
        words = new[total];
        for (w = 0; w < total; w++) begin
            l = w % lanes;
            if (w / lanes >= in_lane_words[l].size()) begin
                ok = 1'b0;
                words = new[0];
                return;
            end
            words[w] = in_lane_words[l][w / lanes];
        end
    endfunction

    // C-PHY：word 流 -> 字节流（每 word 先 LSB 后 MSB，小端；与 TX 打包互逆）
    function automatic void words_to_bytes(input logic [15:0] words[],
                                           ref logic [7:0] bytes[]);
        bytes = new[2*words.size()];
        foreach (words[w]) begin
            bytes[2*w]   = words[w][7:0];
            bytes[2*w+1] = words[w][15:8];
        end
    endfunction
endclass
