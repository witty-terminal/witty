#ifndef WITTY_INTERNAL_OS_PIPE_NIX_H
#define WITTY_INTERNAL_OS_PIPE_NIX_H

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stddef.h>
#include <time.h>
#include <unistd.h>

/*
 * Write to a pipe descriptor without terminating the process on SIGPIPE when
 * the read end is already closed, preserving errno == EPIPE for the caller.
 */
static inline ssize_t witty_pipe_write_nosigpipe(int fd, const void *buf, size_t count) {
#if defined(__APPLE__)
    (void)fcntl(fd, F_SETNOSIGPIPE, 1);
    ssize_t written;
    do {
        written = write(fd, buf, count);
    } while (written < 0 && errno == EINTR);
    return written;
#else
    sigset_t pipe_set;
    sigset_t pending_before;
    sigset_t old_set;
    sigemptyset(&pipe_set);
    sigaddset(&pipe_set, SIGPIPE);
    sigemptyset(&pending_before);
    (void)sigpending(&pending_before);
    const int had_pending = sigismember(&pending_before, SIGPIPE) == 1;
    const int masked = pthread_sigmask(SIG_BLOCK, &pipe_set, &old_set) == 0;

    ssize_t written;
    do {
        written = write(fd, buf, count);
    } while (written < 0 && errno == EINTR);
    const int saved_errno = errno;

    if (masked) {
        if (written < 0 && saved_errno == EPIPE && !had_pending) {
#if defined(__linux__) || defined(__FreeBSD__)
            struct timespec zero_ts;
            zero_ts.tv_sec = 0;
            zero_ts.tv_nsec = 0;
            (void)sigtimedwait(&pipe_set, NULL, &zero_ts);
#else
            sigset_t pending_after;
            sigemptyset(&pending_after);
            if (sigpending(&pending_after) == 0 && sigismember(&pending_after, SIGPIPE) == 1) {
                int sig = 0;
                (void)sigwait(&pipe_set, &sig);
            }
#endif
        }
        (void)pthread_sigmask(SIG_SETMASK, &old_set, NULL);
    }
    errno = saved_errno;
    return written;
#endif
}

#endif
