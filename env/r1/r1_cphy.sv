`timescale 1ps/1ps

interface r1_cphy_if(input logic rst_n);
    // Each Trio is {A,B,C}, 2 bits per wire: low=0, mid=1, high=2.
    logic [`R1_N-1:0][5:0] abc;
endinterface

package r1_cphy_pkg;
    import r1_types_pkg::*;
    import mipi_csi_common_pkg::*;

    localparam logic [5:0] STOP = 6'b10_10_10, REQ = 6'b00_00_10, PREP = 0;
    localparam logic [20:0] POST = {7{3'd4}};
    typedef logic [2:0] state_q[$];

    class r1_cphy_port extends r1_port;
        virtual r1_cphy_if vif;
        string replay_path, check_path;
        logic [2:0] reference_state[`R1_N] = '{default:0};
        int unsigned settle_ui = 6;
        int unsigned prepare_ps = 60000;
        local int replay_fd, check_fd;
        local state_q expected[`R1_N];
        local bit mismatch[`R1_N];
        local longint unsigned idle_since[`R1_N];
        local bit initialized;

        virtual task wait_abort();
            wait (vif.rst_n === 1'b1);
            wait (vif.rst_n !== 1'b1);
        endtask

        virtual function void check_config();
            if (cfg == null || diag == null || vif == null)
                $fatal(1,"C-PHY binding missing");
            if (cfg.n != `R1_N || cfg.phy != R1_C || cfg.access_mode != R1_PINS ||
                cfg.invalid_reason() != "" || settle_ui >= cfg.prebegin_ui)
                $fatal(1,"C-PHY profile mismatch: n=%0d pre=%0d settle=%0d %s",
                       cfg.n,cfg.prebegin_ui,settle_ui,cfg.invalid_reason());
        endfunction

        local function time burst_limit();
            // Include reference, S0, both headers, S1 and ceil((65535+2)/2)
            // words on one Trio. Never derive the watchdog from observed WC.
            return 400000 + (cfg.prebegin_ui+15+7*(7+32769)+cfg.post_ui)*cfg.ui_ps;
        endfunction

        virtual task init_source();
            check_config();
            if (cfg.dut_dir == R1_DUT_TX) begin
                if (replay_fd) $fclose(replay_fd);
                if (!replay_path.len()) void'($value$plusargs("R1_CPHY_FILE=%s", replay_path));
                replay_fd = $fopen(replay_path, "r");
                if (!replay_fd) $fatal(1, "Cannot open C-PHY replay: %s", replay_path);
            end
            vif.abc = {`R1_N{STOP}};
            fork
                begin
                    fork
                        #(cfg.init_ps);
                        wait(vif.rst_n !== 1'b1);
                    join_any
                    disable fork;
                end
            join
        endtask

        virtual task close_source();
            if (replay_fd) $fclose(replay_fd);
            replay_fd = 0;
            vif.abc = {`R1_N{STOP}};
        endtask

        // One whitespace-delimited string per Trio, in burst-major order.
        // Include the reference and all HS states through Post, never LP.
        local function void read_states(input int fd, ref state_q q);
            string line;
            q.delete();
            if ($fscanf(fd, "%s", line) != 1) $fatal(1, "C-PHY vector exhausted");
            for (int i = 0; i < line.len(); i++) begin
                if (!(line[i] inside {["0":"5"]})) $fatal(1, "Bad C-PHY replay state at %0d", i);
                q.push_back(line[i] - 48);
            end
        endfunction

        local function void check_state(input int lane, int ui, logic [2:0] observed_state);
            if (check_fd && !mismatch[lane] &&
                (ui >= expected[lane].size() || observed_state !== expected[lane][ui])) begin
                mismatch[lane] = 1;
                diag.fail("CPHY_VECTOR",lane,$sformatf("ui=%0d expected=%0d observed=%0d length=%0d",
                          ui,ui < expected[lane].size() ? expected[lane][ui] : 'x,
                          observed_state,expected[lane].size()));
            end
        endfunction

        local function void append_symbol(ref state_q q, input logic [2:0] s);
            q.push_back(mipi_csi_cphy_encode_symbol(s, q[$]));
        endfunction

        local function void encode(input r1_burst b, int lane, ref state_q q);
            q.push_back(reference_state[lane]);
            repeat (cfg.prebegin_ui + 7) append_symbol(q, 3);
            append_symbol(q, 3);
            repeat (5) append_symbol(q, 4);
            append_symbol(q, 3);
            for (int j = 0; j < b.lanes[lane].size(); j++) begin
                r1_token t = b.lanes[lane][j];
                logic [20:0] group_bits = t.sync ? {3'd3,{5{3'd4}},t.sync_type} :
                                                   mipi_csi_cphy_map_word(t.data);
                for (int k = 0; k < 7; k++) append_symbol(q, group_bits[3*k+:3]);
            end
            repeat (cfg.post_ui) append_symbol(q, 4);
        endfunction

        // Replace a control/data group while preserving all subsequent transitions.
        local function void replace_group(ref state_q q, input int pos, count,
                                           input logic [20:0] group_bits, int length);
            state_q tail;
            for (int i = pos + count; i < q.size(); i++)
                tail.push_back(mipi_csi_cphy_decode_symbol(q[i-1], q[i]));
            while (q.size() > pos) void'(q.pop_back());
            for (int i = 0; i < length; i++) append_symbol(q, group_bits[3*i+:3]);
            foreach (tail[i]) append_symbol(q, tail[i]);
        endfunction

        local task drive(input int lane, state_q q);
            int s0 = 1 + cfg.prebegin_ui + 7;
            int body = s0 + 7;
            int s1 = body + 21;
            int limit = q.size() - cfg.post_ui;
            int target = body + cfg.fault_index;
            int prep_ps = prepare_ps;
            string f = lane == cfg.fault_lane ? cfg.fault : "";
            bit applied;
            if (f == "c_missing" && `R1_N > 1) begin
                diag.hit(f,lane,"LP-111");
                return;
            end
            vif.abc[lane] = REQ;
            if (f == "c_request") begin
                diag.hit(f,lane,"request_ps=49000");
                #49000;
            end else #50000;
            vif.abc[lane] = PREP;
            if (f == "c_prepare") prep_ps = 37000;
            #(prep_ps);
            if (f.len()) begin
                applied = 1;
                case (f)
                    "c_prepare": ;
                    "c_no_hs": q.delete();
                    "c_no_post": repeat (cfg.post_ui) void'(q.pop_back());
                    "c_preend": replace_group(q, s0-1, 1, 0, 0);
                    "c_s0_soft": replace_group(q, s0, 1, 2, 1);
                    "c_s0_bad": replace_group(q, s0+1, 1, 3, 1);
                    "c_s1_type": replace_group(q, s1, 1, 2, 1);
                    "c_s1_missing": replace_group(q, s1, 7, 0, 0);
                    "c_s1_repeat": replace_group(q, s1, 0, {3'd3,{5{3'd4}},3'd3}, 7);
                    "c_fragment": replace_group(q, s1, 0, 0, 2);
                    "c_illegal": begin
                        if (cfg.fault_index < (limit-body)/7 && cfg.fault_index != 3)
                            replace_group(q, body + 7*cfg.fault_index, 7, {3'd4,3'd4,15'd0}, 7);
                        else applied = 0;
                    end
                    default: applied = 0;
                endcase
                if (applied) diag.hit(f, lane, $sformatf("index=%0d",cfg.fault_index));
                if (f == "c_no_hs") #100000;
            end
            foreach (q[i]) begin
                int duration = cfg.ui_ps;
                logic [5:0] levels = mipi_csi_cphy_state_lines(q[i]);
                if (i == target && i < limit && cfg.fault_index < limit-body &&
                    (f inside {"c_hold","c_level","c_early","c_late"})) begin
                    case (f)
                        "c_hold": levels = vif.abc[lane];
                        "c_level": levels = 6'b11_00_01;
                        "c_early": duration -= cfg.ui_ps/4;
                        "c_late": duration += cfg.ui_ps/4;
                    endcase
                    diag.hit(f, lane, $sformatf("body_ui=%0d abc=%b",cfg.fault_index,levels));
                end
                vif.abc[lane] = levels;
                #(duration);
            end
            vif.abc[lane] = STOP;
            #100000;
        endtask

        virtual task send(input r1_burst b);
            state_q states[`R1_N];
            foreach (states[i]) begin
                if (cfg.dut_dir == R1_DUT_TX) read_states(replay_fd,states[i]);
                else encode(b, i, states[i]);
            end
            fork
                begin
                    fork
                        begin
                            for (int i = 0; i < `R1_N; i++) fork
                                automatic int lane = i;
                                drive(lane, states[lane]);
                            join_none
                            wait fork;
                        end
                        wait(vif.rst_n !== 1'b1);
                    join_any
                    disable fork;
                end
            join
            vif.abc = {`R1_N{STOP}};
        endtask

        // A real line change and an independent timer race even if HS stops.
        local task change(input int lane, time budget, output bit timeout);
            logic [5:0] old = vif.abc[lane];
            fork
                wait(vif.abc[lane] !== old);
                #(budget);
            join_any
            disable fork;
            #0;
            timeout = vif.abc[lane] === old;
        endtask

        local task receive(input int lane, r1_burst b);
            bit timeout, locked, s1_seen;
            logic legal;
            logic [2:0] prev, cur, sym;
            logic [20:0] window, sync_window;
            int ui, phase, post_count;
            time last, start_hs;
            string detail;
            if (vif.abc[lane] === STOP) begin
                change(lane, 7*cfg.ui_ps*cfg.skew_limit+1, timeout);
                if (timeout) begin
                    diag.fail("CPHY_MISSING_TRIO",lane,"no LP request");
                    return;
                end
            end
            if (vif.abc[lane] !== REQ) begin
                diag.fail("CPHY_REQUEST",lane,$sformatf("abc=%b",vif.abc[lane]));
                return;
            end
            if ($time-idle_since[lane] < (initialized ? 100000 : cfg.init_ps))
                diag.fail("CPHY_EXIT",lane,$sformatf("idle_ps=%0d",$time-idle_since[lane]));
            last = $time;
            diag.observe("C_REQ",lane,"LP-001");
            change(lane, 200000, timeout);
            if (timeout || vif.abc[lane] !== PREP || $time-last < 50000) begin
                diag.fail("CPHY_REQUEST",lane,$sformatf("request_ps=%0d abc=%b",$time-last,vif.abc[lane]));
                return;
            end
            diag.observe("C_PREP",lane,$sformatf("request_ps=%0d",$time-last));
            last = $time;
            change(lane, 95001, timeout);
            if (timeout || vif.abc[lane] === STOP) begin
                diag.fail("CPHY_NO_HS",lane,$sformatf("prepare_start=%0d deadline=%0d",last,last+95001));
                return;
            end
            start_hs = $time;
            if ($time-last < 38000 || $time-last > 95000)
                diag.fail("CPHY_PREPARE",lane,$sformatf("prepare_ps=%0d",$time-last));
            prev = mipi_csi_cphy_lines_to_state(vif.abc[lane],legal);
            diag.observe("C_REF",lane,$sformatf("prepare_ps=%0d abc=%b ref=%0d",$time-last,vif.abc[lane],prev));
            if (!legal) begin
                diag.fail("CPHY_LEVEL",lane,$sformatf("reference abc=%b",vif.abc[lane]));
                return;
            end
            check_state(lane,0,prev);
            forever begin
                last = $time;
                change(lane, 3*cfg.ui_ps/2+1, timeout);
                if (timeout) begin
                    diag.fail("CPHY_NO_TRANSITION",lane,$sformatf(
                        "ui=%0d last=%0d deadline=%0d prev=%0d abc=%b window=%o",
                        ui,last,$time,prev,vif.abc[lane],window));
                    return;
                end
                if ($time-last != cfg.ui_ps)
                    diag.fail("CPHY_INTERVAL",lane,$sformatf("ui=%0d interval_ps=%0d prev=%0d abc=%b window=%o",
                              ui,$time-last,prev,vif.abc[lane],window));
                if (vif.abc[lane] === STOP) break;
                cur = mipi_csi_cphy_lines_to_state(vif.abc[lane],legal);
                if (!legal) begin
                    diag.fail("CPHY_LEVEL",lane,$sformatf("ui=%0d prev=%0d abc=%b window=%o",
                              ui,prev,vif.abc[lane],window));
                    return;
                end
                sym = mipi_csi_cphy_decode_symbol(prev,cur);
                if (sym[2]) sym = 4;
                ui++;
                check_state(lane,ui,cur);
                window = {sym,window[20:3]};
                detail = $sformatf("ui=%0d prev=%0d cur=%0d abc=%b sym=%0d phase=%0d window=%o",
                                    ui,prev,cur,vif.abc[lane],sym,phase,window);
                diag.observe("C_SYMBOL",lane,detail);
                prev = cur;
                if (!locked) begin
                    if (ui <= cfg.prebegin_ui+7 && sym != 3)
                        diag.fail("CPHY_PREAMBLE",lane,detail);
                    // Only the timing probe sees transitions within Settle.
                    if ($time-start_hs > settle_ui*cfg.ui_ps)
                        sync_window = {sym,sync_window[20:3]};
                    if (sync_window[20:3] === {3'd3,{5{3'd4}}}) begin
                        if (ui != cfg.prebegin_ui+14) diag.fail("CPHY_PREAMBLE",lane,detail);
                        if (sync_window[2:0] !== 3) diag.fail("CPHY_S0_SOFT",lane,detail);
                        diag.observe("C_S0",lane,detail);
                        locked = 1;
                    end else if (ui >= cfg.prebegin_ui+14) begin
                        diag.fail("CPHY_S0_LOST",lane,detail);
                        return;
                    end
                end else if (post_count) begin
                    if (sym != 4) begin
                        diag.fail("CPHY_POST",lane,detail);
                        return;
                    end
                    post_count++;
                end else begin
                    phase++;
                    if (window[20:3] == {3'd3,{5{3'd4}}}) begin
                        if (s1_seen) diag.fail("CPHY_S1_REPEAT",lane,detail);
                        else if (phase != 7 || b.lanes[lane].size() != 3) begin
                            diag.fail("CPHY_ALIGNMENT",lane,detail);
                            while (b.lanes[lane].size() < 3)
                                b.add(lane,'x,0,3,1,b.lanes[lane].size(),0,$time);
                            for (int j = 0; j < 3; j++) b.lanes[lane][j].invalid = 1;
                        end
                        if (window[2:0] != 3) diag.fail("CPHY_S1_TYPE",lane,detail);
                        diag.observe("C_S1",lane,detail);
                        b.add(lane,0,1,window[2:0],0,b.lanes[lane].size(),0,$time);
                        s1_seen = 1;
                        phase = 0;
                    end else if (phase % 7 == 0 && window == POST) begin
                        post_count = 7;
                        phase = 0;
                        diag.observe("C_POST",lane,detail);
                    end else if (phase == 7) begin
                        if (s1_seen || b.lanes[lane].size() < 3) begin
                            logic [15:0] data = mipi_csi_cphy_demap_word(window,legal);
                            if (!legal) diag.fail("CPHY_CODE",lane,detail);
                            b.add(lane,legal ? data : 'x,0,3,!legal,b.lanes[lane].size(),0,$time);
                            diag.observe("C_WORD",lane,$sformatf("data=%h legal=%b %s",data,legal,detail));
                        end else continue; // Keep sliding through a fragment preceding S1.
                        phase = 0;
                    end
                end
            end
            if (check_fd && !mismatch[lane] && ui+1 != expected[lane].size())
                diag.fail("CPHY_VECTOR",lane,$sformatf("length=%0d expected=%0d",ui+1,expected[lane].size()));
            if (!locked) diag.fail("CPHY_S0_LOST",lane,detail);
            else if (!s1_seen) diag.fail("CPHY_S1_MISSING",lane,detail);
            else if (phase) diag.fail("CPHY_ALIGNMENT",lane,detail);
            if (post_count != cfg.post_ui)
                diag.fail("CPHY_POST",lane,$sformatf("post_ui=%0d %s",post_count,detail));
            diag.observe("C_STOP",lane,$sformatf("post_ui=%0d hs_ps=%0d",post_count,$time-start_hs));
        endtask

        local task monitor_lane(input int lane, r1_burst b);
            time deadline = $time + burst_limit();
            fork
                receive(lane,b);
                begin
                    #(burst_limit());
                    diag.fail("CPHY_BURST_TIMEOUT",lane,"no end of burst");
                end
            join_any
            disable fork;
            if (vif.abc[lane] !== STOP) begin
                b.lanes[lane].delete();
                fork
                    wait(vif.abc[lane] === STOP);
                    #(deadline > $time ? deadline-$time : 0);
                join_any
                disable fork;
            end
            idle_since[lane] = $time;
        endtask

        virtual task capture(output r1_burst b);
            check_config();
            forever begin
                wait(vif.rst_n === 1'b1);
                b = new();
                fork
                    begin
                        fork
                            begin
                                wait(vif.abc === {`R1_N{STOP}});
                                if (!initialized) foreach (idle_since[i]) idle_since[i] = $time;
                                wait(vif.abc !== {`R1_N{STOP}});
                                #0;
                                b.start_ps = $time;
                                b.epoch = diag.epoch;
                                b.burst_id = diag.burst_id;
                                if (!check_path.len()) void'($value$plusargs("R1_CPHY_CHECK=%s",check_path));
                                if (check_path.len() && !check_fd) begin
                                    check_fd = $fopen(check_path,"r");
                                    if (!check_fd) $fatal(1,"Cannot open C-PHY check file: %s",check_path);
                                end
                                if (check_fd) foreach (expected[i]) begin
                                    read_states(check_fd,expected[i]);
                                    mismatch[i] = 0;
                                end
                                for (int i = 0; i < `R1_N; i++) fork
                                    automatic int lane = i;
                                    monitor_lane(lane,b);
                                join_none
                                wait fork;
                                b.end_ps = $time;
                            end
                            wait(vif.rst_n !== 1'b1);
                        join_any
                        disable fork;
                    end
                join
                if (vif.rst_n === 1'b1) begin
                    initialized = 1;
                    return;
                end
                initialized = 0;
                diag.observe("C_RESET_ABORT",-1,$sformatf("start_ps=%0d",b.start_ps));
                foreach (idle_since[i]) idle_since[i] = 0;
            end
        endtask
    endclass
endpackage
