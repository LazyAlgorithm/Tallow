// Bodies without a collider: dynamics, own mass, no contacts or queries, added
// colliders, joints, motion types and validation.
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
    World() { assert(p && tn_physics2d_gravity(p,0,-10)); }
    ~World() { tn_physics2d_free(p); }
};
TnBodySettings2D settings(float mass) { return {mass,1,0,0,0.5f,0,1,UINT32_MAX,0,0,0}; }
uint32_t empty(void* w, float x, float y, int motion = 2, float mass = 3) {
    TnPose2D p{x,y,0}; auto s = settings(mass);
    auto b = tn_physics2d_create_empty(w,&p,motion,&s);
    assert(b); return b;
}
TnPose2D pose(void* w, uint32_t b) { TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p; }
TnVelocity2D velocity(void* w, uint32_t b) { TnVelocity2D v{}; assert(tn_physics2d_velocity(w,b,&v)); return v; }
void near(float a, float b, float tolerance = 0.001f) { assert(std::isfinite(a) && std::abs(a-b) < tolerance); }
float response(void* w, uint32_t b) { // x velocity gained from a 6 Ns impulse
    const auto before = velocity(w,b).x;
    assert(tn_physics2d_push(w,b,1,6,0));
    return velocity(w,b).x-before;
}
void alone() {
    World w;
    TnPose2D floorPose{0,0,0}; auto s = settings(1);
    auto floor = tn_physics2d_create(w.p,&floorPose,0,0,10,0.5f,0,0,0,0,&s);
    auto b = empty(w.p,0,0);
    assert(floor && tn_physics2d_collider_count(w.p,b) == 1 && tn_physics2d_status(w.p,b) >= 0 &&
           (tn_physics2d_status(w.p,b) & 4));
    TnQueryHit2D hit{};
    assert(tn_physics2d_ray_hit(w.p,0,5,0,-1,10,UINT32_MAX,0,1,&hit) && hit.body == floor);
    assert(!tn_physics2d_ray_hit(w.p,0,5,0,-1,10,UINT32_MAX,floor,1,&hit));
    // Starting inside the floor, it falls straight through.
    for (int i = 0; i < 60; ++i) assert(tn_physics2d_step(w.p,dt));
    assert(pose(w.p,b).y < -4);
    near(velocity(w.p,b).y,-10,0.01f); near(pose(w.p,b).x,0);
    TnPairEvent2D events[4]; TnContactPeer2D peers[4];
    assert(tn_physics2d_pair_events(w.p,events,4) == 0 && tn_physics2d_body_contacts(w.p,b,peers,4) == 0 &&
           tn_physics2d_body_contacts(w.p,floor,peers,4) == 0);
    near(response(w.p,b),2);
    assert(tn_physics2d_mass(w.p,b,6)); near(response(w.p,b),1);
    assert(!tn_physics2d_mass(w.p,b,0) && !tn_physics2d_mass(w.p,b,-1));
    near(response(w.p,b),1);
    assert(tn_physics2d_push(w.p,b,3,1.5f,0)); near(velocity(w.p,b).angular,2); // 0.125 * 6 kg
    assert(tn_physics2d_destroy(w.p,b) && tn_physics2d_status(w.p,b) < 0);
}
void composed() {
    World w;
    TnPose2D floorPose{0,0,0}; auto s = settings(1);
    assert(tn_physics2d_create(w.p,&floorPose,0,0,10,0.5f,0,0,0,0,&s));
    auto b = empty(w.p,0,3);
    TnColliderSettings2D child{3,0.5f,0,1,UINT32_MAX};
    assert(tn_physics2d_add_collider(w.p,b,0,0.5f,0.5f,0,0,0,0,0,&child) == 1 &&
           tn_physics2d_collider_count(w.p,b) == 2);
    near(response(w.p,b),1); // 3 kg body + 3 kg collider
    assert(tn_physics2d_mass(w.p,b,9)); near(response(w.p,b),0.5f);
    const TnVelocity2D rest{0,0,0}; assert(tn_physics2d_set_velocity(w.p,b,&rest));
    for (int i = 0; i < 120; ++i) assert(tn_physics2d_step(w.p,dt));
    near(pose(w.p,b).y,1,0.02f); // the added collider lands on the floor
}
void jointsAndMotion() {
    World w;
    auto anchor = empty(w.p,0,0,0), bob = empty(w.p,2,0);
    auto joint = tn_physics2d_joint(w.p,anchor,bob,3,0,0,0,0,2,0,0,0);
    assert(joint);
    for (int i = 0; i < 120; ++i) assert(tn_physics2d_step(w.p,dt));
    auto p = pose(w.p,bob);
    near(std::hypot(p.x,p.y),2,0.05f); assert(p.y < -0.5f);
    near(pose(w.p,anchor).y,0);
    auto platform = empty(w.p,5,5,1);
    TnPose2D target{6,7,0.5f};
    assert(tn_physics2d_target(w.p,platform,&target) && tn_physics2d_step(w.p,dt));
    near(pose(w.p,platform).x,6); near(pose(w.p,platform).y,7); near(pose(w.p,platform).angle,0.5f);
    // A static or kinematic body keeps its mass for a later dynamic transition.
    assert(tn_physics2d_mass(w.p,platform,6) && tn_physics2d_motion(w.p,platform,2));
    near(response(w.p,platform),1);
}
void validation() {
    World w; TnPose2D p{0,0,0}; auto s = settings(1);
    assert(!tn_physics2d_create_empty(nullptr,&p,2,&s) && !tn_physics2d_create_empty(w.p,nullptr,2,&s) &&
           !tn_physics2d_create_empty(w.p,&p,2,nullptr) && !tn_physics2d_create_empty(w.p,&p,3,&s));
    for (float mass : {0.0f,-1.0f,std::numeric_limits<float>::infinity(),std::numeric_limits<float>::quiet_NaN()}) {
        s.mass = mass; assert(!tn_physics2d_create_empty(w.p,&p,2,&s));
    }
}
}
int main() {
    alone(); composed(); jointsAndMotion(); validation();
    std::puts("D3b colliderless PASS: dynamics, own mass, no contacts/queries, added colliders, joints, motion, validation");
}
