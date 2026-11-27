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
    // This pin's speculative contacts also stop the discrete head-on case.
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
int main() { assert(tn_physics2d_available()); bodySurface(); querySurface(); materialsAndCcd(); joints(); invalid(); std::puts("D3b provider surface PASS (ECS/managed/pose ownership gates separate)"); }
