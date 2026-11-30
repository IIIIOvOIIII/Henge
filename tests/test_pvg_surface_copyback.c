#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include "../devices/pvg_surface_copyback.h"

int main(void) {
    HvPvgSurfaceCopyback p;
    assert(hv_pvg_surface_copyback_plan(256, 8192, 12288, 0, 260, 5, 3, 4, &p));
    assert(p.guest_offset == 256 && p.row == 260 && p.image == 780 && p.active_row == 20);
    assert(!hv_pvg_surface_copyback_plan(256, 779, 12288, 0, 260, 5, 3, 4, &p));
    assert(!hv_pvg_surface_copyback_plan(16384, 8192, 12288, 0, 260, 5, 3, 4, &p));
    assert(!hv_pvg_surface_copyback_plan(256, 8192, 12288, 1, 260, 5, 3, 4, &p));
    assert(!hv_pvg_surface_copyback_plan(256, 8192, 12288, 0, 260, 5, 3, 4, NULL));
    puts("surface copyback plan: unaligned single-plane boundaries passed");
    return 0;
}
