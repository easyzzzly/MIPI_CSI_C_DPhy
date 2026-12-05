// ----------------------------------------------------------------------------
// tc_ppi_loopback_4lane.sv
// 用途：PPI HS 通路自环（D-PHY 8-bit 字节导向，4 lane）。字节按 idx%4 分发，
//       复用 tc_ppi_loopback 的 run_phase。
// ----------------------------------------------------------------------------
class tc_ppi_loopback_4lane extends tc_ppi_loopback;
    `uvm_component_utils(tc_ppi_loopback_4lane)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        lane_count = 4;
    endfunction
endclass
