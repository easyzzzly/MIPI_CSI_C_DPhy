# R1 控制器接入与调试

`env/r1` 是独立的 UVM 1.2 入口。**先选 DUT 的方向，再选 PPI 或引脚，最后选 D/C。** 纯 PPI 不需要 PHY RTL、串行引擎、`mipi_csi_phy_stub` 或另一端 Agent。`phy_fun` 中带环回桩的测试仍保留，不能当作控制器独立接入的证明。

## 1. 最小运行路径

从包含 `env/r1` 的工程根目录启动，使用 Linux Bash、VCS、Verdi（含 `fsdbreport`）和 Python 3.9+，不需额外 Python 包。

```bash
source ~/.bashrc
cd sim
make r1_reference
make r1_unit R1_JOBS=2
make r1 R1_PROFILE=P-D2-32-TX R1_RATE=1000 R1_CASE=stream
make r1 R1_PROFILE=P-C2-64-RX R1_CASE=crc
make r1 R1_PROFILE=L-D4-RX R1_CASE=noncontinuous
make r1 R1_PROFILE=L-C3-TX R1_CASE=pixel
```

| 配置 | 含义 |
|---|---|
| `P-D{1,2,4}-{08,16,32}-{TX,RX}` | 每条数据 Lane 8/16/32 位；D 时钟路不计入路数。例 `P-D1-08-RX`。 |
| `P-C{1,2,3}-{16,32,64}-{TX,RX}` | 每 Trio 16/32/64 位。同步槽和数据槽分开，第一同步只在 RX PPI 上显式出现。 |
| `L-D{1,2,4}-{TX,RX}` | 差分数据和独立 DDR 时钟线的数字模型，含 LP/HS 模式指示。 |
| `L-C{1,2,3}-{TX,RX}` | 每 Trio 三线三电平，接收按状态跳变恢复，无外送符号时钟。 |

`R1_RATE=500` 或 `1000`，D 的单位是 Mbit/s，C 是 Msymbol/s，均按每路。`R1_JOBS` 限制同时编译/运行的组数，默认 1，按本地许可设置。`make r1` 会自己编译，不能与旧 `make sim MODE=...` 混用。

```bash
make r1_matrix R1_JOBS=2                       # 48 个配置 × 2 个速率
make r1_matrix R1_CASE=acceptance R1_JOBS=2   # 下面的完整组合
```

| `R1_CASE` | 输入及强制检查 |
|---|---|
| `stream` | 固定 4 帧、20 包、6 条图像行、22 像素。含短包、RAW8/10/12、头尾元数据、交织 VC、LS/LE 有和无、恒零/非零帧号。TX PPI 每包路 0 首拍等待 5 拍；多路 RX PPI 路 1 延迟半个字周期。 |
| `crc` | 第一帧 RAW10 的末字节 `E4→E5`，保留原 CRC。必须恰好出现 `CRC_DATA` 和 `PIXEL_MISMATCH`，第一个包后的错误不能污染后续帧。TX PPI 另在目标包的路 0 尾拍施加等待。 |
| `pixel` | 相同改错，但按错误数据重算 CRC，必须只有 `PIXEL_MISMATCH`；C TX PPI 在同步所在拍等待。 |
| `tails` | 通用长包从 WC=0 扫到覆盖每路所有尾掩码，至少到 12。RX PPI 测空闲停字钟；无图像语义。 |
| `length` | 单独检查 0/1/2、255/256、4096/4097、65535 字节。无帧检查，长包减少逐事件日志。 |
| `stress` | 每种子 10 帧，随机 VC、行宽、行数、位深和像素；使用 `SEED=1/2/3`。 |
| `wide` | 1920 像素 RAW10 和 4096 像素 RAW12，第二帧超过原 4096 字节限制。 |
| `noncontinuous` | D 引脚逐包启停时钟。 |

`acceptance` 按规格选取配置：96 个 `stream`、各 48 个 `crc` / `pixel` / `tails`、6 个非连续时钟、8 个最大包、24 个压力及 8 个宽行，共 **286 个运行键**。这不是 286 项不同的需求，也不等同于 R1 全部条款已经签核。`make r1_unit` 另测协议、异常、独立端点及无 `R1_SELFTEST` 的双实例测试。

## 2. 直接接控制器

在 `sim` 下使用下列入口之一。`R1_N`、`R1_W`、`R1_CPHY` 在一次编译中固定，允许同一形状的多个实例用不同速率、方向、偏移及错误策略。**不要给真实 DUT 编译加 `R1_SELFTEST`**，它用于提供自测播放器。

```bash
# 可直接运行的纯 PPI D8 示例：两路独立链路、各自时钟、复位一端、另一端保持
vcs -full64 -sverilog -timescale=1ps/1ps -ntb_opts uvm-1.2 \
    +define+R1_N=1+R1_W=8 -f ../cfg/r1_ppi.f \
    ../env/r1/r1_integration_test.sv -top r1_integration_test
./simv
```

该示例的 TX 端是手写的已知字节发送者，RX 端由另一个实例送独立包，不是控制器 RTL。检查 `R1_CONTROLLER_PASS` 和零 UVM_ERROR/FATAL。实际接入复制 [双实例示例](../env/r1/r1_integration_test.sv) 的端口绑定，移除示例驱动者，换为 RTL；只保留你的 DUT 所需的一端。

| 目标 | 编译参数举例 | 接口 / adapter 类 |
|---|---|---|
| D32 双路 PPI | `+define+R1_N=2+R1_W=32 -f ../cfg/r1_ppi.f` | `r1_ppi_if` / `r1_ppi_pkg::r1_ppi_port` |
| C64 双路 PPI | `+define+R1_N=2+R1_W=64+R1_CPHY -f ../cfg/r1_ppi.f` | 同上 |
| D4 引脚 | `+define+R1_N=4 -f ../cfg/r1_dphy.f` | `r1_dphy_if` / `r1_dphy_pkg::r1_dphy_port` |
| C3 引脚 | `+define+R1_N=3 -f ../cfg/r1_cphy.f` | `r1_cphy_if` / `r1_cphy_pkg::r1_cphy_port` |

四个必需包是 `uvm_pkg`、`r1_types_pkg`、`r1_protocol_pkg`、`r1_agent_pkg`，另导入所选端口包。每个接口都接 `rst_n`，PPI 另接高有效 `Enable`。PPI 每路 `Data[W-1:0]`，槽数 `S` 为 D 的 `W/8` 或 C 的 `W/16`；每槽对应一个掩码位，低槽先。C 的 `TxSyncTypeHS` 和 `RxSyncTypeHS` 是 `[N-1:0][S-1:0][2:0]`。将 DUT 的独立类型端口逐槽映射；不同位序、时钟和位宽选择端口在顶层显式转换。

- **TX 控制器**：DUT 驱动 `TxRequestHS, TxWordValidHS, TxDataHS, TxDataTransferEnHS`；D 另接 `TxClkRequestHS`，C 另接 `TxSendSyncHS, TxSyncTypeHS, TxPreambleTypeHS`。未实现起始节流则 TransferEn 固定 1，普通前导固定 0。VIP 提供 `TxWordClkHS, TxReadyHS, Stopstate` 及 D 的 `TxClkReadyHS, ClkStopstate`。不调用 `send_*`。测试从 DUT 已握手的业务输入预测，按包调用 `agent.mon.frames.expect_packet(expected_packet, original_pixels)`；短包与元数据也要按链路顺序登记。不要从 DUT TX 输出回填期望。
- **RX 控制器**：VIP 提供每路 `RxWordClkHS, RxActiveHS, RxSyncHS, RxValidHS, RxDataHS`、错误和状态；D 接 `RxClkActiveHS`，C 接每槽 `RxSyncTypeHS, RxInvalidCodeHS`。没有 `RxReadyHS`。VIP 监视器观测的是**送给 DUT 的数据**，还需独立抓取 DUT 的图像总线、元数据和错误反应。
- **纯监听**：设 `is_active=UVM_PASSIVE`，不提供 `active_port`。如 TX Ready 由其他 PHY 提供，编译时加 `+define+R1_EXTERNAL_READY` 并显式接入该信号，不能与响应器同时使用。D 引脚编码为 `{hs,p,n}`，C 引脚为 `{A,B,C}`，每线低/中/高分别为 `0/1/2`。不能从发送者私有对象取时钟或位有效。

每个 `r1_agent` 的 config DB 中提供 `r1_config` 类型的 `cfg` 和 `r1_port` 类型的 `tap`，主动模式再给 `active_port`；两个 adapter 是不同对象，各自 `.vif` 指向同一外部边界。引脚 `cfg.w=0`，PPI 使用每路真实宽度。时钟默认独立产生，不要与其他时钟源共驱。

```systemverilog
// 在已导入上述包的 UVM test 中。这里假定 P-C2-64-RX，bus 是已连接的 VIF。
r1_config c = new();
r1_ppi_port src = new(), tap = new();
c.link_id = "cam0";
c.access_mode = R1_PPI;
c.phy = R1_C;
c.dut_dir = R1_DUT_RX;
c.n = 2;
c.w = 64;
c.ui_ps = 1000;
src.vif = bus;
tap.vif = bus;
uvm_config_db#(r1_config)::set(this,"cam0","cfg",c);
uvm_config_db#(r1_port)::set(this,"cam0","active_port",src);
uvm_config_db#(r1_port)::set(this,"cam0","tap",tap);
cam0 = r1_agent::type_id::create("cam0",this);
```

```systemverilog
// run_phase，由上层持有 objection，并在送完后等业务 Monitor 及最后一帧结账。
r1_frame_plan f = new();
f.vc = 5;
f.frame_no = 1;
f.dt = 'h2b;
f.rows.push_back('{0,'h155,'h2aa,'h3ff});
cam0.start_source(); // 复位已释放，Enable 有效
cam0.send_frame(f);
cam0.stop_source();
```

`line_sync` 控制 LS/LE，`leading_metadata` / `trailing_metadata` 是按行存放的字节队列。非整组像素默认拒绝；允许补像素时设 `pad`、`pad_value`，并在观察器 `frames.valid_width[vc][dt]` 登记有效宽。`send_short(vc,dt,value)`、`send_long(vc,dt,bytes)`、`send_packet(p)` 可组合交织场景。`send_burst(b)` 是原始单向故障入口，不绕过只读监听。每个主动端一次只提交一条发送操作。

## 3. 调试与故障

| 观察点 | 内容 |
|---|---|
| `agent.intent_ap` | 正常发送前复制的逻辑包；原始 `send_burst` 无语义意图，需由用例登记。 |
| `agent.diag.ppi_event_ap` / `lane_event_ap` | 本地沿、等待、掩码、时间、线态或符号。 |
| `agent.mon.raw_ap` / `packet_ap` | 实采分路 token 及解析后的包；C 的 S0 是边界事件，S1 在每路 token 3。 |
| `agent.mon.frames.pixel_ap` / `frame_ap` | 每行或每帧快照。`rejected` 不是可忽略的字段。纯包专项可在 run 前关闭 `agent.mon.frame_checks`。 |
| `agent.diag.fault_ap` / `error_ap` | 故障作用通知与独立检测。二者均有时间、纪元、链路和路号，不能互相替代。 |

`arm_fault(code, packet_index, lane, index)` 给主动源指定从 0 起的**提交序号**、路和目标；错过目标、重复或未命中都报错。例：`cam0.arm_fault("ppi_soft",1,0)` 在 FS 后的一行产生软错；`d_bit` 的 index 是该路串行数据位，`c_hold` 是 S0 后符号序号，`ppi_invalid` 是不含自动首同步的 C token 序号。更多示例见 `env/r1/r1_*_test.sv`。不能通过写 DUT 输出测试被动端，应改用独立坏向量。预期报错不等于忽略错误，要核对错误 ID、位置、次数和后续恢复。

计划复位或禁用前设置 `agent.abort_expected=1`。监听器捕获中止后自动切换纪元，取消旧帧和未完成计划。应用侧 FIFO 也必须按 epoch 清算。PPI 时钟服务自动重新初始化，等待 Stop；引脚源重新 `start_source()`。最外层必须为无请求、业务响应和结束等待设置独立超时；VIP 无法凭空推断 DUT 是否承诺要发一帧。

### 如何从错误返回波形

`make r1*` 打印 `Evidence: ...`。集成回归中 `run.json`、`plan.json`、`summary.json` 位于该目录；逐例证据在 `<profile>/<rate>/<case>/<seed>/`。以下命令在 `sim/` 下使用实际目录替换 `RUN`：

```bash
RUN=r1/run-替换成实际目录
python3 -B ../tools/r1.py --audit "$RUN"
CASE="$RUN/P-C2-64-RX/1000/crc/1"
grep -E 'CRC_DATA|PIXEL_MISMATCH|R1_TOTAL|R1_ASSERT' "$CASE/sim.log"
grep '^T 1 0 ' "$CASE/observed.txt"
BUILD=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["build"])' "$CASE/manifest.json")
verdi -ssf "$CASE/boundary.fsdb" -dbdir "$RUN/build/$BUILD/simv.daidir"
```

`observed.txt` 的 `T` 行依次为包序、路、token 序、采样 ps、拍、槽、同步标志、数据（十六进制）、类型；`P` 行含原头、纠正头、综合征和 CRC；`H` 行保存 C 全部头副本。`events.txt` 是原始边界事件，首错保留每路最多前 256 条和后 32 条。`+R1_TRACE` 开全程记录，`+R1_TRIGGER=<事件码>` 和 `+R1_TRIGGER_LANE=<路>` 可提前触发。完整命令和输入摘要在 `manifest.json`；重跑相同 `make r1` 选项会新建目录，不覆盖原证据。

固定 RAW10 `000 155 2AA 3FF` 对应 `00 55 AA FF E4`。C64 双路 RX 的 `8EE4` 在路 0、拍 2、槽 1，TX 为同路同拍槽 0。若只翻 `E4` 最低位，实收 `A98E`、重算 `B807`；若同时重算尾，只有像素层能发现 `000→001`。用日志里的 `sample_ps` 跳转到第一个不同的数据拍，而不是只看最终报错时间。

## 4. 结论边界

当前目标是选定数字数据面。`VIP_SELF` 检查端点、实际握手、逐路数据、头保护、包、帧、像素及独立向量。它不是某一款 DUT 的合规证书。真实接入另需冻结业务总线、复位、数据宽度与端序、EoT 处理、路间偏移、吞吐、丢弃/纠错、寄存器及 IRQ 语义。缺真实观察点的业务项不得算作通过；不支持的 ULPS、ALP、加扰、LRTE、校准或模拟特性不得由低速自测外推。
