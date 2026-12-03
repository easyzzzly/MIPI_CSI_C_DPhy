class mipi_csi_rm extends uvm_component;
    uvm_analysis_imp#(mipi_csi_item, mipi_csi_rm) input_export;
    uvm_analysis_port#(mipi_csi_item) expected_ap;

    `uvm_component_utils(mipi_csi_rm)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        input_export = new("input_export", this);
        expected_ap = new("expected_ap", this);
    endfunction

    function void write(mipi_csi_item tx_item);
        mipi_csi_item expected_item;
        if (!$cast(expected_item, tx_item.clone())) begin
            `uvm_fatal("MIPI_CSI_RM", "Failed to clone input transaction")
        end
        expected_ap.write(expected_item);
    endfunction
endclass
