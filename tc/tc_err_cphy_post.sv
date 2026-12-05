// ----------------------------------------------------------------------------
// tc_err_cphy_post.sv：Post 缺失注入。跳过 7×flip 的 Post 直接回 LP-111
// -> RX 退出时 saw_post=0 -> ERR_CPHY_POST。
// ----------------------------------------------------------------------------
class tc_err_cphy_post extends tc_err_cphy_base;
    `uvm_component_utils(tc_err_cphy_post)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        inj.cphy_post_en = 1'b1;
        exp_code = MIPI_CSI_ERR_CPHY_POST;
    endfunction
endclass
