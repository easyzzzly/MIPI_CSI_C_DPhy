class mipi_csi_env extends uvm_env;
    mipi_csi_tx_agent tx_agent;
    mipi_csi_rx_agent rx_agent;
    mipi_csi_rm rm;
    mipi_csi_checker checker;
    uvm_tlm_analysis_fifo#(mipi_csi_item) expected_fifo;
    uvm_tlm_analysis_fifo#(mipi_csi_item) actual_fifo;

    // M5P2a：stats 单例（tx_driver/rx_monitor/checker 共用，经 config_db 注入）
    mipi_csi_stats stats;
    // M5P2a：功能覆盖率单例（checker 采样 csi_cg；负向用例采样 err_cg）
    mipi_csi_coverage coverage;

    `uvm_component_utils(mipi_csi_env)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        tx_agent = mipi_csi_tx_agent::type_id::create("tx_agent", this);
        rx_agent = mipi_csi_rx_agent::type_id::create("rx_agent", this);
        rm = mipi_csi_rm::type_id::create("rm", this);
        checker = mipi_csi_checker::type_id::create("checker", this);
        expected_fifo = new("expected_fifo", this);
        actual_fifo = new("actual_fifo", this);
        // M5P2a：单例创建 + 注入（子组件 build_phase 在本函数之后执行，可 get）
        stats = mipi_csi_stats::type_id::create("stats");
        coverage = new();
        uvm_config_db#(mipi_csi_stats)::set(this, "*", "stats", stats);
        uvm_config_db#(mipi_csi_coverage)::set(this, "*", "coverage", coverage);
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        tx_agent.accepted_ap.connect(rm.input_export);
        rm.expected_ap.connect(expected_fifo.analysis_export);
        rx_agent.ap.connect(actual_fifo.analysis_export);
        checker.expected_get_port.connect(expected_fifo.blocking_get_export);
        checker.actual_get_port.connect(actual_fifo.blocking_get_export);
    endfunction
endclass
