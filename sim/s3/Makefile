# S3: build the gated-clock harness (s3_top: s2_machine + se_mem + mig_ui_model) in the directory this Makefile is copied to
# (s3_work, by scripts/s3.sh). Expects there: rtl/ (copy of MacPlus_MiSTer rtl), via6522_lbm.sv (generated), via6522_adapt.sv,
# s2_machine.sv (from sim/s2), se_mem.v (from rtl/), mig_ui_model.v (from the TRX tree), s3_top.sv, sim_main3.cpp.
VERILATOR ?= verilator
NOASSERT := --no-assert $(shell $(VERILATOR) --help 2>/dev/null | grep -q -- 'assert-case' && echo --no-assert-case)
RTLSRC := $(filter-out rtl/sdram.v rtl/pll.v rtl/cd_mix.v rtl/dc_blocker_slow.v, $(wildcard rtl/*.v rtl/*.sv rtl/uart/*.v rtl/fx68k/*.sv))
SRCS := $(RTLSRC) via6522_lbm.sv via6522_adapt.sv s2_machine.sv se_mem.v mig_ui_model.v s3_top.sv

all: obj_dir/Vs3_top

obj_dir/Vs3_top: $(SRCS) sim_main3.cpp Makefile
	$(VERILATOR) --cc --exe --build -j 4 --top-module s3_top -Irtl -Irtl/uart \
	  -O3 -CFLAGS "-O2" -Wno-fatal -Wno-lint -Wno-style -Wno-USEBEFOREDECL -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-COMBDLY -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-WIDTH \
	  $(NOASSERT) --x-assign fast --x-initial fast --timescale 1ns/1ps \
	  $(SRCS) sim_main3.cpp -o Vs3_top

clean:
	rm -rf obj_dir
