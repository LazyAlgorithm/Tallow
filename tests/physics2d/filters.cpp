// Live filtering through the engine ABI; no authored component claims.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

namespace {
constexpr float dt = 1.0f / 60;
constexpr uint32_t high = uint32_t{1} << 31;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p); assert(tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, float x, int motion, int sensor = 0) {
    auto id = tn_physics2d_body(w,x,0,0,motion,0,0.5f,0.5f,0,sensor);
    assert(id); return id;
}
void tick(void* w, int count = 1) { while (count--) assert(tn_physics2d_step(w,dt)); }
TnPose2D pose(void* w, uint32_t id) { TnPose2D p{}; assert(tn_physics2d_pose(w,id,&p)); return p; }
std::vector<TnPairEvent2D> events(void* w) {
    int n = tn_physics2d_pair_events(w,nullptr,0); assert(n >= 0);
    std::vector<TnPairEvent2D> out(n);
    assert(tn_physics2d_pair_events(w,out.data(),n) == n); return out;
}
void query(void* w, uint32_t id, uint32_t mask, bool present) {
    TnQueryHit2D hit{};
    assert(bool(tn_physics2d_ray_hit(w,0,4,0,-1,8,mask,0,1,&hit)) == present);
    if (present) assert(hit.body == id);
    TnPose2D p{};
    TnQueryHit2D hits[4]{};
    const int n = tn_physics2d_query_shape(w,&p,0,1,1,0,0,0,0,mask,0,1,hits,4);
    assert(n == (present ? 1 : 0));
    if (present) assert(hits[0].body == id);
}
void transitions(int sensor) {
    World w, other;
    // Static/kinematic pairs don't separate during solve, isolating filter edits.
    auto a = body(w.p,0,0,sensor), b = body(w.p,0,1);
    auto foreign = body(other.p,0,2);
    assert(tn_physics2d_filter(w.p,a,high,2));
    assert(tn_physics2d_filter(w.p,b,2,high));
    tick(w.p);
    assert(tn_physics2d_pair(w.p,a,b,sensor));
    auto first = events(w.p); assert(first.size() == 1 && first[0].started);
    const auto before = pose(w.p,b);
    // One-sided refusal is sufficient; edits themselves do not publish events.
    assert(tn_physics2d_filter(w.p,a,high,0));
    assert(events(w.p).size() == 1);
    assert(tn_physics2d_refresh(w.p,1));
    auto stopped = events(w.p); assert(stopped.size() == 2 && !stopped.back().started);
    assert(stopped.back().sensor == sensor && !stopped.back().removed);
    assert(!tn_physics2d_pair(w.p,a,b,sensor));
    assert(tn_physics2d_refresh(w.p,1) && events(w.p).size() == 2);
    query(w.p,a,high,true); // Physical mask zero remains queryable.
    query(w.p,a,1,false);
    // Membership updates reach queries before a dynamics step.
    assert(tn_physics2d_filter(w.p,a,4,0));
    query(w.p,a,high,false); query(w.p,a,4,true);
    assert(tn_physics2d_filter(w.p,a,high,2));
    assert(tn_physics2d_refresh(w.p,1) && tn_physics2d_pair(w.p,a,b,sensor));
    auto reentered = events(w.p); assert(reentered.size() == 3 && reentered.back().started);
    assert(reentered.back().a == a && reentered.back().b == b);
    assert(pose(w.p,b).x == before.x && pose(w.p,b).y == before.y);
    assert(events(other.p).empty());
    assert(!tn_physics2d_filter(nullptr,a,1,1));
    assert(!tn_physics2d_filter(w.p,foreign,1,1));
    assert(!tn_physics2d_filter(w.p,0,1,1));
    assert(events(w.p).size() == 3);
    tick(w.p); assert(events(w.p).empty());
    // Query refresh between edit and solve must not consume filter changes.
    assert(tn_physics2d_filter(w.p,b,0,UINT32_MAX));
    assert(tn_physics2d_refresh(w.p,0)); tick(w.p);
    assert(!tn_physics2d_pair(w.p,a,b,sensor));
    assert(events(w.p).size() == 1 && !events(w.p)[0].started);
    assert(tn_physics2d_destroy(w.p,b));
    assert(!tn_physics2d_filter(w.p,b,1,1));
    auto replacement = body(w.p,0,1); assert(replacement != b);
    assert(!tn_physics2d_filter(w.p,b,1,1));
}
void stateAndJoints() {
    World w;
    auto a = body(w.p,0,0), b = body(w.p,0,2);
    auto j = tn_physics2d_joint(w.p,a,b,1,0,0,0,0,1,1,1,0); assert(j);
    assert(tn_physics2d_filter(w.p,b,high,UINT32_MAX));
    tick(w.p); assert(!tn_physics2d_pair(w.p,a,b,0)); // Joint exclusion survives.
    TnVelocity2D v{3,4,2}, after{};
    assert(tn_physics2d_set_velocity(w.p,b,&v));
    assert(tn_physics2d_push(w.p,b,0,60,0));
    auto p = pose(w.p,b);
    assert(tn_physics2d_filter(w.p,b,2,0));
    assert(tn_physics2d_velocity(w.p,b,&after));
    assert(after.x == v.x && after.y == v.y && after.angular == v.angular);
    assert(pose(w.p,b).x == p.x && pose(w.p,b).y == p.y);
    assert(tn_physics2d_destroy_joint(w.p,j)); // Original handle is still live.
    tick(w.p); assert(tn_physics2d_velocity(w.p,b,&after) && after.x > 3.9f); // Force retained.
    assert(tn_physics2d_sleep(w.p,b,0));
    assert(tn_physics2d_filter(w.p,b,2,0));
    assert(tn_physics2d_sleep(w.p,b,2));
    tick(w.p); assert(tn_physics2d_sleep(w.p,b,2)); // Same value is a true no-op.
}
void sleepingSupport() {
    World w;
    assert(tn_physics2d_gravity(w.p,0,-9.81f));
    auto support = body(w.p,0,0), b = body(w.p,0,2);
    TnPose2D p{0,1,0}; assert(tn_physics2d_set_pose(w.p,b,&p));
    tick(w.p,360);
    assert(tn_physics2d_sleep(w.p,b,2));
    p = pose(w.p,b);
    assert(tn_physics2d_filter(w.p,support,1,0));
    // Provider change tracking must wake the old contact peer when support is lost.
    tick(w.p,30);
    assert(!tn_physics2d_sleep(w.p,b,2) && pose(w.p,b).y < p.y - 0.5f);
}
}
int main() {
    transitions(0); transitions(1); stateAndJoints(); sleepingSupport();
    std::puts("D3b live-filters PASS: solid/sensor transitions, queries, sleep, retained state/joints, invalid handles and world isolation");
}
