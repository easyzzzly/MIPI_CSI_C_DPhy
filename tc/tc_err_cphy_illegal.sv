// ----------------------------------------------------------------------------
// tc_err_cphy_illegal.sv：非法 symbol 组注入。第 0 个 word 的 7 symbol 换成
// flip=7'h60（s5+s6 双翻转，无对应 region）-> RX demap legal=0 -> ERR_CPHY_ILLEGAL_SYMBOL。
// ----------------------------------------------------------------------------
class tc_err_cphy_illegal extends tc_err_cphy_base;
    `uvm_component_utils(tc_err_cphy_illegal)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        inj.cphy_illegal_en = 1'b1;
        inj.cphy_illegal_flip = 7'h60;
        exp_code = MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL;
    endfunction
endclass
