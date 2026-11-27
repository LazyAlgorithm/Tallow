#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>
#include <initializer_list>

namespace {
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
void near(float a, float b, float tolerance = .003f) {
    assert(std::isfinite(a) && std::abs(a-b) < tolerance);
}
TnPose2D compose(TnPose2D a, TnPose2D b) {
    return {a.x+std::cos(a.angle)*b.x-std::sin(a.angle)*b.y,
        a.y+std::sin(a.angle)*b.x+std::cos(a.angle)*b.y,a.angle+b.angle};
}
TnPose2D inverse(TnPose2D p) {
    return {-std::cos(p.angle)*p.x-std::sin(p.angle)*p.y,
        std::sin(p.angle)*p.x-std::cos(p.angle)*p.y,-p.angle};
}
TnPose2D pose(void* w, uint32_t b) {
    TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p;
}
uint32_t body(void* w, TnPose2D p, int motion) {
    TnBodySettings2D s{2,1,0,0,.5f,0,1,UINT32_MAX,1,0,0};
    // Offset/rotated geometry must not change the body's joint frame.
    auto b = tn_physics2d_create_rotated(w,&p,motion,0,.3f,.2f,0,0,.1f,-.1f,&s,.7f);
    assert(b); return b;
}
void checkFrames(void* w, uint32_t a, uint32_t b, TnPose2D fa, TnPose2D fb) {
    auto wa = compose(pose(w,a),fa), wb = compose(pose(w,b),fb);
    near(wa.x,wb.x); near(wa.y,wb.y);
    near(std::sin(wa.angle-wb.angle),0); near(std::cos(wa.angle-wb.angle),1);
}
void constrained() {
    for (int motion = 0; motion < 3; ++motion) for (bool reverse : {false,true}) {
        World w;
        TnPose2D pa{2,-3,.4f}, fa{.8f,-.3f,.7f}, fb{-.2f,.4f,-.6f};
        auto pb = compose(compose(pa,fa),inverse(fb));
        auto a = body(w.p,pa,motion), b = body(w.p,pb,2);
        auto j = reverse ? tn_physics2d_fixed(w.p,b,a,&fb,&fa,0) : tn_physics2d_fixed(w.p,a,b,&fa,&fb,0);
        assert(j);
        // Creation never applies a corrective teleport.
        near(pose(w.p,a).angle,pa.angle); near(pose(w.p,b).angle,pb.angle);
        assert(tn_physics2d_gravity(w.p,0,-9.81f));
        assert(tn_physics2d_push(w.p,b,1,2,-1) && tn_physics2d_push(w.p,b,3,1,0));
        for (int i = 1; i <= 240; ++i) {
            if (motion == 1) {
                TnPose2D target{pa.x+i*.002f,pa.y+i*.001f,pa.angle+i*.001f};
                assert(tn_physics2d_target(w.p,a,&target));
            }
            assert(tn_physics2d_step(w.p,1.f/120));
            if (i > 120) checkFrames(w.p,a,b,fa,fb);
        }
        assert(tn_physics2d_debug_lines(w.p,8,nullptr,0) > 0);
        TnJointControls2D controls{};
        assert(tn_physics2d_joint_controls(w.p,j,&controls) == 2);
        assert(!tn_physics2d_pair(w.p,a,b,0));
        // Remove, recreate after a solve, and remove an endpoint.
        assert(tn_physics2d_destroy_joint(w.p,j));
        j = tn_physics2d_fixed(w.p,a,b,&fa,&fb,0); assert(j);
        assert(tn_physics2d_step(w.p,1.f/120));
        assert(tn_physics2d_destroy(w.p,b) && !tn_physics2d_destroy_joint(w.p,j));
        assert(tn_physics2d_destroy(w.p,a));
    }
}
void contactPolicyAndLegacy() {
    for (int collide = 0; collide < 2; ++collide) {
        World w;
        TnPose2D p{}, fa{0,0,.7f}, fb{0,0,-.6f};
        auto a = body(w.p,p,0); p.angle = 1.3f; auto b = body(w.p,p,2);
        assert(tn_physics2d_fixed(w.p,a,b,&fa,&fb,collide));
        assert(tn_physics2d_step(w.p,1.f/60));
        assert(tn_physics2d_pair(w.p,a,b,0) == collide);
    }
    World w;
    TnPose2D p{}; auto a = body(w.p,p,0); p.angle = .8f; auto b = body(w.p,p,2);
    auto j = tn_physics2d_joint(w.p,a,b,0,0,0,0,0,0,0,0,0); assert(j);
    for (int i = 0; i < 120; ++i) assert(tn_physics2d_step(w.p,1.f/60));
    // The legacy API still requests equal body angles.
    near(pose(w.p,b).angle,0);
}
void validation() {
    World w, other;
    TnPose2D p{}; auto a = body(w.p,p,0), b = body(w.p,p,2), foreign = body(other.p,p,2);
    auto fixed = body(w.p,p,0), kinematic = body(w.p,p,1);
    assert(tn_physics2d_step(w.p,1.f/60));
    assert(tn_physics2d_sleep(w.p,b,0));
    const auto before = pose(w.p,b);
    const int events = tn_physics2d_pair_events(w.p,nullptr,0);
    for (float bad : {std::numeric_limits<float>::quiet_NaN(),std::numeric_limits<float>::infinity(),
        -std::numeric_limits<float>::infinity()}) for (int field = 0; field < 3; ++field) {
        TnPose2D f{};
        if (field == 0) f.x = bad; else if (field == 1) f.y = bad; else f.angle = bad;
        assert(!tn_physics2d_fixed(w.p,a,b,&f,&p,0));
        assert(!tn_physics2d_fixed(w.p,a,b,&p,&f,0));
    }
    assert(!tn_physics2d_fixed(w.p,a,b,nullptr,&p,0));
    assert(!tn_physics2d_fixed(w.p,a,b,&p,nullptr,0));
    assert(!tn_physics2d_fixed(nullptr,a,b,&p,&p,0));
    assert(!tn_physics2d_fixed(w.p,a,foreign,&p,&p,0));
    assert(!tn_physics2d_fixed(other.p,a,b,&p,&p,0));
    assert(!tn_physics2d_fixed(w.p,b,b,&p,&p,0));
    assert(!tn_physics2d_fixed(w.p,a,0,&p,&p,0));
    assert(!tn_physics2d_fixed(w.p,a,fixed,&p,&p,0));
    assert(!tn_physics2d_fixed(w.p,a,kinematic,&p,&p,0));
    assert(!tn_physics2d_fixed(w.p,a,b,&p,&p,-1));
    assert(!tn_physics2d_fixed(w.p,a,b,&p,&p,2));
    assert(tn_physics2d_debug_lines(w.p,8,nullptr,0) == 0);
    assert(tn_physics2d_pair_events(w.p,nullptr,0) == events);
    assert(tn_physics2d_sleep(w.p,b,2));
    near(pose(w.p,b).x,before.x); near(pose(w.p,b).y,before.y); near(pose(w.p,b).angle,before.angle);
    auto j = tn_physics2d_fixed(w.p,a,b,&p,&p,0); assert(j);
    assert(!tn_physics2d_destroy_joint(other.p,j));
    assert(tn_physics2d_destroy_joint(w.p,j) && !tn_physics2d_destroy_joint(w.p,j));
    assert(tn_physics2d_destroy(w.p,b));
    assert(!tn_physics2d_fixed(w.p,a,b,&p,&p,0));
}
}
int main() {
    constrained(); contactPolicyAndLegacy(); validation();
    std::puts("D3b fixed-frames native RESULT PASS: relative pose, forces, kinematic anchor, reverse endpoints, contacts, errors and teardown");
}
