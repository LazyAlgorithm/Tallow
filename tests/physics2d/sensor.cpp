// Live solid/trigger edits through the engine ABI, not authored ECS conformance.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, int motion, int shape = 0, int sensor = 0, float x = 0) {
    TnPose2D p{x,0,0};
    TnBodySettings2D s{2,1,0,0,0.5f,0.25f,1,UINT32_MAX,1,1,0};
    auto b = tn_physics2d_create(w,&p,motion,shape,0.5f,0.5f,0.5f,sensor,0,0,&s);
    assert(b); return b;
}
void tick(void* w) { assert(tn_physics2d_step(w,dt)); }
std::vector<TnPairEvent2D> events(void* w) {
    int n = tn_physics2d_pair_events(w,nullptr,0); assert(n >= 0);
    std::vector<TnPairEvent2D> e(n);
    assert(tn_physics2d_pair_events(w,e.data(),n) == n); return e;
}
void query(void* w, uint32_t b, bool sensor) {
    for (int sensors = 0; sensors < 2; ++sensors) {
        const bool present = sensors || !sensor;
        TnQueryHit2D hit{};
        assert(bool(tn_physics2d_ray_hit(w,0,4,0,-1,8,1,0,sensors,&hit)) == present);
        if (present) assert(hit.body == b);
        TnPose2D p{};
        int n = tn_physics2d_query_shape(w,&p,0,1,1,0,0,0,0,1,0,sensors,&hit,1);
        assert(n == (present ? 1 : 0));
        if (present) assert(hit.body == b);
        n = tn_physics2d_query_shape(w,&p,1,0,0,0.25f,0,-1,4,1,0,sensors,&hit,1);
        assert(n == (present ? 1 : 0));
    }
}
void classification(int shape, bool refresh) {
    World w, peer;
    auto a = body(w.p,0,shape), b = body(w.p,1,shape);
    auto foreign = body(peer.p,2);
    assert(tn_physics2d_filter(w.p,b,2,UINT32_MAX));
    tick(w.p);
    assert(tn_physics2d_pair(w.p,a,b,0));
    auto e = events(w.p); assert(e.size() == 1 && e[0].started && !e[0].sensor);
    for (int sensor : {1,0,1,0}) {
        auto old = events(w.p);
        assert(tn_physics2d_sensor(w.p,a,sensor));
        query(w.p,a,sensor); // No dynamics step or contact refresh required.
        assert(events(w.p).size() == old.size());
        assert(tn_physics2d_refresh(w.p,0)); // Query refresh must not consume edits.
        if (refresh) assert(tn_physics2d_refresh(w.p,1)); else tick(w.p);
        assert(tn_physics2d_pair(w.p,a,b,sensor));
        assert(!tn_physics2d_pair(w.p,a,b,!sensor));
        e = events(w.p);
        const auto offset = refresh ? old.size() : 0;
        assert(e.size() == offset + 2);
        assert(!e[offset].started && e[offset].sensor == !sensor);
        assert(e[offset+1].started && e[offset+1].sensor == sensor);
        for (const auto& event : e) assert(event.a == a && event.b == b && !event.removed);
        assert(tn_physics2d_refresh(w.p,1) && events(w.p).size() == e.size());
        TnContact2D c[8]{};
        auto n = tn_physics2d_contacts(w.p,c,8); assert(n > 0 && n <= 8);
        for (int i = 0; i < n; ++i) assert(c[i].sensor == sensor);
    }
    assert(events(peer.p).empty());
    assert(!tn_physics2d_sensor(nullptr,a,1) && !tn_physics2d_sensor(w.p,0,1));
    assert(!tn_physics2d_sensor(w.p,foreign,1) && !tn_physics2d_sensor(w.p,a,-1));
    assert(!tn_physics2d_sensor(w.p,a,2));
    assert(tn_physics2d_destroy(w.p,a) && !tn_physics2d_sensor(w.p,a,1));
    auto replacement = body(w.p,0); assert(replacement != a);
    assert(!tn_physics2d_sensor(w.p,a,1));
}
void preservedState(int motion, int shape) {
    World w;
    auto b = body(w.p,motion,shape), a = body(w.p,2,0,0,10);
    auto j = tn_physics2d_joint(w.p,a,b,3,0,0,0,0,100,0,0,1); assert(j);
    TnVelocity2D v{3,4,2}, after{};
    if (motion == 2) {
        assert(tn_physics2d_set_velocity(w.p,b,&v));
        assert(tn_physics2d_push(w.p,b,0,120,0));
    }
    TnPose2D p{}, actual{};
    assert(tn_physics2d_pose(w.p,b,&p));
    const auto status = tn_physics2d_status(w.p,b);
    assert(tn_physics2d_sensor(w.p,b,1) && tn_physics2d_sensor(w.p,b,0));
    assert(tn_physics2d_pose(w.p,b,&actual));
    assert(p.x == actual.x && p.y == actual.y && p.angle == actual.angle);
    assert(tn_physics2d_status(w.p,b) == status);
    if (motion == 2) {
        assert(tn_physics2d_velocity(w.p,b,&after));
        assert(v.x == after.x && v.y == after.y && v.angular == after.angular);
    }
    assert(tn_physics2d_destroy_joint(w.p,j));
    tick(w.p);
    if (motion == 2) {
        assert(tn_physics2d_velocity(w.p,b,&after) && std::abs(after.x-4) < 0.001f);
        tick(w.p);
        assert(tn_physics2d_velocity(w.p,b,&after) && std::abs(after.x-4) < 0.001f);
        assert(tn_physics2d_sleep(w.p,b,0));
        for (int i = 0; i < 60; ++i)
            assert(tn_physics2d_sensor(w.p,b,0) && tn_physics2d_sleep(w.p,b,2));
        // Pending kinematic targets survive conversion, with retained mass after dynamic restoration.
        assert(tn_physics2d_motion(w.p,b,1));
        p = {5,6,0.7f}; assert(tn_physics2d_target(w.p,b,&p));
        assert(tn_physics2d_sensor(w.p,b,1)); tick(w.p);
        assert(tn_physics2d_pose(w.p,b,&actual) && std::abs(actual.x-5) < 0.001f);
        assert(tn_physics2d_motion(w.p,b,2));
        assert(tn_physics2d_sensor(w.p,b,0));
        assert(tn_physics2d_push(w.p,b,1,2,0));
        assert(tn_physics2d_velocity(w.p,b,&after) && std::abs(after.x-1) < 0.001f);
    }
}
void response() {
    World w;
    assert(tn_physics2d_gravity(w.p,0,-10));
    auto floor = tn_physics2d_body(w.p,0,-0.5f,0,0,0,10,0.5f,0,0);
    auto b = tn_physics2d_body(w.p,0,2,0,2,1,0,0,0.5f,0);
    assert(floor && b);
    for (int i = 0; i < 240; ++i) tick(w.p);
    assert(tn_physics2d_sleep(w.p,b,2) && tn_physics2d_pair(w.p,floor,b,0));
    assert(tn_physics2d_sensor(w.p,floor,1));
    for (int i = 0; i < 45; ++i) tick(w.p);
    TnPose2D p{}; assert(tn_physics2d_pose(w.p,b,&p) && p.y < -1);
    // Restore solid while separated; real collision response resumes.
    assert(tn_physics2d_sensor(w.p,floor,0));
    p = {0,2,0}; TnVelocity2D v{};
    assert(tn_physics2d_set_pose(w.p,b,&p) && tn_physics2d_set_velocity(w.p,b,&v));
    for (int i = 0; i < 240; ++i) tick(w.p);
    assert(tn_physics2d_pose(w.p,b,&p) && std::abs(p.y-0.5f) < 0.05f);
    assert(tn_physics2d_pair(w.p,floor,b,0));
}
}
int main() {
    for (int shape = 0; shape < 3; ++shape) {
        classification(shape,false); classification(shape,true);
        for (int motion = 0; motion < 3; ++motion) preservedState(motion,shape);
    }
    response();
    std::puts("D3b live-sensor PASS: classification, ordered transitions, queries, response, state, isolation, teardown");
}
