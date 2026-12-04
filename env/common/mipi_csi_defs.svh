// --------------------------------------------------------------------
// 用途: MIPI CSI-2 TX+RX UVM VIP 公共定义
//       协议常量、枚举、时序参数结构体、错误码、错误注入与 debug 配置结构体
// 依赖: 无外部依赖；由 mipi_csi_common_pkg.sv 在 package 内部 `include
// 规范依据:
//   - MIPI CSI-2 v4.0.1 (Data Types Table 10, Packet Format, ECC/CRC)
//   - MIPI D-PHY v2.5   (Table 18: High-Speed Transmit Timings)
//   - MIPI C-PHY v2.1   (Table 27/35: Tri-level Transmit Timings)
// --------------------------------------------------------------------

// 1) 版本字符串
localparam string MIPI_CSI2_VERSION_STR  = "CSI-2 v4.0.1";
localparam string MIPI_DPHY_VERSION_STR  = "D-PHY v2.5";
localparam string MIPI_CPHY_VERSION_STR  = "C-PHY v2.1";

// 2) 全局尺寸参数
localparam int  MIPI_CSI_MAX_LANES            = 8;
localparam int  MIPI_CSI_MAX_TRIOS            = 4;
localparam int  MIPI_CSI_MAX_VC               = 32;
localparam int  MIPI_CSI_MAX_WC               = 65535;
localparam int  MIPI_CSI_PPI_DATA_W_MAX       = 64;
localparam int  MIPI_CSI_CPHY_SYMBOLS_PER_WORD = 7;
localparam int  MIPI_CSI_CPHY_SYM_W           = 3;

// 3) 数据类型 (CSI-2 v4.0.1 Table 10)
localparam logic [5:0] DT_FRAME_START      = 6'h00;
localparam logic [5:0] DT_FRAME_END        = 6'h01;
localparam logic [5:0] DT_LINE_START       = 6'h02;
localparam logic [5:0] DT_LINE_END         = 6'h03;
localparam logic [5:0] DT_GENERIC_SHORT1   = 6'h08;
localparam logic [5:0] DT_GENERIC_SHORT2   = 6'h09;
localparam logic [5:0] DT_GENERIC_SHORT3   = 6'h0A;
localparam logic [5:0] DT_GENERIC_SHORT4   = 6'h0B;
localparam logic [5:0] DT_NULL             = 6'h10;
localparam logic [5:0] DT_BLANKING         = 6'h11;
localparam logic [5:0] DT_EMBEDDED8        = 6'h12;
localparam logic [5:0] DT_GENERIC_LONG1    = 6'h13;
localparam logic [5:0] DT_YUV422_8         = 6'h1E;
localparam logic [5:0] DT_YUV422_10        = 6'h1F;
localparam logic [5:0] DT_RGB565           = 6'h22;
localparam logic [5:0] DT_RGB888           = 6'h24;
localparam logic [5:0] DT_RAW8             = 6'h2A;
localparam logic [5:0] DT_RAW10            = 6'h2B;
localparam logic [5:0] DT_RAW12            = 6'h2C;
localparam logic [5:0] DT_RAW14            = 6'h2D;
localparam logic [5:0] DT_RAW16            = 6'h2E;
localparam logic [5:0] DT_USER_DEFINED1    = 6'h30;

// 4) 枚举
typedef enum logic [0:0] {
    MIPI_CSI_LONG_PKT  = 1'b0,
    MIPI_CSI_SHORT_PKT = 1'b1
} mipi_csi_pkt_kind_e;

typedef enum logic [0:0] {
    MIPI_STOP_LP11  = 1'b0, // D-PHY Stop
    MIPI_STOP_LP111 = 1'b1  // C-PHY Stop
} mipi_csi_stop_e;

typedef enum logic [0:0] {
    MIPI_ROLE_PROTOCOL = 1'b0,
    MIPI_ROLE_PHY      = 1'b1
} mipi_csi_role_e;

typedef enum logic [1:0] {
    DPHY_LP_00 = 2'b00,
    DPHY_LP_01 = 2'b01,
    DPHY_LP_10 = 2'b10,
    DPHY_LP_11 = 2'b11
} mipi_csi_dphy_lp_e;

typedef enum logic [4:0] {
    DPHY_ST_OFF          = 5'd0,
    DPHY_ST_STOP         = 5'd1,
    DPHY_ST_HS_REQUEST   = 5'd2,
    DPHY_ST_HS_ZERO      = 5'd3,
    DPHY_ST_HS_SYNC      = 5'd4,
    DPHY_ST_HS_DATA      = 5'd5,
    DPHY_ST_HS_TRAIL     = 5'd6,
    DPHY_ST_HS_EXIT      = 5'd7,
    DPHY_ST_ESC_REQUEST  = 5'd8,
    DPHY_ST_ESC_COMMAND  = 5'd9,
    DPHY_ST_ESC_LPDT     = 5'd10,
    DPHY_ST_ESC_ULPS     = 5'd11,
    DPHY_ST_ULPS         = 5'd12,
    DPHY_ST_TURNAROUND   = 5'd13,
    DPHY_ST_ERROR        = 5'd14
} mipi_csi_dphy_state_e;

typedef enum logic [2:0] {
    CPHY_WS_PX = 3'd0, // A high, B low, C mid
    CPHY_WS_NX = 3'd1,
    CPHY_WS_PY = 3'd2,
    CPHY_WS_NY = 3'd3,
    CPHY_WS_PZ = 3'd4,
    CPHY_WS_NZ = 3'd5
} mipi_csi_cphy_ws_e;

typedef enum logic [1:0] {
    CPHY_LVL_LOW  = 2'd0,
    CPHY_LVL_MID  = 2'd1,
    CPHY_LVL_HIGH = 2'd2
    // 3 is reserved/illegal
} mipi_csi_cphy_lvl_e;

typedef enum logic [4:0] {
    CPHY_ST_OFF      = 5'd0,
    CPHY_ST_STOP     = 5'd1,
    CPHY_ST_PREPARE  = 5'd2,
    CPHY_ST_SETTLE   = 5'd3,
    CPHY_ST_PREAMBLE = 5'd4,
    CPHY_ST_SYNC     = 5'd5,
    CPHY_ST_DATA     = 5'd6,
    CPHY_ST_POST     = 5'd7,
    CPHY_ST_EXIT     = 5'd8,
    CPHY_ST_CALIB    = 5'd9,
    CPHY_ST_ULPS     = 5'd10,
    CPHY_ST_ERROR    = 5'd11
} mipi_csi_cphy_state_e;

// 5) 错误码
typedef enum logic [7:0] {
    MIPI_CSI_OK                      = 8'h00,
    MIPI_CSI_ERR_DPHY_LP_SEQ         = 8'h01,
    MIPI_CSI_ERR_DPHY_SOT            = 8'h02,
    MIPI_CSI_ERR_DPHY_SOT_SYNC       = 8'h03,
    MIPI_CSI_ERR_DPHY_EOT_SYNC       = 8'h04,
    MIPI_CSI_ERR_DPHY_ESC_CMD        = 8'h05,
    MIPI_CSI_ERR_DPHY_LP_SYNC        = 8'h06,
    MIPI_CSI_ERR_DPHY_FALSE_CTRL     = 8'h07,
    MIPI_CSI_ERR_DPHY_ULPS           = 8'h08,
    MIPI_CSI_ERR_DPHY_TIMING         = 8'h09,
    MIPI_CSI_ERR_CPHY_WIRE_STATE     = 8'h10,
    MIPI_CSI_ERR_CPHY_NO_TRANSITION  = 8'h11,
    MIPI_CSI_ERR_CPHY_SYNC           = 8'h12,
    MIPI_CSI_ERR_CPHY_POST           = 8'h13,
    MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL = 8'h14,
    MIPI_CSI_ERR_CPHY_WORD_ALIGN     = 8'h15,
    MIPI_CSI_ERR_ECC_CORRECTED       = 8'h20,
    MIPI_CSI_ERR_ECC_UNCORRECTABLE   = 8'h21,
    MIPI_CSI_ERR_ECC_PARITY          = 8'h22,
    MIPI_CSI_ERR_CRC_DATA            = 8'h23,
    MIPI_CSI_ERR_CRC_HEADER          = 8'h24,
    MIPI_CSI_ERR_WC_RANGE            = 8'h25,
    MIPI_CSI_ERR_DT_MISMATCH         = 8'h26,
    MIPI_CSI_ERR_VC_RANGE            = 8'h27,
    MIPI_CSI_ERR_FRAME_ORDER         = 8'h30,
    MIPI_CSI_ERR_LINE_ORDER          = 8'h31,
    MIPI_CSI_ERR_PPI_TIMEOUT         = 8'h40,
    MIPI_CSI_ERR_PPI_PROTOCOL        = 8'h41
} mipi_csi_err_e;

// 6) D-PHY 时序参数结构体与默认值函数 (D-PHY v2.5 Table 18)
typedef struct packed {
    longint unsigned ui_ps;
    longint unsigned t_lpx;
    longint unsigned t_hs_prepare_min;
    longint unsigned t_hs_prepare_max;
    longint unsigned t_hs_zero_min;
    longint unsigned t_hs_sync;
    longint unsigned t_hs_trail_min;
    longint unsigned t_hs_exit;
    longint unsigned t_hs_settle_min;
    longint unsigned t_hs_settle_max;
    longint unsigned t_clk_prepare_min;
    longint unsigned t_clk_prepare_max;
    longint unsigned t_clk_zero;
    longint unsigned t_clk_pre;
    longint unsigned t_clk_post;
    longint unsigned t_clk_trail;
    longint unsigned t_eot_max;
    longint unsigned t_lp_exit;
    longint unsigned t_wakeup;
    longint unsigned t_init;
    longint unsigned t_esc_timeout;
    longint unsigned t_hs_rx_timeout;
    longint unsigned t_ta_go;
    longint unsigned t_ta_get;
    longint unsigned t_ta_sure;
} mipi_csi_dphy_timing_t;

function automatic mipi_csi_dphy_timing_t mipi_csi_dphy_timing_default(input longint unsigned ui_ps);
    mipi_csi_dphy_timing_t t;
    t.ui_ps             = ui_ps;
    t.t_lpx             = 50_000; // >= 50ns
    t.t_hs_prepare_min  = 40_000 + 4*ui_ps;
    t.t_hs_prepare_max  = 85_000 + 6*ui_ps;
    t.t_hs_zero_min     = 145_000 + 10*ui_ps - t.t_hs_prepare_min;
    t.t_hs_sync         = 8*ui_ps; // n=1
    t.t_hs_trail_min    = ((60_000 + 4*ui_ps) > (8*ui_ps)) ? (60_000 + 4*ui_ps) : (8*ui_ps);
    t.t_hs_exit         = 100_000; // >= 100ns
    t.t_hs_settle_min   = 85_000 + 6*ui_ps;
    t.t_hs_settle_max   = 145_000 + 10*ui_ps;
    t.t_clk_prepare_min = 38_000;
    t.t_clk_prepare_max = 95_000;
    t.t_clk_zero        = 300_000 - t.t_clk_prepare_min;
    t.t_clk_pre         = 8*ui_ps;
    t.t_clk_post        = 60_000 + 52*ui_ps;
    t.t_clk_trail       = 60_000;
    t.t_eot_max         = 105_000 + 12*ui_ps; // n=1
    t.t_lp_exit         = 2*t.t_lpx;
    t.t_wakeup          = 1_000_000_000; // 1ms
    t.t_init            = 100_000_000; // 100us
    t.t_esc_timeout     = 10_000_000;
    t.t_hs_rx_timeout   = 1_000_000_000;
    t.t_ta_go           = 4*50_000;
    t.t_ta_get          = 5*50_000;
    t.t_ta_sure         = 50_000;
    return t;
endfunction

// 7) C-PHY 时序参数结构体与默认值函数 (C-PHY v2.1 Table 27/35)
typedef struct packed {
    longint unsigned ui_ps;
    longint unsigned t3_lpx;
    longint unsigned t3_prepare;
    longint unsigned t3_settle;
    longint unsigned t3_prebegin;
    longint unsigned t3_sync;
    longint unsigned t3_post;
    longint unsigned t3_term_en;
    longint unsigned t3_exit;
    longint unsigned t3_prepare_min;
    longint unsigned t3_prepare_max;
    longint unsigned t3_settle_min;
    longint unsigned t3_settle_max;
    longint unsigned t_reot;
} mipi_csi_cphy_timing_t;

function automatic mipi_csi_cphy_timing_t mipi_csi_cphy_timing_default(input longint unsigned ui_ps);
    mipi_csi_cphy_timing_t t;
    t.ui_ps            = ui_ps;
    t.t3_lpx           = 50_000;
    t.t3_prepare       = 38_000;
    t.t3_settle        = 100_000;
    t.t3_prebegin      = 7*ui_ps;
    t.t3_sync          = 7*ui_ps;
    t.t3_post          = 7*ui_ps;
    t.t3_term_en       = 38_000;
    t.t3_exit          = 100_000;
    t.t3_prepare_min   = 38_000;
    t.t3_prepare_max   = 95_000;
    t.t3_settle_min    = 95_000;
    t.t3_settle_max    = 300_000;
    t.t_reot           = 35_000;
    return t;
endfunction

// 8) 错误注入配置结构体与默认值函数
typedef struct packed {
    bit          ecc_en;
    bit [4:0]    ecc_bit_pos0;
    bit [4:0]    ecc_bit_pos1;
    bit          crc_en;
    int unsigned crc_byte_idx;
    int unsigned crc_bit_idx;
    bit          wc_en;
    int signed   wc_delta;
    bit          dt_en;
    logic [5:0]  dt_value;
    bit          vc_en;
    logic [5:0]  vc_value;
    bit          frame_order_en;
    logic [1:0]  frame_order_mode;
    bit          sot_timing_en;
    int unsigned sot_timing_scale;
    bit          sot_sync_en;
    logic [7:0]  sot_sync_mask;
    bit          eot_en;
    logic [1:0]  eot_mode;
    bit          esc_cmd_en;
    logic [7:0]  esc_cmd_xor;
    bit          settle_en;
    longint unsigned settle_offset_ps;
    bit          cphy_wire_en;
    int unsigned cphy_wire_ui;
    bit          cphy_notrans_en;
    int unsigned cphy_notrans_ui;
    bit          cphy_sync_en;
    logic [2:0]  cphy_sync_sym;
    bit          cphy_post_en;
    bit          cphy_illegal_en;
    logic [6:0]  cphy_illegal_flip;
    bit          lane_drop_en;
    int unsigned lane_drop_idx;
    bit          ppi_stall_en;
    int unsigned ppi_stall_cycles;
} mipi_csi_err_inject_cfg;

function automatic mipi_csi_err_inject_cfg mipi_csi_err_inject_cfg_default();
    mipi_csi_err_inject_cfg c;
    c = '0;
    return c;
endfunction

// 9) debug 配置结构体与默认值函数
typedef struct packed {
    bit           trace_en;
    int unsigned  trace_depth;
    bit           trace_to_file;
    bit           stats_en;
    bit           dump_on_error;
    int unsigned  dump_ctx_events;
    bit           trigger_on_error;
    logic [7:0]   trigger_error_code;
    int unsigned  trigger_packet_nth;
    int unsigned  trigger_frame_num;
    logic [1:0]   trigger_action;
    bit           stop_on_error;
} mipi_csi_debug_cfg;

function automatic mipi_csi_debug_cfg mipi_csi_debug_cfg_default();
    mipi_csi_debug_cfg c;
    c.trace_en          = 1'b0;
    c.trace_depth       = 256;
    c.trace_to_file     = 1'b0;
    c.stats_en          = 1'b0;
    c.dump_on_error     = 1'b0;
    c.dump_ctx_events   = 32;
    c.trigger_on_error  = 1'b0;
    c.trigger_error_code = 8'h00;
    c.trigger_packet_nth = 0;
    c.trigger_frame_num  = 0;
    c.trigger_action    = 2'd0; // 0=PRINT, 1=STOP, 2=DUMP, 3=TRACE
    c.stop_on_error     = 1'b0;
    return c;
endfunction

// 10) 便利常量
localparam int MIPI_CSI_MAX_PAYLOAD        = MIPI_CSI_MAX_WC;
localparam int MIPI_CSI_LONG_PKT_HDR_BYTES = 4;
localparam int MIPI_CSI_SHORT_PKT_BYTES    = 4;
localparam int MIPI_CSI_PF_BYTES           = 2;
localparam int MIPI_CSI_ECC_BITS           = 6;
localparam int MIPI_CSI_ECC_DATA_BITS      = 26;

// C-PHY Sync/Preamble/Post groups
// Sync: 3, 4, 4, 4, 4, 4, 3 (s0 in [2:0])
localparam logic [20:0] CPHY_SYNC_WORD = {3'd3, 3'd4, 3'd4, 3'd4, 3'd4, 3'd4, 3'd3};
// Preamble: 7 symbols of 3
localparam logic [20:0] CPHY_PREAMBLE_GROUP = {3'd3, 3'd3, 3'd3, 3'd3, 3'd3, 3'd3, 3'd3};
// Post: 7 symbols of 4
localparam logic [20:0] CPHY_POST_GROUP = {3'd4, 3'd4, 3'd4, 3'd4, 3'd4, 3'd4, 3'd4};
