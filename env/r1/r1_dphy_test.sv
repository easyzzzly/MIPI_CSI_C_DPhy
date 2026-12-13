`timescale 1ps/1ps
// vcs -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ps/1ps +define+R1_SELFTEST \
//     +define+R1_N=4 r1_types_pkg.sv r1_dphy.sv r1_dphy_test.sv -top r1_dphy_test
module r1_dphy_test;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_dphy_pkg::*;
    logic rst_n = 0;
    r1_dphy_if pins(rst_n);
    r1_dphy_port src = new(), mon = new();
    r1_config tx = new(), rx = new();
    r1_diag diag;
    mailbox #(r1_burst) captured = new();
    int received;
    byte unsigned vector_bytes[8] = '{8'h55,8'haa,8'h81,8'hb8,0,0,8'hff,8'hff};

    initial #10000000000 $fatal(1,"D test timeout");

    // Standalone tester for the VIP output: lock on the first HS-1 of
    // the known leader, then compare every wire level at fixed offsets.
    task automatic probe(int lane, int count);
        time t;
        logic [4:0] suffix = 5'b10111;
        wait(pins.data[lane]===3'b110);
        #(tx.ui_ps/2);
        t = $time;
        for (int j=0;j<5+count*8;j++) begin
            logic v;
            if (j<5) v = suffix[j];
            else v = vector_bytes[(j-5)/8][(j-5)%8];
            if (pins.clk !== (j%2 ? 3'b110 : 3'b101) ||
                pins.data[lane] !== {1'b1,v,!v})
                $fatal(1,"tester mismatch lane=%0d j=%0d at %0t",lane,j,$time);
            #(tx.ui_ps);
        end
        if (pins.data[lane] !== (vector_bytes[count-1][7] ? 3'b101 : 3'b110))
            $fatal(1,"bad Trail at %0t", $time);
        wait (pins.data[lane]===3'b011);
        if ($time-t != (5+count*8)*tx.ui_ps-tx.ui_ps/2+80000)
            $fatal(1,"bad Trail length");
    endtask

    function automatic int errors();
        int total = 0;
        foreach (diag.counts[id]) total += diag.counts[id];
        return total;
    endfunction

    task automatic packet(int length, string fault="", string code="");
        r1_burst sent = new(), got;
        int prior = errors();
        int seen = diag.counts.exists(code) ? diag.counts[code] : 0;
        tx.fault = fault;
        tx.fault_lane = N-1;
        tx.fault_index = 0;
        for (int i=0;i<N;i++)
            for (int j=0;j<length-(i!=0);j++) sent.add(i,vector_bytes[j]);
        fork
            src.send(sent);
            begin
                if (tx.dut_dir==R1_DUT_RX && fault=="") begin
                    for (int i=0;i<N;i++) begin
                        automatic int lane=i;
                        fork probe(lane,length-(lane!=0)); join_none
                    end
                    wait fork;
                end
            end
            captured.get(got);
        join
        if (errors()!=prior+(code!="") || (code!="" && diag.counts[code]!=seen+1))
            $fatal(1,"fault=%s expected=%s counts=%p",fault,code,diag.counts);
        if (got.end_ps<=got.start_ps) $fatal(1,"timestamp");
        for (int i=0;i<N;i++) begin
            int count = length-(i!=0);
            if (i==N-1 && fault=="d_sot") begin
                if (got.lanes[i].size()) $fatal(1,"accepted bad sync");
                continue;
            end
            if (i==N-1 && (fault=="d_half" || fault=="d_trail")) count--;
            if (got.lanes[i].size()!=count || !mon.rises[i] || !mon.falls[i])
                $fatal(1,"lane=%0d size=%0d expected=%0d",i,got.lanes[i].size(),count);
            for (int j=0;j<count;j++) begin
                r1_token tok = got.lanes[i][j];
                logic [15:0] expected = vector_bytes[j];
                if (fault=="d_bit" && i==N-1 && !j) expected ^= 1;
                if (tok.data!==expected || tok.beat!=j || tok.slot!=0 ||
                    tok.time_ps!=got.lanes[i][0].time_ps+8*j*tx.ui_ps)
                    $fatal(1,"lane=%0d byte=%0d got=%p",i,j,tok);
            end
        end
        received++;
    endtask

    task automatic clock_fault(bit no_first);
        int prior = errors();
        string id = no_first ? "D_NO_EDGE" : "D_CLOCK_LOSS";
        int seen = diag.counts.exists(id) ? diag.counts[id] : 0;
        rst_n=1;
        src.init_source();
        pins.clk=3'b001;
        #50000 pins.clk=3'b000;
        #38000 pins.clk=3'b101;
        if (no_first) #1002000;
        else begin
            #262000 pins.clk=3'b110;
            #(3*tx.ui_ps) pins.clk=3'b101;
            #(tx.ui_ps);
        end
        if (errors()!=prior+1 || diag.counts[id]!=seen+1)
            $fatal(1,"clock negative expected=%s counts=%p",id,diag.counts);
        rst_n=0;
        #10;
    endtask

    initial begin
        diag = new("d_diag",null);
        src.vif=pins; mon.vif=pins;
        src.cfg=tx; mon.cfg=rx;
        src.diag=diag; mon.diag=diag;
        tx.n=N; rx.n=N;
        tx.access_mode=R1_PINS; rx.access_mode=R1_PINS;
        tx.w=0; rx.w=0;
        fork
            forever begin
                r1_burst b;
                mon.capture(b);
                if (b!=null) captured.put(b);
            end
        join_none
        for (int mode=0;mode<8;mode++) begin
            automatic int prior = errors();
`ifndef R1_SELFTEST
            if (mode[0]) continue;
`endif
            tx.dut_dir = mode[0] ? R1_DUT_TX : R1_DUT_RX;
            tx.continuous_clock=mode[1];
            tx.ui_ps=mode[2] ? 2000 : 1000;
            rx.dut_dir=tx.dut_dir;
            rx.continuous_clock=tx.continuous_clock;
            rx.ui_ps=tx.ui_ps;
            #10 rst_n=1;
            src.init_source();
            packet(8);
            packet(6);
            packet(8,"d_sot","D_SOT");
            packet(8);
            packet(8,"d_soft","D_SOT_SOFT");
            packet(8);
            packet(8,"d_pair","D_PAIR");
            packet(8);
            packet(8,"d_prepare","D_PREPARE");
            packet(8);
            packet(8,"d_prepare_hi","D_PREPARE");
            packet(8);
            packet(8,"d_bridge","D_SEQUENCE");
            packet(8);
            packet(8,"d_lpx","D_LPX");
            packet(8);
            packet(8,"d_trail_short","D_TRAIL");
            packet(8);
            packet(8,"d_trail_long","D_TRAIL");
            packet(8);
            packet(1+(N>1),"d_trail","D_ALIGN");
            packet(8);
            packet(8,"d_half","D_ALIGN");
            packet(8);
            packet(8,"d_bit");
            packet(8);
            src.close_source();
            if (errors()!=prior+11 || pins.clk!==3'b011) $fatal(1,"unexpected close");
            rst_n=0;
            #10;
        end
        tx.dut_dir=R1_DUT_RX;
        rx.dut_dir=R1_DUT_RX;
        clock_fault(1);
        clock_fault(0);
        rst_n=1;
        src.init_source();
        begin
            r1_burst interrupted = new();
            int prior;
            prior=errors();
            for (int i=0;i<N;i++) interrupted.add(i,8'h55);
            fork
                src.send(interrupted);
                begin
                    wait (pins.data[0]==3'b110);
                    #(6*tx.ui_ps);
                    rst_n=0;
                end
            join
            #10;
            if (captured.num() || errors()!=prior || pins.clk!==3'b011 ||
                pins.data!=={N{3'b011}}) $fatal(1,"abort leaked across reset");
            rst_n=1;
            src.init_source();
            packet(8);
            src.close_source();
            if (errors()!=prior) $fatal(1,"recovery failure");
        end
        $display("D_TEST_PASS N=%0d received=%0d expected_errors=%p",N,received,diag.counts);
        $finish;
    end
endmodule
