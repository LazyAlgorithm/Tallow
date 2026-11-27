// Live coefficients through the engine ABI; authored materials remain pending.
#include "tallow_physics2d.h"
#include <algorithm>
#include <cassert>
#include <initializer_list>
#include <cmath>
#include <cstdio>
#include <limits>

namespace {
constexpr float dt = 1.0f / 60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p); }
    ~World() { tn_physics2d_free(p); }
};
void tick(void* w, int n = 1) { while (n--) assert(tn_physics2d_step(w,dt)); }
TnPose2D pose(void* w, uint32_t id) { TnPose2D p{}; assert(tn_physics2d_pose(w,id,&p)); return p; }
TnVelocity2D velocity(void* w, uint32_t id) { TnVelocity2D v{}; assert(tn_physics2d_velocity(w,id,&v)); return v; }
uint32_t box(void* w, float y, int motion, float hx = 0.5f, int sensor = 0) {
    TnPose2D p{0,y,0};
    TnBodySettings2D s{1,1,0,0,0,0,1,UINT32_MAX,1,0,1};
    auto id = tn_physics2d_create(w,&p,motion,0,hx,0.5f,0,sensor,0,0,&s);
    assert(id); return id;
}
void friction() {
    World w;
    auto floor = box(w.p,0,0,100), b = box(w.p,1,2);
    tick(w.p,180); assert(tn_physics2d_pair(w.p,floor,b,0));
    TnVelocity2D v{4,0,0}; assert(tn_physics2d_set_velocity(w.p,b,&v));
    tick(w.p,20); assert(velocity(w.p,b).x > 3.99f);
    const auto p = pose(w.p,b); const auto before = velocity(w.p,b);
    const auto events = tn_physics2d_pair_events(w.p,nullptr,0);
    assert(tn_physics2d_friction(w.p,floor,2) && tn_physics2d_friction(w.p,b,2));
    assert(tn_physics2d_restitution(w.p,b,0.75f) && tn_physics2d_restitution(w.p,b,0));
    // Neither setter integrates or resets momentum/contact records.
    assert(pose(w.p,b).x == p.x && pose(w.p,b).y == p.y);
    assert(velocity(w.p,b).x == before.x && velocity(w.p,b).y == before.y);
    assert(tn_physics2d_pair_events(w.p,nullptr,0) == events);
    assert(tn_physics2d_refresh(w.p,1) && tn_physics2d_refresh(w.p,0));
    tick(w.p,20); assert(std::abs(velocity(w.p,b).x) < 0.1f);
    // Clear live friction again on the same existing contact.
    assert(tn_physics2d_friction(w.p,floor,0) && tn_physics2d_friction(w.p,b,0));
    assert(tn_physics2d_set_velocity(w.p,b,&v)); tick(w.p,20);
    assert(velocity(w.p,b).x > 3.99f);
}
float rebound(float coefficient, bool rejectInvalid) {
    World w;
    auto floor = box(w.p,0,0,100), b = box(w.p,1,2);
    tick(w.p,180); assert(tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_restitution(w.p,floor,coefficient));
    assert(tn_physics2d_restitution(w.p,b,coefficient));
    // Friction updates must retain the independently configured restitution.
    assert(tn_physics2d_friction(w.p,b,2) && tn_physics2d_friction(w.p,b,0));
    if (rejectInvalid) {
        for (float bad : {-1.0f,1.01f,std::numeric_limits<float>::infinity(),
                          -std::numeric_limits<float>::infinity(),std::numeric_limits<float>::quiet_NaN()}) {
            assert(!tn_physics2d_restitution(w.p,b,bad));
            assert(!tn_physics2d_restitution(w.p,floor,bad));
        }
    }
    TnPose2D p{0,3,0}; TnVelocity2D v{0,-5,0};
    assert(tn_physics2d_set_pose(w.p,b,&p) && tn_physics2d_set_velocity(w.p,b,&v));
    float best = 0;
    for (int i = 0; i < 60; ++i) { tick(w.p); best = std::max(best,velocity(w.p,b).y); }
    return best;
}
void sleepingContact() {
    World w;
    auto floor = box(w.p,0,0,100), b = box(w.p,1,2);
    tick(w.p,180); assert(tn_physics2d_sleep(w.p,b,2));
    for (int i = 0; i < 30; ++i) {
        assert(tn_physics2d_friction(w.p,floor,0) && tn_physics2d_restitution(w.p,b,0));
        tick(w.p); assert(tn_physics2d_sleep(w.p,b,2));
    }
    assert(tn_physics2d_friction(w.p,floor,1));
    assert(tn_physics2d_sleep(w.p,b,2)); // Setter itself doesn't advance activation.
    tick(w.p);
    assert(!tn_physics2d_sleep(w.p,b,2) && tn_physics2d_pair(w.p,floor,b,0));
    assert(tn_physics2d_pair_events(w.p,nullptr,0) == 0); // No spurious recontact.
}
void stateAndErrors(int motion, int sensor) {
    World w, other;
    assert(tn_physics2d_gravity(w.p,0,0));
    auto a = box(w.p,0,0,0.5f,sensor), b = box(w.p,0,motion);
    auto foreign = box(other.p,10,2);
    uint32_t joint = motion == 2 ? tn_physics2d_joint(w.p,a,b,1,0,0,0,0,1,1,1,0) : 0;
    if (motion == 2) assert(joint);
    tick(w.p);
    const auto status = tn_physics2d_status(w.p,b);
    const auto p = pose(w.p,b);
    const auto count = tn_physics2d_pair_events(w.p,nullptr,0);
    assert(tn_physics2d_friction(w.p,b,1.5f) && tn_physics2d_restitution(w.p,b,0.75f));
    assert(tn_physics2d_status(w.p,b) == status);
    assert(pose(w.p,b).x == p.x && pose(w.p,b).y == p.y);
    assert(tn_physics2d_pair_events(w.p,nullptr,0) == count);
    for (auto id : {uint32_t{0},foreign}) {
        assert(!tn_physics2d_friction(w.p,id,1) && !tn_physics2d_restitution(w.p,id,1));
    }
    assert(!tn_physics2d_friction(nullptr,b,1) && !tn_physics2d_restitution(nullptr,b,1));
    for (float bad : {-1.0f,std::numeric_limits<float>::infinity(),
                      -std::numeric_limits<float>::infinity(),std::numeric_limits<float>::quiet_NaN()}) {
        assert(!tn_physics2d_friction(w.p,b,bad));
    }
    TnQueryHit2D hit{};
    assert(tn_physics2d_ray_hit(w.p,0,4,0,-1,8,1,a,1,&hit) && hit.body == b);
    if (joint) {
        assert(!tn_physics2d_pair(w.p,a,b,0));
        assert(tn_physics2d_freeze_rotation(w.p,b,0)); // Exercise material edits with live spin.
        TnVelocity2D v{3,4,2}; assert(tn_physics2d_set_velocity(w.p,b,&v));
        assert(tn_physics2d_push(w.p,b,0,60,0));
        assert(tn_physics2d_friction(w.p,b,0.5f) && tn_physics2d_restitution(w.p,b,0.5f));
        assert(velocity(w.p,b).x == 3 && velocity(w.p,b).angular == 2);
        assert(tn_physics2d_destroy_joint(w.p,joint));
        assert(tn_physics2d_filter(w.p,b,1,0));
        tick(w.p); assert(velocity(w.p,b).x > 3.9f); // Pending force retained.
        assert(tn_physics2d_sleep(w.p,b,0));
        for (int i = 0; i < 180; ++i) {
            assert(tn_physics2d_friction(w.p,b,0.5f) && tn_physics2d_restitution(w.p,b,0.5f));
            tick(w.p); assert(tn_physics2d_sleep(w.p,b,2));
        }
    }
    assert(tn_physics2d_pair_events(other.p,nullptr,0) == 0);
    assert(tn_physics2d_destroy(w.p,b));
    assert(!tn_physics2d_friction(w.p,b,1) && !tn_physics2d_restitution(w.p,b,1));
    auto replacement = box(w.p,10,motion); assert(replacement != b);
    assert(!tn_physics2d_friction(w.p,b,1) && !tn_physics2d_restitution(w.p,b,1));
}
}
int main() {
    friction(); sleepingContact();
    float dead = rebound(0,true), elastic = rebound(1,true);
    assert(dead < 0.1f && elastic > 5);
    for (int motion = 0; motion < 3; ++motion)
        for (int sensor = 0; sensor < 2; ++sensor) stateAndErrors(motion,sensor);
    std::printf("D3b live-materials PASS: friction replacement, rebounds %.3f/%.3f, state/joints/sleep/events, isolation/errors/teardown\n",dead,elastic);
}
