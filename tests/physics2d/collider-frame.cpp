// Collider-local orientation must not change body pose, offsets or joint frames.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>
#include <initializer_list>

namespace {
constexpr float pi = 3.14159265359f;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
void near(float a, float b) { assert(std::isfinite(a) && std::abs(a-b) < 0.0003f); }
void geometry() {
    for (int shape = 0; shape < 3; ++shape) for (int sensor = 0; sensor < 2; ++sensor)
    for (int motion = 0; motion < 3; ++motion) {
        World w, other;
        TnBodySettings2D s{2,1,0,0,.5f,0,8,UINT32_MAX,1,0,0};
        TnPose2D pose{3,4,.7f};
        auto b = tn_physics2d_create_rotated(w.p,&pose,motion,shape,1,.5f,.25f,sensor,2,-1,&s,pi/2);
        assert(b);
        TnPose2D actual{}; assert(tn_physics2d_pose(w.p,b,&actual));
        near(actual.x,pose.x); near(actual.y,pose.y); near(actual.angle,pose.angle);
        for (int teleport = 0; teleport < 2; ++teleport) {
            if (teleport) { pose = {-5,7,-.3f}; assert(tn_physics2d_set_pose(w.p,b,&pose)); }
            const float cx = pose.x+2*std::cos(pose.angle)+std::sin(pose.angle);
            const float cy = pose.y+2*std::sin(pose.angle)-std::cos(pose.angle);
            // Collider-local +Y points along body -X after a quarter turn.
            const float dx = -std::cos(pose.angle), dy = -std::sin(pose.angle);
            TnQueryHit2D hit{};
            assert(tn_physics2d_ray_hit(w.p,cx+5*dx,cy+5*dy,-dx,-dy,10,8,0,1,&hit));
            assert(hit.body == b); near(hit.distance,5-(shape == 0 ? .5f : shape == 1 ? .25f : .75f));
            assert(!tn_physics2d_ray_hit(w.p,cx+5*dx,cy+5*dy,-dx,-dy,10,4,0,1,&hit));
            assert(!tn_physics2d_ray_hit(other.p,cx+5*dx,cy+5*dy,-dx,-dy,10,8,0,1,&hit));
            assert(!tn_physics2d_ray_hit(w.p,cx+5*dx,cy+5*dy,-dx,-dy,10,8,b,1,&hit));
            assert(tn_physics2d_ray_hit(w.p,cx+5*dx,cy+5*dy,-dx,-dy,10,8,0,0,&hit) == !sensor);
            TnPose2D query{cx,cy,0}; TnQueryHit2D hits[4]{};
            assert(tn_physics2d_query_shape(w.p,&query,1,0,0,.05f,0,0,0,8,0,1,hits,4) == 1 && hits[0].body == b);
            query.x -= 5;
            assert(tn_physics2d_query_shape(w.p,&query,1,0,0,.05f,1,0,10,8,0,1,hits,4) == 1 && hits[0].body == b);
            if (motion == 2) {
                // Local collider rotation must not rotate the offset again or
                // move COM: impulse at expected COM creates zero angular speed.
                TnVelocity2D zero{}; assert(tn_physics2d_set_velocity(w.p,b,&zero));
                assert(tn_physics2d_push_at_point(w.p,b,1,2,0,cx,cy));
                TnVelocity2D v{}; assert(tn_physics2d_velocity(w.p,b,&v));
                near(v.x,1); near(v.y,0); near(v.angular,0);
            }
        }
        TnDebugLine2D lines[256]{}; assert(tn_physics2d_debug_lines(w.p,1,lines,256) > 0);
        assert(tn_physics2d_destroy(w.p,b));
        assert(!tn_physics2d_pose(w.p,b,&actual));
    }
}
void errors() {
    World w;
    TnBodySettings2D s{1,1,0,0,.5f,0,1,UINT32_MAX,1,0,0}; TnPose2D p{};
    for (float angle : {std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity()})
        assert(!tn_physics2d_create_rotated(w.p,&p,2,0,1,1,1,0,0,0,&s,angle));
    assert(!tn_physics2d_create_rotated(nullptr,&p,2,0,1,1,1,0,0,0,&s,0));
    assert(!tn_physics2d_create_rotated(w.p,nullptr,2,0,1,1,1,0,0,0,&s,0));
    assert(!tn_physics2d_create_rotated(w.p,&p,2,0,1,1,1,0,0,0,nullptr,0));
    p.x = std::numeric_limits<float>::max();
    assert(!tn_physics2d_create_rotated(w.p,&p,2,0,1,1,1,0,p.x,0,&s,0));
    TnDebugLine2D lines[32]{}; assert(tn_physics2d_debug_lines(w.p,1,lines,32) == 0);
}
}
int main() { geometry(); errors(); std::puts("D3b collider-frame PASS: orientation/offset/COM, motion/sensors, queries/teleports, isolation/errors/teardown"); }
