// ----------------------------------------------------------------------------
// tc_cphy_loopback_3trio.sv
// 用途：C-PHY 线级自环（word 级，3 trio）。word 按 idx%3 分发（65 词 -> 22/22/21 尾字不齐）。
// ----------------------------------------------------------------------------
class tc_cphy_loopback_3trio extends tc_cphy_loopback;
    `uvm_component_utils(tc_cphy_loopback_3trio)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        trio_count = 3;
    endfunction
endclass
