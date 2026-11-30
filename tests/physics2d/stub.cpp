#include "tallow_physics2d.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(!tn_physics2d_available()); assert(!tn_physics2d_new());
    assert(!tn_physics2d_body(nullptr,0,0,0,0,0,1,1,1,0));
    assert(!tn_physics2d_destroy(nullptr,1));
    TnPose2D p{1,2,3}; assert(!tn_physics2d_pose(nullptr,1,&p) && p.y == 0);
    assert(!tn_physics2d_set_pose(nullptr,1,&p));
    assert(!tn_physics2d_gravity(nullptr,0,0)); assert(!tn_physics2d_step(nullptr,0.01f));
    assert(!tn_physics2d_refresh(nullptr,0)); assert(!tn_physics2d_pair(nullptr,1,2,1));
    float distance = 1; assert(!tn_physics2d_ray(nullptr,0,0,0,-1,1,&distance) && distance == 0);
    TnBodySettings2D settings{};
    assert(!tn_physics2d_create_rotated(nullptr,&p,2,0,1,1,1,0,0,0,&settings,0.7f));
    assert(!tn_physics2d_create(nullptr,&p,2,0,1,1,1,0,0,0,&settings));
    const float tri[] = {0,0, 1,0, 0,1};
    assert(!tn_physics2d_create_polygon(nullptr,&p,2,3,tri,3,0,0,0,&settings,0));
    TnColliderSettings2D colliderSettings{};
    assert(tn_physics2d_add_collider_polygon(nullptr,1,4,tri,3,0,0,0,0,&colliderSettings) == -1);
    assert(!tn_physics2d_motion(nullptr,1,2)); assert(tn_physics2d_status(nullptr,1) == -1);
    assert(!tn_physics2d_filter(nullptr,1,UINT32_MAX,UINT32_MAX));
    assert(!tn_physics2d_sensor(nullptr,1,1));
    assert(!tn_physics2d_friction(nullptr,1,0.5f));
    assert(!tn_physics2d_restitution(nullptr,1,0.5f));
    assert(!tn_physics2d_friction_combine(nullptr,1,0));
    assert(!tn_physics2d_restitution_combine(nullptr,1,0));
    assert(!tn_physics2d_gravity_scale(nullptr,1,1));
    assert(!tn_physics2d_linear_damping(nullptr,1,1));
    assert(!tn_physics2d_angular_damping(nullptr,1,1));
    assert(!tn_physics2d_continuous(nullptr,1,1));
    assert(!tn_physics2d_freeze_rotation(nullptr,1,1));
    assert(!tn_physics2d_mass(nullptr,1,1));
    assert(!tn_physics2d_allow_sleep(nullptr,1,1));
    TnVelocity2D velocity{1,2,3};
    assert(!tn_physics2d_velocity(nullptr,1,&velocity) && velocity.x == 0);
    assert(!tn_physics2d_set_velocity(nullptr,1,&velocity));
    assert(!tn_physics2d_push(nullptr,1,0,1,1)); assert(!tn_physics2d_sleep(nullptr,1,1));
    assert(!tn_physics2d_push_at_point(nullptr,1,0,1,2,3,4));
    assert(!tn_physics2d_target(nullptr,1,&p));
    TnQueryHit2D hit{1,2,3,4,5,6,7};
    assert(!tn_physics2d_ray_hit(nullptr,0,0,0,-1,10,UINT32_MAX,0,1,&hit) && hit.body == 0);
    hit.body = 123;
    assert(tn_physics2d_ray_all(nullptr,0,0,0,-1,10,UINT32_MAX,0,1,&hit,1) == -1 && hit.body == 123);
    assert(tn_physics2d_query_shape(nullptr,&p,0,1,1,1,0,0,0,UINT32_MAX,0,1,&hit,1) == -1);
    assert(tn_physics2d_contacts(nullptr,nullptr,0) == -1);
    assert(tn_physics2d_pair_events(nullptr,nullptr,0) == -1);
    TnContactPeer2D peer{123};
    assert(tn_physics2d_body_contacts(nullptr,1,&peer,1) == -1 && peer.body == 123);
    assert(!tn_physics2d_wake(nullptr,1));
    assert(tn_physics2d_debug_lines(nullptr,1,nullptr,0) == -1);
    assert(!tn_physics2d_joint(nullptr,1,2,0,0,0,0,0,1,1,1,0));
    assert(!tn_physics2d_slider(nullptr,1,2,0,0,0,0,0,1,0,1,0));
    assert(!tn_physics2d_fixed(nullptr,1,2,&p,&p,0));
    assert(tn_physics2d_joint_controls(nullptr,1,nullptr) == 5);
    assert(tn_physics2d_joint_status(nullptr,1) == -1);
    assert(!tn_physics2d_destroy_joint(nullptr,1));
    tn_physics2d_free(nullptr);
    std::puts("D3b stub PASS: unavailable provider, all ABI entrypoints link and fail safely");
}
