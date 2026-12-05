package mipi_csi_common_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    typedef enum bit {
        MIPI_CSI_DPHY,
        MIPI_CSI_CPHY
    } mipi_csi_phy_e;

    typedef enum bit {
        MIPI_CSI_LANE,
        MIPI_CSI_PPI
    } mipi_csi_access_e;

    // 协议常量 / 枚举 / 时序参数 / 错误码 / 注入与 debug 配置（Zhipu glm-5.3 生成，DeepSeek 审校）
    `include "mipi_csi_defs.svh"
    // 纯算法函数：CRC16 / 包头 ECC / C-PHY 16<->7 映射 / Lane 辅助（与 Python 黄金模型一致）
    `include "mipi_csi_algo.svh"

    `include "mipi_csi_item.sv"
    `include "mipi_csi_packetizer.sv"
    `include "mipi_csi_parser.sv"
    `include "mipi_csi_lane_map.sv"
    `include "mipi_csi_stats.sv"
    // M5 Phase1：包级错误注入（CRC/ECC/WC）
    `include "mipi_csi_inject.sv"
endpackage
