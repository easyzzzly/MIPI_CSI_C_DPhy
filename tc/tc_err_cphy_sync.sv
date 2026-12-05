// ----------------------------------------------------------------------------
// tc_err_cphy_sync.sv：Sync 破坏注入。Sync 序列第 3 个 flip 改成 rotation 3
// -> RX 6 深滑窗永不命中 -> hs_en 下降退出时 ERR_CPHY_SYNC。
// ----------------------------------------------------------------------------
class tc_err_cphy_sync extends tc_err_cphy_base;
    `uvm_component_utils(tc_err_cphy_sync)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        inj.cphy_sync_en = 1'b1;
        inj.cphy_sync_sym = 3;    // 第 3 个 flip 位（1..5）
        exp_code = MIPI_CSI_ERR_CPHY_SYNC;
    endfunction
endclass
