#include <Jolt/Jolt.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/StateRecorderImpl.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <Jolt/Physics/Collision/SimShapeFilter.h>
#include <Jolt/Physics/Collision/Shape/Shape.h>
#include <Jolt/Physics/Body/Body.h>
#include <Jolt/Physics/SoftBody/SoftBodySharedSettings.h>
#include <Jolt/Physics/SoftBody/SoftBodyCreationSettings.h>
#include "tallow_contact_probe.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#define REQUIRE(x) do { if (!(x)) { std::fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); std::abort(); } } while (false)
struct Wrapper { void* a; void* b; void* c; JPH::PhysicsSystem* system; };
struct Listener : JPH::ContactListener {
    int calls = 0;
    JPH::ValidateResult OnContactValidate(const JPH::Body&, const JPH::Body&, JPH::RVec3Arg,
        const JPH::CollideShapeResult&) override { ++calls; return JPH::ValidateResult::AcceptAllContactsForThisBodyPair; }
    void OnContactAdded(const JPH::Body&, const JPH::Body&, const JPH::ContactManifold&, JPH::ContactSettings&) override { ++calls; }
    void OnContactPersisted(const JPH::Body&, const JPH::Body&, const JPH::ContactManifold&, JPH::ContactSettings&) override { ++calls; }
    void OnContactRemoved(const JPH::SubShapeIDPair&) override { ++calls; }
};
struct RejectShape : JPH::SimShapeFilter {
    const JPH::Shape* rejected = nullptr;
    bool ShouldCollide(const JPH::Body&, const JPH::Shape* a, const JPH::SubShapeID&,
        const JPH::Body&, const JPH::Shape* b, const JPH::SubShapeID&) const override { return a != rejected && b != rejected; }
};
struct World {
    JPH_PhysicsSystem* world;
    JPH_BodyInterface* bodies;
    JPH::PhysicsSystem* system;
    std::vector<uint32_t> ids;
    Listener listener;
    World() {
        auto* broad = JPH_BroadPhaseLayerInterfaceTable_Create(3,3);
        auto* pairs = JPH_ObjectLayerPairFilterTable_Create(3);
        for (uint32_t i=0;i<3;++i) JPH_BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(broad,i,i);
        JPH_ObjectLayerPairFilterTable_EnableCollision(pairs,0,1);
        JPH_ObjectLayerPairFilterTable_EnableCollision(pairs,1,1);
        auto* filter = JPH_ObjectVsBroadPhaseLayerFilterTable_Create(broad,3,pairs,3);
        JPH_PhysicsSystemSettings settings{};
        settings.maxBodies=64; settings.maxBodyPairs=256; settings.maxContactConstraints=128;
        settings.broadPhaseLayerInterface=broad; settings.objectLayerPairFilter=pairs; settings.objectVsBroadPhaseLayerFilter=filter;
        world=JPH_PhysicsSystem_Create(&settings); REQUIRE(world);
        bodies=JPH_PhysicsSystem_GetBodyInterface(world);
        system=reinterpret_cast<Wrapper*>(world)->system;
        system->SetContactListener(&listener);
    }
    ~World() {
        system->SetContactListener(nullptr); system->SetSimShapeFilter(nullptr);
        for (auto id:ids) JPH_BodyInterface_RemoveAndDestroyBody(bodies,id);
        JPH_PhysicsSystem_Destroy(world);
    }
    uint32_t Add(const JPH_Shape* shape, JPH_RVec3 position, JPH_MotionType type=JPH_MotionType_Dynamic,
        uint32_t layer=1, bool sensor=false, bool kinematicContacts=false) {
        JPH_Quat rotation{0,0,0,1};
        auto* settings=JPH_BodyCreationSettings_Create3(shape,&position,&rotation,type,layer);
        JPH_BodyCreationSettings_SetUserData(settings,0x1234567800000000ULL+ids.size());
        JPH_BodyCreationSettings_SetIsSensor(settings,sensor);
        JPH_BodyCreationSettings_SetCollideKinematicVsNonDynamic(settings,kinematicContacts);
        auto id=JPH_BodyInterface_CreateAndAddBody(bodies,settings,type==JPH_MotionType_Static?JPH_Activation_DontActivate:JPH_Activation_Activate);
        JPH_BodyCreationSettings_Destroy(settings); REQUIRE(id!=UINT32_MAX); ids.push_back(id); return id;
    }
    void Move(uint32_t id, JPH_RVec3 p) {
        JPH_Quat rotation{0,0,0,1}; JPH_BodyInterface_SetPositionAndRotation(bodies,id,&p,&rotation,JPH_Activation_DontActivate);
    }
    std::string State() { JPH::StateRecorderImpl recorder; system->SaveState(recorder); REQUIRE(!recorder.IsFailed()); return recorder.GetData(); }
    int Probe(uint32_t id, TnBodyContact* contacts=nullptr, int count=0) { return tn_physics_probe_body_contacts(world,id,contacts,count); }
    void Remove(uint32_t id) {
        JPH_BodyInterface_RemoveAndDestroyBody(bodies,id);
        ids.erase(std::find(ids.begin(),ids.end(),id));
    }
};

static void GeometryAndLifetime(const JPH_Shape* sphere, JPH_JobSystem* jobs) {
    World w;
    auto a=w.Add(sphere,{0,0,0},JPH_MotionType_Kinematic);
    auto b=w.Add(sphere,{5,0,0});
    REQUIRE(w.Probe(a)==0);
    REQUIRE(JPH_PhysicsSystem_Update(w.world,1.0f/60,1,jobs)==0);
    w.Move(b,{0.75f,0,0}); // follower endpoint can create a new pair after solving
    JPH_Vec3 linear{3,0,0}, angular{0,0,2};
    JPH_BodyInterface_SetLinearAndAngularVelocity(w.bodies,b,&linear,&angular);
    JPH_Vec3 force{5,6,7}, torque{1,2,3};
    JPH_BodyInterface_AddForceAndTorque(w.bodies,b,&force,&torque);
    const auto before=w.State(); const auto callbacks=w.listener.calls;
    TnBodyContact contacts[3]{};
    for (int repeat=0;repeat<100;++repeat) {
        REQUIRE(w.Probe(a)==1 && w.Probe(a,contacts,1)==1);
        REQUIRE(contacts[0].bodyA==a && contacts[0].bodyB==b);
        REQUIRE(contacts[0].objectA==0x1234567800000000ULL && contacts[0].objectB==0x1234567800000001ULL);
        REQUIRE(std::fabs(contacts[0].normal.x-1)<1e-5 && std::fabs(contacts[0].depth-0.25f)<1e-4);
        REQUIRE(std::fabs(contacts[0].point.x-0.5f)<1e-4 && std::fabs(contacts[0].speed-3)<1e-4 && !contacts[0].sensor);
        REQUIRE(w.State()==before && w.listener.calls==callbacks);
    }
    TnBodyContact reverse{}; REQUIRE(w.Probe(b,&reverse,1)==1);
    REQUIRE(reverse.bodyB==a && reverse.normal.x<-0.999f && std::fabs(reverse.point.x-0.25f)<1e-4);
    REQUIRE(JPH_PhysicsSystem_Update(w.world,1.0f/60,1,jobs)==0 && w.listener.calls>0);
    const auto cached=w.State(); const auto cachedCallbacks=w.listener.calls;
    for (int read=0;read<20;++read) {
        REQUIRE(w.Probe(a,contacts,1)>=0 && w.State()==cached && w.listener.calls==cachedCallbacks);
    }
    w.Move(b,{1.01f,0,0}); REQUIRE(w.Probe(a,contacts,1)==1 && contacts[0].depth<0); // speculative
    JPH_BodyInterface_SetIsSensor(w.bodies,b,true); REQUIRE(w.Probe(a)==0); // sensors have no speculative shell
    w.Move(b,{0.75f,0,0}); REQUIRE(w.Probe(a,contacts,1)==1 && contacts[0].sensor);
    JPH_BodyInterface_DeactivateBody(w.bodies,b);
    const auto sleeping=w.State(); REQUIRE(w.Probe(a)==1 && w.State()==sleeping && !JPH_BodyInterface_IsActive(w.bodies,b));
    w.Move(b,{5,0,0}); REQUIRE(w.Probe(a)==0); // no stale sleeping AABB/cache retention
    REQUIRE(w.Probe(a,nullptr,1)==-1 && w.Probe(a,contacts,-1)==-1 && w.Probe(UINT32_MAX)==-1);
    std::memset(contacts,0x35,sizeof(contacts)); auto untouched=contacts[0];
    REQUIRE(w.Probe(UINT32_MAX,contacts,1)==-1 && std::memcmp(&untouched,contacts,sizeof(untouched))==0);
    JPH_BodyInterface_RemoveBody(w.bodies,b); REQUIRE(w.Probe(b)==-1 && w.Probe(a)==0);
    JPH_BodyInterface_AddBody(w.bodies,b,JPH_Activation_DontActivate); w.Move(b,{0.75f,0,0}); REQUIRE(w.Probe(a)==1);
    w.Remove(b); REQUIRE(w.Probe(b)==-1 && w.Probe(a)==0);
    auto replacement=w.Add(sphere,{0.75f,0,0}); REQUIRE(replacement!=b && w.Probe(b)==-1);
    World independent; REQUIRE(independent.Probe(a)==-1); // empty world: no source handle
    auto local=independent.Add(sphere,{100,0,0},JPH_MotionType_Kinematic);
    independent.Add(sphere,{105,0,0});
    REQUIRE(local==a && independent.Probe(local)==0 && w.Probe(a)==1); // numeric IDs are world-local
    REQUIRE(tn_physics_probe_body_contacts(nullptr,a,contacts,1)==-1);
}

static void RigidMembership(const JPH_Shape* sphere) {
    World w;
    uint32_t ids[4] = {99,98,97,96};
    REQUIRE(tn_physics_rigid_body_ids(nullptr,ids,4)==-1 && ids[0]==99);
    REQUIRE(tn_physics_rigid_body_ids(w.world,nullptr,1)==-1);
    REQUIRE(tn_physics_rigid_body_ids(w.world,ids,-1)==-1);
    REQUIRE(tn_physics_rigid_body_ids(w.world,nullptr,0)==0);
    auto a=w.Add(sphere,{0,0,0},JPH_MotionType_Static,0);
    auto b=w.Add(sphere,{10,0,0},JPH_MotionType_Kinematic);
    auto c=w.Add(sphere,{20,0,0});
    JPH_BodyInterface_DeactivateBody(w.bodies,c);
    const auto before=w.State(); const auto callbacks=w.listener.calls;
    for (int repeat=0;repeat<100;++repeat) {
        REQUIRE(tn_physics_rigid_body_ids(w.world,nullptr,0)==3);
        REQUIRE(tn_physics_rigid_body_ids(w.world,ids,1)==3 && ids[0]==std::min({a,b,c}) && ids[1]==98);
        REQUIRE(tn_physics_rigid_body_ids(w.world,ids,4)==3 && ids[3]==96);
        REQUIRE(std::is_sorted(ids,ids+3) && w.State()==before && w.listener.calls==callbacks);
        ids[1]=98;
    }
    JPH_BodyInterface_RemoveBody(w.bodies,b);
    REQUIRE(tn_physics_rigid_body_ids(w.world,ids,4)==2 && std::find(ids,ids+2,b)==ids+2);
    JPH_BodyInterface_AddBody(w.bodies,b,JPH_Activation_DontActivate);
    REQUIRE(tn_physics_rigid_body_ids(w.world,ids,4)==3);
    w.Remove(b); auto replacement=w.Add(sphere,{10,0,0}); REQUIRE(replacement!=b);
    REQUIRE(tn_physics_rigid_body_ids(w.world,ids,4)==3 && std::find(ids,ids+3,b)==ids+3);
    REQUIRE(std::find(ids,ids+3,replacement)!=ids+3);
    World peer; REQUIRE(tn_physics_rigid_body_ids(peer.world,nullptr,0)==0);
    auto alias=peer.Add(sphere,{100,0,0}); REQUIRE(alias==a);
    REQUIRE(tn_physics_rigid_body_ids(peer.world,ids,4)==1 && ids[0]==alias);
    w.Remove(a); w.Remove(c); w.Remove(replacement);
    REQUIRE(tn_physics_rigid_body_ids(w.world,nullptr,0)==0);
    auto shared=JPH::SoftBodySharedSettings::sCreateCube(2,0.5f);
    JPH::SoftBodyCreationSettings settings(shared,JPH::RVec3(0,0,0),JPH::Quat::sIdentity(),1);
    auto soft=w.system->GetBodyInterface().CreateAndAddSoftBody(settings,JPH::EActivation::DontActivate);
    REQUIRE(!soft.IsInvalid());
    REQUIRE(tn_physics_rigid_body_ids(w.world,nullptr,0)==0 && w.Probe(soft.GetIndexAndSequenceNumber())==-1);
    a=w.Add(sphere,{5,0,0});
    REQUIRE(tn_physics_rigid_body_ids(w.world,ids,4)==1 && ids[0]==a);
    w.system->GetBodyInterface().RemoveBody(soft); w.system->GetBodyInterface().DestroyBody(soft);
}

static void WakeBatch(const JPH_Shape* sphere, JPH_JobSystem* jobs) {
    World w;
    auto fixed=w.Add(sphere,{0,0,0},JPH_MotionType_Static,0);
    auto follower=w.Add(sphere,{5,0,0},JPH_MotionType_Kinematic);
    auto peer=w.Add(sphere,{10,0,0});
    auto untouched=w.Add(sphere,{15,0,0});
    JPH_BodyInterface_DeactivateBody(w.bodies,follower);
    JPH_BodyInterface_DeactivateBody(w.bodies,peer);
    JPH_BodyInterface_DeactivateBody(w.bodies,untouched);
    const auto before=w.State(); const auto callbacks=w.listener.calls;
    uint32_t batch[]={fixed,follower,peer,peer,UINT32_MAX};
    REQUIRE(tn_physics_wake_rigid_bodies(nullptr,batch,4)==-1);
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,nullptr,1)==-1);
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,batch,-1)==-1);
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,batch,5)==-1 && w.State()==before);
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,nullptr,0)==0 && w.State()==before);
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,batch,4)==1);
    REQUIRE(JPH_BodyInterface_IsActive(w.bodies,peer));
    REQUIRE(!JPH_BodyInterface_IsActive(w.bodies,untouched) && !JPH_BodyInterface_IsActive(w.bodies,follower));
    JPH_RVec3 p{}; JPH_BodyInterface_GetPosition(w.bodies,peer,&p);
    JPH_Vec3 v{}; JPH_BodyInterface_GetLinearVelocity(w.bodies,peer,&v);
    REQUIRE(p.x==10 && p.y==0 && p.z==0 && v.x==0 && v.y==0 && v.z==0 && w.listener.calls==callbacks);
    const auto active=w.State();
    for (int i=0;i<20;++i) REQUIRE(tn_physics_wake_rigid_bodies(w.world,batch,4)==0 && w.State()==active);
    // Already-active bodies must not have their elapsed sleep timer reset.
    JPH_Vec3 zero{}; JPH_PhysicsSystem_SetGravity(w.world,&zero);
    for (int i=0;i<20;++i) REQUIRE(JPH_PhysicsSystem_Update(w.world,1.0f/60,1,jobs)==0);
    const auto elapsed=w.State();
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,batch,4)==0 && w.State()==elapsed);
    World independent; auto alias=independent.Add(sphere,{100,0,0});
    JPH_BodyInterface_DeactivateBody(independent.bodies,alias);
    REQUIRE(alias==fixed && tn_physics_wake_rigid_bodies(w.world,&alias,1)==0);
    REQUIRE(!JPH_BodyInterface_IsActive(independent.bodies,alias));
    JPH_BodyInterface_DeactivateBody(w.bodies,peer);
    JPH_BodyInterface_RemoveBody(w.bodies,follower);
    const auto removed=w.State();
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,batch,4)==-1 && w.State()==removed);
    JPH_BodyInterface_AddBody(w.bodies,follower,JPH_Activation_DontActivate);
    w.Remove(follower); auto replacement=w.Add(sphere,{5,0,0},JPH_MotionType_Kinematic);
    REQUIRE(replacement!=follower && tn_physics_wake_rigid_bodies(w.world,batch,4)==-1);
    REQUIRE(!JPH_BodyInterface_IsActive(w.bodies,peer));
    batch[1]=replacement; REQUIRE(tn_physics_wake_rigid_bodies(w.world,batch,4)==1);
    // Soft bodies are rejected even when preceded by a valid sleeper.
    auto shared=JPH::SoftBodySharedSettings::sCreateCube(2,0.5f);
    JPH::SoftBodyCreationSettings settings(shared,JPH::RVec3(50,0,0),JPH::Quat::sIdentity(),1);
    auto soft=w.system->GetBodyInterface().CreateAndAddSoftBody(settings,JPH::EActivation::DontActivate);
    REQUIRE(!soft.IsInvalid());
    JPH_BodyInterface_DeactivateBody(w.bodies,peer);
    uint32_t softBatch[]={peer,soft.GetIndexAndSequenceNumber()};
    const auto softState=w.State();
    REQUIRE(tn_physics_wake_rigid_bodies(w.world,softBatch,2)==-1 && w.State()==softState);
    w.system->GetBodyInterface().RemoveBody(soft); w.system->GetBodyInterface().DestroyBody(soft);
    REQUIRE(w.listener.calls==callbacks);
}

static void FiltersAndBuffers(const JPH_Shape* sphere) {
    World w;
    auto a=w.Add(sphere,{0,0,0},JPH_MotionType_Kinematic);
    auto b=w.Add(sphere,{0.75f,0,0});
    auto c=w.Add(sphere,{-0.75f,0,0});
    auto excluded=w.Add(sphere,{0,0.75f,0},JPH_MotionType_Dynamic,2);
    TnBodyContact contacts[3]{};
    REQUIRE(w.Probe(a)==2 && w.Probe(a,contacts,1)==2 && contacts[0].bodyB==std::min(b,c));
    REQUIRE(w.Probe(a,contacts,3)==2 && contacts[0].bodyB<contacts[1].bodyB);
    REQUIRE(contacts[0].bodyB!=excluded && contacts[1].bodyB!=excluded);
    auto* groups=JPH_GroupFilterTable_Create(2);
    JPH_GroupFilterTable_DisableCollision(groups,0,1);
    JPH_CollisionGroup groupA{reinterpret_cast<JPH_GroupFilter*>(groups),7,0};
    JPH_CollisionGroup groupB{reinterpret_cast<JPH_GroupFilter*>(groups),7,1};
    JPH_BodyInterface_SetCollisionGroup(w.bodies,a,&groupA); JPH_BodyInterface_SetCollisionGroup(w.bodies,b,&groupB);
    REQUIRE(w.Probe(a)==1);
    groupB.groupID=8; JPH_BodyInterface_SetCollisionGroup(w.bodies,b,&groupB); REQUIRE(w.Probe(a)==2);
    // Subshape-level filtering, used by connected-joint collision suppression.
    RejectShape filter; filter.rejected=reinterpret_cast<const JPH::Shape*>(sphere);
    w.system->SetSimShapeFilter(&filter); REQUIRE(w.Probe(a)==0);
    filter.rejected=nullptr; REQUIRE(w.Probe(a)==2); w.system->SetSimShapeFilter(nullptr);
    w.Remove(a); w.Remove(b); w.Remove(c); w.Remove(excluded); JPH_GroupFilter_Destroy(reinterpret_cast<JPH_GroupFilter*>(groups));
}

static void ShapesAndMotion(const JPH_Shape* sphere) {
    World w;
    JPH_Vec3 extents{0.5f,0.5f,0.5f}; auto* box=JPH_BoxShape_Create(&extents,0.01f);
    auto fixed=w.Add(reinterpret_cast<JPH_Shape*>(box),{0,0,0},JPH_MotionType_Static,0);
    auto moving=w.Add(sphere,{0.75f,0,0},JPH_MotionType_Kinematic);
    REQUIRE(w.Probe(moving)==0); // Jolt default: no kinematic-static contacts
    w.Remove(moving);
    moving=w.Add(sphere,{0.75f,0,0},JPH_MotionType_Kinematic,1,false,true);
    REQUIRE(w.Probe(moving)==1 && w.Probe(fixed)==1);
    // Compound overlaps return one pair, not one event for each child.
    auto* compound=JPH_StaticCompoundShapeSettings_Create(); JPH_Quat q{0,0,0,1};
    JPH_Vec3 left{-0.1f,0,0}, right{0.1f,0,0};
    JPH_CompoundShapeSettings_AddShape2(reinterpret_cast<JPH_CompoundShapeSettings*>(compound),&left,&q,sphere,0);
    JPH_CompoundShapeSettings_AddShape2(reinterpret_cast<JPH_CompoundShapeSettings*>(compound),&right,&q,sphere,0);
    auto* shape=JPH_StaticCompoundShape_Create(compound);
    auto dynamic=w.Add(reinterpret_cast<JPH_Shape*>(shape),{0.75f,0,0});
    REQUIRE(w.Probe(fixed)==2);
    RejectShape childFilter; childFilter.rejected=reinterpret_cast<const JPH::Shape*>(sphere);
    w.system->SetSimShapeFilter(&childFilter);
    REQUIRE(w.Probe(fixed)==0); // compound root passes; sphere children are rejected
    w.system->SetSimShapeFilter(nullptr);
    // A pair of thin, parallel rotated boxes has overlapping AABBs without
    // touching shapes. The probe must use narrow phase, not bounds alone.
    World thin;
    JPH_Vec3 narrow{2,0.05f,0.05f}; auto* longBox=JPH_BoxShape_Create(&narrow,0.005f);
    auto one=thin.Add(reinterpret_cast<JPH_Shape*>(longBox),{0,0,0});
    auto two=thin.Add(reinterpret_cast<JPH_Shape*>(longBox),{0,0.3f,0});
    JPH_Quat tilt{0,0,std::sin(0.4f),std::cos(0.4f)}; JPH_RVec3 p1{0,0,0},p2{0,0.3f,0};
    JPH_BodyInterface_SetPositionAndRotation(thin.bodies,one,&p1,&tilt,JPH_Activation_DontActivate);
    JPH_BodyInterface_SetPositionAndRotation(thin.bodies,two,&p2,&tilt,JPH_Activation_DontActivate);
    REQUIRE(thin.Probe(one)==0);
    w.Remove(dynamic); w.Remove(moving); w.Remove(fixed);
    JPH_Shape_Destroy(reinterpret_cast<JPH_Shape*>(shape)); JPH_ShapeSettings_Destroy(reinterpret_cast<JPH_ShapeSettings*>(compound));
    JPH_Shape_Destroy(reinterpret_cast<JPH_Shape*>(box)); JPH_Shape_Destroy(reinterpret_cast<JPH_Shape*>(longBox));
}

static void OffsetAndMesh(const JPH_Shape* sphere) {
    World w;
    JPH_Vec3 offset{2,0,0}; JPH_Quat q{0,0,0,1};
    auto* displaced=JPH_RotatedTranslatedShape_Create(&offset,&q,sphere);
    auto first=w.Add(reinterpret_cast<JPH_Shape*>(displaced),{100000,0,0});
    auto second=w.Add(sphere,{100002.75f,0,0});
    TnBodyContact hit{};
    REQUIRE(w.Probe(first,&hit,1)==1 && hit.bodyB==second && hit.normal.x>0.999f);
    REQUIRE(std::fabs(hit.point.x-100002.5f)<0.01f && std::fabs(hit.depth-0.25f)<1e-4);
    w.Remove(first); w.Remove(second); JPH_Shape_Destroy(reinterpret_cast<JPH_Shape*>(displaced));
    const JPH_Triangle triangle{{-4,0,-4},{0,0,4},{4,0,-4},0};
    auto* settings=JPH_MeshShapeSettings_Create(&triangle,1);
    auto* mesh=JPH_MeshShapeSettings_CreateShape(settings);
    auto floor=w.Add(reinterpret_cast<JPH_Shape*>(mesh),{0,0,0},JPH_MotionType_Static,0);
    auto ball=w.Add(sphere,{0,0.25f,0});
    REQUIRE(w.Probe(ball,&hit,1)==1 && hit.bodyB==floor && hit.normal.y<-0.999f);
    REQUIRE(std::fabs(hit.point.y+0.25f)<1e-4 && std::fabs(hit.depth-0.25f)<1e-4);
    w.Remove(ball); w.Remove(floor);
    JPH_Shape_Destroy(reinterpret_cast<JPH_Shape*>(mesh)); JPH_ShapeSettings_Destroy(reinterpret_cast<JPH_ShapeSettings*>(settings));
}

int main() {
    REQUIRE(JPH_Init());
    JobSystemThreadPoolConfig config{}; config.maxJobs=2048; config.maxBarriers=8; config.numThreads=1;
    auto* jobs=JPH_JobSystemThreadPool_Create(&config); REQUIRE(jobs);
    auto* sphere=JPH_SphereShape_Create(0.5f); REQUIRE(sphere);
    for (int i=0;i<10;++i) GeometryAndLifetime(reinterpret_cast<JPH_Shape*>(sphere),jobs);
    FiltersAndBuffers(reinterpret_cast<JPH_Shape*>(sphere)); ShapesAndMotion(reinterpret_cast<JPH_Shape*>(sphere));
    OffsetAndMesh(reinterpret_cast<JPH_Shape*>(sphere));
    RigidMembership(reinterpret_cast<JPH_Shape*>(sphere));
    WakeBatch(reinterpret_cast<JPH_Shape*>(sphere),jobs);
    JPH_Shape_Destroy(reinterpret_cast<JPH_Shape*>(sphere)); JPH_JobSystem_Destroy(jobs); JPH_Shutdown();
    std::puts("D3b Jolt endpoint contact probe PASS (no event reconciliation/coordinator)");
}
