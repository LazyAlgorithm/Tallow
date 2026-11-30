// D5d polygon (convex hull) and edge-chain colliders through the engine ABI.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World(float gy = -9.81f) { assert(p && tn_physics2d_gravity(p,0,gy)); }
    ~World() { tn_physics2d_free(p); }
};
TnBodySettings2D bodySettings() { return TnBodySettings2D{1,1,0,0,0.5f,0,1,UINT32_MAX,1,0,0}; }
// A V-shaped static floor chain: (-4,1) -> (0,0) -> (4,1).
const float chain[] = {-4,1, 0,0, 4,1};
// A triangle whose hull is centred near the origin, with one interior point the hull drops.
const float tri[] = {-0.5f,-0.4f, 0.5f,-0.4f, 0,0.5f, 0,0};

void settle(void* w, uint32_t b, float expectX, float minY, float maxY) {
    for (int i = 0; i < 240; ++i) assert(tn_physics2d_step(w,dt));
    TnPose2D p{}; assert(tn_physics2d_pose(w,b,&p));
    assert(std::isfinite(p.x) && std::isfinite(p.y) && std::isfinite(p.angle));
    std::printf("settled x=%.4f y=%.4f angle=%.4f\n",p.x,p.y,p.angle);
    assert(std::fabs(p.x - expectX) < 0.25f && p.y > minY && p.y < maxY);
}
}

int main() {
    // A dynamic convex polygon falls onto a static edge chain and rests in the V.
    {
        World w;
        TnPose2D floorPose{0,0,0}; auto s = bodySettings();
        auto floor = tn_physics2d_create_polygon(w.p,&floorPose,0,4,chain,3,0,0,0,&s,0);
        assert(floor && tn_physics2d_collider_count(w.p,floor) == 1);
        TnPose2D p{0,3,0};
        auto body = tn_physics2d_create_polygon(w.p,&p,2,3,tri,4,0,0,0,&s,0);
        assert(body);
        settle(w.p,body,0,0.1f,1.0f);
        // The ray hits the polygon's top from above.
        TnQueryHit2D hit{};
        assert(tn_physics2d_ray_hit(w.p,0,5,0,-1,10,UINT32_MAX,0,0,&hit) && hit.body == body);
        // Debug render draws both shapes.
        assert(tn_physics2d_debug_lines(w.p,1,nullptr,0) >= 5);
    }
    // A dynamic body whose only collider is an edge chain stays finite; an added
    // polygon collider on a box body contributes its own mass share and contact.
    {
        World w;
        TnPose2D p{0,0,0}; auto s = bodySettings();
        auto b = tn_physics2d_create_polygon(w.p,&p,2,4,chain,3,0,0,0,&s,0);
        assert(b);
        for (int i = 0; i < 60; ++i) assert(tn_physics2d_step(w.p,dt));
        TnPose2D q{}; assert(tn_physics2d_pose(w.p,b,&q));
        std::printf("chain body y=%.4f angle=%.4f\n",q.y,q.angle);
        assert(std::isfinite(q.x) && std::isfinite(q.y) && std::isfinite(q.angle) && q.y < 0);

        TnPose2D boxPose{10,0,0};
        auto box = tn_physics2d_create(w.p,&boxPose,0,0,0.5f,0.5f,0,0,0,0,&s);
        TnColliderSettings2D cs{2,0.5f,0,1,UINT32_MAX};
        assert(tn_physics2d_add_collider_polygon(w.p,box,3,tri,3,1,0.5f,2,0.3f,&cs) == 1);
        assert(tn_physics2d_add_collider_polygon(w.p,box,4,chain,2,0,-1,0,0,&cs) == 2);
        assert(tn_physics2d_collider_count(w.p,box) == 3);
    }
    // Invalid geometry and handles are rejected without mutation.
    {
        World w;
        TnPose2D p{0,0,0}; auto s = bodySettings();
        const float nan = std::nanf("");
        const float bad[] = {0,0, nan,1, 1,0};
        const float line[] = {0,0, 1,1, 2,2};
        assert(!tn_physics2d_create_polygon(w.p,&p,2,3,tri,2,0,0,0,&s,0));   // too few hull points
        assert(!tn_physics2d_create_polygon(w.p,&p,2,4,chain,1,0,0,0,&s,0)); // too few chain points
        assert(!tn_physics2d_create_polygon(w.p,&p,2,3,bad,3,0,0,0,&s,0));   // non-finite
        assert(!tn_physics2d_create_polygon(w.p,&p,2,3,line,3,0,0,0,&s,0));  // degenerate hull
        assert(!tn_physics2d_create_polygon(w.p,&p,2,0,tri,3,0,0,0,&s,0));   // primitive shape id
        assert(!tn_physics2d_create_polygon(w.p,&p,2,3,nullptr,3,0,0,0,&s,0));
        assert(!tn_physics2d_create_polygon(nullptr,&p,2,3,tri,3,0,0,0,&s,0));
        assert(!tn_physics2d_create_polygon(w.p,&p,2,3,tri,5000,0,0,0,&s,0));
        auto b = tn_physics2d_create(w.p,&p,2,0,0.5f,0.5f,0,0,0,0,&s);
        TnColliderSettings2D cs{1,0.5f,0,1,UINT32_MAX};
        assert(tn_physics2d_add_collider_polygon(w.p,b,3,line,3,0,0,0,0,&cs) == -1);
        assert(tn_physics2d_add_collider_polygon(w.p,b,3,bad,3,0,0,0,0,&cs) == -1);
        assert(tn_physics2d_add_collider_polygon(w.p,b + 99,3,tri,3,0,0,0,0,&cs) == -1);
        assert(tn_physics2d_collider_count(w.p,b) == 1);
        // The original entrypoints keep rejecting the new shape ids.
        assert(!tn_physics2d_create(w.p,&p,2,3,0.5f,0.5f,0.5f,0,0,0,&s));
        assert(tn_physics2d_add_collider(w.p,b,4,0.5f,0.5f,0.5f,0,0,0,0,&cs) == -1);
    }
    std::puts("D5d native polygon/edge-chain PASS");
    return 0;
}
