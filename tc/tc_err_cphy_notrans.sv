// ----------------------------------------------------------------------------
// tc_err_cphy_*.sv
// 用途：M5 Phase1 C-PHY 线级错误注入负向用例（直驱引擎，en_phy=0，monitor idle）。
//       注入后 capture_burst 的 lane_error[0] 应命中对应错误码且 ok=0；
//       check_phase 命中后打印 INJECT HIT 签名（供 make negative2 grep）。
// ----------------------------------------------------------------------------
// 共用基类：C-PHY 线级注入负向（直驱 cphy_tx/cphy_rx，断言 lane_error）
class tc_err_cphy_base extends tc_base;
    mipi_csi_err_inject_cfg inj;     // 注入配置（子类构造里设置）
    mipi_csi_err_e exp_code;         // 期望命中错误码
    int unsigned trio_count = 1;     // C-PHY trio 数（直驱引擎用）
    int unsigned num_words = 8;
    mipi_csi_err_e lane_error_rc;
    bit capture_ok_rc;
    mipi_csi_coverage cov;   // M5P2a：线级符号覆盖率 + err_cg 采样

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b0;               // 直驱引擎，不走 env 数据通路
        access_mode = MIPI_CSI_LANE;
        phy_type = MIPI_CSI_DPHY;
        lane_count = 1;
        inj = mipi_csi_err_inject_cfg_default();
        exp_code = MIPI_CSI_OK;
        sva_en = 1'b0;    // M5P2a：负向用例关闭断言（故意违规不误判）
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
        bit ok;

        phase.raise_objection(this);
        tx_vif = env.tx_agent.cfg.vif;
        rx_vif = env.rx_agent.cfg.vif;
        ctx = new(tx_vif, ui_ps, trio_count, inj);
        crx = new(rx_vif, ui_ps, trio_count);
        cov = new();
        ctx.cov = cov;
        crx.cov = cov;
        wseq = mipi_csi_cphy_word_seq::type_id::create("wseq");
        wseq.num_words = num_words;
        wseq.gen_words(words);
        // word 分发：idx % trio_count（round-robin）
        lane_words = new[trio_count];
        for (t = 0; t < trio_count; t++) lane_words[t] = new[0];
        for (i = 0; i < words.size(); i++) begin
            t = i % trio_count;
            lane_words[t] = new[lane_words[t].size()+1](lane_words[t]);
            lane_words[t][lane_words[t].size()-1] = words[i];
        end
        fork
            ctx.send_burst(lane_words);
            crx.capture_burst(rx_words, ok);
        join
        lane_error_rc = (crx.lane_error.size() > 0) ? crx.lane_error[0] : MIPI_CSI_OK;
        capture_ok_rc = ok;
        phase.drop_objection(this);
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (!capture_ok_rc && lane_error_rc == exp_code) begin
            cov.sample_err(exp_code);   // M5P2a：err_cg 采样
            `uvm_error(get_type_name(), $sformatf(
                "EXPECTED FAIL: INJECT HIT %s (lane_error[0] match, ok=0)", exp_code.name()))
        end else begin
            `uvm_error(get_type_name(), $sformatf(
                "INJECT MISS: expected %s got %s (ok=%0d)",
                exp_code.name(), lane_error_rc.name(), capture_ok_rc))
        end
    endfunction

    function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        // M5P2a：覆盖率报告（线级符号 + err 错误码）
        if (cov != null) cov.report(get_type_name());
    endfunction
endclass

// NO_TRANSITION 注入：数据期第 cphy_notrans_ui 个符号重复上一 wire state
// （同 state 连发 2 UI -> RX 看门狗报 ERR_CPHY_NO_TRANSITION）
class tc_err_cphy_notrans extends tc_err_cphy_base;
    `uvm_component_utils(tc_err_cphy_notrans)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        inj.cphy_notrans_en = 1'b1;
        inj.cphy_notrans_ui = 0;
        exp_code = MIPI_CSI_ERR_CPHY_NO_TRANSITION;
    endfunction
endclass
