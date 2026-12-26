#ifndef WITTY_EXEC_READER_NIX_H
#define WITTY_EXEC_READER_NIX_H

#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>

#define WITTY_PTY_RING_SLOTS 16
#define WITTY_PTY_RING_MASK (WITTY_PTY_RING_SLOTS - 1)

struct witty_pty_ring {
    uint8_t *slots[WITTY_PTY_RING_SLOTS];
    size_t lens[WITTY_PTY_RING_SLOTS];
    size_t slot_cap;
    _Atomic uint64_t head;
    _Atomic uint64_t tail;
    _Atomic int consumer_waiting;
    _Atomic int producer_waiting;
    _Atomic int done;
    pthread_mutex_t wake_mtx;
    pthread_cond_t not_empty;
    pthread_cond_t not_full;
};

static inline void *witty_pty_ring_create(size_t slot_cap) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)calloc(1, sizeof(*r));
    if (r == NULL) {
        return NULL;
    }
    r->slot_cap = slot_cap;
    for (int i = 0; i < WITTY_PTY_RING_SLOTS; ++i) {
        r->slots[i] = (uint8_t *)malloc(slot_cap);
        if (r->slots[i] == NULL) {
            for (int j = 0; j < i; ++j) {
                free(r->slots[j]);
            }
            free(r);
            return NULL;
        }
    }
    atomic_init(&r->head, 0);
    atomic_init(&r->tail, 0);
    atomic_init(&r->consumer_waiting, 0);
    atomic_init(&r->producer_waiting, 0);
    atomic_init(&r->done, 0);
    if (pthread_mutex_init(&r->wake_mtx, NULL) != 0) {
        for (int i = 0; i < WITTY_PTY_RING_SLOTS; ++i) {
            free(r->slots[i]);
        }
        free(r);
        return NULL;
    }
    if (pthread_cond_init(&r->not_empty, NULL) != 0) {
        pthread_mutex_destroy(&r->wake_mtx);
        for (int i = 0; i < WITTY_PTY_RING_SLOTS; ++i) {
            free(r->slots[i]);
        }
        free(r);
        return NULL;
    }
    if (pthread_cond_init(&r->not_full, NULL) != 0) {
        pthread_cond_destroy(&r->not_empty);
        pthread_mutex_destroy(&r->wake_mtx);
        for (int i = 0; i < WITTY_PTY_RING_SLOTS; ++i) {
            free(r->slots[i]);
        }
        free(r);
        return NULL;
    }
    return r;
}

static inline void witty_pty_ring_free(void *ptr) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    if (r == NULL) {
        return;
    }
    pthread_cond_destroy(&r->not_full);
    pthread_cond_destroy(&r->not_empty);
    pthread_mutex_destroy(&r->wake_mtx);
    for (int i = 0; i < WITTY_PTY_RING_SLOTS; ++i) {
        free(r->slots[i]);
    }
    free(r);
}

static inline int witty_pty_ring_acquire_slot(void *ptr, uint8_t **out_buf) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    const uint64_t h = atomic_load_explicit(&r->head, memory_order_relaxed);
    const uint64_t t = atomic_load_explicit(&r->tail, memory_order_acquire);
    if ((h - t) < WITTY_PTY_RING_SLOTS) {
        *out_buf = r->slots[h & WITTY_PTY_RING_MASK];
        return 1;
    }
    pthread_mutex_lock(&r->wake_mtx);
    atomic_store_explicit(&r->producer_waiting, 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_seq_cst);
    while ((h - atomic_load_explicit(&r->tail, memory_order_acquire)) >= WITTY_PTY_RING_SLOTS &&
           !atomic_load_explicit(&r->done, memory_order_acquire)) {
        pthread_cond_wait(&r->not_full, &r->wake_mtx);
    }
    atomic_store_explicit(&r->producer_waiting, 0, memory_order_relaxed);
    const int is_done = atomic_load_explicit(&r->done, memory_order_acquire);
    pthread_mutex_unlock(&r->wake_mtx);
    if (is_done) {
        return 0;
    }
    *out_buf = r->slots[h & WITTY_PTY_RING_MASK];
    return 1;
}

static inline void witty_pty_ring_commit_slot(void *ptr, size_t len) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    const uint64_t h = atomic_load_explicit(&r->head, memory_order_relaxed);
    r->lens[h & WITTY_PTY_RING_MASK] = len;
    atomic_store_explicit(&r->head, h + 1, memory_order_release);
    atomic_thread_fence(memory_order_seq_cst);
    if (atomic_load_explicit(&r->consumer_waiting, memory_order_relaxed)) {
        pthread_mutex_lock(&r->wake_mtx);
        pthread_cond_signal(&r->not_empty);
        pthread_mutex_unlock(&r->wake_mtx);
    }
}

static inline void witty_pty_ring_finish(void *ptr) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    pthread_mutex_lock(&r->wake_mtx);
    atomic_store_explicit(&r->done, 1, memory_order_release);
    pthread_cond_broadcast(&r->not_empty);
    pthread_cond_broadcast(&r->not_full);
    pthread_mutex_unlock(&r->wake_mtx);
}

static inline int witty_pty_ring_consumer_idle(void *ptr) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    const uint64_t h = atomic_load_explicit(&r->head, memory_order_acquire);
    const uint64_t t = atomic_load_explicit(&r->tail, memory_order_acquire);
    return h == t;
}

static inline int witty_pty_ring_consume_begin(void *ptr, uint8_t **out_buf, size_t *out_len) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    const uint64_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
    uint64_t h = atomic_load_explicit(&r->head, memory_order_acquire);
    if (t < h) {
        *out_buf = r->slots[t & WITTY_PTY_RING_MASK];
        *out_len = r->lens[t & WITTY_PTY_RING_MASK];
        return 1;
    }
    if (atomic_load_explicit(&r->done, memory_order_acquire)) {
        h = atomic_load_explicit(&r->head, memory_order_acquire);
        if (t == h) {
            return 0;
        }
        *out_buf = r->slots[t & WITTY_PTY_RING_MASK];
        *out_len = r->lens[t & WITTY_PTY_RING_MASK];
        return 1;
    }
    pthread_mutex_lock(&r->wake_mtx);
    atomic_store_explicit(&r->consumer_waiting, 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_seq_cst);
    while (t == atomic_load_explicit(&r->head, memory_order_acquire) &&
           !atomic_load_explicit(&r->done, memory_order_acquire)) {
        pthread_cond_wait(&r->not_empty, &r->wake_mtx);
    }
    atomic_store_explicit(&r->consumer_waiting, 0, memory_order_relaxed);
    h = atomic_load_explicit(&r->head, memory_order_acquire);
    pthread_mutex_unlock(&r->wake_mtx);
    if (t < h) {
        *out_buf = r->slots[t & WITTY_PTY_RING_MASK];
        *out_len = r->lens[t & WITTY_PTY_RING_MASK];
        return 1;
    }
    return 0;
}

static inline void witty_pty_ring_consume_end_n(void *ptr, uint64_t count) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    const uint64_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
    atomic_store_explicit(&r->tail, t + count, memory_order_release);
    atomic_thread_fence(memory_order_seq_cst);
    if (atomic_load_explicit(&r->producer_waiting, memory_order_relaxed)) {
        pthread_mutex_lock(&r->wake_mtx);
        pthread_cond_signal(&r->not_full);
        pthread_mutex_unlock(&r->wake_mtx);
    }
}

static inline void witty_pty_ring_consume_end(void *ptr) {
    witty_pty_ring_consume_end_n(ptr, 1);
}

static inline int witty_pty_ring_peek_at(void *ptr, uint64_t offset, uint8_t **out_buf, size_t *out_len) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    const uint64_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
    const uint64_t h = atomic_load_explicit(&r->head, memory_order_acquire);
    const uint64_t idx = t + offset;
    if (idx < h) {
        *out_buf = r->slots[idx & WITTY_PTY_RING_MASK];
        *out_len = r->lens[idx & WITTY_PTY_RING_MASK];
        return 1;
    }
    return 0;
}

static inline int witty_pty_ring_has_more(void *ptr) {
    struct witty_pty_ring *r = (struct witty_pty_ring *)ptr;
    const uint64_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
    const uint64_t h = atomic_load_explicit(&r->head, memory_order_acquire);
    return h > t;
}

#endif
