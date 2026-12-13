SHELL := /bin/bash

VCS ?= vcs
VERDI ?= verdi
MODE ?= base_fun
TC ?= tc_arch_smoke
SEED ?= 1
VERBOSITY ?= UVM_MEDIUM
PPI_STALL_CLKS ?= 0

ROOT_DIR := $(abspath $(CURDIR)/..)
include $(ROOT_DIR)/cfg/vcs.mk

MODE_DIR := $(CURDIR)/$(MODE)
EXEC_DIR := $(MODE_DIR)/exec
LOG_DIR := $(MODE_DIR)/log
WAVE_DIR := $(MODE_DIR)/wave
SIM_LOG := $(LOG_DIR)/$(TC)_$(SEED).log
WAVE_FILE := $(WAVE_DIR)/$(TC)_$(SEED).fsdb
REGRESS_LIST := $(ROOT_DIR)/cfg/modes/$(MODE)/regress.list
NEGATIVE_TC ?= tc_checker_negative
NEGATIVE_LOG := $(LOG_DIR)/$(NEGATIVE_TC)_$(SEED).log

VCS_FLAGS := -f $(ROOT_DIR)/cfg/compile.opts
VCS_FLAGS += -f $(ROOT_DIR)/cfg/modes/$(MODE)/compile.opts
VCS_FLAGS += -f $(ROOT_DIR)/cfg/modes/$(MODE)/macros.f
VCS_FLAGS += -f $(ROOT_DIR)/cfg/filelist.f

.PHONY: all compile sim regress regress_all negative negative2 wave clean help

all: compile sim

compile:
	@mkdir -p $(EXEC_DIR) $(LOG_DIR) $(WAVE_DIR)
	$(VCS) $(VCS_ARCH_OPTS) $(VCS_UVM_OPTS) $(VCS_FSDB_OPTS) $(VCS_FLAGS) -o $(EXEC_DIR)/simv -Mdir=$(EXEC_DIR)/csrc \
		-l $(LOG_DIR)/compile.log

sim:
	@test -x $(EXEC_DIR)/simv || { echo "Missing $(EXEC_DIR)/simv; run make compile MODE=$(MODE)"; exit 1; }
	@mkdir -p $(LOG_DIR) $(WAVE_DIR)
	@cd $(EXEC_DIR) && ./simv +UVM_TESTNAME=$(TC) +UVM_VERBOSITY=$(VERBOSITY) \
		+ntb_random_seed=$(SEED) +FSDB_FILE=$(WAVE_FILE) +PPI_STALL_CLKS=$(PPI_STALL_CLKS) -l $(SIM_LOG); \
		rc=$$?; \
		if [[ $$rc -ne 0 ]]; then exit $$rc; fi; \
		if ! grep -q "TEST PASSED" $(SIM_LOG); then echo "No PASS marker: $(SIM_LOG)"; exit 1; fi; \
		if grep -Eq "UVM_(ERROR|FATAL)[[:space:]]*:[[:space:]]*[1-9]" $(SIM_LOG); then \
			echo "UVM errors reported: $(SIM_LOG)"; exit 1; fi
	@echo "PASS: $(TC) seed=$(SEED)"

regress:
	@test -r $(REGRESS_LIST) || { echo "Missing regression list: $(REGRESS_LIST)"; exit 1; }
	@pass=0; fail=0; total=0; \
	while read -r tc seed; do \
		case "$$tc" in ""|\#*) continue;; esac; \
		total=$$((total + 1)); \
		if $(MAKE) --no-print-directory sim MODE=$(MODE) TC=$$tc SEED=$$seed VERBOSITY=UVM_LOW; then \
			pass=$$((pass + 1)); \
		else \
			fail=$$((fail + 1)); \
		fi; \
	done < $(REGRESS_LIST); \
	if [[ $$total -eq 0 ]]; then echo "REGRESSION: no tests found"; exit 1; fi; \
	echo "REGRESSION: $$pass/$$total passed, $$fail failed"; \
	if [[ $$fail -ne 0 ]]; then exit 1; fi

negative:
	@rc=0; $(MAKE) --no-print-directory sim MODE=$(MODE) TC=$(NEGATIVE_TC) SEED=$(SEED) VERBOSITY=UVM_LOW || rc=$$?; \
	if [[ $$rc -eq 0 ]]; then echo "Negative test unexpectedly passed: $(NEGATIVE_TC)"; exit 1; fi; \
	if ! grep -q "TEST FAILED" $(NEGATIVE_LOG) || grep -q "TEST PASSED" $(NEGATIVE_LOG); then \
		echo "Incorrect negative result marker: $(NEGATIVE_LOG)"; exit 1; fi; \
	if ! grep -Eq "^UVM_ERROR[[:space:]]*:[[:space:]]*1[[:space:]]*$$" $(NEGATIVE_LOG); then \
		echo "Negative test must have exactly one UVM_ERROR: $(NEGATIVE_LOG)"; exit 1; fi; \
	if ! grep -Eq "^UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$$" $(NEGATIVE_LOG); then \
		echo "Negative test has an unexpected UVM_FATAL: $(NEGATIVE_LOG)"; exit 1; fi; \
	if [[ "$(NEGATIVE_TC)" == "tc_checker_negative" ]]; then \
		if [[ "$$(grep -c "MIPI_CSI_CHECKER.*Mismatch expected=.*id=102" $(NEGATIVE_LOG))" -ne 1 ]]; then \
			echo "Missing exact checker mismatch signature: $(NEGATIVE_LOG)"; exit 1; fi; \
	elif [[ "$(NEGATIVE_TC)" == "tc_extra_actual_negative" ]]; then \
		if [[ "$$(grep -c "TC_BASE.*Unconsumed actual transactions=1" $(NEGATIVE_LOG))" -ne 1 ]]; then \
			echo "Missing extra actual transaction signature: $(NEGATIVE_LOG)"; exit 1; fi; \
	fi
	@echo "EXPECTED FAIL: $(NEGATIVE_TC) seed=$(SEED) has the correct error signature"

# M5 Phase1：注入类负向用例（TEST FAILED + 精确 UVM_ERROR 计数 + INJECT HIT 签名）
negative2:
	@rc=0; $(MAKE) --no-print-directory sim MODE=$(MODE) TC=$(NEGATIVE_TC) SEED=$(SEED) VERBOSITY=UVM_LOW || rc=$$?; \
	if [[ $$rc -eq 0 ]]; then echo "Negative test unexpectedly passed: $(NEGATIVE_TC)"; exit 1; fi; \
	case "$(NEGATIVE_TC)" in \
		tc_err_crc) sig="INJECT HIT MIPI_CSI_ERR_CRC_DATA"; exp=2;; \
		tc_err_ecc_1bit) sig="INJECT HIT MIPI_CSI_ERR_ECC_CORRECTED"; exp=2;; \
		tc_err_ecc_2bit) sig="INJECT HIT MIPI_CSI_ERR_ECC_UNCORRECTABLE"; exp=2;; \
		tc_err_wc) sig="INJECT HIT MIPI_CSI_ERR_WC_RANGE"; exp=2;; \
		tc_err_cphy_notrans) sig="INJECT HIT MIPI_CSI_ERR_CPHY_NO_TRANSITION"; exp=1;; \
		tc_err_cphy_illegal) sig="INJECT HIT MIPI_CSI_ERR_CPHY_ILLEGAL_SYMBOL"; exp=1;; \
		tc_err_cphy_sync) sig="INJECT HIT MIPI_CSI_ERR_CPHY_SYNC"; exp=1;; \
		tc_err_cphy_post) sig="INJECT HIT MIPI_CSI_ERR_CPHY_POST"; exp=1;; \
		*) echo "Unknown negative2 test: $(NEGATIVE_TC)"; exit 1;; \
	esac; \
	if ! grep -q "TEST FAILED" $(NEGATIVE_LOG) || grep -q "TEST PASSED" $(NEGATIVE_LOG); then \
		echo "Incorrect negative result marker: $(NEGATIVE_LOG)"; exit 1; fi; \
	if ! grep -Eq "^UVM_ERROR[[:space:]]*:[[:space:]]*$$exp[[:space:]]*$$" $(NEGATIVE_LOG); then \
		echo "Negative test must have exactly $$exp UVM_ERROR: $(NEGATIVE_LOG)"; exit 1; fi; \
	if ! grep -Eq "^UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$$" $(NEGATIVE_LOG); then \
		echo "Negative test has an unexpected UVM_FATAL: $(NEGATIVE_LOG)"; exit 1; fi; \
	if ! grep -q "$$sig" $(NEGATIVE_LOG); then \
		echo "Missing signature [$$sig]: $(NEGATIVE_LOG)"; exit 1; fi
	@echo "EXPECTED FAIL: $(NEGATIVE_TC) seed=$(SEED) has the correct error signature"

# M5P2a：全量回归（phy_fun + base_fun + 8 个负向签名），任一失败退出非零
regress_all:
	@rc=0; \
	echo "===== regress_all: regress MODE=phy_fun ====="; \
	$(MAKE) --no-print-directory regress MODE=phy_fun || rc=$?; \
	echo "===== regress_all: regress MODE=base_fun ====="; \
	$(MAKE) --no-print-directory regress MODE=base_fun || rc=$?; \
	for tc in tc_err_crc tc_err_ecc_1bit tc_err_ecc_2bit tc_err_wc tc_err_cphy_notrans tc_err_cphy_illegal tc_err_cphy_sync tc_err_cphy_post; do \
		echo "===== regress_all: negative2 $tc ====="; \
		$(MAKE) --no-print-directory negative2 MODE=phy_fun NEGATIVE_TC=$tc SEED=1 || rc=$?; \
	done; \
	if [[ $rc -ne 0 ]]; then echo "REGRESS_ALL: FAILED"; exit 1; fi; \
	echo "REGRESS_ALL: ALL PASSED (phy_fun regress + base_fun regress + 8 negatives)"

wave:
	@test -f $(WAVE_FILE) || { echo "Missing waveform $(WAVE_FILE)"; exit 1; }
	@cd $(EXEC_DIR) && $(VERDI) -ssf $(WAVE_FILE) -dbdir $(EXEC_DIR)/simv.daidir &

clean:
	@case "$(MODE)" in ""|"."|".."|*/*) echo "Invalid MODE=$(MODE)"; exit 1;; esac
	rm -rf -- $(MODE_DIR)

.PHONY: r1 r1_matrix r1_reference r1_unit
R1_PROFILE ?= P-C2-64-RX
R1_CASE ?= stream
R1_RATE ?= 1000
R1_JOBS ?= 1

r1:
	python3 -B ../tools/r1.py --profile $(R1_PROFILE) --case $(R1_CASE) --rate $(R1_RATE) --seed $(SEED)

r1_matrix:
	python3 -B ../tools/r1.py --matrix --jobs $(R1_JOBS) --case $(R1_CASE)

r1_reference:
	cd ../tools/golden && python3 -B -m unittest -v test_r1 && python3 -B -m mipi_ref.csi2 && python3 -B -m mipi_ref.cphy

r1_unit:
	python3 -B ../tools/r1_unit.py --jobs $(R1_JOBS)

help:
	@echo "make r1 R1_PROFILE=P-C2-64-RX R1_CASE=stream R1_RATE=1000 SEED=1"
	@echo "make r1_reference; make r1_matrix R1_JOBS=2"
	@echo "make r1_unit R1_JOBS=2; make r1_matrix R1_CASE=acceptance R1_JOBS=2"
	@echo "make compile MODE=base_fun"
	@echo "make sim MODE=base_fun TC=tc_arch_smoke SEED=1"
	@echo "make regress MODE=base_fun"
	@echo "make negative MODE=base_fun NEGATIVE_TC=tc_checker_negative SEED=1"
	@echo "make negative2 MODE=phy_fun NEGATIVE_TC=tc_err_crc SEED=1"
	@echo "make sim MODE=phy_fun TC=tc_ppi_stall PPI_STALL_CLKS=5"
	@echo "make wave MODE=base_fun TC=tc_arch_smoke SEED=1"
	@echo "make clean MODE=base_fun"
