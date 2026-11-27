#include "bridge.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>

static void require(bool condition, const char* message) {
    if (!condition) { std::fprintf(stderr, "FAIL: %s\n", message); std::exit(1); }
}
int main() {
    uint64_t reference = 0;
    for (int run = 0; run < 100; ++run) {
        std::unique_ptr<void, decltype(&d3_world_free)> w(d3_world_new(), d3_world_free);
        require(w != nullptr, "world allocation");
        bool previous = false; int enter = 0, leave = 0;
        uint64_t hash = 14695981039346656037ull;
        float x = 0, y = 0, distance = 0;
        auto start = std::chrono::steady_clock::now();
        for (int tick = 0; tick < 240; ++tick) {
            d3_step(w.get());
            d3_pose(w.get(), 1, &x, &y);
            if (tick == 29) {
                if (run == 0) std::printf("fall tick=30 y=%.6f\n", y);
                require(y < 2.5f && y > 0.5f, "body falls under gravity");
            }
            uint32_t bits; std::memcpy(&bits, &y, sizeof bits);
            hash = (hash ^ bits) * 1099511628211ull;
            bool current = d3_trigger(w.get(), 1);
            enter += current && !previous; leave += previous && !current; previous = current;
        }
        auto ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now()-start).count();
        require(std::abs(y - 0.25f) < 0.05f, "ball settles on floor");
        require(enter == 1 && leave == 1, "trigger enter and exit exactly once");
        require(d3_contact(w.get(), 1), "floor contact");
        require(d3_ray(w.get(), 0, 4, &distance) == 1 && std::abs(distance - (4-y-0.25f)) < 0.01f,
                "ray hits ball at expected distance, excludes trigger");
        if (run == 0) reference = hash;
        require(hash == reference, "same-build trajectory replay");
        // Move a follower into then out of a trigger and solid contact, with NO Step.
        d3_teleport(w.get(), 3, 0, 1.5f); d3_refresh(w.get());
        require(d3_trigger(w.get(), 3), "zero-integration trigger enter");
        require(d3_ray(w.get(), 0, 4, &distance) == 3 && std::abs(distance-2.25f) < 0.01f,
                "query sees refreshed follower");
        d3_teleport(w.get(), 3, 2, 0.2f); d3_refresh(w.get());
        require(!d3_trigger(w.get(), 3) && d3_contact(w.get(), 3), "refresh trigger exit and solid contact");
        d3_teleport(w.get(), 3, 4, 3); d3_refresh(w.get());
        require(!d3_contact(w.get(), 3), "refresh solid contact exit");
        float after_x, after_y; d3_pose(w.get(), 1, &after_x, &after_y);
        require(after_x == x && after_y == y, "refresh does not integrate dynamic pose");
        auto bytes = d3_snapshot_size(w.get()); require(bytes > 0, "snapshot allocation/free");
        d3_teleport(w.get(), 1, -2, 3);
        for (int tick = 0; tick < 30; ++tick) {
            d3_step(w.get());
            d3_teleport(w.get(), 3, 4, 3 + tick * 0.01f);
            d3_refresh(w.get());
        }
        d3_pose(w.get(), 1, &after_x, &after_y);
        require(after_y < 2.5f && after_y > 0.5f, "dynamics continue across solve/refresh cycles");
        if (run == 0) std::printf("fixture PASS y=%.6f trigger=%d/%d trajectory=%016llx 240_steps_queries_ms=%.3f snapshot_bytes=%llu refresh=PASS\n",
            y, enter, leave, (unsigned long long)hash, ms, (unsigned long long)bytes);
    }
    std::puts("PASS: 100 worlds created, fixture replayed, snapshots freed, worlds disposed");
}
