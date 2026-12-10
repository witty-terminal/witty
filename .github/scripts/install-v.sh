#!/usr/bin/env bash
set -euo pipefail

# Build upstream V at a pinned commit, using its own bootstrap for vc and
# TinyCC. The pin keeps CI reproducible: V master changes semantics often
# (e.g. implicit slice clones). Bump it after a green run with
# WITTY_V_REF=master (the CI workflow's `v_ref` input).
v_ref=${WITTY_V_REF:-e83d5a08c41121a418b345bf2a88f47d84eef025}
temp_root="$RUNNER_TEMP"
if [[ "$RUNNER_OS" == Windows ]]; then
  temp_root=$(cygpath -u "$temp_root")
fi
v_root=$(mktemp -d "$temp_root/v.XXXXXX")
git init --quiet "$v_root"
git -C "$v_root" remote add origin https://github.com/vlang/v.git
git -C "$v_root" fetch --quiet --depth 1 origin "$v_ref"
git -C "$v_root" checkout --quiet --detach FETCH_HEAD
git -C "$v_root" log -1 --format='V source %H'

"$(dirname "${BASH_SOURCE[0]}")/patch-v.sh" "$v_root" "$RUNNER_OS"

unset VEXE
if [[ "$RUNNER_OS" == Windows ]]; then
  # V_BOOTSTRAP_CC selects makev.bat's compiler: gcc (MinGW) or clang (LLVM MinGW).
  (cd "$v_root" && cmd.exe //d //c "makev.bat -${V_BOOTSTRAP_CC:-gcc}")
  v_root=$(cygpath -am "$v_root")
  v_exe="$v_root/v.exe"
else
  make -C "$v_root" CC=clang VFLAGS='-cc clang'
  v_exe="$v_root/v"
fi

"$v_exe" version
echo "VEXE=$v_exe" >> "$GITHUB_ENV"
echo "$v_root" >> "$GITHUB_PATH"
