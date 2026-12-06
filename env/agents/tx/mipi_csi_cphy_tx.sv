// ----------------------------------------------------------------------------
// mipi_csi_cphy_tx.sv
// 用途：C-PHY 线级发送引擎（TX 侧）。把各 trio 的 16-bit word 流按 LP/HS 时序
//       驱动到三线（每 trio 3 条线 × 2bit 电平：0=low 1=mid 2=high）。
// 规范：C-PHY v2.1 / docs/04 §5.1/§5.2（burst 序列）：
//       LP-111({2,2,2}) -> LP-001({0,0,2}) -> LP-000({0,0,0}, t3_prepare)
//       -> cphy_hs_en=1 + 锚点 +x(settle_ui 个 UI，建模 t3-SETTLE)
//       -> Preamble(2 组共 14×sym3：t3-PREBEGIN 7UI + t3-PREEND 7UI)
//       -> Sync(3,4,4,4,4,4,3，s0 先发)
//       -> 每 word map_word -> 7 sym，s0 先发，encode_symbol(prev_ws,sym) -> 驱动三线
//       -> Post(7×sym4) -> cphy_hs_en=0 -> LP-111(t3_exit)。
// 复用：M1 mipi_csi_algo 纯函数（map_word / encode_symbol / state_lines）与
//       CPHY_* burst 结构常量（与 RX 判据共用一份）。
// 依赖：mipi_csi_tx_if 的 drv_cphy_* 与 debug 状态；mipi_csi_defs 时序参数。
// ----------------------------------------------------------------------------
class mipi_csi_cphy_tx;
    virtual mipi_csi_tx_if vif;
    longint unsigned ui_ps;
    int unsigned trio_count;
    longint unsigned t3_lpx_ps;
    longint unsigned t3_prepare_ps;
    longint unsigned t3_exit_ps;
    int unsigned settle_ui = 6;   // 锚点 +x 保持的 UI 数（t3-SETTLE = prepare + 6UI 典型值，可配）
    mipi_csi_err_inject_cfg err_inject;   // M5 Phase1：线级错误注入（默认全 0=不注入）
    mipi_csi_coverage cov;               // M5P2a：功能覆盖率（null=不采样，调用方注入）
    logic [15:0] cur_word;               // M5P2a：采样用当前 word 上下文（数据期=当前 word，其余 0）

    function new(virtual mipi_csi_tx_if vif, longint unsigned ui_ps, int unsigned trio_count,
                 mipi_csi_err_inject_cfg err_inject);
        mipi_csi_cphy_timing_t t;
        this.vif = vif;
        this.ui_ps = ui_ps;
        this.trio_count = trio_count;
        this.err_inject = err_inject;
        t = mipi_csi_cphy_timing_default(ui_ps);
        t3_lpx_ps     = t.t3_lpx;
        t3_prepare_ps = t.t3_prepare;
        t3_exit_ps    = t.t3_exit;
    endfunction

    // 驱动一条 burst：各 trio 并行（同相位锁步），每 trio 独立完整 LP/HS 序列
    task automatic send_burst(ref logic [15:0] lane_words[][]);
        int unsigned t;
        for (t = 0; t < trio_count; t++) begin
            automatic int unsigned trio = t;
            fork
                data_trio(trio, lane_words[trio]);
            join_none
        end
        wait fork;
    endtask

    // 单 trio 完整序列。debug：word/sym/ws 每 trio 更新自己；
    // cphy_tx_state 为标量，由 trio0 更新（各 trio 锁步）。
    task automatic data_trio(int unsigned trio, logic [15:0] words[]);
        logic [2:0]  prev_ws;
        logic [20:0] syms;
        int unsigned i;
        int unsigned k;
        int unsigned dsym_cnt;   // 数据期符号计数（notrans 注入定位用）

        cur_word = 16'h0;   // 非 data 期间 word 上下文为 0

        // LP-111（Stop）
        if (trio == 0) vif.cphy_tx_state = CPHY_ST_STOP;
        drive_levels(trio, 2'd2, 2'd2, 2'd2);
        #(t3_lpx_ps * 1ps);

        // LP-001（HS-Rqst）
        drive_levels(trio, 2'd0, 2'd0, 2'd2);
        #(t3_lpx_ps * 1ps);

        // LP-000（Bridge，t3_prepare）
        if (trio == 0) vif.cphy_tx_state = CPHY_ST_PREPARE;
        drive_levels(trio, 2'd0, 2'd0, 2'd0);
        #(t3_prepare_ps * 1ps);

        // HS 启动：锚点 wire state = +x，保持 settle_ui 个 UI（t3-SETTLE）
        vif.drv_cphy_hs_en[trio] = 1'b1;
        if (trio == 0) vif.cphy_tx_state = CPHY_ST_SETTLE;
        prev_ws = 3'd0;                 // 锚点 +x
        vif.cphy_tx_ws[trio] = prev_ws;
        drive_ws(trio, prev_ws);
        for (i = 0; i < settle_ui; i++) sym_period();

        // Preamble：2 组共 14 × symbol 3（t3-PREBEGIN 7UI + t3-PREEND 7UI，规范最小 14 UI）
        if (trio == 0) vif.cphy_tx_state = CPHY_ST_PREAMBLE;
        for (i = 0; i < CPHY_PREAMBLE_SYM_N; i++) begin
            send_sym(trio, prev_ws, CPHY_PREAMBLE_SYM);
        end

        // Sync：{3, 5×flip, 3}（s0 先发；常量与 RX 判据共用）
        // M5 注入 cphy_sync_en：把第 cphy_sync_sym 个 flip 改成 rotation 3 -> RX 找不到 sync
        if (trio == 0) vif.cphy_tx_state = CPHY_ST_SYNC;
        send_sym(trio, prev_ws, CPHY_SYNC_SYM);
        for (k = 0; k < CPHY_SYNC_FLIP_N; k++) begin
            if (err_inject.cphy_sync_en && (k + 1) == err_inject.cphy_sync_sym) begin
                send_sym(trio, prev_ws, CPHY_SYNC_SYM);   // 注入：flip 位改 3
            end else begin
                send_sym(trio, prev_ws, CPHY_SYNC_FLIP_SYM);
            end
        end
        send_sym(trio, prev_ws, CPHY_SYNC_SYM);

        // Data：每 word map_word -> 7 symbol（s0 先发），1 UI/symbol
        // M5 注入：
        //   cphy_notrans_en  = 数据期第 cphy_notrans_ui 个符号重复上一 wire state（同 state 2 UI）
        //   cphy_illegal_en  = 第 0 个 word 的 7 symbol 换成 flip=cphy_illegal_flip 的组合
        //                      （如 7'h60：s5+s6 双翻转，无对应 region -> RX demap legal=0）
        dsym_cnt = 0;
        for (i = 0; i < words.size(); i++) begin
            if (trio == 0) vif.cphy_tx_state = CPHY_ST_DATA;
            vif.cphy_tx_word[trio] = words[i];
            cur_word = words[i];   // 覆盖率采样用 word 上下文
            if (err_inject.cphy_illegal_en && i == 0) begin
                for (k = 0; k < 7; k++) begin
                    if (err_inject.cphy_illegal_flip[k]) begin
                        send_sym(trio, prev_ws, 3'b100);   // Flip（线上 1xx）
                    end else begin
                        send_sym(trio, prev_ws, 3'b000);   // rotation（值任意，flip 位才有效）
                    end
                    dsym_cnt++;
                end
            end else begin
                syms = mipi_csi_cphy_map_word(words[i]);
                for (k = 0; k < 7; k++) begin
                    if (err_inject.cphy_notrans_en && dsym_cnt == err_inject.cphy_notrans_ui) begin
                        // 注入：本 UI 不换 wire state（同 state 连发 2 UI -> RX 看门狗报 NO_TRANSITION）
                        sym_period();
                    end else begin
                        send_sym(trio, prev_ws, syms[3*k +: 3]);
                    end
                    dsym_cnt++;
                end
            end
        end

        // Post：7 × symbol 4（线上 Flip 1xx）
        // M5 注入 cphy_post_en：跳过 Post（直接回 LP-111 -> RX 报 POST 缺失）
        if (!err_inject.cphy_post_en) begin
            if (trio == 0) vif.cphy_tx_state = CPHY_ST_POST;
            for (i = 0; i < CPHY_POST_SYM_N; i++) begin
                send_sym(trio, prev_ws, CPHY_POST_SYM);
            end
        end

        // HS 结束 -> LP-111（t3_exit）
        vif.drv_cphy_hs_en[trio] = 1'b0;
        if (trio == 0) vif.cphy_tx_state = CPHY_ST_EXIT;
        drive_levels(trio, 2'd2, 2'd2, 2'd2);
        #(t3_exit_ps * 1ps);
        if (trio == 0) vif.cphy_tx_state = CPHY_ST_STOP;
    endtask

    // 发送一个 symbol：encode_symbol(prev_ws, sym) -> 下一 wire state -> 驱动三线
    task automatic send_sym(int unsigned trio, ref logic [2:0] prev_ws, input logic [2:0] sym);
        logic [2:0] next_ws;
        next_ws = mipi_csi_cphy_encode_symbol(sym, prev_ws);
        vif.cphy_tx_sym[trio] = sym;
        vif.cphy_tx_ws[trio]  = next_ws;
        drive_ws(trio, next_ws);
        // M5P2a：符号级覆盖率采样（wire state/跳变 + cur_word 的 region/nflip）
        if (cov != null) cov.sample_cphy(prev_ws, next_ws, cur_word);
        prev_ws = next_ws;
        sym_period();
    endtask

    // 符号周期严格 = ui_ps（奇数 ui_ps：前半 ui_ps/2 + 后半 ui_ps-ui_ps/2）
    task automatic sym_period();
        #((ui_ps/2) * 1ps);
        #((ui_ps - ui_ps/2) * 1ps);
    endtask

    // 驱动三线到指定 wire state（state_lines 返回 {A,B,C} 各 2bit）
    task automatic drive_ws(int unsigned trio, input logic [2:0] ws);
        logic [5:0] lines;
        lines = mipi_csi_cphy_state_lines(ws);
        vif.drv_cphy_a[2*trio +: 2] = lines[5:4];
        vif.drv_cphy_b[2*trio +: 2] = lines[3:2];
        vif.drv_cphy_c[2*trio +: 2] = lines[1:0];
    endtask

    // 驱动三线到指定电平（LP 态用，非 wire state）
    task automatic drive_levels(int unsigned trio,
                                input logic [1:0] la, input logic [1:0] lb, input logic [1:0] lc);
        vif.drv_cphy_a[2*trio +: 2] = la;
        vif.drv_cphy_b[2*trio +: 2] = lb;
        vif.drv_cphy_c[2*trio +: 2] = lc;
    endtask
endclass
