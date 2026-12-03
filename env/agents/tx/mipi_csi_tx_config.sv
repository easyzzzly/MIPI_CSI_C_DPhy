class mipi_csi_tx_config extends uvm_object;
    uvm_active_passive_enum is_active = UVM_ACTIVE;
    mipi_csi_phy_e phy_type = MIPI_CSI_DPHY;
    mipi_csi_access_e access_mode = MIPI_CSI_LANE;
    int unsigned lane_count = 1;
    int unsigned trio_count = 1;
    virtual mipi_csi_tx_if vif;

    `uvm_object_utils(mipi_csi_tx_config)

    function new(string name = "mipi_csi_tx_config");
        super.new(name);
    endfunction
endclass
