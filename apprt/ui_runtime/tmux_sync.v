module ui_runtime

import terminal
import tmux

pub type TmuxSyncOp = TmuxCloseTab | TmuxOpenTab | TmuxSendCommand | TmuxSetLayout

pub struct TmuxOpenTab {
pub:
	window_id uint
	pane_ids  []u64
	layout    tmux.Layout
}

pub struct TmuxCloseTab {
pub:
	window_id uint
}

pub struct TmuxSetLayout {
pub:
	window_id uint
	pane_ids  []u64
	layout    tmux.Layout
}

pub struct TmuxSendCommand {
pub:
	command string
}

pub struct TmuxTabState {
pub:
	window_id        uint
	layout_signature string
	pane_ids         []u64
}

// TmuxSyncBridge diffs TmuxViewer window snapshots into incremental native
// tab and split operations and formats control-mode commands sent back to tmux.
pub struct TmuxSyncBridge {
pub mut:
	tabs     map[u64]TmuxTabState
	attached bool
}

pub fn collect_layout_pane_ids(layout tmux.Layout) []u64 {
	mut ids := []u64{}
	collect_layout_pane_ids_into(layout, mut ids)
	return ids
}

fn collect_layout_pane_ids_into(layout tmux.Layout, mut out []u64) {
	match layout.content {
		tmux.ContentPane {
			out << u64(layout.content.pane_id)
		}
		tmux.ContentHorizontal {
			for child in layout.content.children {
				collect_layout_pane_ids_into(child, mut out)
			}
		}
		tmux.ContentVertical {
			for child in layout.content.children {
				collect_layout_pane_ids_into(child, mut out)
			}
		}
	}
}

fn layout_signature(layout tmux.Layout) string {
	return match layout.content {
		tmux.ContentPane {
			'P(${layout.width}x${layout.height}@${layout.x},${layout.y}:${layout.content.pane_id})'
		}
		tmux.ContentHorizontal {
			children := layout.content.children.map(layout_signature(it)).join(',')
			'H(${layout.width}x${layout.height}[${children}])'
		}
		tmux.ContentVertical {
			children := layout.content.children.map(layout_signature(it)).join(',')
			'V(${layout.width}x${layout.height}[${children}])'
		}
	}
}

pub fn (mut b TmuxSyncBridge) sync_windows(windows []terminal.TmuxViewerWindow) []TmuxSyncOp {
	b.attached = true
	mut ops := []TmuxSyncOp{}
	mut seen := map[u64]bool{}
	for win in windows {
		key := u64(win.id)
		seen[key] = true
		sig := layout_signature(win.layout)
		panes := collect_layout_pane_ids(win.layout)
		if existing := b.tabs[key] {
			if existing.layout_signature != sig {
				ops << TmuxSyncOp(TmuxSetLayout{
					window_id: win.id
					pane_ids:  panes
					layout:    win.layout
				})
				b.tabs[key] = TmuxTabState{
					window_id:        win.id
					layout_signature: sig
					pane_ids:         panes
				}
			}
		} else {
			ops << TmuxSyncOp(TmuxOpenTab{
				window_id: win.id
				pane_ids:  panes
				layout:    win.layout
			})
			b.tabs[key] = TmuxTabState{
				window_id:        win.id
				layout_signature: sig
				pane_ids:         panes
			}
		}
	}
	mut removed := []u64{}
	for key, _ in b.tabs {
		if !seen[key] {
			removed << key
		}
	}
	removed.sort()
	for key in removed {
		if tab := b.tabs[key] {
			ops << TmuxSyncOp(TmuxCloseTab{
				window_id: tab.window_id
			})
		}
		b.tabs.delete(key)
	}
	return ops
}

// detach emits close operations for every synchronized tmux tab so no native
// surface is orphaned when leaving tmux -CC control mode.
pub fn (mut b TmuxSyncBridge) detach() []TmuxSyncOp {
	mut keys := b.tabs.keys()
	keys.sort()
	mut ops := []TmuxSyncOp{cap: keys.len}
	for key in keys {
		if tab := b.tabs[key] {
			ops << TmuxSyncOp(TmuxCloseTab{
				window_id: tab.window_id
			})
		}
	}
	b.tabs.clear()
	b.attached = false
	return ops
}

pub fn format_tmux_refresh_client_size(cols u32, rows u32) string {
	return 'refresh-client -C ${cols},${rows}\n'
}

pub fn format_tmux_select_pane(pane_id u64) string {
	return 'select-pane -t %${pane_id}\n'
}

pub fn format_tmux_kill_pane(pane_id u64) string {
	return 'kill-pane -t %${pane_id}\n'
}

pub fn format_tmux_send_keys(pane_id u64, data []u8) string {
	if data.len == 0 {
		return ''
	}
	mut parts := []string{cap: data.len}
	for b in data {
		parts << '${b:02x}'
	}
	return 'send-keys -H -t %${pane_id} ${parts.join(' ')}\n'
}
