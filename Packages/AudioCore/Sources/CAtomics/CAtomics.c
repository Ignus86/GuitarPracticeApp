#include "CAtomics.h"
#include <stdatomic.h>

void catomic_int64_init(catomic_int64 *a, int64_t v) {
    atomic_init((_Atomic int64_t *)&a->value, v);
}

int64_t catomic_int64_load_acquire(const catomic_int64 *a) {
    return atomic_load_explicit((_Atomic int64_t *)&a->value, memory_order_acquire);
}

int64_t catomic_int64_load_relaxed(const catomic_int64 *a) {
    return atomic_load_explicit((_Atomic int64_t *)&a->value, memory_order_relaxed);
}

void catomic_int64_store_release(catomic_int64 *a, int64_t v) {
    atomic_store_explicit((_Atomic int64_t *)&a->value, v, memory_order_release);
}

int64_t catomic_int64_fetch_add(catomic_int64 *a, int64_t v) {
    return atomic_fetch_add_explicit((_Atomic int64_t *)&a->value, v, memory_order_acq_rel);
}

int64_t catomic_int64_fetch_add_relaxed(catomic_int64 *a, int64_t v) {
    return atomic_fetch_add_explicit((_Atomic int64_t *)&a->value, v, memory_order_relaxed);
}

int64_t catomic_int64_exchange(catomic_int64 *a, int64_t v) {
    return atomic_exchange_explicit((_Atomic int64_t *)&a->value, v, memory_order_acq_rel);
}

void catomic_ptr_init(catomic_ptr *a, void *v) {
    atomic_init((_Atomic(void *) *)&a->value, v);
}

void *catomic_ptr_load_acquire(const catomic_ptr *a) {
    return atomic_load_explicit((_Atomic(void *) *)&a->value, memory_order_acquire);
}

void *catomic_ptr_exchange(catomic_ptr *a, void *v) {
    return atomic_exchange_explicit((_Atomic(void *) *)&a->value, v, memory_order_acq_rel);
}

void catomic_fence(void) { atomic_thread_fence(memory_order_seq_cst); }
void catomic_fence_release(void) { atomic_thread_fence(memory_order_release); }
void catomic_fence_acquire(void) { atomic_thread_fence(memory_order_acquire); }
