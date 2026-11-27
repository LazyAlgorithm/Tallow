#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Stable engine ABI; no Rapier structs cross this boundary. */
typedef struct TnPose2D { float x, y, angle; } TnPose2D;
int32_t tn_physics2d_available(void);
void* tn_physics2d_new(void);
void tn_physics2d_free(void* world);
uint32_t tn_physics2d_body(void*, float x, float y, float angle, int32_t motion,
                         int32_t shape, float hx, float hy, float radius, int32_t sensor);
int32_t tn_physics2d_destroy(void*, uint32_t body);
int32_t tn_physics2d_pose(void*, uint32_t body, TnPose2D* pose);
int32_t tn_physics2d_set_pose(void*, uint32_t body, const TnPose2D* pose);
int32_t tn_physics2d_gravity(void*, float x, float y);
int32_t tn_physics2d_step(void*, float dt);
int32_t tn_physics2d_refresh(void*, int32_t contacts);
int32_t tn_physics2d_pair(void*, uint32_t a, uint32_t b, int32_t sensor);
uint32_t tn_physics2d_ray(void*, float x, float y, float dx, float dy, float distance, float* hitDistance);
#ifdef __cplusplus
}
#endif
