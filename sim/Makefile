SHELL := /bin/bash

VCS ?= vcs
VERDI ?= verdi
URG ?= urg
MODE ?= base_fun
TC ?= tc_arch_smoke
SEED ?= 1
VERBOSITY ?= UVM_MEDIUM

ROOT_DIR := $(abspath $(CURDIR)/..)
include $(ROOT_DIR)/cfg/vcs.mk

MODE_DIR := $(CURDIR)/$(MODE)
EXEC_DIR := $(MODE_DIR)/exec
LOG_DIR := $(MODE_DIR)/log
WAVE_DIR := $(MODE_DIR)/wave
CCOV_DIR := $(MODE_DIR)/ccov
SIM_LOG := $(LOG_DIR)/$(TC)_$(SEED).log
WAVE_FILE := $(WAVE_DIR)/$(TC)_$(SEED).fsdb
COV_DB := $(CCOV_DIR)/$(TC)_$(SEED).vdb
URG_COMPAT_DIR := $(EXEC_DIR)/compat
REGRESS_LIST := $(ROOT_DIR)/cfg/modes/$(MODE)/regress.list

VCS_FLAGS := -f $(ROOT_DIR)/cfg/compile.opts
VCS_FLAGS += -f $(ROOT_DIR)/cfg/modes/$(MODE)/compile.opts
VCS_FLAGS += -f $(ROOT_DIR)/cfg/modes/$(MODE)/macros.f
VCS_FLAGS += -f $(ROOT_DIR)/cfg/filelist.f
SIM_COV_OPTS := -cm line+cond+fsm+tgl+branch+assert

.PHONY: all compile sim regress ccov wave clean help

all: compile sim

compile:
	@mkdir -p $(EXEC_DIR) $(LOG_DIR) $(WAVE_DIR) $(CCOV_DIR)
	$(VCS) $(VCS_ARCH_OPTS) $(VCS_UVM_OPTS) $(VCS_FSDB_OPTS) $(VCS_FLAGS) -o $(EXEC_DIR)/simv -Mdir=$(EXEC_DIR)/csrc \
		-cm_dir $(CCOV_DIR)/compile.vdb -l $(LOG_DIR)/compile.log

sim:
	@test -x $(EXEC_DIR)/simv || { echo "Missing $(EXEC_DIR)/simv; run make compile MODE=$(MODE)"; exit 1; }
	@mkdir -p $(LOG_DIR) $(WAVE_DIR) $(CCOV_DIR)
	@cd $(EXEC_DIR) && ./simv +UVM_TESTNAME=$(TC) +UVM_VERBOSITY=$(VERBOSITY) \
		+ntb_random_seed=$(SEED) +FSDB_FILE=$(WAVE_FILE) \
		$(SIM_COV_OPTS) -cm_name $(TC)_$(SEED) -cm_dir $(COV_DB) -l $(SIM_LOG); \
		rc=$$?; \
		if [[ $$rc -ne 0 ]]; then exit $$rc; fi; \
		if ! grep -q "TEST PASSED" $(SIM_LOG); then echo "No PASS marker: $(SIM_LOG)"; exit 1; fi; \
		if grep -Eq "UVM_(ERROR|FATAL)[[:space:]]*:[[:space:]]*[1-9]" $(SIM_LOG); then \
			echo "UVM errors reported: $(SIM_LOG)"; exit 1; fi
	@echo "PASS: $(TC) seed=$(SEED)"

regress:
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
	echo "REGRESSION: $$pass/$$total passed, $$fail failed"; \
	if [[ $$fail -ne 0 ]]; then exit 1; fi
	@$(MAKE) --no-print-directory ccov MODE=$(MODE)

ccov:
	@mkdir -p $(URG_COMPAT_DIR)
	@ln -sf $(VERDI_HOME)/share/ugo/linux64/bin/ugo_dist/ugo/libncursesw.so.5 $(URG_COMPAT_DIR)/
	@ln -sf $(VCS_HOME)/vcfca/auxx/monet/lintllm/_internal/libtinfo.so.5 $(URG_COMPAT_DIR)/
	@LD_LIBRARY_PATH="$(URG_COMPAT_DIR):$${LD_LIBRARY_PATH:-}" $(URG) -dir $(CCOV_DIR)/tc_*.vdb -report $(CCOV_DIR)/urgReport -log $(LOG_DIR)/urg.log

wave:
	@test -f $(WAVE_FILE) || { echo "Missing waveform $(WAVE_FILE)"; exit 1; }
	@cd $(EXEC_DIR) && $(VERDI) -ssf $(WAVE_FILE) -dbdir $(EXEC_DIR)/simv.daidir &

clean:
	@case "$(MODE)" in ""|"."|".."|*/*) echo "Invalid MODE=$(MODE)"; exit 1;; esac
	rm -rf -- $(MODE_DIR)

help:
	@echo "make compile MODE=base_fun"
	@echo "make sim MODE=base_fun TC=tc_arch_smoke SEED=1"
	@echo "make regress MODE=base_fun"
	@echo "make wave MODE=base_fun TC=tc_arch_smoke SEED=1"
	@echo "make ccov MODE=base_fun"
	@echo "make clean MODE=base_fun"
