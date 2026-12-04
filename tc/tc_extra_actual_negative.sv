class tc_extra_actual_negative extends tc_base;
    `uvm_component_utils(tc_extra_actual_negative)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        mipi_csi_item extra_item;
        phase.raise_objection(this);
        send_arch_items(0);
        extra_item = mipi_csi_item::type_id::create("extra_actual_item");
        extra_item.transaction_id = 999;
        extra_item.phy_type = MIPI_CSI_DPHY;
        extra_item.access_mode = MIPI_CSI_LANE;
        extra_item.payload = new[1];
        extra_item.payload[0] = 8'hff;
        env.rx_agent.mon.publish(extra_item);
        #100ns;
        phase.drop_objection(this);
    endtask
endclass
