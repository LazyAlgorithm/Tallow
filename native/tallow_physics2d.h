#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Stable engine ABI; no Rapier structs cross this boundary. */
typedef struct TnPose2D { float x, y, angle; } TnPose2D;
int32_t tn_physics2d_available(void);
void* tn_physics2d_new(void);
void tn_physics2d_free(void* world);
uint32_t tn_physics2d_body(void*, float x, float y, float angle, int32_t motion,
                         int32_t shape, float hx, float hy, float radius, int32_t sensor);
int32_t tn_physics2d_destroy(void*, uint32_t body);
int32_t tn_physics2d_pose(void*, uint32_t body, TnPose2D* pose);
int32_t tn_physics2d_set_pose(void*, uint32_t body, const TnPose2D* pose);
int32_t tn_physics2d_gravity(void*, float x, float y);
int32_t tn_physics2d_step(void*, float dt);
int32_t tn_physics2d_refresh(void*, int32_t contacts);
int32_t tn_physics2d_pair(void*, uint32_t a, uint32_t b, int32_t sensor);
uint32_t tn_physics2d_ray(void*, float x, float y, float dx, float dy, float distance, float* hitDistance);
/* D3b additive ABI. All descriptors are borrowed only for the call. Motion uses
   engine values Static=0, Kinematic=1, Dynamic=2. Angles are radians.
   Shapes: box=0 (hx/hy half size), circle=1, capsule Y=2
   (hy half straight section); radius applies to circle and capsule. */
typedef struct TnBodySettings2D {
    float mass, gravityScale, linearDamping, angularDamping, friction, restitution;
    uint32_t membership, mask;
    int32_t allowSleep, continuous, freezeRotation;
} TnBodySettings2D;
typedef struct TnVelocity2D { float x, y, angular; } TnVelocity2D;
/* collider is the 0-based index of the hit collider within the body; the body's
   own creation collider is 0, additional colliders are 1, 2, ... in the order
   they were added. The index is stable for the body's lifetime. */
typedef struct TnQueryHit2D { uint32_t body; float distance, x, y, nx, ny; uint32_t collider; } TnQueryHit2D;
/* colliderA/colliderB identify the contacting colliders within a and b. */
typedef struct TnContact2D { uint32_t a, b; float x, y, nx, ny, impulse; int32_t sensor;
    uint32_t colliderA, colliderB; } TnContact2D;
/* Per-collider settings for an additional collider. Mass is this collider's
   share of the body's total mass; the body's own collider keeps the body-level
   creation mass and the body-level live setters. */
typedef struct TnColliderSettings2D {
    float mass, friction, restitution;
    uint32_t membership, mask;
} TnColliderSettings2D;
/* Settings apply atomically at creation; geometry edits rebuild a body. */
uint32_t tn_physics2d_create(void*, const TnPose2D*, int32_t motion, int32_t shape,
    float hx, float hy, float radius, int32_t sensor, float cx, float cy,
    const TnBodySettings2D* settings);
/* Additive creation entrypoint with collider-local radians. The offset remains
   in body-local axes, independent of localAngle; body pose/joint anchors retain
   their shared Transform frame. Rejects nonfinite angles and overflowing world
   centers before insertion. The original entrypoint is equivalent to angle=0. */
uint32_t tn_physics2d_create_rotated(void*, const TnPose2D*, int32_t motion, int32_t shape,
    float hx, float hy, float radius, int32_t sensor, float cx, float cy,
    const TnBodySettings2D* settings, float localAngle);
/* Create a body with no collider of its own. It falls, moves and takes joints
   and forces, and nothing collides with it or finds it in queries. It carries
   settings->mass itself, with the inertia of a 0.5 m disc; material and filter
   settings are ignored. Added colliders add their mass and start at index 1. */
uint32_t tn_physics2d_create_empty(void*, const TnPose2D*, int32_t motion,
    const TnBodySettings2D* settings);
/* Add an additional collider to a live body. Shape, offset centre and collider-
   local angle use the creation conventions above; centre stays in body-local
   axes. Per-collider settings carry this collider's mass, material, filtering
   and sensor state; combine rules default to Average and are set separately.
   The inserted collider is visible to the next solve/query refresh and queued
   pair events follow the usual rules. Returns the new collider index (>=1), or
   -1 for invalid input/handle/provider failure without mutation. Main thread
   between solves; body-level setters continue to address collider 0 only. */
int32_t tn_physics2d_add_collider(void*, uint32_t body, int32_t shape,
    float hx, float hy, float radius, int32_t sensor, float cx, float cy,
    float localAngle, const TnColliderSettings2D* settings);
/* D5 additive ABI: polygon and edge-chain geometry. xy borrows count interleaved
   x/y pairs in collider-local metres, and shape 3 is a polygon (convex hull of
   the points) while 4 is an edge chain (an open strip of consecutive points).
   Count must be at least 3 for a polygon and 2 for a chain; every coordinate
   must be finite. Centre and collider-local angle follow the creation
   conventions above. The original entrypoints reject these shapes. */
uint32_t tn_physics2d_create_polygon(void*, const TnPose2D*, int32_t motion, int32_t shape,
    const float* xy, int32_t count, int32_t sensor, float cx, float cy,
    const TnBodySettings2D*, float localAngle);
int32_t tn_physics2d_add_collider_polygon(void*, uint32_t body, int32_t shape,
    const float* xy, int32_t count, int32_t sensor, float cx, float cy,
    float localAngle, const TnColliderSettings2D*);
/* Number of colliders on a body (>=1), or -1 for an invalid/stale/foreign body. */
int32_t tn_physics2d_collider_count(void*, uint32_t body);
/* Per-collider live edits. Index 0 is the body's own collider. Same validation,
   sleep and event rules as the body-level setters; mass recomputes the body's
   total mass/inertia immediately. Main thread between solves; 0 failure. */
int32_t tn_physics2d_collider_mass(void*, uint32_t body, uint32_t collider, float mass);
int32_t tn_physics2d_collider_friction(void*, uint32_t body, uint32_t collider, float coefficient);
int32_t tn_physics2d_collider_restitution(void*, uint32_t body, uint32_t collider, float coefficient);
int32_t tn_physics2d_collider_friction_combine(void*, uint32_t body, uint32_t collider, int32_t rule);
int32_t tn_physics2d_collider_restitution_combine(void*, uint32_t body, uint32_t collider, int32_t rule);
int32_t tn_physics2d_collider_filter(void*, uint32_t body, uint32_t collider,
    uint32_t membership, uint32_t mask);
int32_t tn_physics2d_collider_sensor(void*, uint32_t body, uint32_t collider, int32_t enabled);
/* Replace physical membership/mask on a live collider without recreating body or
   joints. Every uint32 bit pattern is valid, including zero. Queries select
   membership independently of the physical mask. Edits preserve current pair
   events. Contact changes publish at the next Step (replacing the event buffer)
   or RefreshContacts (appending to the buffer).
   Same-value calls do not wake sleepers. Main thread, between solves only.
   Returns 1 on success, 0 for invalid/stale/foreign body or provider failure. */
int32_t tn_physics2d_filter(void*, uint32_t body, uint32_t membership, uint32_t mask);
/* Live solid/trigger switch, enabled must be 0/1. Retains body/collider/joint
   identity, pose, motion, settings, pending forces/targets and existing events.
   No-op preserves sleep. Query sensor filtering changes immediately; contact
   classification changes at the next solve/refresh, without another integration.
   Main thread between solves; 0 for invalid input/handle/provider failure. */
int32_t tn_physics2d_sensor(void*, uint32_t body, int32_t enabled);
/* Live material coefficients. Friction is finite >=0; restitution is finite
   in [0,1], matching creation. Each call changes one coefficient, retaining the
   other and the configured combine rules. No body/joint rebuild,
   integration or event publication. Same-value calls preserve sleep. Changes
   take effect on contact evaluation; the next solve wakes existing contact
   peers, including sleepers, through provider change tracking. Main thread,
   between solves only.
   Returns 0 for invalid coefficient/stale/foreign ID or provider failure. */
int32_t tn_physics2d_friction(void*, uint32_t body, float coefficient);
int32_t tn_physics2d_restitution(void*, uint32_t body, float coefficient);
/* Independent live material rules: Average=0, Minimum=1, Multiply=2, Maximum=3.
   A pair uses the higher-priority rule (Maximum > Multiply > Minimum > Average).
   Creation defaults to Average. Preserves coefficients, identity, motion,
   forces/targets, joints and events. Same-value calls preserve sleep; changes
   update cached contacts/wake peers on the next solve, like coefficient edits.
   Main thread between solves. Returns 0 for invalid rule/handle/provider failure. */
int32_t tn_physics2d_friction_combine(void*, uint32_t body, int32_t rule);
int32_t tn_physics2d_restitution_combine(void*, uint32_t body, int32_t rule);
/* Finite signed multiplier of this world's gravity (zero disables, negative
   reverses it), matching creation. A changed value wakes a dynamic body;
   equal values preserve sleep. Retains pose, velocity, pending force/target,
   collider/joint identity and event buffer. Static/kinematic bodies store the
   value for a later dynamic transition. Main thread, between solves only.
   Returns 0 for invalid value/handle or provider failure. */
int32_t tn_physics2d_gravity_scale(void*, uint32_t body, float scale);
/* Independent live damping coefficients, finite >=0, matching creation. Each
   setter retains the other coefficient, pose/velocity, pending force/target,
   body/collider/joint identity, CCD and events. Changed values wake dynamic
   bodies; equal values preserve sleep. Static/kinematic bodies store the value
   for a later dynamic transition. No integration or contact publication.
   Main thread, between solves. Returns 0 for invalid value/handle/provider failure. */
int32_t tn_physics2d_linear_damping(void*, uint32_t body, float coefficient);
int32_t tn_physics2d_angular_damping(void*, uint32_t body, float coefficient);
/* Live full (bullet) CCD switch, enabled must be 0/1. Changed values wake
   dynamic bodies; equal values preserve sleep. Retains identity, pose, motion,
   forces, targets, joints and events. Static/kinematic bodies store the switch
   for later dynamic transitions. Main thread between solves; 0 on failure.
   This pin always sweeps fast dynamics against fixed colliders. Full CCD adds
   moving bodies, except bullet-vs-bullet; sensors report sweeps without blocking. */
int32_t tn_physics2d_continuous(void*, uint32_t body, int32_t enabled);
/* Live angular Z lock, enabled must be 0/1. Changes wake dynamics; equal values
   preserve sleep. Enabling clears dynamic angular velocity; locked dynamics
   ignore angular velocity assignments and torque. Unlocking does not restore
   spin. Retains pose, linear velocity, forces/targets, identity and events.
   Kinematic targets and explicit teleports still set angle. Stored through
   motion transitions.
   Main thread between solves; 0 for invalid input/handle/provider failure. */
int32_t tn_physics2d_freeze_rotation(void*, uint32_t body, int32_t enabled);
/* Finite positive kilograms, matching configured creation's single collider.
   Recomputes mass/inertia immediately, including for impulses before a solve.
   Changes wake dynamics; equal values preserve sleep. Preserves pose, velocity
   (not momentum), queued forces/targets, joints, settings, identity and events.
   Static/kinematic bodies retain mass for a later dynamic transition.
   Main thread between solves; 0 for invalid input/handle/provider failure. */
int32_t tn_physics2d_mass(void*, uint32_t body, float mass);
/* Live automatic sleep policy, stored through static/kinematic transitions.
   Disabling wakes dynamics. Enabling preserves motion/sleep; default thresholds
   apply. Equal values preserve the sleep timer. Retains pose, pending forces/
   targets, joints, settings, identity and events. Sleep requests while disabled
   fail without changing motion. Main thread between solves; 0 on invalid input. */
int32_t tn_physics2d_allow_sleep(void*, uint32_t, int32_t enabled);
// Real motion changes clear velocity, forces, torque and pending target; same-type is a no-op.
int32_t tn_physics2d_motion(void*, uint32_t, int32_t motion);
/* Bit 0 sleeping, bit 1 CCD enabled, bit 2 dynamic, bit 3 kinematic, bit 4 fixed.
   -1 for an invalid handle. */
int32_t tn_physics2d_status(void*, uint32_t);
int32_t tn_physics2d_velocity(void*, uint32_t, TnVelocity2D*);
/* Locked dynamics accept linear velocity and clamp angular velocity to zero. */
int32_t tn_physics2d_set_velocity(void*, uint32_t, const TnVelocity2D*);
/* operation: force=0, impulse=1, torque=2, angular impulse=3. Forces last one tick. */
int32_t tn_physics2d_push(void*, uint32_t, int32_t operation, float x, float y);
/* World-space vector at a world-space point: operation 0 force (N), 1 impulse
   (Ns). Torque uses the current center of mass, including collider offset and
   body rotation. Force/torque accumulate for one fixed tick; impulse changes
   velocity immediately. Wakes dynamics, honors rotation locks, retains identity,
   settings, joints and events. Rejects nondynamic/stale/foreign bodies, invalid
   operations, nonfinite inputs and overflowing lever-arm arithmetic without
   mutation. Main thread between solves; 1 success, 0 failure. */
int32_t tn_physics2d_push_at_point(void*, uint32_t body, int32_t operation,
    float x, float y, float pointX, float pointY);
/* operation: sleep=0, wake=1, is sleeping=2. */
int32_t tn_physics2d_sleep(void*, uint32_t, int32_t operation);
int32_t tn_physics2d_target(void*, uint32_t, const TnPose2D*);
int32_t tn_physics2d_ray_hit(void*, float x, float y, float dx, float dy, float distance,
    uint32_t mask, uint32_t exclude, int32_t sensors, TnQueryHit2D*);
/* All intersected colliders, sorted by increasing distance then body ID. Solid
   interior origins hit at distance zero. Unit direction and finite positive
   distance/finite endpoint required; sensors must be 0/1. Layer mask selects
   membership independently of physical pair masks. exclude is zero or a live
   body in this world. Returns total count, writing only the nearest capacity
   entries; capacity zero permits a null buffer. Returns -1 on invalid input or
   provider failure, leaving output untouched. Query refreshes geometry without
   integrating, waking sleepers or consuming/replacing pair events. Main thread
   between solves. One hit per collider (currently one collider per body). */
int32_t tn_physics2d_ray_all(void*, float x, float y, float dx, float dy, float distance,
    uint32_t mask, uint32_t exclude, int32_t sensors, TnQueryHit2D* hits, int32_t capacity);
/* Circle/box/capsule overlap (distance=0) or cast; returned count can exceed capacity. */
int32_t tn_physics2d_query_shape(void*, const TnPose2D*, int32_t shape, float hx, float hy,
    float radius, float dx, float dy, float distance, uint32_t mask, uint32_t exclude,
    int32_t sensors, TnQueryHit2D* hits, int32_t capacity);
typedef struct TnDebugLine2D { float ax, ay, bx, by; } TnDebugLine2D;
/* World XY segments; mode bits: shapes=1, body axes=2, joints=8, solver=16,
   contacts=32, AABBs=64. Caller chooses display color and presentation Z. */
int32_t tn_physics2d_debug_lines(void*, uint32_t mode, TnDebugLine2D*, int32_t capacity);
/* Current contacts and triggers; count can exceed capacity. */
int32_t tn_physics2d_contacts(void*, TnContact2D*, int32_t capacity);
/* Start/stop transitions from the most recent successful step plus subsequent
   contact refreshes, in provider order. Reads never drain; count may exceed
   capacity. A new valid step replaces the buffer; invalid calls preserve it.
   IDs are canonical (a < b), world-local and may identify a removed body.
   Endpoint contacts remain available separately; a swept pair can start and
   stop in one tick without an endpoint contact. No synthesized Stay events. */
typedef struct TnPairEvent2D { uint32_t a, b; int32_t started, sensor, removed; } TnPairEvent2D;
int32_t tn_physics2d_pair_events(void*, TnPairEvent2D*, int32_t capacity);
/* Active nonsensor contact peers of one body in the current narrow phase, as
   world-local body IDs in ascending order and deduplicated across the body's
   colliders. Returns the total count, writing only the first capacity entries;
   capacity zero permits a null buffer. Returns -1 for an invalid/stale/foreign
   body or provider failure, leaving the output untouched. Reads the last
   detection only: it does not detect, integrate, wake or drain events, so a
   caller that has moved bodies refreshes detection first. */
typedef struct TnContactPeer2D { uint32_t body; } TnContactPeer2D;
int32_t tn_physics2d_body_contacts(void*, uint32_t body, TnContactPeer2D* peers, int32_t capacity);
/* Wake a live body without moving it: 1 when a dynamic body is awake (or sent
   to wake) or the handle names a static/kinematic body, 0 for an invalid/stale/
   foreign handle or provider failure. Does not detect or integrate. */
int32_t tn_physics2d_wake(void*, uint32_t body);
/* Local anchors, kind: fixed=0, hinge=1, slider=2, rope=3, spring=4. */
uint32_t tn_physics2d_joint(void*, uint32_t a, uint32_t b, int32_t kind,
    float ax, float ay, float bx, float by, float length, float stiffness, float damping,
    int32_t collide);
/* Fixed joint with independent body-local anchor poses (metres/radians).
   Constrains world(bodyA)*frameA == world(bodyB)*frameB, preserving the
   chosen relative rotation rather than forcing equal body angles. The original
   kind=0 entrypoint uses zero local angles. Frames are borrowed for the call;
   all fields must be finite and collide must be 0/1. Requires a dynamic endpoint.
   Returns zero without insertion on invalid frames/handles or provider failure.
   Main thread between solves; no pose writes or integration during creation. */
uint32_t tn_physics2d_fixed(void*, uint32_t a, uint32_t b,
    const TnPose2D* frameA, const TnPose2D* frameB, int32_t collide);
/* Slider with independent body-local anchors and axes. Finite nonzero axes
   need not be unit length; their directions define each local frame's +X.
   Travel is the world anchor separation projected onto body A's world axis;
   aligned frames lock relative rotation. collide must be 0/1. Returns zero
   on invalid bodies/settings/provider failure, without inserting a joint. */
uint32_t tn_physics2d_slider(void*, uint32_t a, uint32_t b,
    float ax, float ay, float bx, float by, float axisAx, float axisAy,
    float axisBx, float axisBy, int32_t collide);
/* Live hinge/slider controls. Hinge coordinates are radians; slider coordinates
   are metres along the joint frame's local X. Motors use force-based coefficients and capped N/Nm.
   Boolean fields must be 0/1; all floats finite, min<=max, coefficients >=0.
   Replaces both enabled flags, preserves anchors/contact policy, resets cached
   limit/motor impulses and queues attached bodies to wake at the next solve. Rejection makes no mutation.
   Result: 0 success, 1 invalid joint/world, 2 unsupported kind, 3 invalid
   settings, 4 provider failure, 5 unavailable provider. */
typedef struct TnJointControls2D {
    int32_t limitEnabled, motorEnabled;
    float min, max, targetPosition, targetVelocity, stiffness, damping, maxForce;
} TnJointControls2D;
int32_t tn_physics2d_joint_controls(void*, uint32_t, const TnJointControls2D*);
/* Read-only existence: 1 live, 0 absent/stale/foreign, -1 unavailable world. */
int32_t tn_physics2d_joint_status(void*, uint32_t);
int32_t tn_physics2d_destroy_joint(void*, uint32_t);
/* Exact state, for rollback and lockstep networking. Saving returns bytes borrowed until the next save, NULL on
   failure. `shared` adds what another machine needs. Restoring a local state (count -1) wants the same bodies and
   joints as when it was saved; a shared one renames the sender's IDs from[i] to this world's to[i] and leaves out the
   rest. Main thread between solves; a failed restore changes nothing. Only for bytes from the same build. */
const uint8_t* tn_physics2d_state_save(void*, int32_t shared, int64_t* size);
int32_t tn_physics2d_state_restore(void*, const uint8_t* data, int64_t size,
    const uint32_t* from, const uint32_t* to, int32_t count);
#ifdef __cplusplus
}
#endif
