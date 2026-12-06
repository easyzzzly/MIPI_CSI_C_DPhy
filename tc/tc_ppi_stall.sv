// ----------------------------------------------------------------------------
// tc_ppi_stall.sv
// 用途：M5P1 PPI 反压（stall）正向用例。构造里经 config_db 写入非零 stall（5），
//       harness 转发给 stub（StallClksIn）；ACTIVE 前 5 拍 TxReadyHS 拉低，
//       协议侧 ppi_tx 按 ready 保持数据 -> payload 全匹配（反压不丢数据）。
//       check_phase 断言 stall_observed==1（stall 确实发生，防假绿）。
//       回归无需传 Makefile 变量：config_db 让 make regress 真实覆盖 stall。
// ----------------------------------------------------------------------------
class tc_ppi_stall extends tc_base;
    `uvm_component_utils(tc_ppi_stall)

    int unsigned num_long = 8;
    int unsigned num_short = 4;
    int unsigned stall_clks = 5;      // 反压拍数（写 config_db，经 harness 注入 stub）

    function new(string name, uvm_component parent);
        super.new(name, parent);
        en_phy = 1'b0;                       // PPI 通路，不经线级引擎
        access_mode = MIPI_CSI_PPI;
        phy_type = MIPI_CSI_DPHY;
        // 构造即写 config（早于 harness 首个 clk 沿的读取），回归自动带反压
        uvm_config_db#(int unsigned)::set(null, "uvm_test_top", "ppi_stall_clks", stall_clks);
    endfunction

    task run_phase(uvm_phase phase);
        mipi_csi_pkt_seq seq;
        phase.raise_objection(this);
        seq = mipi_csi_pkt_seq::type_id::create("seq");
        seq.num_long = num_long;
        seq.num_short = num_short;
        seq.start(env.tx_agent.sqr);
        wait_checker_done(num_long + num_short);
        `uvm_info("TC_PPI_STALL",
            "PPI stall loopback done: checker matched all 12 packets (no data loss under backpressure)",
            UVM_NONE)
        #100ns;
        phase.drop_objection(this);
    endtask

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        // 防假绿：stub 必须真的发生过反压（stall_observed 粘滞位，经 harness 镜像）
        if (!mipi_csi_ppi_stall_observed) begin
            `uvm_error("TC_PPI_STALL",
                "stall_observed=0: backpressure was never applied (stall config not reaching stub?)")
        end else begin
            `uvm_info("TC_PPI_STALL",
                "stall_observed=1: real backpressure applied and no data lost", UVM_NONE)
        end
    endfunction
endclass
