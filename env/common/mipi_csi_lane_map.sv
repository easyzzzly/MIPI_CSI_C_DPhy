// ----------------------------------------------------------------------------
// mipi_csi_lane_map.sv
// 用途：D-PHY lane 分发与合并。byte idx % lanes 决定所在 lane；合并时 round-robin。
// 规范：CSI-2 v4.0.1 §9.1（多 lane 字节交错）。C-PHY filler 见 mipi_csi_algo.svh。
// ----------------------------------------------------------------------------
class mipi_csi_lane_map;
    function new();
    endfunction

    // 把字节流按 idx % lanes 分发到各 lane（lane l 得到 bytes[l], bytes[l+lanes], ...）
    function automatic void distribute_dphy(input logic [7:0] bytes[],
                                            input int lanes,
                                            ref logic [7:0] lane_bytes[][]);
        int unsigned i;
        int unsigned l;
        int unsigned k;
        lane_bytes = new[lanes];
        for (i = 0; i < lanes; i++) lane_bytes[i] = new[0];
        for (i = 0; i < bytes.size(); i++) begin
            l = mipi_csi_dphy_lane_of_byte(i, lanes);   // 与 helper 保持一致
            k = lane_bytes[l].size();
            lane_bytes[l] = new[k+1](lane_bytes[l]);
            lane_bytes[l][k] = bytes[i];
        end
    endfunction

    // 把各 lane 字节流按 round-robin 合并回单条字节流（total = 各 lane 字节数之和）。
    // ok=1 合并成功；ok=0 表示 lane 失步/字节数不一致（越界访问前检出，bytes 置空）。
    function automatic void merge_dphy(input logic [7:0] lane_bytes[][],
                                       ref logic [7:0] bytes[],
                                       output bit ok);
        int lanes;
        int total;
        int idx;
        int l;
        ok = 1'b1;
        lanes = lane_bytes.size();
        total = 0;
        for (int i = 0; i < lanes; i++) total += lane_bytes[i].size();
        bytes = new[0];
        for (idx = 0; idx < total; idx++) begin
            l = idx % lanes;
            if (idx / lanes >= lane_bytes[l].size()) begin
                ok = 1'b0;
                bytes = new[0];
                return;
            end
            bytes = new[idx+1](bytes);
            bytes[idx] = lane_bytes[l][idx / lanes];
        end
    endfunction
endclass
