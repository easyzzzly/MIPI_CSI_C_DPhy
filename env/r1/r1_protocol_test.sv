`timescale 1ps/1ps
// Standalone VIP_SELF top. Compile after common, r1_types_pkg and r1_protocol_pkg.
module r1_protocol_test;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import r1_protocol_pkg::*;

    class frames extends uvm_subscriber #(r1_frame);
        r1_frame seen[$];
        function new();
            super.new("frames",null);
        endfunction
        function void write(r1_frame t);
            seen.push_back(t);
        endfunction
    endclass

    class lines extends uvm_subscriber #(r1_line);
        r1_line seen[$];
        function new();
            super.new("lines",null);
        endfunction
        function void write(r1_line t);
            seen.push_back(t);
        endfunction
    endclass

    r1_diag diag;
    r1_config cfg;
    r1_frame_checker fc;
    frames fs;
    lines ls;
    int checks;
    r1_pixels anchor = '{0,'h155,'h2aa,'h3ff};
    r1_bytes raw = '{'h00,'h55,'haa,'hff,'he4};

    function automatic void check(bit good, string what);
        if (!good) $fatal(1,"check %0d: %s",checks,what);
        checks++;
    endfunction

    function automatic void errors(string code = "", int count = 1, string other = "");
        if (code != "") begin
            check(diag.counts[code] == count,$sformatf("%s expected %0d got %p",code,count,diag.counts));
            diag.counts.delete(code);
        end
        if (other != "") begin
            check(diag.counts[other] == 1,other);
            diag.counts.delete(other);
        end
        check(!diag.counts.num(),$sformatf("unexpected %p",diag.counts));
    endfunction

    function automatic r1_packet pkt(int vc, int dt, int f = 0, r1_bytes data = {});
        r1_packet p = new();
        p.vc = vc;
        p.dt = dt;
        p.short_data = f;
        p.payload = data;
        return p;
    endfunction

    function automatic void anchors();
        logic [31:0] dh[3] = '{32'h71000140,32'h4500056b,32'h76000141};
        logic [47:0] ch[3] = '{48'h003400014001,48'h4dc900056b01,48'h5ae800014101};
        logic [15:0] tail[4] = '{'h5500,'hffaa,'h8ee4,'h00a9};
        r1_bytes bytes = '{'h6b,5,0,'h45,0,'h55,'haa,'hff,'he4,'h8e,'ha9};
        r1_bytes data;
        r1_burst b, fixed_b;
        r1_packet p, q;
        check(r1_codec::pack_raw('h2b,anchor,data,diag) && data == raw,"RAW10 anchor");
        cfg.n = 2;
        for (int mode = 0; mode < 2; mode++) begin
            cfg.phy = mode ? R1_C : R1_D;
            for (int a = 0; a < 3; a++) begin
                p = a == 1 ? pkt(5,'h2b,0,raw) : pkt(5,a/2,1);
                b = r1_codec::encode(p,cfg,diag);
                fixed_b = new();
                for (int l = 0; l < 2; l++) begin
                    if (mode) begin
                        for (int k = 0; k < 2; k++) begin
                            if (k) fixed_b.add(l,'x,1);
                            for (int i = 0; i < 3; i++) fixed_b.add(l,ch[a][16*i+:16]);
                        end
                        if (a == 1) for (int i = l; i < 4; i += 2) fixed_b.add(l,tail[i]);
                    end else if (a == 1) begin
                        for (int i = l; i < 11; i += 2) fixed_b.add(l,bytes[i]);
                    end else for (int i = l; i < 4; i += 2) fixed_b.add(l,dh[a][8*i+:8]);
                    check(b.lanes[l].size() == fixed_b.lanes[l].size(),"anchor size");
                    for (int i = 0; i < fixed_b.lanes[l].size(); i++) begin
                        check(b.lanes[l][i].sync == fixed_b.lanes[l][i].sync,"sync");
                        if (fixed_b.lanes[l][i].sync) check(b.lanes[l][i].sync_type === 3'd3,"S1");
                        else check(b.lanes[l][i].data === fixed_b.lanes[l][i].data,"anchor lane data");
                    end
                end
                q = r1_codec::decode(fixed_b,cfg,diag);
                check(!q.rejected && q.dt == p.dt && q.vc == 5 && q.payload == p.payload &&
                    q.short_data == p.short_data,"fixed playback");
                if (a == 1) check(q.crc_calc === 'ha98e,"known PF");
                fc.accept(q);
            end
            check(!fs.seen[$].rejected && ls.seen[$].pixels == anchor,"anchor frame");
            fc.finish();
        end
        errors();
        p = pkt(21,'h2b,0,raw);
        b = r1_codec::encode(p,cfg,diag);
        check(b.lanes[0][0].data === 'h6b05 && b.lanes[0][2].data === 'h3f25,"VC21");
        cfg.phy = R1_D;
        check(r1_codec::encode(p,cfg,diag) == null,"D VC21");
        errors("VC_RANGE");
    endfunction

    function automatic void ecc();
        r1_burst b = r1_codec::encode(pkt(5,'h2b,0,raw),cfg,diag);
        r1_packet q;
        for (int i = 0; i < 32; i++) begin
            b.lanes[(i/8)%2][i/16].data[i%8] ^= 1;
            q = r1_codec::decode(b,cfg,diag);
            check(!q.rejected && q.effective_header === 32'h4500056b && q.payload == raw &&
                q.vc == 5 && q.dt == 'h2b && q.syndrome != 0,"single bit");
            if (i == 8) check(q.syndrome === 'h1a,"D8");
            if (i == 30) check(q.syndrome === 'h3d,"D24");
            errors(i inside {[24:29]} ? "ECC_PARITY" : "ECC_CORRECTED");
            for (int j = i+1; j < 32; j++) begin
                b.lanes[(j/8)%2][j/16].data[j%8] ^= 1;
                q = r1_codec::decode(b,cfg,diag);
                check(q.rejected && !q.payload.size() && $isunknown(q.effective_header),"double bit");
                if (!i && j == 1) check(q.syndrome === 'hc,"D0/D1");
                errors("ECC_UNCORRECTABLE");
                b.lanes[(j/8)%2][j/16].data[j%8] ^= 1;
            end
            b.lanes[(i/8)%2][i/16].data[i%8] ^= 1;
        end
        q = r1_codec::decode(b,cfg,diag);
        check(!q.rejected,"ECC recovery");
        errors();
    endfunction

    function automatic void lengths();
        int sizes[$] = '{0,1,2,3,4,5,6,7,8,9,10,11,12,255,256,4096,4097,65535,65536};
        r1_bytes data = '{'hb8,'h6b,5,0,'h45};
        r1_packet p, q;
        r1_burst b, longer;
        string reason;
        for (int d = 0; d < 64; d++) begin
            reason = "";
            // CSI-2 Table 10: 0x3E is CSE (defined, not supported here).
            if (d inside {5,6,7,23,27,37,57,58,59,60,61,63}) reason = "RESERVED";
            else if (!(d inside {[0:3],[8:15],[18:22],42,43,44})) reason = "UNSUPPORTED";
            check(r1_codec::dt_error(d) == reason,"DT table");
            if (reason != "") begin
                check(r1_codec::encode(pkt(0,d),cfg,diag) == null,"reject unsupported DT");
                errors(reason);
            end
            if (d < 16 && reason == "")
                for (int f = 0; f <= 65535; f += 65535) begin
                    b = r1_codec::encode(pkt(15,d,f),cfg,diag);
                    q = r1_codec::decode(b,cfg,diag);
                    check(!q.rejected && q.short_data == f && !q.payload.size() && $isunknown(q.crc_rx),"short");
                end
        end
        for (int mode = 0; mode < 2; mode++) begin
            cfg.phy = mode ? R1_C : R1_D;
            for (int routes = 1; routes <= 3; routes++) begin
                cfg.n = !mode && routes == 3 ? 4 : routes;
                p = pkt(mode ? 31 : 15,'h13);
                foreach (sizes[k]) begin
                    int wc = sizes[k];
                    while (p.payload.size() < wc) p.payload.push_back(data[p.payload.size()%5]);
                    b = r1_codec::encode(p,cfg,diag);
                    if (wc > 65535) begin
                        check(b == null,"no WC wrapping");
                        errors("WC_RANGE");
                        continue;
                    end
                    for (int l = 0; l < cfg.n; l++)
                        check(b.lanes[l].size() == (mode ? 7+(wc+1+2*cfg.n)/(2*cfg.n) :
                            (wc+6+cfg.n-1-l)/cfg.n),"route length");
                    q = r1_codec::decode(b,cfg,diag);
                    check(!q.rejected && q.payload == p.payload && q.vc == p.vc,"WC round trip");
                    if (!wc) check(q.crc_rx === 16'hffff,"empty CRC");
                    errors();
                end
            end
            cfg.n = 2;
            p = pkt(1,'h13,0,'{1,2,3,4,5,6});
            if (!mode) p.payload = '{1,2,3,4,5,6,7,8};
            b = r1_codec::encode(p,cfg,diag);
            p.payload.push_back(9);
            longer = r1_codec::encode(p,cfg,diag);
            for (int l = 0; l < 2; l++)
                for (int i = 0; i < (mode ? 7 : 2); i++) b.lanes[l][i] = longer.lanes[l][i];
            q = r1_codec::decode(b,cfg,diag);
            check(q.rejected,"protected false WC");
            errors("WC_RANGE");
            longer.lanes[0][mode ? 7 : 2].data ^= 1;
            q = r1_codec::decode(longer,cfg,diag);
            check(q.rejected && q.payload[0] == 0 && q.crc_calc != q.crc_rx,"stale CRC");
            errors("CRC_DATA");
        end
    endfunction

    function automatic void malformed();
        r1_packet p = pkt(5,'h2b,0,raw);
        r1_packet q;
        r1_burst b;
        r1_token_queue tmp;
        cfg.phy = R1_D;
        cfg.n = 4;
        b = r1_codec::encode(p,cfg,diag);
        tmp = b.lanes[0];
        b.lanes[0] = b.lanes[1];
        b.lanes[1] = tmp;
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected,"swapped D lanes");
        errors("ECC_UNCORRECTABLE");
        b = r1_codec::encode(p,cfg,diag);
        b.add(3,0);
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected,"extra D byte");
        errors("WC_RANGE");
        b = r1_codec::encode(pkt(0,0,1),cfg,diag);
        b.add(1,0);
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected,"non-prefix final D lane");
        errors("LANE_LENGTH");
        b = r1_codec::encode(p,cfg,diag);
        b.lanes[2][0].data[0] = 'x;
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected,"X in D header");
        errors("HEADER_INVALID");
        cfg.phy = R1_C;
        cfg.n = 2;
        b = r1_codec::encode(p,cfg,diag);
        b.lanes[0][0].data = 'h016b;
        q = r1_codec::decode(b,cfg,diag);
        check(!q.rejected && q.c_header[0][0][15:0] === 'h016b,"byte-swapped copy");
        errors("HEADER_RESERVED");
        b = r1_codec::encode(p,cfg,diag);
        b.lanes[0][8].data = 'h00e4;
        b.lanes[1][8].data = 'ha98e;
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected && q.payload == raw,"premature filler");
        errors("CRC_DATA",1,"FILL_VALUE");
        b = r1_codec::encode(p,cfg,diag);
        b.lanes[0][8].data ^= 1;
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected && q.crc_rx === 'ha98e && q.crc_calc === 'hb807,"stale anchor PF");
        errors("CRC_DATA");
        fc.accept(pkt(5,0,1));
        fc.expect_packet(p,anchor);
        fc.expect_packet(pkt(5,1,1));
        fc.accept(q);
        fc.accept(pkt(5,1,1));
        check(fs.seen[$].rejected && ls.seen[$].rejected && ls.seen[$].first_diff == 0 &&
            ls.seen[$].pixels[0] == 1,"damaged image evidence");
        fc.finish();
        errors("PIXEL_MISMATCH");
    endfunction

    function automatic void redundancy();
        r1_packet p = pkt(5,'h2b,0,raw);
        r1_packet q;
        r1_burst b, alt;
        cfg.n = 3;
        b = r1_codec::encode(p,cfg,diag);
        for (int l = 0; l < 3; l++)
            for (int k = 0; k < 2; k++) begin
                b.lanes[l][4*k+2].data ^= 1;
                q = r1_codec::decode(b,cfg,diag);
                check(!q.rejected && !q.c_valid[l][k] && q.payload == raw,"one bad copy");
                errors("CRC_HEADER");
                b.lanes[l][4*k+2].data ^= 1;
            end
        for (int i = 0; i < 6; i++) begin
            b.lanes[i%3][4*(i/3)+2].data ^= 1;
            q = r1_codec::decode(b,cfg,diag);
            check(q.rejected == (i == 5),"cross-lane recovery");
            errors("CRC_HEADER",i+1,i == 5 ? "NO_VALID_HEADER" : "");
        end
        cfg.n = 2;
        b = r1_codec::encode(p,cfg,diag);
        alt = r1_codec::encode(pkt(6,'h2b,0,raw),cfg,diag);
        for (int i = 4; i < 7; i++) b.lanes[1][i] = alt.lanes[1][i];
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected && q.c_valid[1][1],"no majority");
        errors("HEADER_CONFLICT");
        b = r1_codec::encode(p,cfg,diag);
        b.lanes[0][0].data[3] = 1;
        q = r1_codec::decode(b,cfg,diag);
        check(!q.rejected && !q.c_valid[0][0],"reserved bit");
        errors("HEADER_RESERVED");
        b.lanes[0][0].data[3] = 0;
        b.lanes[1][3].sync = 0;
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected,"missing S1");
        errors("S1_POSITION");
        b.lanes[1][3].sync = 1;
        b.lanes[1][8].data[8] = 1;
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected && q.crc_calc === q.crc_rx,"wrong filler");
        errors("FILL_VALUE");
        b.lanes[1][8].data[8] = 0;
        b.add(0,0);
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected,"unequal lanes");
        errors("FILL_ALIGNMENT");
        b.add(1,0);
        q = r1_codec::decode(b,cfg,diag);
        check(q.rejected,"nonminimal fill");
        errors("FILL_EXTRA");
        q = r1_codec::decode(r1_codec::encode(p,cfg,diag),cfg,diag);
        check(!q.rejected,"C recovery");
        errors();
    endfunction

    function automatic void images();
        r1_pixels pixels, decoded;
        r1_bytes data, expected;
        r1_packet p;
        for (int depth = 8; depth <= 12; depth += 2) begin
            int d = 'h2a + (depth-8)/2;
            pixels.delete();
            for (int x = 0; x < 16; x++) pixels.push_back(1 << (x%depth));
            for (int x = 0; x < 16; x++) pixels.push_back(x*((1<<depth)-1)/15);
            check(r1_codec::pack_raw(d,pixels,data,diag),"pack");
            check(r1_codec::unpack_raw(d,data,decoded,diag) && decoded == pixels,"unpack");
            pixels[0] = 1 << depth;
            check(!r1_codec::pack_raw(d,pixels,data,diag),"bit depth");
            errors("PIXEL_RANGE");
        end
        pixels = '{'habc};
        check(!r1_codec::pack_raw('h2c,pixels,data,diag),"odd width");
        errors("RAW_GROUP");
        expected = '{'hab,'h12,'h3c};
        check(r1_codec::pack_raw('h2c,pixels,data,diag,1,'h123) && data == expected,"RAW12 pad");
        check(!r1_codec::unpack_raw('h2b,data,decoded,diag),"short group");
        errors("RAW_GROUP");
        fc.valid_width[5]['h2c] = 1;
        fc.pad_value[5]['h2c] = 'h123;
        fc.accept(pkt(5,0,1));
        fc.accept(pkt(5,'h2c,0,data));
        fc.accept(pkt(5,1,1));
        check(ls.seen[$].pixels == pixels && ls.seen[$].transmitted_width == 2,"trim");
        fc.finish();
        errors();
        fc.expect_packet(pkt(5,0,1));
        fc.expect_packet(pkt(5,'h2b,0,raw),anchor);
        fc.expect_packet(pkt(5,1,1));
        fc.accept(pkt(5,0,1));
        p = pkt(5,'h2b,0,raw);
        p.payload[4] ^= 1;
        p = r1_codec::decode(r1_codec::encode(p,cfg,diag),cfg,diag);
        check(!p.rejected && p.crc_rx === 'hb807,"legal changed pixels");
        fc.accept(p);
        fc.accept(pkt(5,1,1));
        check(fs.seen[$].rejected,"bad frame");
        fc.finish();
        errors("PIXEL_MISMATCH");
    endfunction

    function automatic void stream();
        r1_bytes a = '{0,'h55,'haa,'hff};
        r1_bytes z = '{'hff,'haa,'h55,0};
        r1_pixels rev = '{'h3ff,'h2aa,'h155,0};
        r1_packet plan[$];
        plan = '{pkt(0,0),pkt(0,'h12,0,'{'h12,'h34}),pkt(31,0,1),
            pkt(0,2,1),pkt(0,'h2a,0,a),pkt(0,3,1),pkt(31,'h2b,0,raw),
            pkt(0,2,2),pkt(0,'h2a,0,z),pkt(0,3,2),
            pkt(31,'h2b,0,'{'hff,'haa,'h55,0,'h1b}),pkt(31,1,1),
            pkt(0,'h12,0,'{'hab,'h12,'h3c}),pkt(0,1)};
        foreach (plan[i]) fc.expect_packet(plan[i]);
        foreach (plan[i]) fc.accept(r1_codec::decode(r1_codec::encode(plan[i],cfg,diag),cfg,diag));
        fc.finish();
        check(fs.seen[$].vc == 0 && fs.seen[$].lines.size() == 2 &&
            fs.seen[$].metadata.size() == 2 && fs.seen[$].metadata[1].payload == plan[12].payload,"VC0");
        check(fs.seen[$-1].vc == 31 && fs.seen[$-1].lines[1].pixels == rev,"VC31");
        errors();
        fc.frame_period = 3;
        for (int i = 0; i < 5; i++) begin
            int f = i == 4 ? 3 : i%3+1;
            fc.allow_skip[1] = i == 4;
            fc.accept(pkt(1,0,f));
            repeat (2) begin
                fc.accept(pkt(1,2));
                fc.accept(pkt(1,'h2a,0,a));
                fc.accept(pkt(1,3));
                fc.accept(pkt(1,'h2b,0,raw));
            end
            fc.accept(pkt(1,1,f));
            fc.accept(pkt(0,0));
            fc.accept(pkt(0,'h2a,0,a));
            fc.accept(pkt(0,1));
        end
        fc.finish();
        errors();
        fc.accept(pkt(0,1));
        errors("MISSING_FS");
        fc.accept(pkt(0,0,1));
        fc.accept(pkt(0,0,2));
        errors("DUPLICATE_FS");
        fc.accept(pkt(0,1,2));
        errors("EMPTY_FRAME");
        fc.accept(pkt(0,0,2));
        errors("FRAME_NUMBER");
        fc.accept(pkt(0,3));
        errors("MISSING_LS");
        fc.accept(pkt(0,2,2));
        fc.accept(pkt(0,'h2a,0,a));
        errors("LINE_NUMBER");
        fc.accept(pkt(0,3,1));
        errors("LINE_END_NUMBER");
        fc.accept(pkt(0,'h2a,0,a));
        errors("LINE_SYNC");
        fc.accept(pkt(0,2,3));
        fc.accept(pkt(0,'h2a,0,'{1}));
        errors("LINE_LENGTH");
        fc.accept(pkt(0,1,1));
        errors("MISSING_LE",1,"FRAME_END_NUMBER");
        fc.accept(pkt(0,0,3));
        fc.finish();
        errors("MISSING_FE");
        fc.expected_lines[0]['h2a] = 2;
        fc.accept(pkt(0,0));
        fc.accept(pkt(0,'h2a,0,a));
        fc.accept(pkt(0,1));
        errors("LINE_COUNT");
        fc.reset();
        fc.accept(pkt(0,0));
        fc.accept(pkt(1,0));
        fc.expect_packet(pkt(0,'h12,0,a));
        fc.accept(pkt(1,'h12,0,a));
        errors("PACKET_ORDER");
        fc.reset();
        fc.accept(pkt(0,0));
        repeat (2) fc.accept(pkt(0,'h2a,0,a));
        fc.accept(pkt(0,1));
        fc.finish();
        check(!fs.seen[$].rejected && fs.seen[$].frame_seq == 0,"frame recovery");
        errors();
    endfunction

    function automatic void frame_plans();
        r1_frame_plan plan = new();
        r1_packet_queue packets;
        plan.vc = 5;
        plan.dt = 'h2b;
        plan.rows.push_back(anchor);
        check(plan.build(cfg,diag,packets) && packets.size()==3 &&
              packets[0].dt==0 && packets[0].short_data==1 && packets[1].payload==raw &&
              packets[2].dt==1,"RAW10 frame plan");
        plan.line_sync = 1;
        plan.leading_metadata.push_back('{'h12,'h34});
        plan.trailing_metadata.push_back('{'hab,'h12,'h3c});
        plan.rows.push_back(anchor);
        check(plan.build(cfg,diag,packets) && packets.size()==10 &&
              packets[1].dt=='h12 && packets[2].short_data==1 &&
              packets[5].short_data==2 && packets[7].dt==3 &&
              packets[8].payload.size()==3,"metadata and optional line numbering");
        errors();
        void'(plan.rows[1].pop_back());
        check(!plan.build(cfg,diag,packets) && packets.size()==0,"reject before FS");
        errors("LINE_WIDTH");
    endfunction

    function automatic void channel_ids();
        r1_packet p, q;
        r1_burst b;
        for (int mode=0; mode<2; mode++) begin
            cfg.phy = mode ? R1_C : R1_D;
            cfg.n = 1;
            for (int vc=0; vc<(mode ? 32 : 16); vc++) begin
                p = pkt(vc,'h2b,0,raw);
                b = r1_codec::encode(p,cfg,diag);
                if (mode)
                    check(b.lanes[0][0].data === {vc[1:0],6'h2b,5'b0,vc[4:2]},
                        "C DI, reserved and VCX");
                else
                    check({b.lanes[0][3].data[7:6],b.lanes[0][0].data[7:6]} === vc[3:0],
                        "D VCX and DI");
                q = r1_codec::decode(b,cfg,diag);
                check(!q.rejected && q.vc == vc && q.payload == raw,"VC demultiplex");
            end
            errors();
            check(r1_codec::encode(pkt(mode ? 32 : 16,0,1),cfg,diag)==null,"reject VC overflow");
            errors("VC_RANGE");
        end
    endfunction

    initial begin
        diag = new("diag",null);
        // Expected negative reports are checked by exact ID and multiplicity.
        diag.set_report_severity_action(UVM_ERROR,UVM_NO_ACTION);
        cfg = new();
        fc = new(diag);
        fs = new();
        ls = new();
        fc.frame_ap.connect(fs.analysis_export);
        fc.pixel_ap.connect(ls.analysis_export);
        fc.frame_ap.resolve_bindings();
        fc.pixel_ap.resolve_bindings();
        anchors();
        ecc();
        lengths();
        malformed();
        redundancy();
        images();
        stream();
        frame_plans();
        channel_ids();
        $display("R1_PROTOCOL_PASS checks=%0d frames=%0d lines=%0d",checks,fs.seen.size(),ls.seen.size());
        $finish;
    end
endmodule
