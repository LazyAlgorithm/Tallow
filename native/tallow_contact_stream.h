#pragma once
#include <stdint.h>
#include <stdbool.h>

// Internal rigid solver transitions, separate from legacy gameplay collection.
// Canonical full body IDs and copied object IDs survive removal of BOTH bodies.
// These are self-contained world-local lifecycle records, not live-body handles.
// Geometry is obtained
// separately from endpoint probes. Sequence in the buffer is callback order;
// unrelated pairs have no deterministic ordering across job threads.
typedef struct TnRigidPairEvent {
    uint32_t bodyA, bodyB;
    uint64_t objectA, objectB;
    int32_t started, sensor;
} TnRigidPairEvent;

#ifdef __cplusplus
extern "C" {
#endif
// Main thread between updates. Enabling starts empty; enable before bodies'
// first solve. Repeating the current selection is a no-op. Disable/re-enable
// after rollback/rebuild if using this ABI directly; the Beef adapter resets on
// Clear and successful exact restore. This stream is not a serialized cache.
void tn_contacts_stream_enable(void* world, bool enabled);
// Drops membership/events while retaining enablement. No synthetic exits.
void tn_contacts_stream_reset(void* world);
// Nonconsuming; total may exceed capacity. -1 for invalid buffer or disabled
// stream. BeginContactStep clears events but retains subshape membership. Raw
// cache removals (including sleep/invalidation) require endpoint reconciliation.
int32_t tn_contacts_stream_events(void* world, TnRigidPairEvent* output, int32_t capacity);
#ifdef __cplusplus
}
#endif
