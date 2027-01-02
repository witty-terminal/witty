module eventloop

$if windows {
	fn iocp_async_test_wake_disarm(ud voidptr, _ &IocpLoop, _ &IocpCompletion, r ?ErrorKind) CallbackAction {
		assert r == none
		mut woken := unsafe { &bool(ud) }
		unsafe {
			*woken = true
		}
		return .disarm
	}

	@[heap]
	struct IocpAsyncCopyNotifier {
	mut:
		async IocpAsync
	}

	fn run_copy_notifier(n &IocpAsyncCopyNotifier) {
		mut notifier := unsafe { n }
		notifier.async.notify() or { panic(err) }
	}

	fn test_iocp_async_value_copy_before_wait_shares_waiter() ! {
		mut loop := IocpLoop.init(Options{})!
		defer { loop.deinit() }

		mut original := IocpAsync.init()!
		defer { original.deinit() }

		// Mirror Surface -> TermioOpts -> Termio -> StreamHandler copying
		// renderer_wakeup by value before RendererThread calls wait().
		copied := &IocpAsyncCopyNotifier{
			async: original
		}

		mut woken := false
		mut c := IocpCompletion{}
		original.wait(mut loop, &c, &woken, iocp_async_test_wake_disarm)

		t := spawn run_copy_notifier(copied)
		loop.run(.until_done)!
		t.wait()
		assert woken
	}

	fn test_iocp_async_notify_first_via_copy_wakes_and_clears_flag() ! {
		mut loop := IocpLoop.init(Options{})!
		defer { loop.deinit() }

		mut original := IocpAsync.init()!
		defer { original.deinit() }
		mut copied := original
		copied.notify()!

		mut woken := false
		mut c := IocpCompletion{}
		original.wait(mut loop, &c, &woken, iocp_async_test_wake_disarm)
		loop.run(.until_done)!
		assert woken
		assert !original.state.wakeup
	}
}
