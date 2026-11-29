// Live full-CCD conformance against creation-time settings and actual sweeps.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <utility>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, TnPose2D p, int motion = 2, int continuous = 0, int sensor = 0,
              int shape = 1, float hx = 0.1f, float hy = 10) {
    TnBodySettings2D s{2,1,0.5f,0.75f,0,0,4,UINT32_MAX,1,continuous,0};
    auto b = tn_physics2d_create(w,&p,motion,shape,hx,hy,0.2f,sensor,0,0,&s);
    assert(b); return b;
}
TnPose2D pose(void* w, uint32_t b) {
    TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p;
}
TnVelocity2D velocity(void* w, uint32_t b) {
    TnVelocity2D v{}; assert(tn_physics2d_velocity(w,b,&v)); return v;
}
void near(float a, float b) { assert(std::isfinite(a) && std::abs(a-b) < 0.0001f); }
void sameState(void* w, uint32_t b, void* ref, uint32_t other) {
    auto p = pose(w,b), q = pose(ref,other);
    near(p.x,q.x); near(p.y,q.y); near(p.angle,q.angle);
    auto v = velocity(w,b), u = velocity(ref,other);
    near(v.x,u.x); near(v.y,u.y); near(v.angular,u.angular);
}
void sweeps() {
    // Fixed colliders are swept automatically by this pin even with full CCD
    // disabled. Moving non-bullet colliders exercise the extended CCD path.
    for (int motion : {0,1,2}) for (int sensor : {0,1}) for (int enabled : {0,1}) {
        World w, ref;
        auto wall = body(w.p,{0,0,0},motion,0,sensor,0);
        auto refWall = body(ref.p,{0,0,0},motion,0,sensor,0);
        auto b = body(w.p,{-3,0,0},2,1-enabled), other = body(ref.p,{-3,0,0},2,enabled);
        TnVelocity2D initial{400,0,0};
        assert(tn_physics2d_set_velocity(w.p,b,&initial) && tn_physics2d_set_velocity(ref.p,other,&initial));
        assert(tn_physics2d_continuous(w.p,b,enabled));
        assert((tn_physics2d_status(w.p,b) & 2) == 2*enabled);
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
        sameState(w.p,b,ref.p,other); sameState(w.p,wall,ref.p,refWall);
        TnPairEvent2D a[8]{}, r[8]{};
        auto n = tn_physics2d_pair_events(w.p,a,8);
        assert(n == tn_physics2d_pair_events(ref.p,r,8) && n <= 8);
        for (int i = 0; i < n; ++i) {
            assert(a[i].a == wall && a[i].b == b && r[i].a == refWall && r[i].b == other);
            assert(a[i].started == r[i].started && a[i].sensor == r[i].sensor && a[i].removed == r[i].removed);
        }
        if (sensor && (motion == 0 || enabled)) {
            assert(pose(w.p,b).x > 3 && n == 2 && a[0].started && !a[1].started);
            assert(!tn_physics2d_pair(w.p,wall,b,1)); // swept Enter/Exit, no endpoint pair
        }
        if (!sensor && (motion == 0 || enabled)) assert(pose(w.p,b).x < 0);
        if (motion != 0 && !enabled) assert(pose(w.p,b).x > 3 && n == 0);
        // Toggling never drains or fabricates transitions. Refresh may append
        // legitimate endpoint changes after a solid sweep, retaining the prefix.
        assert(tn_physics2d_continuous(w.p,b,1-enabled));
        assert(tn_physics2d_pair_events(w.p,r,8) == n);
        for (int i = 0; i < n; ++i) {
            assert(a[i].a == r[i].a && a[i].b == r[i].b && a[i].started == r[i].started &&
                   a[i].sensor == r[i].sensor && a[i].removed == r[i].removed);
        }
        assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_refresh(w.p,1));
        auto refreshed = tn_physics2d_pair_events(w.p,r,8);
        assert(refreshed >= n && refreshed <= 8);
        for (int i = 0; i < n; ++i) {
            assert(a[i].a == r[i].a && a[i].b == r[i].b && a[i].started == r[i].started &&
                   a[i].sensor == r[i].sensor && a[i].removed == r[i].removed);
        }
        std::printf("sweep motion=%d sensor=%d enabled=%d x=%.4f events=%d\n",motion,sensor,enabled,pose(w.p,b).x,n);
    }
}
void retainedState() {
    for (int sensor : {0,1}) for (int enabled : {0,1}) {
        World w, ref;
        assert(tn_physics2d_gravity(w.p,3,-12) && tn_physics2d_gravity(ref.p,3,-12));
        auto b = body(w.p,{0,10,0.3f},2,1-enabled,sensor), other = body(ref.p,{0,10,0.3f},2,enabled,sensor);
        auto anchor = body(w.p,{4,10,0},0), refAnchor = body(ref.p,{4,10,0},0);
        auto joint = tn_physics2d_joint(w.p,b,anchor,3,0,0,0,0,100,0,0,0);
        auto refJoint = tn_physics2d_joint(ref.p,other,refAnchor,3,0,0,0,0,100,0,0,0);
        assert(joint && refJoint);
        TnVelocity2D initial{3,2,1};
        for (auto item : {std::pair{w.p,b},std::pair{ref.p,other}}) {
            assert(tn_physics2d_set_velocity(item.first,item.second,&initial));
            assert(tn_physics2d_push(item.first,item.second,0,12,6));
            assert(tn_physics2d_push(item.first,item.second,2,5,0));
        }
        assert(tn_physics2d_continuous(w.p,b,enabled)); sameState(w.p,b,ref.p,other);
        TnQueryHit2D hit{};
        assert(tn_physics2d_ray_hit(w.p,-3,10,1,0,5,4,0,1,&hit) && hit.body == b);
        assert(!tn_physics2d_ray_hit(w.p,-3,10,1,0,5,2,0,1,&hit));
        for (int i = 0; i < 3; ++i) {
            assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
            sameState(w.p,b,ref.p,other); // mass, gravity, damping, force/torque and their reset
        }
        assert(tn_physics2d_destroy_joint(w.p,joint) && tn_physics2d_destroy_joint(ref.p,refJoint));
    }
}
void sleepTransitionsValidation() {
    World w, peer;
    auto b = body(w.p,{0,10,0}), foreign = body(peer.p,{0,10,0});
    assert(tn_physics2d_step(w.p,dt));
    for (int enabled : {0,1,0}) {
        assert(tn_physics2d_continuous(w.p,b,enabled));
        assert(tn_physics2d_sleep(w.p,b,0));
        for (int invalid : {-1,2,256}) assert(!tn_physics2d_continuous(w.p,b,invalid));
        assert(!tn_physics2d_continuous(nullptr,b,enabled) && !tn_physics2d_continuous(w.p,0,enabled) &&
               !tn_physics2d_continuous(w.p,UINT32_MAX,enabled) && !tn_physics2d_continuous(w.p,foreign,enabled) &&
               !tn_physics2d_continuous(peer.p,b,enabled));
        for (int i = 0; i < 3; ++i) {
            assert(tn_physics2d_continuous(w.p,b,enabled) && tn_physics2d_step(w.p,dt));
            assert(tn_physics2d_sleep(w.p,b,2) && (tn_physics2d_status(w.p,b) & 2) == enabled*2);
        }
        assert(tn_physics2d_continuous(w.p,b,1-enabled) && !tn_physics2d_sleep(w.p,b,2));
    }
    assert(!(tn_physics2d_status(peer.p,foreign) & 2));
    for (int motion : {0,1}) for (int enabled : {0,1}) {
        assert(tn_physics2d_motion(w.p,b,motion));
        TnPose2D target{5,7,0.4f}; auto before = pose(w.p,b);
        if (motion == 1) assert(tn_physics2d_target(w.p,b,&target));
        assert(tn_physics2d_continuous(w.p,b,1-enabled) && tn_physics2d_continuous(w.p,b,enabled));
        assert(tn_physics2d_step(w.p,dt));
        auto expected = motion == 1 ? target : before;
        near(pose(w.p,b).x,expected.x); near(pose(w.p,b).y,expected.y); near(pose(w.p,b).angle,expected.angle);
        assert(tn_physics2d_motion(w.p,b,2) && (tn_physics2d_status(w.p,b) & 2) == enabled*2);
    }
    assert(tn_physics2d_destroy(w.p,b) && !tn_physics2d_continuous(w.p,b,1));
    auto replacement = body(w.p,{0,10,0}); assert(replacement != b && !(tn_physics2d_status(w.p,replacement) & 2));
}
}
int main() {
    sweeps(); retainedState(); sleepTransitionsValidation();
    std::puts("D3b live-continuous PASS: real sweeps, creation equivalence, retained state, sleep, targets, contacts, worlds, validation, teardown");
}
