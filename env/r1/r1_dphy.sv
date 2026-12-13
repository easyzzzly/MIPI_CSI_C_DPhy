`timescale 1ps/1ps
`ifndef R1_N
`define R1_N 1
`endif

interface r1_dphy_if(input logic rst_n);
    // Digital receiver mode, P, N. LP-01 and HS-0 have identical P/N.
    logic [2:0] clk;
    logic [`R1_N-1:0][2:0] data;
endinterface

package r1_dphy_pkg;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    `include "uvm_macros.svh"

    localparam int N = `R1_N;
    typedef logic [2:0] pair_t;
    localparam pair_t STOP = 3'b011, RQ = 3'b001, PREP = 3'b000,
                      ZERO = 3'b101, ONE = 3'b110;
    typedef enum {IDLE, REQUEST, PREPARE, HS, DONE} state_t;
    typedef struct packed {
        time stamp;
        logic rising;
        logic value;
    } sample_t;

    class r1_dphy_port extends r1_port;
        virtual r1_dphy_if vif;
        int unsigned settle_ps = 120000;
        int unsigned raw_bits[N], payload_bits[N], rises[N], falls[N];
        local bit running, stopping;
        local time first_rise;

        virtual task wait_abort();
            wait (vif.rst_n === 1'b1);
            wait (vif.rst_n !== 1'b1);
        endtask

        virtual function void check_config();
            if (cfg==null || diag==null || vif==null)
                `uvm_fatal("D_CFG", "Missing cfg, diag or vif")
            if (cfg.n != N || cfg.phy != R1_D || cfg.access_mode != R1_PINS ||
                cfg.invalid_reason() != "")
                `uvm_fatal("D_CFG", "Expected D pins, matching R1_N, UI 1000 or 2000 ps")
        endfunction

        local function void idle_source();
            vif.data = {N{STOP}};
            vif.clk = STOP;
            running = 0;
            stopping = 0;
        endfunction

        virtual task init_source();
            check_config();
`ifndef R1_SELFTEST
            if (cfg.dut_dir == R1_DUT_TX)
                `uvm_fatal("D_OWNER", "TX DUT owns the pins")
`endif
            idle_source();
            if (vif.rst_n !== 1'b1) return;
            fork
                begin
                    fork
                        #(cfg.init_ps);
                        wait (vif.rst_n !== 1'b1);
                    join_any
                    disable fork;
                end
            join
        endtask

        local task clock_train();
            bit level;
            while (!stopping || level) begin
                level = !level;
                vif.clk = level ? ONE : ZERO;
                #(cfg.ui_ps);
            end
            #70000;
            vif.clk = STOP;
            #110000;
        endtask

`ifdef R1_SELFTEST
        // Fixed tester waveform: one explicitly scheduled pair per cycle.
        local task play_clock();
            while (!stopping) begin
                vif.clk = 3'b110;
                #(cfg.ui_ps);
                vif.clk = 3'b101;
                #(cfg.ui_ps);
            end
            #80000;
            vif.clk = 3'b011;
            #120000;
        endtask
`endif

        local task start_clock();
            bit player = cfg.dut_dir == R1_DUT_TX;
            running = 1;
            stopping = 0;
            fork
                begin
                    vif.clk = RQ;
                    #(player ? 70000 : 60000);
                    vif.clk = PREP;
                    #(player ? 50000 : 60000);
                    vif.clk = ZERO;
                    #(player ? 270000 : 250000);
                    first_rise = $time;
                    fork
                        begin
`ifdef R1_SELFTEST
                            if (player) play_clock();
                            else
`endif
                            clock_train();
                        end
                        wait (vif.rst_n !== 1'b1);
                    join_any
                    disable fork;
                    idle_source();
                end
            join_none
        endtask

        virtual task close_source();
            if (!running) return;
            fork
                begin
                    fork
                        begin
                            #(70000 + 54 * cfg.ui_ps);
                            stopping = 1;
                            wait (!running);
                        end
                        wait (vif.rst_n !== 1'b1);
                        begin
                            #450000;
                            diag.fail("D_CLOSE_TIMEOUT", -1, "clock did not exit");
                        end
                    join_any
                    disable fork;
                end
            join
        endtask

        local function bit inject(int lane, string op, int index = 0);
            if (cfg.fault_lane != lane || cfg.fault != op) return 0;
            if ((op == "d_bit" || op == "d_pair") && index != cfg.fault_index) return 0;
            diag.hit(op, lane, $sformatf("bit=%0d", index));
            return 1;
        endfunction

        local task drive_lane(int i, r1_burst b);
            int ui = cfg.ui_ps;
            int count = b.lanes[i].size()*8;
            logic [7:0] leader = 8'hb8;
            logic value;
            vif.data[i] = RQ;
            if (inject(i,"d_lpx")) #49999; else #60000;
            if (!inject(i,"d_bridge")) vif.data[i] = PREP;
            if (inject(i,"d_prepare")) #(40000+4*ui-1);
            else if (inject(i,"d_prepare_hi")) #(85000+6*ui+1);
            else #60000;
            vif.data[i] = ZERO;
            #120000;
            // The first sync bit is launched half a UI before a rising edge.
            #(2*ui - (($time-first_rise+ui/2) % (2*ui)));
            if (inject(i,"d_sot")) leader = 8'h18;
            if (inject(i,"d_soft")) leader = 8'hb9;
            if (inject(i,"d_half")) count -= 4;
            for (int k = -8; k < count; k++) begin
                if (k < 0) value = leader[k+8];
                else value = b.lanes[i][k/8].data[k%8] ^ inject(i,"d_bit",k);
                vif.data[i] = {1'b1,value,~value};
                if (k >= 0 && inject(i,"d_pair",k)) vif.data[i][0] = value;
                #(ui);
            end
            if (inject(i,"d_trail")) vif.data[i] = ZERO;
            else vif.data[i] = {1'b1,~value,value};
            if (inject(i,"d_trail_short")) #(60000+4*ui-1);
            else if (inject(i,"d_trail_long")) #(105000+12*ui+1);
            else #80000;
            vif.data[i] = STOP;
        endtask

`ifdef R1_SELFTEST
        local task play_lane(int i, r1_burst b);
            logic serial[$] = '{0,0,0,1,1,1,0,1};
            int ui = cfg.ui_ps;
            logic [7:0] octet;
            for (int j=0; j<b.lanes[i].size(); j++) begin
                octet = b.lanes[i][j].data[7:0];
                repeat (8) begin
                    serial.push_back(octet[0]);
                    octet >>= 1;
                end
            end
            vif.data[i] = 3'b001;
            if (inject(i,"d_lpx")) #49999; else #70000;
            if (!inject(i,"d_bridge")) vif.data[i] = 3'b000;
            if (inject(i,"d_prepare")) #(40000+4*ui-1);
            else if (inject(i,"d_prepare_hi")) #(85000+6*ui+1);
            else #70000;
            vif.data[i] = 3'b101;
            #130000;
            fork
                @(negedge vif.clk[1]);
                begin
                    #(2*ui+1);
                    diag.fail("D_PLAY_TIMEOUT",i,"no falling edge");
                end
            join_any
            disable fork;
            #(ui/2);
            if (inject(i,"d_soft")) serial[0] = 1;
            if (inject(i,"d_sot")) begin serial[5] = 0; serial[7] = 0; end
            if (inject(i,"d_half")) repeat(4) void'(serial.pop_back());
            foreach (serial[k]) begin
                if (k>=8 && inject(i,"d_bit",k-8)) serial[k] = !serial[k];
                vif.data[i] = serial[k] ? 3'b110 : 3'b101;
                if (k>=8 && inject(i,"d_pair",k-8)) vif.data[i][0] = serial[k];
                #(ui);
            end
            if (inject(i,"d_trail")) vif.data[i] = 3'b101;
            else vif.data[i] = serial[$] ? 3'b101 : 3'b110;
            if (inject(i,"d_trail_short")) #(60000+4*ui-1);
            else if (inject(i,"d_trail_long")) #(105000+12*ui+1);
            else #90000;
            vif.data[i] = 3'b011;
        endtask
`endif

        local task emit(r1_burst b, bit starting);
            if (starting) #((cfg.dut_dir == R1_DUT_TX ? 390000 : 370000) + 12 * cfg.ui_ps);
            for (int i=0; i<N; i++) begin
                automatic int lane = i;
                fork
                    begin
`ifdef R1_SELFTEST
                        if (cfg.dut_dir == R1_DUT_TX) play_lane(lane,b);
                        else
`endif
                        drive_lane(lane,b);
                    end
                join_none
            end
            wait fork;
            if (!cfg.continuous_clock) close_source();
            else #110000;
        endtask

        virtual task send(input r1_burst b);
            bit starting = !running;
            check_config();
`ifndef R1_SELFTEST
            if (cfg.dut_dir == R1_DUT_TX) `uvm_fatal("D_OWNER","TX DUT owns the pins")
`endif
            if (vif.rst_n !== 1'b1) return;
            if (cfg.fault != "") begin
                if (cfg.fault_lane >= N ||
                    !(cfg.fault inside {"d_bit","d_pair","d_prepare","d_sot","d_soft","d_half","d_trail",
                                        "d_lpx","d_bridge","d_prepare_hi","d_trail_short","d_trail_long"}) ||
                    ((cfg.fault inside {"d_bit","d_pair"}) &&
                     cfg.fault_index >= 8*b.lanes[cfg.fault_lane].size())) begin
                    diag.fail("D_TARGET",cfg.fault_lane,cfg.fault);
                    return;
                end
            end
            for (int i=0; i<N; i++)
                if (!b.lanes[i].size()) `uvm_fatal("D_EMPTY","Empty active lane")
            if (starting) start_clock();
            fork
                begin
                    fork
                        emit(b,starting);
                        wait (vif.rst_n !== 1'b1);
                    join_any
                    disable fork;
                end
            join
            if (vif.rst_n !== 1'b1) idle_source();
        endtask

        // Pin observer. Index N is the clock; no producer state is consulted.
        local state_t state[N+1];
        local pair_t prev[N+1];
        local time since_ps[N+1], prepare_at[N+1], changed[N], first_edge, last_edge;
        local time latest_exit, stop_at;
        local bit initialized, tracking, active, clock_error, settled[N], has_prepare[N+1];
        local sample_t raw[N][$];

        local function void measure(string code, int i, time a, time z, time lo, time hi='1);
            string msg;
            int lane = i == N ? -1 : i;
            msg = $sformatf("start_ps=%0d end_ps=%0d observed_ps=%0d min_ps=%0d max_ps=%0d resolution_ps=1",
                            a,z,z-a,lo,hi);
            diag.observe(code,lane,msg);
            if (z<a || z-a<lo || z-a>hi) diag.fail(code,lane,msg);
        endfunction

        local function void clear_observer();
            initialized = 0;
            tracking = 0;
            active = 0;
            first_edge = 0;
            last_edge = 0;
            latest_exit = 0;
            clock_error = 0;
            foreach (state[i]) begin
                state[i] = IDLE;
                has_prepare[i] = 0;
                prev[i] = STOP;
                since_ps[i] = 0;
            end
            foreach (raw[i]) raw[i].delete();
        endfunction

        local function void finish_lane(int i, r1_burst b);
            int first_one = -1, sync_at = -1, trail = -1;
            int ui = cfg.ui_ps;
            int distance = 2;
            logic [7:0] word;
            time sync_start;
            raw_bits[i] = raw[i].size();
            payload_bits[i] = 0;
            for (int j=0; j<raw_bits[i]; j++) begin
                if (first_one < 0 && raw[i][j].value === 1'b1) first_one = j;
                if (j && raw[i][j].value !== raw[i][j-1].value) trail = j;
            end
            // A one-bit leader error can move the first one from UI 3 to 0..4.
            // Never scan a later transition for a replacement leader.
            for (int k=first_one-4; k<=first_one; k++) begin
                int errors;
                if (k<0 || k+8>raw_bits[i] || !raw[i][k].rising) continue;
                for (int j=0;j<8;j++) word[j] = raw[i][k+j].value;
                errors = $countones(word ^ 8'hb8);
                diag.observe("D_WINDOW",i,$sformatf("ui=%0d leader=%h",k,word));
                if (!$isunknown(word) && errors<distance) begin
                    sync_at = k;
                    distance = errors;
                end
            end
            if (sync_at<0) begin
                diag.fail("D_SOT",i,$sformatf("first_one=%0d raw_bits=%0d",first_one,raw_bits[i]));
                return;
            end
            if (distance) diag.fail("D_SOT_SOFT",i,$sformatf("leader_ui=%0d",sync_at));
            sync_start = raw[i][sync_at].stamp - ui/2;
            if (has_prepare[i]) measure("D_PREPARE_ZERO",i,prepare_at[i],sync_start,145000+10*ui);
            if (trail<=sync_at+8 || raw[i][trail].stamp != changed[i]+ui/2) begin
                diag.fail("D_TRAIL",i,$sformatf("last_transition_ps=%0d trail_ui=%0d",changed[i],trail));
                return;
            end
            measure("D_TRAIL",i,changed[i],$time,60000+4*ui,105000+12*ui);
            payload_bits[i] = trail-sync_at-8;
            diag.observe("D_EOT",i,$sformatf("raw_bits=%0d payload_bits=%0d last=%b trail=%b",
                raw_bits[i],payload_bits[i],raw[i][trail-1].value,raw[i][trail].value));
            if (payload_bits[i]%8) diag.fail("D_ALIGN",i,$sformatf("bits=%0d",payload_bits[i]));
            for (int j=sync_at+8; j+8<=trail; j+=8) begin
                int beat = (j-sync_at-8)/8;
                for (int k=0;k<8;k++) word[k] = raw[i][j+k].value;
                b.add(i,{8'b0,word},0,3,$isunknown(word),beat,0,raw[i][j].stamp);
                diag.observe("D_BYTE",i,$sformatf("ui=%0d beat=%0d offset=%0d byte=%h time_ps=%0d",
                    j,beat,beat*N+i,word,raw[i][j].stamp));
            end
        endfunction

        local function void sample_clock(pair_t pins);
            int ui = cfg.ui_ps;
            if (!first_edge) begin
                if (pins != ONE) diag.fail("D_FIRST",-1,"expected rising edge");
                first_edge = $time;
                if (has_prepare[N]) measure("D_CLK_PREPARE_ZERO",N,prepare_at[N],first_edge,300000);
            end else if (!clock_error)
                measure("D_UI",N,last_edge,$time,ui,ui);
            last_edge = $time;
            clock_error = 0;
            for (int i=0;i<N;i++) begin
                if (state[i]!=HS || (has_prepare[i] && $time<prepare_at[i]+settle_ps)) continue;
                raw[i].push_back({$time,pins[1],vif.data[i][1]});
                if (pins[1]) rises[i]++; else falls[i]++;
                diag.observe("D_DDR",i,$sformatf("ui=%0d clk=%b data=%b",raw[i].size()-1,pins,vif.data[i]));
            end
        endfunction

        local function void transition(int i, pair_t pins, r1_burst b);
            int ui = cfg.ui_ps;
            int lane = i==N ? -1 : i;
            pair_t old = prev[i];
            prev[i] = pins;
            diag.observe("D_PIN",lane,$sformatf("%b->%b",old,pins));
            if (!initialized) begin
                measure("D_INIT",N,stop_at,$time,100000001);
                initialized = 1;
            end
            if (i<N && !active && pins!==STOP) begin
                active = 1;
                b.start_ps = $time;
                b.epoch = diag.epoch;
                b.burst_id = diag.burst_id;
                for (int j=0;j<N;j++) begin
                    raw[j].delete();
                    rises[j] = 0;
                    falls[j] = 0;
                    raw_bits[j] = 0;
                    payload_bits[j] = 0;
                    settled[j] = 0;
                end
            end
            if (pins===STOP) begin
                if (state[i]!=HS) diag.fail("D_SEQUENCE",lane,"early Stop");
                else if (i==N) begin
                    if (!last_edge || old!==ZERO || active)
                        diag.fail("D_CLK_EXIT",-1,"expected HS-0 after data");
                    if (last_edge) begin
                        if (latest_exit) measure("D_POST",N,latest_exit,last_edge,60000+52*ui);
                        measure("D_CLK_TRAIL",N,last_edge,$time,60000);
                    end
                    first_edge = 0;
                    last_edge = 0;
                    latest_exit = 0;
                end else begin
                    finish_lane(i,b);
                    latest_exit = $time;
                end
                state[i] = i==N ? IDLE : DONE;
                since_ps[i] = $time;
            end else if (pins===RQ) begin
                if (state[i]!=IDLE) diag.fail("D_SEQUENCE",lane,"unexpected LP-01");
                if (since_ps[i]) measure("D_EXIT",i,since_ps[i],$time,100000);
                if (i<N) begin
                    if (!cfg.continuous_clock && latest_exit)
                        diag.fail("D_CLK_MODE",i,"clock never stopped between bursts");
                    if (!first_edge) diag.fail("D_PRE",i,"clock absent");
                    else measure("D_PRE",i,first_edge,$time,8*ui);
                end
                state[i] = REQUEST;
                has_prepare[i] = 0;
                since_ps[i] = $time;
            end else if (pins===PREP) begin
                if (state[i]!=REQUEST) diag.fail("D_SEQUENCE",lane,"missing LP-01");
                else measure("D_LPX",i,since_ps[i],$time,50000);
                prepare_at[i] = $time;
                has_prepare[i] = 1;
                state[i] = PREPARE;
                since_ps[i] = $time;
            end else if (pins[2]===1'b1) begin
                if (pins!==ZERO && pins!==ONE) diag.fail("D_PAIR",lane,$sformatf("pins=%b",pins));
                if (state[i]!=HS) begin
                    if (state[i]!=PREPARE || pins!==ZERO)
                        diag.fail("D_SEQUENCE",lane,"expected LP-00 then HS-0");
                    else if (i==N) measure("D_CLK_PREPARE",i,prepare_at[i],$time,38000,95000);
                    else measure("D_PREPARE",i,prepare_at[i],$time,40000+4*ui,85000+6*ui);
                    state[i] = HS;
                    since_ps[i] = $time;
                    if (i==N) clock_error = 0;
                    else changed[i] = $time;
                end else if (i==N) begin
                    if (old[1] !== pins[1]) sample_clock(pins);
                end else if (old[1] !== pins[1]) begin
                    changed[i] = $time;
                    if (last_edge && !clock_error) measure("D_PHASE",i,last_edge,$time,ui/2,ui/2);
                end
            end else diag.fail("D_PAIR",lane,$sformatf("pins=%b",pins));
        endfunction

        local function void watchdog(r1_burst b);
            int ui = cfg.ui_ps;
            if (state[N]!=IDLE && !clock_error) begin
                if (!last_edge && $time-since_ps[N]>1000000) begin
                    diag.fail("D_NO_EDGE",-1,"clock startup timeout");
                    clock_error = 1;
                end else if (last_edge && $time-last_edge>ui &&
                             (active || prev[N]!==ZERO || $time-last_edge>1000000)) begin
                    diag.fail("D_CLOCK_LOSS",-1,$sformatf("last_edge_ps=%0d",last_edge));
                    clock_error = 1;
                end
            end
            if (!active) return;
            for (int i=0;i<N;i++) begin
                if (state[i]==DONE) continue;
                if ((state[i]!=HS && $time-b.start_ps>1000000) ||
                    (state[i]==HS && $time-since_ps[i]>(65541*8+16)*ui+1000000)) begin
                    diag.fail("D_LANE_TIMEOUT",i,$sformatf("state=%s",state[i].name()));
                    state[i] = DONE;
                end
            end
        endfunction

        virtual task capture(output r1_burst b);
            check_config();
            b = new();
            if (!tracking) begin
                clear_observer();
                wait (vif.rst_n===1'b1 && vif.clk===STOP && vif.data==={N{STOP}});
                tracking = 1;
                stop_at = $time;
            end
            forever begin
                bit complete;
                time delay_ps = cfg.ui_ps+1;
                for (int i=0;i<N;i++)
                    if (state[i]==HS && has_prepare[i] && !settled[i] && prepare_at[i]+settle_ps>$time &&
                        prepare_at[i]+settle_ps-$time<delay_ps)
                        delay_ps = prepare_at[i]+settle_ps-$time;
                fork
                    begin
                        fork
                            @(vif.clk or vif.data or vif.rst_n);
                            begin
                                if (active || state[N]!=IDLE) #(delay_ps);
                                else wait (vif.rst_n!==1'b1);
                            end
                        join_any
                        disable fork;
                    end
                join
                if (vif.rst_n!==1'b1) begin
                    diag.observe("D_ABORT",-1,$sformatf("active=%b",active));
                    clear_observer();
                    b = null;
                    return;
                end
                if (prev[N]!==vif.clk) transition(N,vif.clk,b);
                for (int i=0;i<N;i++)
                    if (prev[i]!==vif.data[i]) transition(i,vif.data[i],b);
                watchdog(b);
                complete = active;
                for (int i=0;i<N;i++) begin
                    if (state[i]==HS && has_prepare[i] && !settled[i] && $time>=prepare_at[i]+settle_ps) begin
                        settled[i] = 1;
                        measure("D_SETTLE",i,prepare_at[i],$time,85000+6*cfg.ui_ps,145000+10*cfg.ui_ps);
                    end
                    complete &= state[i]==DONE;
                end
                if (complete) begin
                    active = 0;
                    b.end_ps = $time;
                    for (int i=0;i<N;i++) state[i] = IDLE;
                    return;
                end
            end
        endtask
    endclass
endpackage
