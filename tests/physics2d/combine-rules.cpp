// Material rules through the engine ABI, using real contact response.
#include "tallow_physics2d.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <limits>

namespace {
constexpr float dt = 1.0f / 60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p); }
    ~World() { tn_physics2d_free(p); }
};
void tick(void* w, int n = 1) { while (n--) assert(tn_physics2d_step(w,dt)); }
TnVelocity2D velocity(void* w, uint32_t b) {
    TnVelocity2D v{}; assert(tn_physics2d_velocity(w,b,&v)); return v;
}
uint32_t box(void* w, float y, int motion, int sensor = 0) {
    TnPose2D p{0,y,0}; TnBodySettings2D s{1,1,0,0,0.2f,0.2f,1,UINT32_MAX,1,1,1};
    auto b = tn_physics2d_create(w,&p,motion,0,motion == 0 ? 100.0f : 0.5f,0.5f,0,sensor,0,0,&s);
    assert(b); return b;
}
float combined(int a, int b) {
    switch (std::max(a,b)) {
        case 0: return 0.5f;
        case 1: return 0.2f;
        case 2: return 0.16f;
        default: return 0.8f;
    }
}
void response(int ar, int br) {
    World w;
    auto a = box(w.p,0,0), b = box(w.p,1,2);
    assert(tn_physics2d_gravity(w.p,0,-10));
    assert(tn_physics2d_friction(w.p,b,0.8f));
    tick(w.p,180); assert(tn_physics2d_sleep(w.p,b,2));
    // Change a cached sleeping contact, not merely a new collider pair.
    assert(tn_physics2d_friction_combine(w.p,a,ar) && tn_physics2d_friction_combine(w.p,b,br));
    assert(tn_physics2d_restitution_combine(w.p,a,3) && tn_physics2d_restitution_combine(w.p,b,3));
    // Independent coefficient calls must retain the configured rule.
    assert(tn_physics2d_friction(w.p,b,0.7f) && tn_physics2d_friction(w.p,b,0.8f));
    TnVelocity2D v{4,0,0}; assert(tn_physics2d_set_velocity(w.p,b,&v));
    tick(w.p,12);
    const float expected = 4 - combined(ar,br) * 2;
    assert(std::abs(velocity(w.p,b).x - expected) < 0.035f);
    assert(tn_physics2d_pair(w.p,a,b,0));
    assert(tn_physics2d_pair_events(w.p,nullptr,0) == 0);
    // Reimpact under zero gravity makes outgoing/incoming speed measure e.
    assert(tn_physics2d_gravity(w.p,0,0));
    assert(tn_physics2d_restitution(w.p,b,0.8f));
    assert(tn_physics2d_restitution_combine(w.p,a,ar) && tn_physics2d_restitution_combine(w.p,b,br));
    assert(tn_physics2d_friction_combine(w.p,a,0) && tn_physics2d_friction_combine(w.p,b,0));
    assert(tn_physics2d_restitution(w.p,b,0.7f) && tn_physics2d_restitution(w.p,b,0.8f));
    TnPose2D p{0,3,0}; v = {0,-5,0};
    assert(tn_physics2d_set_pose(w.p,b,&p) && tn_physics2d_set_velocity(w.p,b,&v));
    float peak = 0;
    for (int i = 0; i < 60; ++i) { tick(w.p); peak = std::max(peak,velocity(w.p,b).y); }
    assert(std::abs(peak - 5 * combined(ar,br)) < 0.035f);
}
void sleeping() {
    World w;
    auto a = box(w.p,0,0), b = box(w.p,1,2);
    tick(w.p,180); assert(tn_physics2d_sleep(w.p,b,2));
    for (int i = 0; i < 60; ++i) {
        assert(tn_physics2d_friction_combine(w.p,a,0) && tn_physics2d_restitution_combine(w.p,b,0));
        tick(w.p); assert(tn_physics2d_sleep(w.p,b,2));
    }
    assert(tn_physics2d_friction_combine(w.p,a,3));
    assert(tn_physics2d_sleep(w.p,b,2)); // No immediate integration/wake.
    tick(w.p); assert(!tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_pair(w.p,a,b,0) && tn_physics2d_pair_events(w.p,nullptr,0) == 0);
    tick(w.p,180); assert(tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_restitution_combine(w.p,a,2));
    tick(w.p); assert(!tn_physics2d_sleep(w.p,b,2));
}
void state(int motion, int sensor) {
    World w, other;
    assert(tn_physics2d_gravity(w.p,0,0));
    auto a = box(w.p,0,0,sensor), b = box(w.p,0,motion), foreign = box(other.p,10,2);
    tick(w.p);
    const auto count = tn_physics2d_pair_events(w.p,nullptr,0);
    TnPose2D before{}, after{}; assert(tn_physics2d_pose(w.p,b,&before));
    const auto status = tn_physics2d_status(w.p,b);
    for (int rule = 0; rule < 4; ++rule) {
        assert(tn_physics2d_friction_combine(w.p,b,rule) && tn_physics2d_restitution_combine(w.p,b,rule));
        assert(tn_physics2d_status(w.p,b) == status);
        assert(tn_physics2d_pose(w.p,b,&after) && before.x == after.x && before.y == after.y && before.angle == after.angle);
        assert(tn_physics2d_pair_events(w.p,nullptr,0) == count);
    }
    for (int bad : {-1,4,5,std::numeric_limits<int>::min(),std::numeric_limits<int>::max()}) {
        assert(!tn_physics2d_friction_combine(w.p,b,bad) && !tn_physics2d_restitution_combine(w.p,b,bad));
    }
    for (auto id : {uint32_t{0},foreign}) {
        assert(!tn_physics2d_friction_combine(w.p,id,0) && !tn_physics2d_restitution_combine(w.p,id,0));
    }
    assert(!tn_physics2d_friction_combine(nullptr,b,0) && !tn_physics2d_restitution_combine(nullptr,b,0));
    TnQueryHit2D hit{};
    assert(tn_physics2d_ray_hit(w.p,0,4,0,-1,8,1,a,1,&hit) && hit.body == b);
    assert(tn_physics2d_refresh(w.p,1) && tn_physics2d_pair_events(w.p,nullptr,0) == count);
    if (motion == 2) {
        auto joint = tn_physics2d_joint(w.p,a,b,1,0,0,0,0,1,1,1,0); assert(joint);
        assert(tn_physics2d_filter(w.p,b,1,0));
        TnVelocity2D v{3,0,0}; assert(tn_physics2d_set_velocity(w.p,b,&v));
        assert(tn_physics2d_push(w.p,b,0,60,0));
        assert(tn_physics2d_friction_combine(w.p,b,1) && tn_physics2d_restitution_combine(w.p,b,2));
        assert(velocity(w.p,b).x == 3 && tn_physics2d_destroy_joint(w.p,joint));
        tick(w.p); assert(velocity(w.p,b).x > 3.99f);
    }
    assert(tn_physics2d_pair_events(other.p,nullptr,0) == 0);
    assert(tn_physics2d_destroy(w.p,b));
    auto replacement = box(w.p,10,motion); assert(replacement != b);
    assert(!tn_physics2d_friction_combine(w.p,b,0) && !tn_physics2d_restitution_combine(w.p,b,0));
}
}
int main() {
    for (int a = 0; a < 4; ++a) for (int b = 0; b < 4; ++b) response(a,b);
    sleeping();
    for (int motion = 0; motion < 3; ++motion) for (int sensor = 0; sensor < 2; ++sensor) state(motion,sensor);
    std::puts("D3b combine-rules PASS: all 16 priorities, live friction/rebound, cached sleepers, state/joints/events, isolation/errors/teardown");
}
