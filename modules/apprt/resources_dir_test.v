module apprt

import os

fn test_resources_dir_prefers_witty_env_with_ghostty_fallback() {
	old_witty := os.getenv_opt('WITTY_RESOURCES_DIR')
	old_ghostty := os.getenv_opt('GHOSTTY_RESOURCES_DIR')
	defer {
		if value := old_witty {
			os.setenv('WITTY_RESOURCES_DIR', value, true)
		} else {
			os.unsetenv('WITTY_RESOURCES_DIR')
		}
		if value := old_ghostty {
			os.setenv('GHOSTTY_RESOURCES_DIR', value, true)
		} else {
			os.unsetenv('GHOSTTY_RESOURCES_DIR')
		}
	}

	// Primary WITTY_RESOURCES_DIR takes precedence over GHOSTTY_RESOURCES_DIR.
	os.setenv('WITTY_RESOURCES_DIR', '/tmp/witty-primary-resources', true)
	os.setenv('GHOSTTY_RESOURCES_DIR', '/tmp/witty-legacy-resources', true)
	primary := resources_dir()
	assert primary.app()? == '/tmp/witty-primary-resources'
	assert primary.host()? == '/tmp/witty-primary-resources'

	// Unsetting WITTY_RESOURCES_DIR falls back to GHOSTTY_RESOURCES_DIR.
	os.unsetenv('WITTY_RESOURCES_DIR')
	fallback := resources_dir()
	assert fallback.app()? == '/tmp/witty-legacy-resources'
	assert fallback.host()? == '/tmp/witty-legacy-resources'
}
