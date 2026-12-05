# 代码贡献记录（CODE_ATTRIBUTION）

> 按里程碑记录各模块的主要贡献者与角色。模型路由：GLM-5.3 = zai-coding-cn/glm-5.3；DeepSeek = deepseek-account 路由；Kimi K3.1 Pro / MiniMax-M3 为评审子智能体路由。

| 里程碑 / 工作 | 贡献者 | 说明 |
| --- | --- | --- |
| 架构 / 契约 / 集成 / 终审 | Lead（DeepSeek 账号路由） | 冻结契约、集成合并、最终回归与验收 |
| M2 初版编码 | Lead（DeepSeek） | packetizer / parser / lane_map / dphy_tx / dphy_rx / driver / monitor / tests + sync 字修复 |
| M2 评审修复 round1 / round2 | GLM-5.3（coder-glm） | debug per-lane 数组、RX LP/状态机、stats 汇总、时钟半周期、dt_is_short、帧/包合法性、RM ECC/CRC 独立重算、merge 越界保护、四态采样+isunknown、2/4 lane 尾字节不齐 |
| M3 初版编码 + 评审修复 round1 / round2 | GLM-5.3（coder-glm） | cphy_tx/rx 引擎、接口/harness 扩展、word 序列与 3 个 loopback 用例；Flip 1xx 线上语义的 sync/post 匹配修复；EoT 完整性校验 + per-trio 错误码、6 深滑窗 sync 判据、preamble 14UI / settle 6UI、part-select 事件 + 防挂起、64 region/28 flip pattern 覆盖、33/32 尾字不齐 |
| M3 契约 / 决策 / 终审 | Lead（DeepSeek） | m3 契约冻结、两轮评审汇总去重定稿、集成提交（2d65640）与最终回归验收 |
| M3 评审（位级正确性） | Kimi K3.1 Pro | C-PHY 线级位级正确性评审 |
| M3 评审（测试完备性 / 规范符合性） | MiniMax-M3 | M3 测试完备性与规范符合性评审 |
| M4 初版编码 + 评审修复 round1 / round2 | GLM-5.3（coder-glm） | ppi_tx/rx 引擎、phy_stub、接口 PPI 子集、driver/monitor 接线、5 个 PPI 用例；16-bit 数据通路、首字预载 + 按 ready 推进、RxSyncHS 检查、PREPARE_CLKS=0 特判、PPI 初始值、Enable 门控、电平布防、不支持组合 fatal、2/4-lane 覆盖 |
| M4 契约 / 决策 / 终审 | Lead（DeepSeek） | m4 契约冻结、两轮评审汇总去重定稿、集成提交（e87b892）与最终回归验收 |
| M4 评审（位级 / 时序正确性） | Kimi K3.1 Pro | PPI 握手与数据通路位级/时序正确性评审 |
| M4 评审（测试完备性 / 规范符合性） | MiniMax-M3 | M4 测试完备性与规范符合性评审 |
| M5 Phase 1 初版编码 + 修复 | GLM-5.3（coder-glm） | 注入 helper + 配置接线 + C-PHY 四种线级注入 + RX 看门狗 + stub stall + 8 个负向用例与 negative2 签名机制 + tc_ppi_stall；过程修复：负向基类重复定义、tc_err_wc 签名条件（trail 零字节致 crc 巧合通过）、tc_err_cphy 基类缺 trio_count |
| M5 Phase 1 VCX 位映射 bug 修复 | Lead（DeepSeek）复核 / GLM-5.3 落地 | Lead 复核发现 pos 24/25 按 pos%8 误翻 ECC 字段（status=2 校验位错而非 VCX 数据位错）；特判 bytes[3][6+(pos-24)] 落地并复验 |
| M5 Phase 1 契约 / 决策 / 终审 | Lead（DeepSeek） | m5_phase1 契约冻结、评审汇总、集成提交（d3b8425）与最终回归验收 |
| 评审（位级正确性） | Kimi K3.1 Pro | M2 位级正确性评审 |
| 评审（分层 / debug 信号 / 可读性） | GLM-5.3 | M2 结构与可读性评审 |
| 评审（测试完备性 / 规范符合性） | MiniMax-M3 | M2 测试完备性与规范符合性评审 |
| M1 遗留 | 按 PLAN_HANDOFF §2 | defs/algo 由智谱 GLM-5.3 生成（DeepSeek 修 2 个 bug）；tc_spec_vectors 由 MiniMax-M3/GLM 生成（DeepSeek 修 4 个 bug）；Kimi 评审抓到 1 个真 bug |
