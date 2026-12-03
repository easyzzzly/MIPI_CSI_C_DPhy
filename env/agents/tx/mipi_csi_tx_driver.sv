class mipi_csi_tx_driver extends uvm_driver#(mipi_csi_item);
    mipi_csi_tx_config cfg;
    uvm_analysis_port#(mipi_csi_item) accepted_ap;

    `uvm_component_utils(mipi_csi_tx_driver)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        accepted_ap = new("accepted_ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_tx_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("MIPI_CSI_TX_DRIVER", "Missing TX configuration")
        end
    endfunction

    task run_phase(uvm_phase phase);
        forever begin
            seq_item_port.get_next_item(req);
            `uvm_info("MIPI_CSI_TX_DRIVER", {"Accepted architecture item: ", req.convert2string()}, UVM_HIGH)
            accepted_ap.write(req);
            seq_item_port.item_done();
        end
    endtask
endclass
