#include "tallow_physics2d.h"
#ifdef TALLOW_RAPIER2D
#include "rapier.h"
#include <atomic>
#include <cmath>
#include <limits>
#include <unordered_map>
#include <vector>

namespace {
struct Body { R2RigidBodyHandle body; R2ColliderHandle collider; };
struct World {
    R2World* raw;
    std::unordered_map<uint32_t, Body> bodies;
    bool pendingInsert = false;
    bool stepped = false;
};
// Process-wide monotonic IDs reject stale and cross-world body use, including after reload.
std::atomic<uint64_t> nextId{1};
bool same(R2ColliderHandle a, R2ColliderHandle b) {
    return a.world == b.world && a.index == b.index && a.generation == b.generation;
}
Body* find(World* w, uint32_t id) {
    if (!w) return nullptr;
    auto it = w->bodies.find(id);
    return it == w->bodies.end() ? nullptr : &it->second;
}
bool finite(float a, float b) { return std::isfinite(a) && std::isfinite(b); }
}
extern "C" int32_t tn_physics2d_available() {
    return r2CheckAbi(R2_ABI_VERSION, R2_DIMENSION, sizeof(R2Real), sizeof(R2Vector),
                      sizeof(R2Pose), R2_ABI_FEATURES) == R2_OK;
}
extern "C" void* tn_physics2d_new() {
    if (!tn_physics2d_available()) return nullptr;
    auto raw = r2NewWorld();
    if (!raw) return nullptr;
    if (r2SetGravity(raw, {0, -9.81f}) != R2_OK) { r2FreeWorld(raw); return nullptr; }
    return new World{raw, {}, false, false};
}
extern "C" void tn_physics2d_free(void* ptr) {
    auto w = static_cast<World*>(ptr);
    if (w) { r2FreeWorld(w->raw); delete w; }
}
extern "C" uint32_t tn_physics2d_body(void* ptr, float x, float y, float angle, int32_t motion,
                                      int32_t shape, float hx, float hy, float radius, int32_t sensor) {
    auto w = static_cast<World*>(ptr);
    if (!w || !finite(x,y) || !std::isfinite(angle) || motion < 0 || motion > 2 ||
        shape < 0 || shape > 1 || (shape == 0 && (!finite(hx,hy) || hx <= 0 || hy <= 0)) ||
        (shape == 1 && (!std::isfinite(radius) || radius <= 0))) return 0;
    auto id = nextId.fetch_add(1);
    if (id > std::numeric_limits<uint32_t>::max()) return 0;
    auto body = motion == 2 ? r2DynamicRigidBodyDesc() :
                motion == 1 ? r2KinematicPositionBasedRigidBodyDesc() : r2FixedRigidBodyDesc();
    body.position.translation = {x,y}; body.position.rotation.angle = angle;
    auto collider = shape == 0 ? r2CuboidColliderDesc({hx,hy}) : r2BallColliderDesc(radius);
    collider.isSensor = sensor != 0;
    collider.activeCollisionTypes |= R2_COLLISION_TYPES_KINEMATIC_FIXED;
    auto bh = r2InsertRigidBody(w->raw, &body);
    if (r2LastStatus() != R2_OK) return 0;
    auto ch = r2InsertCollider(bh, &collider);
    if (r2LastStatus() != R2_OK) { r2RemoveRigidBody(bh, 1); return 0; }
    w->bodies.emplace(static_cast<uint32_t>(id), Body{bh,ch});
    w->pendingInsert = true;
    return static_cast<uint32_t>(id);
}
extern "C" int32_t tn_physics2d_destroy(void* ptr, uint32_t id) {
    auto w = static_cast<World*>(ptr); auto b = find(w,id);
    if (!b || r2RemoveRigidBody(b->body, 1) != R2_OK) return 0;
    w->bodies.erase(id); return 1;
}
extern "C" int32_t tn_physics2d_pose(void* ptr, uint32_t id, TnPose2D* pose) {
    if (pose) *pose = {};
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !pose) return 0;
    auto p = r2RigidBody_Position(b->body);
    if (r2LastStatus() != R2_OK) return 0;
    *pose = {p.translation.x, p.translation.y, p.rotation.angle}; return 1;
}
extern "C" int32_t tn_physics2d_set_pose(void* ptr, uint32_t id, const TnPose2D* p) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !p || !finite(p->x,p->y) || !std::isfinite(p->angle)) return 0;
    R2Pose pose{}; pose.translation = {p->x,p->y}; pose.rotation.angle = p->angle;
    return r2RigidBody_SetPosition(b->body, pose, 1) == R2_OK;
}
extern "C" int32_t tn_physics2d_gravity(void* ptr, float x, float y) {
    auto w = static_cast<World*>(ptr);
    return w && finite(x,y) && r2SetGravity(w->raw, {x,y}) == R2_OK;
}
extern "C" int32_t tn_physics2d_step(void* ptr, float dt) {
    auto w = static_cast<World*>(ptr);
    if (!w || !std::isfinite(dt) || dt <= 0 || r2SetTimeStep(w->raw, dt) != R2_OK ||
        r2Step(w->raw, nullptr, nullptr) != R2_OK) return 0;
    w->pendingInsert = false; w->stepped = true; return 1;
}
extern "C" int32_t tn_physics2d_refresh(void* ptr, int32_t contacts) {
    auto w = static_cast<World*>(ptr);
    if (!w) return 0;
    // Full detection before integration consumes inserted-body change flags in this pin.
    // Refuse explicitly; query-only refresh is safe before the first/next solve.
    if (contacts) return w->stepped && !w->pendingInsert && r2DetectCollisions(w->raw, nullptr, nullptr) == R2_OK;
    std::vector<R2RigidBodyHandle> bodies;
    for (const auto& item : w->bodies) bodies.push_back(item.second.body);
    return r2RefreshQueriesForBodies(w->raw, bodies.data(), bodies.size()) == R2_OK;
}
extern "C" int32_t tn_physics2d_pair(void* ptr, uint32_t a, uint32_t b, int32_t sensor) {
    auto w = static_cast<World*>(ptr); auto ba = find(w,a); auto bb = find(w,b);
    if (!ba || !bb || a == b) return 0;
    if (!sensor) {
        auto pair = r2ContactPair(ba->collider, bb->collider);
        return r2LastStatus() == R2_OK && pair.has_any_active_contact;
    }
    auto count = r2IntersectionPairs(w->raw, nullptr, 0);
    if (r2LastStatus() != R2_OK) return 0;
    std::vector<R2IntersectionPair> pairs(count);
    r2IntersectionPairs(w->raw, pairs.data(), count);
    if (r2LastStatus() != R2_OK) return 0;
    for (const auto& p : pairs) if (p.intersecting &&
        ((same(p.collider1,ba->collider) && same(p.collider2,bb->collider)) ||
         (same(p.collider2,ba->collider) && same(p.collider1,bb->collider)))) return 1;
    return 0;
}
extern "C" uint32_t tn_physics2d_ray(void* ptr, float x, float y, float dx, float dy, float distance, float* hitDistance) {
    if (hitDistance) *hitDistance = 0;
    auto w = static_cast<World*>(ptr);
    if (!w || !hitDistance || !finite(x,y) || !finite(dx,dy) || !std::isfinite(distance) ||
        distance <= 0 || std::abs(dx*dx+dy*dy-1) > 0.001f || !tn_physics2d_refresh(ptr,0)) return 0;
    auto options = r2DefaultQueryOptions(); options.filter.flags = R2_QUERY_EXCLUDE_SENSORS;
    auto hit = r2CastRay(w->raw, &options, {x,y}, {dx,dy}, distance, 1);
    if (r2LastStatus() != R2_OK) return 0;
    for (const auto& item : w->bodies) if (same(hit.collider,item.second.collider)) {
        *hitDistance = hit.time_of_impact; return item.first;
    }
    return 0;
}
#else
// Builds without a target archive keep the provider unlisted, with every symbol linkable.
extern "C" int32_t tn_physics2d_available() { return 0; }
extern "C" void* tn_physics2d_new() { return nullptr; }
extern "C" void tn_physics2d_free(void*) {}
extern "C" uint32_t tn_physics2d_body(void*,float,float,float,int32_t,int32_t,float,float,float,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_destroy(void*,uint32_t) { return 0; }
extern "C" int32_t tn_physics2d_pose(void*,uint32_t,TnPose2D* p) { if (p) *p = {}; return 0; }
extern "C" int32_t tn_physics2d_set_pose(void*,uint32_t,const TnPose2D*) { return 0; }
extern "C" int32_t tn_physics2d_gravity(void*,float,float) { return 0; }
extern "C" int32_t tn_physics2d_step(void*,float) { return 0; }
extern "C" int32_t tn_physics2d_refresh(void*,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_pair(void*,uint32_t,uint32_t,int32_t) { return 0; }
extern "C" uint32_t tn_physics2d_ray(void*,float,float,float,float,float,float* d) { if (d) *d = 0; return 0; }
#endif
