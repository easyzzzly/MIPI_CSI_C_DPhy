class tc_dphy_loopback_2lane extends tc_dphy_loopback;
    `uvm_component_utils(tc_dphy_loopback_2lane)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        lane_count = 2;
    endfunction
endclass
