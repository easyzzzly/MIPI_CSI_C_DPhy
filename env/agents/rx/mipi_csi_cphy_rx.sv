// ----------------------------------------------------------------------------
// mipi_csi_cphy_rx.sv
// 用途：C-PHY 线级采样/解码引擎（RX 侧）。自同步（无时钟）：每 trio 监听本 trio
//       三线跳变，decode_symbol 还原 symbol，7-symbol 组 demap_word 还原 16-bit word。
// 规范：C-PHY v2.1 / docs/04 §5.1/§5.2/§5.6.3：
//       锚点 +x；Preamble 14×3；Sync 判据 = 6 深滑窗（5 个连续 flip + 尾随 sym==3）；
//       Post = 7×flip 判 EoT；每 UI 必换 wire state（同 state = NO_TRANSITION 错误）。
// 结构性错误可检出（正常退出必须 synced && saw_post && 组内无残留 symbol）：
//       !synced -> MIPI_CSI_ERR_CPHY_SYNC；!saw_post / 组不完整 -> MIPI_CSI_ERR_CPHY_POST；
//       同 state 跳变 -> ERR_CPHY_NO_TRANSITION；非法电平/非法 demap -> ERR_CPHY_ILLEGAL_SYMBOL。
// 复用：M1 mipi_csi_algo 纯函数（lines_to_state / decode_symbol / demap_word）与
//       CPHY_* burst 结构常量（与 TX 序列共用一份）。
// 依赖：mipi_csi_rx_if（只读线级）。
// ----------------------------------------------------------------------------
class mipi_csi_cphy_rx;
    virtual mipi_csi_rx_if vif;
    longint unsigned ui_ps;
    int unsigned trio_count;
    int unsigned settle_ui = 6;          // 锚点保持 UI 数（与 cphy_tx 默认一致；启动看门狗用）
    mipi_csi_coverage cov;               // M5P2a：功能覆盖率（null=不采样，调用方注入）
    logic [15:0] lane_words[][];         // 每 trio 收到的 word 列表
    mipi_csi_err_e lane_error[];         // 每 trio 错误码（OK=正常；调用方在 capture 后读取）
    bit lane_synced[];                   // 每 trio 是否命中 Sync（debug/测试观测）
    bit lane_saw_post[];                 // 每 trio 是否收到 Post（7×flip 组）

    function new(virtual mipi_csi_rx_if vif, longint unsigned ui_ps, int unsigned trio_count);
        this.vif = vif;
        this.ui_ps = ui_ps;
        this.trio_count = trio_count;
    endfunction

    // 首个错误优先：仅在仍为 OK 时记录
    function automatic void set_err(int unsigned trio, mipi_csi_err_e code);
        if (lane_error[trio] == MIPI_CSI_OK) lane_error[trio] = code;
    endfunction

    // 采样一条 burst：各 trio 并行采样，word 按 idx % trio_count round-robin 合并。
    // ok=1 采样合并正常（所有 lane_error==OK 且合并无越界）；ok=0 时读 lane_error[] 定位。
    task automatic capture_burst(ref logic [15:0] words[], output bit ok);
        int unsigned t;
        int unsigned total;
        int unsigned idx;
        bit merge_ok;
        lane_words  = new[trio_count];
        lane_error  = new[trio_count];
        lane_synced = new[trio_count];
        lane_saw_post = new[trio_count];
        for (t = 0; t < trio_count; t++) begin
            lane_words[t] = new[0];
            lane_error[t] = MIPI_CSI_OK;
            lane_synced[t] = 1'b0;
            lane_saw_post[t] = 1'b0;
        end
        for (t = 0; t < trio_count; t++) begin
            automatic int unsigned trio = t;
            fork
                sample_trio(trio);
            join_none
        end
        wait fork;
        // round-robin 合并（word idx % trio_count），越界前置检出
        total = 0;
        for (t = 0; t < trio_count; t++) total += lane_words[t].size();
        words = new[0];
        merge_ok = 1'b1;
        for (idx = 0; idx < total; idx++) begin
            t = idx % trio_count;
            if (idx / trio_count >= lane_words[t].size()) begin
                merge_ok = 1'b0;
                words = new[0];
                break;
            end
            words = new[idx+1](words);
            words[idx] = lane_words[t][idx / trio_count];
        end
        ok = merge_ok;
        for (t = 0; t < trio_count; t++) begin
            if (lane_error[t] != MIPI_CSI_OK) ok = 1'b0;
        end
    endtask

    // 单 trio 采样（自同步，无时钟）。
    // debug：word/sym/ws/sym_valid 每 trio 更新自己；cphy_rx_state 标量由 trio0 更新。
    // M5 Phase1 看门狗：数据期用"线网跳变 vs 超时"竞争（fork join_any），
    //   >1.5 UI 无跳变（同 state 连发/挂起）-> ERR_CPHY_NO_TRANSITION。
    //   锚点期（settle 多 UI 静态）只等跳变、不开看门狗，避免误报。
    task automatic sample_trio(int unsigned trio);
        logic [5:0]  levels;
        logic [2:0]  prev_ws;
        logic [2:0]  cur_ws;
        logic [2:0]  sym;
        logic [2:0]  group [7];                    // 当前 7-symbol 组（group[0]=s0 最先收到）
        logic [2:0]  sync_win [CPHY_SYNC_WIN];     // Sync 滑窗（sync_win[0] 最旧，win[CPHY_SYNC_WIN-1] 最新）
        logic [20:0] syms;
        logic [15:0] word;
        bit legal;
        bit synced;
        bit saw_post;
        bit seen_first_trans;   // 已见到首个线网跳变（此后才开看门狗）
        bit wd_timed_out;       // 看门狗超时标志
        int unsigned sym_cnt;
        int unsigned k;

        if (trio == 0) vif.cphy_rx_state = CPHY_ST_STOP;
        vif.cphy_rx_sym_valid[trio] = 1'b0;

        // HS 开始：等 1ps 让三线电平落定（hs_en 与锚点电平同一时间步驱动），采样锚点
        @(posedge vif.cphy_hs_en[trio]);
        #(1 * 1ps);
        if (trio == 0) vif.cphy_rx_state = CPHY_ST_PREPARE;
        levels = {vif.cphy_a[2*trio +: 2], vif.cphy_b[2*trio +: 2], vif.cphy_c[2*trio +: 2]};
        prev_ws = mipi_csi_cphy_lines_to_state(levels, legal);
        if (!legal) set_err(trio, MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL);
        vif.cphy_rx_ws[trio] = prev_ws;
        if (trio == 0) vif.cphy_rx_state = CPHY_ST_SYNC;

        for (k = 0; k < 7; k++) begin
            group[k] = 3'd0;
        end
        for (k = 0; k < CPHY_SYNC_WIN; k++) begin
            sync_win[k] = 3'd0;
        end
        sym_cnt = 0;
        synced = 1'b0;
        saw_post = 1'b0;
        seen_first_trans = 1'b0;

        forever begin
            wd_timed_out = 1'b0;
            if (!seen_first_trans) begin
                // 启动看门狗（M5P1 补评审）：锚点期最长 (settle_ui+8)*UI 无首个跳变
                // -> ERR_CPHY_SYNC 退出，不挂起（锚点静置多 UI 属正常，超时取裕量）
                fork : wd_start
                    begin : wd_event
                        @(vif.cphy_a[2*trio +: 2] or vif.cphy_b[2*trio +: 2]
                          or vif.cphy_c[2*trio +: 2] or negedge vif.cphy_hs_en[trio]);
                    end
                    begin : wd_timer
                        #((settle_ui + 8) * ui_ps * 1ps);
                        set_err(trio, MIPI_CSI_ERR_CPHY_SYNC);
                        wd_timed_out = 1'b1;
                    end
                join_any
                disable fork;
            end else begin
                // 数据期：本 trio 三线跳变 vs 看门狗（>1.5 UI 无跳变）竞争
                fork : wd_race
                    begin : wd_event
                        @(vif.cphy_a[2*trio +: 2] or vif.cphy_b[2*trio +: 2]
                          or vif.cphy_c[2*trio +: 2] or negedge vif.cphy_hs_en[trio]);
                    end
                    begin : wd_timer
                        #((ui_ps + ui_ps/2) * 1ps);
                        set_err(trio, MIPI_CSI_ERR_CPHY_NO_TRANSITION);
                        wd_timed_out = 1'b1;
                    end
                join_any
                disable fork;
            end
            seen_first_trans = 1'b1;
            // 三线在同一时间步同时跳变，等 1ps 让本 trio 三线全部落定再采样
            #(1 * 1ps);
            if (!vif.cphy_hs_en[trio]) break;   // HS 结束（TX 回 LP-111）
            if (wd_timed_out) begin
                // 看门狗命中（错误码已由超时分支置好：启动=SYNC / 数据期=NO_TRANSITION）
                break;
            end
            levels = {vif.cphy_a[2*trio +: 2], vif.cphy_b[2*trio +: 2], vif.cphy_c[2*trio +: 2]};
            cur_ws = mipi_csi_cphy_lines_to_state(levels, legal);
            if (!legal) begin
                set_err(trio, MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL);
                break;
            end
            vif.cphy_rx_ws[trio] = cur_ws;
            if (cur_ws == prev_ws) begin
                // C-PHY 每 UI 必换 state：同 state = NO_TRANSITION（不 decode）
                set_err(trio, MIPI_CSI_ERR_CPHY_NO_TRANSITION);
                continue;
            end
            sym = mipi_csi_cphy_decode_symbol(prev_ws, cur_ws);
            // M5P2a：符号级覆盖率采样（word 上下文取最近完成的 word）
            if (cov != null) cov.sample_cphy(prev_ws, cur_ws, vif.cphy_rx_word[trio]);
            prev_ws = cur_ws;
            vif.cphy_rx_sym[trio] = sym;
            vif.cphy_rx_sym_valid[trio] = 1'b1;

            if (!synced) begin
                // Sync 判据（docs/04 §5.6.3）：6 深滑窗 = 5 个连续 flip（sym[2]）+ 尾随 sym==3。
                // Flip 符号在线上是 1xx（bits[1:0] 无意义），故按 flip 位匹配。
                for (k = 0; k < CPHY_SYNC_WIN-1; k++) sync_win[k] = sync_win[k+1];
                sync_win[CPHY_SYNC_WIN-1] = sym;
                if (sync_win[0][2] && sync_win[1][2] && sync_win[2][2] && sync_win[3][2]
                    && sync_win[4][2] && sync_win[CPHY_SYNC_WIN-1] == CPHY_SYNC_SYM) begin
                    synced = 1'b1;
                    lane_synced[trio] = 1'b1;
                    sym_cnt = 0;   // 此后重新对齐 7-symbol 组（下一个 symbol 即数据 s0）
                    if (trio == 0) vif.cphy_rx_state = CPHY_ST_DATA;
                end
            end else begin
                group[sym_cnt] = sym;
                sym_cnt++;
                if (sym_cnt == 7) begin
                    sym_cnt = 0;
                    // 7 个 symbol 全为 Flip（TX 发 7×4，线上 1xx）-> Post/EoT。
                    // 数据 word 的 map_word 最多 2 个 Flip，不会误判。
                    if (group[0][2] && group[1][2] && group[2][2] && group[3][2]
                        && group[4][2] && group[5][2] && group[6][2]) begin
                        saw_post = 1'b1;
                        lane_saw_post[trio] = 1'b1;
                        if (trio == 0) vif.cphy_rx_state = CPHY_ST_POST;
                        break;
                    end
                    // 7 symbol -> 16-bit word（s0 在 bits[2:0]）
                    for (k = 0; k < 7; k++) syms[3*k +: 3] = group[k];
                    word = mipi_csi_cphy_demap_word(syms, legal);
                    if (!legal) begin
                        set_err(trio, MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL);
                    end else begin
                        lane_words[trio] = new[lane_words[trio].size()+1](lane_words[trio]);
                        lane_words[trio][lane_words[trio].size()-1] = word;
                        vif.cphy_rx_word[trio] = word;
                    end
                end
            end
        end

        // 结构性退出校验：正常退出必须 synced && saw_post && 组内无残留 symbol
        if (lane_error[trio] == MIPI_CSI_OK) begin
            if (!synced) begin
                lane_error[trio] = MIPI_CSI_ERR_CPHY_SYNC;
            end else if (!saw_post || sym_cnt != 0) begin
                lane_error[trio] = MIPI_CSI_ERR_CPHY_POST;
            end
        end

        vif.cphy_rx_sym_valid[trio] = 1'b0;
        if (trio == 0) vif.cphy_rx_state = CPHY_ST_STOP;
        // 若因 Post 提前退出，等 TX 撤销 hs_en（回 LP-111）后再返回
        wait (!vif.cphy_hs_en[trio]);
    endtask
endclass
