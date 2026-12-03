VCS_ARCH_OPTS := -full64
VCS_UVM_OPTS := -ntb_opts uvm-1.2
VCS_FSDB_OPTS := -debug_access+all -kdb -P $(VCS_HOME)/linux64/lib/vcsd.tab -P $(VERDI_HOME)/share/PLI/VCS/LINUX64/verdi.tab $(VERDI_HOME)/share/PLI/VCS/LINUX64/pli.a
