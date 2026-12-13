`timescale 1ps/1ps
package r1_protocol_pkg;
    import uvm_pkg::*;
    import r1_types_pkg::*;
    import mipi_csi_common_pkg::*;

    typedef int unsigned r1_pixels[$];
    typedef byte unsigned r1_bytes[$];

    class r1_codec;
        static function string dt_error(int unsigned dt);
            case (dt) inside
                [0:3], [8:15], ['h12:'h16], ['h2a:'h2c]: return "";
                [5:7], 'h17, 'h1b, 'h25, ['h39:'h3d], 'h3f: return "RESERVED";
                [0:63]: return "UNSUPPORTED";
                default: return "DT_RANGE";
            endcase
        endfunction

        static function int group_size(int unsigned dt);
            case (dt)
                'h2a: return 1;
                'h2b: return 4;
                'h2c: return 2;
                default: return 0;
            endcase
        endfunction

        static function bit valid_wc(int unsigned dt, int wc, r1_diag diag);
            int g = group_size(dt);
            if (wc > 65535) begin
                diag.fail("WC_RANGE", -1, $sformatf("bytes=%0d", wc));
                return 0;
            end
            if (g && (!wc || (g != 1 && wc % (g+1) != 0))) begin
                diag.fail("RAW_GROUP", -1, $sformatf("dt=%h wc=%0d", dt, wc));
                return 0;
            end
            return 1;
        endfunction

        static function bit pack_raw(input int unsigned dt, input r1_pixels pixels,
                output r1_bytes data, input r1_diag diag, input bit pad = 0,
                input int unsigned pad_value = 0);
            int g = group_size(dt);
            int low, width;
            int unsigned value;
            byte unsigned tail;
            data.delete();
            if (!g || !pixels.size() || (!pad && pixels.size() % g)) begin
                diag.fail("RAW_GROUP", -1, $sformatf("dt=%h width=%0d", dt, pixels.size()));
                return 0;
            end
            low = g == 1 ? 0 : 8/g;
            width = ((pixels.size()+g-1)/g)*g;
            if (!valid_wc(dt, width + (low ? width/g : 0), diag)) return 0;
            for (int i = 0; i < width; i += g) begin
                tail = 0;
                for (int j = 0; j < g; j++) begin
                    value = i+j < pixels.size() ? pixels[i+j] : pad_value;
                    if (value >> (8+low)) begin
                        diag.fail("PIXEL_RANGE", -1, $sformatf("dt=%h x=%0d value=%h",dt,i+j,value));
                        data.delete();
                        return 0;
                    end
                    data.push_back(value >> low);
                    tail |= (value & ((1<<low)-1)) << (j*low);
                end
                if (low) data.push_back(tail);
            end
            if (width != pixels.size())
                diag.observe("PIXEL_PAD", -1, $sformatf("valid=%0d sent=%0d pad=%h",
                    pixels.size(),width,pad_value));
            return 1;
        endfunction

        static function bit unpack_raw(input int unsigned dt, input r1_bytes data,
                output r1_pixels pixels, input r1_diag diag);
            int g = group_size(dt);
            int low;
            pixels.delete();
            if (!g) begin
                diag.fail("RAW_GROUP", -1, $sformatf("not RAW dt=%h",dt));
                return 0;
            end
            if (!valid_wc(dt,data.size(),diag)) return 0;
            low = g == 1 ? 0 : 8/g;
            for (int i = 0; i < data.size(); i += g + (low != 0))
                for (int j = 0; j < g; j++)
                    pixels.push_back((int'(data[i+j]) << low) |
                        (low ? (data[i+g] >> (j*low)) & ((1<<low)-1) : 0));
            return 1;
        endfunction

        static function logic [15:0] crc(r1_bytes data);
            logic [15:0] result = '1;
            foreach (data[i]) result = mipi_csi_crc16_byte(result,data[i]);
            return result;
        endfunction

        static function logic [15:0] ph_crc(logic [31:0] h);
            logic [15:0] result = '1;
            for (int i = 0; i < 4; i++) result = mipi_csi_crc16_byte(result,h[8*i+:8]);
            return result;
        endfunction

        static function bit routes_ok(r1_config cfg, r1_diag diag);
            if (cfg.phy == R1_D ? cfg.n inside {1,2,4} : cfg.n inside {1,2,3}) return 1;
            diag.fail("ROUTE_COUNT",-1,$sformatf("n=%0d",cfg.n));
            return 0;
        endfunction

        static function r1_burst encode(r1_packet p, r1_config cfg, r1_diag diag);
            r1_burst b;
            r1_bytes bytes;
            logic [7:0] di;
            logic [15:0] f, pf;
            logic [31:0] h;
            string err = dt_error(p.dt);
            if (!routes_ok(cfg,diag)) return null;
            if (err != "") begin
                diag.fail(err,-1,$sformatf("dt=%h",p.dt));
                return null;
            end
            if (p.vc >= (cfg.phy == R1_D ? 16 : 32)) begin
                diag.fail("VC_RANGE",-1,$sformatf("vc=%0d",p.vc));
                return null;
            end
            if (p.dt < 16 && (p.payload.size() || p.short_data > 65535)) begin
                diag.fail("SHORT_FORMAT",-1,$sformatf("f=%h bytes=%0d",p.short_data,p.payload.size()));
                return null;
            end
            if (!valid_wc(p.dt,p.payload.size(),diag)) return null;
            b = new();
            b.epoch = p.epoch;
            b.burst_id = p.burst_id;
            di = {p.vc[1:0],p.dt[5:0]};
            f = p.dt < 16 ? p.short_data : p.payload.size();
            if (cfg.phy == R1_D) begin
                h = {p.vc[3:2],mipi_csi_ecc_gen(di,f,p.vc[3:2]),f,di};
                for (int i = 0; i < 4; i++) b.add(i%cfg.n,{8'b0,h[8*i+:8]});
            end else begin
                h = {f,di,5'b0,p.vc[4:2]};
                pf = ph_crc(h);
                for (int l = 0; l < cfg.n; l++)
                    for (int k = 0; k < 2; k++) begin
                        if (k) b.add(l,0,1);
                        b.add(l,h[15:0]);
                        b.add(l,f);
                        b.add(l,pf);
                    end
            end
            if (p.dt < 16) return b;
            bytes = p.payload;
            pf = crc(bytes);
            bytes.push_back(pf[7:0]);
            bytes.push_back(pf[15:8]);
            if (cfg.phy == R1_D) begin
                foreach (bytes[i]) b.add((i+4)%cfg.n,{8'b0,bytes[i]});
            end else begin
                while (bytes.size() % (2*cfg.n)) bytes.push_back(0);
                for (int i = 0; i < bytes.size(); i += 2)
                    b.add((i/2)%cfg.n,{bytes[i+1],bytes[i]});
            end
            return b;
        endfunction

        local static function bit d_head(r1_burst b, int n, r1_packet p, r1_diag diag);
            mipi_csi_ecc_result_t e;
            logic [31:0] h;
            int pos;
            for (int i = 0; i < 4; i++) begin
                if (b.lanes[i%n].size() <= i/n) begin
                    diag.fail("HEADER_SHORT",i%n,$sformatf("byte=%0d",i));
                    return 0;
                end
                h[i*8+:8] = b.lanes[i%n][i/n].data[7:0];
                if (b.lanes[i%n][i/n].sync || b.lanes[i%n][i/n].invalid ||
                    $isunknown(h[i*8+:8])) begin
                    diag.fail("HEADER_INVALID",i%n,$sformatf("byte=%0d",i));
                    return 0;
                end
            end
            p.raw_header = h;
            e = mipi_csi_ecc_check(h[7:0],h[23:8],h[31:30],h[29:24]);
            p.syndrome = e.syndrome;
            if (e.status == 3) begin
                diag.fail("ECC_UNCORRECTABLE",-1,$sformatf("raw=%h syndrome=%h",h,e.syndrome));
                return 0;
            end
            p.effective_header = {e.vcx,mipi_csi_ecc_gen(e.di,e.wc,e.vcx),e.wc,e.di};
            if (e.status) begin
                pos = $clog2(h ^ p.effective_header);
                diag.fail(e.status == 1 ? "ECC_CORRECTED" : "ECC_PARITY", (pos/8)%n,
                    $sformatf("byte=%0d bit=%0d logical=%0d syndrome=%h raw=%h effective=%h",
                        pos/8,pos%8,e.status == 1 ? e.bitpos : pos-24,e.syndrome,h,p.effective_header));
            end
            p.vc = {e.vcx,e.di[7:6]};
            p.dt = e.di[5:0];
            return 1;
        endfunction

        local static function bit c_head(r1_burst b, int n, r1_packet p, r1_diag diag);
            bit found, conflict, boundary_bad, bad;
            logic [47:0] h;
            r1_token t;
            int selected;
            for (int l = 0; l < n; l++) begin
                if (b.lanes[l].size() < 7) begin
                    diag.fail("HEADER_SHORT",l,$sformatf("tokens=%0d",b.lanes[l].size()));
                    boundary_bad = 1;
                    continue;
                end
                t = b.lanes[l][3];
                if (!t.sync || t.invalid || t.sync_type !== 3'd3) begin
                    diag.fail("S1_POSITION",l,"expected type 3 at token 3");
                    boundary_bad = 1;
                end
                for (int k = 0; k < 2; k++) begin
                    bad = 0;
                    for (int i = 0; i < 3; i++) begin
                        t = b.lanes[l][4*k+i];
                        h[16*i+:16] = t.data;
                        bad |= t.invalid || t.sync || $isunknown(t.data);
                        if (t.sync) boundary_bad = 1;
                    end
                    p.c_header[l][k] = h;
                    if (bad || h[7:3] || h[47:32] != ph_crc(h[31:0])) begin
                        diag.fail(bad ? "HEADER_INVALID" : h[7:3] ? "HEADER_RESERVED" : "CRC_HEADER",
                            l,$sformatf("copy=%0d raw=%h calc=%h",k,h,ph_crc(h[31:0])));
                        continue;
                    end
                    p.c_valid[l][k] = 1;
                    if (!found) begin
                        p.effective_header = h[31:0];
                        selected = 2*l+k;
                        found = 1;
                    end else if (p.effective_header != h[31:0]) conflict = 1;
                end
            end
            p.raw_header = p.c_header[0][0][31:0];
            if (!found || conflict || boundary_bad) begin
                p.effective_header = 'x;
                if (!found || conflict)
                    diag.fail(conflict ? "HEADER_CONFLICT" : "NO_VALID_HEADER",-1,"no trustworthy consensus");
                return 0;
            end
            diag.observe("HEADER_SELECTED",selected/2,$sformatf("copy=%0d all valid copies agree",selected%2));
            p.vc = {p.effective_header[2:0],p.effective_header[15:14]};
            p.dt = p.effective_header[13:8];
            return 1;
        endfunction

        static function r1_packet decode(r1_burst b, r1_config cfg, r1_diag diag);
            r1_packet p = new();
            int n = cfg.n;
            bit c = cfg.phy == R1_C;
            int start_idx, f, count, needed, l;
            r1_token t;
            r1_bytes bytes;
            string err;
            p.rejected = 1;
            p.epoch = b.epoch;
            p.burst_id = b.burst_id;
            if (!routes_ok(cfg,diag)) return p;
            for (int i = n; i < 4; i++)
                if (b.lanes[i].size()) begin
                    diag.fail("INACTIVE_ROUTE",i,"unexpected tokens");
                    return p;
                end
            if (c) begin
                if (!c_head(b,n,p,diag)) return p;
                f = p.effective_header[31:16];
                start_idx = 7;
            end else begin
                if (!d_head(b,n,p,diag)) return p;
                f = p.effective_header[23:8];
                start_idx = 4/n;
            end
            err = dt_error(p.dt);
            if (err != "") begin
                diag.fail(err,-1,$sformatf("dt=%h",p.dt));
                return p;
            end
            if (p.dt < 16) p.short_data = f;
            else if (!valid_wc(p.dt,f,diag)) return p;
            needed = p.dt < 16 ? 0 : f+2;
            for (int i = 0; i < n; i++) count += b.lanes[i].size()-start_idx;
            for (int i = 0; i < n; i++)
                if (b.lanes[i].size()-start_idx != count/n + (!c && i < count%n)) begin
                    diag.fail(c ? "FILL_ALIGNMENT" : "LANE_LENGTH",i,
                        $sformatf("tokens=%0d total_after_header=%0d",b.lanes[i].size(),count));
                    return p;
                end
            if ((c ? count*2 : count) < needed || ((!c || !needed) && count != needed)) begin
                diag.fail("WC_RANGE",-1,$sformatf("expected=%0d observed=%0d",needed,c ? count*2 : count));
                return p;
            end
            if (!needed) begin
                p.rejected = 0;
                return p;
            end
            for (int i = 0; i < count; i++) begin
                l = i%n;
                t = b.lanes[l][start_idx+i/n];
                if (t.invalid || t.sync || $isunknown(t.data[7:0]) || (c && $isunknown(t.data[15:8]))) begin
                    diag.fail("DATA_INVALID",l,$sformatf("token=%0d",start_idx+i/n));
                    return p;
                end
                bytes.push_back(t.data[7:0]);
                if (c) bytes.push_back(t.data[15:8]);
            end
            if (f) p.payload = bytes[0:f-1];
            p.crc_rx = {bytes[f+1],bytes[f]};
            p.crc_calc = crc(p.payload);
            p.rejected = 0;
            if (p.crc_rx != p.crc_calc) begin
                diag.fail("CRC_DATA",-1,$sformatf("rx=%h calc=%h",p.crc_rx,p.crc_calc));
                p.rejected = 1;
            end
            for (int i = needed; i < bytes.size(); i++)
                if (bytes[i]) begin
                    diag.fail("FILL_VALUE",(i/2)%n,$sformatf("offset=%0d value=%h",i,bytes[i]));
                    p.rejected = 1;
                    return p;
                end
            if (c && bytes.size()-needed >= 2*n) begin
                diag.fail("FILL_EXTRA",-1,$sformatf("fill=%0d n=%0d",bytes.size()-needed,n));
                p.rejected = 1;
            end
            return p;
        endfunction
    endclass

    // Application-side intent. Validate and pack the entire frame before FS
    // so an invalid later line cannot leave a half-sent image on the port.
    typedef r1_packet r1_packet_queue[$];
    class r1_frame_plan;
        int unsigned vc, frame_no = 1, dt = 'h2a;
        bit line_sync, zero_line_numbers, pad;
        int unsigned pad_value;
        r1_pixels rows[$];
        r1_bytes leading_metadata[$], trailing_metadata[$];

        local function r1_packet make_packet(int unsigned kind, int unsigned value = 0);
            r1_packet p = new();
            p.vc = vc;
            p.dt = kind;
            p.short_data = value;
            return p;
        endfunction

        local function bit metadata(input r1_bytes records[$], ref r1_packet_queue packets,
                                    input r1_diag diag);
            foreach (records[i]) begin
                r1_packet p = make_packet('h12);
                if (!r1_codec::valid_wc(p.dt,records[i].size(),diag)) return 0;
                p.payload = records[i];
                packets.push_back(p);
            end
            return 1;
        endfunction

        function bit build(input r1_config cfg, input r1_diag diag, output r1_packet_queue packets);
            r1_packet_queue pending;
            packets.delete();
            if (!rows.size() || frame_no > 65535 || (line_sync && !zero_line_numbers &&
                rows.size() > 65535) || vc >= (cfg.phy == R1_D ? 16 : 32)) begin
                diag.fail("FRAME_CONFIG",-1,$sformatf("vc=%0d frame=%0d rows=%0d",vc,frame_no,rows.size()));
                return 0;
            end
            pending.push_back(make_packet(0,frame_no));
            if (!metadata(leading_metadata,pending,diag)) return 0;
            foreach (rows[y]) begin
                r1_packet p = make_packet(dt);
                int unsigned number = zero_line_numbers ? 0 : y+1;
                if (rows[y].size() != rows[0].size()) begin
                    diag.fail("LINE_WIDTH",-1,$sformatf("line=%0d width=%0d expected=%0d",
                              y,rows[y].size(),rows[0].size()));
                    return 0;
                end
                if (!r1_codec::pack_raw(dt,rows[y],p.payload,diag,pad,pad_value)) return 0;
                if (line_sync) pending.push_back(make_packet(2,number));
                pending.push_back(p);
                if (line_sync) pending.push_back(make_packet(3,number));
            end
            if (!metadata(trailing_metadata,pending,diag)) return 0;
            pending.push_back(make_packet(1,frame_no));
            packets = pending;
            return 1;
        endfunction
    endclass

    class r1_line extends uvm_object;
        int unsigned vc, dt, epoch, burst_id, frame_no, frame_seq, line_no, line_seq;
        int unsigned transmitted_width;
        bit has_sync, rejected;
        int first_diff = -1;
        r1_pixels pixels;
    endclass

    class r1_frame extends uvm_object;
        int unsigned vc, epoch, frame_no, frame_seq, first_burst, last_burst;
        bit rejected;
        r1_line lines[$];
        r1_packet metadata[$];
        int unsigned line_count[int];
    endclass

    class r1_frame_state;
        r1_frame frame;
        bit ls, has_data, trailing;
        int unsigned number, wc[int];
        bit uses_sync[int], zero_number[int];
    endclass

    class r1_frame_checker;
        uvm_analysis_port #(r1_line) pixel_ap;
        uvm_analysis_port #(r1_frame) frame_ap;
        int unsigned frame_period = 65535;
        bit allow_skip[32];
        int unsigned expected_lines[32][int], valid_width[32][int];
        int unsigned pad_value[32][int];
        local r1_diag diag;
        local r1_frame_state active[int];
        local int unsigned previous[int], seq_no[32];
        local r1_packet planned[$];
        local r1_pixels originals[$];
        local bit checking_order;

        function new(r1_diag diag);
            this.diag = diag;
            pixel_ap = new("pixel_ap",diag);
            frame_ap = new("frame_ap",diag);
        endfunction

        function void reset();
            active.delete();
            previous.delete();
            foreach (seq_no[i]) seq_no[i] = 0;
            planned.delete();
            originals.delete();
            checking_order = 0;
        endfunction

        // Optional independent, link-ordered plan. RAW originals are valid pixels,
        // not a second decode of expected transport bytes.
        function void expect_packet(r1_packet p, r1_pixels pixels = {});
            r1_packet snapshot = new();
            snapshot.copy(p);
            planned.push_back(snapshot);
            originals.push_back(pixels);
            checking_order = 1;
        endfunction

        local function void error(string code, int vc, string detail);
            if (active.exists(vc)) active[vc].frame.rejected = 1;
            diag.fail(code,-1,$sformatf("vc=%0d %s",vc,detail));
        endfunction

        local function void start_frame(r1_packet p);
            int v = p.vc;
            int unsigned next_no;
            r1_frame_state s = new();
            if (active.exists(v)) error("DUPLICATE_FS",v,"previous frame still open");
            active[v] = s;
            s.frame = new();
            s.frame.vc = v;
            s.frame.epoch = p.epoch;
            s.frame.first_burst = p.burst_id;
            s.frame.frame_no = p.short_data;
            s.frame.frame_seq = seq_no[v]++;
            if (!frame_period || frame_period > 65535 || p.short_data > frame_period)
                error("FRAME_NUMBER",v,$sformatf("number=%0d period=%0d",p.short_data,frame_period));
            else if (previous.exists(v)) begin
                next_no = previous[v] ? previous[v]%frame_period+1 : 0;
                if (p.short_data != next_no && !(allow_skip[v] && next_no &&
                    p.short_data == next_no%frame_period+1))
                    error("FRAME_NUMBER",v,$sformatf("previous=%0d got=%0d",previous[v],p.short_data));
            end
            previous[v] = p.short_data;
        endfunction

        local function void accept_line(r1_packet p, r1_pixels original);
            int v = p.vc;
            int d = p.dt;
            r1_frame_state s = active[v];
            r1_line line = new();
            int width;
            if (s.trailing) error("METADATA_ORDER",v,"image after trailing metadata");
            if (s.has_data) begin
                error("MISSING_LE",v,"second image before LE");
                s.ls = 0;
                s.has_data = 0;
            end
            if (!r1_codec::unpack_raw(d,p.payload,line.pixels,diag)) begin
                s.frame.rejected = 1;
                return;
            end
            line.vc = v;
            line.dt = d;
            line.burst_id = p.burst_id;
            line.epoch = p.epoch;
            line.frame_no = s.frame.frame_no;
            line.frame_seq = s.frame.frame_seq;
            line.rejected = p.rejected;
            line.line_seq = s.frame.line_count[d]++;
            line.has_sync = s.ls;
            line.line_no = s.ls ? s.number : 0;
            line.transmitted_width = line.pixels.size();
            if (!line.line_seq) begin
                s.wc[d] = p.payload.size();
                s.uses_sync[d] = s.ls;
                s.zero_number[d] = !s.number;
            end
            if (s.wc[d] != p.payload.size())
                error("LINE_LENGTH",v,$sformatf("dt=%h wc=%0d expected=%0d",d,p.payload.size(),s.wc[d]));
            if (s.uses_sync[d] != s.ls)
                error("LINE_SYNC",v,$sformatf("dt=%h line=%0d",d,line.line_seq));
            if (s.ls && s.number != (s.zero_number[d] ? 0 : line.line_seq+1))
                error("LINE_NUMBER",v,$sformatf("dt=%h line=%0d number=%0d",d,line.line_seq,s.number));
            s.has_data = s.ls;
            if (valid_width[v].exists(d)) begin
                width = valid_width[v][d];
                if (width <= 0 || width > line.transmitted_width ||
                    line.transmitted_width-width >= r1_codec::group_size(d))
                    error("LINE_WIDTH",v,$sformatf("valid=%0d sent=%0d",width,line.transmitted_width));
                else begin
                    if (pad_value[v].exists(d))
                        for (int x = width; x < line.transmitted_width; x++)
                            if (line.pixels[x] != pad_value[v][d]) begin
                                error("PIXEL_PAD_VALUE",v,$sformatf("dt=%h x=%0d",d,x));
                                break;
                            end
                    line.pixels = line.pixels[0:width-1];
                end
            end
            if (original.size() && original.size() != line.pixels.size())
                error("LINE_WIDTH",v,$sformatf("expected=%0d got=%0d",original.size(),line.pixels.size()));
            else foreach (original[x])
                if (line.pixels[x] != original[x]) begin
                    line.first_diff = x;
                    line.rejected = 1;
                    error("PIXEL_MISMATCH",v,$sformatf("frame_seq=%0d dt=%h line_seq=%0d x=%0d expected=%h got=%h",
                        line.frame_seq,d,line.line_seq,x,original[x],line.pixels[x]));
                    break;
                end
            s.frame.lines.push_back(line);
            pixel_ap.write(line);
        endfunction

        function void accept(r1_packet p);
            int v = p.vc;
            r1_frame_state s;
            r1_packet exp, meta;
            r1_pixels original;
            if (checking_order) begin
                if (!planned.size()) error("PACKET_EXTRA",v,"no expected packet");
                else begin
                    exp = planned.pop_front();
                    original = originals.pop_front();
                    if (!p.rejected && (p.vc != exp.vc || p.dt != exp.dt ||
                        (p.dt < 16 && p.short_data != exp.short_data))) begin
                        error("PACKET_ORDER",v,$sformatf("dt=%h expected vc=%0d dt=%h",p.dt,exp.vc,exp.dt));
                        original.delete();
                    end else if (!p.rejected && p.dt >= 16 && !original.size() && exp.payload != p.payload)
                        error("PAYLOAD_MISMATCH",v,$sformatf("dt=%h",p.dt));
                end
            end
            if (p.rejected) begin
                if ($isunknown(p.effective_header) || !active.exists(v)) return;
                active[v].frame.rejected = 1;
                // A complete damaged RAW line still has a trustworthy position.
                // Publish it marked bad, not as a missing line or a clean image.
                if (!r1_codec::group_size(p.dt) || $isunknown(p.crc_rx) || !p.payload.size()) return;
            end
            if (p.vc > 31) begin
                error("VC_RANGE",v,"outside CSI VC range");
                return;
            end
            if (p.dt == 0) begin
                start_frame(p);
                return;
            end
            if (!(p.dt inside {[1:3],'h12,['h2a:'h2c]})) return;
            if (!active.exists(v)) begin
                error("MISSING_FS",v,$sformatf("dt=%h",p.dt));
                return;
            end
            s = active[v];
            if (p.epoch != s.frame.epoch) begin
                error("FRAME_EPOCH",v,"packet crosses reset");
                return;
            end
            case (p.dt)
                1: begin
                    if (s.ls) error("MISSING_LE",v,"FE while line open");
                    if (s.frame.frame_no != p.short_data)
                        error("FRAME_END_NUMBER",v,$sformatf("fs=%0d fe=%0d",s.frame.frame_no,p.short_data));
                    if (!s.frame.lines.size()) error("EMPTY_FRAME",v,"no image");
                    foreach (expected_lines[v][d])
                        if (s.frame.line_count[d] != expected_lines[v][d])
                            error("LINE_COUNT",v,$sformatf("dt=%h expected=%0d got=%0d",
                                d,expected_lines[v][d],s.frame.line_count[d]));
                    s.frame.last_burst = p.burst_id;
                    frame_ap.write(s.frame);
                    active.delete(v);
                end
                2: begin
                    if (s.ls) error("MISSING_LE",v,"LS while line open");
                    s.ls = 1;
                    s.has_data = 0;
                    s.number = p.short_data;
                end
                3: begin
                    if (!s.ls) error("MISSING_LS",v,"LE without LS");
                    else if (!s.has_data) error("EMPTY_LINE",v,"no image between LS and LE");
                    else if (s.number != p.short_data)
                        error("LINE_END_NUMBER",v,$sformatf("ls=%0d le=%0d",s.number,p.short_data));
                    s.ls = 0;
                    s.has_data = 0;
                end
                'h12: begin
                    if (s.ls) error("METADATA_ORDER",v,"metadata inside image line");
                    if (s.frame.lines.size()) s.trailing = 1;
                    meta = new();
                    meta.copy(p);
                    s.frame.metadata.push_back(meta);
                end
                default: accept_line(p,original);
            endcase
        endfunction

        function void finish();
            foreach (active[v]) begin
                if (active[v].ls) error("MISSING_LE",v,"end of stream");
                error("MISSING_FE",v,"end of stream");
            end
            if (planned.size()) error("PACKET_MISSING",planned[0].vc,$sformatf("remaining=%0d",planned.size()));
            reset();
        endfunction
    endclass
endpackage
