// ----------------------------------------------------------------------------
// tc_cphy_loopback.sv
// 用途：C-PHY 线级自环（word 级，1 trio）。cphy_tx.send_burst <-> cphy_rx.capture_burst
//       直接对接，不经 env 数据通路（en_phy=0），逐 word 比对。
// 覆盖：64 region 全遍历 + 边界 0x0000/0xFFFF/0x0001/0xE450（word 共 65）；
//       结构性校验：synced/saw_post/lane_error（sync/post/no_transition/illegal 均可检出）。
// ----------------------------------------------------------------------------
class tc_cphy_loopback extends tc_base;
    `uvm_component_utils(tc_cphy_loopback)

    int unsigned trio_count = 1;
    int unsigned num_words = 65;      // 2-trio 时 33/32 尾字不齐
    int unsigned check_count;
    int unsigned mismatch_count;
    bit capture_ok;
    mipi_csi_coverage cov;   // M5P2a：线级符号覆盖率
    int unsigned trio_word_cnt[];     // 每 trio 分发到的 word 数（变体用例断言用）
    mipi_csi_err_e lane_error_rc[];   // capture 后复制的 per-trio 错误码
    bit lane_synced_rc[];
    bit lane_saw_post_rc[];

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b0;        // 直接驱动引擎，不走 env 数据通路
        check_count = 0;
        mismatch_count = 0;
        capture_ok = 1'b1;
    endfunction

    task run_phase(uvm_phase phase);
        virtual mipi_csi_tx_if tx_vif;
        virtual mipi_csi_rx_if rx_vif;
        mipi_csi_cphy_tx ctx;
        mipi_csi_cphy_rx crx;
        mipi_csi_cphy_word_seq wseq;
        logic [15:0] words[];
        logic [15:0] lane_words[][];
        logic [15:0] rx_words[];
        int unsigned i;
        int unsigned t;
        int unsigned nmin;

        phase.raise_objection(this);
        tx_vif = env.tx_agent.cfg.vif;
        rx_vif = env.rx_agent.cfg.vif;
        ctx = new(tx_vif, ui_ps, trio_count, mipi_csi_err_inject_cfg_default());
        crx = new(rx_vif, ui_ps, trio_count);
        // M5P2a：功能覆盖率（TX/RX 引擎符号级采样，共用一个实例）
        cov = new();
        ctx.cov = cov;
        crx.cov = cov;

        // 生成确定性 word 序列（64 region 全覆盖 + 边界值）
        wseq = mipi_csi_cphy_word_seq::type_id::create("wseq");
        wseq.num_words = num_words;
        wseq.gen_words(words);

        // word 分发：idx % trio_count（round-robin）
        lane_words = new[trio_count];
        trio_word_cnt = new[trio_count];
        for (t = 0; t < trio_count; t++) begin
            lane_words[t] = new[0];
            trio_word_cnt[t] = 0;
        end
        for (i = 0; i < words.size(); i++) begin
            t = i % trio_count;
            lane_words[t] = new[lane_words[t].size()+1](lane_words[t]);
            lane_words[t][lane_words[t].size()-1] = words[i];
            trio_word_cnt[t]++;
        end

        // 线级自环：TX 发、RX 收
        fork
            ctx.send_burst(lane_words);
            crx.capture_burst(rx_words, capture_ok);
        join

        // 复制 per-trio 结构性结果（synced / saw_post / 错误码）供打印与 check_phase
        lane_error_rc   = new[trio_count];
        lane_synced_rc  = new[trio_count];
        lane_saw_post_rc = new[trio_count];
        for (t = 0; t < trio_count; t++) begin
            lane_error_rc[t]   = crx.lane_error[t];
            lane_synced_rc[t]  = crx.lane_synced[t];
            lane_saw_post_rc[t] = crx.lane_saw_post[t];
        end
        // 正常路径观测（UVM_MEDIUM）：确认 synced/saw_post 校验确实生效
        for (t = 0; t < trio_count; t++) begin
            if (lane_error_rc[t] != MIPI_CSI_OK) begin
                `uvm_error("TC_CPHY_LOOPBACK", $sformatf(
                    "trio %0d lane_error=%s (0x%02h): synced=%0d saw_post=%0d",
                    t, lane_error_rc[t].name(), lane_error_rc[t],
                    lane_synced_rc[t], lane_saw_post_rc[t]))
            end else begin
                `uvm_info("TC_CPHY_LOOPBACK", $sformatf(
                    "trio %0d sync hit, post hit, error=OK (words=%0d)",
                    t, trio_word_cnt[t]), UVM_MEDIUM)
            end
        end

        // 逐 word 比对（含字数检查）
        nmin = (words.size() < rx_words.size()) ? words.size() : rx_words.size();
        check_count++;
        if (rx_words.size() != words.size()) begin
            mismatch_count++;
            `uvm_error("TC_CPHY_LOOPBACK", $sformatf(
                "word count mismatch: expected=%0d actual=%0d", words.size(), rx_words.size()))
        end
        for (i = 0; i < nmin; i++) begin
            check_count++;
            if (rx_words[i] != words[i]) begin
                mismatch_count++;
                `uvm_error("TC_CPHY_LOOPBACK", $sformatf(
                    "word[%0d] mismatch: expected=0x%04h actual=0x%04h", i, words[i], rx_words[i]))
            end
        end

        `uvm_info("TC_CPHY_LOOPBACK",
            $sformatf("checks=%0d mismatches=%0d (trio=%0d words=%0d)",
                check_count, mismatch_count, trio_count, words.size()), UVM_NONE)
        phase.drop_objection(this);
    endtask

    function void check_phase(uvm_phase phase);
        bit any_lane_err;
        super.check_phase(phase);
        if (mismatch_count != 0) begin
            `uvm_error("TC_CPHY_LOOPBACK",
                $sformatf("C-PHY loopback had %0d word mismatches", mismatch_count))
        end
        if (!capture_ok) begin
            // 按 lane_error[] 打印具体错误码 + trio 号（已在 run_phase 逐条报过，这里汇总）
            any_lane_err = 1'b0;
            for (int t = 0; t < lane_error_rc.size(); t++) begin
                if (lane_error_rc[t] != MIPI_CSI_OK) begin
                    any_lane_err = 1'b1;
                    `uvm_error("TC_CPHY_LOOPBACK", $sformatf(
                        "capture_burst failed at trio %0d: lane_error=%s (0x%02h)",
                        t, lane_error_rc[t].name(), lane_error_rc[t]))
                end
            end
            if (!any_lane_err) begin
                `uvm_error("TC_CPHY_LOOPBACK",
                    "capture_burst ok=0 without lane error code (merge/timeout failure)")
            end
        end
    endfunction
endclass
