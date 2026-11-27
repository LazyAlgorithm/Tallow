#include "tallow_physics2d.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(tn_physics2d_joint_status(nullptr,1) == -1);
    auto w = tn_physics2d_new(), peer = tn_physics2d_new();
    assert(w && peer && tn_physics2d_joint_status(w,0) == 0);
    auto a = tn_physics2d_body(w,0,0,0,0,0,1,1,1,0);
    auto b = tn_physics2d_body(w,0,0,0,2,0,1,1,1,0);
    for (int kind = 0; kind < 5; ++kind) {
        auto j = tn_physics2d_joint(w,a,b,kind,0,0,0,0,1,1,1,0);
        assert(j && tn_physics2d_joint_status(w,j) == 1);
        assert(tn_physics2d_joint_status(peer,j) == 0);
        for (int i = 0; i < 100; ++i) assert(tn_physics2d_joint_status(w,j) == 1);
        assert(tn_physics2d_destroy_joint(w,j));
        assert(tn_physics2d_joint_status(w,j) == 0);
    }
    auto j = tn_physics2d_joint(w,a,b,1,0,0,0,0,0,0,0,0);
    assert(j && tn_physics2d_destroy(w,b));
    assert(tn_physics2d_joint_status(w,j) == 0);
    tn_physics2d_free(w); tn_physics2d_free(peer);
    std::puts("D3b joint-status PASS: all kinds, absent, foreign, stale and endpoint removal");
}
