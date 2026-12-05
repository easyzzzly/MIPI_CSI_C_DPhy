// ----------------------------------------------------------------------------
// tc_ppi_loopback_cphy.sv
// 用途：PPI HS 通路自环（C-PHY 16-bit word 导向）。env 路径：word 序列 -> item
//       -> driver（bytes->拼 16-bit word 按 word idx%lane 分发）-> ppi_tx（首字预载
//       + 按 ready 推进）-> phy_stub -> monitor ppi_rx（word 采样+合并->bytes）
//       -> parser -> checker 逐包匹配；同时本测试自建 ppi_rx 旁路采样（只读无冲突），
//       对 wire 上的 16-bit word 流逐 word 比对（不再做 2 字节拆分）。
// ----------------------------------------------------------------------------
// 单 item 序列：把测试构造好的 item 送进 sequencer
class mipi_csi_single_item_seq extends uvm_sequence#(mipi_csi_item);
    mipi_csi_item item;

    `uvm_object_utils(mipi_csi_single_item_seq)

    function new(string name = "mipi_csi_single_item_seq");
        super.new(name);
    endfunction

    task body();
        start_item(item);
        finish_item(item);
    endtask
endclass

class tc_ppi_loopback_cphy extends tc_base;
    `uvm_component_utils(tc_ppi_loopback_cphy)

    int unsigned num_words = 65;
    int unsigned check_count;
    int unsigned mismatch_count;
    bit cap_ok_rc;
    bit merge_ok_rc;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b0;                       // PPI 通路，不经线级引擎
        access_mode = MIPI_CSI_PPI;
        phy_type = MIPI_CSI_CPHY;
        check_count = 0;
        mismatch_count = 0;
        cap_ok_rc = 1'b1;
        merge_ok_rc = 1'b1;
    endfunction

    task run_phase(uvm_phase phase);
        virtual mipi_csi_tx_if tx_vif;
        virtual mipi_csi_rx_if rx_vif;
        mipi_csi_ppi_rx prx;
        mipi_csi_packetizer pktz;
        mipi_csi_cphy_word_seq wseq;
        mipi_csi_single_item_seq seq;
        mipi_csi_item item;
        logic [15:0] words[];
        logic [15:0] exp_words[];
        logic [15:0] rx_words[];
        logic [7:0] exp_bytes[];
        logic [15:0] rx_lane_words[][];
        bit cap_ok;
        bit merge_ok;
        int unsigned i;
        int unsigned nmin;

        phase.raise_objection(this);
        tx_vif = env.tx_agent.cfg.vif;
        rx_vif = env.rx_agent.cfg.vif;
        prx = new(rx_vif, lane_count);
        pktz = new();

        // 生成 65 个 word（64 region 全覆盖 + 边界）-> payload 130 字节（每 word LSB/MSB）
        wseq = mipi_csi_cphy_word_seq::type_id::create("wseq");
        wseq.num_words = num_words;
        wseq.gen_words(words);
        item = mipi_csi_item::type_id::create("ppi_cphy_item");
        item.pkt_kind = MIPI_CSI_LONG_PKT;
        item.vc = 4'd0;
        item.dt = DT_RAW8;
        item.wc = 16'(2 * words.size());
        item.payload = new[2 * words.size()];
        for (i = 0; i < words.size(); i++) begin
            item.payload[2*i]   = words[i][7:0];
            item.payload[2*i+1] = words[i][15:8];
        end

        // 期望 word 流：packetizer 打包后的完整字节流按 {b[2n+1], b[2n]} 拼 16-bit word
        //（与 driver PPI-CPHY 路径的打包方式一致）
        pktz.build(item, exp_bytes);
        exp_words = new[exp_bytes.size()/2];
        for (i = 0; i < exp_bytes.size()/2; i++) begin
            exp_words[i] = {exp_bytes[2*i+1], exp_bytes[2*i]};
        end

        // env 发送（driver PPI-CPHY：bytes->word->ppi_tx 16-bit 发送）
        // + 本测试自有 ppi_rx 旁路采样（只读，与 monitor 的采样互不冲突）
        seq = mipi_csi_single_item_seq::type_id::create("seq");
        seq.item = item;
        fork
            seq.start(env.tx_agent.sqr);
            prx.capture_burst(rx_lane_words, cap_ok);
        join
        cap_ok_rc = cap_ok;
        prx.merge_cphy_words(rx_lane_words, rx_words, merge_ok);
        merge_ok_rc = merge_ok;

        // 逐 word 比对（含字数检查）
        nmin = (exp_words.size() < rx_words.size()) ? exp_words.size() : rx_words.size();
        check_count++;
        if (rx_words.size() != exp_words.size()) begin
            mismatch_count++;
            `uvm_error("TC_PPI_CPHY", $sformatf(
                "word count mismatch: expected=%0d actual=%0d", exp_words.size(), rx_words.size()))
        end
        for (i = 0; i < nmin; i++) begin
            check_count++;
            if (rx_words[i] != exp_words[i]) begin
                mismatch_count++;
                `uvm_error("TC_PPI_CPHY", $sformatf(
                    "word[%0d] mismatch: expected=0x%04h actual=0x%04h", i, exp_words[i], rx_words[i]))
            end
        end

        // env checker：monitor 解析同一 wire 数据，逐包匹配（1 个长包）
        wait_checker_done(1);

        `uvm_info("TC_PPI_CPHY",
            $sformatf("checks=%0d mismatches=%0d (words=%0d payload_bytes=%0d)",
                check_count, mismatch_count, exp_words.size(), 2*words.size()), UVM_NONE)
        #100ns;
        phase.drop_objection(this);
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (mismatch_count != 0) begin
            `uvm_error("TC_PPI_CPHY",
                $sformatf("PPI C-PHY loopback had %0d word mismatches", mismatch_count))
        end
        if (!cap_ok_rc) begin
            `uvm_error("TC_PPI_CPHY", "ppi_rx capture_burst ok=0 (RxSyncHS missing?)")
        end
        if (!merge_ok_rc) begin
            `uvm_error("TC_PPI_CPHY", "ppi_rx merge_cphy_words ok=0 (unequal lane word counts)")
        end
    endfunction
endclass
