`timescale 1ps/1ps
module r1_selftest;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_test_pkg::*;
    logic rst_n = 0;
    r1_config cfg;
`ifdef R1_PPI_ONLY
    import r1_ppi_pkg::*;
    typedef r1_ppi_port adapter;
    r1_ppi_if bus(rst_n);
    assign bus.Enable = rst_n;
    wire boundary_active = bus.TxRequestHS[0] === 1'b1 || bus.RxActiveHS[0] === 1'b1;
    final begin
        foreach (bus.attempts[id])
            $display("R1_ASSERT %s attempts=%0d", id, bus.attempts[id]);
    end
`elsif R1_CPHY
    import r1_cphy_pkg::*;
    typedef r1_cphy_port adapter;
    r1_cphy_if bus(rst_n);
    wire boundary_active = bus.abc[0] != 6'b10_10_10;
`else
    import r1_dphy_pkg::*;
    typedef r1_dphy_port adapter;
    r1_dphy_if bus(rst_n);
    wire boundary_active = bus.data[0][2];
`endif
    adapter endpoint, observer, player;
    initial #20ns rst_n = 1;
    initial begin
        int tx, cont;
        cfg = new();
        cfg.n = `R1_N;
        cfg.w = `R1_W;
`ifdef R1_CPHY
        cfg.phy = R1_C;
`endif
`ifndef R1_PPI_ONLY
        cfg.access_mode = R1_PINS;
`endif
        if (!$value$plusargs("R1_TX=%d",tx) || !(tx inside {0,1}) ||
            !$value$plusargs("R1_UI_PS=%d",cfg.ui_ps) ||
            !$value$plusargs("R1_LINK=%s",cfg.link_id)) $fatal(1,"missing or invalid R1 profile");
        cfg.dut_dir = tx ? R1_DUT_TX : R1_DUT_RX;
        if ($value$plusargs("R1_CONT=%d",cont)) cfg.continuous_clock = cont;
        void'($value$plusargs("R1_WAIT=%d",cfg.stall_cycles));
        void'($value$plusargs("R1_WAIT_BEAT=%d",cfg.stall_beat));
        if (cfg.n > 1) void'($value$plusargs("R1_SKEW_PS=%d",cfg.rx_delay_ps[1]));
        endpoint = new();
        observer = new();
        player = new();
        endpoint.vif = bus;
        observer.vif = bus;
        player.vif = bus;
        uvm_config_db#(r1_config)::set(null,"uvm_test_top.agent","cfg",cfg);
        uvm_config_db#(r1_port)::set(null,"uvm_test_top.agent","tap",observer);
        uvm_config_db#(r1_port)::set(null,"uvm_test_top.agent","active_port",endpoint);
        uvm_config_db#(r1_port)::set(null,"uvm_test_top","player",player);
        $fsdbDumpfile("boundary.fsdb");
        $fsdbDumpvars(0,r1_selftest,"+all");
        $fsdbDumpMDA(0,r1_selftest);
        run_test("r1_stream_test");
    end
endmodule
