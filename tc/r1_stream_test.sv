`timescale 1ps/1ps
package r1_test_pkg;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_protocol_pkg::*;
    import r1_agent_pkg::*;
    `include "uvm_macros.svh"

    class r1_stream_test extends uvm_test;
        `uvm_component_utils(r1_stream_test)
        r1_agent agent;
        r1_config cfg;
        r1_port player;
        uvm_tlm_analysis_fifo #(r1_burst) raw_fifo;
        uvm_tlm_analysis_fifo #(r1_packet) packet_fifo;
        uvm_tlm_analysis_fifo #(r1_frame) frame_fifo;
        uvm_tlm_analysis_fifo #(r1_line) line_fifo;
        int vectors, observed, events_fd;
        int unsigned compared, tokens, frame_count, line_count, pixel_count;
        int unsigned expected_count, programmed_waits;
        int unsigned lane_samples[4];
        bit done, frame_mode;
        string variant;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(r1_config)::get(this, "agent", "cfg", cfg) ||
                !uvm_config_db#(r1_port)::get(this, "", "player", player))
                `uvm_fatal("R1_BIND", "test wiring missing")
            agent = r1_agent::type_id::create("agent",this);
            raw_fifo = new("raw_fifo",this);
            packet_fifo = new("packet_fifo",this);
            frame_fifo = new("frame_fifo",this);
            line_fifo = new("line_fifo",this);
            if (!$value$plusargs("R1_CASE=%s",variant)) variant = "stream";
            frame_mode = !(variant inside {"tails","length"});
        endfunction

        function void connect_phase(uvm_phase phase);
            agent.mon.raw_ap.connect(raw_fifo.analysis_export);
            agent.mon.packet_ap.connect(packet_fifo.analysis_export);
            agent.mon.frames.frame_ap.connect(frame_fifo.analysis_export);
            agent.mon.frames.pixel_ap.connect(line_fifo.analysis_export);
            agent.mon.frame_checks = frame_mode;
            player.cfg = cfg;
            player.diag = agent.diag;
        endfunction

        function int read_int(int lo, int hi);
            int v;
            if ($fscanf(vectors,"%d",v) != 1 || v < lo || v > hi)
                `uvm_fatal("BAD_VECTOR",$sformatf("burst=%0d expected %0d..%0d",compared,lo,hi))
            return v;
        endfunction

        function void read_record(output r1_packet p, output r1_pixels pixels,
                                  output r1_burst expected);
            int count, value;
            p = new();
            expected = new();
            pixels.delete();
            p.vc = read_int(0,31);
            p.dt = read_int(0,63);
            p.short_data = read_int(0,65535);
            count = read_int(0,65535);
            repeat (count) p.payload.push_back(read_int(0,255));
            count = read_int(0,65535);
            repeat (count) pixels.push_back(read_int(0,4095));
            for (int l=0; l<cfg.n; l++) begin
                count = read_int(1,65541);
                repeat (count) begin
                    value = read_int(0,65539);
                    if (value > 65535 && value != 65539)
                        `uvm_fatal("BAD_TOKEN","unknown control token")
                    expected.add(l, value[15:0], value == 65539);
                end
            end
        endfunction

        function void compare_routes(r1_burst expected, r1_burst actual);
            int offset, pos;
            r1_token a, e;
            offset = cfg.phy == R1_C && cfg.dut_dir == R1_DUT_RX;
            for (int l=0; l<cfg.n; l++) begin
                if (actual.lanes[l].size() != expected.lanes[l].size()) begin
                    agent.diag.fail("ROUTE_LENGTH", l, $sformatf(
                        "packet=%0d expected=%0d actual=%0d",compared,
                        expected.lanes[l].size(),actual.lanes[l].size()),compared);
                    continue;
                end
                for (int k=0; k<expected.lanes[l].size(); k++) begin
                    a = actual.lanes[l][k];
                    e = expected.lanes[l][k];
                    pos = k + offset;
                    $fdisplay(observed,"T %0d %0d %0d %0d %0d %0d %0d %0h %0d",
                        compared,l,k,a.time_ps,a.beat,a.slot,a.sync,a.data,a.sync_type);
                    if (a.invalid || a.sync != e.sync ||
                        (e.sync ? a.sync_type !== e.sync_type : a.data !== e.data)) begin
                        agent.diag.fail("ROUTE_DIFF",l,$sformatf(
                            "packet=%0d token=%0d beat=%0d slot=%0d time_ps=%0d expected=%h actual=%h",
                            compared,k,a.beat,a.slot,a.time_ps,e.data,a.data),compared);
                        break;
                    end
                    if (cfg.access_mode == R1_PPI &&
                        (a.beat != pos/cfg.slots() || a.slot != pos%cfg.slots())) begin
                        agent.diag.fail("SLOT_DIFF",l,$sformatf(
                            "packet=%0d token=%0d beat=%0d slot=%0d",compared,k,a.beat,a.slot),compared);
                        break;
                    end
                    lane_samples[l]++;
                    tokens++;
                end
            end
        endfunction

        // Attribute a pixel difference to its first differing transport byte.
        // Packed RAW pixels have separate high-byte and low-bit positions.
        function string locate_pixel(r1_burst actual, int dt, int x, int difference);
            int group_size = r1_codec::group_size(dt);
            int low_bits = group_size == 1 ? 0 : 8/group_size;
            int j = x/group_size * (group_size + (low_bits != 0));
            int unit_idx, lane, k;
            r1_token tok;
            j += (difference >> low_bits) ? x%group_size : group_size;
            unit_idx = cfg.phy == R1_D ? 4 + j : j/2;
            lane = unit_idx % cfg.n;
            k = unit_idx/cfg.n + (cfg.phy == R1_C ? 7 : 0);
            if (k >= actual.lanes[lane].size()) return "missing_observation ";
            tok = actual.lanes[lane][k];
            return $sformatf("payload_byte=%0d route=%0d beat=%0d slot=%0d sample_ps=%0d ",
                j,lane,tok.beat,tok.slot,tok.time_ps);
        endfunction

        task compare_packet(r1_packet p, input r1_pixels pixels, input r1_burst expected);
            r1_burst actual;
            r1_packet got;
            r1_line line;
            r1_frame frame;
            raw_fifo.get(actual);
            packet_fifo.get(got);
            compare_routes(expected,actual);
            $fdisplay(observed,"P %0d %0d %0d %0d %0d %0h %0h %0h %0h %0h %0d",
                compared,got.vc,got.dt,got.short_data,got.payload.size(),
                got.raw_header,got.effective_header,got.syndrome,got.crc_rx,got.crc_calc,got.rejected);
            if (cfg.phy == R1_C)
                for (int l=0; l<cfg.n; l++)
                    $fdisplay(observed,"H %0d %0d %h %b %h %b",compared,l,
                        got.c_header[l][0],got.c_valid[l][0],got.c_header[l][1],got.c_valid[l][1]);
            if (got.rejected != (variant == "crc" && compared == 1) ||
                got.burst_id != compared || got.epoch != agent.diag.epoch ||
                got.vc != p.vc || got.dt != p.dt || got.payload != p.payload ||
                (p.dt < 16 && got.short_data != p.short_data))
                agent.diag.fail("PACKET_DIFF",-1,$sformatf(
                    "packet=%0d expected VC=%0d DT=%h size=%0d actual VC=%0d DT=%h size=%0d",
                    compared,p.vc,p.dt,p.payload.size(),got.vc,got.dt,got.payload.size()),compared);
            if (frame_mode && pixels.size() != 0) begin
                if (!line_fifo.try_get(line)) `uvm_fatal("R1_LINE","missing pixel event")
                if (line.vc != p.vc || line.dt != p.dt || pixels.size() != line.pixels.size())
                    `uvm_fatal("R1_LINE","unexpected line")
                foreach (pixels[x]) begin
                    if (pixels[x] != line.pixels[x]) begin
                        string context_str = locate_pixel(actual,p.dt,x,pixels[x]^line.pixels[x]);
                        agent.diag.fail("PIXEL_MISMATCH",-1,$sformatf(
                            "%spacket=%0d vc=%0d line=%0d x=%0d expected=%0h actual=%0h",
                            context_str,compared,line.vc,line.line_seq,x,pixels[x],line.pixels[x]),compared);
                    end
                    pixel_count++;
                end
                line_count++;
            end
            if (frame_mode && p.dt == 1) begin
                if (!frame_fifo.try_get(frame)) `uvm_fatal("R1_FRAME","missing frame event")
                if (frame.vc != p.vc || frame.frame_no != p.short_data ||
                    frame.rejected != (variant == "crc" && compared == 2))
                    `uvm_fatal("R1_FRAME","wrong virtual channel or frame number")
                frame_count++;
            end
            compared++;
        endtask

        task run_stream();
            r1_burst expected;
            r1_packet p;
            r1_pixels pixels;
            r1_bytes data;
            int extra;
            if (cfg.dut_dir == R1_DUT_TX) player.init_source();
            else agent.start_source();
            repeat (expected_count) begin
                read_record(p,pixels,expected);
                if (cfg.stall_cycles && expected.lanes[cfg.stall_lane].size() >
                    cfg.stall_beat*cfg.slots()) programmed_waits += cfg.stall_cycles;
                if (variant inside {"pixel","crc"} && compared == 1)
                    agent.diag.hit("PIXEL_EDIT",(cfg.phy == R1_C ? 2 : 8)%cfg.n,
                        $sformatf("pixel[0] 000 -> 001, protection=%s",variant));
                if (cfg.dut_dir == R1_DUT_TX) player.send(expected);
                else if (variant == "crc" && compared == 1) begin
                    r1_packet good = new();
                    r1_burst damaged;
                    int unit_idx = cfg.phy == R1_D ? 8 : 2;
                    int lane = unit_idx % cfg.n;
                    int k = unit_idx/cfg.n + (cfg.phy == R1_C ? 7 : 0);
                    good.copy(p);
                    if (!r1_codec::pack_raw(p.dt,pixels,data,agent.diag))
                        `uvm_fatal("PACK_DIFF","cannot form clean anchor")
                    good.payload = data;
                    damaged = r1_codec::encode(good,cfg,agent.diag);
                    damaged.lanes[lane][k].data[0] ^= 1;
                    agent.send_burst(damaged);
                end
                else begin
                    if (pixels.size()) begin
                        r1_pixels stimulus = pixels;
                        if (variant == "pixel" && compared == 1) stimulus[0] ^= 1;
                        if (!r1_codec::pack_raw(p.dt,stimulus,data,agent.diag) || data != p.payload)
                            `uvm_fatal("PACK_DIFF","RAW packer disagrees with independent bytes")
                        p.payload = data;
                    end
                    agent.send_packet(p);
                end
                compare_packet(p,pixels,expected);
            end
            if (read_int(-1,-1) != -1 || $fscanf(vectors,"%d",extra) == 1)
                `uvm_fatal("BAD_VECTOR","unexpected trailing records")
            if (cfg.dut_dir == R1_DUT_TX) player.close_source();
            else agent.stop_source();
            #500ns;
            done = 1;
        endtask

        task run_phase(uvm_phase phase);
            longint unsigned budget_ps;
            phase.raise_objection(this);
            vectors = $fopen("vectors.txt","r");
            observed = $fopen("observed.txt","w");
            events_fd = $fopen("events.txt","w");
            if (!vectors || !observed || !events_fd) `uvm_fatal("R1_IO","cannot open evidence")
            agent.diag.fd = events_fd;
            agent.diag.trace_all = $test$plusargs("R1_TRACE");
            void'($value$plusargs("R1_TRIGGER=%s",agent.diag.trigger_code));
            void'($value$plusargs("R1_TRIGGER_LANE=%d",agent.diag.trigger_lane));
            expected_count = read_int(1,100000);
            if (!$value$plusargs("R1_BUDGET_PS=%d",budget_ps)) budget_ps = 64'd5000000000;
            `uvm_info("R1_CFG",$sformatf("scope=VIP_SELF link=%s n=%0d w=%0d ui_ps=%0d count=%0d",
                cfg.link_id,cfg.n,cfg.w,cfg.ui_ps,expected_count),UVM_NONE)
            #50ns;
            fork
                run_stream();
                begin
                    #(budget_ps);
                    `uvm_fatal("R1_TIMEOUT",$sformatf("compared=%0d expected=%0d",compared,expected_count))
                end
            join_any
            disable fork;
            phase.drop_objection(this);
        endtask

        function void check_phase(uvm_phase phase);
            super.check_phase(phase);
            if (!done || compared != expected_count || compared != agent.mon.captured ||
                raw_fifo.used() || packet_fifo.used() || frame_fifo.used() || line_fifo.used() ||
                agent.mon.rejected != (variant == "crc") ||
                agent.mon.long_pkts + agent.mon.short_pkts + agent.mon.rejected != compared)
                `uvm_error("R1_DRAIN","unmatched, missing or rejected transaction")
            for (int l=0; l<cfg.n; l++)
                if (lane_samples[l] == 0) `uvm_error("R1_EMPTY","route never checked")
            if (variant inside {"stream","pixel","crc"} &&
                (frame_count != 4 || line_count != 6 || pixel_count != 22 ||
                 agent.mon.short_pkts != 12 || agent.mon.long_pkts + agent.mon.rejected != 8))
                `uvm_error("R1_TOTALS","expected 4 frames, 6 lines, 22 pixels, 12 short and 8 long")
            if (agent.diag.hits != (variant inside {"pixel","crc"}))
                `uvm_error("R1_HITS","unexpected injection count")
            if (cfg.stall_cycles && (!programmed_waits ||
                agent.diag.observations["PPI_WAIT"] != programmed_waits))
                `uvm_error("R1_STALL","programmed waiting was not observed")
        endfunction

        function void report_phase(uvm_phase phase);
            uvm_report_server server = uvm_report_server::get_server();
            `uvm_info("R1_TOTAL",$sformatf(
                "packets=%0d tokens=%0d frames=%0d lines=%0d pixels=%0d hits=%0d errors=%0d",
                compared,tokens,frame_count,line_count,pixel_count,agent.diag.hits,
                server.get_severity_count(UVM_ERROR)),UVM_NONE)
            $fclose(vectors);
            $fclose(observed);
            $fclose(events_fd);
        endfunction
    endclass
endpackage
