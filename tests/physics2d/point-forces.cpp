// World-space point actions: numerical COM/lever-arm checks and real integration.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <limits>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, float angle = 0, int shape = 1, int sensor = 0, int motion = 2) {
    TnPose2D p{3,4,angle};
    TnBodySettings2D s{2,1,0,0,0.4f,0.2f,4,UINT32_MAX,1,1,0};
    auto id = tn_physics2d_create(w,&p,motion,shape,0.5f,1,0.5f,sensor,2,0,&s);
    assert(id); return id;
}
TnVelocity2D velocity(void* w, uint32_t id) {
    TnVelocity2D v{}; assert(tn_physics2d_velocity(w,id,&v)); return v;
}
void near(float a, float b) { assert(std::isfinite(a) && std::abs(a-b) < 0.0002f); }
void same(void* w, uint32_t a, void* other, uint32_t b) {
    TnPose2D p{}, q{}; assert(tn_physics2d_pose(w,a,&p) && tn_physics2d_pose(other,b,&q));
    near(p.x,q.x); near(p.y,q.y); near(p.angle,q.angle);
    auto v = velocity(w,a), u = velocity(other,b);
    near(v.x,u.x); near(v.y,u.y); near(v.angular,u.angular);
}
void numerical() {
    for (int op : {0,1}) for (float angle : {0.0f,1.57079632679f,0.7f}) {
        World w; auto id = body(w.p,angle);
        // Circle COM is translated by the rotated local collider offset (2,0).
        const float cx = 3+2*std::cos(angle), cy = 4+2*std::sin(angle);
        assert(tn_physics2d_push_at_point(w.p,id,op,2,0,cx,cy));
        auto v = velocity(w.p,id);
        near(v.x,op ? 1 : 0); near(v.y,0); near(v.angular,0);
        if (!op) { assert(tn_physics2d_step(w.p,dt)); v = velocity(w.p,id); near(v.x,dt); near(v.angular,0); }
    }
    for (float side : {-1.0f,1.0f}) {
        World w; auto id = body(w.p,1.57079632679f);
        // mass=2, radius=.5 => I=.25; lever (0,side), impulse (2,0).
        assert(tn_physics2d_push_at_point(w.p,id,1,2,0,3,6+side));
        auto v = velocity(w.p,id); near(v.x,1); near(v.y,0); near(v.angular,-8*side);
        // Changing mass recomputes inertia immediately, with the same COM.
        assert(tn_physics2d_mass(w.p,id,4));
        TnVelocity2D zero{}; assert(tn_physics2d_set_velocity(w.p,id,&zero));
        assert(tn_physics2d_push_at_point(w.p,id,1,2,0,3,6+side));
        v = velocity(w.p,id); near(v.x,.5f); near(v.angular,-4*side);
    }
}
void equivalence() {
    for (int shape : {0,1,2}) for (int sensor : {0,1}) for (int op : {0,1}) {
        World w, ref; auto id = body(w.p,.7f,shape,sensor), other = body(ref.p,.7f,shape,sensor);
        const float cx = 3+2*std::cos(.7f), cy = 4+2*std::sin(.7f);
        // lever (1,-2), vector (3,4): torque=1*4-(-2)*3=10.
        for (int repeat = 0; repeat < 2; ++repeat) {
            assert(tn_physics2d_push_at_point(w.p,id,op,3,4,cx+1,cy-2));
            assert(tn_physics2d_push(ref.p,other,op,3,4));
            assert(tn_physics2d_push(ref.p,other,op+2,10,0));
        }
        same(w.p,id,ref.p,other);
        for (int tick = 0; tick < 5; ++tick) {
            assert(tn_physics2d_step(w.p,dt) && tn_physics2d_step(ref.p,dt)); same(w.p,id,ref.p,other);
        }
        auto before = velocity(w.p,id);
        assert(tn_physics2d_step(w.p,dt)); auto after = velocity(w.p,id);
        near(before.x,after.x); near(before.y,after.y); near(before.angular,after.angular);
        // A teleport changes the point-to-COM lever immediately, before a solve.
        TnPose2D teleported{10,20,1.57079632679f};
        assert(tn_physics2d_set_pose(w.p,id,&teleported));
        TnVelocity2D zero{}; assert(tn_physics2d_set_velocity(w.p,id,&zero));
        assert(tn_physics2d_push_at_point(w.p,id,1,2,0,10,22));
        near(velocity(w.p,id).angular,0);
        TnQueryHit2D hit{};
        assert(tn_physics2d_ray_hit(w.p,10,25,0,-1,10,4,0,1,&hit) && hit.body == id);
        assert(tn_physics2d_destroy(w.p,id) && !tn_physics2d_push_at_point(w.p,id,op,1,2,3,4));
        auto replacement = body(w.p); assert(replacement != id && !tn_physics2d_push_at_point(w.p,id,op,1,2,3,4));
    }
}
void retainedContactsAndJoints() {
    World w; auto id = body(w.p), sensor = body(w.p,0,1,1,0);
    assert(tn_physics2d_step(w.p,dt) && tn_physics2d_pair(w.p,id,sensor,1));
    TnPairEvent2D before[2]{}, after[2]{};
    assert(tn_physics2d_pair_events(w.p,before,2) == 1);
    assert(tn_physics2d_push_at_point(w.p,id,0,2,0,5,5));
    assert(tn_physics2d_push_at_point(w.p,id,1,2,0,5,5));
    assert(tn_physics2d_pair_events(w.p,after,2) == 1 && before[0].a == after[0].a &&
           before[0].b == after[0].b && before[0].started == after[0].started && after[0].sensor);
    assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_refresh(w.p,1));
    assert(tn_physics2d_pair_events(w.p,after,2) == 1 && tn_physics2d_pair(w.p,id,sensor,1));
    auto partner = body(w.p); TnPose2D far{30,40,0};
    assert(tn_physics2d_set_pose(w.p,partner,&far));
    auto joint = tn_physics2d_joint(w.p,id,partner,1,0,0,0,0,0,0,0,0); assert(joint);
    assert(tn_physics2d_push_at_point(w.p,id,0,1,2,3,4));
    assert(tn_physics2d_push_at_point(w.p,id,1,1,2,3,4));
    assert(tn_physics2d_destroy_joint(w.p,joint));
    assert(tn_physics2d_status(w.p,id) == 6); // dynamic + configured CCD
}
void locksSleepValidation() {
    World w, peer; auto id = body(w.p), foreign = body(peer.p);
    assert(tn_physics2d_step(w.p,dt));
    for (int op : {0,1}) {
        assert(tn_physics2d_sleep(w.p,id,0));
        assert(!tn_physics2d_push_at_point(nullptr,id,op,1,2,3,4));
        for (uint32_t invalid : {0u,UINT32_MAX,foreign})
            assert(!tn_physics2d_push_at_point(w.p,invalid,op,1,2,3,4));
        for (int invalid : {-1,2,3,100}) assert(!tn_physics2d_push_at_point(w.p,id,invalid,1,2,3,4));
        for (float bad : {std::numeric_limits<float>::quiet_NaN(),std::numeric_limits<float>::infinity(),
                          -std::numeric_limits<float>::infinity()}) {
            assert(!tn_physics2d_push_at_point(w.p,id,op,bad,2,3,4));
            assert(!tn_physics2d_push_at_point(w.p,id,op,1,bad,3,4));
            assert(!tn_physics2d_push_at_point(w.p,id,op,1,2,bad,4));
            assert(!tn_physics2d_push_at_point(w.p,id,op,1,2,3,bad));
        }
        const auto max = std::numeric_limits<float>::max();
        assert(!tn_physics2d_push_at_point(w.p,id,op,max,2,3,max));
        assert(tn_physics2d_sleep(w.p,id,2));
        assert(tn_physics2d_push_at_point(w.p,id,op,2,0,5,5) && !tn_physics2d_sleep(w.p,id,2));
        if (!op) assert(tn_physics2d_step(w.p,dt));
        assert(velocity(w.p,id).angular < 0);
        TnVelocity2D zero{}; assert(tn_physics2d_set_velocity(w.p,id,&zero));
    }
    assert(tn_physics2d_freeze_rotation(w.p,id,1));
    for (int op : {0,1}) {
        assert(tn_physics2d_push_at_point(w.p,id,op,2,0,5,5));
        if (!op) assert(tn_physics2d_step(w.p,dt));
        near(velocity(w.p,id).angular,0); assert(velocity(w.p,id).x > 0);
    }
    for (int motion : {0,1}) {
        auto fixed = body(w.p,0,1,0,motion);
        for (int op : {0,1}) assert(!tn_physics2d_push_at_point(w.p,fixed,op,2,0,5,5));
        if (motion == 1) { TnPose2D target{7,8,.3f}; assert(tn_physics2d_target(w.p,fixed,&target)); }
    }
    // Queued point forces and existing events survive rejected calls and query refresh.
    World ref, clean; auto other = body(ref.p);
    auto fresh = body(clean.p);
    assert(tn_physics2d_push_at_point(clean.p,fresh,0,2,0,5,5));
    assert(tn_physics2d_push_at_point(ref.p,other,0,2,0,5,5));
    assert(!tn_physics2d_push_at_point(clean.p,fresh,4,1,1,1,1) && tn_physics2d_refresh(clean.p,0));
    assert(tn_physics2d_step(clean.p,dt) && tn_physics2d_step(ref.p,dt)); same(clean.p,fresh,ref.p,other);
}
}
int main() {
    numerical(); equivalence(); retainedContactsAndJoints(); locksSleepValidation();
    std::puts("D3b point-forces PASS: world-space COM, torque, force reset, locks, sleep, validation and teardown");
}
