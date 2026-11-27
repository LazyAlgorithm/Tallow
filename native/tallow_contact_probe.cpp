#include <Jolt/Jolt.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/Body.h>
#include <Jolt/Physics/Body/BodyLockMulti.h>
#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseQuery.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/SimShapeFilter.h>
#include <Jolt/Physics/Collision/ShapeFilter.h>
#include "tallow_contact_probe.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
// Pinned joltc wrapper layout, also used by tallow_softbody.cpp.
struct JoltcSystem {
    void* broadPhaseLayerInterface;
    void* objectLayerPairFilter;
    void* objectVsBroadPhaseLayerFilter;
    JPH::PhysicsSystem* physicsSystem;
};

// Keep the public ShapeFilter adapter here rather than depending on Jolt's
// private SimShapeFilterWrapper implementation.
class PairShapeFilter final : public JPH::ShapeFilter {
public:
    PairShapeFilter(const JPH::SimShapeFilter* filter, const JPH::Body& a, const JPH::Body& b)
        : mFilter(filter), mA(a), mB(b) {}
    bool ShouldCollide(const JPH::Shape* b, const JPH::SubShapeID& subB) const override {
        return !mFilter || mFilter->ShouldCollide(mA, mA.GetShape(), JPH::SubShapeID(), mB, b, subB);
    }
    bool ShouldCollide(const JPH::Shape* a, const JPH::SubShapeID& subA,
        const JPH::Shape* b, const JPH::SubShapeID& subB) const override {
        return !mFilter || mFilter->ShouldCollide(mA, a, subA, mB, b, subB);
    }
private:
    const JPH::SimShapeFilter* mFilter;
    const JPH::Body& mA;
    const JPH::Body& mB;
};

bool CanCollide(const JPH::Body& a, const JPH::Body& b) {
    // Same eligibility as Body::sFindCollidingPairsCanCollide, without its
    // active-list ordering requirement (endpoint reads must include sleepers).
    if (a.IsStatic() && b.IsStatic()) return false;
    return (a.IsDynamic() || b.IsDynamic() || a.GetCollideKinematicVsNonDynamic() ||
        b.GetCollideKinematicVsNonDynamic() || (a.IsKinematic() && b.IsSensor()) ||
        (b.IsKinematic() && a.IsSensor())) && a.GetCollisionGroup().CanCollide(b.GetCollisionGroup());
}
JPH_Vec3 Vec(JPH::Vec3Arg v) { return {v.GetX(), v.GetY(), v.GetZ()}; }
}

static_assert(sizeof(TnBodyContact) == 64, "PhysicsBodyContact ABI");

extern "C" int32_t tn_physics_rigid_body_ids(JPH_PhysicsSystem* world, uint32_t* output, int32_t capacity) {
    if (!world || capacity < 0 || (capacity > 0 && !output)) return -1;
    auto* system = reinterpret_cast<JoltcSystem*>(world)->physicsSystem;
    if (!system) return -1;
    JPH::BodyIDVector bodies;
    system->GetBodies(bodies);
    std::vector<uint32_t> ids;
    for (const auto id : bodies) {
        JPH::BodyLockRead lock(system->GetBodyLockInterface(), id);
        if (lock.SucceededAndIsInBroadPhase() && !lock.GetBody().IsSoftBody())
            ids.push_back(id.GetIndexAndSequenceNumber());
    }
    std::sort(ids.begin(), ids.end());
    const auto count = static_cast<int32_t>(ids.size());
    if (capacity > 0) std::copy_n(ids.begin(), std::min(count, capacity), output);
    return count;
}

extern "C" int32_t tn_physics_probe_body_contacts(JPH_PhysicsSystem* world, uint32_t id,
    TnBodyContact* output, int32_t capacity) {
    if (!world || capacity < 0 || (capacity > 0 && !output) || id == UINT32_MAX) return -1;
    auto* system = reinterpret_cast<JoltcSystem*>(world)->physicsSystem;
    if (!system) return -1;
    const auto& locks = system->GetBodyLockInterface();
    JPH::AllHitCollisionCollector<JPH::CollideShapeBodyCollector> candidates;
    {
        JPH::BodyLockRead lock(locks, JPH::BodyID(id));
        if (!lock.SucceededAndIsInBroadPhase() || lock.GetBody().IsSoftBody()) return -1;
        const auto& body = lock.GetBody();
        auto bounds = body.GetWorldSpaceBounds();
        bounds.ExpandBy(JPH::Vec3::sReplicate(system->GetPhysicsSettings().mSpeculativeContactDistance));
        system->GetBroadPhaseQuery().CollideAABox(bounds, candidates,
            system->GetDefaultBroadPhaseLayerFilter(body.GetObjectLayer()),
            system->GetDefaultLayerFilter(body.GetObjectLayer()));
    }
    std::vector<TnBodyContact> contacts;
    for (const auto& candidate : candidates.mHits) {
        if (candidate == JPH::BodyID(id)) continue;
        const JPH::BodyID ids[] = {JPH::BodyID(id), candidate};
        JPH::BodyLockMultiRead lock(locks, ids, 2);
        const auto* source = lock.GetBody(0);
        const auto* other = lock.GetBody(1);
        if (!source || !other || !source->IsInBroadPhase() || !other->IsInBroadPhase() ||
            other->IsSoftBody() || !CanCollide(*source, *other) ||
            !system->GetObjectLayerPairFilter().ShouldCollide(source->GetObjectLayer(), other->GetObjectLayer())) continue;
        // Match simulation ordering and relative coordinates for small bodies
        // next to large/translated static shapes.
        auto* a = source;
        auto* b = other;
        if (a->GetMotionType() < b->GetMotionType() ||
            (a->GetMotionType() == b->GetMotionType() && b->GetID() < a->GetID())) std::swap(a, b);
        const auto& physics = system->GetPhysicsSettings();
        const bool sensor = a->IsSensor() || b->IsSensor();
        JPH::CollideShapeSettings settings;
        settings.mCollectFacesMode = JPH::ECollectFacesMode::CollectFaces;
        settings.mActiveEdgeMode = physics.mCheckActiveEdges ? JPH::EActiveEdgeMode::CollideOnlyWithActive : JPH::EActiveEdgeMode::CollideWithAll;
        settings.mMaxSeparationDistance = sensor ? 0.0f : physics.mSpeculativeContactDistance;
        settings.mActiveEdgeMovementDirection = a->GetLinearVelocity() - b->GetLinearVelocity();
        settings.mInternalEdgeRemovalVertexToleranceSq = physics.mInternalEdgeRemovalVertexToleranceSq;
        const auto offset = a->GetCenterOfMassPosition();
        const PairShapeFilter shapeFilter(system->GetSimShapeFilter(), *a, *b);
        JPH::ClosestHitCollisionCollector<JPH::CollideShapeCollector> collector;
        const auto transformA = JPH::Mat44::sRotation(a->GetRotation());
        const auto transformB = b->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();
        const auto& custom = system->GetSimCollideBodyVsBody();
        if (custom) custom(*a, *b, transformA, transformB, settings, collector, shapeFilter);
        else JPH::PhysicsSystem::sDefaultSimCollideBodyVsBody(*a, *b, transformA, transformB, settings, collector, shapeFilter);
        if (!collector.HadHit()) continue;
        const auto& hit = collector.mHit;
        const auto point = offset + JPH::RVec3(a == source ? hit.mContactPointOn1 : hit.mContactPointOn2);
        auto normal = hit.mPenetrationAxis.NormalizedOr(JPH::Vec3::sZero());
        if (a != source) normal = -normal;
        TnBodyContact result{};
        result.bodyA = id; result.bodyB = candidate.GetIndexAndSequenceNumber();
        result.objectA = source->GetUserData(); result.objectB = other->GetUserData();
        result.point = Vec(JPH::Vec3(point)); result.normal = Vec(normal);
        result.speed = std::fabs((other->GetPointVelocity(point) - source->GetPointVelocity(point)).Dot(normal));
        result.depth = hit.mPenetrationDepth; result.sensor = sensor;
        contacts.push_back(result);
    }
    std::sort(contacts.begin(), contacts.end(), [](const auto& a, const auto& b) { return a.bodyB < b.bodyB; });
    const auto count = static_cast<int32_t>(contacts.size());
    if (capacity > 0) std::copy_n(contacts.begin(), std::min(count, capacity), output);
    return count;
}

extern "C" int32_t tn_physics_wake_rigid_bodies(JPH_PhysicsSystem* world, const uint32_t* ids, int32_t count) {
    if (!world || count < 0 || (count > 0 && !ids)) return -1;
    auto* system = reinterpret_cast<JoltcSystem*>(world)->physicsSystem;
    if (!system) return -1;
    std::vector<JPH::BodyID> sleeping;
    // Preflight even ignored motion types. A stale generation anywhere must
    // not leave a partly awakened world on failure. Structural mutation is
    // excluded by the caller for this entire operation.
    for (int32_t i = 0; i < count; ++i) {
        if (ids[i] == UINT32_MAX) return -1;
        const JPH::BodyID id(ids[i]);
        JPH::BodyLockRead lock(system->GetBodyLockInterface(), id);
        if (!lock.SucceededAndIsInBroadPhase() || lock.GetBody().IsSoftBody()) return -1;
        const auto& body = lock.GetBody();
        if (body.IsDynamic() && !body.IsActive()) sleeping.push_back(id);
    }
    std::sort(sleeping.begin(), sleeping.end());
    sleeping.erase(std::unique(sleeping.begin(), sleeping.end()), sleeping.end());
    if (!sleeping.empty()) system->GetBodyInterface().ActivateBodies(sleeping.data(), static_cast<int>(sleeping.size()));
    return static_cast<int32_t>(sleeping.size());
}
