#!/bin/bash
# sta.sh <key> <calculator> <output> [SPEF in out/]: run OpenSTA of the pinned image on designs/<key>.
W=$PWD; H=$(cd "$(dirname "$0")" && pwd); k=$1
case $k in sky130hd*) L="/lef/sky130_fd_sc_hd.tlef /lef/sky130_fd_sc_hd_merged.lef /lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef"; B="/views/sky130_fd_sc_hd__tt_025C_1v80.lib /views/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib";;
*) L="/lef/sg13g2_tech.lef /lef/sg13g2_stdcell.lef /lef/RM_IHPSG13_1P_64x64_c2_bm_bist.lef"; B="/views/sg13g2_stdcell_typ_1p20V_25C.lib /views/RM_IHPSG13_1P_64x64_c2_bm_bist_typ_1p20V_25C.lib";; esac
T=$(sed -n 's/^current_design //p' designs/$k/mapped.sdc)
docker run --rm --network none --platform linux/amd64 --cpus 2 -e LEFS="$L" -e LIBS="$B" -e TOP=$T -e CALC=$2 -e OUT=$3 ${4:+-e SPEF=/o/$4} \
  -v $W/designs/$k:/d:ro -v $W/lef:/lef:ro -v $W/lib:/views:ro -v $H:/s:ro -v $W/out:/o \
  openroad/orfs@sha256:fe96a696dbe2b4f707610bdfa254957a77b013623e938da682bd0cc0134b86b1 \
  bash -c "source /OpenROAD-flow-scripts/env.sh >/dev/null; openroad -exit /s/opensta.tcl" > out/$3.log 2>&1
