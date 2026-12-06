// ----------------------------------------------------------------------------
// mipi_csi_coverage.sv
// 用途：M5 Phase 2a 功能覆盖率（3 个 covergroup，非 UVM 组件，可被
//       checker/引擎/负向用例直接采样）。
//   csi_cg  ：checker 对每个 actual item 采样（pkt_kind/dt/vc/wc bins）；
//   cphy_cg ：cphy 引擎对每个符号采样（wire_state 6 值/合法 30 跳变/region/nflip）；
//   err_cg  ：负向用例对命中的错误码采样（8 个注入错误码 + OK）。
// report() 打印各 covergroup 的覆盖率与采样数（UVM_NONE，回归 LOW 亦可见）。
// 依据：m5_phase2a_coverage_contract §1。
// ----------------------------------------------------------------------------
class mipi_csi_coverage;
    int unsigned n_csi;    // csi_cg 采样数
    int unsigned n_cphy;   // cphy_cg 采样数
    int unsigned n_err;    // err_cg 采样数

    // ---- CSI-2 包级覆盖 ----
    covergroup csi_cg with function sample(bit is_long, logic [5:0] dt, logic [3:0] vc, logic [15:0] wc);
        cp_kind : coverpoint is_long {
            bins short_pkt = {1'b0};
            bins long_pkt  = {1'b1};
        }
        cp_dt : coverpoint dt {
            bins fs    = {DT_FRAME_START};
            bins fe    = {DT_FRAME_END};
            bins ls    = {DT_LINE_START};
            bins le    = {DT_LINE_END};
            bins gs    = {[6'h08:6'h0F]};   // Generic Short 1~8
            bins emb   = {DT_EMBEDDED8};
            bins yuv   = {DT_YUV422_8};
            bins rgb   = {DT_RGB888};
            bins raw8  = {DT_RAW8};
            bins raw12 = {DT_RAW12};
        }
        cp_vc : coverpoint vc;
        cp_wc : coverpoint wc {
            bins wc0      = {16'd0};
            bins wc1      = {16'd1};
            bins wc2_15   = {[16'd2:16'd15]};
            bins wc16_255 = {[16'd16:16'd255]};
            bins wc_gt255 = {[16'd256:16'hFFFF]};
        }
    endgroup

    // ---- C-PHY 线级覆盖 ----
    covergroup cphy_cg with function sample(logic [2:0] prev_ws, logic [2:0] cur_ws,
                                            logic [15:0] word, int unsigned nflip);
        cp_prev_ws : coverpoint prev_ws {
            bins ws[]  = {[3'd0:3'd5]};
            ignore_bins ill = {[3'd6:3'd7]};
        }
        cp_cur_ws : coverpoint cur_ws {
            bins ws[]  = {[3'd0:3'd5]};
            ignore_bins ill = {[3'd6:3'd7]};
        }
        // 合法 30 跳变（p!=c，p/c in 0..5）逐个 bin：prev*8+cur
        cp_trans : coverpoint (prev_ws * 8 + cur_ws) {
            bins legal_trans[] = {1,2,3,4,5, 8,10,11,12,13, 16,17,19,20,21,
                                  24,25,26,28,29, 32,33,34,35,37, 40,41,42,43,44};
        }
        // region：word[15:10]（word 序列 64 region 全遍历）
        cp_region : coverpoint word[15:10];
        // 每 word 的 flip 掩码 popcount（合法映射 region 最多 2 个 flip）
        cp_nflip : coverpoint nflip {
            bins n0 = {0};
            bins n1 = {1};
            bins n2 = {2};
            ignore_bins ill = {[3:$]};
        }
    endgroup

    // ---- 注入错误码覆盖 ----
    covergroup err_cg with function sample(mipi_csi_err_e code);
        cp_err : coverpoint code {
            bins ok            = {MIPI_CSI_OK};
            bins crc_data      = {MIPI_CSI_ERR_CRC_DATA};
            bins ecc_corrected = {MIPI_CSI_ERR_ECC_CORRECTED};
            bins ecc_uncorr    = {MIPI_CSI_ERR_ECC_UNCORRECTABLE};
            bins wc_range      = {MIPI_CSI_ERR_WC_RANGE};
            bins cphy_notrans  = {MIPI_CSI_ERR_CPHY_NO_TRANSITION};
            bins cphy_illegal  = {MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL};
            bins cphy_sync     = {MIPI_CSI_ERR_CPHY_SYNC};
            bins cphy_post     = {MIPI_CSI_ERR_CPHY_POST};
        }
    endgroup

    function new();
        csi_cg  = new();
        cphy_cg = new();
        err_cg  = new();
        n_csi = 0; n_cphy = 0; n_err = 0;
    endfunction

    // checker 对每个 actual item 采样
    function automatic void sample_csi(mipi_csi_item item);
        n_csi++;
        csi_cg.sample(item.pkt_kind == MIPI_CSI_LONG_PKT, item.dt, item.vc, item.wc);
    endfunction

    // cphy 引擎对每个符号采样（word 提供 region/nflip 上下文）
    function automatic void sample_cphy(logic [2:0] prev_ws, logic [2:0] cur_ws, logic [15:0] word);
        int unsigned nflip;
        nflip = $countones(mipi_csi_cphy_flip_by_region(word[15:10]));
        n_cphy++;
        cphy_cg.sample(prev_ws, cur_ws, word, nflip);
    endfunction

    // 负向用例对命中的错误码采样
    function automatic void sample_err(mipi_csi_err_e code);
        n_err++;
        err_cg.sample(code);
    endfunction

    // 打印各 covergroup 覆盖率（get_coverage 取内存计数，无需 URG）
    function void report(string tag = "COVERAGE");
        `uvm_info("COVERAGE", $sformatf(
            "[%s] csi_cg : total=%0.0f%% kind=%0.0f%% dt=%0.0f%% vc=%0.0f%% wc=%0.0f%% (samples=%0d)",
            tag, csi_cg.get_coverage(), csi_cg.cp_kind.get_coverage(), csi_cg.cp_dt.get_coverage(),
            csi_cg.cp_vc.get_coverage(), csi_cg.cp_wc.get_coverage(), n_csi), UVM_NONE)
        `uvm_info("COVERAGE", $sformatf(
            "[%s] cphy_cg: total=%0.0f%% prev_ws=%0.0f%% cur_ws=%0.0f%% trans=%0.0f%% region=%0.0f%% nflip=%0.0f%% (samples=%0d)",
            tag, cphy_cg.get_coverage(), cphy_cg.cp_prev_ws.get_coverage(), cphy_cg.cp_cur_ws.get_coverage(),
            cphy_cg.cp_trans.get_coverage(), cphy_cg.cp_region.get_coverage(),
            cphy_cg.cp_nflip.get_coverage(), n_cphy), UVM_NONE)
        `uvm_info("COVERAGE", $sformatf(
            "[%s] err_cg : total=%0.0f%% err=%0.0f%% (samples=%0d)",
            tag, err_cg.get_coverage(), err_cg.cp_err.get_coverage(), n_err), UVM_NONE)
    endfunction
endclass
