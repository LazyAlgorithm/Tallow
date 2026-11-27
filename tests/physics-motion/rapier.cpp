// Real Rapier3D bridge gate; an explicit existing archive is supplied by the runner.
#include "tallow_rapier.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdint>
static bool zero(const float* v) { return std::abs(v[0])+std::abs(v[1])+std::abs(v[2]) < 1e-4f; }
static void step(void* w) {
    int32_t error = -1; float ms = 0;
    tn_rapier_step(w,1.0f/60,&error,&ms); assert(error == 0);
}
int main() {
    assert(tn_rapier_available() == 1);
    assert(!tn_rapier_body_set_motion(nullptr,0,1));
    void* w = tn_rapier_world_new(); assert(w);
    tn_rapier_set_gravity(w,0,0,0);
    TnRapierPart shape{}; shape.kind = TN_RAPIER_BOX;
    shape.half[0] = shape.half[1] = shape.half[2] = 0.5f; shape.rotation[3] = 1;
    const float p[]{0,5,0}, q[]{0,0,0,1}, impulse[]{4,0,0}, force[]{600,0,0}, torque[]{0,600,0};
    for (int initial = 0; initial < 3; ++initial) {
        auto id = tn_rapier_body_create(w,initial,p,q,&shape,1,32,0,1,1,~0u,0,0,0.5f,0,0,0,1,1,0,0,1,2,123,~0u);
        assert(id != UINT32_MAX);
        for (int cycle = 0; cycle < 8; ++cycle) {
            assert(tn_rapier_body_set_motion(w,id,2));
            tn_rapier_body_add_impulse(w,id,impulse);
            float velocity[3]; tn_rapier_body_linvel(w,id,velocity);
            assert(std::abs(velocity[0]-2) < 1e-4f); // originally static/kinematic retain mass=2
            assert(tn_rapier_body_set_motion(w,id,2));
            tn_rapier_body_linvel(w,id,velocity); assert(std::abs(velocity[0]-2) < 1e-4f);
            tn_rapier_body_add_force(w,id,force); tn_rapier_body_add_torque(w,id,torque);
            assert(tn_rapier_body_set_motion(w,id,1));
            tn_rapier_body_linvel(w,id,velocity); assert(zero(velocity));
            const float target[]{100,100,100};
            tn_rapier_body_move_kinematic(w,id,target,q,1.0f/60);
            assert(tn_rapier_body_set_motion(w,id,2));
            step(w);
            float position[3], rotation[4]; tn_rapier_body_pose(w,id,position,rotation);
            assert(std::abs(position[0]) < 1e-4f && std::abs(position[1]-5) < 1e-4f);
            tn_rapier_body_linvel(w,id,velocity); assert(zero(velocity));
            tn_rapier_body_angvel(w,id,velocity); assert(zero(velocity));
            assert(tn_rapier_body_set_motion(w,id,0));
            assert(!tn_rapier_body_set_motion(w,id,3));
            assert(!tn_rapier_body_set_motion(w,id,-1));
        }
        tn_rapier_body_destroy(w,id);
        assert(!tn_rapier_body_set_motion(w,id,1));
    }
    assert(!tn_rapier_body_set_motion(w,UINT32_MAX,1));
    tn_rapier_world_free(w);
    std::puts("D3b Rapier3D native motion/mass/force/target/lifetime PASS");
}
