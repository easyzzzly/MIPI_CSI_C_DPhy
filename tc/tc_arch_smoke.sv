class tc_arch_smoke extends tc_base;
    `uvm_component_utils(tc_arch_smoke)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        send_arch_items(0);
        #100ns;
        phase.drop_objection(this);
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (env.checker.matched_count != arch_item_count || env.checker.mismatch_count != 0) begin
            `uvm_error("TC_ARCH_SMOKE", "Architecture smoke comparison failed")
        end
    endfunction
endclass
