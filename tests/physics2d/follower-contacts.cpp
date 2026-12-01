// Planar follower contact probing and sleeper wake for the shared-pose coordinator.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,-9.81f)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t platform(void* w) { return tn_physics2d_body(w,0,0,0,1,0,2.0f,0.25f,0.5f,0); }
uint32_t ball(void* w) { return tn_physics2d_body(w,0,1.2f,0,2,1,0.5f,0.5f,0.5f,0); }
void tick(void* w, int count = 1) { for (int i=0; i<count; ++i) assert(tn_physics2d_step(w,dt)); }
TnPose2D pose(void* w, uint32_t b) { TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p)); return p; }
bool peersInclude(TnContactPeer2D* peers, int count, uint32_t body) {
    for (int i=0; i<count; ++i) if (peers[i].body == body) return true;
    return false;
}
}
int main() {
    World w;
    auto board = platform(w.p);
    auto sleeper = ball(w.p);
    // A sensor overlapping the support must never report as a support peer.
    auto sensor = tn_physics2d_body(w.p,0,0,0,0,0,2.0f,0.25f,0.5f,1);
    assert(sensor);
    tick(w.p,300);
    assert(tn_physics2d_sleep(w.p,sleeper,2));
    auto rest = pose(w.p,sleeper);
    // The resting body is a nonsensor contact peer of its support, in body-id order.
    TnContactPeer2D peers[4]{};
    int n = tn_physics2d_body_contacts(w.p,board,peers,4);
    assert(n >= 1 && peersInclude(peers,n,sleeper) && !peersInclude(peers,n,sensor));
    for (int i=1; i<n; ++i) assert(peers[i-1].body < peers[i].body);
    assert(tn_physics2d_body_contacts(w.p,board,nullptr,0) == n); // count-only query
    assert(tn_physics2d_body_contacts(w.p,board,peers,1) == n);   // partial buffer reports the total
    int back = tn_physics2d_body_contacts(w.p,sleeper,peers,4);
    assert(back >= 1 && peersInclude(peers,back,board));
    assert(tn_physics2d_destroy(w.p,sensor));
    // Waking a static/kinematic handle is already satisfied and does nothing harmful.
    assert(tn_physics2d_wake(w.p,board));
    assert(tn_physics2d_sleep(w.p,sleeper,2));
    // The support moves after the solve; the refreshed narrow phase loses the pair,
    // so the coordinator must wake the peer it captured before the move.
    TnPose2D moved{10,0,0};
    assert(tn_physics2d_set_pose(w.p,board,&moved));
    assert(tn_physics2d_refresh(w.p,1));
    int after = tn_physics2d_body_contacts(w.p,board,peers,4);
    assert(!peersInclude(peers,after,sleeper));
    assert(tn_physics2d_wake(w.p,sleeper));
    assert(!tn_physics2d_sleep(w.p,sleeper,2));
    tick(w.p,30);
    assert(pose(w.p,sleeper).y < rest.y - 0.25f);
    // Invalid worlds and handles fail without touching the output.
    TnContactPeer2D untouched{123};
    assert(tn_physics2d_body_contacts(nullptr,board,&untouched,1) == -1 && untouched.body == 123);
    assert(tn_physics2d_body_contacts(w.p,0,&untouched,1) == -1 && untouched.body == 123);
    assert(tn_physics2d_body_contacts(w.p,board,nullptr,1) == -1);
    assert(tn_physics2d_body_contacts(w.p,board,&untouched,-1) == -1);
    assert(!tn_physics2d_wake(nullptr,sleeper) && !tn_physics2d_wake(w.p,0));
    {
        World foreign;
        auto elsewhere = platform(foreign.p);
        assert(tn_physics2d_body_contacts(w.p,elsewhere,&untouched,1) == -1 && untouched.body == 123);
        assert(!tn_physics2d_wake(w.p,elsewhere));
    }
    assert(tn_physics2d_destroy(w.p,sleeper));
    assert(tn_physics2d_body_contacts(w.p,sleeper,&untouched,1) == -1 && !tn_physics2d_wake(w.p,sleeper));
    {
        // The engine refreshes contacts after every solve. A body that then
        // separates from its support must not break the next solve.
        World hop;
        assert(tn_physics2d_body(hop.p,0,0,0,0,0,2.0f,0.25f,0.5f,0));
        auto box = tn_physics2d_body(hop.p,0,0.55f,0,2,0,0.3f,0.3f,0,0);
        auto refreshedTick = [&](int count) {
            for (int i=0; i<count; ++i) { tick(hop.p); assert(tn_physics2d_refresh(hop.p,1)); }
        };
        refreshedTick(60);
        const float floorY = pose(hop.p,box).y;
        for (int jump=0; jump<2; ++jump) {
            TnVelocity2D up{0,2.5f,0};
            assert(tn_physics2d_set_velocity(hop.p,box,&up));
            refreshedTick(10);
            assert(pose(hop.p,box).y > floorY + 0.15f);
            refreshedTick(80);
            assert(std::abs(pose(hop.p,box).y - floorY) < 0.02f);
        }
    }
    std::puts("D3b planar follower-contacts native RESULT PASS");
}
