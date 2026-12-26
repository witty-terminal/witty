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

**XDG_CONFIG_HOME**

: Default location for configuration files.

**$HOME/Library/Application Support/com.witty_terminal.witty**

: **MACOS ONLY** default location for configuration files. This location takes
precedence over the XDG environment locations.

**LOCALAPPDATA**

: **WINDOWS ONLY:** alternate location to search for configuration files.

# BUGS

See GitHub issues: <https://github.com/witty-terminal/witty/issues>

# AUTHOR

Witty contributors <https://github.com/witty-terminal/witty/graphs/contributors>

Derived from Ghostty (MIT) by Mitchell Hashimoto and Ghostty contributors
<https://github.com/ghostty-org/ghostty/graphs/contributors>.

# SEE ALSO

**witty(1)**
