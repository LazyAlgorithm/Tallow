// Joins between static pieces: bodies slide over flat surfaces built from boxes,
// polygons and chains without catching, while exposed faces still block.
#include "tallow_physics2d.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>

namespace {
constexpr float dt = 1.0f/60;
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p); }
    ~World() { tn_physics2d_free(p); }
};
TnBodySettings2D settings(uint32_t membership = 1, uint32_t mask = UINT32_MAX, float friction = 0) {
    return {1,1,0,0,friction,0,membership,mask,0,0,0};
}
uint32_t box(void* w, float x, float y, float hx, float hy, TnBodySettings2D s = settings()) {
    TnPose2D p{x,y,0};
    auto b = tn_physics2d_create(w,&p,0,0,hx,hy,0,0,0,0,&s);
    assert(b); return b;
}
// A flat floor with its top at y=0, from x=-2 to x=40.
void floorOf(void* w, int kind) {
    constexpr float size = 0.25f;
    auto s = settings();
    if (kind == 2) {
        float xy[2*169]; int n = 0;
        for (; n < 169; ++n) { xy[2*n] = -2+n*size; xy[2*n+1] = 0; }
        TnPose2D p{0,0,0}; assert(tn_physics2d_create_polygon(w,&p,0,4,xy,n,0,0,0,&s,0));
        return;
    }
    for (float x = -2; x < 40; x += size) {
        if (kind == 0) { box(w,x+size/2,-0.5f,size/2,0.5f); continue; }
        const float h = size/2, xy[] = {-h,-0.5f,h,-0.5f,h,0.5f,-h,0.5f};
        TnPose2D p{x+h,-0.5f,0}; assert(tn_physics2d_create_polygon(w,&p,0,3,xy,4,0,0,0,&s,0));
    }
}
// `offset` raises the collider above its body origin, which then lies under the floor.
void slide(int floor, int shape, float speed, float offset) {
    World w; floorOf(w.p,floor);
    const float height = shape == 2 ? 0.6f : 0.4f;
    auto s = settings(); s.freezeRotation = shape == 2;
    TnPose2D p{0,height+0.001f-offset,0};
    auto b = tn_physics2d_create(w.p,&p,2,shape,0.4f,shape == 2 ? 0.2f : 0.4f,0.4f,0,0,offset,&s);
    assert(b);
    for (int i = 0; i < 30; ++i) assert(tn_physics2d_step(w.p,dt));
    TnVelocity2D v{speed,0,0}; assert(tn_physics2d_set_velocity(w.p,b,&v));
    for (int i = 0; i < 240 && p.x < 35; ++i) {
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_pose(w.p,b,&p));
        const float lift = p.y+offset*std::cos(p.angle)-height;
        if (lift > 0.01f || lift < -0.02f || (shape != 1 && std::abs(p.angle) > 0.05f)) {
            std::printf("floor %d shape %d speed %g offset %g step %d: x=%g lift=%g angle=%g\n",
                floor,shape,speed,offset,i,p.x,lift,p.angle);
            assert(false);
        }
    }
    // Rapier's CCD sweep can still shorten fast steps at joins, so distance is
    // looser than the speed the body keeps.
    assert(tn_physics2d_velocity(w.p,b,&v));
    assert(v.x > speed*0.95f && p.x >= std::fmin(35.0f,speed*2));
}
// Fire a box rightward at the left face (x=0) of a block.
float stopAt(void* w) {
    auto s = settings(1,1);
    TnPose2D p{-3,0,0};
    auto b = tn_physics2d_create(w,&p,2,0,0.2f,0.2f,0,0,0,0,&s);
    TnVelocity2D v{5,0,0}; assert(b && tn_physics2d_set_velocity(w,b,&v));
    for (int i = 0; i < 90; ++i) assert(tn_physics2d_step(w,dt));
    assert(tn_physics2d_pose(w,b,&p)); return p.x;
}
void exposedFaces() {
    { // The covering neighbour does not collide with the body, so the face is real.
        World w; assert(tn_physics2d_gravity(w.p,0,0));
        box(w.p,0.5f,0,0.5f,0.5f); box(w.p,-0.5f,0,0.5f,0.5f,settings(2));
        assert(stopAt(w.p) < -0.15f);
    }
    { // Removing the covering neighbour exposes the face again.
        World w; assert(tn_physics2d_gravity(w.p,0,0));
        box(w.p,0.5f,0,0.5f,0.5f); auto cover = box(w.p,-0.5f,0,0.5f,0.5f);
        assert(tn_physics2d_step(w.p,dt) && tn_physics2d_destroy(w.p,cover));
        assert(stopAt(w.p) < -0.15f);
    }
    { // A step up still blocks.
        World w; assert(tn_physics2d_gravity(w.p,0,-10));
        for (int i = -16; i < 0; ++i) box(w.p,i*0.25f+0.125f,-0.7f,0.125f,0.5f);
        box(w.p,0.5f,0,0.5f,0.5f);
        assert(stopAt(w.p) < -0.15f);
    }
}
}
int main() {
    for (int floor : {0,1,2}) for (int shape : {0,1,2}) for (float speed : {1.0f,3.0f,8.0f,12.0f})
        slide(floor,shape,speed,0);
    for (float speed : {1.0f,3.0f,8.0f}) slide(2,0,speed,1.5f);
    exposedFaces();
    std::puts("D3b seams PASS: sliding over box/polygon/chain joins, offset colliders, filtered and removed neighbours, steps");
}
