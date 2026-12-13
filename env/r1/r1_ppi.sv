`timescale 1ps/1ps

package r1_ppi_bus_pkg;
    localparam int N = `R1_N, W = `R1_W;
`ifdef R1_CPHY
    localparam bit C = 1;
`else
    localparam bit C = 0;
`endif
    localparam int U = C ? 16 : 8, S = W/U;
    typedef struct packed {
        logic active, ready, gate, stop, soft_err, hard_err;
        logic clk_req, clk_ready;
        logic [1:0] preamble;
        logic [W-1:0] data;
        logic [S-1:0] valid, sync, invalid;
        logic [S-1:0][2:0] kind;
    } ppi_sample;
endpackage

interface r1_ppi_if(input logic rst_n);
    import r1_ppi_bus_pkg::*;
    logic Enable;
    wire enabled = rst_n && Enable;
    logic [N-1:0] Stopstate;
    logic TxWordClkHS, TxClkRequestHS, TxClkReadyHS, ClkStopstate;
    logic [N-1:0] TxRequestHS, TxDataTransferEnHS, allow_word;
    wire [N-1:0] TxReadyHS;
`ifndef R1_EXTERNAL_READY
    assign TxReadyHS = allow_word & TxRequestHS & {N{C || TxClkReadyHS}};
`endif
    logic [N-1:0][W-1:0] TxDataHS, RxDataHS;
    logic [N-1:0][S-1:0] TxWordValidHS, TxSendSyncHS, RxValidHS, RxInvalidCodeHS;
    logic [N-1:0][S-1:0][2:0] TxSyncTypeHS, RxSyncTypeHS;
    logic [N-1:0][1:0] TxPreambleTypeHS;
    logic [N-1:0] RxWordClkHS, RxActiveHS, ErrSotHS, ErrSotSyncHS;
    logic [N-1:0][(C ? S : 1)-1:0] RxSyncHS;
    logic RxClkActiveHS;

    modport tx_sink_mp(input rst_n, Enable, TxRequestHS, TxDataTransferEnHS,
        TxDataHS, TxWordValidHS, TxSendSyncHS, TxSyncTypeHS, TxPreambleTypeHS,
        TxClkRequestHS, TxReadyHS, output TxWordClkHS, TxClkReadyHS,
        ClkStopstate, Stopstate, allow_word);
    modport rx_source_mp(input rst_n, Enable, output RxWordClkHS, RxActiveHS,
        RxDataHS, RxValidHS, RxSyncHS, RxSyncTypeHS, RxInvalidCodeHS, ErrSotHS,
        ErrSotSyncHS, RxClkActiveHS, Stopstate);
    modport tap_mp(input rst_n, Enable, Stopstate, TxWordClkHS, TxClkRequestHS,
        TxClkReadyHS, ClkStopstate, TxRequestHS, TxDataTransferEnHS, TxReadyHS,
        TxDataHS, TxWordValidHS, TxSendSyncHS, TxSyncTypeHS, TxPreambleTypeHS,
        RxWordClkHS, RxActiveHS, RxDataHS, RxValidHS, RxSyncHS, RxSyncTypeHS,
        RxInvalidCodeHS, ErrSotHS, ErrSotSyncHS, RxClkActiveHS);

    // Publish all coincident snapshots before waking the read-only consumer.
    ppi_sample tx[N], rx[N];
    r1_types_pkg::r1_diag checks;
    int unsigned attempts[string];
    function automatic void record(string id, int lane, bit ok, string detail);
        if (checks != null) begin
            attempts[id]++;
            if (!ok) checks.fail(id,lane,detail);
        end
    endfunction
    bit tx_tick;
    bit [N-1:0] rx_tick;
    clocking tx_cb @(posedge TxWordClkHS);
        default input #1step;
        input TxRequestHS, TxReadyHS, TxDataTransferEnHS, Stopstate,
            TxClkRequestHS, TxClkReadyHS, TxPreambleTypeHS, TxDataHS,
            TxWordValidHS, TxSendSyncHS, TxSyncTypeHS;
    endclocking
    always @(tx_cb) begin
        for (int i=0; i<N; i++)
            tx[i] = '{tx_cb.TxRequestHS[i], tx_cb.TxReadyHS[i],
                tx_cb.TxDataTransferEnHS[i], tx_cb.Stopstate[i], 1'b0, 1'b0,
                tx_cb.TxClkRequestHS, tx_cb.TxClkReadyHS, tx_cb.TxPreambleTypeHS[i],
                tx_cb.TxDataHS[i], tx_cb.TxWordValidHS[i], tx_cb.TxSendSyncHS[i],
                '0, tx_cb.TxSyncTypeHS[i]};
        tx_tick <= !tx_tick;
    end
    for (genvar g=0; g<N; g++) begin : rx_domain
        wire tx_accept = TxRequestHS[g] && TxReadyHS[g] && TxDataTransferEnHS[g];
        wire [S-1:0] tx_mask = TxWordValidHS[g];
        wire [S-1:0] rx_mask = RxValidHS[g];
        wire tx_mask_check = tx_accept && !(C && |(TxSendSyncHS[g] & ~tx_mask));
        wire rx_mask_check = RxActiveHS[g] && !ErrSotSyncHS[g] &&
            (C ? !(|(RxSyncHS[g] & ~rx_mask)) : !RxSyncHS[g]);
        // The tap owns the reporting handle; assertions never write a DUT signal.
        bit requested;
        always @(posedge TxWordClkHS or negedge enabled)
            requested <= enabled && TxRequestHS[g];
        wire first_request = TxRequestHS[g] && !requested;
        a_stop: assert property (@(posedge TxWordClkHS) disable iff (!enabled)
            first_request |-> Stopstate[g])
            begin if ($sampled(first_request))
                record("PPI_STOP",g,1,""); end
            else record("PPI_STOP",g,0,"request outside Stop");
        a_tx_mask: assert property (@(posedge TxWordClkHS) disable iff (!enabled)
            tx_mask_check |-> tx_mask != 0 && (tx_mask & (tx_mask+1)) == 0)
            begin if ($sampled(tx_mask_check)) record("PPI_MASK",g,1,""); end
            else record("PPI_MASK",g,0,$sformatf("TX valid=%b",$sampled(tx_mask)));
        a_rx_mask: assert property (@(posedge RxWordClkHS[g]) disable iff (!enabled)
            rx_mask_check |-> rx_mask != 0 && (rx_mask & (rx_mask+1)) == 0)
            begin if ($sampled(rx_mask_check)) record("PPI_MASK",g,1,""); end
            else record("PPI_MASK",g,0,$sformatf("RX valid=%b",$sampled(rx_mask)));
        a_lost: assert property (@(posedge RxWordClkHS[g]) disable iff (!enabled)
            ErrSotSyncHS[g] |-> !(ErrSotHS[g] || RxSyncHS[g] || rx_mask))
            begin if ($sampled(ErrSotSyncHS[g])) record("PPI_ERROR_COMBO",g,1,""); end
            else record("PPI_ERROR_COMBO",g,0,"hard error with data/sync");
        clocking cb @(posedge RxWordClkHS[g]);
            default input #1step;
            input RxActiveHS, Stopstate, ErrSotHS, ErrSotSyncHS, RxClkActiveHS,
                RxDataHS, RxValidHS, RxSyncHS, RxInvalidCodeHS, RxSyncTypeHS;
        endclocking
        always @(cb) begin
            rx[g] = '{cb.RxActiveHS[g], 1'b1, 1'b1, cb.Stopstate[g],
                cb.ErrSotHS[g], cb.ErrSotSyncHS[g], cb.RxClkActiveHS, 1'b1,
                '0, cb.RxDataHS[g], cb.RxValidHS[g], S'(cb.RxSyncHS[g]),
                cb.RxInvalidCodeHS[g], cb.RxSyncTypeHS[g]};
            rx_tick[g] <= !rx_tick[g];
        end
    end
endinterface

package r1_ppi_pkg;
    import r1_types_pkg::*;
    import r1_ppi_bus_pkg::*;

    class r1_ppi_port extends r1_port;
        virtual r1_ppi_if vif;
        local bit armed, closed, quarantine;
        local bit [N-1:0] rx_running;
        local time origin;
        local int unsigned edges[N];

        virtual function void check_config();
            if (cfg == null || diag == null || vif == null)
                $fatal(1,"PPI binding missing");
            if (cfg.n != N || cfg.w != W || (cfg.phy == R1_C) != C ||
                cfg.access_mode != R1_PPI || cfg.invalid_reason() != "")
                $fatal(1, "PPI configuration mismatch N=%0d W=%0d C=%b %s",
                       N, W, C, cfg.invalid_reason());
        endfunction

        local function int unsigned stall(int i, int beat);
            return i == cfg.stall_lane && beat == cfg.stall_beat ? cfg.stall_cycles : 0;
        endfunction

        local task respond();
            int unsigned accepted[N], left[N];
            for (int i=0; i<N; i++) begin
                left[i] = stall(i,0);
                vif.allow_word[i] = !left[i];
            end
            forever begin
                @(vif.tx_tick);
                if (!armed || vif.enabled !== 1'b1) continue;
                if (!C) begin
                    vif.TxClkReadyHS = vif.tx[0].clk_req;
                    vif.ClkStopstate = !vif.tx[0].clk_req;
                end
                for (int i=0; i<N; i++) begin
                    ppi_sample p = vif.tx[i];
                    vif.Stopstate[i] = !p.active;
                    if (!p.active) begin
                        accepted[i] = 0;
                        left[i] = stall(i,0);
                    end else if (p.gate) begin
                        if (p.ready) begin
                            accepted[i]++;
                            left[i] = stall(i,accepted[i]);
                        end else if (left[i]) left[i]--;
                    end
                    vif.allow_word[i] = !left[i];
                end
            end
        endtask

        local function void clear_outputs(bit tx);
            armed = 0;
            vif.Stopstate = '0;
            if (tx) begin
                vif.TxWordClkHS = 0;
                vif.allow_word = '0;
                vif.TxClkReadyHS = 0;
                vif.ClkStopstate = 0;
            end else begin
                rx_running = '0;
                vif.RxWordClkHS = '0;
                vif.RxClkActiveHS = 0;
                vif.RxActiveHS = '0;
                vif.RxValidHS = '0;
                vif.RxSyncHS = '0;
                vif.RxSyncTypeHS = '0;
                vif.RxInvalidCodeHS = '0;
                vif.RxDataHS = '0;
                vif.ErrSotHS = '0;
                vif.ErrSotSyncHS = '0;
            end
        endfunction

        local task service(bit tx);
            time half_period = cfg.word_ps()/2;
            clear_outputs(tx);
            while (!closed) begin
                wait (vif.enabled === 1'b1 || closed);
                fork
                    begin
                        #(cfg.init_ps);
                        origin = $time;
                        vif.Stopstate = '1;
                        if (tx) begin
                            vif.ClkStopstate = !C;
                            fork
                                forever #half_period vif.TxWordClkHS = !vif.TxWordClkHS;
                                respond();
                            join_none
                        end else begin
                            vif.RxClkActiveHS = !C && cfg.continuous_clock;
                            for (int i=0; i<N; i++) fork
                                automatic int lane = i;
                                begin
                                    #(cfg.rx_delay_ps[lane]);
                                    forever begin
                                        #half_period;
                                        if (cfg.continuous_clock || rx_running[lane] || vif.RxWordClkHS[lane])
                                            vif.RxWordClkHS[lane] = !vif.RxWordClkHS[lane];
                                    end
                                end
                            join_none
                        end
                        armed = 1;
                        wait fork;
                    end
                    wait (vif.enabled !== 1'b1 || closed);
                join_any
                disable fork;
                clear_outputs(tx);
            end
        endtask

        virtual task run_responder();
            check_config();
`ifdef R1_EXTERNAL_READY
            $fatal(1,"external Ready requires a passive PPI tap");
`endif
            if (cfg.dut_dir == R1_DUT_TX) service(1);
        endtask

        virtual task wait_abort();
            wait (vif.enabled === 1'b1);
            wait (vif.enabled !== 1'b1);
        endtask

        virtual task init_source();
            check_config();
            closed = 0;
            if (cfg.dut_dir == R1_DUT_RX) begin
                fork service(0); join_none
                wait (armed);
            end else begin
`ifdef R1_SELFTEST
                vif.TxRequestHS = '0;
                vif.TxClkRequestHS = 0;
                vif.TxWordValidHS = '0;
                vif.TxSendSyncHS = '0;
                vif.TxDataTransferEnHS = '1;
                vif.TxPreambleTypeHS = '0;
                vif.TxSyncTypeHS = '0;
                vif.TxDataHS = '0;
                wait (&vif.Stopstate === 1'b1);
`else
                diag.fail("PPI_ROLE",-1,"TX controller player requires R1_SELFTEST");
`endif
            end
        endtask

        virtual task close_source();
            closed = 1;
`ifdef R1_SELFTEST
            if (cfg.dut_dir == R1_DUT_TX) vif.TxClkRequestHS = 0;
`endif
        endtask

        local function bit inject(string name, int i, int idx);
            if (cfg.fault != name || i != cfg.fault_lane || idx != cfg.fault_index) return 0;
            diag.hit(name,i,$sformatf("index=%0d",idx));
            return 1;
        endfunction

        local function ppi_sample pack_word(r1_burst b, int i, int beat, bit rx);
            ppi_sample p = '0;
            p.data = 'x;
            for (int j=0; j<S; j++) begin
                int k = beat*S+j-(C && rx);
                r1_token t;
                if (k >= b.lanes[i].size()) break;
                p.valid[j] = 1;
                if (k < 0) begin
                    p.sync[j] = 1;
                    p.kind[j] = 3;
                    continue;
                end
                t = b.lanes[i][k];
                p.sync[j] = t.sync;
                if (t.sync) begin
                    p.kind[j] = inject("ppi_sync_type",i,k) ? 2 : t.sync_type;
                    if (inject("ppi_sync_mask",i,k)) p.valid[j] = 0;
                end else begin
                    p.data[j*U+:U] = t.data[U-1:0];
                    if (rx && C) p.invalid[j] = t.invalid || inject("ppi_invalid",i,k);
                    if (inject("ppi_x",i,k)) p.data[j*U] = 1'bx;
                    if (inject("ppi_mask",i,k)) p.valid[j] = 0;
                end
            end
            if (inject("ppi_zero",i,beat)) p.valid = 0;
            return p;
        endfunction

        local task drive_rx(r1_burst b, int i);
            bit hard_err;
            #(cfg.rx_delay_ps[i]+1);
            rx_running[i] = 1;
            vif.Stopstate[i] = 0;
            vif.RxActiveHS[i] = 1;
            hard_err = inject("ppi_hard",i,0);
            vif.ErrSotSyncHS[i] = hard_err;
            vif.ErrSotHS[i] = inject("ppi_soft",i,0);
            if (!C || hard_err) begin
                vif.RxSyncHS[i] = !hard_err;
                @(negedge vif.RxWordClkHS[i]);
                vif.RxSyncHS[i] = 0;
                vif.ErrSotHS[i] = 0;
                vif.ErrSotSyncHS[i] = 0;
            end
            if (!hard_err)
                for (int beat=0; beat*S < b.lanes[i].size()+C; beat++) begin
                    ppi_sample p = pack_word(b,i,beat,1);
                    vif.RxDataHS[i] = p.data;
                    vif.RxValidHS[i] = p.valid;
                    vif.RxSyncHS[i] = p.sync;
                    vif.RxSyncTypeHS[i] = p.kind;
                    vif.RxInvalidCodeHS[i] = p.invalid;
                    @(negedge vif.RxWordClkHS[i]);
                    vif.ErrSotHS[i] = 0;
                end
            vif.RxActiveHS[i] = 0;
            vif.RxValidHS[i] = 0;
            vif.RxSyncHS[i] = 0;
            vif.RxInvalidCodeHS[i] = 0;
            vif.Stopstate[i] = 1;
            @(posedge vif.RxWordClkHS[i]);
            rx_running[i] = 0;
        endtask

`ifdef R1_SELFTEST
        local task play_tx(r1_burst b, int i);
            vif.TxRequestHS[i] = 1;
            for (int beat=0; beat*S < b.lanes[i].size(); beat++) begin
                ppi_sample p = pack_word(b,i,beat,0);
                int waits = 0;
                vif.TxWordValidHS[i] = p.valid;
                vif.TxSendSyncHS[i] = p.sync;
                vif.TxSyncTypeHS[i] = p.kind;
                if (beat == 0 && inject("ppi_gate",i,0)) begin
                    vif.TxDataTransferEnHS[i] = 0;
                    @(negedge vif.TxWordClkHS);
                    vif.TxDataTransferEnHS[i] = 1;
                end
                forever begin
                    vif.TxDataHS[i] = p.data;
                    vif.TxSyncTypeHS[i] = p.kind;
                    if (waits == 2 && inject("ppi_hold",i,beat)) begin
                        if (p.sync[0]) vif.TxSyncTypeHS[i][0] = ~p.kind[0];
                        else vif.TxDataHS[i][0] = ~p.data[0];
                    end
                    @(vif.tx_tick);
                    if (vif.tx[i].ready && vif.tx[i].gate) begin
                        @(negedge vif.TxWordClkHS);
                        break;
                    end
                    waits++;
                    @(negedge vif.TxWordClkHS);
                    if (waits > cfg.wait_limit+1) begin
                        vif.TxRequestHS[i] = 0;
                        return;
                    end
                end
            end
            vif.TxRequestHS[i] = 0;
            vif.TxWordValidHS[i] = 0;
            vif.TxSendSyncHS[i] = 0;
            @(vif.tx_tick);
        endtask
`endif

        local task transmit(r1_burst b);
            if (cfg.dut_dir == R1_DUT_RX) begin
                wait (armed);
                #(cfg.word_ps() - ($time-origin)%cfg.word_ps());
                vif.RxClkActiveHS = !C;
                for (int i=0; i<N; i++) fork
                    automatic int lane = i;
                    drive_rx(b,lane);
                join_none
                wait fork;
                if (!cfg.continuous_clock) vif.RxClkActiveHS = 0;
            end else begin
`ifdef R1_SELFTEST
                wait (&vif.Stopstate === 1'b1);
                @(negedge vif.TxWordClkHS);
                if (!C && !vif.TxClkRequestHS) begin
                    vif.TxClkRequestHS = 1;
                    @(negedge vif.TxWordClkHS);
                end
                for (int i=0; i<N; i++) fork
                    automatic int lane = i;
                    play_tx(b,lane);
                join_none
                wait fork;
                if (!C && !cfg.continuous_clock) begin
                    @(negedge vif.TxWordClkHS);
                    vif.TxClkRequestHS = 0;
                    @(vif.tx_tick);
                end
`else
                diag.fail("PPI_ROLE",-1,"cannot drive a TX DUT");
`endif
            end
        endtask

        virtual task send(input r1_burst b);
            time budget = 0;
            for (int i=0; i<N; i++) begin
                time words = (b.lanes[i].size()+C+S-1)/S;
                time bound = cfg.rx_delay_ps[i]+(words+cfg.wait_limit+8)*cfg.word_ps();
                if (bound > budget) budget = bound;
            end
            fork begin
                fork
                    transmit(b);
                    wait (vif.enabled !== 1'b1 || closed);
                    begin
                        #(budget+cfg.init_ps);
                        diag.fail("PPI_SEND_TIMEOUT",-1,$sformatf("budget_ps=%0d",budget+cfg.init_ps));
                    end
                join_any
                disable fork;
`ifdef R1_SELFTEST
                if (cfg.dut_dir == R1_DUT_TX && vif.enabled !== 1'b1) begin
                    vif.TxRequestHS = 0;
                    vif.TxClkRequestHS = 0;
                    vif.TxWordValidHS = 0;
                    vif.TxSendSyncHS = 0;
                    vif.TxDataTransferEnHS = '1;
                end
`endif
            end join
        endtask

        local function bit held(ppi_sample a, ppi_sample p);
            if (p.valid !== a.valid || p.gate !== a.gate) return 0;
            if (C && (a.sync !== p.sync || a.preamble !== p.preamble)) return 0;
            for (int j=0; j<S; j++) if (a.valid[j]) begin
                if (C && a.sync[j]) begin
                    if (a.kind[j] !== p.kind[j]) return 0;
                end else if (a.data[j*U+:U] !== p.data[j*U+:U]) return 0;
            end
            return 1;
        endfunction

        local function void unpack_word(r1_burst b, int i, ppi_sample p, int beat, bit rx);
            if ($isunknown(p.valid) || (C && $isunknown(p.sync)) ||
                (C && rx && $isunknown(p.invalid)))
                diag.fail("PPI_X",i,$sformatf("beat=%0d mask/command",beat));
            for (int j=0; j<S; j++) begin
                string loc = $sformatf("beat=%0d slot=%0d",beat,j);
                bit s0 = C && rx && beat == 0 && j == 0;
                bit sync = C && p.sync[j] === 1'b1;
                logic [15:0] data = 16'(p.data[j*U+:U]);
                if (C && rx && p.invalid[j] && (!p.valid[j] || sync))
                    diag.fail("PPI_INVALID_SLOT",i,loc);
                if (sync && p.valid[j] !== 1'b1) diag.fail("PPI_SYNC_MASK",i,loc);
                if (p.valid[j] !== 1'b1) continue;
                if (C && sync != (s0 || beat*S+j == 3+rx))
                    diag.fail("PPI_SYNC_POS",i,loc);
                if (sync) begin
                    if (p.kind[j] !== 3) diag.fail("PPI_SYNC_TYPE",i,loc);
                    if (!s0) b.add(i,0,1,p.kind[j],0,beat,j,$time);
                end else begin
                    if ($isunknown(data)) diag.fail("PPI_X",i,loc);
                    if (C && rx && p.invalid[j]) diag.fail("PPI_INVALID",i,loc);
                    b.add(i,data,0,3,C && rx && p.invalid[j],beat,j,$time);
                end
            end
        endfunction

        local bit [N-1:0] started, ended, expired;
        local int unsigned beats[N], peak[N];
        local time last_edge[N];
        local bit overflow[N];
        local time first;

        local function void alignment(int i);
            int unsigned floor = beats[i];
            for (int k=0; k<N; k++)
                if (!ended[k] && beats[k] < floor) floor = beats[k];
            if (beats[i]-floor > peak[i]) peak[i] = beats[i]-floor;
            if (peak[i] > cfg.fifo_depth && !overflow[i]) begin
                overflow[i] = 1;
                diag.fail("PPI_OVERFLOW",i,$sformatf("peak=%0d progress=%p",peak[i],beats));
            end
        endfunction

        local task sample_lane(r1_burst b, int i, bit rx);
            ppi_sample p, saved;
            bit waiting, partial, lost;
            int unsigned waits, gates;
            forever begin
                if (rx) @(vif.rx_tick[i]); else @(vif.tx_tick);
                // A restarted clock after the watchdog fired is not another
                // sample of the old burst, even if another lane is still busy.
                if (expired[i]) return;
                if (vif.enabled !== 1'b1) continue;
                if (started[i] && !ended[i] && $time-last_edge[i] != cfg.word_ps())
                    diag.fail("PPI_PERIOD",i,$sformatf("expected=%0d actual=%0d",cfg.word_ps(),$time-last_edge[i]));
                last_edge[i] = $time;
                edges[i]++;
                p = rx ? vif.rx[i] : vif.tx[i];
                if ($isunknown({p.active,p.stop}) || (!C && $isunknown({p.clk_req,p.clk_ready})) ||
                    (!rx && $isunknown({p.ready,p.gate})) ||
                    (rx && $isunknown({p.soft_err,p.hard_err,p.valid,p.sync})))
                    diag.fail("PPI_X",i,"unknown control");
                if (rx && !p.active && (p.valid || p.sync || p.soft_err || p.hard_err ||
                    (C && p.invalid))) diag.fail("PPI_IDLE",i,"RX indication outside Active");
                if (!started[i] && !p.active) continue;
                if (ended[i] && !p.active) continue;
                diag.observe("PPI_EDGE",i,$sformatf(
                    "rx=%b edge=%0d beat=%0d active=%b stop=%b ready=%b gate=%b data=%h valid=%b sync=%b type=%h invalid=%b soft=%b hard=%b clk=%b/%b",
                    rx,edges[i],beats[i],p.active,p.stop,p.ready,p.gate,p.data,p.valid,
                    p.sync,p.kind,p.invalid,p.soft_err,p.hard_err,p.clk_req,p.clk_ready));
                if (ended[i]) begin
                    if (p.active) diag.fail("PPI_REPEAT",i,"restart before peer end");
                    continue;
                end
                if (!p.active) begin
                    if (waiting || (!beats[i] && !lost))
                        diag.fail("PPI_EARLY_END",i,"request or active withdrawn");
                    ended[i] = 1;
                    diag.observe("PPI_END",i,$sformatf("beats=%0d peak=%0d",beats[i],peak[i]));
                    continue;
                end
                if (!started[i]) begin
                    if (!started) begin
                        first = $time;
                        b.start_ps = first;
                        b.epoch = diag.epoch;
                        b.burst_id = diag.burst_id;
                    end
                    started[i] = 1;
                    diag.observe("PPI_START",i,$sformatf("offset_ps=%0d",$time-first));
                    if (rx) begin
                        if (p.hard_err) begin
                            lost = 1;
                            diag.fail("PPI_SOT_SYNC",i,"lost synchronization");
                            continue;
                        end
                        if (p.soft_err) diag.fail("PPI_SOT",i,"low confidence");
                        if (!C) begin
                            if (p.sync !== 1 || p.valid || p.clk_req !== 1'b1)
                                diag.fail("PPI_D_SYNC",i,"expected isolated D sync");
                            continue;
                        end
                        if (p.sync[0] !== 1'b1) diag.fail("PPI_S0",i,"missing initial sync");
                    end
                end else if (rx && (p.soft_err || p.hard_err || lost || (!C && p.sync))) begin
                    diag.fail("PPI_ERROR_COMBO",i,"unexpected sync/error during stream");
                    if (lost || p.hard_err) begin
                        lost = 1;
                        continue;
                    end
                end
                if (!C && p.clk_req !== 1'b1)
                    diag.fail("PPI_CLOCK",i,"D clock does not cover data");
                if (!rx) begin
                    if (C && p.preamble !== 0) diag.fail("PPI_PREAMBLE",i,"expected 00");
                    if (waiting && !held(saved,p)) diag.fail("PPI_HOLD",i,
                        $sformatf("edge=%0d beat=%0d expected=%h got=%h",edges[i],beats[i],saved,p));
                    if (p.gate !== 1'b1) begin
                        if (beats[i] || waiting) diag.fail("PPI_GATE",i,"gate dropped");
                        gates++;
                        diag.observe("PPI_GATE_WAIT",i,$sformatf("edge=%0d waits=%0d",edges[i],gates));
                        if (gates == cfg.wait_limit+1) diag.fail("PPI_GATE_TIMEOUT",i,"start gated");
                        if (gates > cfg.wait_limit+1) expired[i] = 1;
                        continue;
                    end
                    if (p.ready !== 1'b1) begin
                        if (!waiting) begin
                            saved = p;
                            if (!p.valid || $isunknown(p.valid) || (C && $isunknown(p.sync)))
                                diag.fail("PPI_FIRST_WORD",i,"missing or unknown waiting mask");
                            for (int j=0; j<S; j++) if (p.valid[j]) begin
                                if (C && p.sync[j] ? $isunknown(p.kind[j]) :
                                    $isunknown(p.data[j*U+:U]))
                                    diag.fail("PPI_X",i,$sformatf("waiting slot=%0d",j));
                            end
                        end
                        waiting = 1;
                        waits++;
                        diag.observe("PPI_WAIT",i,$sformatf("edge=%0d beat=%0d waits=%0d",edges[i],beats[i],waits));
                        if (waits == cfg.wait_limit+1) diag.fail("PPI_READY_TIMEOUT",i,"Ready low");
                        if (waits > cfg.wait_limit+1) expired[i] = 1;
                        continue;
                    end
                    if (!C && p.clk_ready !== 1'b1)
                        diag.fail("PPI_CLOCK",i,"accepted before D clock Ready");
                    waiting = 0;
                    waits = 0;
                end
                if (partial) diag.fail("PPI_PARTIAL",i,"data after partial beat");
                partial = !(&p.valid) && !(C && |(p.sync & ~p.valid));
                if (!overflow[i]) unpack_word(b,i,p,beats[i],rx);
                beats[i]++;
                // At most a 16-bit WC plus header, CRC, sync and lane padding.
                if (beats[i]*S > 65535+16) begin
                    diag.fail("PPI_NO_END",i,"burst exceeds maximum packet size");
                    expired[i] = 1;
                    return;
                end
                if (rx) alignment(i);
            end
        endtask

        local task watchdog(bit rx);
            time period = cfg.word_ps();
            wait (started != 0 || expired != 0);
            if (rx) begin
                #(cfg.skew_limit*period+1);
                for (int i=0; i<N; i++) if (!started[i])
                    diag.fail("PPI_SKEW",i,$sformatf("first=%0d deadline=%0d",first,$time-1));
            end
            #(period*(cfg.wait_limit+1));
            for (int i=0; i<N; i++) if (!started[i]) begin
                diag.fail("PPI_MISSING",i,"no lane start");
                expired[i] = 1;
            end
        endtask

        local task clock_watch(int i, bit rx);
            time period = cfg.word_ps();
            time baseline;
            wait ((rx && vif.RxActiveHS[i]) || (!rx && vif.TxRequestHS[i]) || started[i]);
            baseline = $time;
            while (!ended[i]) begin
                #(baseline+3*period+1-$time);
                if (ended[i]) return;
                if ($isunknown(last_edge[i]) || last_edge[i] <= baseline) begin
                    diag.fail("PPI_CLOCK_TIMEOUT",i,$sformatf("last=%0d deadline=%0d",last_edge[i],$time-1));
                    expired[i] = 1;
                    return;
                end
                baseline = last_edge[i];
            end
        endtask

        virtual task capture(output r1_burst b);
            bit rx = cfg.dut_dir == R1_DUT_RX;
            check_config();
            vif.checks = diag;
            forever begin
                wait (vif.enabled === 1'b1);
                if (quarantine) begin
                    fork begin
                        fork
                            wait (vif.enabled !== 1'b1 ||
                                  (rx ? vif.RxActiveHS === '0 : vif.TxRequestHS === '0));
                            begin
                                #((cfg.wait_limit+1)*cfg.word_ps()+1);
                                $fatal(1,"PPI recovery timeout: no idle boundary after abort");
                            end
                        join_any
                        disable fork;
                    end join
                    quarantine = 0;
                    if (vif.enabled !== 1'b1) continue;
                end
                b = new();
                b.epoch = diag.epoch;
                b.burst_id = diag.burst_id;
                started = 0;
                ended = 0;
                expired = 0;
                beats = '{default:0};
                peak = '{default:0};
                overflow = '{default:0};
                fork begin
                    for (int i=0; i<N; i++) fork
                        automatic int lane = i;
                        sample_lane(b,lane,rx);
                        clock_watch(lane,rx);
                    join_none
                    fork watchdog(rx); join_none
                    wait (&(ended | expired) || vif.enabled !== 1'b1);
                    disable fork;
                end join
                if (vif.enabled === 1'b1) begin
                    quarantine = |expired;
                    b.end_ps = $time;
                    return;
                end
                if (started) diag.observe("PPI_ABORT",-1,$sformatf("started=%b ended=%b",started,ended));
            end
        endtask
    endclass
endpackage
