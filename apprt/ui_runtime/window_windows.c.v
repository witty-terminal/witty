module ui_runtime

import configpkg

fn identify_window_with_instance(_ string, _ string) {}

fn configure_window_background(_ &configpkg.Config) {}

// UI received the configured dimensions when the window was created.
fn set_initial_window_size(_ u32, _ u32) bool { return false }
