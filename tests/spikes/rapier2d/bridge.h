#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* D3-only planar ABI: fixture slots 0=floor, 1=falling ball, 2=trigger,
   3=kinematic follower. No production provider or engine registration. */
void* d3_world_new(void);
void d3_world_free(void* world);
void d3_step(void* world);
void d3_pose(void* world, int slot, float* x, float* y);
void d3_teleport(void* world, int slot, float x, float y);
void d3_refresh(void* world);
int d3_trigger(void* world, int slot);
int d3_contact(void* world, int slot);
int d3_ray(void* world, float x, float y, float* distance);
uint64_t d3_snapshot_size(void* world);
#ifdef __cplusplus
}
#endif
