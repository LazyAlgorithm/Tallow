#include "tallow_physics2d.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(!tn_physics2d_available()); assert(!tn_physics2d_new());
    assert(!tn_physics2d_body(nullptr,0,0,0,0,0,1,1,1,0));
    assert(!tn_physics2d_destroy(nullptr,1));
    TnPose2D p{1,2,3}; assert(!tn_physics2d_pose(nullptr,1,&p) && p.y == 0);
    assert(!tn_physics2d_set_pose(nullptr,1,&p));
    assert(!tn_physics2d_gravity(nullptr,0,0)); assert(!tn_physics2d_step(nullptr,0.01f));
    assert(!tn_physics2d_refresh(nullptr,0)); assert(!tn_physics2d_pair(nullptr,1,2,1));
    float distance = 1; assert(!tn_physics2d_ray(nullptr,0,0,0,-1,1,&distance) && distance == 0);
    tn_physics2d_free(nullptr);
    std::puts("D3a stub PASS: unavailable provider, all ABI entrypoints link and fail safely");
}
