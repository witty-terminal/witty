module ui_runtime

import configpkg
import datastruct
import internal_os
import json2
import os
import security

pub const max_session_tabs = 64
pub const max_session_split_depth = 16

pub struct SessionPaneData {
pub:
	cwd   string
	title string
}

pub struct SessionSplitNode {
pub:
	is_split bool
	vertical bool
	ratio    f32 = 0.5
	pane     SessionPaneData
	left     []SessionSplitNode
	right    []SessionSplitNode
}

pub struct SessionTab {
pub:
	active_pane int
	zoomed      bool
	root        SessionSplitNode
}

pub struct SessionState {
pub:
	version    int = 1
	active_tab int
	theme      string
	tabs       []SessionTab
}

pub struct RestoredPaneSpec {
pub:
	cwd        string
	title      string
	cwd_trusted bool
}

pub struct RestoredSessionPlan {
pub:
	active_tab      int
	theme           string
	panes           []RestoredPaneSpec
	untrusted_cwds  []string
}

pub fn default_session_path() !string {
	$if macos {
		return internal_os.app_support_dir('session.json')
	} $else {
		return internal_os.config(internal_os.Options{
			subdir: os.join_path('witty', 'session.json')
		})
	}
}

fn capture_split_node(tree &datastruct.SplitTree[Pane], handle datastruct.Handle, depth int) SessionSplitNode {
	if depth > max_session_split_depth || handle.idx() >= tree.nodes.len {
		return SessionSplitNode{}
	}
	node := tree.nodes[handle.idx()]
	match node {
		datastruct.Leaf[Pane] {
			pane := node.view
			pwd := pane.surface.pwd() or { '' }
			return SessionSplitNode{
				is_split: false
				pane:     SessionPaneData{
					cwd:   pwd
					title: pane.title.clone()
				}
			}
		}
		datastruct.Split {
			return SessionSplitNode{
				is_split: true
				vertical: node.layout == .vertical
				ratio:    node.ratio.f32()
				left:     [capture_split_node(tree, node.left, depth + 1)]
				right:    [capture_split_node(tree, node.right, depth + 1)]
			}
		}
	}
}

pub fn (app &App) capture_session() SessionState {
	mut tabs := []SessionTab{cap: app.tabs.len}
	for tab in app.tabs {
		if tabs.len >= max_session_tabs {
			break
		}
		tabs << SessionTab{
			active_pane: int(tab.active.idx())
			zoomed:      tab.tree.zoomed != none
			root:        capture_split_node(&tab.tree, datastruct.handle_root, 0)
		}
	}
	theme_name := app.theme_override or { '' }
	return SessionState{
		version:    1
		active_tab: app.active_tab
		theme:      theme_name
		tabs:       tabs
	}
}

pub fn save_session(path string, state SessionState) ! {
	if path.len == 0 || path.contains_u8(0) {
		return error('invalid session path')
	}
	dir := os.dir(path)
	if dir.len > 0 {
		os.mkdir_all(dir)!
		$if !windows {
			os.chmod(dir, 0o700)!
		}
	}
	encoded := json2.encode(state, escape_unicode: true, time_as_unix: true)
	os.write_file(path, encoded)!
	$if !windows {
		os.chmod(path, 0o600)!
	}
}

pub fn load_session(path string) !SessionState {
	if path.len == 0 || path.contains_u8(0) {
		return error('invalid session path')
	}
	raw := os.read_file(path)!
	if raw.len > 4 * 1024 * 1024 {
		return error('session file exceeds maximum size')
	}
	state := json2.decode[SessionState](raw)!
	if state.version != 1 {
		return error('unsupported session version ${state.version}')
	}
	if state.tabs.len > max_session_tabs {
		return error('session tab count exceeds limit (${max_session_tabs})')
	}
	return state
}

fn collect_plan_panes(node SessionSplitNode, depth int, store &security.TrustStore, trusted_roots []string, mut panes []RestoredPaneSpec, mut untrusted []string) {
	if depth > max_session_split_depth {
		return
	}
	if node.is_split {
		if node.left.len > 0 {
			collect_plan_panes(node.left[0], depth + 1, store, trusted_roots, mut panes, mut untrusted)
		}
		if node.right.len > 0 {
			collect_plan_panes(node.right[0], depth + 1, store, trusted_roots, mut panes, mut untrusted)
		}
		return
	}
	raw_cwd := node.pane.cwd
	mut safe_cwd := ''
	mut trusted := false
	if raw_cwd.len > 0 {
		if canon := security.canonicalize_path(raw_cwd) {
			if os.is_dir(canon) {
				if security.is_path_within_trusted_roots(canon, trusted_roots)
					|| store.is_path_trusted(canon) {
					safe_cwd = canon
					trusted = true
				} else {
					untrusted << canon
				}
			}
		}
	}
	panes << RestoredPaneSpec{
		cwd:         safe_cwd
		title:       security.sanitize_uri_for_display(node.pane.title)
		cwd_trusted: trusted
	}
}

// build_restore_session_plan validates restored working directories against
// TrustStore and trusted_roots so untrusted directories are never silently
// entered or allowed to auto-execute local workspace commands.
pub fn build_restore_session_plan(state SessionState, store &security.TrustStore, trusted_roots []string) RestoredSessionPlan {
	mut panes := []RestoredPaneSpec{}
	mut untrusted := []string{}
	for tab in state.tabs {
		collect_plan_panes(tab.root, 0, store, trusted_roots, mut panes, mut untrusted)
	}
	mut active := state.active_tab
	if active < 0 || active >= state.tabs.len {
		active = 0
	}
	return RestoredSessionPlan{
		active_tab:     active
		theme:          state.theme
		panes:          panes
		untrusted_cwds: untrusted
	}
}

pub fn default_session_trusted_roots() []string {
	return configpkg.default_trusted_config_roots()
}

fn (mut app App) create_restored_pane(cwd string, title string) !&Pane {
	mut pane := app.create_pane(none)!
	if cwd.len > 0 {
		pane.host.title = title
		pane.title = title
	}
	return pane
}

fn (mut app App) restore_split_node(node SessionSplitNode, depth int, store &security.TrustStore, trusted_roots []string) !datastruct.SplitTree[Pane] {
	if depth > max_session_split_depth {
		return error('session split depth exceeds limit')
	}
	if node.is_split && node.left.len > 0 && node.right.len > 0 {
		mut left := app.restore_split_node(node.left[0], depth + 1, store, trusted_roots)!
		mut right := app.restore_split_node(node.right[0], depth + 1, store, trusted_roots)!
		layout := if node.vertical {
			datastruct.Layout.vertical
		} else {
			datastruct.Layout.horizontal
		}
		ratio := if node.ratio >= 0.05 && node.ratio <= 0.95 { node.ratio } else { f32(0.5) }
		tree := left.split_(datastruct.handle_root, if layout == .vertical { .down } else { .right },
			ratio, &right)
		left.free()
		right.free()
		return tree
	}
	mut safe_cwd := ''
	if node.pane.cwd.len > 0 {
		if canon := security.canonicalize_path(node.pane.cwd) {
			if os.is_dir(canon)
				&& (security.is_path_within_trusted_roots(canon, trusted_roots)
				|| store.is_path_trusted(canon)) {
				safe_cwd = canon
			}
		}
	}
	prev_wd := app.runtime.config.working_directory
	if safe_cwd.len > 0 {
		app.runtime.config.working_directory = safe_cwd
	}
	defer {
		app.runtime.config.working_directory = prev_wd
	}
	safe_title := security.sanitize_uri_for_display(node.pane.title)
	pane := app.create_restored_pane(safe_cwd, if safe_title.len > 0 { safe_title } else { 'Terminal' })!
	return datastruct.SplitTree.new[Pane](pane)
}

pub fn (mut app App) restore_session_from_state(state SessionState, store &security.TrustStore, trusted_roots []string) !RestoredSessionPlan {
	plan := build_restore_session_plan(state, store, trusted_roots)
	if state.tabs.len == 0 {
		return plan
	}
	for tab_spec in state.tabs {
		tree := app.restore_split_node(tab_spec.root, 0, store, trusted_roots)!
		mut first_id := 0
		mut it := tree.iterator()
		if entry := it.next() {
			first_id = entry.view.id
		}
		app.tabs << Tab{
			id:     if first_id > 0 { first_id } else { app.next_id + 1 }
			tree:   tree
			active: datastruct.handle_root
		}
	}
	if plan.active_tab >= 0 && plan.active_tab < app.tabs.len {
		app.select_pane(plan.active_tab, app.tabs[plan.active_tab].active)
	}
	if plan.theme.len > 0 {
		app.switch_theme(plan.theme) or {}
	}
	if plan.untrusted_cwds.len > 0 {
		app.toast = 'Skipped ${plan.untrusted_cwds.len} untrusted session directory(s)'
	}
	return plan
}
