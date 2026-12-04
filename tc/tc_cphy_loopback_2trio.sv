// ----------------------------------------------------------------------------
// tc_cphy_loopback_2trio.sv
// 用途：C-PHY 线级自环（word 级，2 trio）。word 按 idx%2 分发。
//       num_words 默认 65 -> 每 trio 33/32（ceil/floor），尾字不齐由各 trio
//       独立 POST 收尾保证合并一致；本用例对此断言。
// ----------------------------------------------------------------------------
class tc_cphy_loopback_2trio extends tc_cphy_loopback;
    `uvm_component_utils(tc_cphy_loopback_2trio)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        trio_count = 2;
    endfunction

    function void check_phase(uvm_phase phase);
        int unsigned exp_hi;
        int unsigned exp_lo;
        super.check_phase(phase);
        // num_words 默认 65（gen_words 保证 >=65）：2-trio 分发 = ceil/floor = 33/32
        exp_hi = (65 + 1) / 2;
        exp_lo = 65 / 2;
        if (trio_word_cnt.size() == 2) begin
            if (trio_word_cnt[0] != exp_hi || trio_word_cnt[1] != exp_lo) begin
                `uvm_error("TC_CPHY_LOOPBACK_2TRIO", $sformatf(
                    "per-trio word count mismatch: expected %0d/%0d actual %0d/%0d",
                    exp_hi, exp_lo, trio_word_cnt[0], trio_word_cnt[1]))
            end
        end else begin
            `uvm_error("TC_CPHY_LOOPBACK_2TRIO", "per-trio word counts not recorded")
        end
    endfunction
endclass
