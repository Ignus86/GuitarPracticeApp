#ifndef CATOMICS_H
#define CATOMICS_H

#include <stdint.h>

// Plain-field structs (importable into Swift) accessed only through these functions, which apply C11
// atomics by casting to _Atomic. This relies on _Atomic int64_t / void* having the same size, alignment
// and representation as the plain types, which holds for clang on every target we build (Apple arm64,
// Linux and Windows x86_64/arm64).

/// A 64-bit atomic integer for lock-free handoff between the real-time audio thread and other threads.
typedef struct { _Alignas(8) volatile int64_t value; } catomic_int64;

void catomic_int64_init(catomic_int64 *a, int64_t v);
int64_t catomic_int64_load_acquire(const catomic_int64 *a);
int64_t catomic_int64_load_relaxed(const catomic_int64 *a);
void catomic_int64_store_release(catomic_int64 *a, int64_t v);
int64_t catomic_int64_fetch_add(catomic_int64 *a, int64_t v);
int64_t catomic_int64_fetch_add_relaxed(catomic_int64 *a, int64_t v);
int64_t catomic_int64_exchange(catomic_int64 *a, int64_t v);

/// Atomic pointer for publishing immutable buffers to the real-time thread.
typedef struct { _Alignas(8) void * volatile value; } catomic_ptr;

void catomic_ptr_init(catomic_ptr *a, void *v);
void *catomic_ptr_load_acquire(const catomic_ptr *a);
void *catomic_ptr_exchange(catomic_ptr *a, void *v);

/// Memory fences.
void catomic_fence(void);
void catomic_fence_release(void);
void catomic_fence_acquire(void);

#endif
