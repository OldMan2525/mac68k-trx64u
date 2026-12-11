# S2: build the Verilator sim in the directory this Makefile is copied to (s2_work, by scripts/s2.sh).
# Expects there: rtl/ (copy of MacPlus_MiSTer rtl), via6522_lbm.sv (generated), s2_*.sv, via6522_adapt.sv, sim_main.cpp.
VERILATOR ?= verilator
# Verilator >= 5.05x checks unique/priority case at run time by default; fx68k's ALU trips it at time 0 (pre-reset).
NOASSERT := --no-assert $(shell $(VERILATOR) --help 2>/dev/null | grep -q -- 'assert-case' && echo --no-assert-case)
RTLSRC := $(filter-out rtl/sdram.v rtl/pll.v rtl/cd_mix.v rtl/dc_blocker_slow.v, $(wildcard rtl/*.v rtl/*.sv rtl/uart/*.v rtl/fx68k/*.sv))
SRCS := $(RTLSRC) via6522_lbm.sv via6522_adapt.sv s2_machine.sv s2_mem.sv s2_top.sv

all: obj_dir/Vs2_top

obj_dir/Vs2_top: $(SRCS) sim_main.cpp Makefile
	$(VERILATOR) --cc --exe --build -j 4 --top-module s2_top -Irtl -Irtl/uart \
	  -O3 -CFLAGS "-O2" -Wno-fatal -Wno-lint -Wno-style -Wno-USEBEFOREDECL -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-COMBDLY -Wno-UNOPTFLAT -Wno-MULTIDRIVEN \
	  $(NOASSERT) --x-assign fast --x-initial fast --timescale 1ns/1ps \
	  $(SRCS) sim_main.cpp -o Vs2_top

clean:
	rm -rf obj_dir
