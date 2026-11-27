// Live mass: real impulse/force response, creation equivalence and retained state.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <limits>
#include <utility>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, float mass = 2, int motion = 2, int shape = 0, int sensor = 0, float x = 0) {
    TnPose2D p{x,10,0.3f};
    TnBodySettings2D s{mass,0.5f,0.25f,0.75f,0.4f,0.2f,4,UINT32_MAX,1,1,0};
    auto b = tn_physics2d_create(w,&p,motion,shape,0.5f,1,0.2f,sensor,0.2f,0.1f,&s);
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
    for (int shape : {0,1,2}) for (int sensor : {0,1}) for (float mass : {0.5f,5.0f}) {
        World w, ref;
        auto b = body(w.p,2,2,shape,sensor), other = body(ref.p,mass,2,shape,sensor);
        auto anchor = body(w.p,1,0,0,0,5), refAnchor = body(ref.p,1,0,0,0,5);
        auto joint = tn_physics2d_joint(w.p,b,anchor,3,0,0,0,0,100,0,0,0);
        auto refJoint = tn_physics2d_joint(ref.p,other,refAnchor,3,0,0,0,0,100,0,0,0);
        assert(joint && refJoint);
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
        assert(tn_physics2d_gravity(w.p,3,-12) && tn_physics2d_gravity(ref.p,3,-12));
        TnVelocity2D initial{3,2,4};
        for (auto item : {std::pair{w.p,b},std::pair{ref.p,other}}) {
            assert(tn_physics2d_set_velocity(item.first,item.second,&initial));
            assert(tn_physics2d_push(item.first,item.second,0,12,6));
            assert(tn_physics2d_push(item.first,item.second,2,5,0));
        }
        assert(tn_physics2d_mass(w.p,b,mass));
        same(w.p,b,ref.p,other); // Pose and velocity unchanged, queued force/torque retained.
        assert(tn_physics2d_status(w.p,b) == 6);
        auto v = velocity(w.p,b);
        // Immediate response, without an intervening integration/refresh.
        assert(tn_physics2d_push(w.p,b,1,10,0) && tn_physics2d_push(ref.p,other,1,10,0));
        near(velocity(w.p,b).x-v.x,10/mass);
        assert(tn_physics2d_push(w.p,b,3,2,0) && tn_physics2d_push(ref.p,other,3,2,0));
        same(w.p,b,ref.p,other); // Angular inertia scales, including offset collider.
        for (int i = 0; i < 3; ++i) {
            assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
            same(w.p,b,ref.p,other);
        }
        TnQueryHit2D hit{}; auto p = pose(w.p,b);
        p.x += 0.2f*std::cos(p.angle)-0.1f*std::sin(p.angle);
        p.y += 0.2f*std::sin(p.angle)+0.1f*std::cos(p.angle);
        assert(tn_physics2d_ray_hit(w.p,p.x-3,p.y,1,0,6,4,0,1,&hit) && hit.body == b);
        assert(!tn_physics2d_ray_hit(w.p,p.x-3,p.y,1,0,6,2,0,1,&hit));
        assert(tn_physics2d_destroy_joint(w.p,joint) && tn_physics2d_destroy_joint(ref.p,refJoint));
    }
    // An edit before the very first solve also affects the very first impulse.
    World w; auto b = body(w.p);
    assert(tn_physics2d_mass(w.p,b,4) && tn_physics2d_push(w.p,b,1,8,0));
    near(velocity(w.p,b).x,2);
    // Freeze remains effective after recomputation; unlocking restores new inertia.
    assert(tn_physics2d_freeze_rotation(w.p,b,1) && tn_physics2d_mass(w.p,b,8));
    assert(tn_physics2d_push(w.p,b,3,2,0)); near(velocity(w.p,b).angular,0);
    assert(tn_physics2d_freeze_rotation(w.p,b,0) && tn_physics2d_push(w.p,b,3,2,0));
    assert(velocity(w.p,b).angular > 0);
}
void sleepTargetsValidation() {
    World w, peer; auto b = body(w.p), foreign = body(peer.p);
    assert(tn_physics2d_step(w.p,dt));
    for (float mass : {0.5f,3.0f,0.5f}) {
        assert(tn_physics2d_mass(w.p,b,mass) && tn_physics2d_sleep(w.p,b,0));
        for (float invalid : {0.0f,-1.0f,std::numeric_limits<float>::infinity(),
                             -std::numeric_limits<float>::infinity(),std::numeric_limits<float>::quiet_NaN()})
            assert(!tn_physics2d_mass(w.p,b,invalid));
        assert(!tn_physics2d_mass(nullptr,b,mass) && !tn_physics2d_mass(w.p,0,mass) &&
               !tn_physics2d_mass(w.p,UINT32_MAX,mass) && !tn_physics2d_mass(w.p,foreign,mass) &&
               !tn_physics2d_mass(peer.p,b,mass) && tn_physics2d_sleep(w.p,b,2));
        for (int i = 0; i < 3; ++i)
            assert(tn_physics2d_mass(w.p,b,mass) && tn_physics2d_step(w.p,dt) && tn_physics2d_sleep(w.p,b,2));
        assert(tn_physics2d_mass(w.p,b,mass+1) && !tn_physics2d_sleep(w.p,b,2));
    }
    for (int motion : {0,1}) {
        assert(tn_physics2d_motion(w.p,b,motion));
        TnPose2D target{5,7,0.8f}; auto before = pose(w.p,b);
        if (motion == 1) assert(tn_physics2d_target(w.p,b,&target));
        assert(tn_physics2d_mass(w.p,b,4) && tn_physics2d_step(w.p,dt));
        auto expected = motion == 1 ? target : before;
        near(pose(w.p,b).x,expected.x); near(pose(w.p,b).y,expected.y); near(pose(w.p,b).angle,expected.angle);
        assert(tn_physics2d_motion(w.p,b,2) && tn_physics2d_push(w.p,b,1,8,0));
        near(velocity(w.p,b).x,2);
        assert(tn_physics2d_mass(w.p,b,2));
    }
    assert(tn_physics2d_destroy(w.p,b) && !tn_physics2d_mass(w.p,b,1));
    auto replacement = body(w.p); assert(replacement != b);
}
void eventsAndForces() {
    World w; auto b = body(w.p), sensor = body(w.p,1,0,0,1);
    assert(tn_physics2d_step(w.p,dt));
    TnPairEvent2D before[4]{}, after[4]{};
    int n = tn_physics2d_pair_events(w.p,before,4); assert(n == 1 && before[0].started);
    assert(tn_physics2d_mass(w.p,b,4) && tn_physics2d_mass(w.p,b,2));
    assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_refresh(w.p,1));
    assert(tn_physics2d_pair_events(w.p,after,4) == n);
    assert(before[0].a == after[0].a && before[0].b == after[0].b && after[0].started && after[0].sensor && !after[0].removed);
    assert(tn_physics2d_pair(w.p,b,sensor,1));
    // Isolate one-tick force/torque semantics from damping.
    assert(tn_physics2d_linear_damping(w.p,b,0) && tn_physics2d_angular_damping(w.p,b,0));
    assert(tn_physics2d_push(w.p,b,0,24,0) && tn_physics2d_push(w.p,b,2,4,0));
    assert(tn_physics2d_mass(w.p,b,4) && tn_physics2d_step(w.p,dt));
    auto v = velocity(w.p,b); near(v.x,0.1f); assert(v.angular > 0);
    assert(tn_physics2d_step(w.p,dt));
    near(velocity(w.p,b).x,v.x); near(velocity(w.p,b).angular,v.angular);
}
}
int main() {
    dynamics(); sleepTargetsValidation(); eventsAndForces();
    std::puts("D3b live-mass PASS: integration, creation equivalence, immediate impulses, inertia, forces, sleep, targets, events, queries, worlds, validation, teardown");
}
