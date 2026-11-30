#include "tallow_physics2d.h"
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <limits>
#include <initializer_list>

namespace {
struct World {
    void* p = tn_physics2d_new();
    World() { assert(p && tn_physics2d_gravity(p,0,0)); }
    ~World() { tn_physics2d_free(p); }
};
uint32_t body(void* w, float x, int shape, int motion, bool sensor, uint32_t layer = 1) {
    TnPose2D p{x,0,0};
    TnBodySettings2D s{1,0,0,0,.5f,0,layer,0,1,0,0};
    auto id = tn_physics2d_create(w,&p,motion,shape,.5f,.5f,.5f,sensor,0,0,&s);
    assert(id); return id;
}
int query(void* w, TnQueryHit2D* h, int capacity, uint32_t mask = UINT32_MAX,
          uint32_t exclude = 0, int sensors = 1, float distance = 10) {
    return tn_physics2d_ray_all(w,0,0,1,0,distance,mask,exclude,sensors,h,capacity);
}
void near(float a, float b) { assert(std::isfinite(a) && std::abs(a-b) < .0001f); }
void orderingAndFilters() {
    World w, other;
    // Deliberately insert in reverse spatial order, mixing every shape/motion.
    auto far = body(w.p,7,2,2,false,0x80000000u);
    auto sensor = body(w.p,4,1,1,true,2);
    auto first = body(w.p,2,0,0,false);
    auto tied = body(w.p,2,0,0,false);
    auto foreign = body(other.p,1,0,0,false);
    std::array<TnQueryHit2D,6> hits{};
    assert(query(w.p,nullptr,0) == 4);
    assert(query(w.p,hits.data(),1) == 4 && hits[0].body == first && hits[1].body == 0);
    assert(query(w.p,hits.data(),6) == 4);
    assert(hits[0].body == first && hits[1].body == tied && hits[2].body == sensor && hits[3].body == far);
    for (int i = 0; i < 4; ++i) {
        const float distance = i < 2 ? 1.5f : i == 2 ? 3.5f : 6.5f;
        near(hits[i].distance,distance); near(hits[i].x,distance); near(hits[i].y,0);
        near(hits[i].nx,-1); near(hits[i].ny,0);
    }
    TnQueryHit2D closest{};
    assert(tn_physics2d_ray_hit(w.p,0,0,1,0,10,UINT32_MAX,0,1,&closest));
    near(closest.distance,hits[0].distance);
    assert(query(w.p,hits.data(),6,1) == 2 && hits[0].body == first && hits[1].body == tied);
    assert(query(w.p,hits.data(),6,0x80000000u) == 1 && hits[0].body == far);
    assert(query(w.p,hits.data(),6,0) == 0);
    assert(query(w.p,hits.data(),6,UINT32_MAX,0,0) == 3 && hits[2].body == far);
    assert(query(w.p,hits.data(),6,UINT32_MAX,first) == 3 && hits[0].body == tied);
    assert(query(w.p,hits.data(),6,UINT32_MAX,foreign) == -1);
    assert(query(other.p,hits.data(),6) == 1 && hits[0].body == foreign);
    assert(query(w.p,hits.data(),6,UINT32_MAX,0,1,1) == 0);
    assert(query(w.p,hits.data(),6,UINT32_MAX,0,1,1.5f) == 2); // inclusive endpoint
    assert(tn_physics2d_ray_all(w.p,2,0,1,0,10,1,0,1,hits.data(),6) == 2);
    near(hits[0].distance,0); near(hits[0].x,2); // solid interior origin
    assert(tn_physics2d_filter(w.p,first,8,0));
    assert(query(w.p,hits.data(),6,1) == 1 && hits[0].body == tied);
    assert(query(w.p,hits.data(),6,8) == 1 && hits[0].body == first);
    assert(tn_physics2d_sensor(w.p,sensor,0));
    assert(query(w.p,hits.data(),6,UINT32_MAX,0,0) == 4);
    TnPose2D moved{3,0,.7f};
    assert(tn_physics2d_set_pose(w.p,far,&moved));
    assert(query(w.p,hits.data(),6) == 4 && hits[2].body == far && hits[3].body == sensor);
    assert(tn_physics2d_destroy(w.p,first));
    assert(query(w.p,hits.data(),6) == 3 && hits[0].body == tied);
    assert(query(w.p,hits.data(),6,UINT32_MAX,first) == -1);
    for (auto b : {far,sensor,tied}) assert(tn_physics2d_destroy(w.p,b));
    assert(query(w.p,nullptr,0) == 0);
}
void validationAndState() {
    World w, other;
    auto a = body(w.p,2,0,2,false), b = body(w.p,2,0,0,true);
    auto foreign = body(other.p,2,0,0,false);
    assert(tn_physics2d_filter(w.p,a,1,UINT32_MAX) && tn_physics2d_filter(w.p,b,1,UINT32_MAX));
    assert(tn_physics2d_step(w.p,1.f/60));
    assert(tn_physics2d_sleep(w.p,a,0));
    TnPose2D before{}, after{}; TnVelocity2D velocity{}, later{};
    assert(tn_physics2d_pose(w.p,a,&before) && tn_physics2d_velocity(w.p,a,&velocity));
    std::array<TnPairEvent2D,4> events{}, still{};
    int count = tn_physics2d_pair_events(w.p,events.data(),4); assert(count == 1);
    std::array<TnQueryHit2D,4> hits{};
    for (auto& h : hits) h = {123,2,3,4,5,6,7};
    const auto sentinel = hits;
    auto invalid = [&](float x, float y, float dx, float dy, float distance, int sensors,
                       uint32_t exclude = 0, int capacity = 4) {
        assert(tn_physics2d_ray_all(w.p,x,y,dx,dy,distance,UINT32_MAX,exclude,sensors,hits.data(),capacity) == -1);
        assert(std::memcmp(hits.data(),sentinel.data(),sizeof(hits)) == 0);
    };
    for (float bad : {std::numeric_limits<float>::quiet_NaN(),std::numeric_limits<float>::infinity(),
                      -std::numeric_limits<float>::infinity()}) {
        invalid(bad,0,1,0,10,1); invalid(0,bad,1,0,10,1);
        invalid(0,0,bad,0,10,1); invalid(0,0,1,bad,10,1); invalid(0,0,1,0,bad,1);
    }
    invalid(0,0,0,0,10,1); invalid(0,0,2,0,10,1);
    invalid(0,0,1,0,0,1); invalid(0,0,1,0,-1,1);
    invalid(0,0,1,0,10,-1); invalid(0,0,1,0,10,2);
    invalid(0,0,1,0,10,1,foreign); invalid(0,0,1,0,10,1,UINT32_MAX);
    invalid(0,0,1,0,10,1,0,-1);
    invalid(std::numeric_limits<float>::max(),0,1,0,std::numeric_limits<float>::max(),1);
    assert(tn_physics2d_ray_all(w.p,0,0,1,0,10,UINT32_MAX,0,1,nullptr,1) == -1);
    assert(query(nullptr,hits.data(),4) == -1 && hits[0].body == 123);
    for (int i = 0; i < 3; ++i) assert(query(w.p,hits.data(),1) == 2);
    assert(tn_physics2d_sleep(w.p,a,2));
    assert(tn_physics2d_pose(w.p,a,&after) && tn_physics2d_velocity(w.p,a,&later));
    assert(std::memcmp(&before,&after,sizeof(before)) == 0 && std::memcmp(&velocity,&later,sizeof(velocity)) == 0);
    assert(tn_physics2d_pair_events(w.p,still.data(),4) == count &&
           std::memcmp(events.data(),still.data(),count*sizeof(TnPairEvent2D)) == 0);
    assert(tn_physics2d_destroy(w.p,b));
    assert(query(w.p,hits.data(),4) == 1 && hits[0].body == a);
    // Querying removal does not consume the pending removed pair event.
    assert(tn_physics2d_refresh(w.p,1));
    assert(tn_physics2d_pair_events(w.p,still.data(),4) == 2 && still[1].removed && !still[1].started);
}
}
int main() {
    orderingAndFilters(); validationAndState();
    std::puts("D3b ray-all PASS: sorted full/truncated/count queries, shapes/motions, filters, live edits, isolation, validation, sleep/events/teardown");
}
