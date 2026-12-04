class tc_base extends uvm_test;
    mipi_csi_env env;
    mipi_csi_tx_config tx_cfg;
    mipi_csi_rx_config rx_cfg;
    int unsigned arch_item_count = 4;

    `uvm_component_utils(tc_base)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        uvm_top.set_timeout(50us, 0);
        tx_cfg = mipi_csi_tx_config::type_id::create("tx_cfg");
        tx_cfg.is_active = UVM_ACTIVE;
        rx_cfg = mipi_csi_rx_config::type_id::create("rx_cfg");
        rx_cfg.is_active = UVM_PASSIVE;
        uvm_config_db#(mipi_csi_tx_config)::set(this, "env.tx_agent", "cfg", tx_cfg);
        uvm_config_db#(mipi_csi_rx_config)::set(this, "env.rx_agent", "cfg", rx_cfg);
        env = mipi_csi_env::type_id::create("env", this);
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        super.end_of_elaboration_phase(phase);
        uvm_top.print_topology();
    endfunction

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
                #2us;
                `uvm_fatal("TC_BASE", "Timeout waiting for architecture checker")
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
        if (report_server.get_severity_count(UVM_ERROR) == 0
            && report_server.get_severity_count(UVM_FATAL) == 0) begin
            `uvm_info("TC_RESULT", "TEST PASSED", UVM_NONE)
        end else begin
            `uvm_info("TC_RESULT", "TEST FAILED", UVM_NONE)
        end
    endfunction
endclass
