#ifndef WITTY_WINDOW_RASTER_MT_H
#define WITTY_WINDOW_RASTER_MT_H

#include "window_raster.h"

#include <stddef.h>
#include <stdint.h>

typedef struct {
    const void *data;
    size_t count;
} witty_raster_glyph_run;

static inline int witty_window_raster_effective_workers(int dirty_rows, int cpu_count) {
    if (dirty_rows < 8 || cpu_count <= 1) {
        return 1;
    }
    int w = dirty_rows / 4;
    if (w > cpu_count) w = cpu_count;
    if (w > 8) w = 8;
    return w < 1 ? 1 : w;
}

#if (defined(__linux__) || defined(__APPLE__)) && !defined(V3CACHE_NATIVE_INTERFACE)
#include <pthread.h>
#include <unistd.h>

typedef struct {
    const witty_raster_frame *frame;
    const witty_raster_glyph_run *runs;
    size_t run_count;
    int num_workers;
    uint64_t generation;
    int completed;
    bool shutdown;
} witty_raster_job;

typedef struct {
    pthread_mutex_t mu;
    pthread_cond_t start_cv;
    pthread_cond_t done_cv;
    pthread_t threads[7]; /* up to 7 worker threads + calling thread = 8 */
    int spawned;
    int cpu_count;
    witty_raster_job job;
} witty_raster_pool;

static inline void witty_raster_exec_band(const witty_raster_frame *frame,
    const witty_raster_glyph_run *runs, size_t run_count, int worker_id, int num_workers) {
    const int rows = frame->rows;
    if (rows <= 0) return;
    const int r0 = (rows * worker_id) / num_workers;
    const int r1 = (rows * (worker_id + 1)) / num_workers;
    if (r0 >= r1) return;

    witty_window_raster_background_band(frame, r0, r1);
    const int clip_top = witty_raster_row_band_top(frame, r0);
    const int clip_bottom = witty_raster_row_band_bottom(frame, r1 - 1);
    if (clip_top >= clip_bottom) return;

    /* runs[0] is block cursor, runs[1..rows] are screen rows 0..rows-1,
     * runs[rows+1] is non-block cursor overlay. */
    for (size_t i = 0; i < run_count; ++i) {
        if (runs[i].count == 0 || runs[i].data == NULL) continue;
        if (i >= 1 && i <= (size_t)rows) {
            const int sr = (int)(i - 1);
            if (sr + 1 < r0 || sr > r1) continue;
        }
        witty_window_raster_glyphs_band(frame, runs[i].data, runs[i].count, clip_top, clip_bottom);
    }
}

typedef struct {
    witty_raster_pool *pool;
    int worker_id;
} witty_raster_worker_arg;

static witty_raster_worker_arg g_witty_raster_worker_args[7];

static void *witty_raster_worker_main(void *arg) {
    witty_raster_worker_arg *wa = (witty_raster_worker_arg *)arg;
    witty_raster_pool *p = wa->pool;
    const int id = wa->worker_id;
    uint64_t seen_gen = 0;

    for (;;) {
        pthread_mutex_lock(&p->mu);
        while (!p->job.shutdown && p->job.generation == seen_gen) {
            pthread_cond_wait(&p->start_cv, &p->mu);
        }
        if (p->job.shutdown) {
            pthread_mutex_unlock(&p->mu);
            break;
        }
        seen_gen = p->job.generation;
        const int num_workers = p->job.num_workers;
        const witty_raster_frame *frame = p->job.frame;
        const witty_raster_glyph_run *runs = p->job.runs;
        const size_t run_count = p->job.run_count;
        pthread_mutex_unlock(&p->mu);

        if (id < num_workers) {
            witty_raster_exec_band(frame, runs, run_count, id, num_workers);
        }

        pthread_mutex_lock(&p->mu);
        p->job.completed++;
        if (p->job.completed >= p->spawned) {
            pthread_cond_signal(&p->done_cv);
        }
        pthread_mutex_unlock(&p->mu);
    }
    return NULL;
}

static witty_raster_pool g_witty_raster_pool;
static pthread_once_t g_witty_raster_pool_once = PTHREAD_ONCE_INIT;

static inline void witty_raster_pool_init(void) {
    memset(&g_witty_raster_pool, 0, sizeof(g_witty_raster_pool));
    pthread_mutex_init(&g_witty_raster_pool.mu, NULL);
    pthread_cond_init(&g_witty_raster_pool.start_cv, NULL);
    pthread_cond_init(&g_witty_raster_pool.done_cv, NULL);
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    g_witty_raster_pool.cpu_count = (n > 0 && n <= 64) ? (int)n : 1;
}

static inline witty_raster_pool *witty_raster_global_pool(void) {
    pthread_once(&g_witty_raster_pool_once, witty_raster_pool_init);
    return &g_witty_raster_pool;
}

static inline int witty_window_raster_frame_mt(const witty_raster_frame *frame,
    const witty_raster_glyph_run *runs, size_t run_count, int dirty_rows, int requested_workers) {
    if (!frame || frame->rows <= 0) {
        return 1;
    }
    witty_raster_pool *p = witty_raster_global_pool();
    int max_w = requested_workers > 0 ? requested_workers : p->cpu_count;
    int workers = witty_window_raster_effective_workers(dirty_rows, max_w);
    if (workers <= 1) {
        witty_window_raster_background(frame);
        for (size_t i = 0; i < run_count; ++i) {
            if (runs[i].count > 0 && runs[i].data != NULL) {
                witty_window_raster_glyphs(frame, runs[i].data, runs[i].count);
            }
        }
        return 1;
    }

    int need_extra = workers - 1;
    pthread_mutex_lock(&p->mu);
    while (p->spawned < need_extra && p->spawned < 7) {
        int idx = p->spawned;
        g_witty_raster_worker_args[idx].pool = p;
        g_witty_raster_worker_args[idx].worker_id = idx + 1;
        if (pthread_create(&p->threads[idx], NULL, witty_raster_worker_main, &g_witty_raster_worker_args[idx]) != 0) {
            break;
        }
        p->spawned++;
    }
    if (p->spawned + 1 < workers) {
        workers = p->spawned + 1;
    }
    if (workers <= 1) {
        pthread_mutex_unlock(&p->mu);
        witty_window_raster_background(frame);
        for (size_t i = 0; i < run_count; ++i) {
            if (runs[i].count > 0 && runs[i].data != NULL) {
                witty_window_raster_glyphs(frame, runs[i].data, runs[i].count);
            }
        }
        return 1;
    }
    p->job.frame = frame;
    p->job.runs = runs;
    p->job.run_count = run_count;
    p->job.num_workers = workers;
    p->job.completed = 0;
    p->job.generation++;
    pthread_cond_broadcast(&p->start_cv);
    pthread_mutex_unlock(&p->mu);

    /* Calling thread executes band 0. */
    witty_raster_exec_band(frame, runs, run_count, 0, workers);

    pthread_mutex_lock(&p->mu);
    while (p->job.completed < p->spawned) {
        pthread_cond_wait(&p->done_cv, &p->mu);
    }
    pthread_mutex_unlock(&p->mu);
    return workers;
}

#else

static inline int witty_window_raster_frame_mt(const witty_raster_frame *frame,
    const witty_raster_glyph_run *runs, size_t run_count, int dirty_rows, int requested_workers) {
    (void)dirty_rows;
    (void)requested_workers;
    if (!frame) return 1;
    witty_window_raster_background(frame);
    for (size_t i = 0; i < run_count; ++i) {
        if (runs[i].count > 0 && runs[i].data != NULL) {
            witty_window_raster_glyphs(frame, runs[i].data, runs[i].count);
        }
    }
    return 1;
}

#endif
#endif
