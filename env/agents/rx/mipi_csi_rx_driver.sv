class mipi_csi_rx_driver extends uvm_driver#(mipi_csi_item);
    mipi_csi_rx_config cfg;

    `uvm_component_utils(mipi_csi_rx_driver)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_rx_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("MIPI_CSI_RX_DRIVER", "Missing RX configuration")
        end
    endfunction

    task run_phase(uvm_phase phase);
        forever begin
            seq_item_port.get_next_item(req);
            `uvm_info("MIPI_CSI_RX_DRIVER", {"Accepted architecture item: ", req.convert2string()}, UVM_HIGH)
            seq_item_port.item_done();
        end
    endtask
endclass
