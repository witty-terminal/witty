#!/usr/bin/env bash
set -euo pipefail

temp_root="$RUNNER_TEMP"
if [[ "$RUNNER_OS" == Windows ]]; then
  temp_root=$(cygpath -u "$temp_root")
fi
v_root=$(mktemp -d "$temp_root/v.XXXXXX")

# Follow upstream HEAD and let V fetch its own bootstrap compiler.
git clone --quiet --depth 1 https://github.com/vlang/v.git "$v_root"
git -C "$v_root" log -1 --format='V source %H'
unset VEXE
if [[ "$RUNNER_OS" == Windows ]]; then
  (cd "$v_root" && cmd.exe //d //c "makev.bat -${V_BOOTSTRAP_CC:-gcc}")
  v_root=$(cygpath -am "$v_root")
  v_exe="$v_root/v.exe"
else
  make -C "$v_root" CC=clang VFLAGS='-cc clang'
  v_exe="$v_root/v"
fi

"$v_exe" version
echo "VEXE=$v_exe" >> "$GITHUB_ENV"

# FastC must use the same compiler sources and standard library as the C backend.
if [[ "$RUNNER_OS" != Windows && "${WITTY_BUILD_FASTC:-1}" == 1 ]]; then
  (cd "$v_root" && ./v -prod -no-prod-options -cflags -O2 -all-backends -o vfast cmd/v)
  "$v_root/vfast" version
  echo "FASTC=$v_root/vfast" >> "$GITHUB_ENV"
fi
echo "$v_root" >> "$GITHUB_PATH"

# Record the actual sources for this runner's release archives.
if [[ -n "${RELEASE_TAG:-}" ]]; then
  {
    git -C "$v_root" rev-parse HEAD
    git -C "$v_root/vc" rev-parse HEAD
  } > "$temp_root/v-toolchain.txt"
fi
