# S13: build the CPU-rate harness (s13_top) in the directory this Makefile is copied to (as sim/s5/Makefile; BOARD=1 = 34.4828 MHz base clock).
VERILATOR ?= verilator
NOASSERT := --no-assert $(shell $(VERILATOR) --help 2>/dev/null | grep -q -- 'assert-case' && echo --no-assert-case)
WNO_UBD := $(shell printf 'module ubd_probe; endmodule\n' > /tmp/ubd_probe.v; $(VERILATOR) -Wno-USEBEFOREDECL --lint-only /tmp/ubd_probe.v >/dev/null 2>&1 && echo -Wno-USEBEFOREDECL)
RTLSRC := $(filter-out rtl/sdram.v rtl/pll.v rtl/cd_mix.v rtl/dc_blocker_slow.v, $(wildcard rtl/*.v rtl/*.sv rtl/uart/*.v rtl/fx68k/*.sv))
SRCS := $(RTLSRC) via6522_lbm.sv via6522_adapt.sv s2_machine.sv se_mem.v se_ce.v se_pixw.v mig_ui_model.v s13_top.sv
BD := $(if $(BOARD),-DBOARD=1,)

all: obj_dir/Vs13_top

obj_dir/Vs13_top: $(SRCS) sim_main13.cpp Makefile
	$(VERILATOR) --cc --exe --build -j 4 --top-module s13_top -Irtl -Irtl/uart $(BD) \
	  -O3 -CFLAGS "-O2 $(BD)" -Wno-fatal -Wno-lint -Wno-style $(WNO_UBD) -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-COMBDLY -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-WIDTH \
	  $(NOASSERT) --x-assign fast --x-initial fast --timescale 1ns/1ps \
	  $(SRCS) sim_main13.cpp -o Vs13_top
