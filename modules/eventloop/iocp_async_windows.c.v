module eventloop

import sync

// src/watcher/async.zig AsyncIOCP, libxev 34fa508.
pub type IocpWatcherCallback = fn (ud voidptr, l &IocpLoop, c &IocpCompletion, r ?ErrorKind) CallbackAction

struct IocpAsyncWaiter {
	loop &IocpLoop       = unsafe { nil }
	c    &IocpCompletion = unsafe { nil }
}

// Wrap mutable wait/notify state on the heap so value copies of IocpAsync
// (matching eventfd/mach-port handles on POSIX backends) share the same waiter.
@[heap]
struct IocpAsyncState {
mut:
	guard  sync.Mutex
	wakeup bool
	waiter ?IocpAsyncWaiter
}

pub struct IocpAsync {
mut:
	state &IocpAsyncState = unsafe { nil }
}

pub fn IocpAsync.init() !IocpAsync {
	return IocpAsync{
		state: &IocpAsyncState{}
	}
}

pub fn (self &IocpAsync) deinit() { _ = self }

pub fn (mut self IocpAsync) wait(mut loop IocpLoop, c_ &IocpCompletion, userdata voidptr, cb IocpWatcherCallback) {
	if isnil(self.state) {
		self.state = &IocpAsyncState{}
	}
	mut c := unsafe { c_ }
	unsafe {
		*c = IocpCompletion{
			op:       IocpAsyncWaitOp{}
			userdata: userdata
			callback: fn [cb] (ud voidptr, l &IocpLoop, c &IocpCompletion, r IocpResult) CallbackAction {
				return cb(ud, l, c, r.err)
			}
		}
	}
	loop.add(c)
	mut state := self.state
	state.guard.lock()
	defer { state.guard.unlock() }
	state.waiter = IocpAsyncWaiter{ loop: unsafe { &loop }, c: c }
	if state.wakeup {
		state.wakeup = false
		loop.async_notify(c)
	}
}

pub fn (mut self IocpAsync) notify() ! {
	if isnil(self.state) {
		return error('IocpAsync not initialized')
	}
	mut state := self.state
	state.guard.lock()
	defer { state.guard.unlock() }
	if waiter := state.waiter {
		mut loop := unsafe { waiter.loop }
		loop.async_notify(waiter.c)
	} else {
		state.wakeup = true
	}
}
