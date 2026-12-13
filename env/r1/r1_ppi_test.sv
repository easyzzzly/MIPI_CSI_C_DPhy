`timescale 1ps/1ps
// vcs -full64 -sverilog -timescale=1ps/1ps -ntb_opts uvm-1.2 \
//   +define+R1_N=2+R1_W=64+R1_CPHY+R1_SELFTEST \
//   r1_types_pkg.sv r1_ppi.sv r1_ppi_test.sv -top r1_ppi_test
// Run once with +TX and once without; omit R1_CPHY for D.
module r1_ppi_test;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_ppi_pkg::*;
    import r1_ppi_bus_pkg::*;
    bit rst_n;
    r1_ppi_if bus(rst_n);
    r1_ppi_port src = new(), tap = new();
    r1_config cfg = new(), passive = new();
    r1_diag diag;
    bit tx;
    int bursts;

    task automatic check_burst(string fault="", int idx=0, string expected="");
        r1_burst sent = new(), got;
        int count, waits;
        cfg.fault = fault;
        cfg.fault_index = idx;
        diag.counts.delete();
        for (int i=0; i<N; i++) begin
            for (int j=0; j<(C ? 9 : 6-i); j++) begin
                if (C && j==3) sent.add(i,0,1);
                else sent.add(i,16'(16*i+j+1));
            end
        end
        fork
            tap.capture(got);
            src.send(sent);
        join
        foreach (diag.counts[id]) begin
            if (id != expected || diag.counts[id] != 1)
                $fatal(1,"unexpected %s x%0d expected=%s",id,diag.counts[id],expected);
            count++;
        end
        if (count != (expected != "")) $fatal(1,"missing %s",expected);
        if (tx) begin
            for (int k=diag.history[0].size()-1; k>=0; k--) begin
                if (diag.history[0][k].code=="PPI_START") break;
                if (diag.history[0][k].code=="PPI_WAIT") waits++;
            end
            if (waits != cfg.stall_cycles)
                $fatal(1,"wait count %0d expected %0d",waits,cfg.stall_cycles);
        end
        for (int i=0; i<N; i++) begin
            if (i == 0 && fault == "ppi_hard") begin
                if (got.lanes[i].size()) $fatal(1,"lost sync accepted");
                continue;
            end
            if (fault == "ppi_sync_mask" && i == 0) continue;
            if (fault == "ppi_zero" && i == 0) begin
                if (got.lanes[i].size() != idx*S-(C && !tx)) $fatal(1,"zero-mask beat consumed");
                continue;
            end
            if (got.lanes[i].size() != sent.lanes[i].size()) $fatal(1,"lane %0d size",i);
            foreach (sent.lanes[i][j]) begin
                r1_token t = got.lanes[i][j];
                int n = j+(C && !tx);
                time offset = tx ? 0 : cfg.rx_delay_ps[i];
                if (!C && !tx) offset += cfg.word_ps();
                if (fault == "ppi_gate" && !i) offset += cfg.word_ps();
                if (tx && i == 0 && n/S >= cfg.stall_beat) offset += cfg.stall_cycles*cfg.word_ps();
                if (t.beat != n/S || t.slot != n%S ||
                    t.time_ps != got.start_ps+offset+n/S*cfg.word_ps() ||
                    t.sync != sent.lanes[i][j].sync ||
                    t.invalid != (fault=="ppi_invalid" && !i && j==idx) ||
                    (!(fault=="ppi_x" && !i && j==idx) && t.data !== sent.lanes[i][j].data))
                    $fatal(1,"lane=%0d token=%0d got=%p start=%0d offset=%0d",i,j,t,got.start_ps,offset);
            end
        end
        bursts++;
    endtask

    task automatic abort_and_recover(bit disable_link);
        r1_burst sent = new(), got;
        diag.counts.delete();
        for (int i=0; i<N; i++)
            for (int j=0; j<16; j++) sent.add(i,j,C && j==3);
        fork
            tap.capture(got);
            begin
                fork
                    src.send(sent);
                    begin
                        if (tx) @(posedge bus.TxRequestHS[0]);
                        else @(posedge bus.RxActiveHS[0]);
                        #(cfg.word_ps()+100);
                        if (disable_link) bus.Enable = 0; else rst_n = 0;
                        #10;
                        if (bus.Stopstate !== 0 || (tx ? bus.TxReadyHS !== 0 : bus.RxActiveHS !== 0))
                            $fatal(1,"outputs not idle on abort");
                        diag.epoch++;
                        rst_n = 1;
                        bus.Enable = 1;
                        wait (&bus.Stopstate);
                    end
                join
                sent.lanes[0][0].data = 16'h35;
                src.send(sent);
            end
        join
        if (diag.counts.num() || got.epoch != diag.epoch ||
            got.lanes[0].size()!=16 || got.lanes[0][0].data !== 16'h35)
            $fatal(1,"abort leaked old packet: %p",diag.counts);
    endtask

    initial begin
        tx = $test$plusargs("TX");
        diag = new("ppi_diag",null);
        diag.ppi = 1;
        diag.set_report_severity_action(UVM_ERROR,UVM_NO_ACTION);
        cfg.phy = C ? R1_C : R1_D;
        cfg.dut_dir = tx ? R1_DUT_TX : R1_DUT_RX;
        cfg.n = N;
        cfg.w = W;
        cfg.init_ps = 100000;
        cfg.continuous_clock = !$test$plusargs("GATED");
        passive.phy = cfg.phy;
        passive.dut_dir = cfg.dut_dir;
        passive.n = N;
        passive.w = W;
        src.cfg = cfg;
        tap.cfg = passive;
        src.diag = diag;
        tap.diag = diag;
        src.vif = bus;
        tap.vif = bus;
        bus.Enable = 1;
        if (tx) begin
            cfg.stall_beat = 1;
            cfg.stall_cycles = 5;
            fork src.run_responder(); join_none
        end else if (N > 1) cfg.rx_delay_ps[1] = cfg.word_ps()/2;
        #1000;
        rst_n = 1;
        fork
            src.init_source();
            begin
                #(cfg.init_ps-1);
                if (bus.Stopstate !== '0) $fatal(1,"early Stop");
            end
        join
        check_burst();
        if (tx) begin
            check_burst("ppi_hold",1,"PPI_HOLD");
            check_burst("ppi_gate");
        end
        else begin
            check_burst("ppi_soft",0,"PPI_SOT");
            check_burst("ppi_hard",0,"PPI_SOT_SYNC");
            if (C) check_burst("ppi_invalid",2,"PPI_INVALID");
        end
        if (C) begin
            check_burst("ppi_sync_type",3,"PPI_SYNC_TYPE");
            check_burst("ppi_sync_mask",3,"PPI_SYNC_MASK");
        end
        check_burst("ppi_x",0,"PPI_X");
        if (tx) cfg.stall_cycles = 0;
        check_burst("ppi_zero",((C ? 8 : 5)+(C && !tx))/S,"PPI_MASK");
        check_burst();
        if (!bus.attempts.exists("PPI_MASK")) $fatal(1,"mask assertion inactive");
        abort_and_recover(0);
        abort_and_recover(1);
        if (tx) begin
            cfg.stall_cycles = 64;
            check_burst();
            cfg.stall_cycles = 65;
            check_burst("",0,"PPI_READY_TIMEOUT");
            cfg.stall_cycles = 0;
        end else if (N>1) begin
            // Restart so clocks as well as data acquire the new phase.
            for (int k=0; k<2; k++) begin
                bus.Enable = 0;
                #10;
                cfg.rx_delay_ps[1] = 4*cfg.word_ps()+k;
                bus.Enable = 1;
                wait (&bus.Stopstate);
                check_burst("",0,k ? "PPI_SKEW" : "");
            end
            bus.Enable = 0;
            #10;
            cfg.rx_delay_ps[1] = 0;
            bus.Enable = 1;
            wait (&bus.Stopstate);
        end
        check_burst();
        src.close_source();
        $display("PPI TEST PASS tx=%b C=%b N=%0d W=%0d bursts=%0d",tx,C,N,W,bursts);
        $finish;
    end
    initial #100000000 $fatal(1,"test timeout");
endmodule
