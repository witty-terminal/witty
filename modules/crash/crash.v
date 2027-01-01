module crash

import os
import internal_os
import security

#include "@VMODROOT/modules/crash/mtime.h"

fn C.witty_crash_file_info(path &char, regular &i32, value &i64) int

fn C.witty_crash_thread_state_set(kind int, surface voidptr)

fn C.witty_crash_thread_state_clear()

fn C.witty_crash_thread_state_get(kind &int, surface &voidptr) int

// ThreadState carries the same per-thread context Ghostty attaches to crash
// reports. The surface stays opaque here to avoid a crash -> core -> crash
// import cycle.
pub struct ThreadState {
pub:
	kind    ThreadType
	surface voidptr
}

pub enum ThreadType as u8 {
	main     = 0
	renderer = 1
	io       = 2
}

pub fn set_thread_state(state ThreadState) {
	C.witty_crash_thread_state_set(int(state.kind), state.surface)
}

pub fn clear_thread_state() {
	C.witty_crash_thread_state_clear()
}

pub fn thread_state() ?ThreadState {
	mut kind := 0
	mut surface := voidptr(unsafe { nil })
	if C.witty_crash_thread_state_get(&kind, &surface) == 0 {
		return none
	}
	return ThreadState{
		kind:    unsafe { ThreadType(kind) }
		surface: surface
	}
}

// Process-wide native crash capture, selected by the source Sentry build flag.
pub fn initialize() ! { initialize_with_info(BuildInfo{})! }

pub fn shutdown() { sentry_shutdown() }

pub fn telemetry_policy() security.TelemetryPolicy {
	return security.default_telemetry_policy()
}

pub fn upload_enabled() bool {
	return false
}

pub fn is_upload_allowed(explicit_user_opt_in bool) bool {
	return security.is_telemetry_allowed(telemetry_policy(), explicit_user_opt_in)
}

// scrub_crash_envelope_bytes redacts environment secrets, credentials, private
// home paths, and shell command history entries from crash event payloads
// before any local crash dump is written to disk.
pub fn scrub_crash_envelope_bytes(data []u8) ![]u8 {
	mut parsed := Envelope.parse(data)!
	defer {
		parsed.deinit()
	}
	home_dir := os.home_dir()
	if dsn := parsed.headers.get_raw('dsn') {
		_ = dsn
		parsed.headers.set_string('dsn', '[REDACTED]')
	}
	for idx in 0 .. parsed.items.len {
		mut item := parsed.items[idx]
		if mut item is EncodedItem {
			if item.typ == .event {
				scrubbed := security.scrub_crash_payload(item.payload.bytestr(), home_dir)
				item.payload = scrubbed.bytes()
				if item.headers.get_raw('length') != none {
					item.headers.set_raw('length', '${item.payload.len}')!
				}
				parsed.items[idx] = Item(item)
			}
		}
	}
	return parsed.serialize()
}

pub fn write_secure_crash_report(dir_path string, filename string, data []u8) !string {
	os.mkdir_all(dir_path)!
	$if !windows {
		os.chmod(dir_path, 0o700)!
	}
	path := os.join_path(dir_path, filename)
	os.write_file_array(path, data)!
	$if !windows {
		os.chmod(path, 0o600)!
	}
	return path
}

fn sentry_envelope_should_discard(envelope &Envelope) bool {
	for item in envelope.items {
		if item.item_type() == .event {
			return false
		}
	}
	return true
}

pub struct Dir {
pub:
	path string
}

pub struct Report {
pub:
	name  string
	mtime i64
}

// ReportIterator lazily returns regular crash-report files. V's directory API
// returns the directory entries as an owned array, so deinit releases that
// array instead of closing an open directory handle.
pub struct ReportIterator {
	path string
pub mut:
	entries []string
	index   int
}

// ReportIteratorNext preserves Ghostty's error-union-of-optional result.
pub struct ReportIteratorNext {
pub:
	value ?Report
}

// default_dir returns Ghostty's XDG state directory for crash reports.
pub fn default_dir() !Dir {
	return Dir{
		path: internal_os.state(internal_os.Options{
			subdir: 'witty/crash'
		})!
	}
}

// iterator returns an iterator over the crash reports in this directory. A
// missing or unreadable directory behaves like an empty report directory.
pub fn (dir &Dir) iterator() !ReportIterator {
	return ReportIterator{
		path:    dir.path
		entries: os.ls(dir.path) or { []string{} }
	}
}

pub fn (mut self ReportIterator) deinit() {
	self.entries.clear()
	self.index = 0
}

// next returns the next regular crash-report file, skipping directories and
// other non-file entries just like std.fs.Dir.Iterator in Ghostty.
pub fn (mut self ReportIterator) next() !ReportIteratorNext {
	for self.index < self.entries.len {
		name := self.entries[self.index]
		self.index++
		path := os.join_path(self.path, name)

		mut regular := i32(0)
		mut mtime := i64(0)
		result := C.witty_crash_file_info(&char(path.str), &regular, &mtime)
		if result != 0 {
			return error_with_code('unable to stat crash report', result)
		}
		if regular == 0 {
			continue
		}
		return ReportIteratorNext{
			value: Report{
				name:  name
				mtime: mtime
			}
		}
	}
	return ReportIteratorNext{}
}

// reports collects the report iterator for callers that need an owned array.
pub fn (dir &Dir) reports() ![]Report {
	mut iter := dir.iterator()!
	defer {
		iter.deinit()
	}
	mut result := []Report{}
	for {
		next := iter.next()!
		report := next.value or { break }
		result << report
	}
	return result
}
