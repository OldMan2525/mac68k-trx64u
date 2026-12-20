# S11a: build the full-top harness (s11_top: rtl/macse_core.v + se_machine + mig_ui_model + host model). Copied to s11_work by scripts/s11.sh / by hand together with
# rtl/ (MacPlus rtl), via6522_lbm.sv, via6522_adapt.sv, se_machine.sv (s2_machine renamed), the work repo's rtl/*.v, mig_ui_model.v, xil_models.v, s11_top.sv, sim_main11.cpp.
VERILATOR ?= verilator
NOASSERT := --no-assert $(shell $(VERILATOR) --help 2>/dev/null | grep -q -- 'assert-case' && echo --no-assert-case)
WNO_UBD := $(shell printf 'module ubd_probe; endmodule\n' > /tmp/ubd_probe.v; $(VERILATOR) -Wno-USEBEFOREDECL --lint-only /tmp/ubd_probe.v >/dev/null 2>&1 && echo -Wno-USEBEFOREDECL)
RTLSRC := $(filter-out rtl/sdram.v rtl/pll.v rtl/cd_mix.v rtl/dc_blocker_slow.v, $(wildcard rtl/*.v rtl/*.sv rtl/uart/*.v rtl/fx68k/*.sv))
REAL ?= 0
ifeq ($(REAL),1)
VDEF = -DREAL -CFLAGS -DREAL +define+REAL+RDLAT=$(RDLAT)+RDMISS=$(RDMISS)+STALLP=$(STALLP)+REFB=$(REFB)+VP=$(VP)+VB=$(VB)
RDLAT ?= 24
RDMISS ?= 6
STALLP ?= 8
REFB ?= 40
VP ?= 2200
VB ?= 128
MDIR := obj_real
else
VDEF :=
MDIR := obj_dir
endif
SRCS := $(RTLSRC) via6522_lbm.sv via6522_adapt.sv se_machine.sv se_mem.v se_ce.v se_pixw.v se_dbgov.v se_fdd.v se_wlog.v se_dskgate.v se_hdd.v se_eport.v se_afifo_rr.v se_keys.v se_mouse.v se_audio.v se_regs.v se_raster.v macse_core.v xil_models.v mig_ui_model.v $(if $(filter 1,$(REAL)),mig_arb.v) s11_top.sv

all: $(MDIR)/Vs11_top

$(MDIR)/Vs11_top: $(SRCS) sim_main11.cpp Makefile
	$(VERILATOR) --cc --exe --build -j 4 --Mdir $(MDIR) $(VDEF) --top-module s11_top -Irtl -Irtl/uart \
	  -O3 -CFLAGS "-O2" -Wno-fatal -Wno-lint -Wno-style $(WNO_UBD) -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-COMBDLY -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-WIDTH \
	  $(NOASSERT) --x-assign fast --x-initial fast --timescale 1ns/1ps \
	  $(SRCS) sim_main11.cpp -o Vs11_top

clean:
	rm -rf obj_dir obj_real
