// ----------------------------------------------------------------------------
// tc_ppi_loopback_2lane.sv
// 用途：PPI HS 通路自环（D-PHY 8-bit 字节导向，2 lane）。字节按 idx%2 分发
//       （尾字不齐由各 lane 独立收尾保证合并一致），复用 tc_ppi_loopback 的
//       run_phase（pkt_seq 12 包经 env 全链路 + checker 逐包匹配）。
// ----------------------------------------------------------------------------
class tc_ppi_loopback_2lane extends tc_ppi_loopback;
    `uvm_component_utils(tc_ppi_loopback_2lane)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        lane_count = 2;
    endfunction
endclass
