class mipi_csi_rx_monitor extends uvm_monitor;
    mipi_csi_rx_config cfg;
    uvm_analysis_port#(mipi_csi_item) ap;
    mipi_csi_dphy_rx dphy;
    mipi_csi_parser parser;
    mipi_csi_stats stats;

    `uvm_component_utils(mipi_csi_rx_monitor)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        ap = new("ap", this);
        parser = new();
        stats = mipi_csi_stats::type_id::create("stats");
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_rx_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("MIPI_CSI_RX_MONITOR", "Missing RX configuration")
        end
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        super.end_of_elaboration_phase(phase);
        if (cfg.en_phy) begin
            dphy = new(cfg.vif, cfg.ui_ps, cfg.lane_count);
        end
    endfunction

    // 供 base_fun 架构测试手动注入 actual item（M1 兼容路径）
    function void publish(mipi_csi_item item);
        ap.write(item);
    endfunction

    task run_phase(uvm_phase phase);
        logic [7:0] bytes[];
        mipi_csi_item item;
        bit capture_ok;
        forever begin
            if (cfg.en_phy && cfg.access_mode == MIPI_CSI_LANE && cfg.phy_type == MIPI_CSI_DPHY) begin
                dphy.capture_burst(bytes, capture_ok);
                if (!capture_ok) begin
                    `uvm_error("MIPI_CSI_RX_MONITOR",
                        "RX burst capture failed: lane desync / unequal lane byte counts / X-Z sample")
                end
                parser.parse(bytes, item);
                item.t_end_ps = longint'($realtime * 1000.0);
                stats.rx_items++;
                if (item.pkt_kind == MIPI_CSI_LONG_PKT) stats.long_pkts++;
                else stats.short_pkts++;
                if (item.ecc_result.status == 2'd0) stats.ecc_ok++;
                else if (item.ecc_result.status == 2'd1) stats.ecc_corrected++;
                else stats.ecc_bad++;
                if (item.crc_ok) stats.crc_ok++; else stats.crc_bad++;
                `uvm_info("MIPI_CSI_RX_MONITOR", {"RX: ", item.convert2string()}, UVM_MEDIUM)
                // 完整性检查：线级自环中 ECC/CRC 必须无错
                if (item.ecc_result.status != 2'd0) begin
                    `uvm_error("MIPI_CSI_RX_MONITOR", $sformatf("ECC error status=%0d on %s",
                        item.ecc_result.status, item.convert2string()))
                end
                if (item.pkt_kind == MIPI_CSI_LONG_PKT && !item.crc_ok) begin
                    `uvm_error("MIPI_CSI_RX_MONITOR", $sformatf("CRC error on %s (calc=0x%04h got=0x%04h)",
                        item.convert2string(), item.crc_calc, item.crc))
                end
                ap.write(item);
            end else begin
                @(cfg.vif.mon_cb);
            end
        end
    endtask
endclass
