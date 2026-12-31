#ifndef WITTY_COLOR_SCHEME_LINUX_H
#define WITTY_COLOR_SCHEME_LINUX_H

#ifdef __linux__
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>
#include "a11y/atspi2_dlopen.h"

/*
 * Queries org.freedesktop.portal.Settings.Read("org.freedesktop.appearance",
 * "color-scheme") directly over the session D-Bus AF_UNIX socket so Linux
 * builds add zero GLib/GIO DT_NEEDED dependencies and avoid dlopen RSS cost.
 * Returns 1 when *out_value is populated, 0 otherwise.
 */
static inline int witty_portal_read_color_scheme_raw(uint32_t *out_value) {
	if (!out_value) {
		return 0;
	}
	struct sockaddr_un addr;
	socklen_t addr_len = 0;
	if (witty_dbus_parse_unix_addr(&addr, &addr_len) <= 0) {
		return 0;
	}
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (fd < 0) {
		return 0;
	}
	struct timeval tv = { .tv_sec = 0, .tv_usec = 200000 };
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
	if (connect(fd, (struct sockaddr *)&addr, addr_len) != 0) {
		close(fd);
		return 0;
	}

	/* EXTERNAL auth using ASCII-hex encoded UID per D-Bus SASL spec. */
	char uid_str[32];
	char auth_cmd[128];
	int ulen = snprintf(uid_str, sizeof(uid_str), "%u", (unsigned)getuid());
	if (ulen <= 0) {
		close(fd);
		return 0;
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
		return 0;
	}
	char line[256];
	if (witty_dbus_read_line(fd, line, sizeof(line)) <= 0 || strncmp(line, "OK ", 3) != 0) {
		close(fd);
		return 0;
	}
	if (witty_fd_write_all(fd, "BEGIN\r\n", 7) != 0) {
		close(fd);
		return 0;
	}

	/* 1. org.freedesktop.DBus.Hello */
	if (witty_dbus_send_call(fd, 1, "org.freedesktop.DBus", "/org/freedesktop/DBus",
		"org.freedesktop.DBus", "Hello", NULL, NULL, 0) != 0) {
		close(fd);
		return 0;
	}
	uint8_t mtype = 0;
	uint8_t body[512];
	uint32_t body_len = 0;
	if (witty_dbus_recv_reply(fd, 1, &mtype, body, sizeof(body), &body_len) != 0 || mtype != 2) {
		close(fd);
		return 0;
	}

	/* 2. org.freedesktop.portal.Settings.Read("org.freedesktop.appearance", "color-scheme") */
	uint8_t req_body[96] = {0};
	size_t boff = 0;
	const char *ns = "org.freedesktop.appearance";
	const char *key = "color-scheme";
	uint32_t nlen = (uint32_t)strlen(ns);
	uint32_t klen = (uint32_t)strlen(key);
	boff = witty_dbus_put_u32(req_body, boff, nlen);
	memcpy(req_body + boff, ns, nlen + 1);
	boff += nlen + 1;
	boff = witty_dbus_align(boff, 4);
	boff = witty_dbus_put_u32(req_body, boff, klen);
	memcpy(req_body + boff, key, klen + 1);
	boff += klen + 1;
	if (witty_dbus_send_call(fd, 2, "org.freedesktop.portal.Desktop",
		"/org/freedesktop/portal/desktop", "org.freedesktop.portal.Settings", "Read",
		"ss", req_body, (uint32_t)boff) != 0) {
		close(fd);
		return 0;
	}
	if (witty_dbus_recv_reply(fd, 2, &mtype, body, sizeof(body), &body_len) != 0) {
		close(fd);
		return 0;
	}
	close(fd);

	if (mtype != 2) {
		return 0;
	}
	/* Standard portal Read returns v(v(u)); also accept v(u). */
	if (body_len >= 12 && body[0] == 1 && body[1] == 'v' && body[2] == 0
		&& body[3] == 1 && body[4] == 'u' && body[5] == 0) {
		uint32_t val = 0;
		memcpy(&val, body + 8, 4);
		*out_value = val;
		return 1;
	}
	if (body_len >= 8 && body[0] == 1 && body[1] == 'u' && body[2] == 0) {
		uint32_t val = 0;
		memcpy(&val, body + 4, 4);
		*out_value = val;
		return 1;
	}
	return 0;
}

#endif
#endif

#endif
