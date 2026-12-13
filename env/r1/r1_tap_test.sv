`timescale 1ps/1ps
// No endpoint drive tasks: the passive tap must work with externally owned
// clocks even when a lane never starts or stops producing edges mid-burst.
module r1_tap_test;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_ppi_pkg::*;
    bit rst_n;
    r1_ppi_if bus(rst_n);
    r1_ppi_port tap = new();
    r1_diag diag;
    r1_config cfg = new();
    bit stop_clock;

    initial forever begin
        #4000;
        bus.RxWordClkHS[0] = ~bus.RxWordClkHS[0];
        if (!stop_clock) bus.RxWordClkHS[1] = ~bus.RxWordClkHS[1];
    end

    task automatic play(input bit missing, input bit pause);
        @(negedge bus.RxWordClkHS[0]);
        bus.RxActiveHS = missing ? 2'b01 : 2'b11;
        bus.RxSyncHS = bus.RxActiveHS;
        bus.Stopstate = ~bus.RxActiveHS;
        @(negedge bus.RxWordClkHS[0]);
        bus.RxSyncHS = 0;
        stop_clock = pause;
        bus.RxValidHS = bus.RxActiveHS;
        repeat (6) begin
            bus.RxDataHS[0]++;
            bus.RxDataHS[1]++;
            @(negedge bus.RxWordClkHS[0]);
        end
        bus.RxValidHS = 0;
        bus.RxActiveHS = 0;
        bus.Stopstate = '1;
        stop_clock = 0;
    endtask

    task automatic observe(input bit missing, input bit pause);
        r1_burst got;
        diag.counts.delete();
        fork
            tap.capture(got);
            play(missing,pause);
        join
        if (missing) begin
            if (diag.counts.num()!=2 || diag.counts["PPI_SKEW"]!=1 ||
                diag.counts["PPI_MISSING"]!=1 || got.lanes[1].size())
                $fatal(1,"missing lane: %p",diag.counts);
        end else if (pause) begin
            if (diag.counts.num()!=2 || diag.counts["PPI_CLOCK_TIMEOUT"]!=1 ||
                diag.counts["PPI_OVERFLOW"]!=1)
                $fatal(1,"lost clock: %p",diag.counts);
        end else if (diag.counts.num() || got.lanes[0].size()!=6 || got.lanes[1].size()!=6)
            $fatal(1,"good burst lost: %p",diag.counts);
        diag.burst_id++;
    endtask

    initial begin
        cfg.n = 2;
        cfg.wait_limit = 8;
        diag = new("tap_diag",null);
        diag.ppi = 1;
        diag.set_report_severity_action(UVM_ERROR,UVM_NO_ACTION);
        tap.cfg = cfg;
        tap.diag = diag;
        tap.vif = bus;
        bus.RxWordClkHS = 0;
        bus.RxClkActiveHS = 1;
        bus.Stopstate = '1;
        bus.RxDataHS = 0;
        bus.RxValidHS = 0;
        bus.RxActiveHS = 0;
        bus.RxSyncHS = 0;
        bus.ErrSotHS = 0;
        bus.ErrSotSyncHS = 0;
        bus.Enable = 1;
        #1000 rst_n = 1;
        observe(0,0);
        observe(1,0);
        observe(0,0);
        cfg.skew_limit = 0;
        cfg.fifo_depth = 1;
        observe(0,1);
        observe(0,0);
        if (bus.Stopstate !== '1 || bus.TxReadyHS !== 'z) $fatal(1,"tap drove status");
        $display("R1_TAP_PASS");
        $finish;
    end
    initial #10us $fatal(1,"tap timeout");
endmodule
