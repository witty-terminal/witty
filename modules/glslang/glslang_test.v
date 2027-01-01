module glslang

fn test_glslang_initialize_is_idempotent_and_thread_safe() ! {
	finalize()
	assert !is_initialized()

	initialize()!
	assert is_initialized()
	initialize()!
	assert is_initialized()

	finalize()
	assert !is_initialized()

	mut threads := []thread{}
	for _ in 0 .. 4 {
		threads << spawn fn () {
			initialize() or { panic(err) }
		}()
	}
	threads.wait()
	assert is_initialized()
	finalize()
	assert !is_initialized()
}
