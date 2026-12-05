class mipi_csi_rx_config extends uvm_object;
    uvm_active_passive_enum is_active = UVM_PASSIVE;
    mipi_csi_phy_e phy_type = MIPI_CSI_DPHY;
    mipi_csi_access_e access_mode = MIPI_CSI_LANE;
    int unsigned lane_count = 1;
    int unsigned trio_count = 1;
    bit en_phy = 1'b0;
    longint unsigned ui_ps = 1000;
    mipi_csi_err_inject_cfg err_inject;   // M5：错误注入配置（默认全 0；当前只 TX 注入，预留）
    virtual mipi_csi_rx_if vif;

    `uvm_object_utils(mipi_csi_rx_config)

    function new(string name = "mipi_csi_rx_config");
        super.new(name);
        err_inject = mipi_csi_err_inject_cfg_default();
    endfunction
endclass
