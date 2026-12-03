class tc_checker_negative extends tc_base;
    `uvm_component_utils(tc_checker_negative)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        send_arch_items(1);
        #100ns;
        phase.drop_objection(this);
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (env.checker.mismatch_count != 1) begin
            `uvm_error("TC_CHECKER_NEGATIVE", "Expected exactly one injected mismatch")
        end
    endfunction
endclass
