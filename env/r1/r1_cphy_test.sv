`timescale 1ps/1ps
// Standalone top: compile after r1_cphy.sv with +define+R1_N=1, 2 or 3.
module r1_cphy_test;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_cphy_pkg::*;
    import mipi_csi_common_pkg::*;
    logic rst_n = 1;
    r1_cphy_if pins(rst_n);
    r1_cphy_port src = new(), mon = new();
    r1_diag d;
    r1_burst packet;
    // Independent, frozen tools/golden/mipi_ref/cphy.py states, with S1
    // inserted after the first three Table 30 words.
    string vectors[3] = '{
        "03412503412503412503412503412503412501010121531531315040425102425454541302414153214534120501301404323232323232323",
        "25034125034125034125034125034125034123232343153153531202041324041010103524030315430150342123523020545454545454545",
        "41250341250341250341250341250341250345454505315315153424203540203232325140252531052312504345145242101010101010101"};
    logic [5:0] levels[6] = '{6'h21,6'h09,6'h18,6'h12,6'h06,6'h24};
    logic [15:0] words[7] = '{16'h0001,16'h08c2,16'h72ac,16'h37a6,16'he450,16'had3f,16'h6496};

    function automatic void check_map();
        int word_id;
        logic legal;
        logic [2:0] next_state, sym;
        // Enumerate regions by number and position of Flips, then enumerate
        // the base-4 digits at the remaining positions, least significant first.
        for (int n = 0; n <= 2; n++)
            for (int a = 0; a < (n ? 7 : 1); a++)
                for (int b = a+1; b < (n == 2 ? 7 : a+2); b++) begin
                    if (n == 2 && a == 5) continue;
                    for (int value = 0; value < (1 << (14-2*n)); value++) begin
                        logic [20:0] expected;
                        int v = value;
                        for (int k = 0; k < 7; k++) begin
                            if ((n && k == a) || (n == 2 && k == b)) expected[3*k+:3] = 4;
                            else begin
                                expected[3*k+:3] = v % 4;
                                v /= 4;
                            end
                        end
                        if (mipi_csi_cphy_map_word(word_id) !== expected) $fatal(1,"map %h",word_id);
                        if (mipi_csi_cphy_demap_word(expected,legal) !== word_id || !legal)
                            $fatal(1,"demap %h",word_id);
                        word_id++;
                    end
                end
        if (word_id != 65536) $fatal(1,"word count");
        for (int p = 0; p < 6; p++)
            for (int s = 0; s < 5; s++) begin
                next_state = s == 4 ? p^1 : ((p/2 + (s<2 ? 2 : 1))%3)*2 + (p[0]^s[0]);
                if (mipi_csi_cphy_encode_symbol(s,p) !== next_state) $fatal(1,"encode %d %d",p,s);
                sym = mipi_csi_cphy_decode_symbol(p,next_state);
                if ((sym[2] ? 4 : sym) !== s) $fatal(1,"decode %d %d",p,s);
            end
    endfunction

    task automatic check_pins();
        wait (pins.abc[0] === REQ);
        wait (pins.abc[0] === PREP);
        wait (pins.abc[0] !== PREP);
        #(src.cfg.ui_ps/2);
        for (int i = 0; i < vectors[0].len(); i++) begin
            for (int lane = 0; lane < `R1_N; lane++)
                if (pins.abc[lane] !== levels[vectors[lane][i]-48]) $fatal(1,"Trio=%0d UI=%0d",lane,i);
            #(src.cfg.ui_ps);
        end
        if (pins.abc !== {`R1_N{STOP}}) $fatal(1,"missing STOP");
    endtask

    task automatic run_one(input string fault="", expected="", bit probe=0, bit initialize=0);
        r1_burst got;
        int errors;
        int before_count = d.counts.exists(expected) ? d.counts[expected] : 0;
        src.cfg.fault = fault;
        src.cfg.fault_lane = `R1_N-1;
        src.cfg.fault_index = 0;
        foreach (d.counts[id]) errors -= d.counts[id];
        if (expected.len()) d.set_report_id_action(expected,UVM_NO_ACTION);
        fork
            mon.capture(got);
            if (probe) check_pins();
            begin
                #1;
                if (initialize) src.init_source();
                if (src.cfg.dut_dir == R1_DUT_TX) src.send(null);
                else src.send(packet);
            end
        join
        foreach (d.counts[id]) errors += d.counts[id];
        if (expected.len()) begin
            if (errors != 1 || d.counts[expected] != before_count+1)
                $fatal(1,"%s expected %s errors=%0d",fault,expected,errors);
            if (fault == "c_illegal" && !got.lanes[`R1_N-1][0].invalid) $fatal(1,"illegal accepted");
            if (fault == "c_fragment" && (!got.lanes[`R1_N-1][0].invalid ||
                got.lanes[`R1_N-1][4].data !== words[3])) $fatal(1,"failed realignment");
        end else begin
            if (errors || got.end_ps <= got.start_ps) $fatal(1,"bad burst");
            for (int i = 0; i < `R1_N; i++) begin
                if (got.lanes[i].size() != 8) $fatal(1,"token count");
                for (int j = 0; j < 8; j++) begin
                    r1_token t = got.lanes[i][j];
                    if (t.sync != (j == 3) || t.invalid || t.beat != j ||
                        t.time_ps != got.start_ps+50000+src.prepare_ps+(src.cfg.prebegin_ui+14+7*(j+1))*src.cfg.ui_ps ||
                        (t.sync ? t.sync_type !== 3 : t.data !== words[j-(j>3)]))
                        $fatal(1,"Trio=%0d token=%0d",i,j);
                end
            end
        end
    endtask

    task automatic recover(input string fault, expected);
        run_one(fault,expected);
        run_one();
    endtask

    initial begin
        int fd;
        check_map();
        d = new("d",null);
        packet = new();
        src.vif = pins;
        mon.vif = pins;
        src.diag = d;
        mon.diag = d;
        src.cfg = new();
        src.cfg.phy = R1_C;
        src.cfg.access_mode = R1_PINS;
        src.cfg.w = 0;
        src.cfg.n = `R1_N;
        src.cfg.init_ps = 120000;
        mon.cfg = src.cfg.observer_config();
        for (int i = 0; i < `R1_N; i++) begin
            src.reference_state[i] = i*2;
            foreach (words[j]) begin
                if (j == 3) packet.add(i,0,1);
                packet.add(i,words[j]);
            end
        end
        src.replay_path = "r1_cphy_test.vec";
        fd = $fopen(src.replay_path,"w");
        repeat (3) for (int i = 0; i < `R1_N; i++) $fdisplay(fd,"%s",vectors[i]);
        $fclose(fd);
        for (int direction = 0; direction < 2; direction++) begin
            src.cfg.dut_dir = direction ? R1_DUT_RX : R1_DUT_TX;
            run_one("","",1,1);
            run_one("c_hold","CPHY_NO_TRANSITION");
            run_one();
            if (!direction) src.close_source();
        end
        recover("c_level","CPHY_LEVEL");
        recover("c_illegal","CPHY_CODE");
        recover("c_preend","CPHY_PREAMBLE");
        recover("c_s0_soft","CPHY_S0_SOFT");
        recover("c_s0_bad","CPHY_S0_LOST");
        recover("c_s1_type","CPHY_S1_TYPE");
        recover("c_s1_missing","CPHY_S1_MISSING");
        recover("c_s1_repeat","CPHY_S1_REPEAT");
        recover("c_fragment","CPHY_ALIGNMENT");
        recover("c_no_post","CPHY_POST");
        recover("c_prepare","CPHY_PREPARE");
        recover("c_early","CPHY_INTERVAL");
        recover("c_late","CPHY_INTERVAL");
        recover("c_no_hs","CPHY_NO_HS");
        recover("c_request","CPHY_REQUEST");
        if (`R1_N > 1) recover("c_missing","CPHY_MISSING_TRIO");
        fork
            begin
                r1_burst after_reset;
                mon.capture(after_reset);
                if (after_reset.lanes[0].size() != 8 || after_reset.start_ps < 120000 ||
                    after_reset.lanes[0][0].data !== words[0]) $fatal(1,"reset leak");
            end
            begin
                src.cfg.fault = "";
                #1;
                src.send(packet);
                wait(rst_n);
                src.init_source();
                src.send(packet);
            end
            begin
                #160000;
                rst_n = 0;
                #5000;
                rst_n = 1;
            end
        join
        for (int n = 7; n <= 28; n *= 2) begin
            src.prepare_ps = n == 7 ? 38000 : 95000;
            mon.settle_ui = n-1;
            mon.cfg.ui_ps = 2000;
            src.cfg.ui_ps = 2000;
            mon.cfg.prebegin_ui = n;
            src.cfg.prebegin_ui = n;
            mon.cfg.post_ui = n;
            src.cfg.post_ui = n;
            run_one();
        end
        src.cfg.post_ui = 14;
        mon.cfg.post_ui = 14;
        if (`R1_N == 1 && $test$plusargs("LONG")) begin
            r1_burst got;
            int errors;
            foreach (d.counts[id]) errors -= d.counts[id];
            for (int i = 1; i < 32769; i++) packet.add(0,i);
            fork
                mon.capture(got);
                begin #1; src.send(packet); end
            join
            foreach (d.counts[id]) errors += d.counts[id];
            if (errors || got.lanes[0].size() != 32776 || got.lanes[0][$].data !== 16'h8000)
                $fatal(1,"long burst");
            repeat (32768) void'(packet.lanes[0].pop_back());
        end
        mon.check_path = src.replay_path;
        run_one();
        src.reference_state[0] = 1;
        run_one("","CPHY_VECTOR");
        src.reference_state[0] = 0;
        run_one();
        src.close_source();
        $display("R1_CPHY_PASS N=%0d",`R1_N);
        $finish;
    end
    initial #500000000 $fatal(1,"C-PHY test timed out");
endmodule
