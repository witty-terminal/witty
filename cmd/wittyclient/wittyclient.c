/*
 * wittyclient: minimal single-instance client launcher for `witty --server`.
 *
 * Links only libc (zero GUI, font, shader, or GC dependencies). Speaks Witty's
 * WIPC binary frame protocol over an owner-private Unix domain socket with
 * 0700 directory, 0600 socket, and SO_PEERCRED UID verification.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#define WITTY_IPC_MAGIC 0x57495043u /* "WIPC" */
#define WITTY_IPC_ACTION_NEW_WINDOW 0u
#define WITTY_IPC_MAX_MESSAGE_BYTES (64u * 1024u)
#define WITTY_IPC_MAX_ARGUMENTS 256u
#define WITTY_IPC_MAX_CLASS_LEN 128u
#define WITTY_IPC_MAX_UNIX_PATH 103u
#define WITTY_IPC_DEFAULT_CLASS "com.witty_terminal.witty"

static void put_be32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)((v >> 24) & 0xffu);
    dst[1] = (uint8_t)((v >> 16) & 0xffu);
    dst[2] = (uint8_t)((v >> 8) & 0xffu);
    dst[3] = (uint8_t)(v & 0xffu);
}

static bool validate_class(const char *cls) {
    if (!cls || cls[0] == '\0') return false;
    size_t len = strlen(cls);
    if (len > WITTY_IPC_MAX_CLASS_LEN) return false;
    if (strcmp(cls, ".") == 0 || strcmp(cls, "..") == 0 || strstr(cls, "..") != NULL) {
        return false;
    }
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)cls[i];
        if (c < 0x20 || c == 0x7f || c == '/' || c == '\\') {
            return false;
        }
    }
    return true;
}

static bool resolve_socket_path(const char *explicit_path, const char *cls, char *out, size_t out_size) {
    if (explicit_path && explicit_path[0] != '\0') {
        size_t len = strlen(explicit_path);
        if (len > WITTY_IPC_MAX_UNIX_PATH || len + 1 > out_size) {
            fprintf(stderr, "wittyclient: socket path exceeds Unix socket limit\n");
            return false;
        }
        memcpy(out, explicit_path, len + 1);
        return true;
    }
    if (!validate_class(cls)) {
        fprintf(stderr, "wittyclient: invalid class name\n");
        return false;
    }
    const char *xdg = getenv("XDG_RUNTIME_DIR");
    int n = -1;
    if (xdg && xdg[0] != '\0') {
        n = snprintf(out, out_size, "%s/witty/%s.sock", xdg, cls);
    } else {
        const char *tmp = getenv("TMPDIR");
        if (!tmp || tmp[0] == '\0') tmp = "/tmp";
        n = snprintf(out, out_size, "%s/witty-ipc-%u/%s.sock", tmp, (unsigned)getuid(), cls);
    }
    if (n <= 0 || (size_t)n > WITTY_IPC_MAX_UNIX_PATH || (size_t)n >= out_size) {
        fprintf(stderr, "wittyclient: resolved socket path exceeds Unix socket limit\n");
        return false;
    }
    return true;
}

static bool verify_socket_security(const char *socket_path) {
    char dir_buf[PATH_MAX];
    size_t len = strlen(socket_path);
    if (len >= sizeof(dir_buf)) return false;
    memcpy(dir_buf, socket_path, len + 1);
    char *slash = strrchr(dir_buf, '/');
    if (!slash) return false;
    if (slash == dir_buf) {
        dir_buf[1] = '\0';
    } else {
        *slash = '\0';
    }

    uid_t uid = getuid();
    struct stat dst;
    if (lstat(dir_buf, &dst) != 0) {
        fprintf(stderr, "wittyclient: cannot stat IPC dir %s: %s\n", dir_buf, strerror(errno));
        return false;
    }
    if (!S_ISDIR(dst.st_mode)) {
        fprintf(stderr, "wittyclient: IPC dir %s is not a real directory\n", dir_buf);
        return false;
    }
    if (dst.st_uid != uid || (dst.st_mode & 0077) != 0) {
        fprintf(stderr, "wittyclient: insecure IPC dir ownership or permissions: %s\n", dir_buf);
        return false;
    }

    struct stat sst;
    if (lstat(socket_path, &sst) != 0) {
        fprintf(stderr, "wittyclient: server socket unavailable at %s: %s\n", socket_path, strerror(errno));
        return false;
    }
    if (!S_ISSOCK(sst.st_mode)) {
        fprintf(stderr, "wittyclient: IPC path is not a Unix domain socket: %s\n", socket_path);
        return false;
    }
    if (sst.st_uid != uid || (sst.st_mode & 0077) != 0) {
        fprintf(stderr, "wittyclient: insecure IPC socket ownership or permissions: %s\n", socket_path);
        return false;
    }
    return true;
}

static int connect_verified(const char *socket_path) {
    if (!verify_socket_security(socket_path)) {
        return -1;
    }
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) {
        fprintf(stderr, "wittyclient: socket() failed: %s\n", strerror(errno));
        return -1;
    }
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    size_t len = strlen(socket_path);
    memcpy(addr.sun_path, socket_path, len + 1);
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        fprintf(stderr, "wittyclient: connect(%s) failed: %s\n", socket_path, strerror(errno));
        close(fd);
        return -1;
    }
#ifdef __linux__
    struct ucred cred;
    socklen_t clen = sizeof(cred);
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &clen) != 0) {
        fprintf(stderr, "wittyclient: SO_PEERCRED failed: %s\n", strerror(errno));
        close(fd);
        return -1;
    }
    if (cred.uid != getuid()) {
        fprintf(stderr, "wittyclient: server UID %u does not match caller UID %u\n",
                (unsigned)cred.uid, (unsigned)getuid());
        close(fd);
        return -1;
    }
#endif
    return fd;
}

static bool write_all(int fd, const uint8_t *buf, size_t len) {
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, buf + off, len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        off += (size_t)n;
    }
    return true;
}

static void print_usage(const char *prog) {
    fprintf(stderr,
        "Usage: %s [OPTIONS] [-e COMMAND [ARGS...]]\n"
        "\n"
        "Options:\n"
        "  --socket PATH              Override Witty server Unix socket path\n"
        "  --class NAME               Target instance class (default: %s)\n"
        "  --title TITLE              Set initial window title\n"
        "  --working-directory DIR    Initial working directory (default: cwd)\n"
        "  -N, --no-wait              Return immediately after submitting request\n"
        "  -h, --help                 Show this help message\n",
        prog ? prog : "wittyclient", WITTY_IPC_DEFAULT_CLASS);
}

int main(int argc, char **argv) {
    const char *explicit_socket = NULL;
    const char *cls = WITTY_IPC_DEFAULT_CLASS;
    const char *title = NULL;
    const char *workdir = NULL;
    int cmd_start = -1;

    for (int i = 1; i < argc; i++) {
        const char *arg = argv[i];
        if (strcmp(arg, "-h") == 0 || strcmp(arg, "--help") == 0) {
            print_usage(argv[0]);
            return 0;
        }
        if (strcmp(arg, "-N") == 0 || strcmp(arg, "--no-wait") == 0) {
            continue;
        }
        if (strcmp(arg, "-e") == 0) {
            if (i + 1 >= argc) {
                fprintf(stderr, "wittyclient: -e requires a command argument\n");
                return 2;
            }
            cmd_start = i + 1;
            break;
        }
        if (strncmp(arg, "--socket=", 9) == 0) {
            explicit_socket = arg + 9;
        } else if (strcmp(arg, "--socket") == 0 && i + 1 < argc) {
            explicit_socket = argv[++i];
        } else if (strncmp(arg, "--class=", 8) == 0) {
            cls = arg + 8;
        } else if (strcmp(arg, "--class") == 0 && i + 1 < argc) {
            cls = argv[++i];
        } else if (strncmp(arg, "--title=", 8) == 0) {
            title = arg + 8;
        } else if (strcmp(arg, "--title") == 0 && i + 1 < argc) {
            title = argv[++i];
        } else if (strncmp(arg, "--working-directory=", 20) == 0) {
            workdir = arg + 20;
        } else if (strcmp(arg, "--working-directory") == 0 && i + 1 < argc) {
            workdir = argv[++i];
        } else {
            fprintf(stderr, "wittyclient: unknown option: %s\n", arg);
            print_usage(argv[0]);
            return 2;
        }
    }

    char cwd_buf[PATH_MAX];
    if (!workdir && getcwd(cwd_buf, sizeof(cwd_buf)) != NULL) {
        workdir = cwd_buf;
    }

    char wd_opt[PATH_MAX + 32];
    char title_opt[4096];
    const char *ipc_args[WITTY_IPC_MAX_ARGUMENTS];
    uint32_t ipc_argc = 0;

    if (workdir && workdir[0] != '\0') {
        int n = snprintf(wd_opt, sizeof(wd_opt), "--working-directory=%s", workdir);
        if (n > 0 && (size_t)n < sizeof(wd_opt) && ipc_argc < WITTY_IPC_MAX_ARGUMENTS) {
            ipc_args[ipc_argc++] = wd_opt;
        }
    }
    if (title && title[0] != '\0') {
        int n = snprintf(title_opt, sizeof(title_opt), "--title=%s", title);
        if (n > 0 && (size_t)n < sizeof(title_opt) && ipc_argc < WITTY_IPC_MAX_ARGUMENTS) {
            ipc_args[ipc_argc++] = title_opt;
        }
    }
    if (cmd_start >= 0) {
        if (ipc_argc >= WITTY_IPC_MAX_ARGUMENTS) {
            fprintf(stderr, "wittyclient: too many IPC arguments\n");
            return 2;
        }
        ipc_args[ipc_argc++] = "-e";
        for (int i = cmd_start; i < argc; i++) {
            if (ipc_argc >= WITTY_IPC_MAX_ARGUMENTS) {
                fprintf(stderr, "wittyclient: too many IPC arguments\n");
                return 2;
            }
            ipc_args[ipc_argc++] = argv[i];
        }
    }

    /* Compute WIPC body size and serialize. */
    size_t body_len = 4 + 1;
    if (ipc_argc > 0) {
        body_len += 4;
        for (uint32_t i = 0; i < ipc_argc; i++) {
            size_t alen = strlen(ipc_args[i]);
            if (alen > WITTY_IPC_MAX_MESSAGE_BYTES || body_len + 4 + alen > WITTY_IPC_MAX_MESSAGE_BYTES) {
                fprintf(stderr, "wittyclient: IPC payload exceeds %u bytes\n", WITTY_IPC_MAX_MESSAGE_BYTES);
                return 2;
            }
            body_len += 4 + alen;
        }
    }

    size_t frame_len = 8 + body_len;
    uint8_t *frame = (uint8_t *)malloc(frame_len);
    if (!frame) {
        fprintf(stderr, "wittyclient: out of memory\n");
        return 1;
    }

    size_t pos = 0;
    put_be32(frame + pos, WITTY_IPC_MAGIC); pos += 4;
    put_be32(frame + pos, (uint32_t)body_len); pos += 4;
    put_be32(frame + pos, WITTY_IPC_ACTION_NEW_WINDOW); pos += 4;
    if (ipc_argc == 0) {
        frame[pos++] = 0;
    } else {
        frame[pos++] = 1;
        put_be32(frame + pos, ipc_argc); pos += 4;
        for (uint32_t i = 0; i < ipc_argc; i++) {
            uint32_t alen = (uint32_t)strlen(ipc_args[i]);
            put_be32(frame + pos, alen); pos += 4;
            memcpy(frame + pos, ipc_args[i], alen); pos += alen;
        }
    }

    char socket_path[WITTY_IPC_MAX_UNIX_PATH + 1];
    if (!resolve_socket_path(explicit_socket, cls, socket_path, sizeof(socket_path))) {
        free(frame);
        return 2;
    }

    int fd = connect_verified(socket_path);
    if (fd < 0) {
        free(frame);
        return 1;
    }

    bool ok = write_all(fd, frame, frame_len);
    close(fd);
    free(frame);
    if (!ok) {
        fprintf(stderr, "wittyclient: failed to send IPC frame: %s\n", strerror(errno));
        return 1;
    }
    return 0;
}
