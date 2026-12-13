`timescale 1ps/1ps
// Two independent controller fixtures. Build with cfg/r1_ppi.f and no
// R1_SELFTEST: the TX controller model below owns every TX data signal.
module r1_integration_test;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_protocol_pkg::*;
    import r1_ppi_pkg::*;
    import r1_agent_pkg::*;
    `include "uvm_macros.svh"

    bit rst_tx, rst_rx;
    r1_ppi_if tx(rst_tx), rx(rst_rx);
    assign tx.Enable = rst_tx;
    assign rx.Enable = rst_rx;

    class controller_test extends uvm_test;
        `uvm_component_utils(controller_test)
        r1_agent monitor_tx, drive_rx;
        uvm_tlm_analysis_fifo #(r1_frame) completed;
        uvm_tlm_analysis_fifo #(r1_packet) injected;
        uvm_tlm_analysis_fifo #(r1_packet) sampled;
        r1_ppi_port respond, source, tx_tap, rx_tap;
        r1_config tc, rc;

        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            tc = new();
            tc.link_id = "controller_tx";
            tc.dut_dir = R1_DUT_TX;
            tc.stall_cycles = 5;
            rc = new();
            rc.link_id = "controller_rx";
            rc.ui_ps = 2000;
            respond = new();
            tx_tap = new();
            source = new();
            rx_tap = new();
            respond.vif = tx;
            tx_tap.vif = tx;
            source.vif = rx;
            rx_tap.vif = rx;
            uvm_config_db#(r1_config)::set(this,"monitor_tx","cfg",tc);
            uvm_config_db#(r1_port)::set(this,"monitor_tx","tap",tx_tap);
            uvm_config_db#(r1_port)::set(this,"monitor_tx","active_port",respond);
            uvm_config_db#(r1_config)::set(this,"drive_rx","cfg",rc);
            uvm_config_db#(r1_port)::set(this,"drive_rx","tap",rx_tap);
            uvm_config_db#(r1_port)::set(this,"drive_rx","active_port",source);
            monitor_tx = r1_agent::type_id::create("monitor_tx",this);
            drive_rx = r1_agent::type_id::create("drive_rx",this);
            completed = new("completed",this);
            injected = new("injected",this);
            sampled = new("sampled",this);
        endfunction

        function void connect_phase(uvm_phase phase);
            monitor_tx.mon.frames.frame_ap.connect(completed.analysis_export);
            drive_rx.mon.frame_checks = 0;
            drive_rx.intent_ap.connect(injected.analysis_export);
            drive_rx.mon.packet_ap.connect(sampled.analysis_export);
        endfunction

        task drive_controller(r1_bytes data);
            wait (tx.Stopstate[0] === 1);
            @(negedge tx.TxWordClkHS);
            tx.TxRequestHS = 1;
            tx.TxWordValidHS = 1;
            foreach (data[i]) begin
                tx.TxDataHS = data[i];
                do @(posedge tx.TxWordClkHS); while (tx.TxReadyHS[0] !== 1);
                @(negedge tx.TxWordClkHS);
            end
            tx.TxRequestHS = 0;
            tx.TxWordValidHS = 0;
            @(posedge tx.TxWordClkHS);
        endtask

        task check_tx();
            r1_packet p = new();
            r1_frame got;
            tx.TxRequestHS = 0;
            tx.TxWordValidHS = 0;
            tx.TxDataTransferEnHS = 1;
            tx.TxClkRequestHS = 0;
            tx.TxDataHS = 0;
            p.vc = 5;
            p.short_data = 1;
            monitor_tx.mon.frames.expect_packet(p);
            p.dt = 'h2b;
            monitor_tx.mon.frames.expect_packet(p,'{0,'h155,'h2aa,'h3ff});
            p.dt = 1;
            monitor_tx.mon.frames.expect_packet(p);
            #10ns rst_tx = 1;
            wait (tx.ClkStopstate === 1);
            @(negedge tx.TxWordClkHS);
            tx.TxClkRequestHS = 1;
            drive_controller('{'h40,1,0,'h71});
            drive_controller('{'h6b,5,0,'h45,0,'h55,'haa,'hff,'he4,'h8e,'ha9});
            drive_controller('{'h41,1,0,'h76});
            completed.get(got);
            if (got.rejected || got.vc != 5 || got.lines.size() != 1 ||
                got.lines[0].pixels[1] != 'h155 || monitor_tx.diag.epoch != 0 ||
                monitor_tx.diag.observations["PPI_WAIT"] != 15)
                `uvm_fatal("TX_FIXTURE","independent frame/ready observation failed")
        endtask

        task check_rx();
            r1_packet p = new(), intent, got;
            p.dt = 'h13;
            p.payload = '{8'h12,8'h34};
            #10ns rst_rx = 1;
            drive_rx.start_source();
            drive_rx.abort_expected = 1;
            fork
                drive_rx.send_packet(p);
                begin
                    @(posedge rx.RxActiveHS[0]);
                    #20ns rst_rx = 0;
                    #10ns rst_rx = 1;
                end
            join
            injected.get(intent);
            if (intent.epoch || drive_rx.diag.epoch != 1 || sampled.used())
                `uvm_fatal("RX_RESET","cancelled packet leaked or epoch unchanged")
            wait (rx.Stopstate[0] === 1);
            drive_rx.send_packet(p);
            p.payload[0] = 8'hff;
            injected.get(intent);
            sampled.get(got);
            if (got.rejected || intent.payload[0] != 'h12 || got.payload != intent.payload ||
                got.epoch != 1 || intent.epoch != 1)
                `uvm_fatal("RX_COPY","post-reset packet or intent snapshot corrupted")
            drive_rx.stop_source();
        endtask

        task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            fork
                begin
                    fork check_tx(); check_rx(); join
                    #1us;
                end
                begin
                    #1ms;
                    `uvm_fatal("R1_TIMEOUT","independent controller did not finish")
                end
            join_any
            disable fork;
            phase.drop_objection(this);
        endtask

        function void check_phase(uvm_phase phase);
            if (completed.used() || injected.used() || sampled.used() ||
                monitor_tx.mon.captured != 3 || drive_rx.mon.captured != 1)
                `uvm_error("R1_COUNTS","missing or unconsumed observations")
        endfunction

        function void report_phase(uvm_phase phase);
            uvm_report_server server = uvm_report_server::get_server();
            if (!server.get_severity_count(UVM_ERROR) && !server.get_severity_count(UVM_FATAL))
                $display("R1_CONTROLLER_PASS");
        endfunction
    endclass

    initial run_test("controller_test");
endmodule
