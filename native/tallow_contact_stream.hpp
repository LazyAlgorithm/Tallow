#pragma once
#include <Jolt/Jolt.h>
#include <Jolt/Physics/Body/Body.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include "tallow_contact_stream.h"
#include <algorithm>
#include <map>
#include <mutex>
#include <tuple>
#include <vector>

// Composed into the existing soft/rigid listener. This opt-in stream does not
// replace it, touch constraints, or invoke listener callbacks from a query.
class TnRigidContactStream final : public JPH::ContactListener {
    using SubKey = std::tuple<uint32_t,uint32_t,uint32_t,uint32_t>;
    using PairKey = std::tuple<uint32_t,uint32_t,bool>;
    struct Pair { uint64_t a, b; size_t count; };
    bool enabled = false; // Changed only between updates, never by a job thread.
    std::mutex mutex;
    std::map<SubKey,PairKey> subshapes;
    std::map<PairKey,Pair> pairs;
    std::vector<TnRigidPairEvent> events;

    static SubKey Sub(uint32_t a, uint32_t subA, uint32_t b, uint32_t subB) {
        return a < b ? SubKey(a,subA,b,subB) : SubKey(b,subB,a,subA);
    }
    void Emit(const PairKey& key, const Pair& pair, bool started) {
        events.push_back({std::get<0>(key),std::get<1>(key),pair.a,pair.b,started?1:0,std::get<2>(key)?1:0});
    }
    void Remove(std::map<SubKey,PairKey>::iterator sub) {
        auto pair = pairs.find(sub->second);
        if (--pair->second.count == 0) { Emit(pair->first,pair->second,false); pairs.erase(pair); }
        subshapes.erase(sub);
    }
    void Contact(const JPH::Body& a, const JPH::Body& b, const JPH::ContactManifold& manifold) {
        if (!enabled || a.IsSoftBody() || b.IsSoftBody()) return;
        // Match the existing gameplay trigger selection, not query masks.
        const bool sensor = a.IsSensor() || b.IsSensor();
        const bool eligible = !sensor || (!(a.IsSensor() && b.IsSensor()) &&
            !(a.IsSensor() ? b : a).IsStatic());
        const auto idA = a.GetID().GetIndexAndSequenceNumber(), idB = b.GetID().GetIndexAndSequenceNumber();
        const auto sub = Sub(idA,manifold.mSubShapeID1.GetValue(),idB,manifold.mSubShapeID2.GetValue());
        const PairKey key(std::min(idA,idB),std::max(idA,idB),sensor);
        std::lock_guard<std::mutex> guard(mutex);
        auto previous = subshapes.find(sub);
        if (previous != subshapes.end()) {
            if (eligible && previous->second == key) return; // Added/Persisted duplicates.
            Remove(previous); // A sensor/classification edit can change the pair kind.
        }
        if (!eligible) return;
        auto inserted = pairs.emplace(key,Pair{idA < idB ? a.GetUserData() : b.GetUserData(),
            idA < idB ? b.GetUserData() : a.GetUserData(),0});
        auto& pair = inserted.first->second;
        if (pair.count++ == 0) Emit(key,pair,true);
        subshapes.emplace(sub,key);
    }
public:
    void Enable(bool value) {
        if (enabled == value) return;
        enabled = value; Reset();
    }
    void Reset() { // Main thread; also called after Clear while preserving enablement.
        std::lock_guard<std::mutex> guard(mutex);
        subshapes.clear(); pairs.clear(); events.clear();
    }
    void BeginStep() { if (!enabled) return; std::lock_guard<std::mutex> guard(mutex); events.clear(); }
    int32_t Read(TnRigidPairEvent* output, int32_t capacity) {
        if (!enabled || capacity < 0 || (capacity && !output)) return -1;
        std::lock_guard<std::mutex> guard(mutex);
        const int32_t count = static_cast<int32_t>(events.size());
        if (capacity) std::copy_n(events.begin(),std::min(count,capacity),output);
        return count;
    }
    void OnContactAdded(const JPH::Body& a, const JPH::Body& b, const JPH::ContactManifold& manifold,
        JPH::ContactSettings&) override { Contact(a,b,manifold); }
    void OnContactPersisted(const JPH::Body& a, const JPH::Body& b, const JPH::ContactManifold& manifold,
        JPH::ContactSettings&) override { Contact(a,b,manifold); }
    void OnContactRemoved(const JPH::SubShapeIDPair& pair) override {
        if (!enabled) return;
        const auto sub = Sub(pair.GetBody1ID().GetIndexAndSequenceNumber(),pair.GetSubShapeID1().GetValue(),
            pair.GetBody2ID().GetIndexAndSequenceNumber(),pair.GetSubShapeID2().GetValue());
        std::lock_guard<std::mutex> guard(mutex);
        auto found = subshapes.find(sub);
        if (found != subshapes.end()) Remove(found);
    }
};
static_assert(sizeof(TnRigidPairEvent) == 32,"PhysicsRigidPairEvent ABI");
