# S15: build the sound / RAM size bench (s15_top) in the directory this Makefile is copied to (scripts/s15.sh).
VERILATOR ?= verilator
NOASSERT := --no-assert $(shell $(VERILATOR) --help 2>/dev/null | grep -q -- 'assert-case' && echo --no-assert-case)
WNO_UBD := $(shell printf 'module ubd_probe; endmodule\n' > /tmp/ubd_probe15.v; $(VERILATOR) -Wno-USEBEFOREDECL --lint-only /tmp/ubd_probe15.v >/dev/null 2>&1 && echo -Wno-USEBEFOREDECL)
RTLSRC := $(filter-out rtl/sdram.v rtl/pll.v rtl/cd_mix.v rtl/dc_blocker_slow.v, $(wildcard rtl/*.v rtl/*.sv rtl/uart/*.v rtl/fx68k/*.sv))
SRCS := $(RTLSRC) via6522_lbm.sv via6522_adapt.sv s2_machine.sv s2_mem.sv se_audio.v s15_top.sv

all: obj_dir/Vs15_top

obj_dir/Vs15_top: $(SRCS) sim_main15.cpp Makefile
	$(VERILATOR) --cc --exe --build -j 2 --top-module s15_top -Irtl -Irtl/uart \
	  -O3 -CFLAGS "-O2" -Wno-fatal -Wno-lint -Wno-style $(WNO_UBD) -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-COMBDLY -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-WIDTH \
	  $(NOASSERT) --x-assign fast --x-initial fast --timescale 1ns/1ps \
	  $(SRCS) sim_main15.cpp -o Vs15_top
