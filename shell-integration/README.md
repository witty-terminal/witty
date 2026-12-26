# Shell Integration Code

This is the shell-specific shell-integration code that is
used for the shell-integration feature set that Witty
supports.

This README is meant as developer documentation and not as
user documentation. For user documentation, see the main
README or [the Witty repository](https://github.com/witty-terminal/witty)

## Implementation Details

### Bash

Automatic [Bash](https://www.gnu.org/software/bash/) shell integration works by
starting Bash in POSIX mode and using the `ENV` environment variable to load
our integration script (`bash/witty.bash`). This prevents Bash from loading
its normal startup files, which becomes our script's responsibility (along with
disabling POSIX mode).

Bash shell integration can also be sourced manually from `bash/witty.bash`.
This also works for older versions of Bash.

```bash
# Witty shell integration for Bash. This must be at the top of your bashrc!
# Uses WITTY_RESOURCES_DIR (with GHOSTTY_RESOURCES_DIR legacy fallback).
if [ -n "${WITTY_RESOURCES_DIR:-${GHOSTTY_RESOURCES_DIR:-}}" ]; then
    builtin source "${WITTY_RESOURCES_DIR:-${GHOSTTY_RESOURCES_DIR}}/shell-integration/bash/witty.bash"
fi
```

> [!NOTE]
>
> The version of Bash distributed with macOS (`/bin/bash`) does not support
> automatic shell integration. You'll need to manually source the shell
> integration script (as shown above). You can also install a standard
> version of Bash from Homebrew or elsewhere and set it as your shell.

### Elvish

For [Elvish](https://elv.sh), `$WITTY_RESOURCES_DIR/src/shell-integration`
(legacy fallback: `$GHOSTTY_RESOURCES_DIR/src/shell-integration`)
contains an `./elvish/lib/witty-integration.elv` file.

Elvish, on startup, searches for paths defined in `XDG_DATA_DIRS`
variable for `./elvish/lib/*.elv` files and imports them. They are thus
made available for use as modules by way of `use <filename>`.

Witty launches Elvish, passing the environment with `XDG_DATA_DIRS` prepended
with `$WITTY_RESOURCES_DIR/src/shell-integration` (or legacy `$GHOSTTY_RESOURCES_DIR`).
It contains `./elvish/lib/witty-integration.elv`. The user can then import it
by `use witty-integration` every time after shell startup or
autostart integration in `$XDG_CONFIG_HOME/elvish/rc.elv`,
which will run the integration routines.

If you decide to autostart `witty-integration` with `rc.elv`, you should
detect whether the terminal is Witty or not. To do this, add this to the end
of your `rc.elv` file:

```elvish
if (eq $E:TERM "xterm-witty") {
  try { use witty-integration } catch { }
}
```

The [Elvish](https://elv.sh) shell integration is supported by
the community and is not officially supported by Witty. We distribute
it for ease of access and use but do not provide support for it.
If you experience issues with the Elvish shell integration, I welcome
any contributions to fix them. Thank you!

### Fish

For [Fish](https://fishshell.com/), Witty prepends to the
`XDG_DATA_DIRS` directory. Fish automatically loads configuration
files in `<XDG_DATA_DIR>/fish/vendor_conf.d/*.fish` on startup,
allowing us to automatically integrate with the shell. For details
on the Fish startup process, see the
[Fish documentation](https://fishshell.com/docs/current/language.html).

### Nushell

For [Nushell](https://www.nushell.sh/), Witty prepends to the
`XDG_DATA_DIRS` directory, making the `witty` module available through
Nushell's vendor autoload mechanism. Witty then automatically imports
the module using the `-e "use witty *"` flag when starting Nushell.

Nushell provides many shell features itself, such as `title` and `cursor`,
so our integration focuses on Witty-specific features like `sudo`,
`ssh-env`, and `ssh-terminfo`.

The shell integration is automatically enabled when running Nushell in Witty,
but you can also load it manually if shell integration is disabled:

```nushell
# Uses WITTY_RESOURCES_DIR (with GHOSTTY_RESOURCES_DIR legacy fallback).
let res_dir = ($env.WITTY_RESOURCES_DIR? | default ($env.GHOSTTY_RESOURCES_DIR? | default ""))
source $"($res_dir)/shell-integration/nushell/vendor/autoload/witty.nu"
use witty *
```

### Zsh

Automatic [Zsh](https://www.zsh.org/) integration works by temporarily setting
`ZDOTDIR` to our `zsh` directory. An existing `ZDOTDIR` environment variable
value will be retained and restored after our shell integration scripts are
run.

However, if `ZDOTDIR` is set in a system-wide file like `/etc/zshenv`, it will
override Witty's `ZDOTDIR` value, preventing the shell integration from being
loaded. In this case, the shell integration needs to be loaded manually.

To load the Zsh shell integration manually:

```zsh
# Uses WITTY_RESOURCES_DIR (with GHOSTTY_RESOURCES_DIR legacy fallback).
_witty_res_dir="${WITTY_RESOURCES_DIR:-${GHOSTTY_RESOURCES_DIR:-}}"
if [[ -n $_witty_res_dir ]]; then
  source "$_witty_res_dir"/shell-integration/zsh/witty-integration
fi
unset _witty_res_dir
```

Shell integration requires Zsh 5.1+.
