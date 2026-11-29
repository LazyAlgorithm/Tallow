// Live damping conformance: compare real integration with creation-time settings.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <limits>
#include <utility>

namespace {
constexpr float dt = 1.0f / 60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p); assert(tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, float linear = 0, float angular = 0, int motion = 2, int sensor = 0, float x = 0) {
    TnPose2D p{x,10,0};
    TnBodySettings2D s{2,1,linear,angular,0.5f,0,1,UINT32_MAX,1,1,0};
    auto b = tn_physics2d_create(w,&p,motion,0,0.5f,0.5f,0,sensor,0,0,&s);
    assert(b); return b;
}
TnVelocity2D velocity(void* w, uint32_t b) {
    TnVelocity2D v{}; assert(tn_physics2d_velocity(w,b,&v)); return v;
}
TnPose2D pose(void* w, uint32_t b) {
    TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p;
}
void near(float a, float b) { assert(std::isfinite(a) && std::abs(a-b) < 0.0001f); }
void sameState(void* w, uint32_t b, void* ref, uint32_t other) {
    const auto v = velocity(w,b), expected = velocity(ref,other);
    near(v.x,expected.x); near(v.y,expected.y); near(v.angular,expected.angular);
    const auto p = pose(w,b), q = pose(ref,other);
    near(p.x,q.x); near(p.y,q.y); near(p.angle,q.angle);
}
void integration() {
    // Separate worlds avoid contacts, and compare live edits with creation-time
    // coefficients across multiple solves. Each channel is edited independently.
    for (float linear : {0.0f,0.5f,8.0f,600.0f}) for (float angular : {0.0f,2.0f,600.0f}) {
        World w, ref, peer;
        auto b = body(w.p), expected = body(ref.p,linear,angular), untouched = body(peer.p);
        assert(tn_physics2d_linear_damping(w.p,b,linear));
        assert(tn_physics2d_angular_damping(w.p,b,angular));
        TnVelocity2D initial{6,-3,4};
        for (auto item : {std::pair{w.p,b},std::pair{ref.p,expected},std::pair{peer.p,untouched}})
            assert(tn_physics2d_set_velocity(item.first,item.second,&initial));
        for (int i = 0; i < 6; ++i) {
            assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt) && tn_physics2d_step(peer.p,dt));
            sameState(w.p,b,ref.p,expected);
        }
        auto v = velocity(w.p,b);
        if (linear == 0) { near(v.x,6); near(v.y,-3); } else { assert(v.x < 6 && v.y > -3); }
        if (angular == 0) near(v.angular,4); else assert(v.angular < 4);
        near(velocity(peer.p,untouched).x,6); near(velocity(peer.p,untouched).angular,4);
        assert(!tn_physics2d_linear_damping(w.p,untouched,1));
        assert(!tn_physics2d_angular_damping(peer.p,b,1));
        // Removing damping restores constant velocity, including angular motion.
        assert(tn_physics2d_linear_damping(w.p,b,0) && tn_physics2d_angular_damping(w.p,b,0));
        assert(tn_physics2d_set_velocity(w.p,b,&initial) && tn_physics2d_step(w.p,dt));
        near(velocity(w.p,b).x,6); near(velocity(w.p,b).angular,4);
    }
}
void retainedState() {
    for (int sensor : {0,1}) {
        World w, ref;
        assert(tn_physics2d_gravity(w.p,3,-12) && tn_physics2d_gravity(ref.p,3,-12));
        const auto b = body(w.p,0,0,2,sensor), expected = body(ref.p,2,4,2,sensor);
        const auto anchor = body(w.p,0,0,0,0,4), otherAnchor = body(ref.p,0,0,0,0,4);
        auto joint = tn_physics2d_joint(w.p,b,anchor,3,0,0,0,0,100,0,0,0);
        auto refJoint = tn_physics2d_joint(ref.p,expected,otherAnchor,3,0,0,0,0,100,0,0,0);
        assert(joint && refJoint);
        TnVelocity2D initial{3,2,1};
        for (auto item : {std::pair{w.p,b},std::pair{ref.p,expected}}) {
            assert(tn_physics2d_set_velocity(item.first,item.second,&initial));
            assert(tn_physics2d_push(item.first,item.second,0,12,6));
            assert(tn_physics2d_push(item.first,item.second,2,5,0));
        }
        auto before = pose(w.p,b); auto status = tn_physics2d_status(w.p,b);
        assert(tn_physics2d_linear_damping(w.p,b,2) && tn_physics2d_angular_damping(w.p,b,4));
        near(pose(w.p,b).x,before.x); near(pose(w.p,b).y,before.y); near(pose(w.p,b).angle,before.angle);
        near(velocity(w.p,b).x,3); near(velocity(w.p,b).angular,1);
        assert(tn_physics2d_status(w.p,b) == status && (status & 2));
        TnQueryHit2D hit{};
        assert(tn_physics2d_ray_hit(w.p,-3,10,1,0,5,UINT32_MAX,0,1,&hit) && hit.body == b);
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
        sameState(w.p,b,ref.p,expected); // includes retained force, torque and gravity
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
        sameState(w.p,b,ref.p,expected); // one-tick force/torque reset still holds
        assert(tn_physics2d_destroy_joint(w.p,joint) && tn_physics2d_destroy_joint(ref.p,refJoint));
    }
}
void sleepAndValidation() {
    World w;
    auto b = body(w.p,2,4);
    assert(tn_physics2d_step(w.p,dt));
    for (auto setter : {tn_physics2d_linear_damping,tn_physics2d_angular_damping}) {
        assert(tn_physics2d_sleep(w.p,b,0));
        for (float invalid : {-1.0f,std::numeric_limits<float>::quiet_NaN(),
                              std::numeric_limits<float>::infinity(),-std::numeric_limits<float>::infinity()}) {
            assert(!setter(w.p,b,invalid) && tn_physics2d_sleep(w.p,b,2));
        }
        assert(!setter(nullptr,b,1) && !setter(w.p,0,1) && !setter(w.p,UINT32_MAX,1));
        float old = setter == tn_physics2d_linear_damping ? 2 : 4;
        for (int i = 0; i < 3; ++i) {
            assert(setter(w.p,b,old) && tn_physics2d_step(w.p,dt) && tn_physics2d_sleep(w.p,b,2));
        }
        assert(setter(w.p,b,0) && !tn_physics2d_sleep(w.p,b,2));
        assert(tn_physics2d_sleep(w.p,b,0));
        assert(setter(w.p,b,-0.0f) && tn_physics2d_sleep(w.p,b,2));
    }
    assert(tn_physics2d_destroy(w.p,b));
    auto replacement = body(w.p); assert(replacement != b);
    assert(!tn_physics2d_linear_damping(w.p,b,1) && !tn_physics2d_angular_damping(w.p,b,1));
    // Rejection retains both coefficients, verified through subsequent motion.
    World ref;
    auto expected = body(ref.p,3,5);
    assert(tn_physics2d_linear_damping(w.p,replacement,3) && tn_physics2d_angular_damping(w.p,replacement,5));
    assert(!tn_physics2d_linear_damping(w.p,replacement,-1) && !tn_physics2d_angular_damping(w.p,replacement,-1));
    TnVelocity2D initial{6,-3,4};
    assert(tn_physics2d_set_velocity(w.p,replacement,&initial) && tn_physics2d_set_velocity(ref.p,expected,&initial));
    assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
    sameState(w.p,replacement,ref.p,expected);
}
void transitions() {
    for (int motion : {0,1}) for (int sensor : {0,1}) {
        World w, ref;
        auto b = body(w.p,0,0,motion,sensor), expected = body(ref.p,3,5,motion,sensor);
        TnPose2D target{5,7,0.4f};
        if (motion == 1) assert(tn_physics2d_target(w.p,b,&target) && tn_physics2d_target(ref.p,expected,&target));
        assert(tn_physics2d_linear_damping(w.p,b,3) && tn_physics2d_angular_damping(w.p,b,5));
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
        sameState(w.p,b,ref.p,expected);
        if (motion == 1) { near(pose(w.p,b).x,5); near(pose(w.p,b).angle,0.4f); }
        else near(pose(w.p,b).y,10);
        assert(tn_physics2d_motion(w.p,b,2) && tn_physics2d_motion(ref.p,expected,2));
        TnVelocity2D initial{6,-3,4};
        assert(tn_physics2d_set_velocity(w.p,b,&initial) && tn_physics2d_set_velocity(ref.p,expected,&initial));
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt));
        sameState(w.p,b,ref.p,expected);
        assert(velocity(w.p,b).x < 6 && velocity(w.p,b).angular < 4);
    }
}
void contacts() {
    World w;
    auto b = body(w.p), sensor = body(w.p,0,0,0,1);
    assert(tn_physics2d_step(w.p,dt) && tn_physics2d_pair(w.p,b,sensor,1));
    TnPairEvent2D before[4]{}, after[4]{};
    auto count = tn_physics2d_pair_events(w.p,before,4); assert(count == 1 && before[0].started);
    assert(tn_physics2d_linear_damping(w.p,b,3) && tn_physics2d_angular_damping(w.p,b,5));
    assert(tn_physics2d_pair_events(w.p,after,4) == count);
    assert(before[0].a == after[0].a && before[0].b == after[0].b &&
           before[0].started == after[0].started && before[0].sensor == after[0].sensor && before[0].removed == after[0].removed);
    for (int i = 0; i < 3; ++i) {
        assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_refresh(w.p,1));
        assert(tn_physics2d_pair(w.p,b,sensor,1) && tn_physics2d_pair_events(w.p,after,4) == count);
    }
    assert(tn_physics2d_step(w.p,dt) && tn_physics2d_pair_events(w.p,nullptr,0) == 0);
}
}
int main() {
    integration(); retainedState(); sleepAndValidation(); transitions(); contacts();
    std::puts("D3b live-damping PASS: integration, independent channels, retained state, sleep, targets, contacts, worlds, validation, teardown");
}
