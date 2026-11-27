#include <Jolt/Jolt.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/BodyLockMulti.h>
#include <Jolt/Physics/StateRecorderImpl.h>
#include "joltc.h"
#include "tallow_contact_stream.hpp"
#include "tallow_contact_probe.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>

#define REQUIRE(x) do { if (!(x)) { std::fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); std::abort(); } } while (false)
struct Wrapper { void* a; void* b; void* c; JPH::PhysicsSystem* system; };
struct World {
    JPH_PhysicsSystem* world;
    JPH_BodyInterface* bodies;
    JPH::PhysicsSystem* system;
    TnRigidContactStream stream;
    std::vector<uint32_t> ids;
    World() {
        auto* broad=JPH_BroadPhaseLayerInterfaceTable_Create(2,2);
        auto* pairs=JPH_ObjectLayerPairFilterTable_Create(2);
        JPH_BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(broad,0,0);
        JPH_BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(broad,1,1);
        JPH_ObjectLayerPairFilterTable_EnableCollision(pairs,0,1);
        JPH_ObjectLayerPairFilterTable_EnableCollision(pairs,1,1);
        auto* filter=JPH_ObjectVsBroadPhaseLayerFilterTable_Create(broad,2,pairs,2);
        JPH_PhysicsSystemSettings settings{};
        settings.maxBodies=256; settings.maxBodyPairs=2048; settings.maxContactConstraints=2048;
        settings.broadPhaseLayerInterface=broad; settings.objectLayerPairFilter=pairs; settings.objectVsBroadPhaseLayerFilter=filter;
        world=JPH_PhysicsSystem_Create(&settings); REQUIRE(world);
        bodies=JPH_PhysicsSystem_GetBodyInterface(world);
        system=reinterpret_cast<Wrapper*>(world)->system;
        system->SetContactListener(&stream);
        JPH_Vec3 gravity{}; JPH_PhysicsSystem_SetGravity(world,&gravity);
        stream.Enable(true);
    }
    ~World() {
        system->SetContactListener(nullptr);
        for (auto id:ids) JPH_BodyInterface_RemoveAndDestroyBody(bodies,id);
        JPH_PhysicsSystem_Destroy(world);
    }
    uint32_t Add(const JPH_Shape* shape, float x, JPH_MotionType type=JPH_MotionType_Dynamic, bool sensor=false, bool ccd=false) {
        JPH_RVec3 position{x,0,0}; JPH_Quat rotation{0,0,0,1};
        auto* desc=JPH_BodyCreationSettings_Create3(shape,&position,&rotation,type,type==JPH_MotionType_Static?0:1);
        JPH_BodyCreationSettings_SetUserData(desc,0x1234567800000000ULL+ids.size());
        JPH_BodyCreationSettings_SetIsSensor(desc,sensor);
        JPH_BodyCreationSettings_SetMotionQuality(desc,ccd?JPH_MotionQuality_LinearCast:JPH_MotionQuality_Discrete);
        JPH_BodyCreationSettings_SetRestitution(desc,1);
        auto id=JPH_BodyInterface_CreateAndAddBody(bodies,desc,type==JPH_MotionType_Static?JPH_Activation_DontActivate:JPH_Activation_Activate);
        JPH_BodyCreationSettings_Destroy(desc); REQUIRE(id!=UINT32_MAX); ids.push_back(id); return id;
    }
    void Move(uint32_t id,float x) {
        JPH_RVec3 position{x,0,0}; JPH_Quat rotation{0,0,0,1};
        JPH_BodyInterface_SetPositionAndRotation(bodies,id,&position,&rotation,JPH_Activation_Activate);
    }
    void Step(JPH_JobSystem* jobs,int substeps=1) {
        stream.BeginStep(); REQUIRE(JPH_PhysicsSystem_Update(world,1.0f/60,substeps,jobs)==0);
    }
    std::string State() { JPH::StateRecorderImpl recorder; system->SaveState(recorder); REQUIRE(!recorder.IsFailed()); return recorder.GetData(); }
};

static void RealSteps(const JPH_Shape* sphere,JPH_JobSystem* jobs) {
    World w;
    auto a=w.Add(sphere,0,JPH_MotionType_Kinematic);
    auto b=w.Add(sphere,0,JPH_MotionType_Static,true);
    TnRigidPairEvent events[4]{};
    REQUIRE(w.stream.Read(nullptr,0)==0);
    w.Step(jobs);
    REQUIRE(w.stream.Read(events,4)==1 && events[0].started && events[0].sensor);
    REQUIRE(events[0].bodyA==std::min(a,b) && events[0].bodyB==std::max(a,b));
    REQUIRE(events[0].objectA==0x1234567800000000ULL && events[0].objectB==0x1234567800000001ULL);
    const auto snapshot=w.State();
    for (int i=0;i<30;++i) { REQUIRE(w.stream.Read(events,4)==1 && w.State()==snapshot); }
    REQUIRE(w.stream.Read(nullptr,1)==-1 && w.stream.Read(events,-1)==-1 && w.stream.Read(nullptr,0)==1);
    for (int i=0;i<5;++i) { w.Step(jobs); REQUIRE(w.stream.Read(events,4)==0); }
    w.Move(a,5); w.Step(jobs);
    REQUIRE(w.stream.Read(events,4)==1 && !events[0].started && events[0].sensor);
    w.Move(a,0); w.Step(jobs); REQUIRE(w.stream.Read(events,4)==1 && events[0].started);
    JPH_BodyInterface_RemoveAndDestroyBody(w.bodies,b); w.ids.pop_back();
    w.Step(jobs); REQUIRE(w.stream.Read(events,4)==1 && !events[0].started && events[0].objectB==0x1234567800000001ULL);
    auto replacement=w.Add(sphere,0,JPH_MotionType_Static,true); REQUIRE(replacement!=b);
    w.Step(jobs); REQUIRE(w.stream.Read(events,4)==1 && events[0].started && events[0].bodyB==replacement);
    w.stream.Reset(); REQUIRE(w.stream.Read(events,4)==0);
    // Persisted callbacks seed membership after an explicit reset/rollback boundary.
    w.Step(jobs); REQUIRE(w.stream.Read(events,4)==1 && events[0].started);
    w.stream.Enable(true); REQUIRE(w.stream.Read(events,4)==1); // same-state no-op
    w.stream.Enable(false); REQUIRE(w.stream.Read(events,4)==-1);
    w.stream.Enable(true); REQUIRE(w.stream.Read(events,4)==0);
}

static JPH::SubShapeID Sub(uint32_t value) { JPH::SubShapeID id; id.SetValue(value); return id; }
static void CompoundAndTransient(const JPH_Shape* sphere) {
    World w;
    auto a=w.Add(sphere,0),b=w.Add(sphere,5);
    const JPH::BodyID ids[]{JPH::BodyID(a),JPH::BodyID(b)};
    JPH::BodyLockMultiRead locks(w.system->GetBodyLockInterface(),ids,2);
    const auto& one=*locks.GetBody(0); const auto& two=*locks.GetBody(1);
    JPH::ContactManifold m{}; m.mSubShapeID1=Sub(3); m.mSubShapeID2=Sub(7);
    JPH::ContactSettings settings;
    auto reversed=m.SwapShapes();
    w.stream.OnContactAdded(one,two,m,settings);
    w.stream.OnContactPersisted(two,one,reversed,settings); // reciprocal duplicate
    m.mSubShapeID1=Sub(4); w.stream.OnContactAdded(one,two,m,settings);
    TnRigidPairEvent events[8]{};
    REQUIRE(w.stream.Read(events,8)==1 && events[0].started);
    w.stream.OnContactRemoved(JPH::SubShapeIDPair(ids[0],Sub(3),ids[1],Sub(7)));
    REQUIRE(w.stream.Read(events,8)==1); // second compound child still touching
    w.stream.OnContactRemoved(JPH::SubShapeIDPair(ids[1],Sub(7),ids[0],Sub(4)));
    REQUIRE(w.stream.Read(events,8)==2 && !events[1].started);
    w.stream.OnContactRemoved(JPH::SubShapeIDPair(ids[0],Sub(4),ids[1],Sub(7)));
    REQUIRE(w.stream.Read(events,8)==2); // repeated/unknown removal is harmless
    w.stream.OnContactAdded(one,two,m,settings);
    REQUIRE(w.stream.Read(events,8)==3 && events[2].started);
    w.stream.OnContactRemoved(JPH::SubShapeIDPair(ids[0],Sub(4),ids[1],Sub(7)));
    REQUIRE(w.stream.Read(events,8)==4 && !events[3].started); // enter/exit in one tick retained
    TnRigidPairEvent first{}; REQUIRE(w.stream.Read(&first,1)==4 && first.started);
    REQUIRE(w.stream.Read(events,8)==4 && events[0].started && !events[1].started && events[2].started && !events[3].started);
    w.stream.BeginStep(); REQUIRE(w.stream.Read(events,8)==0);
    // Job-thread callback interleaving on separate subshape pairs is safe.
    std::vector<std::thread> threads;
    for (uint32_t worker=0;worker<8;++worker) threads.emplace_back([&,worker] {
        for (uint32_t i=0;i<100;++i) {
            JPH::ContactManifold contact{}; contact.mSubShapeID1=Sub(worker); contact.mSubShapeID2=Sub(i);
            JPH::ContactSettings local;
            w.stream.OnContactAdded(one,two,contact,local);
            w.stream.OnContactRemoved(JPH::SubShapeIDPair(ids[0],Sub(worker),ids[1],Sub(i)));
        }
    });
    for (auto& thread:threads) thread.join();
    const int count=w.stream.Read(nullptr,0); REQUIRE(count>0 && count%2==0);
    std::vector<TnRigidPairEvent> all(count); REQUIRE(w.stream.Read(all.data(),count)==count);
    for (int i=0;i<count;++i) REQUIRE(all[i].started==(i%2==0));
}

static void CCDAndWorlds(const JPH_Shape* sphere,JPH_JobSystem* jobs) {
    World first,second;
    auto a=first.Add(sphere,-4,JPH_MotionType_Dynamic,false,true);
    auto b=first.Add(sphere,0,JPH_MotionType_Static);
    REQUIRE(second.Add(sphere,-4)==a && second.Add(sphere,0,JPH_MotionType_Static)==b);
    JPH_Vec3 velocity{600,0,0}; JPH_BodyInterface_SetLinearVelocity(first.bodies,a,&velocity);
    bool entered=false,exited=false,sameStep=false;
    for (int tick=0;tick<8;++tick) {
        const bool hadEntered=entered;
        first.Step(jobs,4);
        const int count=first.stream.Read(nullptr,0);
        std::vector<TnRigidPairEvent> events(count); REQUIRE(first.stream.Read(events.data(),count)==count);
        for (const auto& event:events) {
            REQUIRE(event.bodyA==a && event.bodyB==b && !event.sensor);
            if (event.started) { REQUIRE(!entered); entered=true; } else { REQUIRE(entered && !exited); exited=true; }
        }
        if (!hadEntered && entered && exited) {
            sameStep=true;
            REQUIRE(tn_physics_probe_body_contacts(first.world,a,nullptr,0)==0);
        }
        REQUIRE(second.stream.Read(nullptr,0)==0);
    }
    REQUIRE(entered && exited);
    JPH_RVec3 at{}; JPH_BodyInterface_GetPosition(first.bodies,a,&at); REQUIRE(at.x < -1);
    std::printf("real CCD bounce retained enter/exit (same update: %s); independent world with aliasing IDs stayed empty\n",sameStep?"yes":"no");
    REQUIRE(sameStep);
}
static void CompoundShapesAndSleep(const JPH_Shape* sphere,JPH_JobSystem* jobs) {
    {
        World w;
        auto* desc=JPH_StaticCompoundShapeSettings_Create(); JPH_Quat q{0,0,0,1};
        JPH_Vec3 left{-0.5f,0,0},right{0.5f,0,0};
        JPH_CompoundShapeSettings_AddShape2(reinterpret_cast<JPH_CompoundShapeSettings*>(desc),&left,&q,sphere,0);
        JPH_CompoundShapeSettings_AddShape2(reinterpret_cast<JPH_CompoundShapeSettings*>(desc),&right,&q,sphere,0);
        auto* compound=JPH_StaticCompoundShape_Create(desc); REQUIRE(compound);
        auto a=w.Add(reinterpret_cast<JPH_Shape*>(compound),0,JPH_MotionType_Kinematic);
        auto b=w.Add(sphere,0,JPH_MotionType_Static,true);
        TnRigidPairEvent events[8]{};
        w.Step(jobs); REQUIRE(w.stream.Read(events,8)==1 && events[0].started);
        w.Move(b,0.75f); w.Step(jobs); REQUIRE(w.stream.Read(events,8)==0); // one child left
        w.Move(b,3); w.Step(jobs); REQUIRE(w.stream.Read(events,8)==1 && !events[0].started);
        w.Move(b,0); w.Step(jobs); REQUIRE(w.stream.Read(events,8)==1 && events[0].started);
        JPH_BodyInterface_SetObjectLayer(w.bodies,a,0); w.Step(jobs);
        REQUIRE(w.stream.Read(events,8)==1 && !events[0].started); // pair excluded physically
        JPH_Shape_Destroy(reinterpret_cast<JPH_Shape*>(compound));
        JPH_ShapeSettings_Destroy(reinterpret_cast<JPH_ShapeSettings*>(desc));
    }
    {
        World w;
        auto a=w.Add(sphere,0),b=w.Add(sphere,0,JPH_MotionType_Static,true);
        TnRigidPairEvent events[8]{};
        bool entered=false,removed=false;
        for (int i=0;i<180;++i) {
            w.Step(jobs);
            const int count=w.stream.Read(events,8); REQUIRE(count>=0 && count<=1);
            if (count) {
                if (events[0].started) { REQUIRE(!entered); entered=true; }
                else { REQUIRE(entered && !removed); removed=true; }
            }
        }
        REQUIRE(entered && removed && !JPH_BodyInterface_IsActive(w.bodies,a));
        TnBodyContact endpoint{};
        REQUIRE(tn_physics_probe_body_contacts(w.world,a,&endpoint,1)==1 && endpoint.bodyB==b);
        // This raw cache removal MUST NOT become a gameplay exit while the
        // exact endpoint probe says the sleeping pair still overlaps.
        const auto before=w.State(); REQUIRE(w.stream.Read(events,8)==0 && w.State()==before);
        JPH_BodyInterface_ActivateBody(w.bodies,a); w.Step(jobs);
        REQUIRE(w.stream.Read(events,8)==1 && events[0].started);
    }
}
// Observe the real solver cache path, not just the cache-invalid bit. A cached
// pair bypasses validation; invalidation must force validation next update.
class ValidationListener final : public JPH::ContactListener {
public:
    TnRigidContactStream& stream;
    int validations = 0;
    bool reject = false;
    explicit ValidationListener(TnRigidContactStream& value) : stream(value) {}
    JPH::ValidateResult OnContactValidate(const JPH::Body&, const JPH::Body&,
        JPH::RVec3Arg, const JPH::CollideShapeResult&) override {
        ++validations;
        return reject ? JPH::ValidateResult::RejectAllContactsForThisBodyPair :
            JPH::ValidateResult::AcceptAllContactsForThisBodyPair;
    }
    void OnContactAdded(const JPH::Body& a, const JPH::Body& b,
        const JPH::ContactManifold& m, JPH::ContactSettings& c) override { stream.OnContactAdded(a,b,m,c); }
    void OnContactPersisted(const JPH::Body& a, const JPH::Body& b,
        const JPH::ContactManifold& m, JPH::ContactSettings& c) override { stream.OnContactPersisted(a,b,m,c); }
    void OnContactRemoved(const JPH::SubShapeIDPair& p) override { stream.OnContactRemoved(p); }
};
static bool CacheInvalid(World& world, uint32_t id) {
    JPH::BodyLockRead lock(world.system->GetBodyLockInterface(),JPH::BodyID(id));
    REQUIRE(lock.Succeeded()); return lock.GetBody().IsCollisionCacheInvalid();
}
static void Invalidation(const JPH_Shape* sphere,JPH_JobSystem* jobs) {
    World w, independent;
    auto a=w.Add(sphere,0,JPH_MotionType_Kinematic);
    w.Add(sphere,0,JPH_MotionType_Static,true);
    auto peer=independent.Add(sphere,0,JPH_MotionType_Kinematic);
    independent.Add(sphere,0,JPH_MotionType_Static,true);
    ValidationListener listener(w.stream);
    w.system->SetContactListener(&listener);
    w.Step(jobs); independent.Step(jobs);
    REQUIRE(listener.validations>0 && !CacheInvalid(w,a) && !CacheInvalid(independent,peer));
    const int validated=listener.validations;
    w.Step(jobs); REQUIRE(listener.validations==validated); // actual cache reuse
    // A below-threshold post-solve move leaves the cache valid by itself.
    w.Move(a,0.00001f); REQUIRE(!CacheInvalid(w,a));
    JPH_Vec3 velocity{1,2,3}, torque{2,3,4};
    JPH_BodyInterface_SetLinearVelocity(w.bodies,a,&velocity);
    JPH_BodyInterface_AddTorque(w.bodies,a,&torque); // does not advance simulation
    JPH_RVec3 before{}; JPH_Vec3 speed{};
    JPH_BodyInterface_GetPosition(w.bodies,a,&before);
    const bool active=JPH_BodyInterface_IsActive(w.bodies,a);
    const auto otherState=independent.State();
    const int events=w.stream.Read(nullptr,0);
    for (int i=0;i<20;++i) JPH_BodyInterface_InvalidateContactCache(w.bodies,a);
    REQUIRE(CacheInvalid(w,a) && !CacheInvalid(independent,peer));
    const auto invalidated=w.State(); // repeat invalidation is idempotent
    JPH_BodyInterface_InvalidateContactCache(w.bodies,a);
    REQUIRE(w.State()==invalidated && independent.State()==otherState);
    JPH_RVec3 after{}; JPH_BodyInterface_GetPosition(w.bodies,a,&after);
    JPH_BodyInterface_GetLinearVelocity(w.bodies,a,&speed);
    REQUIRE(std::memcmp(&before,&after,sizeof(before))==0 && std::memcmp(&velocity,&speed,sizeof(speed))==0);
    REQUIRE(JPH_BodyInterface_IsActive(w.bodies,a)==active && w.stream.Read(nullptr,0)==events && listener.validations==validated);
    TnBodyContact endpoint{}; REQUIRE(tn_physics_probe_body_contacts(w.world,a,&endpoint,1)==1);
    listener.reject=true;
    w.Step(jobs);
    REQUIRE(listener.validations>validated && !CacheInvalid(w,a));
    TnRigidPairEvent event{}; REQUIRE(w.stream.Read(&event,1)==1 && !event.started);
    // Geometric probes deliberately do not run listener validation.
    REQUIRE(tn_physics_probe_body_contacts(w.world,a,&endpoint,1)==1);
    listener.reject=false;
    JPH_BodyInterface_InvalidateContactCache(w.bodies,a);
    w.Step(jobs); REQUIRE(w.stream.Read(&event,1)==1 && event.started);
    // Explicit invalidation alone must not wake a sleeping body.
    JPH_BodyInterface_DeactivateBody(w.bodies,a);
    JPH_BodyInterface_InvalidateContactCache(w.bodies,a);
    REQUIRE(CacheInvalid(w,a) && !JPH_BodyInterface_IsActive(w.bodies,a));
    REQUIRE(tn_physics_probe_body_contacts(w.world,a,&endpoint,1)==1);
    // With no active bodies Jolt skips the solve and retains invalid flags.
    w.Step(jobs); REQUIRE(CacheInvalid(w,a) && !JPH_BodyInterface_IsActive(w.bodies,a));
    JPH_BodyInterface_ActivateBody(w.bodies,a);
    w.Step(jobs); REQUIRE(!CacheInvalid(w,a));
    // Jolt's pending-invalid list must tolerate removal and body-slot reuse.
    JPH_BodyInterface_InvalidateContactCache(w.bodies,a);
    JPH_BodyInterface_RemoveAndDestroyBody(w.bodies,a); w.ids.erase(w.ids.begin());
    auto replacement=w.Add(sphere,5,JPH_MotionType_Kinematic);
    REQUIRE(replacement!=a); w.Step(jobs); REQUIRE(!CacheInvalid(w,replacement));
    w.system->SetContactListener(&w.stream); // listener is stack owned
}
int main() {
    REQUIRE(JPH_Init());
    JobSystemThreadPoolConfig config{}; config.maxJobs=2048; config.maxBarriers=8; config.numThreads=4;
    auto* jobs=JPH_JobSystemThreadPool_Create(&config); REQUIRE(jobs);
    auto* shape=JPH_SphereShape_Create(0.5f); auto* sphere=reinterpret_cast<JPH_Shape*>(shape);
    for (int i=0;i<8;++i) { RealSteps(sphere,jobs); CompoundAndTransient(sphere); }
    CCDAndWorlds(sphere,jobs); CompoundShapesAndSleep(sphere,jobs);
    Invalidation(sphere,jobs);
    JPH_Shape_Destroy(sphere); JPH_JobSystem_Destroy(jobs); JPH_Shutdown();
    std::puts("D3b Jolt follower cache invalidation PASS (endpoint reconciliation/coordinator pending)");
    std::puts("D3b Jolt ordered rigid pair stream PASS (endpoint reconciliation/coordinator pending)");
}
