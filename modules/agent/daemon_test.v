module agent

import os

fn test_session_pool_daemon_multi_session_lifecycle() ! {
	$if !windows {
		sock_dir := os.join_path(os.temp_dir(), 'witty-pool-test-${os.getpid()}')
		os.rmdir_all(sock_dir) or {}
		os.mkdir_all(sock_dir)!
		os.chmod(sock_dir, 0o700)!
		defer {
			os.rmdir_all(sock_dir) or {}
		}
		sock_path := os.join_path(sock_dir, 'daemon.sock')
		mut d := start_session_pool_daemon_at(sock_path, 16)!
		defer {
			d.stop()
		}

		// Ping
		ping := send_unix_session_rpc(sock_path, SessionRpcRequest{ op: 'daemon_ping' })!
		assert ping.ok

		// Create 10 concurrent sessions inside ONE process.
		for i in 0 .. 10 {
			sid := 'pool-s${i}'
			resp := send_unix_session_rpc(sock_path, SessionRpcRequest{
				op:         'daemon_create'
				session_id: sid
				cols:       80
				rows:       24
				command:    ['/bin/sh', '-c', 'echo ready-${i}; sleep 30']
			})!
			info := resp.inspect or { panic('missing inspect for ${sid}') }
			assert info.session_id == sid
			assert info.pid == os.getpid()
		}
		assert d.session_count() == 10

		// Duplicate session ID is rejected cleanly.
		if _ := send_unix_session_rpc(sock_path, SessionRpcRequest{
			op:         'daemon_create'
			session_id: 'pool-s0'
			command:    ['/bin/sh', '-c', 'sleep 1']
		}) {
			assert false, 'expected duplicate session ID rejection'
		}

		// List reports all 10 pooled sessions.
		list_resp := send_unix_session_rpc(sock_path, SessionRpcRequest{ op: 'daemon_list' })!
		entries := list_resp.sessions or { panic('missing sessions list') }
		assert entries.len == 10

		// Close session #3 and verify shared daemon socket and sibling sessions remain intact.
		_ = send_unix_session_rpc(sock_path, SessionRpcRequest{
			op:         'close'
			session_id: 'pool-s3'
		})!
		assert os.exists(sock_path)
		assert d.session_count() == 9
		insp := send_unix_session_rpc(sock_path, SessionRpcRequest{
			op:         'inspect'
			session_id: 'pool-s0'
		})!
		info0 := insp.inspect or { panic('missing inspect for pool-s0') }
		assert info0.session_id == 'pool-s0'

		// Resize sibling session cleanly.
		rsz := send_unix_session_rpc(sock_path, SessionRpcRequest{
			op:         'resize'
			session_id: 'pool-s0'
			cols:       100
			rows:       30
		})!
		info_rsz := rsz.inspect or { panic('missing resize inspect') }
		assert info_rsz.dimensions.cols == 100
		assert info_rsz.dimensions.rows == 30

		// Stop daemon cleanly.
		d.stop()
		assert d.session_count() == 0
	}
}
