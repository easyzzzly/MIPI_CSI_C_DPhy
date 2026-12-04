class tc_spec_vectors extends tc_base;
    `uvm_component_utils(tc_spec_vectors)

    int unsigned mismatch_count;
    int unsigned check_count;

    `include "mipi_csi_golden_vectors.svh"

    function new(string name, uvm_component parent);
        super.new(name, parent);
        mismatch_count = 0;
        check_count = 0;
    endfunction

    task run_phase(uvm_phase phase);
        phase.raise_objection(this);

        golden_load();

        check_cphy_table30();
        check_cphy_mapper();
        check_cphy_demapper();
        check_cphy_state_lines();
        check_cphy_symbol_codec();
        check_crc16();
        check_ecc();
        check_packet_header();
        check_lane_helpers();

        report_summary();

        phase.drop_objection(this);
    endtask

    task check_cphy_table30();
        int unsigned group_check_count;
        int unsigned i;
        int unsigned k;
        logic [20:0] mapped;
        logic [20:0] demapped;
        logic [2:0] wire_state [0:6];
        logic [2:0] prev_state;
        logic legal;

        group_check_count = check_count;

        // Table 30 的 7 个 word 是连续 symbol 流，prev_state 必须跨 word 继承（初始 +x）
        prev_state = 3'd0;
        for (i = 0; i < g_t30_n; i++) begin
            mapped = mipi_csi_cphy_map_word(g_t30_word[i]);
            check_eq_bit(mapped, g_t30_sym[i], "CPHY_TABLE30", $sformatf("map[%0d]", i));

            for (k = 0; k < 7; k++) begin
                wire_state[k] = mipi_csi_cphy_encode_symbol(g_t30_sym[i][3*k +: 3], prev_state);
                check_eq_bit(wire_state[k], g_t30_st[i][k], "CPHY_TABLE30", $sformatf("encode[%0d][%0d]", i, k));
                prev_state = wire_state[k];
            end

            legal = 1'b0;
            demapped = mipi_csi_cphy_demap_word(g_t30_sym[i], legal);
            check_eq_bit(demapped, g_t30_word[i], "CPHY_TABLE30", $sformatf("demap[%0d]", i));
            check_eq_bit(legal, 1'b1, "CPHY_TABLE30", $sformatf("demap legal[%0d]", i));
        end

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("CPHY_TABLE30 checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_cphy_mapper();
        int unsigned group_check_count;
        int unsigned i;
        logic [20:0] mapped;

        group_check_count = check_count;

        for (i = 0; i < g_map_n; i++) begin
            mapped = mipi_csi_cphy_map_word(g_map_word[i]);
            check_eq_bit(mapped, g_map_sym[i], "CPHY_MAPPER", $sformatf("map[%0d]", i));
        end

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("CPHY_MAPPER checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_cphy_demapper();
        int unsigned group_check_count;
        int unsigned i;
        int unsigned w;
        logic [15:0] word;
        logic [20:0] symbols;
        logic [15:0] demapped;
        logic legal;

        group_check_count = check_count;

        for (i = 0; i < g_map_n; i++) begin
            legal = 1'b0;
            demapped = mipi_csi_cphy_demap_word(mipi_csi_cphy_map_word(g_map_word[i]), legal);
            check_eq_bit(demapped, g_map_word[i], "CPHY_DEMAPPER", $sformatf("round-trip[%0d]", i));
            check_eq_bit(legal, 1'b1, "CPHY_DEMAPPER", $sformatf("round-trip legal[%0d]", i));
        end

        for (w = 0; w < 65536; w++) begin
            word = w[15:0];
            symbols = mipi_csi_cphy_map_word(word);
            legal = 1'b0;
            demapped = mipi_csi_cphy_demap_word(symbols, legal);
            check_eq_bit(demapped, word, "CPHY_DEMAPPER", $sformatf("exhaustive[%0d]", w));
            check_eq_bit(legal, 1'b1, "CPHY_DEMAPPER", $sformatf("exhaustive legal[%0d]", w));
        end

        // s5 与 s6 同时为 flip 时 flip mask = 0x60，不是 Figure 19 的合法 region -> 非法
        symbols = 21'h120000;
        legal = 1'b1;
        demapped = mipi_csi_cphy_demap_word(symbols, legal);
        check_eq_bit(legal, 1'b0, "CPHY_DEMAPPER", "illegal flip mask 0x60");

        // flip 符号在 wire 上是 1xx（C-PHY Table 6），101/110/111 都按 flip 处理，必须合法
        symbols = 21'h000000;
        symbols[3*5 +: 3] = 3'b101;
        legal = 1'b0;
        demapped = mipi_csi_cphy_demap_word(symbols, legal);
        check_eq_bit(legal, 1'b1, "CPHY_DEMAPPER", "flip symbol 1xx must be legal");

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("CPHY_DEMAPPER checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_cphy_state_lines();
        int unsigned group_check_count;
        int unsigned i;
        logic [5:0] lines;
        logic [2:0] state;
        logic legal;

        group_check_count = check_count;

        for (i = 0; i < g_sl_n; i++) begin
            lines = mipi_csi_cphy_state_lines(g_sl_ws[i]);
            check_eq_bit(lines, g_sl_lines[i], "CPHY_STATE_LINES", $sformatf("lines[%0d]", i));

            legal = 1'b0;
            state = mipi_csi_cphy_lines_to_state(lines, legal);
            check_eq_bit(state, g_sl_ws[i], "CPHY_STATE_LINES", $sformatf("restore[%0d]", i));
            check_eq_bit(legal, 1'b1, "CPHY_STATE_LINES", $sformatf("restore legal[%0d]", i));
        end

        // 三条线处于相同电平，不对应有效的六边形成态。
        legal = 1'b1;
        state = mipi_csi_cphy_lines_to_state(6'b000000, legal);
        check_eq_bit(legal, 1'b0, "CPHY_STATE_LINES", "illegal equal low levels");
        check_eq_bit(state, 3'b000, "CPHY_STATE_LINES", "illegal state must be clear");

        legal = 1'b1;
        state = mipi_csi_cphy_lines_to_state(6'b111111, legal);
        check_eq_bit(legal, 1'b0, "CPHY_STATE_LINES", "illegal equal high levels");
        check_eq_bit(state, 3'b000, "CPHY_STATE_LINES", "illegal state must be clear");

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("CPHY_STATE_LINES checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_cphy_symbol_codec();
        int unsigned group_check_count;
        int unsigned i;
        logic [2:0] next_state;
        logic [2:0] decoded;

        group_check_count = check_count;

        for (i = 0; i < g_enc_n; i++) begin
            next_state = mipi_csi_cphy_encode_symbol(g_enc_sym[i], g_enc_prev[i]);
            check_eq_bit(next_state, g_enc_next[i], "CPHY_SYMBOL_CODEC", $sformatf("encode[%0d]", i));

            decoded = mipi_csi_cphy_decode_symbol(g_enc_prev[i], g_enc_next[i]);
            if (g_enc_sym[i] <= 3'd3) begin
                check_eq_bit(decoded, g_enc_sym[i], "CPHY_SYMBOL_CODEC", $sformatf("decode data[%0d]", i));
            end
            else begin
                check_eq_bit(decoded[2], 1'b1, "CPHY_SYMBOL_CODEC", $sformatf("decode flip[%0d]", i));
            end
        end

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("CPHY_SYMBOL_CODEC checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_crc16();
        int unsigned group_check_count;
        int unsigned i;
        int unsigned j;
        logic [7:0] d[];
        logic [15:0] actual;

        group_check_count = check_count;

        for (i = 0; i < g_crc_n; i++) begin
            d = new[g_crc_len[i]];
            for (j = 0; j < g_crc_len[i]; j++) begin
                d[j] = g_crc_data[i][j];
            end

            actual = mipi_csi_crc16(d);
            check_eq_bit(actual, g_crc_exp[i], "CRC16", $sformatf("crc[%0d]", i));
        end

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("CRC16 checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_ecc();
        int unsigned group_check_count;
        int unsigned i;
        mipi_csi_ecc_result_t result;
        logic [5:0] generated_ecc;

        group_check_count = check_count;

        for (i = 0; i < g_ecc_n; i++) begin
            result = mipi_csi_ecc_check(g_ecc_di[i],
                                        g_ecc_wc[i],
                                        g_ecc_vcx[i],
                                        g_ecc_recv[i]);

            check_eq_bit(result.status, g_ecc_status[i], "ECC", $sformatf("status[%0d]", i));
            check_eq_bit(result.di, g_ecc_di_exp[i], "ECC", $sformatf("di[%0d]", i));
            check_eq_bit(result.wc, g_ecc_wc_exp[i], "ECC", $sformatf("wc[%0d]", i));
            check_eq_bit(result.vcx, g_ecc_vcx_exp[i], "ECC", $sformatf("vcx[%0d]", i));

            if (result.status == 2'd0) begin
                generated_ecc = mipi_csi_ecc_gen(g_ecc_di_exp[i],
                                                g_ecc_wc_exp[i],
                                                g_ecc_vcx_exp[i]);
                check_eq_bit(generated_ecc, g_ecc_recv[i], "ECC", $sformatf("generated ecc[%0d]", i));
            end
        end

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("ECC checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_packet_header();
        int unsigned group_check_count;
        int unsigned vc;
        int unsigned dt_index;
        int unsigned wc_index;
        logic [5:0] dt_values [0:4];
        logic [15:0] wc_values [0:3];
        logic [31:0] header;
        logic [5:0] expected_ecc;
        logic [7:0] di;

        group_check_count = check_count;

        dt_values[0] = 6'h00;
        dt_values[1] = 6'h01;
        dt_values[2] = 6'h02;
        dt_values[3] = 6'h2B;
        dt_values[4] = 6'h24;

        wc_values[0] = 16'h0000;
        wc_values[1] = 16'h0001;
        wc_values[2] = 16'h01F0;
        wc_values[3] = 16'hFFFF;

        for (vc = 0; vc < 16; vc++) begin
            for (dt_index = 0; dt_index < 5; dt_index++) begin
                for (wc_index = 0; wc_index < 4; wc_index++) begin
                    di = {vc[1:0], dt_values[dt_index]};
                    expected_ecc = mipi_csi_ecc_gen(di,
                                                    wc_values[wc_index],
                                                    vc[3:2]);
                    header = mipi_csi_build_pheader_dphy(vc[3:0],
                                                         dt_values[dt_index],
                                                         wc_values[wc_index]);

                    check_eq_bit(header[7:0], di,
                                 "PACKET_HEADER",
                                 $sformatf("DI vc=%0d dt=%02h wc=%04h", vc, dt_values[dt_index], wc_values[wc_index]));
                    check_eq_bit(header[15:8], wc_values[wc_index][7:0],
                                 "PACKET_HEADER",
                                 $sformatf("WC low vc=%0d dt=%02h wc=%04h", vc, dt_values[dt_index], wc_values[wc_index]));
                    check_eq_bit(header[23:16], wc_values[wc_index][15:8],
                                 "PACKET_HEADER",
                                 $sformatf("WC high vc=%0d dt=%02h wc=%04h", vc, dt_values[dt_index], wc_values[wc_index]));
                    check_eq_bit(header[29:24], expected_ecc,
                                 "PACKET_HEADER",
                                 $sformatf("ECC vc=%0d dt=%02h wc=%04h", vc, dt_values[dt_index], wc_values[wc_index]));
                    check_eq_bit(header[31:30], vc[3:2],
                                 "PACKET_HEADER",
                                 $sformatf("VCX vc=%0d dt=%02h wc=%04h", vc, dt_values[dt_index], wc_values[wc_index]));
                end
            end
        end

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("PACKET_HEADER checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_lane_helpers();
        int unsigned group_check_count;
        int unsigned i;
        int unsigned wc;
        int unsigned lanes;
        logic [15:0] actual_word;
        int unsigned expected_filler_count;

        group_check_count = check_count;

        for (i = 0; i < 16; i++) begin
            check_eq_bit(mipi_csi_dphy_lane_of_byte(i, 4), i % 4,
                         "LANE_HELPERS", $sformatf("dphy lane[%0d]", i));
        end

        actual_word = mipi_csi_cphy_make_word(8'hA5, 8'h3C);
        check_eq_bit(actual_word, 16'h3CA5, "LANE_HELPERS", "make_word");

        for (wc = 0; wc <= 12; wc++) begin
            for (lanes = 1; lanes <= 3; lanes++) begin
                // independent recompute of CSI-2 v4.0.1 9.1.1 filler count
                expected_filler_count = (wc % 2)
                    + ((lanes - (((wc + 2 + (wc % 2)) / 2) % lanes)) % lanes) * 2;
                check_eq_bit(mipi_csi_cphy_filler(wc, lanes), expected_filler_count,
                             "LANE_HELPERS", $sformatf("filler wc=%0d lanes=%0d", wc, lanes));
            end
        end

        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("LANE_HELPERS checks=%0d", check_count - group_check_count),
                 UVM_LOW);
    endtask

    task check_eq_bit(input logic [31:0] actual,
                     input logic [31:0] expected,
                     input string group,
                     input string context);
        check_count++;
        if (actual !== expected) begin
            mismatch_count++;
            if (mismatch_count < 20) begin
                `uvm_error("TC_SPEC_VECTORS",
                          $sformatf("%s %s mismatch: actual=0x%08h expected=0x%08h",
                                   group, context, actual, expected));
            end
        end
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);

        if (mismatch_count != 0) begin
            `uvm_error("TC_SPEC_VECTORS",
                      $sformatf("Specification vector checks failed: checks=%0d mismatches=%0d",
                               check_count, mismatch_count));
        end
    endfunction

    function void report_summary();
        `uvm_info("TC_SPEC_VECTORS",
                 $sformatf("checks=%0d mismatches=%0d", check_count, mismatch_count),
                 UVM_LOW);
    endfunction
endclass
