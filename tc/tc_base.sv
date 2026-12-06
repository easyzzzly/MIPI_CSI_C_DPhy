class tc_base extends uvm_test;
    mipi_csi_env env;
    mipi_csi_tx_config tx_cfg;
    mipi_csi_rx_config rx_cfg;
    int unsigned arch_item_count = 4;
    bit en_phy = 1'b0;              // 1=线级自环（phy_fun）
    mipi_csi_access_e access_mode = MIPI_CSI_LANE;   // LANE（线级）/ PPI（M4 协议-PHY 接口）
    mipi_csi_phy_e phy_type = MIPI_CSI_DPHY;
    int unsigned lane_count = 1;
    longint unsigned ui_ps = 1000;
    bit ppi_enable = 1'b1;          // M4：PPI Enable 配置级驱动（不逐 burst 翻转）
    mipi_csi_err_inject_cfg err_inject;   // M5：错误注入配置（默认全 0=不注入）
    bit sva_en = 1'b1;                    // M5P2a：SVA 门控（负向用例构造里置 0）

    `uvm_component_utils(tc_base)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        err_inject = mipi_csi_err_inject_cfg_default();
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        uvm_top.set_timeout(1000us, 0);
        tx_cfg = mipi_csi_tx_config::type_id::create("tx_cfg");
        tx_cfg.is_active = UVM_ACTIVE;
        tx_cfg.en_phy = en_phy;
        tx_cfg.access_mode = access_mode;
        tx_cfg.phy_type = phy_type;
        tx_cfg.lane_count = lane_count;
        tx_cfg.ui_ps = ui_ps;
        tx_cfg.err_inject = err_inject;
        rx_cfg = mipi_csi_rx_config::type_id::create("rx_cfg");
        rx_cfg.is_active = UVM_PASSIVE;
        rx_cfg.en_phy = en_phy;
        rx_cfg.access_mode = access_mode;
        rx_cfg.phy_type = phy_type;
        rx_cfg.lane_count = lane_count;
        rx_cfg.ui_ps = ui_ps;
        rx_cfg.err_inject = err_inject;
        // M5P2a：SVA 门控经 config_db 到 harness（负向用例构造里置 0；
        // +SVA_FORCE_ON 可强制开，用于"断言真的能抓违规"演示）
        if ($test$plusargs("SVA_FORCE_ON")) sva_en = 1'b1;
        uvm_config_db#(bit)::set(null, "uvm_test_top", "sva_en", sva_en);
        uvm_config_db#(mipi_csi_tx_config)::set(this, "env.tx_agent", "cfg", tx_cfg);
        uvm_config_db#(mipi_csi_rx_config)::set(this, "env.rx_agent", "cfg", rx_cfg);
        env = mipi_csi_env::type_id::create("env", this);
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        super.end_of_elaboration_phase(phase);
        uvm_top.print_topology();
        // M4：PPI Enable 配置级驱动（测试开始时置位，不逐 burst 翻转；字段可控制）
        env.tx_agent.cfg.vif.Enable = ppi_enable;
    endfunction

    // base_fun 架构路径（M1 兼容）：seq 发送 + 手动注入 actual item
    task send_arch_items(bit inject_error = 0);
        mipi_csi_arch_seq seq;
        mipi_csi_item actual_item;
        seq = mipi_csi_arch_seq::type_id::create("seq");
        seq.item_count = arch_item_count;
        seq.start(env.tx_agent.sqr);
        for (int unsigned i = 0; i < arch_item_count; i++) begin
            actual_item = mipi_csi_item::type_id::create($sformatf("actual_item_%0d", i));
            actual_item.transaction_id = seq.base_id + i;
            actual_item.phy_type = MIPI_CSI_DPHY;
            actual_item.access_mode = MIPI_CSI_LANE;
            actual_item.payload = new[4];
            for (int unsigned j = 0; j < actual_item.payload.size(); j++) begin
                actual_item.payload[j] = (seq.base_id + i + j) & 8'hff;
            end
            // 显式字段（不靠默认值巧合），与 payload.size()==4 一致
            actual_item.vc = 4'd0;
            actual_item.dt = DT_RAW8;
            actual_item.pkt_kind = MIPI_CSI_LONG_PKT;
            actual_item.wc = 16'd4;
            if (inject_error && i == 2) begin
                actual_item.payload[1] ^= 8'h01;
            end
            env.rx_agent.mon.publish(actual_item);
        end
        fork
            begin
                wait (env.checker.matched_count + env.checker.mismatch_count == arch_item_count);
            end
            begin
                #200us;
                `uvm_fatal("TC_BASE", "Timeout waiting for architecture checker")
            end
        join_any
        disable fork;
    endtask

    // phy 模式：等待 checker 消费完 expected_total 个包
    task wait_checker_done(int unsigned expected_total);
        fork
            begin
                wait (env.checker.matched_count + env.checker.mismatch_count == expected_total);
            end
            begin
                #500us;
                `uvm_fatal("TC_BASE", $sformatf("Timeout waiting for checker: matched=%0d mismatch=%0d expected_total=%0d",
                    env.checker.matched_count, env.checker.mismatch_count, expected_total))
            end
        join_any
        disable fork;
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (env.checker.expected_count != env.checker.actual_count) begin
            `uvm_error("TC_BASE", $sformatf("Transaction count mismatch expected=%0d actual=%0d",
                env.checker.expected_count, env.checker.actual_count))
        end
        if (env.checker.matched_count + env.checker.mismatch_count != env.checker.expected_count) begin
            `uvm_error("TC_BASE", "Checker did not consume every expected transaction")
        end
        if (env.expected_fifo.used() != 0) begin
            `uvm_error("TC_BASE", $sformatf("Unconsumed expected transactions=%0d", env.expected_fifo.used()))
        end
        if (env.actual_fifo.used() != 0) begin
            `uvm_error("TC_BASE", $sformatf("Unconsumed actual transactions=%0d", env.actual_fifo.used()))
        end
    endfunction

    function void report_phase(uvm_phase phase);
        uvm_report_server report_server;
        super.report_phase(phase);
        report_server = get_report_server();
        `uvm_info("TC_BASE", $sformatf("Checker stats: matched=%0d mismatch=%0d expected=%0d actual=%0d",
            env.checker.matched_count, env.checker.mismatch_count,
            env.checker.expected_count, env.checker.actual_count), UVM_NONE)
        // M5P2a：env stats 单例汇总 + 功能覆盖率报告
        `uvm_info("TC_BASE", {"ENV stats: ", env.stats.convert2string()}, UVM_NONE)
        if (env.coverage != null) env.coverage.report("env");
        if (report_server.get_severity_count(UVM_ERROR) == 0
            && report_server.get_severity_count(UVM_FATAL) == 0) begin
            `uvm_info("TC_RESULT", "TEST PASSED", UVM_NONE)
        end else begin
            `uvm_info("TC_RESULT", "TEST FAILED", UVM_NONE)
        end
    endfunction
endclass
