module internal_os

import os

// POSIX pipe descriptors: close-on-exec flags and raw reads and writes.

fn test_pipe_returns_distinct_fds() {
	fds := pipe() or { panic(err) }
	defer {
		os.fd_close(fds[0])
		os.fd_close(fds[1])
	}
	assert fds[0] >= 0
	assert fds[1] >= 0
	assert fds[0] != fds[1]
	assert C.fcntl(fds[0], C.F_GETFD, 0) & C.FD_CLOEXEC != 0
	assert C.fcntl(fds[1], C.F_GETFD, 0) & C.FD_CLOEXEC != 0
	byte := u8(42)
	mut received := u8(0)
	assert C.write(fds[1], &byte, 1) == 1
	assert C.read(fds[0], &received, 1) == 1
	assert received == byte
}

fn test_pipe_write_nosigpipe_returns_epipe_without_crashing() {
	fds := pipe() or { panic(err) }
	os.fd_close(fds[0])
	defer {
		os.fd_close(fds[1])
	}

	byte := u8(`x`)
	n := pipe_write_nosigpipe(fds[1], &byte, 1)
	assert n < 0
	assert C.errno == C.EPIPE
}
