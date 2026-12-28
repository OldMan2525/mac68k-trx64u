# shellcheck shell=bash
# The units of macse (the layout of cores/zxnext/app/tests/units.sh). tests/coreapp/run.sh sources this file at its end, with every variable and function of the shared harness set; the test programs, sources and headers of this folder win over the shared ones for this app (CORE_TESTS, find_src, tpath).
TESTS_MACSE="$ROOT/cores/macse/app/tests"
own_drv_dir macse "$T/macsetab" || { echo "coreapp: Macintosh SE' driver table was not generated" >&2; exit 1; }   # macse_regs.h names the registers through it
MACSELIB="$ROOT/cores/macse/app/lib"
# Macintosh SE is its own app (cores/macse/app). macseapp CMD... builds like zxnextapp, with the core's library, its table and TEST_APP_MACSE: its units are in the group macse.
INC_MACSE=(-DTEST_APP_MACSE=1 -I"$TESTS_MACSE" -DGOLDEN_DIR=\"$TESTS_MACSE/golden\" -I"$MACSELIB" -I"$T/macsetab/drv")
for i in "${INC[@]}"; do case "$i" in "-I$T/drv"|-DGOLDEN_DIR=*) ;; *) INC_MACSE+=("$i") ;; esac; done
macseapp() { local INC=("${INC_MACSE[@]}") CORE_TESTS="$TESTS_MACSE" CA_APP=macse APPLIB="$MACSELIB"; "$@"; }
MACSES="macse.cc $BASEL"
macseapp run macse test_macse.cc $MACSES
# the units its TOML B (cores/macse/app/sdk.toml) names for the steps 8 and 9 of its lane. The sources are the app's own: macse.cc and the base's (no other core). Macintosh SE has no ROM: no romreq unit.
MACSED="desc_check.cc overlay.cc descrec.cc macse.cc $BASEL"
MACSEM="menuctl.cc picklist.cc filemgr.cc menukeytab.cc menuflows.cc menuvlist.cc lineedit.cc menutree.cc libfiles.cc"
RARGS="$T/bundles/desc_own.bin" macseapp run macse_desc test_desc.cc $MACSED
macseapp run macse_hotkeys test_hotkeys.cc $MACSED
macseapp run macse_keywalk test_keywalk.cc $MACSEM instfiles.cc instcore.cc $MACSED
macseapp run macse_uicover test_uicover.cc uiapp.cc $MACSEM $SVC $MACSED
RARGS="$BUN/app" macseapp run macse_descgen test_descgen.cc compiled_table.cc libfiles.cc libmenu.cc bundle.cc mediumwait.cc libload.cc screensvc.cc libscan.cc instfiles.cc instcore.cc start.cc handover.cc menuctl.cc picklist.cc filemgr.cc menukeytab.cc menuflows.cc menuvlist.cc lineedit.cc menutree.cc freeze.cc $MACSED
