class mipi_csi_rx_monitor extends uvm_monitor;
    mipi_csi_rx_config cfg;
    uvm_analysis_port#(mipi_csi_item) ap;

    `uvm_component_utils(mipi_csi_rx_monitor)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_rx_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("MIPI_CSI_RX_MONITOR", "Missing RX configuration")
        end
    endfunction

    function void publish(mipi_csi_item item);
        ap.write(item);
    endfunction

    task run_phase(uvm_phase phase);
        forever begin
            @(cfg.vif.mon_cb);
        end
    endtask
endclass
