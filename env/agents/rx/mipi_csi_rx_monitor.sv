class mipi_csi_rx_monitor extends uvm_monitor;
    mipi_csi_rx_config cfg;
    uvm_analysis_port#(mipi_csi_item) ap;
    mipi_csi_dphy_rx dphy;
    mipi_csi_ppi_rx ppi;
    mipi_csi_parser parser;
    mipi_csi_lane_map lmap;
    mipi_csi_stats stats;

    `uvm_component_utils(mipi_csi_rx_monitor)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        ap = new("ap", this);
        parser = new();
        lmap = new();
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_rx_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("MIPI_CSI_RX_MONITOR", "Missing RX configuration")
        end
        // M5P2a：stats 单例（env 经 config_db 注入；未注入时本地兜底）
        if (!uvm_config_db#(mipi_csi_stats)::get(this, "", "stats", stats)) begin
            stats = mipi_csi_stats::type_id::create("stats");
        end
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        super.end_of_elaboration_phase(phase);
        // 不支持组合早报错（M3 C-PHY 线级引擎尚未进 agent，勿静默黑洞）
        if (cfg.en_phy && cfg.access_mode == MIPI_CSI_LANE && cfg.phy_type == MIPI_CSI_CPHY) begin
            `uvm_fatal("MIPI_CSI_RX_MONITOR",
                "Unsupported combo: access_mode=LANE + phy_type=CPHY + en_phy=1 (C-PHY line engines not in agent yet)")
        end
        if (cfg.en_phy) begin
            dphy = new(cfg.vif, cfg.ui_ps, cfg.lane_count);
        end
        if (cfg.access_mode == MIPI_CSI_PPI) begin
            ppi = new(cfg.vif, cfg.lane_count);
        end
    endfunction

    // 供 base_fun 架构测试手动注入 actual item（M1 兼容路径）
    function void publish(mipi_csi_item item);
        ap.write(item);
    endfunction

    // 解析 + 完整性检查 + 上报（线级 dphy 路径与 PPI 路径共用）
    task automatic process_packet(ref logic [7:0] bytes[]);
        mipi_csi_item item;
        parser.parse(bytes, item);
        // 事务标注（M5P1）：恢复 actual 的 phy/access 标签（与 TX/RM 期望一致）
        item.phy_type = cfg.phy_type;
        item.access_mode = cfg.access_mode;
        item.t_end_ps = longint'($realtime * 1000.0);
        stats.rx_items++;
        if (item.pkt_kind == MIPI_CSI_LONG_PKT) stats.long_pkts++;
        else stats.short_pkts++;
        if (item.ecc_result.status == 2'd0) stats.ecc_ok++;
        else if (item.ecc_result.status == 2'd1) stats.ecc_corrected++;
        else stats.ecc_bad++;
        if (item.crc_ok) stats.crc_ok++; else stats.crc_bad++;
        `uvm_info("MIPI_CSI_RX_MONITOR", {"RX: ", item.convert2string()}, UVM_MEDIUM)
        // 完整性检查：自环中 ECC/CRC 必须无错
        if (item.ecc_result.status != 2'd0) begin
            `uvm_error("MIPI_CSI_RX_MONITOR", $sformatf("ECC error status=%0d on %s",
                item.ecc_result.status, item.convert2string()))
        end
        if (item.pkt_kind == MIPI_CSI_LONG_PKT && !item.crc_ok) begin
            `uvm_error("MIPI_CSI_RX_MONITOR", $sformatf("CRC error on %s (calc=0x%04h got=0x%04h)",
                item.convert2string(), item.crc_calc, item.crc))
        end
        ap.write(item);
    endtask

    task run_phase(uvm_phase phase);
        logic [7:0] bytes[];
        logic [15:0] words[];
        logic [15:0] lane_words[][];
        bit cap_ok;
        bit merge_ok;
        int unsigned l;
        forever begin
            if (cfg.access_mode == MIPI_CSI_PPI) begin
                // M4 PPI 通路（16-bit 字导向）：capture -> 合并 -> 解析
                cap_ok = 1'b1;
                ppi.capture_burst(lane_words, cap_ok);
                if (!cap_ok) begin
                    for (l = 0; l < ppi.lane_error.size(); l++) begin
                        if (ppi.lane_error[l] != MIPI_CSI_OK) begin
                            `uvm_error("MIPI_CSI_RX_MONITOR", $sformatf(
                                "PPI capture failed at lane %0d: lane_error=%s (0x%02h) synced=%0d",
                                l, ppi.lane_error[l].name(), ppi.lane_error[l], ppi.lane_synced[l]))
                        end
                    end
                end
                merge_ok = 1'b1;
                if (cfg.phy_type == MIPI_CSI_DPHY) begin
                    ppi.merge_dphy_bytes(lane_words, bytes, merge_ok);
                end else begin
                    ppi.merge_cphy_words(lane_words, words, merge_ok);
                    ppi.words_to_bytes(words, bytes);
                end
                if (!merge_ok) begin
                    `uvm_error("MIPI_CSI_RX_MONITOR",
                        "PPI merge failed (lane desync / unequal word counts)")
                end
                process_packet(bytes);
            end else if (cfg.en_phy && cfg.access_mode == MIPI_CSI_LANE && cfg.phy_type == MIPI_CSI_DPHY) begin
                dphy.capture_burst(bytes, cap_ok);
                if (!cap_ok) begin
                    `uvm_error("MIPI_CSI_RX_MONITOR",
                        "RX burst capture failed: lane desync / unequal lane byte counts / X-Z sample")
                end
                process_packet(bytes);
            end else begin
                @(cfg.vif.mon_cb);
            end
        end
    endtask
endclass
