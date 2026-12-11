# S7 (from the S3 Makefile): build the gated-clock harness (s7_top: s2_machine + se_mem + mig_ui_model) in the directory this Makefile is copied to
# (s3_work, by scripts/s3.sh). Expects there: rtl/ (copy of MacPlus_MiSTer rtl), via6522_lbm.sv (generated), via6522_adapt.sv,
# s2_machine.sv (from sim/s2), se_mem.v (from rtl/), mig_ui_model.v (from the TRX tree), s7_top.sv, sim_main7.cpp.
VERILATOR ?= verilator
NOASSERT := --no-assert $(shell $(VERILATOR) --help 2>/dev/null | grep -q -- 'assert-case' && echo --no-assert-case)
WNO_UBD := $(shell printf 'module ubd_probe; endmodule\n' > /tmp/ubd_probe.v; $(VERILATOR) -Wno-USEBEFOREDECL --lint-only /tmp/ubd_probe.v >/dev/null 2>&1 && echo -Wno-USEBEFOREDECL)
RTLSRC := $(filter-out rtl/sdram.v rtl/pll.v rtl/cd_mix.v rtl/dc_blocker_slow.v, $(wildcard rtl/*.v rtl/*.sv rtl/uart/*.v rtl/fx68k/*.sv))
SRCS := $(RTLSRC) via6522_lbm.sv via6522_adapt.sv s2_machine.sv se_mem.v se_ce.v se_pixw.v se_fdd.v se_keys.v se_mouse.v se_audio.v mig_ui_model.v s7_top.sv

all: obj_dir/Vs7_top

obj_dir/Vs7_top: $(SRCS) sim_main7.cpp Makefile
	$(VERILATOR) --cc --exe --build -j 4 --top-module s7_top -Irtl -Irtl/uart \
	  -O3 -CFLAGS "-O2" -Wno-fatal -Wno-lint -Wno-style $(WNO_UBD) -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-COMBDLY -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-WIDTH \
	  $(NOASSERT) --x-assign fast --x-initial fast --timescale 1ns/1ps \
	  $(SRCS) sim_main7.cpp -o Vs7_top

clean:
	rm -rf obj_dir
