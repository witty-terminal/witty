module search

import collections
import sync
import terminal
import time

fn test_search_source_tag_layouts_and_ordinals() {
	assert sizeof(State) == 1
	assert [State.active, .history, .history_feed, .complete].map(u8(it)) == [u8(0), 1, 2, 3]
	assert sizeof(Select) == 1
	assert [Select.next, .prev].map(u8(it)) == [u8(0), 1]
	assert sizeof(Direction) == 1
	assert [Direction.forward, .reverse].map(u8(it)) == [u8(0), 1]

	assert sizeof(Tick) == 1
	assert [Tick.complete, .progress, .blocked].map(u8(it)) == [u8(0), 1, 2]
}

struct SearchThreadTestEvents {
	events chan Event
}

fn search_thread_test_callback(event Event, userdata voidptr) {
	state := unsafe { &SearchThreadTestEvents(userdata) }
	state.events <- event
}

fn test_search_thread_processes_messages_asynchronously() ! {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 20
		rows: 2
	})!
	defer { term.deinit() }
	term.print_string('Hello, world')!

	mutex := sync.new_mutex()
	defer { mutex.destroy() }
	events := SearchThreadTestEvents{
		events: chan Event{ cap: 32 }
	}
	mut worker := SearchThread.init(ThreadOptions{
		mutex: mutex
		terminal: &term
		event_cb: search_thread_test_callback
		event_userdata: voidptr(&events)
	})!
	thread_ := spawn worker.thread_main()

	_ = worker.mailbox.push(MessageChangeNeedle{ needle: collections.MessageData.init[u8](255, 'world'.bytes()) }, collections.blocking_queue_forever)
	worker.wakeup.notify()!
	mut total := uint(0)
	mut complete := false
	for !complete {
		select {
			event := <-events.events {
				match event {
					EventTotalMatches {
						total = event.total
					}
					EventComplete {
						complete = true
					}
					else {}
				}
			}
			2 * time.second {
				assert false, 'timed out waiting for asynchronous search completion'
				break
			}
		}
	}

	assert total == 1
	worker.stop.notify()!
	thread_.wait()
	quit_event := <-events.events
	assert quit_event is EventQuit
	worker.deinit()
}
