class mipi_csi_checker extends uvm_component;
    uvm_blocking_get_port#(mipi_csi_item) expected_get_port;
    uvm_blocking_get_port#(mipi_csi_item) actual_get_port;
    int unsigned expected_count;
    int unsigned actual_count;
    int unsigned matched_count;
    int unsigned mismatch_count;

    // M5P2a：env 注入单例（stats 回写 matched/mismatch/expected/actual；coverage 采样 csi_cg）
    mipi_csi_stats stats;
    mipi_csi_coverage cov;

    `uvm_component_utils(mipi_csi_checker)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        expected_get_port = new("expected_get_port", this);
        actual_get_port = new("actual_get_port", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        // M5P2a：env 注入（未注入时本地兜底）
        if (!uvm_config_db#(mipi_csi_stats)::get(this, "", "stats", stats)) begin
            stats = mipi_csi_stats::type_id::create("stats");
        end
        if (!uvm_config_db#(mipi_csi_coverage)::get(this, "", "coverage", cov)) begin
            cov = null;
        end
    endfunction

    task run_phase(uvm_phase phase);
        mipi_csi_item expected_item;
        mipi_csi_item actual_item;
        forever begin
            expected_get_port.get(expected_item);
            expected_count++;
            actual_get_port.get(actual_item);
            actual_count++;
            if (actual_item.compare(expected_item)) begin
                matched_count++;
                `uvm_info("MIPI_CSI_CHECKER", {"Matched: ", actual_item.convert2string()}, UVM_HIGH)
            end else begin
                mismatch_count++;
                `uvm_error("MIPI_CSI_CHECKER", $sformatf("Mismatch expected={%s} actual={%s}",
                    expected_item.convert2string(), actual_item.convert2string()))
            end
            // M5P2a：stats 单例回写 + csi 覆盖率采样
            stats.expected = expected_count;
            stats.actual = actual_count;
            stats.matched = matched_count;
            stats.mismatch = mismatch_count;
            if (cov != null) cov.sample_csi(actual_item);
        end
    endtask
endclass
