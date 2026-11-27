// Live per-body gravity changes, independent of authored components/coordinator.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <limits>

namespace {
constexpr float dt = 1.0f / 60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p); assert(tn_physics2d_gravity(p,0,-12)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, int motion = 2, int sensor = 0, float x = 0) {
    TnPose2D p{x,10,0};
    TnBodySettings2D s{2,1,0,0,0.5f,0,1,UINT32_MAX,1,1,0};
    auto b = tn_physics2d_create(w,&p,motion,0,0.5f,0.5f,0,sensor,0,0,&s);
    assert(b); return b;
}
TnVelocity2D velocity(void* w, uint32_t b) {
    TnVelocity2D v{}; assert(tn_physics2d_velocity(w,b,&v)); return v;
}
TnPose2D pose(void* w, uint32_t b) {
    TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p;
}
void near(float a, float b) { assert(std::abs(a-b) < 0.0001f); }
void acceleration() {
    World w, peer;
    const auto b = body(w.p), other = body(peer.p);
    TnVelocity2D initial{3,2,1};
    for (float scale : {0.0f,2.0f,-1.0f,0.5f,1.0f}) {
        assert(tn_physics2d_set_velocity(w.p,b,&initial));
        const auto p = pose(w.p,b);
        assert(tn_physics2d_gravity_scale(w.p,b,scale));
        near(pose(w.p,b).y,p.y); near(velocity(w.p,b).y,initial.y);
        assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_step(w.p,dt));
        const auto v = velocity(w.p,b);
        near(v.x,3); near(v.y,2-12*scale*dt); near(v.angular,1);
    }
    assert(tn_physics2d_step(peer.p,dt)); near(velocity(peer.p,other).y,-12*dt);
    assert(!tn_physics2d_gravity_scale(w.p,other,4));
    assert(!tn_physics2d_gravity_scale(peer.p,b,4));
    // World gravity stays independent of each body's multiplier.
    assert(tn_physics2d_gravity(w.p,6,-4));
    assert(tn_physics2d_gravity_scale(w.p,b,-2));
    initial = {}; assert(tn_physics2d_set_velocity(w.p,b,&initial));
    assert(tn_physics2d_step(w.p,dt));
    near(velocity(w.p,b).x,-12*dt); near(velocity(w.p,b).y,8*dt);
}
void sleepAndValidation() {
    World w;
    const auto b = body(w.p);
    assert(tn_physics2d_step(w.p,dt) && tn_physics2d_sleep(w.p,b,0));
    for (float scale : {std::numeric_limits<float>::quiet_NaN(),
                        std::numeric_limits<float>::infinity(),
                        -std::numeric_limits<float>::infinity()}) {
        assert(!tn_physics2d_gravity_scale(w.p,b,scale));
        assert(tn_physics2d_sleep(w.p,b,2));
    }
    assert(!tn_physics2d_gravity_scale(nullptr,b,1));
    assert(!tn_physics2d_gravity_scale(w.p,0,1));
    assert(!tn_physics2d_gravity_scale(w.p,UINT32_MAX,1));
    for (int n = 0; n < 3; ++n) {
        assert(tn_physics2d_gravity_scale(w.p,b,1));
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_sleep(w.p,b,2));
    }
    assert(tn_physics2d_gravity_scale(w.p,b,-1) && !tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_step(w.p,dt)); near(velocity(w.p,b).y,12*dt);
    assert(tn_physics2d_sleep(w.p,b,0));
    assert(tn_physics2d_gravity_scale(w.p,b,0) && !tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_step(w.p,dt)); near(velocity(w.p,b).y,0);
    assert(tn_physics2d_sleep(w.p,b,0));
    assert(tn_physics2d_gravity_scale(w.p,b,-0.0f) && tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_destroy(w.p,b) && !tn_physics2d_gravity_scale(w.p,b,1));
    auto replacement = body(w.p);
    assert(replacement != b && !tn_physics2d_gravity_scale(w.p,b,1));
}
void retainedState() {
    World w;
    auto b = body(w.p), anchor = body(w.p,0,0,4);
    auto joint = tn_physics2d_joint(w.p,b,anchor,3,0,0,0,0,100,0,0,0);
    assert(joint);
    TnVelocity2D v{3,2,1}; assert(tn_physics2d_set_velocity(w.p,b,&v));
    assert(tn_physics2d_push(w.p,b,0,12,6));
    const auto p = pose(w.p,b); const auto status = tn_physics2d_status(w.p,b);
    assert(tn_physics2d_gravity_scale(w.p,b,0));
    assert(tn_physics2d_status(w.p,b) == status);
    near(pose(w.p,b).x,p.x); near(pose(w.p,b).angle,p.angle);
    near(velocity(w.p,b).x,v.x); near(velocity(w.p,b).angular,v.angular);
    TnQueryHit2D hit{};
    assert(tn_physics2d_ray_hit(w.p,-3,10,1,0,5,UINT32_MAX,0,1,&hit) && hit.body == b);
    assert(tn_physics2d_step(w.p,dt));
    near(velocity(w.p,b).x,3+6*dt); near(velocity(w.p,b).y,2+3*dt);
    assert(tn_physics2d_destroy_joint(w.p,joint));
    // A pending position-based kinematic target survives the setter.
    assert(tn_physics2d_motion(w.p,b,1));
    TnPose2D target{5,7,0.4f}; assert(tn_physics2d_target(w.p,b,&target));
    assert(tn_physics2d_gravity_scale(w.p,b,-3));
    assert(tn_physics2d_step(w.p,dt));
    near(pose(w.p,b).x,target.x); near(pose(w.p,b).y,target.y); near(pose(w.p,b).angle,target.angle);
    assert(tn_physics2d_motion(w.p,b,2) && tn_physics2d_step(w.p,dt));
    near(velocity(w.p,b).y,36*dt);
    // Stored setting also survives a fixed-to-dynamic transition, including sensors.
    for (int sensor : {0,1}) {
        auto fixed = body(w.p,0,sensor,20+sensor*3);
        assert(tn_physics2d_gravity_scale(w.p,fixed,2));
        assert(tn_physics2d_step(w.p,dt)); near(pose(w.p,fixed).y,10);
        assert(tn_physics2d_motion(w.p,fixed,2) && tn_physics2d_step(w.p,dt));
        near(velocity(w.p,fixed).y,-24*dt);
    }
}
void contacts() {
    World w;
    auto b = body(w.p), sensor = body(w.p,0,1);
    assert(tn_physics2d_step(w.p,dt) && tn_physics2d_pair(w.p,b,sensor,1));
    TnPairEvent2D before[4]{}, after[4]{};
    auto count = tn_physics2d_pair_events(w.p,before,4); assert(count == 1 && before[0].started);
    assert(tn_physics2d_gravity_scale(w.p,b,0));
    assert(tn_physics2d_pair_events(w.p,after,4) == count);
    assert(before[0].a == after[0].a && before[0].b == after[0].b && after[0].started);
    assert(tn_physics2d_refresh(w.p,1) && tn_physics2d_pair(w.p,b,sensor,1));
    assert(tn_physics2d_pair_events(w.p,after,4) == count);
    assert(tn_physics2d_step(w.p,dt) && tn_physics2d_pair_events(w.p,nullptr,0) == 0);
}
}
int main() {
    acceleration(); sleepAndValidation(); retainedState(); contacts();
    std::puts("D3b live-gravity-scale PASS: acceleration, sleep, state, contacts, worlds, validation, teardown");
}
