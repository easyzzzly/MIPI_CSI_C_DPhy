class mipi_csi_tx_driver extends uvm_driver#(mipi_csi_item);
    mipi_csi_tx_config cfg;
    uvm_analysis_port#(mipi_csi_item) accepted_ap;
    uvm_analysis_port#(mipi_csi_item) wire_ap;
    mipi_csi_packetizer pktz;
    mipi_csi_lane_map lmap;
    mipi_csi_dphy_tx dphy;
    mipi_csi_stats stats;

    `uvm_component_utils(mipi_csi_tx_driver)

    function new(string name, uvm_component parent);
        super.new(name, parent);
        accepted_ap = new("accepted_ap", this);
        wire_ap = new("wire_ap", this);
        pktz = new();
        lmap = new();
        stats = mipi_csi_stats::type_id::create("stats");
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(mipi_csi_tx_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("MIPI_CSI_TX_DRIVER", "Missing TX configuration")
        end
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        super.end_of_elaboration_phase(phase);
        if (cfg.en_phy) begin
            dphy = new(cfg.vif, cfg.ui_ps, cfg.lane_count);
        end
    endfunction

    task run_phase(uvm_phase phase);
        logic [7:0] bytes[];
        logic [7:0] lane_bytes[][];
        forever begin
            seq_item_port.get_next_item(req);
            stats.tx_items++;
            `uvm_info("MIPI_CSI_TX_DRIVER", {"TX: ", req.convert2string()}, UVM_MEDIUM)
            if (cfg.en_phy && cfg.access_mode == MIPI_CSI_LANE && cfg.phy_type == MIPI_CSI_DPHY) begin
                // 先打包再发 accepted_ap：出去的 item 已含 ecc/crc/header（RM 独立重算交叉校验）
                pktz.build(req, bytes);
            end
            accepted_ap.write(req);
            if (cfg.en_phy && cfg.access_mode == MIPI_CSI_LANE && cfg.phy_type == MIPI_CSI_DPHY) begin
                lmap.distribute_dphy(bytes, cfg.lane_count, lane_bytes);
                dphy.send_packet(lane_bytes);
                wire_ap.write(req);
            end
            seq_item_port.item_done();
        end
    endtask
endclass
