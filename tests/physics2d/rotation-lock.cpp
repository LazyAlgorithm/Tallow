// Live rotation locks: integration, state retention and creation equivalence.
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
uint32_t body(void* w, int locked = 0, int motion = 2, int sensor = 0, float x = 0) {
    TnPose2D p{x,10,0.3f};
    TnBodySettings2D s{2,1,0.5f,0.75f,0.4f,0.2f,4,UINT32_MAX,1,1,locked};
    auto b = tn_physics2d_create(w,&p,motion,0,0.5f,1,0.2f,sensor,0,0,&s);
    assert(b); return b;
}
TnPose2D pose(void* w, uint32_t b) {
    TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p;
}
TnVelocity2D velocity(void* w, uint32_t b) {
    TnVelocity2D v{}; assert(tn_physics2d_velocity(w,b,&v)); return v;
}
void near(float a, float b) { assert(std::isfinite(a) && std::abs(a-b) < 0.0001f); }
void same(void* w, uint32_t b, void* ref, uint32_t other) {
    auto p = pose(w,b), q = pose(ref,other);
    near(p.x,q.x); near(p.y,q.y); near(p.angle,q.angle);
    auto v = velocity(w,b), u = velocity(ref,other);
    near(v.x,u.x); near(v.y,u.y); near(v.angular,u.angular);
}
void dynamics() {
    for (int sensor : {0,1}) for (int enabled : {0,1}) {
        World w, ref;
        assert(tn_physics2d_gravity(w.p,3,-12) && tn_physics2d_gravity(ref.p,3,-12));
        auto b = body(w.p,1-enabled,2,sensor), other = body(ref.p,enabled,2,sensor);
        auto anchor = body(w.p,0,0,0,4), refAnchor = body(ref.p,0,0,0,4);
        auto joint = tn_physics2d_joint(w.p,b,anchor,3,0,0,0,0,100,0,0,0);
        auto refJoint = tn_physics2d_joint(ref.p,other,refAnchor,3,0,0,0,0,100,0,0,0);
        assert(joint && refJoint);
        TnVelocity2D initial{3,2,4};
        for (auto item : {std::pair{w.p,b},std::pair{ref.p,other}}) {
            assert(tn_physics2d_set_velocity(item.first,item.second,&initial));
            assert(tn_physics2d_push(item.first,item.second,0,12,6));
            assert(tn_physics2d_push(item.first,item.second,2,5,0));
        }
        assert(tn_physics2d_freeze_rotation(w.p,b,enabled));
        // Apply identical requested velocity after resolving the new lock: a
        // formerly locked body cannot carry old spin through an unlock.
        assert(tn_physics2d_set_velocity(w.p,b,&initial) && tn_physics2d_set_velocity(ref.p,other,&initial));
        same(w.p,b,ref.p,other);
        assert(tn_physics2d_status(w.p,b) == 6); // dynamic and CCD retained
        TnQueryHit2D hit{};
        assert(tn_physics2d_ray_hit(w.p,-3,10,1,0,5,4,0,1,&hit) && hit.body == b);
        assert(!tn_physics2d_ray_hit(w.p,-3,10,1,0,5,2,0,1,&hit));
        for (int i = 0; i < 3; ++i) {
            assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
            same(w.p,b,ref.p,other);
            if (enabled) { near(pose(w.p,b).angle,0.3f); near(velocity(w.p,b).angular,0); }
            else assert(pose(w.p,b).angle > 0.3f);
        }
        assert(velocity(w.p,b).x > 3 && velocity(w.p,b).y < 2); // translation still free
        // Immediate angular impulses respect current inertia, in both directions.
        auto angular = velocity(w.p,b).angular;
        assert(tn_physics2d_push(w.p,b,3,2,0));
        if (enabled) near(velocity(w.p,b).angular,angular);
        else assert(velocity(w.p,b).angular > angular);
        // A teleport still changes angle. It does not release the lock.
        TnPose2D teleported{2,12,0.9f};
        assert(tn_physics2d_set_pose(w.p,b,&teleported) && tn_physics2d_step(w.p,dt));
        if (enabled) near(pose(w.p,b).angle,0.9f);
        assert(tn_physics2d_destroy_joint(w.p,joint) && tn_physics2d_destroy_joint(ref.p,refJoint));
    }
    // Unlocking must restore inertia and preserve queued torque (not replay old spin).
    World w; auto b = body(w.p);
    TnVelocity2D spin{2,0,4}; assert(tn_physics2d_set_velocity(w.p,b,&spin));
    assert(tn_physics2d_freeze_rotation(w.p,b,1) && tn_physics2d_step(w.p,dt));
    near(velocity(w.p,b).angular,0);
    assert(tn_physics2d_push(w.p,b,2,5,0) && tn_physics2d_freeze_rotation(w.p,b,0));
    assert(tn_physics2d_step(w.p,dt) && velocity(w.p,b).angular > 0);
    auto angular = velocity(w.p,b).angular;
    assert(tn_physics2d_step(w.p,dt) && velocity(w.p,b).angular < angular); // torque reset, damping retained
}
void sleepTargetsValidation() {
    World w, peer; auto b = body(w.p), foreign = body(peer.p);
    for (int enabled : {0,1,0}) {
        assert(tn_physics2d_freeze_rotation(w.p,b,enabled) && tn_physics2d_sleep(w.p,b,0));
        for (int invalid : {-1,2,256}) assert(!tn_physics2d_freeze_rotation(w.p,b,invalid));
        assert(!tn_physics2d_freeze_rotation(nullptr,b,enabled) && !tn_physics2d_freeze_rotation(w.p,0,enabled) &&
               !tn_physics2d_freeze_rotation(w.p,UINT32_MAX,enabled) && !tn_physics2d_freeze_rotation(w.p,foreign,enabled) &&
               !tn_physics2d_freeze_rotation(peer.p,b,enabled));
        for (int i = 0; i < 3; ++i)
            assert(tn_physics2d_freeze_rotation(w.p,b,enabled) && tn_physics2d_step(w.p,dt) && tn_physics2d_sleep(w.p,b,2));
        assert(tn_physics2d_freeze_rotation(w.p,b,1-enabled) && !tn_physics2d_sleep(w.p,b,2));
    }
    for (int motion : {0,1}) for (int enabled : {0,1}) {
        assert(tn_physics2d_motion(w.p,b,motion));
        TnPose2D target{5,7,0.8f}; auto before = pose(w.p,b);
        if (motion == 1) assert(tn_physics2d_target(w.p,b,&target));
        assert(tn_physics2d_freeze_rotation(w.p,b,1-enabled) && tn_physics2d_freeze_rotation(w.p,b,enabled));
        assert(tn_physics2d_step(w.p,dt));
        auto expected = motion == 1 ? target : before;
        near(pose(w.p,b).x,expected.x); near(pose(w.p,b).y,expected.y); near(pose(w.p,b).angle,expected.angle);
        assert(tn_physics2d_motion(w.p,b,2) && tn_physics2d_push(w.p,b,3,2,0));
        if (enabled) near(velocity(w.p,b).angular,0);
        else assert(velocity(w.p,b).angular > 0);
    }
    assert(tn_physics2d_destroy(w.p,b) && !tn_physics2d_freeze_rotation(w.p,b,1));
    auto replacement = body(w.p); assert(replacement != b && tn_physics2d_push(w.p,replacement,3,2,0));
    assert(velocity(w.p,replacement).angular > 0);
}
void events() {
    World w; auto b = body(w.p), sensor = body(w.p,0,0,1);
    assert(tn_physics2d_step(w.p,dt));
    TnPairEvent2D before[4]{}, after[4]{};
    int n = tn_physics2d_pair_events(w.p,before,4); assert(n == 1 && before[0].started);
    assert(tn_physics2d_freeze_rotation(w.p,b,1) && tn_physics2d_freeze_rotation(w.p,b,0));
    assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_refresh(w.p,1));
    assert(tn_physics2d_pair_events(w.p,after,4) == n);
    assert(before[0].a == after[0].a && before[0].b == after[0].b && after[0].started && after[0].sensor && !after[0].removed);
    assert(tn_physics2d_pair(w.p,b,sensor,1));
}
}
int main() {
    dynamics(); sleepTargetsValidation(); events();
    std::puts("D3b live-rotation-lock PASS: integration, creation equivalence, inertia, forces, sleep, targets, events, queries, worlds, validation, teardown");
}
