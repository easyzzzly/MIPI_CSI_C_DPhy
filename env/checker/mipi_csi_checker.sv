class mipi_csi_checker extends uvm_component;
    uvm_blocking_get_port#(mipi_csi_item) expected_get_port;
    uvm_blocking_get_port#(mipi_csi_item) actual_get_port;
    int unsigned expected_count;
    int unsigned actual_count;
    int unsigned matched_count;
    int unsigned mismatch_count;

    `uvm_component_utils(mipi_csi_checker)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        expected_get_port = new("expected_get_port", this);
        actual_get_port = new("actual_get_port", this);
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
        end
    endtask
endclass
