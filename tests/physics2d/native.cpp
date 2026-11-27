// Production bridge lifetime/error-path conformance. Compile with Clang ASan/UBSan.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>

int main() {
    assert(tn_physics2d_available());
    for (int run = 0; run < 100; ++run) {
        auto a = tn_physics2d_new(); auto b = tn_physics2d_new(); assert(a && b && a != b);
        auto floor = tn_physics2d_body(a,0,-0.5f,0,0,0,5,0.5f,0,0);
        auto ball = tn_physics2d_body(a,0,3,0,2,1,0,0,0.25f,0);
        auto trigger = tn_physics2d_body(a,0,1.5f,0,0,0,1,0.1f,0,1);
        assert(floor && ball && trigger);
        assert(!tn_physics2d_body(a,0,0,0,2,0,-1,1,0,0));
        assert(!tn_physics2d_step(a,0));
        assert(!tn_physics2d_step(a,std::numeric_limits<float>::quiet_NaN()));
        assert(!tn_physics2d_gravity(a,0,std::numeric_limits<float>::infinity()));
        assert(!tn_physics2d_refresh(a,1)); assert(tn_physics2d_refresh(a,0));
        TnPose2D pose{};
        assert(!tn_physics2d_pose(b,ball,&pose)); assert(!tn_physics2d_destroy(b,ball));
        bool last = false; int enter = 0, exit = 0;
        for (int i = 0; i < 240; ++i) {
            assert(tn_physics2d_step(a,1.0f/60));
            bool overlap = tn_physics2d_pair(a,ball,trigger,1);
            enter += overlap && !last; exit += !overlap && last; last = overlap;
        }
        assert(enter == 1 && exit == 1 && tn_physics2d_pair(a,ball,floor,0));
        assert(tn_physics2d_pose(a,ball,&pose) && std::abs(pose.y-0.25f)<0.05f);
        // Zero-integration refresh updates kinematic contacts and queries after solve.
        auto follower = tn_physics2d_body(a,4,3,0,1,1,0,0,0.25f,0); assert(follower);
        assert(!tn_physics2d_refresh(a,1)); assert(tn_physics2d_refresh(a,0));
        assert(tn_physics2d_step(a,1.0f/60));
        TnPose2D target{0,1.5f,0.7f}; assert(tn_physics2d_set_pose(a,follower,&target));
        assert(tn_physics2d_refresh(a,1)); assert(tn_physics2d_pair(a,follower,trigger,1));
        assert(tn_physics2d_pose(a,ball,&pose) && std::abs(pose.y-0.25f)<0.05f);
        assert(tn_physics2d_pose(a,follower,&pose) && std::abs(pose.angle-0.7f)<0.0001f);
        float distance = 0;
        assert(tn_physics2d_ray(a,0,4,0,-1,20,&distance) == follower);
        assert(distance > 2.2f && distance < 2.3f);
        assert(tn_physics2d_destroy(a,follower)); assert(!tn_physics2d_pose(a,follower,&pose));
        assert(!tn_physics2d_destroy(a,follower));
        tn_physics2d_free(a);
        assert(tn_physics2d_step(b,1.0f/60)); tn_physics2d_free(b);
    }
    tn_physics2d_free(nullptr);
    std::puts("D3a native PASS: 100 independent world pairs, fixed-step contacts/triggers, follower refresh, stale handles, validation, disposal");
}
