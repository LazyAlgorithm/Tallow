// Live automatic sleep policy: real settling, no-op timer and retained state.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, int allowed = 1, int motion = 2, int sensor = 0, float x = 0) {
    TnPose2D p{x,10,0.3f};
    TnBodySettings2D s{2,0.5f,0.25f,0.75f,0.4f,0.2f,4,UINT32_MAX,allowed,1,0};
    auto b = tn_physics2d_create(w,&p,motion,0,0.5f,1,0.2f,sensor,0.2f,0.1f,&s);
    assert(b); return b;
}
void tick(void* w, int count = 120) { for (int i=0; i<count; ++i) assert(tn_physics2d_step(w,dt)); }
TnVelocity2D velocity(void* w, uint32_t b) { TnVelocity2D v{}; assert(tn_physics2d_velocity(w,b,&v)); return v; }
TnPose2D pose(void* w, uint32_t b) { TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p; }
void near(float a, float b) { assert(std::abs(a-b)<0.0001f); }
void automatic() {
    World w, ref; auto b=body(w.p), other=body(ref.p,0);
    assert(tn_physics2d_allow_sleep(w.p,b,0));
    for (int i=0; i<120; ++i) {
        assert(tn_physics2d_allow_sleep(w.p,b,0)); tick(w.p,1); tick(ref.p,1);
        assert(!tn_physics2d_sleep(w.p,b,2) && !tn_physics2d_sleep(ref.p,other,2));
    }
    assert(!tn_physics2d_sleep(w.p,b,0) && !tn_physics2d_sleep(ref.p,other,0));
    assert(tn_physics2d_allow_sleep(w.p,b,1) && tn_physics2d_allow_sleep(ref.p,other,1));
    // Reapplying enabled every tick must not reset the settling timer.
    for (int i=0; i<120; ++i) {
        assert(tn_physics2d_allow_sleep(w.p,b,1)); tick(w.p,1); tick(ref.p,1);
        assert(tn_physics2d_sleep(w.p,b,2)==tn_physics2d_sleep(ref.p,other,2));
    }
    assert(tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_allow_sleep(w.p,b,1) && tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_allow_sleep(w.p,b,0) && !tn_physics2d_sleep(w.p,b,2));
    tick(w.p); assert(!tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_allow_sleep(w.p,b,1)); tick(w.p); assert(tn_physics2d_sleep(w.p,b,2));
}
void dynamics() {
    for (int enabled : {0,1}) {
        World w, ref; auto b=body(w.p,!enabled), other=body(ref.p,enabled);
        auto anchor=body(w.p,1,0,0,5), refAnchor=body(ref.p,1,0,0,5);
        auto joint=tn_physics2d_joint(w.p,b,anchor,3,0,0,0,0,100,0,0,0);
        auto refJoint=tn_physics2d_joint(ref.p,other,refAnchor,3,0,0,0,0,100,0,0,0);
        assert(joint && refJoint);
        TnVelocity2D initial{3,2,4};
        assert(tn_physics2d_set_velocity(w.p,b,&initial) && tn_physics2d_set_velocity(ref.p,other,&initial));
        assert(tn_physics2d_push(w.p,b,0,12,6) && tn_physics2d_push(ref.p,other,0,12,6));
        assert(tn_physics2d_push(w.p,b,2,5,0) && tn_physics2d_push(ref.p,other,2,5,0));
        assert(tn_physics2d_allow_sleep(w.p,b,enabled));
        near(velocity(w.p,b).angular,4); assert(tn_physics2d_status(w.p,b)==6);
        for (int i=0; i<3; ++i) {
            tick(w.p,1); tick(ref.p,1);
            auto p=pose(w.p,b), q=pose(ref.p,other); auto v=velocity(w.p,b), u=velocity(ref.p,other);
            near(p.x,q.x); near(p.y,q.y); near(p.angle,q.angle);
            near(v.x,u.x); near(v.y,u.y); near(v.angular,u.angular);
        }
        assert(tn_physics2d_destroy_joint(w.p,joint) && tn_physics2d_destroy_joint(ref.p,refJoint));
    }
    // No force/torque clearing during edits; force lasts exactly one solve.
    World w; auto b=body(w.p);
    assert(tn_physics2d_linear_damping(w.p,b,0) && tn_physics2d_angular_damping(w.p,b,0));
    assert(tn_physics2d_push(w.p,b,0,24,0) && tn_physics2d_push(w.p,b,2,4,0));
    assert(tn_physics2d_allow_sleep(w.p,b,0)); tick(w.p,1); auto v=velocity(w.p,b); near(v.x,0.2f); assert(v.angular>0);
    assert(tn_physics2d_allow_sleep(w.p,b,1)); tick(w.p,1);
    near(velocity(w.p,b).x,v.x); near(velocity(w.p,b).angular,v.angular);
}
void transitionsEventsValidation() {
    World w, ref; auto b=body(w.p), foreign=body(ref.p);
    assert(!tn_physics2d_allow_sleep(nullptr,b,0) && !tn_physics2d_allow_sleep(w.p,0,0) &&
           !tn_physics2d_allow_sleep(w.p,UINT32_MAX,0) && !tn_physics2d_allow_sleep(w.p,foreign,0) &&
           !tn_physics2d_allow_sleep(ref.p,b,0));
    tick(w.p); assert(tn_physics2d_sleep(w.p,b,2));
    assert(!tn_physics2d_allow_sleep(w.p,b,-1) && !tn_physics2d_allow_sleep(w.p,b,2) && tn_physics2d_sleep(w.p,b,2));
    for (int motion : {0,1}) for (int enabled : {0,1}) {
        assert(tn_physics2d_motion(w.p,b,motion)); auto before=pose(w.p,b); TnPose2D target{5,7,0.8f};
        if (motion==1) assert(tn_physics2d_target(w.p,b,&target));
        assert(tn_physics2d_allow_sleep(w.p,b,enabled)); tick(w.p,1);
        auto expected=motion==1 ? target : before; auto p=pose(w.p,b);
        near(p.x,expected.x); near(p.y,expected.y); near(p.angle,expected.angle);
        assert(tn_physics2d_motion(w.p,b,2)); tick(w.p);
        assert(tn_physics2d_sleep(w.p,b,2)==enabled);
        assert(tn_physics2d_sleep(w.p,b,0)==enabled);
    }
    // Ordered events and query identity survive policy changes and refresh.
    auto p=pose(w.p,b); auto sensor=body(w.p,1,0,1);
    assert(tn_physics2d_set_pose(w.p,sensor,&p)); tick(w.p,1);
    TnPairEvent2D events[4]{}; assert(tn_physics2d_pair_events(w.p,events,4)==1 && events[0].started);
    assert(tn_physics2d_allow_sleep(w.p,b,0) && tn_physics2d_allow_sleep(w.p,b,1));
    assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_refresh(w.p,1));
    assert(tn_physics2d_pair_events(w.p,events,4)==1 && events[0].started && events[0].sensor && !events[0].removed);
    assert(tn_physics2d_pair(w.p,b,sensor,1)); TnQueryHit2D hit{};
    assert(tn_physics2d_ray_hit(w.p,p.x-3,p.y,1,0,6,4,0,0,&hit) && hit.body==b);
    assert(!tn_physics2d_ray_hit(w.p,p.x-3,p.y,1,0,6,2,0,0,&hit));
    assert(tn_physics2d_destroy(w.p,b) && !tn_physics2d_allow_sleep(w.p,b,0));
    assert(body(w.p)!=b);
}
}
int main() { automatic(); dynamics(); transitionsEventsValidation(); std::puts("D3b live-sleep-policy native RESULT PASS"); }
