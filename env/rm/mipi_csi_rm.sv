class mipi_csi_rm extends uvm_component;
    uvm_analysis_imp#(mipi_csi_item, mipi_csi_rm) input_export;
    uvm_analysis_port#(mipi_csi_item) expected_ap;

    `uvm_component_utils(mipi_csi_rm)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        input_export = new("input_export", this);
        expected_ap = new("expected_ap", this);
    endfunction

    function void write(mipi_csi_item tx_item);
        mipi_csi_item expected_item;
        logic [7:0] di;
        logic [1:0] vcx;
        if (!$cast(expected_item, tx_item.clone())) begin
            `uvm_fatal("MIPI_CSI_RM", "Failed to clone input transaction")
        end
        // 独立重算 ECC / CRC / 包头（黄金值，不复制 TX 打包结果）
        di = {expected_item.vc[1:0], expected_item.dt};
        vcx = expected_item.vc[3:2];
        expected_item.ecc = mipi_csi_ecc_gen(di, expected_item.wc, vcx);
        expected_item.crc = (expected_item.pkt_kind == MIPI_CSI_LONG_PKT)
                            ? mipi_csi_crc16(expected_item.payload) : 16'h0;
        expected_item.header = mipi_csi_build_pheader_dphy(
            expected_item.vc[3:0], expected_item.dt, expected_item.wc);
        expected_ap.write(expected_item);
    endfunction
endclass
