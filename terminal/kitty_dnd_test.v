module terminal

import encoding.base64
import osc

fn must_parse_dnd(raw string, term osc.Terminator) osc.KittyDnd {
	return osc.parse_kitty_dnd_str(raw, term) or { panic('failed to parse dnd: ${raw}') }
}

fn test_kitty_dnd_query_and_multiplexer_echo() {
	mut st := KittyDndState{}

	q_st := st.handle_osc(must_parse_dnd('t=q:i=42', .st))
	assert q_st.replies == ['\x1b]72;t=q:i=42\x1b\\']

	q_bel := st.handle_osc(must_parse_dnd('t=Q:i=7', .bel))
	assert q_bel.replies == ['\x1b]72;t=q:i=7\x07']

	q_no_id := st.handle_osc(must_parse_dnd('t=q', .st))
	assert q_no_id.replies == ['\x1b]72;t=q\x1b\\']
}

fn test_kitty_dnd_drop_target_lifecycle_and_chunked_reply() {
	mut st := KittyDndState{
		local_machine_id: '1:localhash'
	}

	// Register drop target with multiplexer client id and BEL terminator.
	acc := st.handle_osc(must_parse_dnd('t=a:i=5;text/plain text/uri-list', .bel))
	assert st.accepting_drops
	assert acc.events.len == 1
	assert acc.events[0] is KittyDndEventAcceptChanged
	ev_acc := acc.events[0] as KittyDndEventAcceptChanged
	assert ev_acc.accepting
	assert ev_acc.mimes == ['text/plain', 'text/uri-list']

	// First move sends MIME list; second identical move omits MIME list.
	m1 := st.notify_drag_move(1, 2, 10, 20, dnd_op_both, ['text/plain', 'text/uri-list'])
	assert m1.replies == ['\x1b]72;t=m:x=1:y=2:X=10:Y=20:o=3:i=5;text/plain text/uri-list\x07']
	m2 := st.notify_drag_move(2, 2, 20, 20, dnd_op_both, ['text/plain', 'text/uri-list'])
	assert m2.replies == ['\x1b]72;t=m:x=2:y=2:X=20:Y=20:o=3:i=5\x07']

	// Client responds with preferred action/MIME.
	resp := st.handle_osc(must_parse_dnd('t=m:o=1;text/plain', .bel))
	assert resp.events.len == 1
	assert resp.events[0] is KittyDndEventDropResponse
	assert (resp.events[0] as KittyDndEventDropResponse).operation == dnd_op_copy

	// Data request before drop must return EPERM without tearing down state.
	early := st.handle_osc(must_parse_dnd('t=r:x=1', .bel))
	assert early.replies == ['\x1b]72;t=R:x=1:i=5;EPERM:no active drop\x07']
	assert st.phase == .drag_over

	// Leave clears drop session.
	lv := st.notify_drag_leave()
	assert lv.replies == ['\x1b]72;t=m:x=-1:y=-1:X=0:Y=0:o=0:i=5\x07']
	assert st.phase == .idle

	// Drop delivers full MIME list and transitions to dropped.
	dr := st.notify_drop(3, 4, 30, 40, dnd_op_copy, ['text/plain', 'text/uri-list'], false)
	assert dr.replies == ['\x1b]72;t=M:x=3:y=4:X=30:Y=40:o=1:i=5;text/plain text/uri-list\x07']
	assert st.phase == .dropped

	// Out-of-bounds MIME request returns ENOENT.
	oob := st.handle_osc(must_parse_dnd('t=r:x=9', .bel))
	assert oob.replies == ['\x1b]72;t=R:x=9:i=5;ENOENT:mime index out of range\x07']

	// Valid read request emits DataRequest.
	req := st.handle_osc(must_parse_dnd('t=r:x=1', .bel))
	assert req.events.len == 1
	assert req.events[0] is KittyDndEventDataRequest
	assert (req.events[0] as KittyDndEventDataRequest).mime_idx == 1

	// Large reply is chunked at <= 4096 base64 bytes and terminated with m=0 empty frame.
	big_data := []u8{len: 5000, init: u8(index % 251)}
	chunks := st.encode_drop_data_chunks(1, 0, 0, big_data, false)
	assert chunks.len == 3
	assert chunks[0].contains(':m=1;')
	assert chunks[1].contains(':m=1;')
	assert chunks[2] == '\x1b]72;t=r:x=1:i=5:m=0\x07'
	st.complete_read()

	// Complete drop with copy action.
	done := st.handle_osc(must_parse_dnd('t=r:o=1', .bel))
	assert done.events.len == 1
	assert done.events[0] is KittyDndEventDropComplete
	assert (done.events[0] as KittyDndEventDropComplete).operation == dnd_op_copy
	assert st.phase == .idle

	// Stop accepting drops.
	stop := st.handle_osc(must_parse_dnd('t=A', .bel))
	assert !st.accepting_drops
	assert stop.events.len == 1
	assert !(stop.events[0] as KittyDndEventAcceptChanged).accepting
}

fn test_kitty_dnd_remote_drop_dir_handles_and_security_guards() {
	mut st := KittyDndState{
		local_machine_id: '1:local'
	}
	st.limits.max_pending_reads = 2
	st.limits.max_dir_handles = 1

	st.handle_osc(must_parse_dnd('t=a;text/uri-list', .st))
	st.handle_osc(must_parse_dnd('t=a:x=1;1:remote', .st))
	assert st.drop_is_remote

	// Same-window self-drop denies remote file read with EPERM.
	st.notify_drop(0, 0, 0, 0, dnd_op_copy, ['text/uri-list'], true)
	st.handle_osc(must_parse_dnd('t=r:x=1', .st))
	self_deny := st.handle_osc(must_parse_dnd('t=r:x=1:y=1', .st))
	assert self_deny.replies == ['\x1b]72;t=R:x=1:y=1;EPERM:self-window file read denied\x1b\\']

	// Remote drop without requesting text/uri-list first fails with EINVAL.
	st.notify_drop(0, 0, 0, 0, dnd_op_copy, ['text/uri-list'], false)
	no_uri := st.handle_osc(must_parse_dnd('t=r:x=1:y=1', .st))
	assert no_uri.replies == ['\x1b]72;t=R:x=1:y=1;EINVAL:text/uri-list must be requested first\x1b\\']

	// Request uri-list, then read entry #1, then check remote flag X=1 on encoded reply.
	st.handle_osc(must_parse_dnd('t=r:x=1', .st))
	uri_chunks := st.encode_drop_data_chunks(1, 0, 0, 'file:///tmp/a'.bytes(), st.drop_is_remote)
	assert uri_chunks[0].contains(':X=1:')
	st.complete_read()

	// Directory handle cap & close.
	assert st.register_dir_handle(42) == none
	assert (st.register_dir_handle(43) or { panic('expected enomem') }) == .enomem
	dir_read := st.handle_osc(must_parse_dnd('t=r:Y=42:x=1', .st))
	assert dir_read.events.len == 1
	assert (dir_read.events[0] as KittyDndEventDataRequest).dir_handle == 42

	bad_dir := st.handle_osc(must_parse_dnd('t=r:Y=99:x=1', .st))
	assert bad_dir.replies == ['\x1b]72;t=R:Y=99:x=1;EINVAL:invalid directory handle\x1b\\']

	// Pending read limit triggers EMFILE and ends the drop.
	st.handle_osc(must_parse_dnd('t=r:x=1:y=2', .st))
	emfile := st.handle_osc(must_parse_dnd('t=r:x=1:y=3', .st))
	assert emfile.replies == ['\x1b]72;t=R:x=1:y=3;EMFILE:too many pending reads\x1b\\']
	assert st.phase == .idle
}

fn test_kitty_dnd_drag_source_offer_present_images_and_events() {
	mut st := KittyDndState{
		local_machine_id: '1:local'
	}
	en := st.handle_osc(must_parse_dnd('t=o:x=1:i=11;1:local', .st))
	assert st.offering_drags
	assert !st.offer_is_remote
	assert (en.events[0] as KittyDndEventOfferEnabled).enabled

	// Offering before gesture returns EPERM.
	no_gesture := st.handle_osc(must_parse_dnd('t=o:o=1;text/plain', .st))
	assert no_gesture.replies == ['\x1b]72;t=E:i=11;EPERM:no drag gesture active\x1b\\']

	// Start gesture and send chunked MIME offer.
	gest := st.notify_drag_offer_possible(5, 6, 50, 60)
	assert gest.replies == ['\x1b]72;t=o:x=5:y=6:X=50:Y=60:i=11\x1b\\']
	st.handle_osc(must_parse_dnd('t=o:o=3:m=1;text/plain ', .st))
	// Query allowed mid-chunk!
	mid_q := st.handle_osc(must_parse_dnd('t=q:i=99', .st))
	assert mid_q.replies == ['\x1b]72;t=q:i=99\x1b\\']
	st.handle_osc(must_parse_dnd('t=o:m=0;text/uri-list', .st))
	assert st.phase == .offer_building
	assert st.offer_mimes == ['text/plain', 'text/uri-list']

	// Present chunked data for MIME index 0 (unpadded base64 accepted).
	b1 := base64.encode_str('hello ')
	b2 := base64.encode_str('world').trim_right('=')
	st.handle_osc(must_parse_dnd('t=p:x=0:m=1;${b1}', .st))
	st.handle_osc(must_parse_dnd('t=p:x=0:m=0;${b2}', .st))
	assert st.offer_presented[0].bytestr() == 'hello world'

	// Present 2x2 RGB drag image (2*2*3 = 12 bytes).
	rgb := base64.encode([]u8{len: 12, init: 0xff})
	st.handle_osc(must_parse_dnd('t=p:x=-1:y=24:X=2:Y=2;${rgb}', .st))
	// Present UTF-8 text drag image (x=-2).
	txt := base64.encode_str('Drag')
	st.handle_osc(must_parse_dnd('t=p:x=-2:y=0:X=2:Y=1:o=512;${txt}', .st))
	assert st.offer_images.len == 2

	// Sending t=e before t=P:x=-1 must return EINVAL and abort drag.
	mut pre_err := KittyDndState{}
	pre_err.handle_osc(must_parse_dnd('t=o:x=1', .st))
	pre_err.notify_drag_offer_possible(0, 0, 0, 0)
	pre_err.handle_osc(must_parse_dnd('t=o:o=1;text/plain', .st))
	bad_e := pre_err.handle_osc(must_parse_dnd('t=e:y=0;YQ==', .st))
	assert bad_e.replies == ['\x1b]72;t=E;EINVAL:drag not started\x1b\\']
	assert pre_err.phase == .idle

	// Start drag via t=P:x=-1 -> responds t=E ; OK.
	start := st.handle_osc(must_parse_dnd('t=P:x=-1', .st))
	assert start.replies == ['\x1b]72;t=E:i=11;OK\x1b\\']
	assert st.phase == .offer_active
	assert start.events[0] is KittyDndEventOfferPrepared
	assert (start.events[0] as KittyDndEventOfferPrepared).images.len == 2

	// Switch drag image during active drag.
	img_sw := st.handle_osc(must_parse_dnd('t=P:x=1', .st))
	assert (img_sw.events[0] as KittyDndEventOfferImageChanged).index == 1

	// Native offer events.
	assert st.notify_drag_accepted(0).replies == ['\x1b]72;t=e:x=1:y=0:i=11\x1b\\']
	assert st.notify_drag_action_changed(dnd_op_move).replies == ['\x1b]72;t=e:x=2:o=2:i=11\x1b\\']
	assert st.notify_drag_dropped_on_target().replies == ['\x1b]72;t=e:x=3:i=11\x1b\\']
	assert st.notify_drag_data_request(0).replies == ['\x1b]72;t=e:x=5:y=0:i=11\x1b\\']

	// Client sends on-demand drag data (t=e) and remote URI data (t=k).
	ed := st.handle_osc(must_parse_dnd('t=e:y=0:m=0;${base64.encode_str('abc')}', .st))
	assert (ed.events[0] as KittyDndEventOfferData).data.bytestr() == 'abc'
	kd := st.handle_osc(must_parse_dnd('t=k:x=1:X=1:m=0;${base64.encode_str('/target')}', .st))
	assert (kd.events[0] as KittyDndEventUriData).data.bytestr() == '/target'
	assert (kd.events[0] as KittyDndEventUriData).dir_handle == 1

	// Finish drag cleanly.
	fin := st.notify_drag_finished(false)
	assert fin.replies == ['\x1b]72;t=e:x=4:y=0:i=11\x1b\\']
	assert st.phase == .idle

	// Disable offers.
	dis := st.handle_osc(must_parse_dnd('t=o:x=2', .st))
	assert !st.offering_drags
	assert !(dis.events[0] as KittyDndEventOfferEnabled).enabled
}

fn test_kitty_dnd_limits_efbig_emfile_and_chunk_abort() {
	mut st := KittyDndState{}
	st.limits.max_presented_bytes = 4
	st.limits.max_unread_event_bytes = 4

	st.handle_osc(must_parse_dnd('t=o:x=1', .st))
	st.notify_drag_offer_possible(0, 0, 0, 0)
	st.handle_osc(must_parse_dnd('t=o:o=1;text/plain', .st))

	// Exceeding max_presented_bytes aborts drag with EFBIG.
	too_big := st.handle_osc(must_parse_dnd('t=p:x=0;${base64.encode_str('12345')}', .st))
	assert too_big.replies == ['\x1b]72;t=E;EFBIG:presented data exceeds limit\x1b\\']
	assert st.phase == .idle

	// Mismatched RGB image payload size returns EINVAL and aborts.
	st.notify_drag_offer_possible(0, 0, 0, 0)
	st.handle_osc(must_parse_dnd('t=o:o=1;text/plain', .st))
	bad_img := st.handle_osc(must_parse_dnd('t=p:x=-1:y=24:X=2:Y=2;${base64.encode([]u8{len: 3})}', .st))
	assert bad_img.replies == ['\x1b]72;t=E;EINVAL:image payload size mismatch\x1b\\']
	assert st.phase == .idle

	// Interleaved command during chunk transfer returns EINVAL and aborts.
	st.notify_drag_offer_possible(0, 0, 0, 0)
	st.handle_osc(must_parse_dnd('t=o:o=1:m=1;text/plain', .st))
	interleaved := st.handle_osc(must_parse_dnd('t=r:x=1', .st))
	assert interleaved.replies == ['\x1b]72;t=E;EINVAL:unexpected command during chunk transfer\x1b\\']
	assert st.phase == .idle

	// Exceeding max_unread_event_bytes returns EMFILE and aborts active drag.
	st.notify_drag_offer_possible(0, 0, 0, 0)
	st.handle_osc(must_parse_dnd('t=o:o=1;text/plain', .st))
	st.handle_osc(must_parse_dnd('t=P:x=-1', .st))
	overflow := st.handle_osc(must_parse_dnd('t=e:y=0;${base64.encode_str('12345')}', .st))
	assert overflow.replies == ['\x1b]72;t=E;EMFILE:unread drag buffer exceeded\x1b\\']
	assert st.phase == .idle

	// Cancel via t=E:y=-1.
	st.notify_drag_offer_possible(0, 0, 0, 0)
	st.handle_osc(must_parse_dnd('t=o:o=1;text/plain', .st))
	st.handle_osc(must_parse_dnd('t=P:x=-1', .st))
	cancel := st.handle_osc(must_parse_dnd('t=E:y=-1;EIO:aborted', .st))
	assert st.phase == .idle
	ev := cancel.events[0] as KittyDndEventOfferCancelled
	assert ev.err == .eio
	assert ev.message == 'aborted'
}
