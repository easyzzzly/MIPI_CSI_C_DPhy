// ----------------------------------------------------------------------------
// mipi_csi_dphy_rx.sv
// 用途：D-PHY 线级采样/解码引擎（RX 侧）。用时钟 lane 上升沿采样数据位
//       （时钟上升沿落在数据位中点），LSB-first 组装字节。
// 规范：D-PHY v2.5：HS-SYNC 8'b00011101（LSB-first，组装后 8'hB8）作字节对齐。
// 依赖：mipi_csi_rx_if（只读线级）；mipi_csi_lane_map（round-robin 合并）。
// ----------------------------------------------------------------------------
class mipi_csi_dphy_rx;
    virtual mipi_csi_rx_if vif;
    longint unsigned ui_ps;
    int unsigned lane_count;
    logic [7:0] lane_bytes[][];
    bit lane_x_err[];   // 每 lane 本拍是否采到 X/Z（由 sample_lane 置位）

    function new(virtual mipi_csi_rx_if vif, longint unsigned ui_ps, int unsigned lane_count);
        this.vif = vif;
        this.ui_ps = ui_ps;
        this.lane_count = lane_count;
    endfunction

    // 采样一条 HS burst，返回 round-robin 合并后的字节流（可能含末尾 TRAIL 零字节，
    // 由 parser 按 header 长度裁剪，不影响正确性）。
    // ok=1 采样合并正常；ok=0 表示 merge 越界（lane 失步/字节数不一致）或有 lane 采到 X/Z。
    task automatic capture_burst(ref logic [7:0] bytes[], output bit ok);
        int unsigned l;
        mipi_csi_lane_map lm;
        bit merge_ok;
        lane_bytes = new[lane_count];
        lane_x_err = new[lane_count];
        for (l = 0; l < lane_count; l++) begin
            lane_bytes[l] = new[0];
            lane_x_err[l] = 1'b0;
        end
        fork
            begin
                for (l = 0; l < lane_count; l++) begin
                    automatic int unsigned lane = l;
                    fork
                        sample_lane(lane);
                    join_none
                end
                wait fork;
            end
        join
        lm = new();
        lm.merge_dphy(lane_bytes, bytes, merge_ok);
        ok = merge_ok;
        for (l = 0; l < lane_count; l++) begin
            if (lane_x_err[l]) ok = 1'b0;
        end
    endtask

    // 线电平 -> LP 状态译码（D-PHY v2.5 Table 18）
    function automatic mipi_csi_dphy_lp_e lp_decode(logic p, logic n);
        case ({p, n})
            2'b11:   lp_decode = DPHY_LP_11;
            2'b01:   lp_decode = DPHY_LP_01;
            2'b10:   lp_decode = DPHY_LP_10;
            2'b00:   lp_decode = DPHY_LP_00;
            default: lp_decode = DPHY_LP_11;
        endcase
    endfunction

    // 单 lane 采样：等待 HS 开始，用时钟 lane 上升沿采样数据位；
    // 检测 sync(8'hB8) 后每 8 bit 组一个字节。
    // debug 信号 per-lane：byte/byte_valid/bit/bit_valid 每 lane 更新自己；
    // dphy_rx_state / dphy_rx_lp_state 为标量，由 lane0 更新（所有 lane 锁步）。
    task automatic sample_lane(int unsigned lane);
        logic [7:0] sync_shreg;
        logic [7:0] data_shreg;
        int  data_bits;
        bit  synced;
        logic bit_val;   // 线上可能 X/Z，用 logic 才能检出

        // 等待 HS 开始前：按当前线电平译码一次 LP 状态（消除死信号）
        vif.dphy_rx_bit_valid[lane]  = 1'b0;
        vif.dphy_rx_byte_valid[lane] = 1'b0;
        if (lane == 0) begin
            vif.dphy_rx_state    = DPHY_ST_STOP;
            vif.dphy_rx_lp_state = lp_decode(vif.dphy_data_p[lane], vif.dphy_data_n[lane]);
        end
        // 等待本 lane 进入 HS
        @(posedge vif.dphy_data_hs_en[lane]);
        sync_shreg = 8'h0;
        data_shreg = 8'h0;
        data_bits = 0;
        synced = 1'b0;
        if (lane == 0) vif.dphy_rx_state = DPHY_ST_HS_ZERO;

        // HS 期间用时钟 lane 上升沿采样（时钟上升沿 = 数据位中点）；debug：bit_valid=1
        vif.dphy_rx_bit_valid[lane] = 1'b1;
        while (vif.dphy_data_hs_en[lane]) begin
            @(posedge vif.dphy_clk_p);
            if (!vif.dphy_data_hs_en[lane]) break;
            bit_val = vif.dphy_data_p[lane];
            vif.dphy_rx_bit[lane] = bit_val;
            if ($isunknown(bit_val)) begin
                // X/Z 采样：置该 lane 本次 burst 无效并跳出采样（不静默当 0 处理）
                lane_x_err[lane] = 1'b1;
                break;
            end
            if (!synced) begin
                sync_shreg = {bit_val, sync_shreg[7:1]};
                if (sync_shreg == 8'hB8) begin
                    synced = 1'b1;
                    data_bits = 0;
                    data_shreg = 8'h0;
                    // sync 命中那一拍置 HS_SYNC，随后数据期置 HS_DATA
                    if (lane == 0) vif.dphy_rx_state = DPHY_ST_HS_SYNC;
                end
            end else begin
                if (lane == 0) vif.dphy_rx_state = DPHY_ST_HS_DATA;
                data_shreg = {bit_val, data_shreg[7:1]};
                data_bits++;
                if (data_bits == 8) begin
                    lane_bytes[lane] = new[lane_bytes[lane].size()+1](lane_bytes[lane]);
                    lane_bytes[lane][lane_bytes[lane].size()-1] = data_shreg;
                    vif.dphy_rx_byte[lane]       = data_shreg;
                    vif.dphy_rx_byte_valid[lane] = 1'b1;
                    data_bits = 0;
                    data_shreg = 8'h0;
                end
            end
        end
        // HS 结束（EoT，hs_en 下降后）：debug 归零，回 STOP / LP-11
        vif.dphy_rx_bit_valid[lane]  = 1'b0;
        vif.dphy_rx_byte_valid[lane] = 1'b0;
        if (lane == 0) begin
            vif.dphy_rx_state    = DPHY_ST_STOP;
            vif.dphy_rx_lp_state = DPHY_LP_11;
        end
    endtask
endclass
