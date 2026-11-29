#include "tallow_rapier.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(tn_rapier_available() == 0);
    assert(tn_rapier_body_set_motion(NULL, 0, 0) == 0);
    assert(tn_rapier_body_set_motion(NULL, 0, 1) == 0);
    assert(tn_rapier_body_set_motion(NULL, UINT32_MAX, 2) == 0);
    puts("D3b absent Rapier3D motion stub PASS");
}
