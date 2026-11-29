// Host conformance for the additive planar provider surface. No engine/ECS claims.
#include "tallow_physics2d.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>
#include <vector>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p); }
    ~World() { tn_physics2d_free(p); }
};
TnBodySettings2D defaults() { return {1,1,0,0,0.5f,0,1,UINT32_MAX,1,0,0}; }
uint32_t body(void* w, TnPose2D p, int motion = 2, int shape = 1,
              TnBodySettings2D settings = defaults(), float hx = 0.5f, float hy = 0.5f,
              float radius = 0.25f, int sensor = 0, float cx = 0, float cy = 0) {
    auto id = tn_physics2d_create(w,&p,motion,shape,hx,hy,radius,sensor,cx,cy,&settings);
    assert(id); return id;
}
TnPose2D pose(void* w, uint32_t id) { TnPose2D p{}; assert(tn_physics2d_pose(w,id,&p)); return p; }
TnVelocity2D velocity(void* w, uint32_t id) { TnVelocity2D v{}; assert(tn_physics2d_velocity(w,id,&v)); return v; }
void tick(void* w, int count = 1) { for(int i=0;i<count;++i) assert(tn_physics2d_step(w,dt)); }
void setVelocity(void* w, uint32_t id, float x, float y, float angular = 0) {
    TnVelocity2D v{x,y,angular}; assert(tn_physics2d_set_velocity(w,id,&v));
}
void close(float a, float b, float epsilon = 0.001f) { if (std::abs(a-b) > epsilon) std::fprintf(stderr,"close actual=%g expected=%g epsilon=%g\n",a,b,epsilon); assert(std::abs(a-b) <= epsilon); }
std::vector<TnContact2D> contacts(void* w) {
    int n = tn_physics2d_contacts(w,nullptr,0); assert(n >= 0);
    std::vector<TnContact2D> out(n); assert(tn_physics2d_contacts(w,out.data(),n) == n); return out;
}
std::vector<TnPairEvent2D> events(void* w) {
    int n = tn_physics2d_pair_events(w,nullptr,0); assert(n >= 0);
    std::vector<TnPairEvent2D> out(n);
    assert(tn_physics2d_pair_events(w,out.data(),n) == n);
    for (auto e : out) assert(e.a && e.a < e.b);
    return out;
}
void pairEvents() {
    World w, peer;
    assert(tn_physics2d_gravity(w.p,0,0));
    assert(events(w.p).empty());
    auto s = defaults(); s.continuous = 1;
    auto sensor = body(w.p,{0,0,0},0,0,s,0.1f,10,0,1);
    auto fast = body(w.p,{-3,0,0},2,1,s,0,0,0.2f);
    setVelocity(w.p,fast,400,0);
    tick(w.p);
    auto swept = events(w.p);
    assert(swept.size() == 2 && swept[0].started && !swept[1].started);
    for (auto e : swept) assert(e.a == sensor && e.b == fast && e.sensor && !e.removed);
    assert(!tn_physics2d_pair(w.p,sensor,fast,1) && contacts(w.p).empty());
    // Endpoint queries and repeated post-solve refreshes must not erase a sweep
    // or manufacture duplicate transitions. Buffer reads are nonconsuming.
    for (int i=0;i<3;++i) {
        assert(tn_physics2d_refresh(w.p,0) && tn_physics2d_refresh(w.p,1));
        assert(events(w.p).size() == 2);
    }
    assert(events(peer.p).empty());
    TnPairEvent2D first{};
    assert(tn_physics2d_pair_events(w.p,&first,1) == 2 && first.started);
    assert(!tn_physics2d_step(w.p,0) && !tn_physics2d_step(w.p,NAN));
    assert(tn_physics2d_pair_events(w.p,nullptr,1) == -1);
    assert(tn_physics2d_pair_events(w.p,&first,-1) == -1 && events(w.p).size() == 2);
    // Keep the projectile's speculative contact envelope out of the follower
    // fixture; otherwise its 400 m/s prediction legitimately adds a solid pair.
    setVelocity(w.p,fast,0,0);
    TnPose2D parked{100,0,0}; assert(tn_physics2d_set_pose(w.p,fast,&parked));
    // A follower moved into and out of a sensor after solve contributes both
    // transitions to this tick, without integrating the dynamic body again.
    auto follower = body(w.p,{5,0,0},1);
    tick(w.p); assert(events(w.p).empty());
    auto before = pose(w.p,fast);
    TnPose2D target{0,0,0}; assert(tn_physics2d_set_pose(w.p,follower,&target));
    assert(tn_physics2d_refresh(w.p,1));
    auto entered = events(w.p); assert(entered.size() == 1 && entered[0].started && entered[0].sensor);
    assert(tn_physics2d_pair(w.p,sensor,follower,1));
    target.x = 5; assert(tn_physics2d_set_pose(w.p,follower,&target));
    assert(tn_physics2d_refresh(w.p,1));
    auto left = events(w.p); assert(left.size() == 2 && !left[1].started);
    close(pose(w.p,fast).x,before.x);
    assert(tn_physics2d_refresh(w.p,1) && events(w.p).size() == 2);
    tick(w.p); assert(events(w.p).empty());
    // Removal retains IDs even if the native slot is immediately reused.
    target.x = 0; assert(tn_physics2d_set_pose(w.p,follower,&target));
    assert(tn_physics2d_refresh(w.p,1));
    assert(tn_physics2d_destroy(w.p,follower));
    auto replacement = body(w.p,{5,0,0},1); assert(replacement != follower);
    assert(!tn_physics2d_refresh(w.p,1)); tick(w.p);
    auto removed = events(w.p); assert(removed.size() == 1);
    assert(removed[0].a == sensor && removed[0].b == follower && !removed[0].started && removed[0].removed);
    assert(!tn_physics2d_pose(w.p,follower,&target));
    assert(tn_physics2d_refresh(w.p,1) && events(w.p).size() == 1);
    tick(w.p); assert(events(w.p).empty());
    // Solid pairs use the same stream, independently of endpoint contact data.
    body(w.p,{20,0,0},0,0);
    auto solidFollower = body(w.p,{20,0,0},1);
    tick(w.p);
    auto solid = events(w.p); assert(solid.size() == 1 && !solid[0].sensor && solid[0].started);
    assert(!contacts(w.p).empty());
    assert(tn_physics2d_destroy(w.p,solidFollower));
    assert(tn_physics2d_refresh(w.p,1));
    auto solidExit = events(w.p); assert(solidExit.size() == 2 && solidExit[1].removed && !solidExit[1].started);
    // A solve-produced overlap can disappear during follower refresh in the
    // same tick. Preserve the solve's enter together with the refreshed exit.
    auto solvedFollower = body(w.p,{20,0,0},1);
    tick(w.p); assert(events(w.p).size() == 1 && events(w.p)[0].started);
    target = {30,0,0}; assert(tn_physics2d_set_pose(w.p,solvedFollower,&target));
    assert(tn_physics2d_refresh(w.p,1));
    auto transient = events(w.p);
    assert(transient.size() == 2 && transient[0].started && !transient[1].started && !transient[1].removed);
    assert(contacts(w.p).empty());
    // Both removed endpoints must remain identifiable until the next detect,
    // even under repeated slot reuse. No native handles escape in the events.
    World churn;
    assert(tn_physics2d_gravity(churn.p,0,0));
    for (int i=0;i<64;++i) {
        auto a = body(churn.p,{0,0,0},0,1,defaults(),0,0,1,1);
        auto b = body(churn.p,{0,0,0},2);
        tick(churn.p); assert(events(churn.p).size() == 1);
        assert(tn_physics2d_destroy(churn.p,a) && tn_physics2d_destroy(churn.p,b));
        auto fresh = body(churn.p,{10,0,0},0);
        tick(churn.p);
        auto e = events(churn.p); assert(e.size() == 1 && e[0].a == a && e[0].b == b && e[0].removed && !e[0].started);
        assert(tn_physics2d_destroy(churn.p,fresh)); tick(churn.p); assert(events(churn.p).empty());
    }
    std::puts("PASS pair events: swept sensor enter/exit, refresh preservation, follower transitions, no duplicate refresh events, removal/slot reuse, solid pairs, independent worlds, buffer/errors");
}
void bodySurface() {
    World a, b;
    assert(tn_physics2d_gravity(b.p,0,0));
    auto settings = defaults(); settings.gravityScale = 2;
    auto falling = body(a.p,{0,5,0},2,1,settings);
    auto peer = body(b.p,{0,5,0});
    tick(a.p,30); tick(b.p,30);
    close(velocity(a.p,falling).y,-9.81f,0.01f); close(pose(b.p,peer).y,5);
    // Mass makes an impulse half as effective. Force accumulates once, then clears.
    assert(tn_physics2d_gravity(a.p,0,0));
    settings.mass = 2;
    auto forced = body(a.p,{10,0,0},2,1,settings);
    assert(tn_physics2d_push(a.p,forced,1,4,0)); close(velocity(a.p,forced).x,2);
    assert(tn_physics2d_push(a.p,forced,0,120,0)); tick(a.p); close(velocity(a.p,forced).x,3);
    tick(a.p); close(velocity(a.p,forced).x,3);
    assert(tn_physics2d_push(a.p,forced,2,1,0)); tick(a.p);
    float spin = velocity(a.p,forced).angular; assert(spin > 0); tick(a.p); close(velocity(a.p,forced).angular,spin);
    assert(tn_physics2d_push(a.p,forced,3,1,0)); assert(velocity(a.p,forced).angular > spin);
    assert(tn_physics2d_sleep(a.p,forced,0)); assert(tn_physics2d_sleep(a.p,forced,2));
    assert(tn_physics2d_sleep(a.p,forced,1)); assert(!tn_physics2d_sleep(a.p,forced,2));
    assert(tn_physics2d_sleep(a.p,forced,0)); assert(tn_physics2d_push(a.p,forced,1,1,0));
    assert(!tn_physics2d_sleep(a.p,forced,2));
    // Type mutation is integrated before any full refresh can consume its flags.
    assert(tn_physics2d_motion(a.p,forced,1)); assert(!tn_physics2d_refresh(a.p,1));
    TnVelocity2D v{1,0,0};
    assert(!tn_physics2d_set_velocity(a.p,forced,&v)); assert(!tn_physics2d_push(a.p,forced,0,1,0));
    assert(!tn_physics2d_sleep(a.p,forced,0));
    TnPose2D target{12,3,0.8f}; assert(tn_physics2d_target(a.p,forced,&target));
    assert(tn_physics2d_refresh(a.p,0)); tick(a.p); close(pose(a.p,forced).x,12); close(pose(a.p,forced).angle,0.8f);
    assert(tn_physics2d_refresh(a.p,1));
    assert(tn_physics2d_motion(a.p,forced,0)); tick(a.p);
    target = {13,4,0}; assert(tn_physics2d_set_pose(a.p,forced,&target)); tick(a.p);
    close(pose(a.p,forced).y,4);
    assert(tn_physics2d_motion(a.p,forced,2)); setVelocity(a.p,forced,0,1); tick(a.p);
    assert(pose(a.p,forced).y > 4);
    // A teleport preserves velocity; a position-based kinematic target has derived velocity.
    target = {20,20,1}; auto before = velocity(a.p,forced);
    assert(tn_physics2d_set_pose(a.p,forced,&target)); close(velocity(a.p,forced).y,before.y);
    settings = defaults(); settings.freezeRotation = 1; settings.allowSleep = 0;
    auto locked = body(b.p,{20,0,0},2,0,settings);
    assert(tn_physics2d_push(b.p,locked,3,100,0)); tick(b.p,180);
    close(pose(b.p,locked).angle,0); assert(!tn_physics2d_sleep(b.p,locked,2));
    settings.linearDamping = 3; settings.angularDamping = 3;
    auto damped = body(b.p,{30,0,0},2,1,settings); setVelocity(b.p,damped,10,0); tick(b.p,60);
    assert(velocity(b.p,damped).x < 1);
    auto sleeper = body(b.p,{50,0,0}); tick(b.p,240);
    assert(tn_physics2d_sleep(b.p,sleeper,2));
    assert(tn_physics2d_push(b.p,sleeper,1,1,0)); assert(!tn_physics2d_sleep(b.p,sleeper,2));
    std::puts("PASS body surface: independent gravity, mass/forces, damping, sleep, types, targets, teleports, rotation lock");
}
void motionTransitions() {
    // Retain the same body/collider through every effective follower change.
    for (int initial=0;initial<3;++initial) {
        World w, other;
        assert(tn_physics2d_gravity(w.p,0,0));
        auto settings = defaults(); settings.mass = 2; settings.membership = 4;
        settings.mask = 0; settings.continuous = 1;
        auto id = body(w.p,{3,4,0.3f},initial,1,settings);
        for (int cycle=0;cycle<3;++cycle) {
            assert(tn_physics2d_motion(w.p,id,2));
            setVelocity(w.p,id,3,4,2);
            // Same-type calls must preserve motion, pending force and sleep.
            assert(tn_physics2d_push(w.p,id,0,120,0));
            assert(tn_physics2d_motion(w.p,id,2)); tick(w.p);
            close(velocity(w.p,id).x,4); close(velocity(w.p,id).angular,2);
            assert(tn_physics2d_sleep(w.p,id,0));
            assert(tn_physics2d_motion(w.p,id,2)); assert(tn_physics2d_sleep(w.p,id,2));
            setVelocity(w.p,id,3,4,2);
            assert(tn_physics2d_push(w.p,id,0,120,60));
            assert(tn_physics2d_push(w.p,id,2,12,0));
            const auto before = pose(w.p,id);
            assert(tn_physics2d_motion(w.p,id,1));
            close(velocity(w.p,id).x,0); close(velocity(w.p,id).y,0); close(velocity(w.p,id).angular,0);
            // Entering follower mode holds current pose, never the old target.
            tick(w.p); close(pose(w.p,id).x,before.x); close(pose(w.p,id).angle,before.angle);
            TnPose2D target{before.x+1,before.y+2,before.angle+0.2f};
            assert(tn_physics2d_target(w.p,id,&target));
            assert(tn_physics2d_motion(w.p,id,1)); tick(w.p);
            close(pose(w.p,id).x,target.x); close(pose(w.p,id).angle,target.angle);
            assert(velocity(w.p,id).x > 50); // actual derived follower velocity
            assert(tn_physics2d_motion(w.p,id,2));
            close(velocity(w.p,id).x,0); close(velocity(w.p,id).angular,0);
            tick(w.p); close(pose(w.p,id).x,target.x); close(pose(w.p,id).angle,target.angle);
            close(velocity(w.p,id).x,0); close(velocity(w.p,id).angular,0); // no latent force/torque
            assert(tn_physics2d_push(w.p,id,1,4,0)); close(velocity(w.p,id).x,2); // mass retained
            assert(tn_physics2d_motion(w.p,id,1));
            TnPose2D abandoned{100,100,2}; assert(tn_physics2d_target(w.p,id,&abandoned));
            assert(tn_physics2d_motion(w.p,id,0));
            assert(tn_physics2d_motion(w.p,id,1)); tick(w.p);
            close(pose(w.p,id).x,target.x); close(pose(w.p,id).angle,target.angle);
            // Shape/layer/CCD and original query ID survive transitions.
            TnQueryHit2D hit{};
            assert(tn_physics2d_ray_hit(w.p,target.x,target.y+2,0,-1,4,4,0,0,&hit) && hit.body == id);
            assert(!tn_physics2d_ray_hit(w.p,target.x,target.y+2,0,-1,4,2,0,0,&hit));
            assert(tn_physics2d_status(w.p,id) & 2);
            assert(!tn_physics2d_motion(other.p,id,2));
            assert(!tn_physics2d_motion(w.p,id,-1) && !tn_physics2d_motion(w.p,id,3));
        }
        assert(tn_physics2d_destroy(w.p,id) && !tn_physics2d_motion(w.p,id,2));
    }
    // A pre-existing hinge keeps its constraint and ID as the carrier changes.
    World jointWorld;
    assert(tn_physics2d_gravity(jointWorld.p,0,0));
    auto carrier = body(jointWorld.p,{0,0,0},0);
    auto bob = body(jointWorld.p,{1,0,0});
    auto joint = tn_physics2d_joint(jointWorld.p,carrier,bob,1,1,0,0,0,1,50,5,0); assert(joint);
    for (int cycle=0;cycle<3;++cycle) {
        assert(tn_physics2d_motion(jointWorld.p,carrier,1));
        TnPose2D target{float(cycle+1),0,0};
        assert(tn_physics2d_target(jointWorld.p,carrier,&target)); tick(jointWorld.p,120);
        close(pose(jointWorld.p,bob).x,target.x+1,0.02f);
        assert(tn_physics2d_motion(jointWorld.p,carrier,2)); tick(jointWorld.p);
        assert(tn_physics2d_motion(jointWorld.p,carrier,0)); tick(jointWorld.p);
    }
    assert(tn_physics2d_destroy_joint(jointWorld.p,joint));
    std::puts("PASS planar motion transitions: all initial types, repeated cycles, mass/handles/layers/CCD, cleared velocity/force/torque/targets, no-op sleep/target/force, stale/foreign IDs");
}
void querySurface() {
    World w, other;
    assert(tn_physics2d_gravity(w.p,0,0));
    auto s = defaults(); s.membership = 2; s.mask = 4;
    auto solid = body(w.p,{0,0,0},0,0,s,1,1,0.25f,0,1,0); // offset puts left edge at x=0
    s.membership = 4; s.mask = 2;
    auto sensor = body(w.p,{1,3,0},0,1,s,0,0,0.5f,1);
    auto foreign = body(other.p,{0,0,0});
    TnQueryHit2D hit{};
    assert(tn_physics2d_ray_hit(w.p,1,5,0,-1,10,2,0,0,&hit));
    assert(hit.body == solid); close(hit.distance,4); close(hit.ny,1);
    assert(tn_physics2d_ray_hit(w.p,1,5,0,-1,10,4,0,1,&hit)); assert(hit.body == sensor);
    assert(!tn_physics2d_ray_hit(w.p,1,5,0,-1,10,4,0,0,&hit) && hit.body == 0);
    assert(!tn_physics2d_ray_hit(w.p,1,5,0,-1,10,2,solid,0,&hit));
    assert(!tn_physics2d_ray_hit(w.p,1,5,0,-1,10,UINT32_MAX,foreign,0,&hit));
    TnPose2D p{1,0,0};
    assert(tn_physics2d_query_shape(w.p,&p,1,0,0,0.1f,0,0,0,2,0,1,&hit,1) == 1 && hit.body == solid);
    p = {1,5,0};
    assert(tn_physics2d_query_shape(w.p,&p,0,0.2f,0.2f,0,0,-1,10,2,0,0,&hit,1) == 1);
    assert(hit.body == solid); close(hit.distance,3.8f,0.01f); assert(hit.ny > 0.99f);
    p = {1,0,0};
    auto overlapping = body(w.p,p,2,1,s); tick(w.p);
    assert(tn_physics2d_pair(w.p,solid,overlapping,0));
    auto all = contacts(w.p); assert(!all.empty());
    assert(std::any_of(all.begin(),all.end(),[&](auto c){ return !c.sensor && ((c.a==solid && c.b==overlapping)||(c.b==solid && c.a==overlapping)); }));
    p = {1,3,0}; assert(tn_physics2d_set_pose(w.p,overlapping,&p));
    // Sensor mask needs to accept membership 4 as well to see this body's layer.
    auto sensed = body(w.p,p,2,1,defaults());
    // defaults layer 1 does not pass sensor mask 2; isolation is deliberate.
    tick(w.p); assert(!tn_physics2d_pair(w.p,sensor,sensed,1));
    assert(tn_physics2d_destroy(w.p,sensed));
    s.membership = 2; s.mask = 4;
    sensed = body(w.p,p,2,1,s); tick(w.p);
    assert(tn_physics2d_pair(w.p,sensor,sensed,1));
    all = contacts(w.p);
    assert(std::any_of(all.begin(),all.end(),[&](auto c){ return c.sensor && ((c.a==sensor && c.b==sensed)||(c.b==sensor && c.a==sensed)); }));
    assert(tn_physics2d_query_shape(w.p,&p,1,0,0,2,0,0,0,UINT32_MAX,0,1,nullptr,0) >= 2);
    s.membership = 8; s.mask = 0;
    auto queryOnly = body(w.p,{20,0,0},0,1,s);
    assert(tn_physics2d_ray_hit(w.p,20,5,0,-1,10,8,0,0,&hit) && hit.body == queryOnly);
    assert(!tn_physics2d_ray_hit(w.p,20,5,0,-1,10,0,0,0,&hit));
    int lineCount = tn_physics2d_debug_lines(w.p,1,nullptr,0); assert(lineCount > 0);
    std::vector<TnDebugLine2D> lines(lineCount);
    assert(tn_physics2d_debug_lines(w.p,1,lines.data(),lineCount) == lineCount);
    for (const auto& line : lines) assert(std::isfinite(line.ax) && std::isfinite(line.bx));
    assert(tn_physics2d_debug_lines(w.p,1,lines.data(),1) == lineCount);
    assert(tn_physics2d_debug_lines(w.p,256,lines.data(),1) == -1);
    std::puts("PASS queries/contacts/debug lines: masks, offsets, ray normals, sensor opt-in, exclude, overlap/cast, buffer sizing, dimension-local handles");
}
float bounce(float restitution) {
    World w; auto s = defaults(); s.restitution = restitution; s.friction = 0;
    body(w.p,{0,-0.5f,0},0,0,s,5,0.5f);
    auto ball = body(w.p,{0,2,0},2,1,s);
    float maxUp = 0;
    for(int i=0;i<100;++i) { tick(w.p); maxUp = std::max(maxUp,velocity(w.p,ball).y); }
    return maxUp;
}
float slide(float friction) {
    World w; auto s = defaults(); s.friction = friction; s.freezeRotation = 1;
    body(w.p,{0,-0.5f,0},0,0,s,100,0.5f);
    auto box = body(w.p,{0,0.5f,0},2,0,s); tick(w.p,30); setVelocity(w.p,box,5,0); tick(w.p,60);
    return std::abs(velocity(w.p,box).x);
}
float projectile(bool continuous) {
    World w; assert(tn_physics2d_gravity(w.p,0,0)); auto s = defaults(); s.continuous = continuous;
    body(w.p,{0,0,0},0,0,s,0.025f,5);
    auto fast = body(w.p,{-2,0,0},2,1,s,0,0,0.05f); setVelocity(w.p,fast,240,0); tick(w.p);
    assert((tn_physics2d_status(w.p,fast) & 2) == (continuous ? 2 : 0));
    return pose(w.p,fast).x;
}
void materialsAndCcd() {
    assert(bounce(0) < 0.5f); assert(bounce(1) > 4);
    assert(slide(0) > 4.9f); assert(slide(1) < 0.2f);
    auto discrete = projectile(false); auto continuous = projectile(true);
    std::fprintf(stderr,"CCD discrete=%g continuous=%g\n",discrete,continuous);
    // This pin automatically sweeps fast dynamics against fixed colliders.
    // Check actual CCD configuration and non-tunneling, without assuming discrete must tunnel.
    assert(discrete < 0); assert(continuous < 0);
    World w; auto ball = body(w.p,{0,0,0},2,2,defaults(),0,0.5f,0.25f);
    assert(ball); tick(w.p);
    TnPose2D p{}; TnQueryHit2D hit{};
    assert(tn_physics2d_query_shape(w.p,&p,2,0,0.5f,0.25f,0,0,0,UINT32_MAX,0,1,&hit,1) == 1 && hit.body == ball);
    assert(tn_physics2d_body(w.p,10,0,0,0,2,0,0.5f,0.25f,0));
    std::puts("PASS materials/CCD: friction slows slide, restitution rebounds, fast circle stops at thin wall, capsule construction");
}
void joints() {
    for(int kind=0;kind<5;++kind) {
        World w, other; auto fixed = body(w.p,{0,2,0},0);
        auto moving = body(w.p,{1,2,0}); auto foreign = body(other.p,{1,2,0});
        auto joint = tn_physics2d_joint(w.p,fixed,moving,kind,0,0,-1,0,1,50,5,0); assert(joint);
        assert(!tn_physics2d_joint(w.p,fixed,foreign,kind,0,0,0,0,1,50,5,0));
        assert(!tn_physics2d_refresh(w.p,1)); assert(tn_physics2d_refresh(w.p,0)); tick(w.p,120);
        auto p = pose(w.p,moving);
        // Fixed/hinge hold the anchor; slider permits X only; rope/spring constrain distance.
        if(kind==0) { close(p.x,1,0.02f); close(p.y,2,0.02f); }
        if(kind==1) assert(std::hypot(p.x,p.y-2) < 1.1f);
        if(kind==2) close(p.y,2,0.02f);
        if(kind==3) assert(std::hypot(p.x,p.y-2) < 2.1f);
        if(kind==4) assert(std::hypot(p.x,p.y-2) < 2.5f);
        assert(tn_physics2d_refresh(w.p,1));
        assert(!tn_physics2d_destroy_joint(other.p,joint));
        assert(tn_physics2d_destroy_joint(w.p,joint)); assert(!tn_physics2d_destroy_joint(w.p,joint));
        joint = tn_physics2d_joint(w.p,fixed,moving,kind,0,0,0,0,1,50,5,0); assert(joint);
        assert(tn_physics2d_destroy(w.p,moving)); assert(!tn_physics2d_destroy_joint(w.p,joint));
        tick(w.p);
    }
    std::puts("PASS joints: fixed/hinge/slider/rope/spring, local anchors, cross-world rejection, late insertion, remove and body teardown");
}
void jointControls() {
    static_assert(sizeof(TnJointControls2D) == 36);
    for (int kind : {1,2}) {
        World w, other;
        assert(tn_physics2d_gravity(w.p,0,0));
        auto fixed = body(w.p,{0,0,0},0);
        auto moving = body(w.p,{0,0,0});
        auto joint = tn_physics2d_joint(w.p,fixed,moving,kind,0,0,0,0,0,0,0,0); assert(joint);
        TnJointControls2D c{1,1,-0.3f,0.4f,0,2,0,20,100};
        assert(tn_physics2d_joint_controls(w.p,joint,&c) == 0);
        auto coordinate = [&]() { auto p=pose(w.p,moving); return kind==1 ? p.angle : p.x; };
        tick(w.p,120); close(coordinate(),0.4f,0.02f);
        auto p=pose(w.p,moving);
        close(p.y,0); if (kind==1) close(p.x,0); else close(p.angle,0);
        c.targetVelocity=-2;
        assert(tn_physics2d_joint_controls(w.p,joint,&c) == 0);
        tick(w.p,120); close(coordinate(),-0.3f,0.02f);
        // Invalid changes must preserve the running motor, including sleep state.
        assert(tn_physics2d_sleep(w.p,moving,0));
        assert(tn_physics2d_joint_controls(w.p,joint,nullptr) == 3);
        for (int field=0; field<7; ++field) {
            auto bad=c;
            float* values[] = {&bad.min,&bad.max,&bad.targetPosition,&bad.targetVelocity,&bad.stiffness,&bad.damping,&bad.maxForce};
            *values[field]=std::numeric_limits<float>::quiet_NaN();
            assert(tn_physics2d_joint_controls(w.p,joint,&bad) == 3);
            *values[field]=std::numeric_limits<float>::infinity();
            assert(tn_physics2d_joint_controls(w.p,joint,&bad) == 3);
        }
        for (int field=0; field<5; ++field) {
            auto bad=c;
            if (field==0) bad.min=bad.max+1;
            if (field==1) bad.stiffness=-1;
            if (field==2) bad.damping=-1;
            if (field==3) bad.maxForce=-1;
            if (field==4) bad.limitEnabled=2;
            assert(tn_physics2d_joint_controls(w.p,joint,&bad) == 3);
        }
        auto bad=c; bad.motorEnabled=-1;
        assert(tn_physics2d_joint_controls(w.p,joint,&bad) == 3);
        assert(tn_physics2d_joint_controls(other.p,joint,&c) == 1);
        assert(tn_physics2d_joint_controls(nullptr,joint,&c) == 1);
        auto partial=c; partial.min=0.2f; partial.max=0.8f; partial.targetVelocity=2; partial.damping=-1;
        assert(tn_physics2d_joint_controls(w.p,joint,&partial) == 3);
        assert(tn_physics2d_sleep(w.p,moving,2)); // invalid calls never wake
        assert(tn_physics2d_sleep(w.p,moving,1)); tick(w.p,120);
        close(coordinate(),-0.3f,0.02f); // no partial limit/motor publication
        assert(!tn_physics2d_pair(w.p,fixed,moving,0)); // retain contact exclusion
        assert(tn_physics2d_sleep(w.p,moving,0));
        // A valid edit wakes a sleeper and replaces velocity with a position motor.
        c.targetPosition=0.1f; c.targetVelocity=0; c.stiffness=50; c.damping=10;
        c.maxForce=0;
        assert(tn_physics2d_joint_controls(w.p,joint,&c) == 0);
        tick(w.p,120); close(coordinate(),-0.3f,0.02f); // zero cap prevents driving
        assert(tn_physics2d_sleep(w.p,moving,0));
        c.maxForce=100;
        assert(tn_physics2d_joint_controls(w.p,joint,&c) == 0);
        tick(w.p); assert(!tn_physics2d_sleep(w.p,moving,2));
        tick(w.p,239); close(coordinate(),0.1f,0.02f);
        // Disable limits and drive through the former bound, then disable motor.
        c.limitEnabled=0; c.stiffness=0; c.targetVelocity=2;
        assert(tn_physics2d_joint_controls(w.p,joint,&c) == 0);
        tick(w.p,30); assert(coordinate()>0.6f);
        c.motorEnabled=0;
        assert(tn_physics2d_joint_controls(w.p,joint,&c) == 0);
        setVelocity(w.p,moving,0,0,0); tick(w.p,30);
        close(velocity(w.p,moving).x,0); close(velocity(w.p,moving).angular,0);
        assert(tn_physics2d_destroy(w.p,moving));
        assert(tn_physics2d_joint_controls(w.p,joint,&c) == 1);
    }
    for (int kind : {0,3,4}) {
        World w;
        auto a=body(w.p,{0,0,0},0), b=body(w.p,{1,0,0});
        auto j=tn_physics2d_joint(w.p,a,b,kind,0,0,0,0,1,50,5,0); assert(j);
        TnJointControls2D c{};
        assert(tn_physics2d_joint_controls(w.p,j,&c) == 2);
        assert(tn_physics2d_destroy_joint(w.p,j));
        assert(tn_physics2d_joint_controls(w.p,j,&c) == 1);
    }
    std::puts("PASS joint controls: hinge/slider limits, velocity/position motors, live disable, transactional validation, wake, world isolation and teardown");
}
void sliderAxes() {
    // Independent local frames must agree in world space despite body rotation.
    for (float angle : {0.0f, 1.57079633f, 0.78539816f, -2.35619449f}) {
        World w, other; assert(tn_physics2d_gravity(w.p,0,0));
        constexpr float rotA=0.3f, rotB=-0.7f;
        const float ux=std::cos(angle), uy=std::sin(angle);
        const float bx=2+0.2f*std::cos(rotA)+0.1f*std::sin(rotB);
        const float by=3+0.2f*std::sin(rotA)-0.1f*std::cos(rotB);
        auto a=body(w.p,{2,3,rotA},0), b=body(w.p,{bx,by,rotB});
        auto j=tn_physics2d_slider(w.p,a,b,0.2f,0,0,0.1f,
            3*std::cos(angle-rotA),3*std::sin(angle-rotA),
            7*std::cos(angle-rotB),7*std::sin(angle-rotB),0); assert(j);
        TnJointControls2D c{1,1,-0.3f,0.4f,0,2,0,20,100};
        assert(tn_physics2d_joint_controls(w.p,j,&c)==0); tick(w.p,120);
        auto check=[&](float coordinate) {
            auto p=pose(w.p,b); float dx=p.x-bx, dy=p.y-by;
            close(dx*ux+dy*uy,coordinate,0.02f);
            close(-dx*uy+dy*ux,0,0.002f); close(p.angle,rotB,0.002f);
        };
        check(0.4f);
        c.targetVelocity=-2; assert(tn_physics2d_joint_controls(w.p,j,&c)==0);
        tick(w.p,120); check(-0.3f);
        c.targetVelocity=0; c.targetPosition=0.1f; c.stiffness=50; c.damping=10;
        assert(tn_physics2d_joint_controls(w.p,j,&c)==0); tick(w.p,240); check(0.1f);
        assert(!tn_physics2d_destroy_joint(other.p,j));
        assert(tn_physics2d_destroy(w.p,b)); assert(!tn_physics2d_destroy_joint(w.p,j));
    }
    // atan2 must accept extreme finite magnitudes without normalization overflow.
    for (float scale : {std::numeric_limits<float>::max(),std::numeric_limits<float>::min(),
                        std::numeric_limits<float>::denorm_min()}) {
        World w; assert(tn_physics2d_gravity(w.p,0,0));
        auto a=body(w.p,{0,0,0},0), b=body(w.p,{0,0,0});
        auto j=tn_physics2d_slider(w.p,a,b,0,0,0,0,0,scale,0,scale,0); assert(j);
        TnJointControls2D c{1,1,-0.3f,0.4f,0,2,0,20,100};
        assert(tn_physics2d_joint_controls(w.p,j,&c)==0); tick(w.p,120);
        close(pose(w.p,b).y,0.4f,0.02f); close(pose(w.p,b).x,0);
        assert(!tn_physics2d_pair(w.p,a,b,0)); // excluded even at overlapping limits
    }
    World w, other; assert(tn_physics2d_gravity(w.p,0,0));
    auto a=body(w.p,{0,0,0},0), b=body(w.p,{0,0,0}), foreign=body(other.p,{0,0,0});
    auto make=[&](float ax,float ay,float bx,float by,int collide=0) {
        return tn_physics2d_slider(w.p,a,b,0,0,0,0,ax,ay,bx,by,collide);
    };
    assert(tn_physics2d_sleep(w.p,b,0));
    assert(!make(0,0,1,0)); assert(!make(1,0,-0.0f,0)); assert(!make(1,0,1,0,2));
    for (float bad : {std::numeric_limits<float>::quiet_NaN(),std::numeric_limits<float>::infinity()}) {
        assert(!make(bad,1,1,0)); assert(!make(1,bad,1,0));
        assert(!make(1,0,bad,1)); assert(!make(1,0,1,bad));
        assert(!tn_physics2d_slider(w.p,a,b,bad,0,0,0,1,0,1,0,0));
        assert(!tn_physics2d_slider(w.p,a,b,0,0,0,bad,1,0,1,0,0));
    }
    assert(!tn_physics2d_slider(nullptr,a,b,0,0,0,0,1,0,1,0,0));
    assert(!tn_physics2d_slider(w.p,a,foreign,0,0,0,0,1,0,1,0,0));
    assert(!tn_physics2d_slider(w.p,a,a,0,0,0,0,1,0,1,0,0));
    assert(tn_physics2d_sleep(w.p,b,2));
    assert(tn_physics2d_debug_lines(w.p,8,nullptr,0)==0); // no partially inserted joint
    auto j=make(0,1,0,1,1); assert(j); tick(w.p);
    assert(tn_physics2d_pair(w.p,a,b,0)); // explicit collision-enabled slider
    assert(tn_physics2d_destroy_joint(w.p,j));
    assert(tn_physics2d_destroy(w.p,b)); assert(!make(0,1,0,1));
    std::puts("PASS slider axes: rotated local frames/anchors, signed travel, diagonal/reversed axes, motors/limits, extreme magnitudes, validation, contact policy and teardown");
}
void invalid() {
    World w;
    auto settings = defaults(); TnPose2D p{}; const float nan = std::numeric_limits<float>::quiet_NaN();
    settings.mass = nan;
    assert(!tn_physics2d_create(w.p,&p,2,0,1,1,1,0,0,0,&settings));
    settings = defaults(); settings.restitution = 2;
    assert(!tn_physics2d_create(w.p,&p,2,0,1,1,1,0,0,0,&settings));
    settings = defaults();
    assert(!tn_physics2d_create(w.p,&p,2,2,1,-1,1,0,0,0,&settings));
    assert(!tn_physics2d_create(w.p,&p,2,0,1,1,1,0,nan,0,&settings));
    auto id = body(w.p,p);
    assert(!tn_physics2d_motion(w.p,id,3)); assert(!tn_physics2d_push(w.p,id,4,0,0));
    assert(!tn_physics2d_push(w.p,id,0,nan,0)); assert(!tn_physics2d_velocity(w.p,id,nullptr));
    TnVelocity2D v{nan,0,0}; assert(!tn_physics2d_set_velocity(w.p,id,&v));
    assert(!tn_physics2d_target(w.p,id,&p));
    assert(tn_physics2d_query_shape(w.p,&p,0,-1,1,1,0,0,0,UINT32_MAX,0,1,nullptr,0) == -1);
    assert(tn_physics2d_contacts(w.p,nullptr,1) == -1);
    assert(!tn_physics2d_joint(w.p,id,id,0,0,0,0,0,1,1,1,0));
    assert(tn_physics2d_destroy(w.p,id));
    assert(!tn_physics2d_velocity(w.p,id,&v)); close(v.x,0);
    std::puts("PASS invalid settings, operations, stale handles and output initialization");
}
}
int main() { assert(tn_physics2d_available()); bodySurface(); motionTransitions(); querySurface(); pairEvents(); materialsAndCcd(); joints(); jointControls(); sliderAxes(); invalid(); std::puts("D3b provider surface PASS (ECS/managed/pose ownership gates separate)"); }
