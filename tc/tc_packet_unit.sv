// ----------------------------------------------------------------------------
// tc_packet_unit.sv
// 用途：CSI-2 包级单元自检。packetizer.build -> parser.parse 直接 round-trip
//       （不经 PHY 线级，en_phy=0 纯算法路径，不动 env）。
// 覆盖：短包 DT = FS/FE/LS/LE + 0x08~0x0F（Generic Short 1~8，含 dt_is_short 新判定）；
//       长包 DT = RAW8/RGB888/YUV422_8/EMBEDDED8；vc ∈ {0,5,15}；长包 wc ∈ {1,2,16,255}。
// 说明：短包 wc 是 16-bit Data 字段（不是长度），payload 必须 new[0]；
//       长包 wc == payload.size()，payload[j] = (i*7+j)&8'hff 确定性填充。
// ----------------------------------------------------------------------------
class tc_packet_unit extends tc_base;
    `uvm_component_utils(tc_packet_unit)

    int unsigned check_count;
    int unsigned mismatch_count;

    mipi_csi_packetizer pktz;
    mipi_csi_parser     parser;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b0;        // 纯算法路径
        check_count = 0;
        mismatch_count = 0;
        pktz = new();
        parser = new();
    endfunction

    // 单点比较：失败记 mismatch 并打印字段/期望/实际
    function automatic void chk(bit ok, string field, string exp, string act, string tag);
        check_count++;
        if (!ok) begin
            mismatch_count++;
            `uvm_error("TC_PACKET_UNIT",
                $sformatf("[%s] %s mismatch: expected=%s actual=%s", tag, field, exp, act))
        end
    endfunction

    // 单用例 round-trip：build -> parse -> 全字段比对
    function automatic void roundtrip(mipi_csi_item item, string tag);
        mipi_csi_item parsed;
        logic [7:0] bytes[];
        int unsigned j;

        pktz.build(item, bytes);
        parser.parse(bytes, parsed);

        chk(parsed.vc == item.vc, "vc",
            $sformatf("%0d", item.vc), $sformatf("%0d", parsed.vc), tag);
        chk(parsed.dt == item.dt, "dt",
            $sformatf("0x%02h", item.dt), $sformatf("0x%02h", parsed.dt), tag);
        chk(parsed.pkt_kind == item.pkt_kind, "pkt_kind",
            item.pkt_kind.name(), parsed.pkt_kind.name(), tag);
        chk(parsed.wc == item.wc, "wc",
            $sformatf("%0d", item.wc), $sformatf("%0d", parsed.wc), tag);
        chk(parsed.payload.size() == item.payload.size(), "payload.size",
            $sformatf("%0d", item.payload.size()), $sformatf("%0d", parsed.payload.size()), tag);
        for (j = 0; j < item.payload.size(); j++) begin
            chk(parsed.payload[j] == item.payload[j], $sformatf("payload[%0d]", j),
                $sformatf("0x%02h", item.payload[j]), $sformatf("0x%02h", parsed.payload[j]), tag);
        end
        chk(parsed.ecc_result.status == 2'd0, "ecc_result.status",
            "0", $sformatf("%0d", parsed.ecc_result.status), tag);
        // 短包无 CRC（parser 恒置 1），长包 CRC 必须校验通过：两者都断言 ==1
        chk(parsed.crc_ok == 1'b1, "crc_ok", "1", $sformatf("%0d", parsed.crc_ok), tag);
    endfunction

    task run_phase(uvm_phase phase);
        logic [5:0]     short_dts[12];
        logic [5:0]     long_dts[4];
        int unsigned    vcs[3];
        int unsigned    wcs[4];
        mipi_csi_item   item;
        int unsigned    i, v, w, j;

        phase.raise_objection(this);

        short_dts = '{DT_FRAME_START, DT_FRAME_END, DT_LINE_START, DT_LINE_END,
                      6'h08, 6'h09, 6'h0A, 6'h0B, 6'h0C, 6'h0D, 6'h0E, 6'h0F};
        long_dts  = '{DT_RAW8, DT_RGB888, DT_YUV422_8, DT_EMBEDDED8};
        vcs = '{0, 5, 15};
        wcs = '{1, 2, 16, 255};

        // ---- 短包：12 DT x 3 vc ----
        for (i = 0; i < 12; i++) begin
            for (v = 0; v < 3; v++) begin
                item = mipi_csi_item::type_id::create($sformatf("short_dt%0h_vc%0d", short_dts[i], vcs[v]));
                item.pkt_kind = MIPI_CSI_SHORT_PKT;
                item.dt = short_dts[i];
                item.vc = 4'(vcs[v]);
                // 短包 wc = 16-bit Data 字段（非长度）；vc=15 时溢出截断为位型，属预期
                item.wc = 16'(vcs[v] * 16'h1000 + 16'hA5A5);
                item.payload = new[0];
                roundtrip(item, $sformatf("short dt=0x%02h vc=%0d", short_dts[i], vcs[v]));
            end
        end

        // ---- 长包：4 DT x 3 vc x 4 wc，wc==payload.size() ----
        for (i = 0; i < 4; i++) begin
            for (v = 0; v < 3; v++) begin
                for (w = 0; w < 4; w++) begin
                    item = mipi_csi_item::type_id::create(
                        $sformatf("long_dt%0h_vc%0d_wc%0d", long_dts[i], vcs[v], wcs[w]));
                    item.pkt_kind = MIPI_CSI_LONG_PKT;
                    item.dt = long_dts[i];
                    item.vc = 4'(vcs[v]);
                    item.wc = 16'(wcs[w]);
                    item.payload = new[wcs[w]];
                    for (j = 0; j < wcs[w]; j++) item.payload[j] = (i * 7 + j) & 8'hff;
                    roundtrip(item, $sformatf("long dt=0x%02h vc=%0d wc=%0d", long_dts[i], vcs[v], wcs[w]));
                end
            end
        end

        `uvm_info("TC_PACKET_UNIT",
            $sformatf("checks=%0d mismatches=%0d", check_count, mismatch_count), UVM_NONE)
        phase.drop_objection(this);
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (mismatch_count != 0) begin
            `uvm_error("TC_PACKET_UNIT",
                $sformatf("Packet unit round-trip had %0d mismatches", mismatch_count))
        end
    endfunction
endclass
