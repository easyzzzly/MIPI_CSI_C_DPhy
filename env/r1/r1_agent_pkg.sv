`timescale 1ps/1ps
package r1_agent_pkg;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_protocol_pkg::*;
    `include "uvm_macros.svh"

    class r1_source_driver extends uvm_driver #(r1_burst);
        `uvm_component_utils(r1_source_driver)
        r1_port port;
        int unsigned epoch;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            forever begin
                seq_item_port.get_next_item(req);
                if (req.epoch == epoch) port.send(req);
                else port.diag.fail("STALE_REQUEST", -1, "burst submitted across reset");
                seq_item_port.item_done();
            end
        endtask
    endclass

    class r1_send_seq extends uvm_sequence #(r1_burst);
        `uvm_object_utils(r1_send_seq)
        r1_burst burst;

        function new(string name = "r1_send_seq");
            super.new(name);
        endfunction

        task body();
            if (burst == null) `uvm_fatal("BAD_BURST", "empty source transaction")
            start_item(burst);
            finish_item(burst);
        endtask
    endclass

    class r1_monitor extends uvm_monitor;
        `uvm_component_utils(r1_monitor)
        r1_port port;
        r1_frame_checker frames;
        uvm_analysis_port #(r1_burst) raw_ap;
        uvm_analysis_port #(r1_packet) packet_ap;
        int unsigned captured, rejected, short_pkts, long_pkts;
        bit frame_checks = 1;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            raw_ap = new("raw_ap", this);
            packet_ap = new("packet_ap", this);
        endfunction

        task run_phase(uvm_phase phase);
            r1_burst b;
            r1_packet p;
            forever begin
                port.diag.burst_id = captured;
                port.capture(b);
                if (b == null) begin
                    // Some passive adapters return immediately on asserted reset.
                    #1ns;
                    continue;
                end
                b.epoch = port.diag.epoch;
                b.burst_id = captured++;
                raw_ap.write(b);
                p = r1_codec::decode(b, port.cfg, port.diag);
                if (p == null) `uvm_fatal("R1_DECODE", "decoder omitted observation")
                p.epoch = b.epoch;
                p.burst_id = b.burst_id;
                if (p.rejected) rejected++;
                else begin
                    if (p.dt < 16) short_pkts++;
                    else long_pkts++;
                end
                if (frame_checks) frames.accept(p);
                packet_ap.write(p);
            end
        endtask

        function void check_phase(uvm_phase phase);
            super.check_phase(phase);
            if (frame_checks) frames.finish();
        endfunction
    endclass

    // The top binds either a read-only tap or a tap and an independently
    // constructed endpoint. No concrete PHY class is needed in this package.
    class r1_agent extends uvm_agent;
        `uvm_component_utils(r1_agent)
        r1_config cfg;
        r1_diag diag;
        r1_port active_port, tap;
        r1_monitor mon;
        r1_source_driver drv;
        uvm_sequencer #(r1_burst) sqr;
        uvm_analysis_port #(r1_packet) intent_ap;
        bit ready;

        function new(string name, uvm_component parent);
            super.new(name,parent);
            intent_ap = new("intent_ap", this);
        endfunction

        function void build_phase(uvm_phase phase);
            string reason;
            super.build_phase(phase);
            if (!uvm_config_db#(r1_config)::get(this, "", "cfg", cfg) || cfg == null)
                `uvm_fatal("R1_CONFIG", "no cfg")
            reason = cfg.invalid_reason();
            if (reason != "") `uvm_fatal("R1_CONFIG", reason)
            if (!uvm_config_db#(r1_port)::get(this, "", "tap", tap) || tap == null)
                `uvm_fatal("R1_CONFIG", "no observation port")
            diag = r1_diag::type_id::create("diag", this);
            diag.link_id = cfg.link_id;
            diag.ppi = cfg.access_mode == R1_PPI;
            tap.diag = diag;
            tap.cfg = cfg.observer_config();
            mon = r1_monitor::type_id::create("mon", this);
            mon.port = tap;
            mon.frames = new(diag);
            if (cfg.access_mode == R1_PINS && cfg.dut_dir == R1_DUT_TX)
                is_active = UVM_PASSIVE;
            if (is_active == UVM_ACTIVE) begin
                if (!uvm_config_db#(r1_port)::get(this, "", "active_port", active_port)
                    || active_port == null || active_port == tap)
                    `uvm_fatal("R1_CONFIG", "missing or aliased active port")
                active_port.cfg = cfg;
                active_port.diag = diag;
                if (cfg.dut_dir == R1_DUT_RX) begin
                    sqr = new("sqr", this);
                    drv = r1_source_driver::type_id::create("drv",this);
                    drv.port = active_port;
                end
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            if (drv != null) drv.seq_item_port.connect(sqr.seq_item_export);
        endfunction

        task run_phase(uvm_phase phase);
            if (is_active == UVM_ACTIVE && cfg.dut_dir == R1_DUT_TX)
                active_port.run_responder();
        endtask

        // Explicit source lifecycle allows the enclosing test to coordinate
        // power, reset and drain without the agent raising its own objection.
        task start_source();
            if (drv == null || ready) `uvm_fatal("R1_ROLE", "cannot start source")
            active_port.init_source();
            ready = 1;
        endtask

        task send_burst(input r1_burst b);
            r1_send_seq seq;
            if (!ready || drv == null || b == null) `uvm_fatal("R1_ROLE", "source not ready")
            seq = new();
            seq.burst = b;
            seq.start(sqr);
        endtask

        task send_packet(input r1_packet p);
            r1_packet snapshot;
            r1_burst b;
            if (!ready || drv == null) `uvm_fatal("R1_ROLE", "not an active RX source")
            if (!$cast(snapshot,p.clone())) `uvm_fatal("R1_COPY", "invalid packet")
            b = r1_codec::encode(snapshot, cfg, diag);
            if (b == null) `uvm_fatal("R1_ENCODE", "packet rejected")
            b.epoch = diag.epoch;
            snapshot.epoch = diag.epoch;
            intent_ap.write(snapshot);
            send_burst(b);
        endtask

        task stop_source();
            if (!ready || drv == null) `uvm_fatal("R1_ROLE", "source not running")
            active_port.close_source();
            ready = 0;
        endtask

        function void reset_epoch();
            diag.observe("RESET",-1,$sformatf("aborting epoch %0d",diag.epoch));
            diag.epoch++;
            ready = 0;
            mon.frames.reset();
            if (drv != null) drv.epoch = diag.epoch;
        endfunction
    endclass
endpackage
