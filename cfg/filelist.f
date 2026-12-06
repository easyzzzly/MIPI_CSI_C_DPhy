+incdir+../env/common
../env/common/mipi_csi_common_pkg.sv
-f ../env/agents/tx/mipi_csi_tx_agent.f
-f ../env/agents/rx/mipi_csi_rx_agent.f
+incdir+../env/rm
+incdir+../env/checker
+incdir+../env
../env/mipi_csi_env_pkg.sv
+incdir+../env/seq
../env/seq/mipi_csi_seq_pkg.sv
+incdir+../tc
../tc/tc_pkg.sv
../env/sva/mipi_csi_assertions.sv
../th/mipi_csi_harness.sv
../th/mipi_csi_phy_stub.sv
