`timescale 1ps/1ps
package r1_types_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    typedef enum {R1_D, R1_C} r1_phy_e;
    typedef enum {R1_PPI, R1_PINS} r1_access_e;
    typedef enum {R1_DUT_TX, R1_DUT_RX} r1_dir_e;

    class r1_config extends uvm_object;
        `uvm_object_utils(r1_config)
        r1_phy_e phy = R1_D;
        r1_access_e access_mode = R1_PPI;
        r1_dir_e dut_dir = R1_DUT_RX;
        int unsigned n = 1;
        int unsigned w = 8; // per route, zero for pins
        int unsigned ui_ps = 1000;
        bit continuous_clock = 1;
        int unsigned prebegin_ui = 28;
        int unsigned post_ui = 14;
        int unsigned wait_limit = 64;
        int unsigned skew_limit = 4;
        int unsigned fifo_depth = 16;
        int unsigned stall_lane, stall_beat, stall_cycles;
        int unsigned rx_delay_ps[4];
        int unsigned init_ps = 110000000;
        string link_id = "link0";
        // Producer-side controls. Never pass these to the independent observer.
        string fault = "";
        int unsigned fault_lane, fault_index;

        function new(string name = "r1_config");
            super.new(name);
        endfunction

        function int unsigned slots();
            return w / ((phy == R1_D) ? 8 : 16);
        endfunction

        function int unsigned word_ps();
            return slots() * ((phy == R1_D) ? 8 : 7) * ui_ps;
        endfunction

        function r1_config observer_config();
            r1_config other = new("observer_cfg");
            other.phy = phy;
            other.access_mode = access_mode;
            other.dut_dir = dut_dir;
            other.n = n;
            other.w = w;
            other.ui_ps = ui_ps;
            other.continuous_clock = continuous_clock;
            other.prebegin_ui = prebegin_ui;
            other.post_ui = post_ui;
            other.wait_limit = wait_limit;
            other.skew_limit = skew_limit;
            other.fifo_depth = fifo_depth;
            other.init_ps = init_ps;
            other.link_id = link_id;
            return other;
        endfunction

        function string invalid_reason();
            if (link_id == "") return "link_id";
            if (!(phy inside {R1_D,R1_C}) || !(dut_dir inside {R1_DUT_TX,R1_DUT_RX}) ||
                !(access_mode inside {R1_PPI,R1_PINS})) return "invalid role";
            if (!(ui_ps inside {1000,2000})) return "ui_ps";
            if (phy == R1_D && !(n inside {1,2,4})) return "D lanes";
            if (phy == R1_C && !(n inside {1,2,3})) return "C trios";
            if (access_mode == R1_PINS && w != 0) return "pins width";
            if (access_mode == R1_PINS && stall_cycles) return "pin backpressure";
            if (access_mode == R1_PPI) begin
                if (phy == R1_D && !(w inside {8,16,32})) return "D width";
                if (phy == R1_C && !(w inside {16,32,64})) return "C width";
                if (stall_cycles && (stall_lane >= n || dut_dir != R1_DUT_TX))
                    return "stall target";
                if (fifo_depth <= skew_limit) return "fifo_depth";
            end
            if (phy == R1_C && (!(prebegin_ui inside {[7:448]}) || prebegin_ui % 7 ||
                                !(post_ui inside {[7:224]}) || post_ui % 7))
                return "C preamble/post";
            return "";
        endfunction
    endclass

    typedef struct {
        logic [15:0] data;
        bit sync;
        logic [2:0] sync_type;
        bit invalid;
        int unsigned beat;
        int unsigned slot;
        longint unsigned time_ps;
    } r1_token;
    typedef r1_token r1_token_queue[$];

    // A normalized burst includes C's inter-header sync, never the automatic
    // start sync. Keep the latter in the raw observations, not the CSI stream.
    class r1_burst extends uvm_sequence_item;
        `uvm_object_utils(r1_burst)
        r1_token_queue lanes[4];
        int unsigned epoch, burst_id;
        longint unsigned start_ps, end_ps;

        function new(string name = "r1_burst");
            super.new(name);
        endfunction

        function void add(int lane, logic [15:0] data, bit sync = 0,
                          logic [2:0] sync_type = 3, bit invalid = 0,
                          int unsigned beat = 0, int unsigned slot = 0,
                          longint unsigned time_ps = 0);
            r1_token tok;
            tok = '{data, sync, sync_type, invalid, beat, slot, time_ps};
            lanes[lane].push_back(tok);
        endfunction

        function void do_copy(uvm_object rhs);
            r1_burst other;
            super.do_copy(rhs);
            if (!$cast(other, rhs)) `uvm_fatal("R1_COPY", "Not a burst")
            lanes = other.lanes;
            epoch = other.epoch;
            burst_id = other.burst_id;
            start_ps = other.start_ps;
            end_ps = other.end_ps;
        endfunction
    endclass

    class r1_packet extends uvm_sequence_item;
        `uvm_object_utils(r1_packet)
        int unsigned vc, dt, short_data;
        byte unsigned payload[$];
        int unsigned epoch, burst_id;
        bit rejected;
        logic [31:0] raw_header, effective_header;
        logic [5:0] syndrome;
        logic [15:0] crc_rx, crc_calc;
        logic [47:0] c_header[4][2];
        bit c_valid[4][2];
        function new(string name = "r1_packet");
            super.new(name);
        endfunction
        function void do_copy(uvm_object rhs);
            r1_packet other;
            super.do_copy(rhs);
            if (!$cast(other, rhs)) `uvm_fatal("R1_COPY", "Not a packet")
            vc = other.vc;
            dt = other.dt;
            short_data = other.short_data;
            payload = other.payload;
            epoch = other.epoch;
            burst_id = other.burst_id;
            rejected = other.rejected;
            raw_header = other.raw_header;
            effective_header = other.effective_header;
            syndrome = other.syndrome;
            crc_rx = other.crc_rx;
            crc_calc = other.crc_calc;
            c_header = other.c_header;
            c_valid = other.c_valid;
        endfunction
    endclass

    class r1_event extends uvm_object;
        string code, detail, link_id;
        int lane;
        int unsigned epoch, burst_id;
        longint unsigned time_ps;
    endclass

    class r1_diag extends uvm_component;
        `uvm_component_utils(r1_diag)
        uvm_analysis_port #(r1_event) error_ap, lane_event_ap, ppi_event_ap, fault_ap;
        r1_event history[5][$];
        int unsigned counts[string], observations[string];
        int unsigned samples[5];
        int unsigned epoch, burst_id, post_left[5], hits;
        bit triggered;
        string link_id = "link0";
        bit ppi, trace_all;
        string trigger_code;
        int trigger_lane = -2;
        int fd;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            error_ap = new("error_ap", this);
            lane_event_ap = new("lane_event_ap", this);
            ppi_event_ap = new("ppi_event_ap", this);
            fault_ap = new("fault_ap", this);
        endfunction

        function r1_event make_event(string code, int lane, string detail);
            r1_event e = new();
            e.code = code;
            e.lane = lane;
            e.detail = detail;
            e.link_id = link_id;
            e.epoch = epoch;
            e.burst_id = burst_id;
            e.time_ps = $time;
            return e;
        endfunction

        function void dump_event(r1_event e);
            if (fd) $fdisplay(fd, "%0d %s %0d %0d %0d %s %s", e.time_ps,
                e.link_id, e.epoch, e.burst_id, e.lane, e.code, e.detail);
        endfunction

        function void observe(string code, int lane, string detail);
            int idx = lane < 0 ? 4 : lane;
            r1_event e = make_event(code, lane, detail);
            samples[idx]++;
            observations[code]++;
            if (history[idx].size() == 256) void'(history[idx].pop_front());
            history[idx].push_back(e);
            if (trace_all || post_left[idx]) begin
                dump_event(e);
                if (post_left[idx]) post_left[idx]--;
            end
            if (trigger_code != "" && trigger_code == code &&
                (trigger_lane == -2 || trigger_lane == lane)) freeze_trace();
            if (ppi) ppi_event_ap.write(e);
            else lane_event_ap.write(e);
        endfunction

        function void freeze_trace();
            if (!triggered) begin
                triggered = 1;
                foreach (history[i]) begin
                    if (!trace_all)
                        for (int j = 0; j < history[i].size(); j++) dump_event(history[i][j]);
                    post_left[i] = 32;
                end
            end
        endfunction

        function void fail(string code, int lane, string detail, int packet_index = -1);
            r1_event e = make_event(code, lane, detail);
            if (packet_index >= 0) e.burst_id = packet_index;
            freeze_trace();
            counts[code]++;
            dump_event(e);
            error_ap.write(e);
            `uvm_error(code, $sformatf("link=%s epoch=%0d burst=%0d lane=%0d time_ps=%0d %s",
                link_id, epoch, e.burst_id, lane, e.time_ps, detail))
        endfunction

        function void hit(string code, int lane, string detail);
            r1_event e = make_event(code, lane, detail);
            hits++;
            dump_event(e);
            fault_ap.write(e);
            `uvm_info("R1_INJECT", $sformatf("%s lane=%0d %s",code,lane,detail), UVM_LOW)
        endfunction
    endclass

    // The component owns scheduling and watchdogs; each adapter binds its own
    // passive and active modports. capture() observes one complete burst.
    virtual class r1_port;
        r1_config cfg;
        r1_diag diag;
        pure virtual function void check_config();
        virtual task init_source(); endtask
        virtual task close_source(); endtask
        virtual task run_responder(); endtask
        pure virtual task wait_abort();
        pure virtual task send(input r1_burst b);
        pure virtual task capture(output r1_burst b);
    endclass
endpackage
