#include "bridge.h"
#include "rapier.h"
#include <cstdio>
#include <cstdlib>
#include <vector>

static void check(R2Status status) {
    if (status != R2_OK) {
        std::fprintf(stderr, "Rapier error: %s\n", r2LastError());
        std::abort();
    }
}
struct World {
    R2World* raw;
    R2RigidBodyHandle bodies[4];
    R2ColliderHandle colliders[4];
};
static bool same(R2ColliderHandle a, R2ColliderHandle b) {
    return a.world == b.world && a.index == b.index && a.generation == b.generation;
}
extern "C" void* d3_world_new() {
    check(r2CheckAbi(R2_ABI_VERSION, R2_DIMENSION, sizeof(R2Real), sizeof(R2Vector),
                     sizeof(R2Pose), R2_ABI_FEATURES));
    auto w = new World{};
    w->raw = r2NewWorld(); check(r2LastStatus());
    check(r2SetGravity(w->raw, {0, -9.81f}));
    check(r2SetTimeStep(w->raw, 1.0f / 60));
    for (int i = 0; i < 4; ++i) {
        auto body = i == 1 ? r2DynamicRigidBodyDesc() :
                    i == 3 ? r2KinematicPositionBasedRigidBodyDesc() : r2FixedRigidBodyDesc();
        body.position.translation = i == 0 ? R2Vector{0, -0.5f} :
                                    i == 1 ? R2Vector{0, 3} :
                                    i == 2 ? R2Vector{0, 1.5f} : R2Vector{4, 3};
        auto collider = i == 0 ? r2CuboidColliderDesc({5, 0.5f}) :
                        i == 2 ? r2CuboidColliderDesc({1, 0.1f}) : r2BallColliderDesc(0.25f);
        collider.isSensor = i == 2;
        collider.activeCollisionTypes |= R2_COLLISION_TYPES_KINEMATIC_FIXED;
        w->bodies[i] = r2InsertRigidBody(w->raw, &body); check(r2LastStatus());
        w->colliders[i] = r2InsertCollider(w->bodies[i], &collider); check(r2LastStatus());
    }
    // Preserve new-body change flags until the first dynamics step.
    check(r2RefreshQueriesForBodies(w->raw, w->bodies, 4));
    return w;
}
extern "C" void d3_world_free(void* world) {
    auto w = static_cast<World*>(world);
    if (w) { check(r2FreeWorld(w->raw)); delete w; }
}
extern "C" void d3_step(void* world) {
    check(r2Step(static_cast<World*>(world)->raw, nullptr, nullptr));
}
extern "C" void d3_pose(void* world, int slot, float* x, float* y) {
    auto p = r2RigidBody_Translation(static_cast<World*>(world)->bodies[slot]);
    check(r2LastStatus()); *x = p.x; *y = p.y;
}
extern "C" void d3_teleport(void* world, int slot, float x, float y) {
    check(r2RigidBody_SetTranslation(static_cast<World*>(world)->bodies[slot], {x, y}, 1));
}
extern "C" void d3_refresh(void* world) {
    check(r2DetectCollisions(static_cast<World*>(world)->raw, nullptr, nullptr));
}
extern "C" int d3_trigger(void* world, int slot) {
    auto w = static_cast<World*>(world);
    auto n = r2IntersectionPairs(w->raw, nullptr, 0); check(r2LastStatus());
    std::vector<R2IntersectionPair> pairs(n);
    r2IntersectionPairs(w->raw, pairs.data(), n); check(r2LastStatus());
    for (auto p : pairs)
        if (p.intersecting && ((same(p.collider1, w->colliders[slot]) && same(p.collider2, w->colliders[2])) ||
                              (same(p.collider2, w->colliders[slot]) && same(p.collider1, w->colliders[2])))) return 1;
    return 0;
}
extern "C" int d3_contact(void* world, int slot) {
    auto w = static_cast<World*>(world);
    auto p = r2ContactPair(w->colliders[slot], w->colliders[0]);
    auto status = r2LastStatus();
    if (status == R2_NOT_FOUND) return 0;
    check(status); return p.has_any_active_contact;
}
extern "C" int d3_ray(void* world, float x, float y, float* distance) {
    auto w = static_cast<World*>(world);
    auto options = r2DefaultQueryOptions();
    options.filter.flags = R2_QUERY_EXCLUDE_SENSORS;
    auto hit = r2CastRay(w->raw, &options, {x,y}, {0,-1}, 20, 1);
    auto status = r2LastStatus();
    if (status == R2_NOT_FOUND) return -1;
    check(status); *distance = hit.time_of_impact;
    for (int i = 0; i < 4; ++i) if (same(hit.collider, w->colliders[i])) return i;
    return -1;
}
extern "C" uint64_t d3_snapshot_size(void* world) {
    auto bytes = r2SerializeWorld(static_cast<World*>(world)->raw); check(r2LastStatus());
    auto view = r2Bytes_Data(bytes); check(r2LastStatus());
    auto size = view.count; check(r2FreeBytes(bytes)); return size;
}
