#ifndef CATOMICS_H
#define CATOMICS_H

#include <stdint.h>

/// A 64-bit atomic counter with acquire/release ordering, for single-producer/single-consumer handoff
/// between the real-time audio thread and the analysis thread (no locks, no allocation).
typedef struct { _Alignas(8) volatile int64_t value; } catomic_int64;

void catomic_int64_init(catomic_int64 *a, int64_t v);
int64_t catomic_int64_load_acquire(const catomic_int64 *a);
void catomic_int64_store_release(catomic_int64 *a, int64_t v);
int64_t catomic_int64_fetch_add(catomic_int64 *a, int64_t v);

/// Atomic pointer for publishing immutable buffers to the real-time thread.
typedef struct { _Alignas(8) void * volatile value; } catomic_ptr;

void catomic_ptr_init(catomic_ptr *a, void *v);
void *catomic_ptr_load_acquire(const catomic_ptr *a);
void *catomic_ptr_exchange(catomic_ptr *a, void *v);

/// Full memory barrier (orders every load and store before it against every one after it).
void catomic_fence(void);

#endif
