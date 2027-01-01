#ifndef WITTY_ATSPI2_DLOPEN_H
#define WITTY_ATSPI2_DLOPEN_H

#ifdef __linux__
#include <dlfcn.h>
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

typedef struct WittyGError {
	uint32_t domain;
	int code;
	char *message;
} WittyGError;

typedef struct WittyGioApi {
	void *lib;
	bool dlopen_failed;
	bool ready;
	void *(*g_bus_get_sync)(int bus_type, void *cancellable, WittyGError **error);
	void *(*g_dbus_connection_new_for_address_sync)(const char *address, int flags, void *observer, void *cancellable, WittyGError **error);
	void *(*g_dbus_connection_call_sync)(void *connection, const char *bus_name, const char *object_path, const char *interface_name, const char *method_name, void *parameters, void *reply_type, int flags, int timeout_msec, void *cancellable, WittyGError **error);
	int (*g_dbus_connection_emit_signal)(void *connection, const char *destination_bus_name, const char *object_path, const char *interface_name, const char *signal_name, void *parameters, WittyGError **error);
	int (*g_dbus_connection_unregister_object)(void *connection, uint32_t registration_id);
	void *(*g_variant_new_string)(const char *value);
	void *(*g_variant_new_int32)(int32_t value);
	void *(*g_variant_new_tuple)(void *const *children, size_t n_children);
	void *(*g_variant_get_child_value)(void *value, size_t index);
	const char *(*g_variant_get_string)(void *value, size_t *length);
	int (*g_variant_get_boolean)(void *value);
	void *(*g_variant_get_variant)(void *value);
	void (*g_variant_unref)(void *value);
	void (*g_object_unref)(void *obj);
	void (*g_error_free)(void *err);
} WittyGioApi;

static WittyGioApi g_witty_gio = {0};

static inline int witty_hex_val(char c) {
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
	if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
	return -1;
}

static inline size_t witty_dbus_unescape(const char *src, size_t src_len, char *dst, size_t dst_cap) {
	size_t out = 0;
	for (size_t i = 0; i < src_len && out < dst_cap; i++) {
		if (src[i] == '%' && i + 2 < src_len) {
			int hi = witty_hex_val(src[i + 1]);
			int lo = witty_hex_val(src[i + 2]);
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

static inline int witty_dbus_parse_unix_addr(struct sockaddr_un *out, socklen_t *out_len) {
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
		return 0; /* non-unix transport: caller may fall back to libgio */
	}
	const char *p = addr + 5;
	const char *end = strchr(p, ';');
	if (!end) end = p + strlen(p);
	while (p < end) {
		const char *comma = memchr(p, ',', (size_t)(end - p));
		if (!comma) comma = end;
		if ((size_t)(comma - p) > 5 && strncmp(p, "path=", 5) == 0) {
			size_t n = witty_dbus_unescape(p + 5, (size_t)(comma - (p + 5)), out->sun_path, sizeof(out->sun_path) - 1);
			if (n == 0) return -1;
			out->sun_path[n] = '\0';
			*out_len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + n + 1);
			return 1;
		}
		if ((size_t)(comma - p) > 9 && strncmp(p, "abstract=", 9) == 0) {
			out->sun_path[0] = '\0';
			size_t n = witty_dbus_unescape(p + 9, (size_t)(comma - (p + 9)), out->sun_path + 1, sizeof(out->sun_path) - 2);
			if (n == 0) return -1;
			*out_len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1 + n);
			return 1;
		}
		p = (comma < end) ? comma + 1 : end;
	}
	return 0;
}

static inline int witty_fd_write_all(int fd, const void *buf, size_t len) {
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

static inline int witty_fd_read_all(int fd, void *buf, size_t len) {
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

static inline size_t witty_dbus_put_u32(uint8_t *buf, size_t off, uint32_t v) {
	memcpy(buf + off, &v, 4);
	return off + 4;
}

static inline size_t witty_dbus_align(size_t off, size_t align) {
	return (off + (align - 1)) & ~(align - 1);
}

static inline size_t witty_dbus_put_hdr_str(uint8_t *buf, size_t off, uint8_t code, char sig, const char *val) {
	off = witty_dbus_align(off, 8);
	buf[off++] = code;
	buf[off++] = 1;
	buf[off++] = (uint8_t)sig;
	buf[off++] = 0;
	uint32_t len = (uint32_t)strlen(val);
	off = witty_dbus_put_u32(buf, off, len);
	memcpy(buf + off, val, len + 1);
	return off + len + 1;
}

static inline size_t witty_dbus_put_hdr_sig(uint8_t *buf, size_t off, const char *sig) {
	off = witty_dbus_align(off, 8);
	buf[off++] = 8; /* SIGNATURE */
	buf[off++] = 1;
	buf[off++] = 'g';
	buf[off++] = 0;
	uint8_t len = (uint8_t)strlen(sig);
	buf[off++] = len;
	memcpy(buf + off, sig, len + 1);
	return off + len + 1;
}

static inline int witty_dbus_send_call(int fd, uint32_t serial, const char *dest, const char *path, const char *iface, const char *member, const char *body_sig, const uint8_t *body, uint32_t body_len) {
	uint8_t msg[512] = {0};
	size_t off = 16;
	off = witty_dbus_put_hdr_str(msg, off, 1, 'o', path);
	off = witty_dbus_put_hdr_str(msg, off, 2, 's', iface);
	off = witty_dbus_put_hdr_str(msg, off, 3, 's', member);
	off = witty_dbus_put_hdr_str(msg, off, 6, 's', dest);
	if (body_sig && body_sig[0] != '\0') {
		off = witty_dbus_put_hdr_sig(msg, off, body_sig);
	}
	uint32_t fields_len = (uint32_t)(off - 16);
	size_t hdr_total = witty_dbus_align(off, 8);
	while (off < hdr_total) msg[off++] = 0;
	if (hdr_total + body_len > sizeof(msg)) return -1;
	msg[0] = 'l';
	msg[1] = 1; /* METHOD_CALL */
	msg[2] = 0;
	msg[3] = 1;
	witty_dbus_put_u32(msg, 4, body_len);
	witty_dbus_put_u32(msg, 8, serial);
	witty_dbus_put_u32(msg, 12, fields_len);
	if (body_len > 0) {
		memcpy(msg + hdr_total, body, body_len);
	}
	return witty_fd_write_all(fd, msg, hdr_total + body_len);
}

static inline int witty_dbus_recv_reply(int fd, uint32_t target_serial, uint8_t *out_type, uint8_t *out_body, size_t body_cap, uint32_t *out_body_len) {
	uint8_t hdr[16];
	uint8_t fields[4096];
	for (int tries = 0; tries < 16; tries++) {
		if (witty_fd_read_all(fd, hdr, 16) != 0) return -1;
		if (hdr[0] != 'l') return -1;
		uint8_t mtype = hdr[1];
		uint32_t body_len = 0, fields_len = 0;
		memcpy(&body_len, hdr + 4, 4);
		memcpy(&fields_len, hdr + 12, 4);
		size_t fields_padded = witty_dbus_align(fields_len, 8);
		if (fields_padded > sizeof(fields)) return -1;
		if (fields_padded > 0 && witty_fd_read_all(fd, fields, fields_padded) != 0) return -1;

		uint32_t reply_serial = 0;
		bool has_reply_serial = false;
		size_t pos = 0;
		while (pos + 4 <= fields_len) {
			pos = witty_dbus_align(pos, 8);
			if (pos + 4 > fields_len) break;
			uint8_t code = fields[pos++];
			uint8_t sig_len = fields[pos++];
			if (pos + sig_len + 1 > fields_len) break;
			char sig = (sig_len == 1) ? (char)fields[pos] : '\0';
			pos += sig_len + 1;
			if (sig == 'u') {
				pos = witty_dbus_align(pos, 4);
				if (pos + 4 > fields_len) break;
				uint32_t v = 0;
				memcpy(&v, fields + pos, 4);
				pos += 4;
				if (code == 5) {
					reply_serial = v;
					has_reply_serial = true;
				}
			} else if (sig == 's' || sig == 'o') {
				pos = witty_dbus_align(pos, 4);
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
			if (body_len > 0 && witty_fd_read_all(fd, out_body, body_len) != 0) return -1;
			*out_type = mtype;
			*out_body_len = body_len;
			return 0;
		}
		/* Drain unmatched message body (e.g. NameAcquired signal). */
		uint8_t discard[256];
		uint32_t left = body_len;
		while (left > 0) {
			size_t chunk = left < sizeof(discard) ? left : sizeof(discard);
			if (witty_fd_read_all(fd, discard, chunk) != 0) return -1;
			left -= (uint32_t)chunk;
		}
	}
	return -1;
}

static inline int witty_dbus_read_line(int fd, char *buf, size_t cap) {
	size_t n = 0;
	while (n + 1 < cap) {
		char c = 0;
		if (witty_fd_read_all(fd, &c, 1) != 0) return -1;
		buf[n++] = c;
		if (c == '\n') break;
	}
	buf[n] = '\0';
	return (int)n;
}

/*
 * Probes org.a11y.Status.IsEnabled over a raw AF_UNIX D-Bus connection so we
 * do not dlopen libgio-2.0.so.0 (and GLib/GObject/systemd, ~3.7 MiB RSS) when
 * no screen reader is active. Sets *out_known=1 when the probe produced a
 * definitive answer; leaves it 0 only if libgio fallback is warranted.
 */
static inline bool witty_atspi_probe_enabled_raw(int *out_known) {
	*out_known = 0;
	struct sockaddr_un addr;
	socklen_t addr_len = 0;
	int parsed = witty_dbus_parse_unix_addr(&addr, &addr_len);
	if (parsed < 0) {
		*out_known = 1;
		return false;
	}
	if (parsed == 0) {
		return false;
	}
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (fd < 0) {
		return false;
	}
	struct timeval tv = { .tv_sec = 0, .tv_usec = 200000 };
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
	if (connect(fd, (struct sockaddr *)&addr, addr_len) != 0) {
		close(fd);
		*out_known = 1;
		return false;
	}

	/* EXTERNAL auth using ASCII-hex encoded UID per D-Bus SASL spec. */
	char uid_str[32];
	char auth_cmd[128];
	int ulen = snprintf(uid_str, sizeof(uid_str), "%u", (unsigned)getuid());
	if (ulen <= 0) {
		close(fd);
		return false;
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
	if (witty_fd_write_all(fd, auth_cmd, (size_t)alen) != 0) {
		close(fd);
		return false;
	}
	char line[256];
	if (witty_dbus_read_line(fd, line, sizeof(line)) <= 0 || strncmp(line, "OK ", 3) != 0) {
		close(fd);
		return false;
	}
	if (witty_fd_write_all(fd, "BEGIN\r\n", 7) != 0) {
		close(fd);
		return false;
	}

	/* 1. org.freedesktop.DBus.Hello */
	if (witty_dbus_send_call(fd, 1, "org.freedesktop.DBus", "/org/freedesktop/DBus",
		"org.freedesktop.DBus", "Hello", NULL, NULL, 0) != 0) {
		close(fd);
		return false;
	}
	uint8_t mtype = 0;
	uint8_t body[512];
	uint32_t body_len = 0;
	if (witty_dbus_recv_reply(fd, 1, &mtype, body, sizeof(body), &body_len) != 0 || mtype != 2) {
		close(fd);
		return false;
	}

	/* 2. org.freedesktop.DBus.Properties.Get("org.a11y.Status", "IsEnabled") */
	uint8_t req_body[64] = {0};
	size_t boff = 0;
	const char *iface = "org.a11y.Status";
	const char *prop = "IsEnabled";
	uint32_t ilen = (uint32_t)strlen(iface);
	uint32_t plen = (uint32_t)strlen(prop);
	boff = witty_dbus_put_u32(req_body, boff, ilen);
	memcpy(req_body + boff, iface, ilen + 1);
	boff += ilen + 1;
	boff = witty_dbus_align(boff, 4);
	boff = witty_dbus_put_u32(req_body, boff, plen);
	memcpy(req_body + boff, prop, plen + 1);
	boff += plen + 1;
	if (witty_dbus_send_call(fd, 2, "org.a11y.Bus", "/org/a11y/bus",
		"org.freedesktop.DBus.Properties", "Get", "ss", req_body, (uint32_t)boff) != 0) {
		close(fd);
		return false;
	}
	if (witty_dbus_recv_reply(fd, 2, &mtype, body, sizeof(body), &body_len) != 0) {
		close(fd);
		return false;
	}
	close(fd);

	if (mtype == 3) {
		/* Error reply (e.g. org.a11y.Bus absent): screen reader is not enabled. */
		*out_known = 1;
		return false;
	}
	if (mtype == 2 && body_len >= 8 && body[0] == 1 && body[1] == 'b' && body[2] == 0) {
		uint32_t val = 0;
		memcpy(&val, body + 4, 4);
		*out_known = 1;
		return val != 0;
	}
	return false;
}

static inline bool witty_gio_load(void) {
	if (g_witty_gio.ready) {
		return true;
	}
	if (g_witty_gio.dlopen_failed) {
		return false;
	}
	const char *no_at = getenv("NO_AT_BRIDGE");
	if (no_at && no_at[0] == '1') {
		g_witty_gio.dlopen_failed = true;
		return false;
	}
	g_witty_gio.lib = dlopen("libgio-2.0.so.0", RTLD_LAZY | RTLD_LOCAL);
	if (!g_witty_gio.lib) {
		g_witty_gio.lib = dlopen("libgio-2.0.so", RTLD_LAZY | RTLD_LOCAL);
	}
	if (!g_witty_gio.lib) {
		g_witty_gio.dlopen_failed = true;
		return false;
	}
	g_witty_gio.g_bus_get_sync = dlsym(g_witty_gio.lib, "g_bus_get_sync");
	g_witty_gio.g_dbus_connection_new_for_address_sync = dlsym(g_witty_gio.lib, "g_dbus_connection_new_for_address_sync");
	g_witty_gio.g_dbus_connection_call_sync = dlsym(g_witty_gio.lib, "g_dbus_connection_call_sync");
	g_witty_gio.g_dbus_connection_emit_signal = dlsym(g_witty_gio.lib, "g_dbus_connection_emit_signal");
	g_witty_gio.g_dbus_connection_unregister_object = dlsym(g_witty_gio.lib, "g_dbus_connection_unregister_object");
	g_witty_gio.g_variant_new_string = dlsym(g_witty_gio.lib, "g_variant_new_string");
	g_witty_gio.g_variant_new_int32 = dlsym(g_witty_gio.lib, "g_variant_new_int32");
	g_witty_gio.g_variant_new_tuple = dlsym(g_witty_gio.lib, "g_variant_new_tuple");
	g_witty_gio.g_variant_get_child_value = dlsym(g_witty_gio.lib, "g_variant_get_child_value");
	g_witty_gio.g_variant_get_string = dlsym(g_witty_gio.lib, "g_variant_get_string");
	g_witty_gio.g_variant_get_boolean = dlsym(g_witty_gio.lib, "g_variant_get_boolean");
	g_witty_gio.g_variant_get_variant = dlsym(g_witty_gio.lib, "g_variant_get_variant");
	g_witty_gio.g_variant_unref = dlsym(g_witty_gio.lib, "g_variant_unref");
	g_witty_gio.g_object_unref = dlsym(g_witty_gio.lib, "g_object_unref");
	g_witty_gio.g_error_free = dlsym(g_witty_gio.lib, "g_error_free");

	g_witty_gio.ready =
		g_witty_gio.g_bus_get_sync &&
		g_witty_gio.g_dbus_connection_new_for_address_sync &&
		g_witty_gio.g_dbus_connection_call_sync &&
		g_witty_gio.g_dbus_connection_emit_signal &&
		g_witty_gio.g_dbus_connection_unregister_object &&
		g_witty_gio.g_variant_new_string &&
		g_witty_gio.g_variant_new_int32 &&
		g_witty_gio.g_variant_new_tuple &&
		g_witty_gio.g_variant_get_child_value &&
		g_witty_gio.g_variant_get_string &&
		g_witty_gio.g_variant_get_boolean &&
		g_witty_gio.g_variant_get_variant &&
		g_witty_gio.g_variant_unref &&
		g_witty_gio.g_object_unref &&
		g_witty_gio.g_error_free;
	if (!g_witty_gio.ready) {
		g_witty_gio.dlopen_failed = true;
	}
	return g_witty_gio.ready;
}

static inline void *witty_atspi_bus_get_session(void) {
	const char *no_at = getenv("NO_AT_BRIDGE");
	if (no_at && no_at[0] == '1') {
		return NULL;
	}
	if (!g_witty_gio.ready) {
		int known = 0;
		bool enabled = witty_atspi_probe_enabled_raw(&known);
		if (known && !enabled) {
			return NULL;
		}
	}
	if (!witty_gio_load()) return NULL;
	WittyGError *err = NULL;
	void *bus = g_witty_gio.g_bus_get_sync(2 /* G_BUS_TYPE_SESSION */, NULL, &err);
	if (err) {
		g_witty_gio.g_error_free(err);
		return NULL;
	}
	return bus;
}

static inline bool witty_atspi_query_enabled(void *session_bus) {
	if (!session_bus || !witty_gio_load()) return false;
	WittyGError *err = NULL;
	void *params[2];
	params[0] = g_witty_gio.g_variant_new_string("org.a11y.Status");
	params[1] = g_witty_gio.g_variant_new_string("IsEnabled");
	void *tuple = g_witty_gio.g_variant_new_tuple(params, 2);
	void *reply = g_witty_gio.g_dbus_connection_call_sync(
		session_bus, "org.a11y.Bus", "/org/a11y/bus",
		"org.freedesktop.DBus.Properties", "Get", tuple,
		NULL, 0, 200, NULL, &err);
	if (err) {
		g_witty_gio.g_error_free(err);
		return false;
	}
	if (!reply) return false;
	void *outer = g_witty_gio.g_variant_get_child_value(reply, 0);
	void *inner = g_witty_gio.g_variant_get_variant(outer);
	bool enabled = g_witty_gio.g_variant_get_boolean(inner) != 0;
	g_witty_gio.g_variant_unref(inner);
	g_witty_gio.g_variant_unref(outer);
	g_witty_gio.g_variant_unref(reply);
	return enabled;
}

static inline void *witty_atspi_connect_a11y_bus(void *session_bus) {
	if (!session_bus || !witty_gio_load()) return NULL;
	WittyGError *err = NULL;
	void *reply = g_witty_gio.g_dbus_connection_call_sync(
		session_bus, "org.a11y.Bus", "/org/a11y/bus",
		"org.a11y.Bus", "GetAddress", NULL,
		NULL, 0, 200, NULL, &err);
	if (err) {
		g_witty_gio.g_error_free(err);
		return NULL;
	}
	if (!reply) return NULL;
	void *addr_v = g_witty_gio.g_variant_get_child_value(reply, 0);
	size_t addr_len = 0;
	const char *addr_c = g_witty_gio.g_variant_get_string(addr_v, &addr_len);
	void *bus = NULL;
	if (addr_c && addr_len > 0) {
		bus = g_witty_gio.g_dbus_connection_new_for_address_sync(
			addr_c, 1 | 2 /* AUTH_CLIENT | MESSAGE_BUS_CONN */,
			NULL, NULL, &err);
		if (err) {
			g_witty_gio.g_error_free(err);
			bus = NULL;
		}
	}
	g_witty_gio.g_variant_unref(addr_v);
	g_witty_gio.g_variant_unref(reply);
	return bus;
}

static inline void witty_atspi_emit_text_changed(void *a11y_bus, const char *obj_path, const char *detail, int32_t offset, int32_t length, const char *text) {
	if (!a11y_bus || !witty_gio_load()) return;
	WittyGError *err = NULL;
	void *params[4];
	params[0] = g_witty_gio.g_variant_new_string(detail ? detail : "");
	params[1] = g_witty_gio.g_variant_new_int32(offset);
	params[2] = g_witty_gio.g_variant_new_int32(length);
	params[3] = g_witty_gio.g_variant_new_string(text ? text : "");
	void *tuple = g_witty_gio.g_variant_new_tuple(params, 4);
	g_witty_gio.g_dbus_connection_emit_signal(
		a11y_bus, NULL, obj_path,
		"org.a11y.atspi.Event.Object", "TextChanged", tuple, &err);
	if (err) g_witty_gio.g_error_free(err);
}

static inline void witty_atspi_emit_caret_moved(void *a11y_bus, const char *obj_path, int32_t offset) {
	if (!a11y_bus || !witty_gio_load()) return;
	WittyGError *err = NULL;
	void *params[4];
	params[0] = g_witty_gio.g_variant_new_string("");
	params[1] = g_witty_gio.g_variant_new_int32(offset);
	params[2] = g_witty_gio.g_variant_new_int32(0);
	params[3] = g_witty_gio.g_variant_new_string("");
	void *tuple = g_witty_gio.g_variant_new_tuple(params, 4);
	g_witty_gio.g_dbus_connection_emit_signal(
		a11y_bus, NULL, obj_path,
		"org.a11y.atspi.Event.Object", "TextCaretMoved", tuple, &err);
	if (err) g_witty_gio.g_error_free(err);
}

static inline void witty_atspi_unregister_and_unref(void *a11y_bus, uint32_t reg_id) {
	if (!a11y_bus || !g_witty_gio.ready) return;
	if (reg_id != 0) {
		g_witty_gio.g_dbus_connection_unregister_object(a11y_bus, reg_id);
	}
	g_witty_gio.g_object_unref(a11y_bus);
}

static inline void witty_atspi_unref(void *obj) {
	if (!obj || !g_witty_gio.ready) return;
	g_witty_gio.g_object_unref(obj);
}

#endif /* __linux__ */
#endif /* WITTY_ATSPI2_DLOPEN_H */
