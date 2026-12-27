#include "tallow_physics2d.h"
#ifdef TALLOW_RAPIER2D
#include "rapier.h"
#include "tallow_physics2d_seams.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <limits>
#include <unordered_map>
#include <vector>

namespace {
// The collider at index 0 is the body's creation collider; additional colliders
// are appended in insertion order and keep their index for the body's lifetime.
// A body without a collider keeps a disabled one in slot 0, so additional
// collider indices and the body-level setters work as for any other body.
struct Body {
    R2RigidBodyHandle body; std::vector<R2ColliderHandle> colliders; int32_t motion;
    float ownMass = 0; // mass carried by the body itself; 0 when slot 0 carries it
};
struct ColliderRef { uint32_t body, index; };
struct Joint { R2ImpulseJointHandle handle; uint32_t a, b; int32_t kind; };
struct World {
    R2World* raw;
    R2EventCollector* collector;
    std::unordered_map<uint32_t, Body> bodies;
    std::unordered_map<uint32_t, Joint> joints;
    // Retain removed collider IDs until detection emits their stop events. Slot
    // generation prevents a newly inserted collider from stealing an old ID.
    std::unordered_map<uint64_t, ColliderRef> colliderIds;
    std::vector<uint64_t> removedColliders;
    std::vector<TnPairEvent2D> events;
    bool pendingInsert = false;
    bool stepped = false;
    // Every collider's outline, and the join index over the static ones.
    std::unordered_map<uint64_t, tallow_seams::Shape> shapes;
    tallow_seams::Index seams;
    bool seamsDirty = false;
    // The world's state is shared with other machines (lockstep): nothing may depend on the order IDs hash in.
    bool shared = false;
    // The last tn_physics2d_state_save.
    std::vector<uint8_t> state;
};
// Process-wide monotonic IDs reject stale and cross-world body use, including after reload.
std::atomic<uint64_t> nextId{1};
Body* find(World* w, uint32_t id) {
    if (!w) return nullptr;
    auto it = w->bodies.find(id);
    return it == w->bodies.end() ? nullptr : &it->second;
}
bool finite(float a, float b) { return std::isfinite(a) && std::isfinite(b); }
uint64_t colliderKey(R2ColliderHandle c) { return (uint64_t{c.generation} << 32) | c.index; }
ColliderRef* findCollider(World* w, R2ColliderHandle c) {
    if (!w) return nullptr;
    auto it = w->colliderIds.find(colliderKey(c));
    return it == w->colliderIds.end() ? nullptr : &it->second;
}
uint32_t colliderBody(World* w, R2ColliderHandle c) {
    auto ref = findCollider(w,c);
    return ref ? ref->body : 0;
}
bool collectEvents(World* w, bool replace) {
    auto count = r2EventCollector_CollisionEvents(w->collector,nullptr,0);
    if (r2LastStatus() != R2_OK || count > INT32_MAX) return false;
    std::vector<R2CollisionEvent> events(count);
    r2EventCollector_CollisionEvents(w->collector,events.data(),events.size());
    if (r2LastStatus() != R2_OK) return false;
    if (replace) w->events.clear();
    for (const auto& event : events) {
        auto a = w->colliderIds.find(colliderKey(event.collider1));
        auto b = w->colliderIds.find(colliderKey(event.collider2));
        if (a == w->colliderIds.end() || b == w->colliderIds.end()) {
            // A world taken over from another machine can report the end of a pair that machine had already removed.
            if (w->shared) continue;
            return false;
        }
        w->events.push_back({std::min(a->second.body,b->second.body),std::max(a->second.body,b->second.body),
            event.started != 0, (event.flags & R2_COLLISION_EVENT_SENSOR) != 0,
            (event.flags & R2_COLLISION_EVENT_REMOVED) != 0});
    }
    for (auto key : w->removedColliders) w->colliderIds.erase(key);
    w->removedColliders.clear();
    return r2EventCollector_Clear(w->collector) == R2_OK;
}
// Box, circle or capsule, matching the collider descs built from the same values.
tallow_seams::Shape primitiveOutline(int32_t shape, float hx, float hy, float radius,
    float cx, float cy, float localAngle) {
    return shape == 0 ? tallow_seams::box(hx,hy,cx,cy,localAngle) :
        tallow_seams::round(radius,shape == 2 ? hy : 0,cx,cy,localAngle);
}
// Only static colliders need the join hooks.
uint32_t hooksFor(int32_t motion) { return motion == 0 ? R2_MODIFY_SOLVER_CONTACTS : 0; }
// Record a new collider's outline for the join filter.
void track(World* w, R2ColliderHandle collider, tallow_seams::Shape shape, int32_t motion) {
    if (shape.vertices.empty()) return;
    w->shapes[colliderKey(collider)] = std::move(shape);
    if (motion == 0) w->seamsDirty = true;
}
// Bodies in the order of their Rapier slots, which every machine sharing a world agrees on.
std::vector<const Body*> slotOrder(const World* w) {
    std::vector<const Body*> order; order.reserve(w->bodies.size());
    for (const auto& item : w->bodies) order.push_back(&item.second);
    if (w->shared) std::sort(order.begin(),order.end(),[](const Body* a, const Body* b) { return a->body.index < b->body.index; });
    return order;
}
void rebuildSeams(World* w) {
    if (!w->seamsDirty) return;
    w->seams.clear();
    for (const auto* body : slotOrder(w)) {
        if (body->motion != 0) continue;
        const auto pose = r2RigidBody_Position(body->body);
        if (r2LastStatus() != R2_OK) continue;
        for (auto collider : body->colliders) {
            auto shape = w->shapes.find(colliderKey(collider));
            if (shape != w->shapes.end()) w->seams.add(collider,shape->second,pose);
        }
    }
    w->seamsDirty = false;
}
// Rapier passes a manifold's normal to the first callback and its points to the
// second, back to back on the stepping thread.
thread_local R2Vector manifoldNormal{0,0};
void RAPIER_CALL readNormal(void*, const R2ReadContext*, R2ColliderHandle, R2ColliderHandle,
                            R2ContactModification* contact) {
    manifoldNormal = contact->normal;
}
void RAPIER_CALL removeSeamContacts(void* data, const R2ReadContext* read, R2ColliderHandle first,
                                    R2ColliderHandle second, R2ContactModificationContext* context) {
    auto w = static_cast<const World*>(data);
    for (int side = 0; side < 2; ++side) {
        const auto fixed = side == 0 ? first : second, moving = side == 0 ? second : first;
        const auto parent = r2ReadCollider_Parent(read,moving);
        const auto shape = w->shapes.find(colliderKey(moving));
        if (!w->seams.byCollider.count(colliderKey(fixed)) || shape == w->shapes.end() ||
            !r2ReadRigidBody_IsDynamic(read,parent)) continue;
        const auto groups = r2ReadCollider_CollisionGroups(read,moving);
        auto collides = [&](R2ColliderHandle other) {
            if (r2ReadCollider_IsSensor(read,other)) return false;
            const auto g = r2ReadCollider_CollisionGroups(read,other);
            return (g.memberships & groups.filter) != 0 && (groups.memberships & g.filter) != 0;
        };
        const R2Vector normal = side == 0 ? manifoldNormal : R2Vector{-manifoldNormal.x,-manifoldNormal.y};
        const auto pose = r2ReadRigidBody_Position(read,parent);
        // A manifold has one normal: if it is false at any of its points, drop them all.
        const auto count = r2ContactModificationContext_SolverContactCount(context);
        for (size_t i = 0; i < count; ++i) {
            const auto contact = r2ContactModificationContext_SolverContact(context,i);
            if (!tallow_seams::ghost(w->seams,fixed,side == 0 ? contact.point1 : contact.point2,normal,
                                     shape->second,pose,collides))
                continue;
            for (size_t j = count; j-- > 0;) r2ContactModificationContext_RemoveSolverContact(context,j);
            break;
        }
        return;
    }
}
R2PhysicsHooks seamHooks(World* w) {
    return {w,nullptr,nullptr,readNormal,removeSeamContacts};
}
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
    auto collector = r2NewEventCollector();
    if (!collector) { r2FreeWorld(raw); return nullptr; }
    auto w = new World{}; w->raw = raw; w->collector = collector;
    return w;
}
extern "C" void tn_physics2d_free(void* ptr) {
    auto w = static_cast<World*>(ptr);
    if (w) { r2FreeEventCollector(w->collector); r2FreeWorld(w->raw); delete w; }
}
extern "C" uint32_t tn_physics2d_body(void* ptr, float x, float y, float angle, int32_t motion,
                                      int32_t shape, float hx, float hy, float radius, int32_t sensor) {
    auto w = static_cast<World*>(ptr);
    if (!w || !finite(x,y) || !std::isfinite(angle) || motion < 0 || motion > 2 ||
        shape < 0 || shape > 2 || (shape == 0 && (!finite(hx,hy) || hx <= 0 || hy <= 0)) ||
        (shape != 0 && (!std::isfinite(radius) || radius <= 0)) ||
        (shape == 2 && (!std::isfinite(hy) || hy < 0))) return 0;
    auto id = nextId.fetch_add(1);
    if (id > std::numeric_limits<uint32_t>::max()) return 0;
    auto body = motion == 2 ? r2DynamicRigidBodyDesc() :
                motion == 1 ? r2KinematicPositionBasedRigidBodyDesc() : r2FixedRigidBodyDesc();
    body.position.translation = {x,y}; body.position.rotation.angle = angle;
    auto collider = shape == 0 ? r2CuboidColliderDesc({hx,hy}) :
                    shape == 1 ? r2BallColliderDesc(radius) : r2CapsuleYColliderDesc(hy,radius);
    collider.isSensor = sensor != 0;
    collider.userData.low = id;
    collider.activeEvents = R2_COLLISION_EVENTS;
    collider.activeCollisionTypes |= R2_COLLISION_TYPES_KINEMATIC_FIXED;
    collider.activeHooks = hooksFor(motion);
    auto bh = r2InsertRigidBody(w->raw, &body);
    if (r2LastStatus() != R2_OK) return 0;
    auto ch = r2InsertCollider(bh, &collider);
    if (r2LastStatus() != R2_OK) { r2RemoveRigidBody(bh, 1); return 0; }
    w->bodies.emplace(static_cast<uint32_t>(id), Body{bh,{ch},motion});
    w->colliderIds.emplace(colliderKey(ch),ColliderRef{static_cast<uint32_t>(id),0});
    track(w,ch,primitiveOutline(shape,hx,hy,radius,0,0,0),motion);
    w->pendingInsert = true;
    return static_cast<uint32_t>(id);
}
extern "C" int32_t tn_physics2d_destroy(void* ptr, uint32_t id) {
    auto w = static_cast<World*>(ptr); auto b = find(w,id);
    if (!b || r2RemoveRigidBody(b->body, 1) != R2_OK) return 0;
    for (auto collider : b->colliders) {
        w->removedColliders.push_back(colliderKey(collider));
        if (w->shapes.erase(colliderKey(collider)) && b->motion == 0) w->seamsDirty = true;
    }
    for (auto it = w->joints.begin(); it != w->joints.end();) {
        if (it->second.a == id || it->second.b == id) it = w->joints.erase(it); else ++it;
    }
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
    if (r2RigidBody_SetPosition(b->body, pose, 1) != R2_OK) return 0;
    if (b->motion == 0) static_cast<World*>(ptr)->seamsDirty = true;
    return 1;
}
extern "C" int32_t tn_physics2d_gravity(void* ptr, float x, float y) {
    auto w = static_cast<World*>(ptr);
    return w && finite(x,y) && r2SetGravity(w->raw, {x,y}) == R2_OK;
}
extern "C" int32_t tn_physics2d_benchmark_budget(void* ptr, uint32_t velocity, uint32_t stabilization) {
    auto w = static_cast<World*>(ptr);
    if (!w || !velocity) return 0;
    auto params = r2IntegrationParameters(w->raw);
    params.numSolverIterations = 1;
    params.numInternalPgsIterations = velocity;
    params.numInternalStabilizationIterations = stabilization;
    return r2SetIntegrationParameters(w->raw, &params) == R2_OK;
}
extern "C" int32_t tn_physics2d_step(void* ptr, float dt) {
    auto w = static_cast<World*>(ptr);
    if (!w || !std::isfinite(dt) || dt <= 0 || r2SetTimeStep(w->raw, dt) != R2_OK) return 0;
    rebuildSeams(w);
    const auto hooks = seamHooks(w);
    if (r2Step(w->raw, &hooks, w->collector) != R2_OK || !collectEvents(w,true)) return 0;
    // Rapier user forces persist until reset; engine AddForce lasts one fixed tick.
    for (auto& item : w->bodies) {
        r2RigidBody_ResetForces(item.second.body, 0);
        r2RigidBody_ResetTorques(item.second.body, 0);
    }
    w->pendingInsert = false; w->stepped = true; return 1;
}
extern "C" int32_t tn_physics2d_refresh(void* ptr, int32_t contacts) {
    auto w = static_cast<World*>(ptr);
    if (!w) return 0;
    // Full detection before integration consumes inserted-body change flags in this pin.
    // Refuse explicitly; query-only refresh is safe before the first/next solve.
    if (contacts) {
        if (!w->stepped || w->pendingInsert) return 0;
        rebuildSeams(w);
        const auto hooks = seamHooks(w);
        return r2DetectCollisions(w->raw, &hooks, w->collector) == R2_OK && collectEvents(w,false);
    }
    std::vector<R2RigidBodyHandle> bodies;
    for (const auto* body : slotOrder(w)) bodies.push_back(body->body);
    return r2RefreshQueriesForBodies(w->raw, bodies.data(), bodies.size()) == R2_OK;
}
extern "C" int32_t tn_physics2d_pair(void* ptr, uint32_t a, uint32_t b, int32_t sensor) {
    auto w = static_cast<World*>(ptr); auto ba = find(w,a); auto bb = find(w,b);
    if (!ba || !bb || a == b) return 0;
    if (!sensor) {
        // Any collider pair between the two bodies keeps the body pair touching.
        // A missing collider pair reports a non-OK status; other pairs may still
        // be touching, so only abort when no pair has an active contact.
        for (auto ca : ba->colliders) for (auto cb : bb->colliders) {
            auto pair = r2ContactPair(ca, cb);
            if (r2LastStatus() == R2_OK && pair.has_any_active_contact) return 1;
        }
        return 0;
    }
    auto count = r2IntersectionPairs(w->raw, nullptr, 0);
    if (r2LastStatus() != R2_OK) return 0;
    std::vector<R2IntersectionPair> pairs(count);
    r2IntersectionPairs(w->raw, pairs.data(), count);
    if (r2LastStatus() != R2_OK) return 0;
    for (const auto& p : pairs) if (p.intersecting &&
        ((colliderBody(w,p.collider1) == a && colliderBody(w,p.collider2) == b) ||
         (colliderBody(w,p.collider2) == a && colliderBody(w,p.collider1) == b))) return 1;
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
    auto ref = findCollider(w,hit.collider);
    if (!ref) return 0;
    *hitDistance = hit.time_of_impact; return ref->body;
}

namespace {
ColliderRef colliderRefOf(World* w, R2ColliderHandle collider) {
    auto ref = findCollider(w,collider);
    return ref ? *ref : ColliderRef{0,0};
}
R2Bool RAPIER_CALL queryLayer(void* mask, const R2ReadContext* read, R2ColliderHandle collider) {
    return (*static_cast<const uint32_t*>(mask) & r2ReadCollider_CollisionGroups(read,collider).memberships) != 0;
}
R2QueryOptions queryOptions(World* w, const uint32_t* mask, uint32_t exclude, int32_t sensors) {
    auto q = r2DefaultQueryOptions();
    q.filter.flags = sensors ? 0 : R2_QUERY_EXCLUDE_SENSORS;
    // A query's layer mask selects membership independently of the collider's
    // physical pair mask (a noncolliding collider must remain queryable).
    q.predicate = queryLayer; q.userData = const_cast<uint32_t*>(mask);
    if (auto b = find(w,exclude)) q.filter.exclude_rigid_body = b->body;
    return q;
}
}
extern "C" uint32_t tn_physics2d_create(void* ptr, const TnPose2D* pose, int32_t motion,
    int32_t shape, float hx, float hy, float radius, int32_t sensor, float cx, float cy,
    const TnBodySettings2D* settings) {
    return tn_physics2d_create_rotated(ptr,pose,motion,shape,hx,hy,radius,sensor,cx,cy,settings,0);
}
extern "C" uint32_t tn_physics2d_create_rotated(void* ptr, const TnPose2D* pose, int32_t motion,
    int32_t shape, float hx, float hy, float radius, int32_t sensor, float cx, float cy,
    const TnBodySettings2D* settings, float localAngle) {
    auto w = static_cast<World*>(ptr);
    if (!w || !pose || !settings || !finite(cx,cy) || !finite(pose->x,pose->y) ||
        !std::isfinite(localAngle) || !std::isfinite(pose->angle) || motion < 0 || motion > 2 || shape < 0 || shape > 2 ||
        !std::isfinite(settings->mass) || settings->mass <= 0 ||
        !std::isfinite(settings->gravityScale) ||
        !finite(settings->linearDamping,settings->angularDamping) || settings->linearDamping < 0 || settings->angularDamping < 0 ||
        !finite(settings->friction,settings->restitution) || settings->friction < 0 || settings->restitution < 0 || settings->restitution > 1 ||
        (shape == 0 && (!finite(hx,hy) || hx <= 0 || hy <= 0)) ||
        (shape != 0 && (!std::isfinite(radius) || radius <= 0)) ||
        (shape == 2 && (!std::isfinite(hy) || hy < 0))) return 0;
    const double co = std::cos(pose->angle), si = std::sin(pose->angle);
    const double wx = pose->x + co*cx - si*cy, wy = pose->y + si*cx + co*cy;
    if (std::abs(wx) > std::numeric_limits<float>::max() ||
        std::abs(wy) > std::numeric_limits<float>::max()) return 0;
    auto id = nextId.fetch_add(1); if (id > UINT32_MAX) return 0;
    auto d = motion == 2 ? r2DynamicRigidBodyDesc() : motion == 1 ? r2KinematicPositionBasedRigidBodyDesc() : r2FixedRigidBodyDesc();
    d.position.translation = {pose->x,pose->y}; d.position.rotation.angle = pose->angle;
    d.gravityScale = settings->gravityScale; d.linearDamping = settings->linearDamping;
    d.angularDamping = settings->angularDamping; d.canSleep = settings->allowSleep != 0;
    d.ccdEnabled = settings->continuous != 0; d.lockedAxes = settings->freezeRotation ? R2_AXES_MASK_ANG_Z : 0;
    auto c = shape == 0 ? r2CuboidColliderDesc({hx,hy}) : shape == 1 ? r2BallColliderDesc(radius) : r2CapsuleYColliderDesc(hy,radius);
    c.position.translation = {cx,cy}; c.position.rotation.angle = localAngle; c.isSensor = sensor != 0; c.userData.low = id;
    c.activeEvents = R2_COLLISION_EVENTS;
    c.massMode = R2_MASS_TOTAL; c.mass = settings->mass;
    c.friction = settings->friction; c.restitution = settings->restitution;
    c.collisionGroups = {settings->membership,settings->mask,0};
    c.activeCollisionTypes = (R2_COLLISION_TYPES_DEFAULT | R2_COLLISION_TYPES_KINEMATIC_KINEMATIC | R2_COLLISION_TYPES_KINEMATIC_FIXED | R2_COLLISION_TYPES_FIXED_FIXED);
    c.activeHooks = hooksFor(motion);
    auto bh = r2InsertRigidBody(w->raw,&d); if (r2LastStatus() != R2_OK) return 0;
    auto ch = r2InsertCollider(bh,&c);
    if (r2LastStatus() != R2_OK) { r2RemoveRigidBody(bh,1); return 0; }
    w->bodies.emplace(static_cast<uint32_t>(id),Body{bh,{ch},motion});
    w->colliderIds.emplace(colliderKey(ch),ColliderRef{static_cast<uint32_t>(id),0});
    track(w,ch,primitiveOutline(shape,hx,hy,radius,cx,cy,localAngle),motion);
    w->pendingInsert = true; return static_cast<uint32_t>(id);
}
namespace {
// The body's own mass, with the rotational inertia of a 0.5 m disc. Colliders on
// the body add theirs.
bool setOwnMass(Body* b, float mass) {
    R2MassProperties properties{};
    properties.mass = mass; properties.principal_inertia = 0.125f*mass;
    if (r2RigidBody_SetAdditionalMassProperties(b->body,properties,b->motion == 2) != R2_OK ||
        r2RigidBody_RecomputeMassPropertiesFromColliders(b->body) != R2_OK) return false;
    b->ownMass = mass;
    return true;
}
}
extern "C" uint32_t tn_physics2d_create_empty(void* ptr, const TnPose2D* pose, int32_t motion,
    const TnBodySettings2D* settings) {
    if (!settings) return 0;
    auto none = *settings; none.membership = none.mask = 0;
    const auto id = tn_physics2d_create_rotated(ptr,pose,motion,1,0,0,0.001f,1,0,0,&none,0);
    auto b = find(static_cast<World*>(ptr),id);
    if (!b) return 0;
    if (r2Collider_SetEnabled(b->colliders[0],0) != R2_OK || !setOwnMass(b,none.mass)) {
        tn_physics2d_destroy(ptr,id); return 0;
    }
    return id;
}
namespace {
// Additional colliders use the creation material/filter conventions. The offset
// centre stays in body-local axes and localAngle rotates only the shape.
bool addCollider(World* w, uint32_t id, int32_t shape, float hx, float hy, float radius,
    int32_t sensor, float cx, float cy, float localAngle, const TnColliderSettings2D* settings) {
    auto b = find(w,id);
    if (!b || !settings || (sensor != 0 && sensor != 1) || shape < 0 || shape > 2 ||
        !finite(cx,cy) || !std::isfinite(localAngle) ||
        !std::isfinite(settings->mass) || settings->mass <= 0 ||
        !finite(settings->friction,settings->restitution) || settings->friction < 0 ||
        settings->restitution < 0 || settings->restitution > 1 ||
        (shape == 0 && (!finite(hx,hy) || hx <= 0 || hy <= 0)) ||
        (shape != 0 && (!std::isfinite(radius) || radius <= 0)) ||
        (shape == 2 && (!std::isfinite(hy) || hy < 0))) return false;
    auto c = shape == 0 ? r2CuboidColliderDesc({hx,hy}) : shape == 1 ? r2BallColliderDesc(radius) : r2CapsuleYColliderDesc(hy,radius);
    c.position.translation = {cx,cy}; c.position.rotation.angle = localAngle;
    c.isSensor = sensor != 0; c.userData.low = id;
    c.activeEvents = R2_COLLISION_EVENTS;
    c.massMode = R2_MASS_TOTAL; c.mass = settings->mass;
    c.friction = settings->friction; c.restitution = settings->restitution;
    c.collisionGroups = {settings->membership,settings->mask,0};
    c.activeCollisionTypes = (R2_COLLISION_TYPES_DEFAULT | R2_COLLISION_TYPES_KINEMATIC_KINEMATIC | R2_COLLISION_TYPES_KINEMATIC_FIXED | R2_COLLISION_TYPES_FIXED_FIXED);
    c.activeHooks = hooksFor(b->motion);
    auto ch = r2InsertCollider(b->body,&c);
    if (r2LastStatus() != R2_OK) return false;
    // Any later failure rolls this collider back so a call is all-or-nothing.
    auto recompute = r2RigidBody_RecomputeMassPropertiesFromColliders(b->body);
    if (recompute != R2_OK) { r2RemoveCollider(ch,1); return false; }
    w->colliderIds.emplace(colliderKey(ch),ColliderRef{id,static_cast<uint32_t>(b->colliders.size())});
    b->colliders.push_back(ch);
    track(w,ch,primitiveOutline(shape,hx,hy,radius,cx,cy,localAngle),b->motion);
    w->pendingInsert = true;
    return true;
}
}
extern "C" int32_t tn_physics2d_add_collider(void* ptr, uint32_t id, int32_t shape,
    float hx, float hy, float radius, int32_t sensor, float cx, float cy,
    float localAngle, const TnColliderSettings2D* settings) {
    auto w = static_cast<World*>(ptr); auto b = find(w,id);
    if (!b || b->colliders.size() > UINT32_MAX) return -1;
    return addCollider(w,id,shape,hx,hy,radius,sensor,cx,cy,localAngle,settings)
        ? static_cast<int32_t>(b->colliders.size()-1) : -1;
}
namespace {
// Borrowed polygon/chain points stay alive through the insert that reads them.
bool polygonPoints(int32_t shape, const float* xy, int32_t count, std::vector<R2Vector>& points) {
    if (!xy || (shape != 3 && shape != 4) || count < (shape == 3 ? 3 : 2) || count > 4096) return false;
    points.resize(static_cast<size_t>(count));
    for (int32_t i = 0; i < count; ++i) {
        const float x = xy[2*i], y = xy[2*i+1];
        if (!finite(x,y)) return false;
        points[static_cast<size_t>(i)] = {x,y};
    }
    return true;
}
// The creation-convention collider desc for a polygon (convex hull) or chain (open strip).
bool polygonCollider(R2ColliderDesc& c, int32_t shape, const std::vector<R2Vector>& points,
    int32_t sensor, float cx, float cy, float localAngle) {
    c = r2DefaultColliderDesc();
    R2VectorView vertices{points.data(), points.size()};
    if (shape == 3) {
        if (r2ShapeDesc_SetConvexHull(&c.shape, vertices) != R2_OK) return false;
    } else {
        R2EdgeView edges{nullptr, 0};
        if (r2ShapeDesc_SetPolyline(&c.shape, vertices, edges, 0) != R2_OK) return false;
    }
    c.position.translation = {cx,cy}; c.position.rotation.angle = localAngle;
    c.isSensor = sensor != 0;
    return true;
}
tallow_seams::Shape polygonOutline(int32_t shape, const std::vector<R2Vector>& points,
    float cx, float cy, float localAngle) {
    return tallow_seams::place(shape == 3 ? tallow_seams::hull(points) : points,shape == 3,cx,cy,localAngle);
}
}
extern "C" uint32_t tn_physics2d_create_polygon(void* ptr, const TnPose2D* pose, int32_t motion,
    int32_t shape, const float* xy, int32_t count, int32_t sensor, float cx, float cy,
    const TnBodySettings2D* settings, float localAngle) {
    auto w = static_cast<World*>(ptr);
    std::vector<R2Vector> points;
    if (!w || !pose || !settings || (sensor != 0 && sensor != 1) || !finite(cx,cy) ||
        !finite(pose->x,pose->y) || !std::isfinite(localAngle) || !std::isfinite(pose->angle) ||
        motion < 0 || motion > 2 || !polygonPoints(shape, xy, count, points) ||
        !std::isfinite(settings->mass) || settings->mass <= 0 || !std::isfinite(settings->gravityScale) ||
        !finite(settings->linearDamping,settings->angularDamping) || settings->linearDamping < 0 || settings->angularDamping < 0 ||
        !finite(settings->friction,settings->restitution) || settings->friction < 0 || settings->restitution < 0 ||
        settings->restitution > 1) return 0;
    const double co = std::cos(pose->angle), si = std::sin(pose->angle);
    const double wx = pose->x + co*cx - si*cy, wy = pose->y + si*cx + co*cy;
    if (std::abs(wx) > std::numeric_limits<float>::max() ||
        std::abs(wy) > std::numeric_limits<float>::max()) return 0;
    auto id = nextId.fetch_add(1); if (id > UINT32_MAX) return 0;
    auto d = motion == 2 ? r2DynamicRigidBodyDesc() : motion == 1 ? r2KinematicPositionBasedRigidBodyDesc() : r2FixedRigidBodyDesc();
    d.position.translation = {pose->x,pose->y}; d.position.rotation.angle = pose->angle;
    d.gravityScale = settings->gravityScale; d.linearDamping = settings->linearDamping;
    d.angularDamping = settings->angularDamping; d.canSleep = settings->allowSleep != 0;
    d.ccdEnabled = settings->continuous != 0; d.lockedAxes = settings->freezeRotation ? R2_AXES_MASK_ANG_Z : 0;
    R2ColliderDesc c{};
    if (!polygonCollider(c,shape,points,sensor,cx,cy,localAngle)) return 0;
    c.userData.low = id;
    c.activeEvents = R2_COLLISION_EVENTS;
    c.massMode = R2_MASS_TOTAL; c.mass = settings->mass;
    c.friction = settings->friction; c.restitution = settings->restitution;
    c.collisionGroups = {settings->membership,settings->mask,0};
    c.activeCollisionTypes = (R2_COLLISION_TYPES_DEFAULT | R2_COLLISION_TYPES_KINEMATIC_KINEMATIC | R2_COLLISION_TYPES_KINEMATIC_FIXED | R2_COLLISION_TYPES_FIXED_FIXED);
    c.activeHooks = hooksFor(motion);
    auto bh = r2InsertRigidBody(w->raw,&d); if (r2LastStatus() != R2_OK) return 0;
    auto ch = r2InsertCollider(bh,&c);
    if (r2LastStatus() != R2_OK) { r2RemoveRigidBody(bh,1); return 0; }
    w->bodies.emplace(static_cast<uint32_t>(id),Body{bh,{ch},motion});
    w->colliderIds.emplace(colliderKey(ch),ColliderRef{static_cast<uint32_t>(id),0});
    track(w,ch,polygonOutline(shape,points,cx,cy,localAngle),motion);
    w->pendingInsert = true; return static_cast<uint32_t>(id);
}
extern "C" int32_t tn_physics2d_add_collider_polygon(void* ptr, uint32_t id, int32_t shape,
    const float* xy, int32_t count, int32_t sensor, float cx, float cy,
    float localAngle, const TnColliderSettings2D* settings) {
    auto w = static_cast<World*>(ptr); auto b = find(w,id);
    std::vector<R2Vector> points;
    if (!b || b->colliders.size() > UINT32_MAX || !settings || (sensor != 0 && sensor != 1) ||
        !finite(cx,cy) || !std::isfinite(localAngle) || !polygonPoints(shape, xy, count, points) ||
        !std::isfinite(settings->mass) || settings->mass <= 0 ||
        !finite(settings->friction,settings->restitution) || settings->friction < 0 ||
        settings->restitution < 0 || settings->restitution > 1) return -1;
    R2ColliderDesc c{};
    if (!polygonCollider(c,shape,points,sensor,cx,cy,localAngle)) return -1;
    c.userData.low = id;
    c.activeEvents = R2_COLLISION_EVENTS;
    c.massMode = R2_MASS_TOTAL; c.mass = settings->mass;
    c.friction = settings->friction; c.restitution = settings->restitution;
    c.collisionGroups = {settings->membership,settings->mask,0};
    c.activeCollisionTypes = (R2_COLLISION_TYPES_DEFAULT | R2_COLLISION_TYPES_KINEMATIC_KINEMATIC | R2_COLLISION_TYPES_KINEMATIC_FIXED | R2_COLLISION_TYPES_FIXED_FIXED);
    c.activeHooks = hooksFor(b->motion);
    auto ch = r2InsertCollider(b->body,&c);
    if (r2LastStatus() != R2_OK) return -1;
    auto recompute = r2RigidBody_RecomputeMassPropertiesFromColliders(b->body);
    if (recompute != R2_OK) { r2RemoveCollider(ch,1); return -1; }
    w->colliderIds.emplace(colliderKey(ch),ColliderRef{id,static_cast<uint32_t>(b->colliders.size())});
    b->colliders.push_back(ch);
    track(w,ch,polygonOutline(shape,points,cx,cy,localAngle),b->motion);
    w->pendingInsert = true;
    return static_cast<int32_t>(b->colliders.size()-1);
}
extern "C" int32_t tn_physics2d_collider_count(void* ptr, uint32_t id) {
    auto b = find(static_cast<World*>(ptr),id);
    return b && b->colliders.size() <= INT32_MAX ? static_cast<int32_t>(b->colliders.size()) : -1;
}
namespace {
R2ColliderHandle* colliderAt(World* w, uint32_t id, uint32_t index) {
    auto b = find(w,id);
    return b && index < b->colliders.size() ? &b->colliders[index] : nullptr;
}
int32_t setColliderCombine(World* w, uint32_t id, uint32_t index, int32_t rule, bool friction) {
    auto ch = colliderAt(w,id,index);
    if (!ch || rule < 0 || rule > 3) return 0;
    constexpr uint32_t rules[] = {R2_COMBINE_AVERAGE,R2_COMBINE_MIN,R2_COMBINE_MULTIPLY,R2_COMBINE_MAX};
    const auto value = rules[rule];
    const auto old = friction ? r2Collider_FrictionCombineRule(*ch) : r2Collider_RestitutionCombineRule(*ch);
    if (r2LastStatus() != R2_OK) return 0;
    if (old == value) return 1;
    return (friction ? r2Collider_SetFrictionCombineRule(*ch,value) :
                       r2Collider_SetRestitutionCombineRule(*ch,value)) == R2_OK;
}
}
extern "C" int32_t tn_physics2d_collider_friction_combine(void* ptr, uint32_t id, uint32_t index, int32_t rule) {
    return setColliderCombine(static_cast<World*>(ptr),id,index,rule,true);
}
extern "C" int32_t tn_physics2d_collider_restitution_combine(void* ptr, uint32_t id, uint32_t index, int32_t rule) {
    return setColliderCombine(static_cast<World*>(ptr),id,index,rule,false);
}
extern "C" int32_t tn_physics2d_collider_mass(void* ptr, uint32_t id, uint32_t index, float mass) {
    auto w = static_cast<World*>(ptr); auto b = find(w,id); auto ch = colliderAt(w,id,index);
    if (!b || !ch || !std::isfinite(mass) || mass <= 0) return 0;
    const auto old = r2Collider_Mass(*ch);
    if (r2LastStatus() != R2_OK) return 0;
    if (old == mass) return 1;
    // Recompute immediately so an impulse before the next solve sees the total.
    return r2Collider_SetMass(*ch,mass) == R2_OK &&
        r2RigidBody_RecomputeMassPropertiesFromColliders(b->body) == R2_OK &&
        (b->motion != 2 || r2RigidBody_WakeUp(b->body,1) == R2_OK);
}
extern "C" int32_t tn_physics2d_collider_friction(void* ptr, uint32_t id, uint32_t index, float coefficient) {
    auto ch = colliderAt(static_cast<World*>(ptr),id,index);
    if (!ch || !std::isfinite(coefficient) || coefficient < 0) return 0;
    const auto old = r2Collider_Friction(*ch);
    if (r2LastStatus() != R2_OK) return 0;
    return old == coefficient || r2Collider_SetFriction(*ch,coefficient) == R2_OK;
}
extern "C" int32_t tn_physics2d_collider_restitution(void* ptr, uint32_t id, uint32_t index, float coefficient) {
    auto ch = colliderAt(static_cast<World*>(ptr),id,index);
    if (!ch || !std::isfinite(coefficient) || coefficient < 0 || coefficient > 1) return 0;
    const auto old = r2Collider_Restitution(*ch);
    if (r2LastStatus() != R2_OK) return 0;
    return old == coefficient || r2Collider_SetRestitution(*ch,coefficient) == R2_OK;
}
extern "C" int32_t tn_physics2d_collider_filter(void* ptr, uint32_t id, uint32_t index,
    uint32_t membership, uint32_t mask) {
    auto ch = colliderAt(static_cast<World*>(ptr),id,index);
    return ch && r2Collider_SetCollisionGroups(*ch,{membership,mask,0}) == R2_OK;
}
extern "C" int32_t tn_physics2d_collider_sensor(void* ptr, uint32_t id, uint32_t index, int32_t enabled) {
    auto ch = colliderAt(static_cast<World*>(ptr),id,index);
    if (!ch || (enabled != 0 && enabled != 1)) return 0;
    const auto old = r2Collider_IsSensor(*ch);
    if (r2LastStatus() != R2_OK) return 0;
    return (old != 0) == (enabled != 0) || r2Collider_SetSensor(*ch,enabled) == R2_OK;
}
extern "C" int32_t tn_physics2d_filter(void* ptr, uint32_t id, uint32_t membership, uint32_t mask) {
    auto b = find(static_cast<World*>(ptr),id);
    return b && r2Collider_SetCollisionGroups(b->colliders[0], {membership,mask,0}) == R2_OK;
}
extern "C" int32_t tn_physics2d_sensor(void* ptr, uint32_t id, int32_t enabled) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || (enabled != 0 && enabled != 1)) return 0;
    const auto old = r2Collider_IsSensor(b->colliders[0]);
    if (r2LastStatus() != R2_OK) return 0;
    return (old != 0) == (enabled != 0) || r2Collider_SetSensor(b->colliders[0],enabled) == R2_OK;
}
extern "C" int32_t tn_physics2d_friction(void* ptr, uint32_t id, float coefficient) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !std::isfinite(coefficient) || coefficient < 0) return 0;
    const auto old = r2Collider_Friction(b->colliders[0]);
    if (r2LastStatus() != R2_OK) return 0;
    return old == coefficient || r2Collider_SetFriction(b->colliders[0],coefficient) == R2_OK;
}
extern "C" int32_t tn_physics2d_restitution(void* ptr, uint32_t id, float coefficient) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !std::isfinite(coefficient) || coefficient < 0 || coefficient > 1) return 0;
    const auto old = r2Collider_Restitution(b->colliders[0]);
    if (r2LastStatus() != R2_OK) return 0;
    return old == coefficient || r2Collider_SetRestitution(b->colliders[0],coefficient) == R2_OK;
}
namespace {
int32_t setCombine(void* ptr, uint32_t id, int32_t rule, bool friction) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || rule < 0 || rule > 3) return 0;
    constexpr uint32_t rules[] = {R2_COMBINE_AVERAGE,R2_COMBINE_MIN,R2_COMBINE_MULTIPLY,R2_COMBINE_MAX};
    const auto value = rules[rule];
    const auto old = friction ? r2Collider_FrictionCombineRule(b->colliders[0]) :
                                r2Collider_RestitutionCombineRule(b->colliders[0]);
    if (r2LastStatus() != R2_OK) return 0;
    if (old == value) return 1;
    return (friction ? r2Collider_SetFrictionCombineRule(b->colliders[0],value) :
                       r2Collider_SetRestitutionCombineRule(b->colliders[0],value)) == R2_OK;
}
}
extern "C" int32_t tn_physics2d_friction_combine(void* ptr, uint32_t id, int32_t rule) {
    return setCombine(ptr,id,rule,true);
}
extern "C" int32_t tn_physics2d_restitution_combine(void* ptr, uint32_t id, int32_t rule) {
    return setCombine(ptr,id,rule,false);
}
extern "C" int32_t tn_physics2d_gravity_scale(void* ptr, uint32_t id, float scale) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !std::isfinite(scale)) return 0;
    const auto old = r2RigidBody_GravityScale(b->body);
    if (r2LastStatus() != R2_OK) return 0;
    return old == scale || r2RigidBody_SetGravityScale(b->body,scale,b->motion == 2) == R2_OK;
}
namespace {
int32_t setDamping(void* ptr, uint32_t id, float coefficient, bool angular) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !std::isfinite(coefficient) || coefficient < 0) return 0;
    const auto old = angular ? r2RigidBody_AngularDamping(b->body) : r2RigidBody_LinearDamping(b->body);
    if (r2LastStatus() != R2_OK) return 0;
    if (old == coefficient) return 1;
    const auto result = angular ? r2RigidBody_SetAngularDamping(b->body,coefficient) :
                                 r2RigidBody_SetLinearDamping(b->body,coefficient);
    return result == R2_OK && (b->motion != 2 || r2RigidBody_WakeUp(b->body,1) == R2_OK);
}
}
extern "C" int32_t tn_physics2d_linear_damping(void* ptr, uint32_t id, float coefficient) {
    return setDamping(ptr,id,coefficient,false);
}
extern "C" int32_t tn_physics2d_angular_damping(void* ptr, uint32_t id, float coefficient) {
    return setDamping(ptr,id,coefficient,true);
}
extern "C" int32_t tn_physics2d_continuous(void* ptr, uint32_t id, int32_t enabled) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || (enabled != 0 && enabled != 1)) return 0;
    const auto old = r2RigidBody_IsCcdEnabled(b->body);
    if (r2LastStatus() != R2_OK) return 0;
    if ((old != 0) == (enabled != 0)) return 1;
    return r2RigidBody_SetCcdEnabled(b->body,enabled) == R2_OK &&
        (b->motion != 2 || r2RigidBody_WakeUp(b->body,1) == R2_OK);
}
extern "C" int32_t tn_physics2d_freeze_rotation(void* ptr, uint32_t id, int32_t enabled) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || (enabled != 0 && enabled != 1)) return 0;
    const auto old = r2RigidBody_LockedAxes(b->body);
    if (r2LastStatus() != R2_OK) return 0;
    const auto axes = enabled ? old | R2_AXES_MASK_ANG_Z : old & ~R2_AXES_MASK_ANG_Z;
    if (old == axes) return 1;
    if (r2RigidBody_SetLockedAxes(b->body,static_cast<uint8_t>(axes),b->motion == 2) != R2_OK) return 0;
    // Rapier locks inertia, not an existing velocity. A dynamic freeze stops
    // spin now; unlocking never resurrects it. Kinematic targets remain free.
    return !enabled || b->motion != 2 || r2RigidBody_SetAngvel(b->body,0,0) == R2_OK;
}
extern "C" int32_t tn_physics2d_mass(void* ptr, uint32_t id, float mass) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !std::isfinite(mass) || mass <= 0) return 0;
    if (b->ownMass > 0) return b->ownMass == mass || setOwnMass(b,mass);
    const auto old = r2Collider_Mass(b->colliders[0]);
    if (r2LastStatus() != R2_OK) return 0;
    if (old == mass) return 1;
    // Match the single-collider creation contract. Recompute immediately so an
    // impulse issued before the next solve already uses the new mass/inertia.
    return r2Collider_SetMass(b->colliders[0],mass) == R2_OK &&
        r2RigidBody_RecomputeMassPropertiesFromColliders(b->body) == R2_OK &&
        (b->motion != 2 || r2RigidBody_WakeUp(b->body,1) == R2_OK);
}
extern "C" int32_t tn_physics2d_allow_sleep(void* ptr, uint32_t id, int32_t enabled) {
    auto b = find(static_cast<World*>(ptr),id);
    return b && (enabled == 0 || enabled == 1) &&
        r2RigidBody_SetCanSleep(b->body,enabled) == R2_OK;
}
extern "C" int32_t tn_physics2d_motion(void* ptr, uint32_t id, int32_t motion) {
    auto w = static_cast<World*>(ptr); auto b = find(w,id);
    if (!b || motion < 0 || motion > 2) return 0;
    if (b->motion == motion) return 1;
    auto type = motion == 2 ? R2_DYNAMIC : motion == 1 ? R2_KINEMATIC_POSITION_BASED : R2_FIXED;
    const auto linear = r2RigidBody_Linvel(b->body);
    const auto angular = r2RigidBody_Angvel(b->body);
    // Position-based kinematics ignore velocity setters. Clear a departing
    // dynamic owner's motion before changing type, restoring it on failure.
    if (b->motion == 2) {
        r2RigidBody_SetLinvel(b->body,{0,0},0);
        r2RigidBody_SetAngvel(b->body,0,0);
    }
    if (r2RigidBody_SetBodyType(b->body,type,1) != R2_OK) {
        if (b->motion == 2) {
            r2RigidBody_SetLinvel(b->body,linear,0);
            r2RigidBody_SetAngvel(b->body,angular,0);
        }
        return 0;
    }
    const auto pose = r2RigidBody_Position(b->body);
    r2RigidBody_SetLinvel(b->body,{0,0},0);
    r2RigidBody_SetAngvel(b->body,0,0);
    r2RigidBody_ResetForces(b->body,0);
    r2RigidBody_ResetTorques(b->body,0);
    if (motion == 1) r2RigidBody_SetNextKinematicPosition(b->body,pose);
    for (auto collider : b->colliders) r2Collider_SetActiveHooks(collider,hooksFor(motion));
    b->motion = motion; w->seamsDirty = true; w->pendingInsert = true; return 1;
}
extern "C" int32_t tn_physics2d_status(void* ptr, uint32_t id) {
    auto b = find(static_cast<World*>(ptr),id); if (!b) return -1;
    return (r2RigidBody_IsSleeping(b->body) ? 1 : 0) | (r2RigidBody_IsCcdEnabled(b->body) ? 2 : 0) |
        (b->motion == 2 ? 4 : b->motion == 1 ? 8 : 16);
}
extern "C" int32_t tn_physics2d_velocity(void* ptr, uint32_t id, TnVelocity2D* out) {
    if (out) *out = {};
    auto b = find(static_cast<World*>(ptr),id); if (!b || !out) return 0;
    auto v = r2RigidBody_Linvel(b->body); auto a = r2RigidBody_Angvel(b->body);
    if (r2LastStatus() != R2_OK) return 0;
    *out = {v.x,v.y,a}; return 1;
}
extern "C" int32_t tn_physics2d_set_velocity(void* ptr, uint32_t id, const TnVelocity2D* v) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || !v || !finite(v->x,v->y) || !std::isfinite(v->angular) || b->motion != 2) return 0;
    const auto axes = r2RigidBody_LockedAxes(b->body);
    if (r2LastStatus() != R2_OK) return 0;
    const auto angular = (axes & R2_AXES_MASK_ANG_Z) ? 0 : v->angular;
    return r2RigidBody_SetLinvel(b->body,{v->x,v->y},1) == R2_OK && r2RigidBody_SetAngvel(b->body,angular,1) == R2_OK;
}
extern "C" int32_t tn_physics2d_push(void* ptr, uint32_t id, int32_t op, float x, float y) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || b->motion != 2 || !finite(x,y)) return 0;
    if (op == 0) return r2RigidBody_AddForce(b->body,{x,y},1) == R2_OK;
    if (op == 1) return r2RigidBody_ApplyImpulse(b->body,{x,y},1) == R2_OK;
    if (op == 2) return r2RigidBody_AddTorque(b->body,x,1) == R2_OK;
    if (op == 3) return r2RigidBody_ApplyTorqueImpulse(b->body,x,1) == R2_OK;
    return 0;
}
extern "C" int32_t tn_physics2d_push_at_point(void* ptr, uint32_t id, int32_t op,
    float x, float y, float px, float py) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || b->motion != 2 || (op != 0 && op != 1) || !finite(x,y) || !finite(px,py)) return 0;
    // Validate the provider's float lever-arm arithmetic before any force or
    // impulse is applied. Finite input coordinates alone do not prevent overflow.
    const auto center = r2RigidBody_CenterOfMass(b->body);
    if (r2LastStatus() != R2_OK || !finite(center.x,center.y)) return 0;
    const float rx = px-center.x, ry = py-center.y;
    const float tx = rx*y, ty = ry*x;
    if (!finite(rx,ry) || !finite(tx,ty) || !std::isfinite(tx-ty)) return 0;
    return (op == 0 ? r2RigidBody_AddForceAtPoint(b->body,{x,y},{px,py},1) :
                      r2RigidBody_ApplyImpulseAtPoint(b->body,{x,y},{px,py},1)) == R2_OK;
}
extern "C" int32_t tn_physics2d_sleep(void* ptr, uint32_t id, int32_t op) {
    auto b = find(static_cast<World*>(ptr),id); if (!b || b->motion != 2) return 0;
    if (op == 0) {
        const auto allowed = r2RigidBody_CanSleep(b->body);
        return r2LastStatus() == R2_OK && allowed && r2RigidBody_Sleep(b->body) == R2_OK;
    }
    if (op == 1) return r2RigidBody_WakeUp(b->body,1) == R2_OK;
    if (op == 2) return r2RigidBody_IsSleeping(b->body);
    return 0;
}
extern "C" int32_t tn_physics2d_target(void* ptr, uint32_t id, const TnPose2D* p) {
    auto b = find(static_cast<World*>(ptr),id);
    if (!b || b->motion != 1 || !p || !finite(p->x,p->y) || !std::isfinite(p->angle)) return 0;
    R2Pose pose{}; pose.translation = {p->x,p->y}; pose.rotation.angle = p->angle;
    return r2RigidBody_SetNextKinematicPosition(b->body,pose) == R2_OK;
}
extern "C" int32_t tn_physics2d_ray_hit(void* ptr, float x, float y, float dx, float dy, float distance,
    uint32_t mask, uint32_t exclude, int32_t sensors, TnQueryHit2D* out) {
    if (out) *out = {};
    auto w = static_cast<World*>(ptr);
    if (!w || !out || !finite(x,y) || !finite(dx,dy) || !std::isfinite(distance) || distance <= 0 ||
        std::abs(dx*dx+dy*dy-1) > 0.001f || (exclude && !find(w,exclude)) || !tn_physics2d_refresh(ptr,0)) return 0;
    auto options = queryOptions(w,&mask,exclude,sensors);
    auto h = r2CastRay(w->raw,&options,{x,y},{dx,dy},distance,1);
    if (r2LastStatus() != R2_OK) return 0;
    const auto ref = colliderRefOf(w,h.collider);
    *out = {ref.body,h.time_of_impact,x+dx*h.time_of_impact,y+dy*h.time_of_impact,h.normal.x,h.normal.y,ref.index};
    return out->body != 0;
}
extern "C" int32_t tn_physics2d_ray_all(void* ptr, float x, float y, float dx, float dy, float distance,
    uint32_t mask, uint32_t exclude, int32_t sensors, TnQueryHit2D* out, int32_t capacity) {
    auto w = static_cast<World*>(ptr);
    if (!w || capacity < 0 || (capacity && !out) || !finite(x,y) || !finite(dx,dy) ||
        !std::isfinite(distance) || distance <= 0 || std::abs(dx*dx+dy*dy-1) > 0.001f ||
        !finite(x+dx*distance,y+dy*distance) || (sensors != 0 && sensors != 1) ||
        (exclude && !find(w,exclude)) || !tn_physics2d_refresh(ptr,0)) return -1;
    auto options = queryOptions(w,&mask,exclude,sensors);
    auto n = r2IntersectRay(w->raw,&options,{x,y},{dx,dy},distance,1,nullptr,0);
    if (r2LastStatus() != R2_OK || n > INT32_MAX) return -1;
    // Collect all before truncation: provider traversal order is unspecified.
    std::vector<R2RayHit> found(n);
    auto copied = r2IntersectRay(w->raw,&options,{x,y},{dx,dy},distance,1,found.data(),n);
    if (r2LastStatus() != R2_OK || copied != n) return -1;
    std::vector<TnQueryHit2D> hits;
    hits.reserve(n);
    for (const auto& h : found) {
        const auto ref = colliderRefOf(w,h.collider);
        const float px = x+dx*h.time_of_impact, py = y+dy*h.time_of_impact;
        if (!ref.body || !std::isfinite(h.time_of_impact) || h.time_of_impact < 0 || h.time_of_impact > distance ||
            !finite(px,py) || !finite(h.normal.x,h.normal.y)) return -1;
        hits.push_back({ref.body,h.time_of_impact,px,py,h.normal.x,h.normal.y,ref.index});
    }
    std::sort(hits.begin(),hits.end(),[](const auto& a, const auto& b) {
        return a.distance < b.distance || (a.distance == b.distance && a.body < b.body);
    });
    std::copy_n(hits.begin(),std::min(n,static_cast<size_t>(capacity)),out);
    return static_cast<int32_t>(n);
}
extern "C" int32_t tn_physics2d_query_shape(void* ptr, const TnPose2D* p, int32_t shape, float hx, float hy,
    float radius, float dx, float dy, float distance, uint32_t mask, uint32_t exclude, int32_t sensors,
    TnQueryHit2D* hits, int32_t capacity) {
    auto w = static_cast<World*>(ptr);
    if (!w || !p || capacity < 0 || (capacity && !hits) || !finite(p->x,p->y) || !std::isfinite(p->angle) ||
        !finite(dx,dy) || !std::isfinite(distance) || distance < 0 || shape < 0 || shape > 2 ||
        (shape == 0 && (!finite(hx,hy) || hx <= 0 || hy <= 0)) ||
        (shape != 0 && (!std::isfinite(radius) || radius <= 0)) ||
        (shape == 2 && (!std::isfinite(hy) || hy < 0)) ||
        (distance > 0 && std::abs(dx*dx+dy*dy-1) > 0.001f) ||
        (exclude && !find(w,exclude)) || !tn_physics2d_refresh(ptr,0)) return -1;
    auto s = shape == 0 ? r2CuboidSharedShape({hx,hy}) : shape == 1 ? r2BallSharedShape(radius) :
             r2CapsuleSharedShape({0,-hy},{0,hy},radius);
    if (!s) return -1;
    auto options = queryOptions(w,&mask,exclude,sensors);
    R2Pose pose{}; pose.translation = {p->x,p->y}; pose.rotation.angle = p->angle;
    int count = 0;
    if (distance == 0) {
        auto n = r2IntersectShape(w->raw,&options,pose,s,nullptr,0);
        std::vector<R2ColliderHandle> found(n);
        r2IntersectShape(w->raw,&options,pose,s,found.data(),n);
        if (r2LastStatus() == R2_OK) {
            count = static_cast<int>(n);
            for (int i=0; i<count && i<capacity; ++i) {
                const auto ref = colliderRefOf(w,found[i]);
                hits[i] = {ref.body,0,p->x,p->y,0,0,ref.index};
            }
        } else count = -1;
    } else {
        auto cast = r2DefaultShapeCastOptions(); cast.max_time_of_impact = distance;
        auto h = r2CastShape(w->raw,&options,pose,{dx,dy},s,cast);
        if (r2LastStatus() == R2_OK) {
            count = 1;
            if (capacity) {
                const auto ref = colliderRefOf(w,h.collider);
                hits[0] = {ref.body,h.time_of_impact,h.witness1.x,h.witness1.y,h.normal1.x,h.normal1.y,ref.index};
            }
        } else if (r2LastStatus() != R2_NOT_FOUND) count = -1;
    }
    r2FreeSharedShape(s); return count;
}
extern "C" int32_t tn_physics2d_debug_lines(void* ptr, uint32_t mode, TnDebugLine2D* out, int32_t capacity) {
    auto w = static_cast<World*>(ptr);
    if (!w || capacity < 0 || (capacity && !out) || (mode & ~127u)) return -1;
    auto n = r2DebugRender(w->raw,mode,nullptr,0);
    if (r2LastStatus() != R2_OK || n > INT32_MAX) return -1;
    std::vector<R2DebugLine> lines(std::min(n,static_cast<size_t>(capacity)));
    r2DebugRender(w->raw,mode,lines.data(),lines.size());
    if (r2LastStatus() != R2_OK && r2LastStatus() != R2_BUFFER_TOO_SMALL) return -1;
    for (size_t i=0; i<lines.size(); ++i) out[i] = {lines[i].a.x,lines[i].a.y,lines[i].b.x,lines[i].b.y};
    return static_cast<int32_t>(n);
}
extern "C" int32_t tn_physics2d_contacts(void* ptr, TnContact2D* out, int32_t capacity) {
    auto w = static_cast<World*>(ptr); if (!w || capacity < 0 || (capacity && !out)) return -1;
    auto n = r2ActiveContactSummaries(w->raw,0,nullptr,0);
    std::vector<R2ContactSummary> contacts(n);
    r2ActiveContactSummaries(w->raw,0,contacts.data(),n);
    if (r2LastStatus() != R2_OK) return -1;
    int count = 0;
    for (const auto& c : contacts) {
        auto pair = r2ContactPair(c.collider1,c.collider2);
        if (count < capacity) {
            const auto a = colliderRefOf(w,c.collider1), b = colliderRefOf(w,c.collider2);
            out[count] = {a.body,b.body,c.point.x,c.point.y,c.normal.x,c.normal.y,pair.total_impulse_magnitude,0,a.index,b.index};
        }
        ++count;
    }
    n = r2IntersectionPairs(w->raw,nullptr,0);
    std::vector<R2IntersectionPair> sensors(n); r2IntersectionPairs(w->raw,sensors.data(),n);
    if (r2LastStatus() != R2_OK) return -1;
    for (const auto& c : sensors) if (c.intersecting) {
        if (count < capacity) {
            const auto a = colliderRefOf(w,c.collider1), b = colliderRefOf(w,c.collider2);
            out[count] = {a.body,b.body,0,0,0,0,0,1,a.index,b.index};
        }
        ++count;
    }
    return count;
}
extern "C" int32_t tn_physics2d_pair_events(void* ptr, TnPairEvent2D* out, int32_t capacity) {
    auto w = static_cast<World*>(ptr);
    if (!w || capacity < 0 || (capacity && !out) || w->events.size() > INT32_MAX) return -1;
    auto count = static_cast<int32_t>(w->events.size());
    if (capacity) std::copy_n(w->events.begin(),std::min(count,capacity),out);
    return count;
}
extern "C" int32_t tn_physics2d_body_contacts(void* ptr, uint32_t id, TnContactPeer2D* out, int32_t capacity) {
    auto w = static_cast<World*>(ptr); auto body = find(w,id);
    if (!w || !body || capacity < 0 || (capacity && !out)) return -1;
    std::vector<uint32_t> peers;
    for (auto collider : body->colliders) {
        auto count = r2Collider_ContactPairs(collider,nullptr,0);
        if (r2LastStatus() != R2_OK) return -1;
        std::vector<R2ContactPair> pairs(count);
        r2Collider_ContactPairs(collider,pairs.data(),pairs.size());
        if (r2LastStatus() != R2_OK) return -1;
        for (const auto& pair : pairs) {
            if (!pair.has_any_active_contact) continue;
            // The queried collider is always one side; the peer is the other.
            const auto other = colliderKey(pair.collider1) == colliderKey(collider) ? pair.collider2 : pair.collider1;
            const auto ref = findCollider(w,other);
            if (!ref || ref->body == 0 || ref->body == id) continue;
            // A sensor does not support or push anything, so it never wakes a sleeper.
            if (r2Collider_IsSensor(other) != 0) continue;
            peers.push_back(ref->body);
        }
    }
    std::sort(peers.begin(),peers.end());
    peers.erase(std::unique(peers.begin(),peers.end()),peers.end());
    if (peers.size() > INT32_MAX) return -1;
    const auto total = static_cast<int32_t>(peers.size());
    const auto written = std::min<int32_t>(total,capacity);
    for (int32_t i=0; i<written; ++i) out[i] = {peers[i]};
    return total;
}
extern "C" int32_t tn_physics2d_wake(void* ptr, uint32_t id) {
    auto body = find(static_cast<World*>(ptr),id);
    if (!body) return 0;
    // Only dynamics sleep; waking a static/kinematic handle is already satisfied.
    return body->motion != 2 || r2RigidBody_WakeUp(body->body,1) == R2_OK;
}
static uint32_t createJoint(void* ptr, uint32_t a, uint32_t b, int32_t kind,
    float ax, float ay, float bx, float by, float length, float stiffness, float damping, int32_t collide,
    float frameA, float frameB) {
    auto w = static_cast<World*>(ptr); auto ba = find(w,a); auto bb = find(w,b);
    if (!ba || !bb || a == b || kind < 0 || kind > 4 || !finite(ax,ay) || !finite(bx,by) ||
        !finite(length,stiffness) || !std::isfinite(damping) || length < 0 || stiffness < 0 || damping < 0 ||
        (ba->motion != 2 && bb->motion != 2)) return 0;
    auto desc = kind == 0 ? r2FixedJointDesc() : kind == 1 ? r2RevoluteJointDesc() :
                kind == 2 ? r2PrismaticJointDesc({1,0}) : kind == 3 ? r2RopeJointDesc(length) : r2SpringJointDesc(length,stiffness,damping);
    desc.localFrame1.translation = {ax,ay}; desc.localFrame2.translation = {bx,by}; desc.contactsEnabled = collide != 0;
    desc.localFrame1.rotation.angle = frameA; desc.localFrame2.rotation.angle = frameB;
    auto id = nextId.fetch_add(1); if (id > UINT32_MAX) return 0;
    auto h = r2InsertImpulseJoint(ba->body,bb->body,&desc); if (r2LastStatus() != R2_OK) return 0;
    w->joints.emplace(static_cast<uint32_t>(id),Joint{h,a,b,kind}); w->pendingInsert = true;
    return static_cast<uint32_t>(id);
}
extern "C" uint32_t tn_physics2d_joint(void* ptr, uint32_t a, uint32_t b, int32_t kind,
    float ax, float ay, float bx, float by, float length, float stiffness, float damping, int32_t collide) {
    return createJoint(ptr,a,b,kind,ax,ay,bx,by,length,stiffness,damping,collide,0,0);
}
extern "C" uint32_t tn_physics2d_slider(void* ptr, uint32_t a, uint32_t b,
    float ax, float ay, float bx, float by, float axisAx, float axisAy, float axisBx, float axisBy, int32_t collide) {
    // atan2 avoids overflow/underflow from normalizing finite, nonzero vectors.
    if (!finite(axisAx,axisAy) || !finite(axisBx,axisBy) ||
        (axisAx == 0 && axisAy == 0) || (axisBx == 0 && axisBy == 0) ||
        (collide != 0 && collide != 1)) return 0;
    return createJoint(ptr,a,b,2,ax,ay,bx,by,0,0,0,collide,
        std::atan2(axisAy,axisAx),std::atan2(axisBy,axisBx));
}
extern "C" uint32_t tn_physics2d_fixed(void* ptr, uint32_t a, uint32_t b,
    const TnPose2D* frameA, const TnPose2D* frameB, int32_t collide) {
    if (!frameA || !frameB || !finite(frameA->angle,frameB->angle) ||
        (collide != 0 && collide != 1)) return 0;
    return createJoint(ptr,a,b,0,frameA->x,frameA->y,frameB->x,frameB->y,
        0,0,0,collide,frameA->angle,frameB->angle);
}
extern "C" int32_t tn_physics2d_joint_controls(void* ptr, uint32_t id, const TnJointControls2D* c) {
    auto w = static_cast<World*>(ptr);
    if (!w) return 1;
    auto it = w->joints.find(id);
    if (it == w->joints.end()) return 1;
    if (it->second.kind != 1 && it->second.kind != 2) return 2;
    if (!c || (c->limitEnabled != 0 && c->limitEnabled != 1) ||
        (c->motorEnabled != 0 && c->motorEnabled != 1) || !finite(c->min,c->max) ||
        !finite(c->targetPosition,c->targetVelocity) || !finite(c->stiffness,c->damping) ||
        !std::isfinite(c->maxForce) || c->min > c->max || c->stiffness < 0 || c->damping < 0 || c->maxForce < 0) return 3;
    // Edit a value copy, then publish once. Never partially apply valid limits
    // followed by a rejected motor, nor wake a body on invalid input.
    auto desc = r2ImpulseJoint_Desc(it->second.handle);
    if (r2LastStatus() != R2_OK) return 4;
    const uint32_t axis = it->second.kind == 1 ? R2_AXIS_ANG_X : R2_AXIS_LIN_X;
    const uint8_t bit = static_cast<uint8_t>(1u << axis);
    desc.limitAxes = c->limitEnabled ? bit : 0;
    desc.motorAxes = c->motorEnabled ? bit : 0;
    desc.limits[axis] = {c->min,c->max};
    desc.motors[axis] = {c->targetVelocity,c->targetPosition,c->stiffness,c->damping,c->maxForce,R2_MOTOR_FORCE_BASED};
    return r2ImpulseJoint_SetDesc(it->second.handle,&desc,1) == R2_OK ? 0 : 4;
}
extern "C" int32_t tn_physics2d_joint_status(void* ptr, uint32_t id) {
    auto w = static_cast<World*>(ptr);
    return w ? (w->joints.contains(id) ? 1 : 0) : -1;
}
extern "C" int32_t tn_physics2d_destroy_joint(void* ptr, uint32_t id) {
    auto w = static_cast<World*>(ptr); if (!w) return 0;
    auto it = w->joints.find(id); if (it == w->joints.end()) return 0;
    if (r2RemoveImpulseJoint(it->second.handle,1) != R2_OK) return 0;
    w->joints.erase(it); return 1;
}
// ---- exact state ----
namespace {
constexpr uint32_t StateMagic = 0x31533252; // "R2S1"
struct StateWriter {
    std::vector<uint8_t>& out;
    template <class T> void put(T value) {
        const auto at = out.size(); out.resize(at+sizeof(T)); std::memcpy(out.data()+at,&value,sizeof(T));
    }
};
struct StateReader {
    const uint8_t* at; size_t left; bool ok = true;
    template <class T> T get() {
        T value{};
        if (left < sizeof(T)) { ok = false; left = 0; return value; }
        std::memcpy(&value,at,sizeof(T)); at += sizeof(T); left -= sizeof(T); return value;
    }
    // A count of things at least `size` bytes each.
    uint32_t count(size_t size) {
        const auto n = get<uint32_t>();
        if (n > left/size) { ok = false; return 0; }
        return n;
    }
};
}
/* The solver's own state and, for another machine (shared), what this layer keeps beside it. */
extern "C" const uint8_t* tn_physics2d_state_save(void* ptr, int32_t shared, int64_t* size) {
    if (size) *size = 0;
    auto w = static_cast<World*>(ptr);
    if (!w || !size) return nullptr;
    auto bytes = r2SerializeWorld(w->raw);
    if (!bytes) return nullptr;
    const auto view = r2Bytes_Data(bytes);
    w->state.clear();
    StateWriter out{w->state};
    out.put(StateMagic); out.put<uint8_t>(shared != 0); out.put<uint8_t>(w->stepped); out.put<uint8_t>(w->pendingInsert);
    out.put<uint64_t>(view.count);
    w->state.insert(w->state.end(),view.data,view.data+view.count);
    r2FreeBytes(bytes);
    if (shared) {
        if (!w->shared) { w->shared = true; w->seamsDirty = true; }
        out.put<uint32_t>(static_cast<uint32_t>(w->bodies.size()));
        for (const auto& [id,body] : w->bodies) {
            out.put(id); out.put(body.body.index); out.put(body.body.generation); out.put(body.motion); out.put(body.ownMass);
            out.put<uint32_t>(static_cast<uint32_t>(body.colliders.size()));
            for (const auto collider : body.colliders) {
                out.put(collider.index); out.put(collider.generation);
                const auto found = w->shapes.find(colliderKey(collider));
                const bool has = found != w->shapes.end();
                out.put<uint8_t>(has && found->second.solid); out.put(has ? found->second.radius : 0.0f);
                out.put<uint32_t>(has ? static_cast<uint32_t>(found->second.vertices.size()) : 0u);
                if (has) for (const auto v : found->second.vertices) { out.put(v.x); out.put(v.y); }
            }
        }
        out.put<uint32_t>(static_cast<uint32_t>(w->joints.size()));
        for (const auto& [id,joint] : w->joints) {
            out.put(id); out.put(joint.handle.index); out.put(joint.handle.generation);
            out.put(joint.a); out.put(joint.b); out.put(joint.kind);
        }
    }
    *size = static_cast<int64_t>(w->state.size());
    return w->state.data();
}
/* Local state (count < 0): this world, with the same bodies and joints as when it was saved. Shared state: another
   machine's; from[i] there is to[i] here, and what is not listed is left out. Unchanged on failure. */
extern "C" int32_t tn_physics2d_state_restore(void* ptr, const uint8_t* data, int64_t size,
    const uint32_t* from, const uint32_t* to, int32_t count) {
    auto w = static_cast<World*>(ptr);
    if (!w || !data || size <= 0 || (count > 0 && (!from || !to))) return 0;
    StateReader in{data,static_cast<size_t>(size)};
    if (in.get<uint32_t>() != StateMagic) return 0;
    const bool shared = in.get<uint8_t>() != 0;
    if (shared != (count >= 0)) return 0;
    const bool stepped = in.get<uint8_t>() != 0, pendingInsert = in.get<uint8_t>() != 0;
    const auto length = in.get<uint64_t>();
    if (!in.ok || length > in.left) return 0;
    auto raw = r2DeserializeWorld(in.at,static_cast<size_t>(length));
    if (!raw) return 0;
    in.at += length; in.left -= static_cast<size_t>(length);
    std::unordered_map<uint32_t, Body> bodies;
    std::unordered_map<uint32_t, Joint> joints;
    std::unordered_map<uint64_t, tallow_seams::Shape> shapes;
    std::unordered_map<uint64_t, ColliderRef> colliderIds;
    if (shared) {
        std::unordered_map<uint32_t, uint32_t> names;
        for (int32_t i = 0; i < count; ++i) names[from[i]] = to[i];
        std::vector<R2RigidBodyHandle> unknown;
        for (auto n = in.count(24); in.ok && n > 0; --n) {
            const auto id = in.get<uint32_t>();
            Body body{};
            body.body.world = raw; body.body.index = in.get<uint32_t>(); body.body.generation = in.get<uint32_t>();
            body.motion = in.get<int32_t>(); body.ownMass = in.get<float>();
            const auto name = names.find(id);
            const bool known = name != names.end();
            for (auto c = in.count(17); in.ok && c > 0; --c) {
                R2ColliderHandle collider{};
                collider.world = raw; collider.index = in.get<uint32_t>(); collider.generation = in.get<uint32_t>();
                tallow_seams::Shape shape{};
                shape.solid = in.get<uint8_t>() != 0; shape.radius = in.get<float>();
                for (auto v = in.count(8); in.ok && v > 0; --v) {
                    const auto x = in.get<float>(), y = in.get<float>();
                    shape.vertices.push_back({x,y});
                }
                if (!known) continue;
                r2Collider_Parent(collider);
                if (r2LastStatus() != R2_OK) in.ok = false;
                colliderIds[colliderKey(collider)] = {name->second,static_cast<uint32_t>(body.colliders.size())};
                if (!shape.vertices.empty()) shapes[colliderKey(collider)] = std::move(shape);
                body.colliders.push_back(collider);
            }
            r2RigidBody_Position(body.body);
            if (r2LastStatus() != R2_OK || body.motion < 0 || body.motion > 2 || (known && body.colliders.empty())) in.ok = false;
            if (known) bodies[name->second] = std::move(body); else unknown.push_back(body.body);
        }
        for (auto n = in.count(24); in.ok && n > 0; --n) {
            const auto id = in.get<uint32_t>();
            Joint joint{};
            joint.handle.world = raw; joint.handle.index = in.get<uint32_t>(); joint.handle.generation = in.get<uint32_t>();
            const auto a = names.find(in.get<uint32_t>()), b = names.find(in.get<uint32_t>());
            joint.kind = in.get<int32_t>();
            r2ImpulseJoint_Desc(joint.handle);
            if (r2LastStatus() != R2_OK) { in.ok = false; break; }
            const auto name = names.find(id);
            if (name == names.end() || a == names.end() || b == names.end()) { r2RemoveImpulseJoint(joint.handle,1); continue; }
            joint.a = a->second; joint.b = b->second;
            joints[name->second] = joint;
        }
        if (!in.ok || in.left != 0) { r2FreeWorld(raw); return 0; }
        for (const auto body : unknown) r2RemoveRigidBody(body,1);
    }
    r2FreeWorld(w->raw);
    w->raw = raw;
    if (shared) {
        w->bodies = std::move(bodies); w->joints = std::move(joints); w->shapes = std::move(shapes);
        w->colliderIds = std::move(colliderIds); w->removedColliders.clear();
        w->shared = true;
    } else {
        for (auto& item : w->bodies) {
            item.second.body.world = raw;
            for (auto& collider : item.second.colliders) collider.world = raw;
        }
        for (auto& item : w->joints) item.second.handle.world = raw;
    }
    // The outline index holds handles of the old world.
    w->seamsDirty = true;
    w->events.clear(); r2EventCollector_Clear(w->collector);
    w->stepped = stepped; w->pendingInsert = pendingInsert;
    return 1;
}
#else
// Builds without a target archive keep the provider unlisted, with every symbol linkable.
extern "C" const uint8_t* tn_physics2d_state_save(void*,int32_t,int64_t* size) { if (size) *size = 0; return nullptr; }
extern "C" int32_t tn_physics2d_state_restore(void*,const uint8_t*,int64_t,const uint32_t*,const uint32_t*,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_available() { return 0; }
extern "C" void* tn_physics2d_new() { return nullptr; }
extern "C" void tn_physics2d_free(void*) {}
extern "C" uint32_t tn_physics2d_body(void*,float,float,float,int32_t,int32_t,float,float,float,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_destroy(void*,uint32_t) { return 0; }
extern "C" int32_t tn_physics2d_pose(void*,uint32_t,TnPose2D* p) { if (p) *p = {}; return 0; }
extern "C" int32_t tn_physics2d_set_pose(void*,uint32_t,const TnPose2D*) { return 0; }
extern "C" int32_t tn_physics2d_gravity(void*,float,float) { return 0; }
extern "C" int32_t tn_physics2d_step(void*,float) { return 0; }
extern "C" int32_t tn_physics2d_benchmark_budget(void*,uint32_t,uint32_t) { return 0; }
extern "C" int32_t tn_physics2d_refresh(void*,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_pair(void*,uint32_t,uint32_t,int32_t) { return 0; }
extern "C" uint32_t tn_physics2d_ray(void*,float,float,float,float,float,float* d) { if (d) *d = 0; return 0; }
extern "C" uint32_t tn_physics2d_create_rotated(void*,const TnPose2D*,int32_t,int32_t,float,float,float,int32_t,float,float,const TnBodySettings2D*,float) { return 0; }
extern "C" uint32_t tn_physics2d_create(void*,const TnPose2D*,int32_t,int32_t,float,float,float,int32_t,float,float,const TnBodySettings2D*) { return 0; }
extern "C" uint32_t tn_physics2d_create_empty(void*,const TnPose2D*,int32_t,const TnBodySettings2D*) { return 0; }
extern "C" int32_t tn_physics2d_add_collider(void*,uint32_t,int32_t,float,float,float,int32_t,float,float,float,const TnColliderSettings2D*) { return -1; }
extern "C" uint32_t tn_physics2d_create_polygon(void*,const TnPose2D*,int32_t,int32_t,const float*,int32_t,int32_t,float,float,const TnBodySettings2D*,float) { return 0; }
extern "C" int32_t tn_physics2d_add_collider_polygon(void*,uint32_t,int32_t,const float*,int32_t,int32_t,float,float,float,const TnColliderSettings2D*) { return -1; }
extern "C" int32_t tn_physics2d_collider_count(void*,uint32_t) { return -1; }
extern "C" int32_t tn_physics2d_collider_mass(void*,uint32_t,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_collider_friction(void*,uint32_t,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_collider_restitution(void*,uint32_t,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_collider_friction_combine(void*,uint32_t,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_collider_restitution_combine(void*,uint32_t,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_collider_filter(void*,uint32_t,uint32_t,uint32_t,uint32_t) { return 0; }
extern "C" int32_t tn_physics2d_collider_sensor(void*,uint32_t,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_filter(void*,uint32_t,uint32_t,uint32_t) { return 0; }
extern "C" int32_t tn_physics2d_sensor(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_friction(void*,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_restitution(void*,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_friction_combine(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_restitution_combine(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_gravity_scale(void*,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_linear_damping(void*,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_angular_damping(void*,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_continuous(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_freeze_rotation(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_mass(void*,uint32_t,float) { return 0; }
extern "C" int32_t tn_physics2d_allow_sleep(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_motion(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_status(void*,uint32_t) { return -1; }
extern "C" int32_t tn_physics2d_velocity(void*,uint32_t,TnVelocity2D* v) { if(v) *v = {}; return 0; }
extern "C" int32_t tn_physics2d_set_velocity(void*,uint32_t,const TnVelocity2D*) { return 0; }
extern "C" int32_t tn_physics2d_push(void*,uint32_t,int32_t,float,float) { return 0; }
extern "C" int32_t tn_physics2d_push_at_point(void*,uint32_t,int32_t,float,float,float,float) { return 0; }
extern "C" int32_t tn_physics2d_sleep(void*,uint32_t,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_target(void*,uint32_t,const TnPose2D*) { return 0; }
extern "C" int32_t tn_physics2d_ray_hit(void*,float,float,float,float,float,uint32_t,uint32_t,int32_t,TnQueryHit2D* h) { if(h) *h = {}; return 0; }
extern "C" int32_t tn_physics2d_ray_all(void*,float,float,float,float,float,uint32_t,uint32_t,int32_t,TnQueryHit2D*,int32_t) { return -1; }
extern "C" int32_t tn_physics2d_query_shape(void*,const TnPose2D*,int32_t,float,float,float,float,float,float,uint32_t,uint32_t,int32_t,TnQueryHit2D*,int32_t) { return -1; }
extern "C" int32_t tn_physics2d_debug_lines(void*,uint32_t,TnDebugLine2D*,int32_t) { return -1; }
extern "C" int32_t tn_physics2d_contacts(void*,TnContact2D*,int32_t) { return -1; }
extern "C" int32_t tn_physics2d_pair_events(void*,TnPairEvent2D*,int32_t) { return -1; }
extern "C" int32_t tn_physics2d_body_contacts(void*,uint32_t,TnContactPeer2D*,int32_t) { return -1; }
extern "C" int32_t tn_physics2d_wake(void*,uint32_t) { return 0; }
extern "C" uint32_t tn_physics2d_joint(void*,uint32_t,uint32_t,int32_t,float,float,float,float,float,float,float,int32_t) { return 0; }
extern "C" uint32_t tn_physics2d_slider(void*,uint32_t,uint32_t,float,float,float,float,float,float,float,float,int32_t) { return 0; }
extern "C" uint32_t tn_physics2d_fixed(void*,uint32_t,uint32_t,const TnPose2D*,const TnPose2D*,int32_t) { return 0; }
extern "C" int32_t tn_physics2d_joint_controls(void*,uint32_t,const TnJointControls2D*) { return 5; }
extern "C" int32_t tn_physics2d_joint_status(void*, uint32_t) { return -1; }
extern "C" int32_t tn_physics2d_destroy_joint(void*,uint32_t) { return 0; }
#endif
