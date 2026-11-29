#pragma once
#include "joltc.h"

// Endpoint geometry only: no integration, impulses, listener calls or solver
// cache changes. Body A is the requested body; normal points from A to B.
// One deepest shape hit per body pair, sorted by body B. Negative depth is a
// speculative nonsensor contact within this world's configured tolerance.
typedef struct TnBodyContact {
    uint32_t bodyA, bodyB;
    uint64_t objectA, objectB;
    JPH_Vec3 point, normal;
    float speed, depth;
    int32_t sensor;
} TnBodyContact;

#ifdef __cplusplus
extern "C" {
#endif
// Main thread, between Update calls, with structural mutations excluded.
// Returns total count (may exceed capacity), -1 for invalid world/body/buffer.
// Honors simulation layers/groups/motion/shape filters, independently of query
// masks/debris exclusions. Includes sleeping rigid bodies; excludes soft bodies.
// Listener validation/material overrides are not evaluated; this is geometric
// endpoint data, not a contact constraint or a listener/cache refresh.
// Does not reconcile swept events or replace tn_contacts_collect's state.
int32_t tn_physics_probe_body_contacts(JPH_PhysicsSystem* world, uint32_t body,
    TnBodyContact* contacts, int32_t capacity);
// Sorted full-generation IDs of all rigid bodies currently in the broad phase,
// including native-created bodies and sleepers. Excludes soft/removed bodies.
// Same stable-membership interval and count/buffer/error contract as the probe.
int32_t tn_physics_rigid_body_ids(JPH_PhysicsSystem* world, uint32_t* ids, int32_t capacity);
// Explicit post-follower activation, separate from the read-only probe. Validate
// the entire batch before changing activity. IDs must be current broad-phase
// rigid bodies in this world; static/kinematic/already-active bodies are no-ops.
// Returns the number of sleeping dynamics awakened, -1 on invalid input. Does
// not reset already-active sleep timers, integrate, invalidate caches or emit
// contact callbacks. Main thread between solves, no structural mutation.
int32_t tn_physics_wake_rigid_bodies(JPH_PhysicsSystem* world, const uint32_t* ids, int32_t count);
#ifdef __cplusplus
}
#endif
