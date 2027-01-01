#ifndef WITTY_UI_IPC_NIX_H
#define WITTY_UI_IPC_NIX_H

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>

static inline int witty_ipc_set_nonblock_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
    }
    int status = fcntl(fd, F_GETFL, 0);
    if (status < 0) {
        return -1;
    }
    return fcntl(fd, F_SETFL, status | O_NONBLOCK);
}

static inline int witty_ipc_open_stop_pipe(int *read_fd, int *write_fd) {
    int fds[2] = {-1, -1};
    if (pipe(fds) != 0) {
        return -1;
    }
    if (witty_ipc_set_nonblock_cloexec(fds[0]) != 0 ||
        witty_ipc_set_nonblock_cloexec(fds[1]) != 0) {
        close(fds[0]);
        close(fds[1]);
        return -1;
    }
    *read_fd = fds[0];
    *write_fd = fds[1];
    return 0;
}

static inline void witty_ipc_signal_stop_pipe(int write_fd) {
    if (write_fd < 0) {
        return;
    }
    char byte = 1;
    ssize_t written;
    do {
        written = write(write_fd, &byte, 1);
    } while (written < 0 && errno == EINTR);
    (void)written;
}

static inline int witty_ipc_wait_accept(int server_fd, int stop_read_fd) {
    struct pollfd fds[2];
    nfds_t nfds = 0;
    fds[nfds].fd = server_fd;
    fds[nfds].events = POLLIN;
    fds[nfds].revents = 0;
    nfds++;
    if (stop_read_fd >= 0) {
        fds[nfds].fd = stop_read_fd;
        fds[nfds].events = POLLIN;
        fds[nfds].revents = 0;
        nfds++;
    }
    for (;;) {
        int rc = poll(fds, nfds, -1);
        if (rc < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (stop_read_fd >= 0 && (fds[1].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0) {
            return 0;
        }
        if ((fds[0].revents & POLLIN) != 0) {
            return 1;
        }
        if ((fds[0].revents & (POLLHUP | POLLERR | POLLNVAL)) != 0) {
            return 0;
        }
    }
}

#endif
