# FILES

_\$XDG_CONFIG_HOME/witty/config.witty_

: Location of the default configuration file.

_\$HOME/Library/Application Support/com.witty_terminal.witty/config.witty_

: **On macOS**, location of the default configuration file. This location takes
precedence over the XDG environment locations.

_\$LOCALAPPDATA/witty/config.witty_

: **On Windows**, if _\$XDG_CONFIG_HOME_ is not set, _\$LOCALAPPDATA_ will be searched
for configuration files.

# ENVIRONMENT

**TERM**

: Defaults to `xterm-witty`. Can be configured with the `term` configuration option.

**WITTY_RESOURCES_DIR**

: Where the Witty resources can be found (also accepts legacy `GHOSTTY_RESOURCES_DIR`).

**XDG_CONFIG_HOME**

: Default location for configuration files.

**$HOME/Library/Application Support/com.witty_terminal.witty**

: **MACOS ONLY** default location for configuration files. This location takes
precedence over the XDG environment locations.

**LOCALAPPDATA**

: **WINDOWS ONLY:** alternate location to search for configuration files.

**GHOSTTY_LOG**

: The `GHOSTTY_LOG` environment variable can be used to control which
destinations receive logs. Witty currently defines two destinations:

: - `stderr` - logging to `stderr`.
: - `macos` - logging to macOS's unified log (has no effect on non-macOS platforms).

: Combine values with a comma to enable multiple destinations. Prefix a
destination with `no-` to disable it. Enabling and disabling destinations
can be done at the same time. Setting `GHOSTTY_LOG` to `true` will enable all
destinations. Setting `GHOSTTY_LOG` to `false` will disable all destinations.

# BUGS

See GitHub issues: <https://github.com/witty-terminal/witty/issues>

# AUTHOR

Witty contributors <https://github.com/witty-terminal/witty/graphs/contributors>

Derived from Ghostty (MIT) by Mitchell Hashimoto and Ghostty contributors
<https://github.com/ghostty-org/ghostty/graphs/contributors>.

# SEE ALSO

**witty(5)**
