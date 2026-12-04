// ----------------------------------------------------------------------------
// mipi_csi_dphy_tx.sv
// 用途：D-PHY 线级发送引擎（TX 侧）。把各 lane 的字节流按 LP/HS 时序驱动到线级。
// 规范：D-PHY v2.5（Table 18 HS 时序）：LP11 -> LP01 -> LP00 -> HS-ZERO -> HS-SYNC
//       (8'b00011101, LSB-first) -> HS-DATA(LSB-first) -> HS-TRAIL -> LP11。
// 依赖：mipi_csi_tx_if 的 drv_* 与 debug 状态；mipi_csi_defs 时序参数。
// ----------------------------------------------------------------------------
class mipi_csi_dphy_tx;
    virtual mipi_csi_tx_if vif;
    longint unsigned ui_ps;
    int unsigned lane_count;
    longint unsigned t_lpx_ps;
    longint unsigned t_hs_prepare_ps;
    longint unsigned t_hs_exit_ps;
    int unsigned hs_zero_ui;
    int unsigned hs_trail_ui;

    // D-PHY HS-Sync 字 8'hB8（1011_1000），LSB-first 发送 -> 线上 00011101
    localparam logic [7:0] SYNC_SEQ = 8'hB8;

    function new(virtual mipi_csi_tx_if vif, longint unsigned ui_ps, int unsigned lane_count);
        mipi_csi_dphy_timing_t t;
        this.vif = vif;
        this.ui_ps = ui_ps;
        this.lane_count = lane_count;
        t = mipi_csi_dphy_timing_default(ui_ps);
        t_lpx_ps = t.t_lpx;
        t_hs_prepare_ps = t.t_hs_prepare_min;
        t_hs_exit_ps = t.t_hs_exit;
        hs_zero_ui  = (t.t_hs_zero_min + ui_ps - 1) / ui_ps;
        hs_trail_ui = (t.t_hs_trail_min + ui_ps - 1) / ui_ps;
    endfunction

    // 驱动一条包：各数据 lane 并行，时钟 lane 并行（时钟 HS 覆盖数据 HS）
    task automatic send_packet(ref logic [7:0] lane_bytes[][]);
        int unsigned total_data_ui;
        int unsigned l;
        total_data_ui = 0;
        for (l = 0; l < lane_count; l++) begin
            if (lane_bytes[l].size() * 8 > total_data_ui) total_data_ui = lane_bytes[l].size() * 8;
        end
        fork
            clock_burst(total_data_ui);
            begin
                for (l = 0; l < lane_count; l++) begin
                    automatic int unsigned lane = l;
                    fork
                        data_burst(lane, lane_bytes[lane]);
                    join_none
                end
                wait fork;
            end
        join
    endtask

    // 时钟 lane：LP11 -> LP01 -> LP00 -> HS 翻转（覆盖数据 HS 时长）-> LP11
    task automatic clock_burst(int unsigned total_data_ui);
        int unsigned total_hs_ui;
        int unsigned i;
        total_hs_ui = hs_zero_ui + 8 + total_data_ui + hs_trail_ui + 2;

        vif.drv_dphy_clk_p = 1'b1; vif.drv_dphy_clk_n = 1'b1;   // LP-11
        #(t_lpx_ps * 1ps);
        vif.drv_dphy_clk_p = 1'b0; vif.drv_dphy_clk_n = 1'b1;   // LP-01
        #(t_lpx_ps * 1ps);
        vif.drv_dphy_clk_p = 1'b0; vif.drv_dphy_clk_n = 1'b0;   // LP-00
        #(t_hs_prepare_ps * 1ps);
        // HS：翻转 total_hs_ui 个时钟周期
        vif.drv_dphy_clk_hs_en = 1'b1;
        vif.drv_dphy_clk_p = 1'b0; vif.drv_dphy_clk_n = 1'b1;
        // 奇数 ui_ps 时前半 ui_ps/2、后半 ui_ps-ui_ps/2，保证整周期严格 = ui_ps
        // （两个半周期都用 ui_ps/2 时，奇数周期会少 1ps）
        for (i = 0; i < total_hs_ui; i++) begin
            #((ui_ps/2) * 1ps);
            vif.drv_dphy_clk_p = ~vif.drv_dphy_clk_p;
            vif.drv_dphy_clk_n = ~vif.drv_dphy_clk_p;
            #((ui_ps - ui_ps/2) * 1ps);
            vif.drv_dphy_clk_p = ~vif.drv_dphy_clk_p;
            vif.drv_dphy_clk_n = ~vif.drv_dphy_clk_p;
        end
        vif.drv_dphy_clk_hs_en = 1'b0;
        vif.drv_dphy_clk_p = 1'b1; vif.drv_dphy_clk_n = 1'b1;   // LP-11
        #(t_hs_exit_ps * 1ps);
    endtask

    // 数据 lane：完整 LP/HS 时序 + 字节 LSB-first。
    // debug 信号 per-lane：byte/bit/byte_valid 每 lane 更新自己；
    // dphy_tx_state / dphy_tx_lp_state 为标量，由 lane0 更新（所有 lane 锁步）。
    task automatic data_burst(int unsigned lane, logic [7:0] bytes[]);
        int unsigned i;
        int unsigned k;
        int unsigned b;
        int unsigned bi;

        // debug：HS-DATA 之外（LP/HS-ZERO/SYNC/TRAIL）byte_valid=0
        vif.dphy_tx_byte_valid[lane] = 1'b0;
        if (lane == 0) begin
            vif.dphy_tx_lp_state = DPHY_LP_11;
            vif.dphy_tx_state = DPHY_ST_STOP;
        end
        vif.drv_dphy_data_p[lane] = 1'b1; vif.drv_dphy_data_n[lane] = 1'b1;  // LP-11
        #(t_lpx_ps * 1ps);

        if (lane == 0) vif.dphy_tx_lp_state = DPHY_LP_01;
        vif.drv_dphy_data_p[lane] = 1'b0; vif.drv_dphy_data_n[lane] = 1'b1;  // LP-01 (HS request)
        #(t_lpx_ps * 1ps);

        if (lane == 0) vif.dphy_tx_lp_state = DPHY_LP_00;
        vif.drv_dphy_data_p[lane] = 1'b0; vif.drv_dphy_data_n[lane] = 1'b0;  // LP-00 (HS prepare)
        #(t_hs_prepare_ps * 1ps);

        // HS-ZERO
        vif.drv_dphy_data_hs_en[lane] = 1'b1;
        if (lane == 0) vif.dphy_tx_state = DPHY_ST_HS_ZERO;
        drive_hs(lane, 1'b0);
        for (i = 0; i < hs_zero_ui; i++) #(ui_ps * 1ps);

        // HS-SYNC（00011101，LSB-first；debug：bit 反映线上当前位）
        if (lane == 0) vif.dphy_tx_state = DPHY_ST_HS_SYNC;
        for (k = 0; k < 8; k++) begin
            vif.dphy_tx_bit[lane] = SYNC_SEQ[k];
            drive_hs(lane, SYNC_SEQ[k]);
            #(ui_ps * 1ps);
        end

        // HS-DATA（每字节 LSB-first；debug：byte_valid=1，byte/bit 每 lane 更新）
        if (lane == 0) vif.dphy_tx_state = DPHY_ST_HS_DATA;
        vif.dphy_tx_byte_valid[lane] = 1'b1;
        for (b = 0; b < bytes.size(); b++) begin
            vif.dphy_tx_byte[lane] = bytes[b];
            for (bi = 0; bi < 8; bi++) begin
                vif.dphy_tx_bit[lane] = bytes[b][bi];
                drive_hs(lane, bytes[b][bi]);
                #(ui_ps * 1ps);
            end
        end

        // HS-TRAIL（debug：byte_valid=0）
        vif.dphy_tx_byte_valid[lane] = 1'b0;
        if (lane == 0) vif.dphy_tx_state = DPHY_ST_HS_TRAIL;
        drive_hs(lane, 1'b0);
        for (i = 0; i < hs_trail_ui; i++) #(ui_ps * 1ps);

        // 回到 LP-11（EoT）
        vif.drv_dphy_data_hs_en[lane] = 1'b0;
        if (lane == 0) begin
            vif.dphy_tx_state = DPHY_ST_STOP;
            vif.dphy_tx_lp_state = DPHY_LP_11;
        end
        vif.drv_dphy_data_p[lane] = 1'b1; vif.drv_dphy_data_n[lane] = 1'b1;  // LP-11
        #(t_hs_exit_ps * 1ps);
    endtask

    task automatic drive_hs(int unsigned lane, logic bit_val);
        vif.drv_dphy_data_p[lane] = bit_val;
        vif.drv_dphy_data_n[lane] = ~bit_val;
    endtask
endclass
