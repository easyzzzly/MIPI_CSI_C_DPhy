// ----------------------------------------------------------------------------
// mipi_csi_phy_stub.sv
// 用途：M4 PPI 理想 PHY 回环桩（module，非 UVM）。生成同源自由字时钟
//       （TxWordClkHS / RxWordClkHS，周期 = WORD_PS，占空比 50%），完成
//       TxRequestHS / TxReadyHS / Stopstate 握手，并把 TxDataHS / TxWordValidHS
//       打拍直通到 RxDataHS / RxValidHS（理想 PHY：无延时误差、无错）。
// 依据：D-PHY v2.5 Table 50 / C-PHY v2.1 Table 68（PPI HS 子集）；
//       docs/05 §3.2/§3.3/§5.1（握手）。方向：VIP=PROTOCOL，本模块=PHY。
// 说明：16-bit 字导向数据通路（D-PHY 用低 8 位，C-PHY 全 16 位）；
//       TxDataTransferEnHS 内部按 1 处理（不需要起始节流）；
//       Enable 门控：Enable==0 时输出回默认 inactive、忽略输入；
//       PREPARE_CLKS==0 时接受 request 后立即进 ACTIVE（不计数）。
//       LP/Escape/ULPS/校准/错误类信号与 PPI 时序检查留 M5。
// M5P1 补评审：stall 值可由 harness 运行时注入（StallClksIn 端口，非 0 优先于参数）；
//       stall_observed 输出在实际发生过反压（STALL>0 且进入 stall 分支）时置 1（粘滞）。
// ----------------------------------------------------------------------------
`timescale 1ns/1ps

module mipi_csi_phy_stub #(
    parameter int NUM_LANES        = 4,      // D-PHY lane / C-PHY trio 通用
    parameter int unsigned WORD_PS = 8000,   // 字时钟周期（ps），默认 8ns
    parameter int unsigned PREPARE_CLKS = 4, // TxRequestHS -> TxReadyHS 延迟（字时钟拍数；0=立即）
    parameter int unsigned STALL_CLKS = 0    // M5：ACTIVE 前 N 拍 TxReadyHS 拉低（反压；0=不 stall）
)(
    // ---- PHY 输入侧（接 tx_vif：VIP=PROTOCOL 驱动）----
    input  logic [NUM_LANES-1:0]       TxRequestHS,
    input  logic [NUM_LANES-1:0]       TxWordValidHS,
    input  logic [NUM_LANES-1:0][15:0] TxDataHS,
    input  logic [NUM_LANES-1:0]       TxDataTransferEnHS,   // 内部按 1 处理（不节流）
    input  logic                       Enable,
    input  logic [31:0]                StallClksIn,          // 运行时注入的 stall 拍数（非 0 优先于参数）,
    output logic                       stall_observed,       // 实际发生过反压则置 1（粘滞）
    // ---- PHY 输出侧（接 tx_vif：PROTOCOL 采样）----
    output logic [NUM_LANES-1:0]       Stopstate,
    output logic                       TxWordClkHS,
    output logic [NUM_LANES-1:0]       TxReadyHS,
    // ---- RX 侧输出（接 rx_vif：PROTOCOL 采样）----
    output logic [NUM_LANES-1:0]       RxWordClkHS,
    output logic [NUM_LANES-1:0]       RxActiveHS,
    output logic [NUM_LANES-1:0]       RxValidHS,
    output logic [NUM_LANES-1:0][15:0] RxDataHS,
    output logic [NUM_LANES-1:0]       RxSyncHS
);
    // 自由字时钟：TxWordClkHS 与 RxWordClkHS 同源（周期严格 = WORD_PS，奇数亦两半拼）
    logic word_clk;
    initial begin
        word_clk = 1'b0;
        forever begin
            #((WORD_PS/2) * 1ps);
            word_clk = 1'b1;
            #((WORD_PS - WORD_PS/2) * 1ps);
            word_clk = 1'b0;
        end
    end
    assign TxWordClkHS = word_clk;
    assign RxWordClkHS = {NUM_LANES{word_clk}};

    // M5P1：生效 stall 拍数 = StallClksIn（harness 运行时注入，非 0）优先，否则取参数
    wire [31:0] stall_eff = (StallClksIn != '0) ? StallClksIn : 32'(STALL_CLKS);

    // stall 观测（粘滞）：任一 lane 在 ACTIVE 期间实际处于 stall（stall>0）即置 1，
    // 供 uvm 侧（tc_ppi_stall 经 harness 镜像）断言反压真实发生、防假绿
    wire [NUM_LANES-1:0] stalling;   // 每 lane "正在 stall"汇聚（generate 内驱动）
    initial stall_observed = 1'b0;

    // 每 lane 理想握手 + 字直通（均在字时钟上升沿动作，输出用 NBA 打拍）
    typedef enum logic [1:0] {
        S_IDLE,     // Stopstate=1，等待 TxRequestHS 0->1
        S_PREPARE,  // RxActiveHS/RxSyncHS 已拉，计 prepare 拍
        S_ACTIVE,   // TxReadyHS=1，逐拍直通 TxDataHS/TxWordValidHS
        S_CLOSE     // TxRequestHS 1->0 后再传最后一拍，收尾回 Stopstate
    } stub_state_e;

    for (genvar l = 0; l < NUM_LANES; l++) begin : g_lane
        stub_state_e state;
        int unsigned  prep_cnt;
        int unsigned  stall_cnt;   // M5：剩余 stall 拍数
        bit           ready_done;  // 本 burst 的 TxReadyHS 是否已拉高

        // 每 lane stall 观测汇聚位
        assign stalling[l] = (state == S_ACTIVE) && (stall_cnt > 0);

        initial begin
            state        = S_IDLE;
            prep_cnt     = 0;
            stall_cnt    = 0;
            ready_done   = 1'b0;
            Stopstate[l]  = 1'b1;   // Stopstate 默认 1（理想空闲）
            TxReadyHS[l]  = 1'b0;
            RxActiveHS[l] = 1'b0;
            RxValidHS[l]  = 1'b0;
            RxSyncHS[l]   = 1'b0;
            RxDataHS[l]   = '0;
        end

        always @(posedge word_clk) begin
            if (!Enable) begin
                // Enable 门控：协议未使能 -> 输出回默认 inactive，忽略输入
                state         <= S_IDLE;
                Stopstate[l]  <= 1'b1;
                TxReadyHS[l]  <= 1'b0;
                RxActiveHS[l] <= 1'b0;
                RxValidHS[l]  <= 1'b0;
                RxSyncHS[l]   <= 1'b0;
                ready_done    <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        RxSyncHS[l] <= 1'b0;
                        if (TxRequestHS[l]) begin
                            // TxRequestHS 0->1：拉 RxActiveHS + RxSyncHS（1 拍）
                            Stopstate[l]  <= 1'b0;
                            RxActiveHS[l] <= 1'b1;
                            RxSyncHS[l]   <= 1'b1;
                            if (PREPARE_CLKS == 0) begin
                                // 特判：PREPARE_CLKS==0 -> 接受 request 后立即 ACTIVE
                                stall_cnt  <= stall_eff;
                                ready_done <= 1'b0;
                                state      <= S_ACTIVE;
                            end else begin
                                prep_cnt <= 0;
                                state    <= S_PREPARE;
                            end
                        end
                    end
                    S_PREPARE: begin
                        RxSyncHS[l] <= 1'b0;   // RxSyncHS 只 1 拍
                        if (prep_cnt == PREPARE_CLKS-1) begin
                            stall_cnt  <= stall_eff;
                            ready_done <= 1'b0;
                            state      <= S_ACTIVE;
                        end else begin
                            prep_cnt <= prep_cnt + 1;
                        end
                    end
                    S_ACTIVE: begin
                        if (stall_cnt > 0) begin
                            // M5 stall：TxReadyHS 保持 0（协议侧保持数据），不采样
                            stall_cnt <= stall_cnt - 1;
                        end else if (!ready_done) begin
                            // stall 结束（或无 stall）后拉高 TxReadyHS；本拍不采样，
                            // 协议侧在下一沿视作采样沿（与捕获沿对齐）
                            TxReadyHS[l] <= 1'b1;
                            ready_done   <= 1'b1;
                        end else if (TxRequestHS[l]) begin
                            // 每字时钟沿：TxDataHS->RxDataHS、TxWordValidHS->RxValidHS（打拍直通）
                            RxDataHS[l]  <= TxDataHS[l];
                            RxValidHS[l] <= TxWordValidHS[l];
                        end else begin
                            // TxRequestHS 1->0：再传最后一拍后收尾
                            RxDataHS[l]  <= TxDataHS[l];
                            RxValidHS[l] <= TxWordValidHS[l];
                            state        <= S_CLOSE;
                        end
                    end
                    S_CLOSE: begin
                        RxValidHS[l]  <= 1'b0;
                        RxActiveHS[l] <= 1'b0;
                        TxReadyHS[l]  <= 1'b0;
                        Stopstate[l]  <= 1'b1;
                        ready_done    <= 1'b0;
                        state         <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

    // stall 观测（单一驱动）：任一 lane 实际处于 stall 即粘滞置 1
    always @(posedge word_clk) begin
        if (!stall_observed && Enable && (|stalling)) begin
            stall_observed <= 1'b1;
        end
    end

    // TxDataTransferEnHS：内部按 1 处理（不需要起始节流），仅留端口占位
endmodule
