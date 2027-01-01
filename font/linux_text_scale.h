#ifndef WITTY_FONT_LINUX_TEXT_SCALE_H
#define WITTY_FONT_LINUX_TEXT_SCALE_H

#include <math.h>
#include <stdint.h>
#include <string.h>

/*
 * Sanitize a desktop text-scaling-factor value. Invalid, non-finite, or
 * non-positive values fall back to 1.0; valid values clamp to [0.5, 4.0].
 */
static inline double witty_linux_sanitize_text_scale(double value) {
    if (!isfinite(value) || value <= 0.0) {
        return 1.0;
    }
    if (value < 0.5) {
        return 0.5;
    }
    if (value > 4.0) {
        return 4.0;
    }
    return value;
}

/*
 * Parse the D-Bus reply body of org.freedesktop.portal.Settings.Read(
 * "org.gnome.desktop.interface", "text-scaling-factor").
 *
 * Accepts both nested variant v(v(d)) (standard xdg-desktop-portal reply) and
 * single variant v(d), aligned per the D-Bus wire specification (8-byte
 * alignment for IEEE-754 double relative to body start).
 */
static inline double witty_linux_parse_text_scale_dbus_body(
    const uint8_t *body,
    uint32_t body_len,
    int *out_ok
) {
    if (out_ok) *out_ok = 0;
    if (!body || body_len < 16) {
        return 1.0;
    }
    size_t pos = 0;
    for (int depth = 0; depth < 3; depth++) {
        if (pos + 3 > body_len) {
            return 1.0;
        }
        uint8_t sig_len = body[pos++];
        if (sig_len != 1) {
            return 1.0;
        }
        uint8_t sig = body[pos++];
        uint8_t nul = body[pos++];
        if (nul != 0) {
            return 1.0;
        }
        if (sig == 'v') {
            continue;
        }
        if (sig == 'd') {
            pos = (pos + 7u) & ~((size_t)7u);
            if (pos + 8 > body_len) {
                return 1.0;
            }
            double val = 1.0;
            memcpy(&val, body + pos, 8);
            if (!isfinite(val) || val <= 0.0) {
                return 1.0;
            }
            if (out_ok) *out_ok = 1;
            return witty_linux_sanitize_text_scale(val);
        }
        return 1.0;
    }
    return 1.0;
}

#ifdef __linux__

#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static inline int witty_ts_hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

static inline size_t witty_ts_unescape(const char *src, size_t src_len, char *dst, size_t dst_cap) {
    size_t out = 0;
    for (size_t i = 0; i < src_len && out < dst_cap; i++) {
        if (src[i] == '%' && i + 2 < src_len) {
            int hi = witty_ts_hex_val(src[i + 1]);
            int lo = witty_ts_hex_val(src[i + 2]);
            if (hi >= 0 && lo >= 0) {
                dst[out++] = (char)((hi << 4) | lo);
                i += 2;
                continue;
            }
        }
        dst[out++] = src[i];
    }
    return out;
}

static inline int witty_ts_parse_unix_addr(struct sockaddr_un *out, socklen_t *out_len) {
    memset(out, 0, sizeof(*out));
    out->sun_family = AF_UNIX;
    const char *addr = getenv("DBUS_SESSION_BUS_ADDRESS");
    if (!addr || addr[0] == '\0') {
        const char *xdg = getenv("XDG_RUNTIME_DIR");
        if (!xdg || xdg[0] == '\0') return -1;
        int n = snprintf(out->sun_path, sizeof(out->sun_path), "%s/bus", xdg);
        if (n <= 0 || (size_t)n >= sizeof(out->sun_path)) return -1;
        *out_len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + (size_t)n + 1);
        return 1;
    }
    if (strncmp(addr, "unix:", 5) != 0) {
        return 0;
    }
    const char *p = addr + 5;
    const char *end = strchr(p, ';');
    if (!end) end = p + strlen(p);
    while (p < end) {
        const char *comma = memchr(p, ',', (size_t)(end - p));
        if (!comma) comma = end;
        if ((size_t)(comma - p) > 5 && strncmp(p, "path=", 5) == 0) {
            size_t n = witty_ts_unescape(p + 5, (size_t)(comma - (p + 5)), out->sun_path, sizeof(out->sun_path) - 1);
            if (n == 0) return -1;
            out->sun_path[n] = '\0';
            *out_len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + n + 1);
            return 1;
        }
        if ((size_t)(comma - p) > 9 && strncmp(p, "abstract=", 9) == 0) {
            out->sun_path[0] = '\0';
            size_t n = witty_ts_unescape(p + 9, (size_t)(comma - (p + 9)), out->sun_path + 1, sizeof(out->sun_path) - 2);
            if (n == 0) return -1;
            *out_len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1 + n);
            return 1;
        }
        p = (comma < end) ? comma + 1 : end;
    }
    return 0;
}

static inline int witty_ts_write_all(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t off = 0;
    while (off < len) {
        ssize_t n = send(fd, p + off, len - off, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        off += (size_t)n;
    }
    return 0;
}

static inline int witty_ts_read_all(int fd, void *buf, size_t len) {
    uint8_t *p = (uint8_t *)buf;
    size_t off = 0;
    while (off < len) {
        ssize_t n = recv(fd, p + off, len - off, 0);
        if (n <= 0) {
            if (n < 0 && errno == EINTR) continue;
            return -1;
        }
        off += (size_t)n;
    }
    return 0;
}

static inline size_t witty_ts_put_u32(uint8_t *buf, size_t off, uint32_t v) {
    memcpy(buf + off, &v, 4);
    return off + 4;
}

static inline size_t witty_ts_align(size_t off, size_t align) {
    return (off + (align - 1)) & ~(align - 1);
}

static inline size_t witty_ts_put_hdr_str(uint8_t *buf, size_t off, uint8_t code, char sig, const char *val) {
    off = witty_ts_align(off, 8);
    buf[off++] = code;
    buf[off++] = 1;
    buf[off++] = (uint8_t)sig;
    buf[off++] = 0;
    uint32_t len = (uint32_t)strlen(val);
    off = witty_ts_put_u32(buf, off, len);
    memcpy(buf + off, val, len + 1);
    return off + len + 1;
}

static inline size_t witty_ts_put_hdr_sig(uint8_t *buf, size_t off, const char *sig) {
    off = witty_ts_align(off, 8);
    buf[off++] = 8;
    buf[off++] = 1;
    buf[off++] = 'g';
    buf[off++] = 0;
    uint8_t len = (uint8_t)strlen(sig);
    buf[off++] = len;
    memcpy(buf + off, sig, len + 1);
    return off + len + 1;
}

static inline int witty_ts_send_call(
    int fd, uint32_t serial, const char *dest, const char *path,
    const char *iface, const char *member, const char *body_sig,
    const uint8_t *body, uint32_t body_len
) {
    uint8_t msg[512] = {0};
    size_t off = 16;
    off = witty_ts_put_hdr_str(msg, off, 1, 'o', path);
    off = witty_ts_put_hdr_str(msg, off, 2, 's', iface);
    off = witty_ts_put_hdr_str(msg, off, 3, 's', member);
    off = witty_ts_put_hdr_str(msg, off, 6, 's', dest);
    if (body_sig && body_sig[0] != '\0') {
        off = witty_ts_put_hdr_sig(msg, off, body_sig);
    }
    uint32_t fields_len = (uint32_t)(off - 16);
    size_t hdr_total = witty_ts_align(off, 8);
    while (off < hdr_total) msg[off++] = 0;
    if (hdr_total + body_len > sizeof(msg)) return -1;
    msg[0] = 'l';
    msg[1] = 1;
    msg[2] = 0;
    msg[3] = 1;
    witty_ts_put_u32(msg, 4, body_len);
    witty_ts_put_u32(msg, 8, serial);
    witty_ts_put_u32(msg, 12, fields_len);
    if (body_len > 0) {
        memcpy(msg + hdr_total, body, body_len);
    }
    return witty_ts_write_all(fd, msg, hdr_total + body_len);
}

static inline int witty_ts_recv_reply(
    int fd, uint32_t target_serial, uint8_t *out_type,
    uint8_t *out_body, size_t body_cap, uint32_t *out_body_len
) {
    uint8_t hdr[16];
    uint8_t fields[4096];
    for (int tries = 0; tries < 16; tries++) {
        if (witty_ts_read_all(fd, hdr, 16) != 0) return -1;
        if (hdr[0] != 'l') return -1;
        uint8_t mtype = hdr[1];
        uint32_t body_len = 0, fields_len = 0;
        memcpy(&body_len, hdr + 4, 4);
        memcpy(&fields_len, hdr + 12, 4);
        size_t fields_padded = witty_ts_align(fields_len, 8);
        if (fields_padded > sizeof(fields)) return -1;
        if (fields_padded > 0 && witty_ts_read_all(fd, fields, fields_padded) != 0) return -1;

        uint32_t reply_serial = 0;
        bool has_reply_serial = false;
        size_t pos = 0;
        while (pos + 4 <= fields_len) {
            pos = witty_ts_align(pos, 8);
            if (pos + 4 > fields_len) break;
            uint8_t code = fields[pos++];
            uint8_t sig_len = fields[pos++];
            if (pos + sig_len + 1 > fields_len) break;
            char sig = (sig_len == 1) ? (char)fields[pos] : '\0';
            pos += sig_len + 1;
            if (sig == 'u') {
                pos = witty_ts_align(pos, 4);
                if (pos + 4 > fields_len) break;
                uint32_t v = 0;
                memcpy(&v, fields + pos, 4);
                pos += 4;
                if (code == 5) {
                    reply_serial = v;
                    has_reply_serial = true;
                }
            } else if (sig == 's' || sig == 'o') {
                pos = witty_ts_align(pos, 4);
                if (pos + 4 > fields_len) break;
                uint32_t sl = 0;
                memcpy(&sl, fields + pos, 4);
                pos += 4;
                if (pos + sl + 1 > fields_len) break;
                pos += sl + 1;
            } else if (sig == 'g') {
                if (pos + 1 > fields_len) break;
                uint8_t gl = fields[pos++];
                if (pos + gl + 1 > fields_len) break;
                pos += gl + 1;
            } else {
                break;
            }
        }

        if (has_reply_serial && reply_serial == target_serial) {
            if (body_len > body_cap) return -1;
            if (body_len > 0 && witty_ts_read_all(fd, out_body, body_len) != 0) return -1;
            *out_type = mtype;
            *out_body_len = body_len;
            return 0;
        }
        uint8_t discard[256];
        uint32_t left = body_len;
        while (left > 0) {
            size_t chunk = left < sizeof(discard) ? left : sizeof(discard);
            if (witty_ts_read_all(fd, discard, chunk) != 0) return -1;
            left -= (uint32_t)chunk;
        }
    }
    return -1;
}

static inline int witty_ts_read_line(int fd, char *buf, size_t cap) {
    size_t n = 0;
    while (n + 1 < cap) {
        char c = 0;
        if (witty_ts_read_all(fd, &c, 1) != 0) return -1;
        buf[n++] = c;
        if (c == '\n') break;
    }
    buf[n] = '\0';
    return (int)n;
}

/*
 * Query org.freedesktop.portal.Settings.Read("org.gnome.desktop.interface",
 * "text-scaling-factor") over a raw AF_UNIX D-Bus socket so Witty never links
 * libgio-2.0, libglib-2.0, or libgtk into DT_NEEDED.
 */
static inline double witty_linux_query_text_scaling_factor_raw(void) {
    struct sockaddr_un addr;
    socklen_t addr_len = 0;
    if (witty_ts_parse_unix_addr(&addr, &addr_len) <= 0) {
        return 1.0;
    }
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) {
        return 1.0;
    }
    struct timeval tv = { .tv_sec = 0, .tv_usec = 150000 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    if (connect(fd, (struct sockaddr *)&addr, addr_len) != 0) {
        close(fd);
        return 1.0;
    }

    char uid_str[32];
    char auth_cmd[128];
    int ulen = snprintf(uid_str, sizeof(uid_str), "%u", (unsigned)getuid());
    if (ulen <= 0) {
        close(fd);
        return 1.0;
    }
    int alen = snprintf(auth_cmd, sizeof(auth_cmd), "%cAUTH EXTERNAL ", 0);
    static const char hex[] = "0123456789abcdef";
    for (int i = 0; i < ulen && alen + 4 < (int)sizeof(auth_cmd); i++) {
        unsigned char ch = (unsigned char)uid_str[i];
        auth_cmd[alen++] = hex[ch >> 4];
        auth_cmd[alen++] = hex[ch & 0x0f];
    }
    auth_cmd[alen++] = '\r';
    auth_cmd[alen++] = '\n';
    if (witty_ts_write_all(fd, auth_cmd, (size_t)alen) != 0) {
        close(fd);
        return 1.0;
    }
    char line[256];
    if (witty_ts_read_line(fd, line, sizeof(line)) <= 0 || strncmp(line, "OK ", 3) != 0) {
        close(fd);
        return 1.0;
    }
    if (witty_ts_write_all(fd, "BEGIN\r\n", 7) != 0) {
        close(fd);
        return 1.0;
    }

    if (witty_ts_send_call(fd, 1, "org.freedesktop.DBus", "/org/freedesktop/DBus",
        "org.freedesktop.DBus", "Hello", NULL, NULL, 0) != 0) {
        close(fd);
        return 1.0;
    }
    uint8_t mtype = 0;
    uint8_t body[512];
    uint32_t body_len = 0;
    if (witty_ts_recv_reply(fd, 1, &mtype, body, sizeof(body), &body_len) != 0 || mtype != 2) {
        close(fd);
        return 1.0;
    }

    uint8_t req_body[128] = {0};
    size_t boff = 0;
    const char *ns = "org.gnome.desktop.interface";
    const char *key = "text-scaling-factor";
    uint32_t nlen = (uint32_t)strlen(ns);
    uint32_t klen = (uint32_t)strlen(key);
    boff = witty_ts_put_u32(req_body, boff, nlen);
    memcpy(req_body + boff, ns, nlen + 1);
    boff += nlen + 1;
    boff = witty_ts_align(boff, 4);
    boff = witty_ts_put_u32(req_body, boff, klen);
    memcpy(req_body + boff, key, klen + 1);
    boff += klen + 1;
    if (witty_ts_send_call(fd, 2, "org.freedesktop.portal.Desktop",
        "/org/freedesktop/portal/desktop", "org.freedesktop.portal.Settings",
        "Read", "ss", req_body, (uint32_t)boff) != 0) {
        close(fd);
        return 1.0;
    }
    if (witty_ts_recv_reply(fd, 2, &mtype, body, sizeof(body), &body_len) != 0) {
        close(fd);
        return 1.0;
    }
    close(fd);
    if (mtype != 2) {
        return 1.0;
    }
    int ok = 0;
    double val = witty_linux_parse_text_scale_dbus_body(body, body_len, &ok);
    return ok ? val : 1.0;
}

static inline double witty_linux_text_scaling_factor_state(int force_refresh) {
    static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    static int initialized = 0;
    static double cached = 1.0;
    pthread_mutex_lock(&mu);
    if (!initialized || force_refresh) {
        cached = witty_linux_query_text_scaling_factor_raw();
        initialized = 1;
    }
    double out = cached;
    pthread_mutex_unlock(&mu);
    return out;
}

static inline double witty_linux_text_scaling_factor_cached(void) {
    return witty_linux_text_scaling_factor_state(0);
}

static inline double witty_linux_text_scaling_factor_refresh(void) {
    return witty_linux_text_scaling_factor_state(1);
}

#endif /* __linux__ */

#endif /* WITTY_FONT_LINUX_TEXT_SCALE_H */
