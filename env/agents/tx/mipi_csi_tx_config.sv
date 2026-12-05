class mipi_csi_tx_config extends uvm_object;
    uvm_active_passive_enum is_active = UVM_ACTIVE;
    mipi_csi_phy_e phy_type = MIPI_CSI_DPHY;
    mipi_csi_access_e access_mode = MIPI_CSI_LANE;
    int unsigned lane_count = 1;
    int unsigned trio_count = 1;
    bit en_phy = 1'b0;             // 1=线级自环（phy_fun），0=纯架构（base_fun）
    longint unsigned ui_ps = 1000; // HS 位周期（ps）
    mipi_csi_err_inject_cfg err_inject;   // M5：错误注入配置（默认全 0=不注入）
    virtual mipi_csi_tx_if vif;

    `uvm_object_utils(mipi_csi_tx_config)

    function new(string name = "mipi_csi_tx_config");
        super.new(name);
        err_inject = mipi_csi_err_inject_cfg_default();
    endfunction
endclass
