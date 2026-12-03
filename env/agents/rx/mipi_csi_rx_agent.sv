class mipi_csi_rx_agent extends uvm_agent;
    mipi_csi_rx_config cfg;
    mipi_csi_rx_driver drv;
    mipi_csi_rx_monitor mon;
    mipi_csi_rx_sequencer sqr;
    uvm_analysis_port#(mipi_csi_item) ap;

    `uvm_component_utils(mipi_csi_rx_agent)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
        virtual mipi_csi_rx_if vif;
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_rx_config)::get(this, "", "cfg", cfg)) begin
            cfg = mipi_csi_rx_config::type_id::create("cfg");
            cfg.is_active = is_active;
        end
        is_active = cfg.is_active;
        if (!uvm_config_db#(virtual mipi_csi_rx_if)::get(this, "", "vif", vif)) begin
            `uvm_fatal("MIPI_CSI_RX_AGENT", "Missing RX virtual interface")
        end
        cfg.vif = vif;
        uvm_config_db#(mipi_csi_rx_config)::set(this, "mon", "cfg", cfg);
        mon = mipi_csi_rx_monitor::type_id::create("mon", this);
        if (is_active == UVM_ACTIVE) begin
            uvm_config_db#(mipi_csi_rx_config)::set(this, "drv", "cfg", cfg);
            drv = mipi_csi_rx_driver::type_id::create("drv", this);
            sqr = mipi_csi_rx_sequencer::type_id::create("sqr", this);
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        mon.ap.connect(ap);
        if (is_active == UVM_ACTIVE) begin
            drv.seq_item_port.connect(sqr.seq_item_export);
        end
    endfunction
endclass
