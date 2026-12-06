class mipi_csi_tx_driver extends uvm_driver#(mipi_csi_item);
    mipi_csi_tx_config cfg;
    uvm_analysis_port#(mipi_csi_item) accepted_ap;
    uvm_analysis_port#(mipi_csi_item) wire_ap;
    mipi_csi_packetizer pktz;
    mipi_csi_lane_map lmap;
    mipi_csi_dphy_tx dphy;
    mipi_csi_ppi_tx ppi;
    mipi_csi_stats stats;

    `uvm_component_utils(mipi_csi_tx_driver)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        accepted_ap = new("accepted_ap", this);
        wire_ap = new("wire_ap", this);
        pktz = new();
        lmap = new();
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_tx_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("MIPI_CSI_TX_DRIVER", "Missing TX configuration")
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
            `uvm_fatal("MIPI_CSI_TX_DRIVER",
                "Unsupported combo: access_mode=LANE + phy_type=CPHY + en_phy=1 (C-PHY line engines not in agent yet)")
        end
        if (cfg.en_phy) begin
            dphy = new(cfg.vif, cfg.ui_ps, cfg.lane_count);
        end
        if (cfg.access_mode == MIPI_CSI_PPI) begin
            ppi = new(cfg.vif, cfg.lane_count);
        end
    endfunction

    task run_phase(uvm_phase phase);
        logic [7:0] bytes[];
        logic [7:0] lane_bytes[][];
        logic [15:0] lane_words[][];
        forever begin
            seq_item_port.get_next_item(req);
            stats.tx_items++;
            // 事务标注（M5P1）：携带本 agent 的 phy/access 标签，PPI/CPHY 用例的
            // expected（RM clone）不再靠枚举默认值巧合
            req.phy_type = cfg.phy_type;
            req.access_mode = cfg.access_mode;
            `uvm_info("MIPI_CSI_TX_DRIVER", {"TX: ", req.convert2string()}, UVM_MEDIUM)
            if (cfg.access_mode == MIPI_CSI_PPI
                || (cfg.en_phy && cfg.access_mode == MIPI_CSI_LANE && cfg.phy_type == MIPI_CSI_DPHY)) begin
                // 先打包再发 accepted_ap：出去的 item 已含 ecc/crc/header（RM 独立重算交叉校验）
                pktz.build(req, bytes);
                // M5 Phase1：包级注入（CRC/ECC/WC）。只改 bytes、不碰 item——
                // RM 期望不受影响，checker 端可抓到 mismatch
                mipi_csi_inject_packet(cfg.err_inject, bytes);
            end
            accepted_ap.write(req);
            if (cfg.access_mode == MIPI_CSI_PPI) begin
                // M4 PPI 通路（16-bit 字导向）：
                // D-PHY：字节流按 idx%lane 分发、每字节装 word 低 8 位；
                // C-PHY：字节流拼 16-bit word（{b[2n+1],b[2n]}，奇数补 0）按 word idx%lane 分发
                if (cfg.phy_type == MIPI_CSI_DPHY) begin
                    ppi.bytes_to_lane_words_dphy(bytes, cfg.lane_count, lane_words);
                end else begin
                    ppi.bytes_to_lane_words_cphy(bytes, cfg.lane_count, lane_words);
                end
                ppi.send_packet(lane_words);
                wire_ap.write(req);
            end else if (cfg.en_phy && cfg.access_mode == MIPI_CSI_LANE && cfg.phy_type == MIPI_CSI_DPHY) begin
                lmap.distribute_dphy(bytes, cfg.lane_count, lane_bytes);
                dphy.send_packet(lane_bytes);
                wire_ap.write(req);
            end
            seq_item_port.item_done();
        end
    endtask
endclass
