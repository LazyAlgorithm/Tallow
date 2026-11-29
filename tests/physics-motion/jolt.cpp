// Real C ABI failure paths and static-only shape protection for the D3b helper.
#include "joltc.h"
#include <cassert>
#include <cstdio>
#include <cstdint>
extern "C" bool tn_physics_body_set_motion(JPH_PhysicsSystem*, uint32_t, int32_t);
// ASan retains the production bridge's unrelated soft-query callback. This
// fixture never uses it; fail if that assumption changes rather than emulate it.
extern "C" bool tn_soft_is_proxy(uint32_t) { assert(false); return false; }

int main() {
    assert(!tn_physics_body_set_motion(nullptr, 0, 0));
    assert(JPH_Init());
    auto* broad = JPH_BroadPhaseLayerInterfaceTable_Create(2, 2);
    JPH_BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(broad, 0, 0);
    JPH_BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(broad, 1, 1);
    auto* pairs = JPH_ObjectLayerPairFilterTable_Create(2);
    JPH_ObjectLayerPairFilterTable_EnableCollision(pairs, 0, 1);
    JPH_ObjectLayerPairFilterTable_EnableCollision(pairs, 1, 1);
    auto* filter = JPH_ObjectVsBroadPhaseLayerFilterTable_Create(broad, 2, pairs, 2);
    JPH_PhysicsSystemSettings settings{};
    settings.maxBodies = 64; settings.maxBodyPairs = 256; settings.maxContactConstraints = 128;
    settings.broadPhaseLayerInterface = broad; settings.objectLayerPairFilter = pairs;
    settings.objectVsBroadPhaseLayerFilter = filter;
    auto* world = JPH_PhysicsSystem_Create(&settings);
    assert(world);
    auto* bodies = JPH_PhysicsSystem_GetBodyInterface(world);
    JPH_RVec3 origin{0,0,0}; JPH_Quat rotation{0,0,0,1};
    const JPH_Triangle triangle{{0,0,0}, {0,0,2}, {2,0,0}, 0};
    auto* meshSettings = JPH_MeshShapeSettings_Create(&triangle, 1);
    auto* shape = reinterpret_cast<JPH_Shape*>(JPH_MeshShapeSettings_CreateShape(meshSettings));
    JPH_ShapeSettings_Destroy(reinterpret_cast<JPH_ShapeSettings*>(meshSettings));
    assert(shape && JPH_Shape_MustBeStatic(shape));
    auto* desc = JPH_BodyCreationSettings_Create3(shape, &origin, &rotation, JPH_MotionType_Static, 0);
    auto id = JPH_BodyInterface_CreateAndAddBody(bodies, desc, JPH_Activation_DontActivate);
    JPH_BodyCreationSettings_Destroy(desc);
    assert(id != UINT32_MAX);
    assert(tn_physics_body_set_motion(world,id,0));
    assert(!tn_physics_body_set_motion(world,id,1));
    assert(!tn_physics_body_set_motion(world,id,2));
    assert(!tn_physics_body_set_motion(world,id,-1));
    assert(!tn_physics_body_set_motion(world,id,3));
    assert(JPH_BodyInterface_GetMotionType(bodies,id) == JPH_MotionType_Static);
    assert(JPH_BodyInterface_GetShape(bodies,id) == shape);
    JPH_BodyInterface_RemoveAndDestroyBody(bodies,id);
    assert(!tn_physics_body_set_motion(world,id,1));
    assert(!tn_physics_body_set_motion(world,UINT32_MAX,1));
    JPH_Shape_Destroy(shape);
    JPH_PhysicsSystem_Destroy(world); // owns the three filters
    JPH_Shutdown();
    std::puts("D3b Jolt native motion failures/static-only/lifetime PASS");
}
