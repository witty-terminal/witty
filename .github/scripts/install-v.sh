#!/usr/bin/env bash
set -euo pipefail

# Build unpatched upstream V at a pinned commit, using its own bootstrap for vc
# and TinyCC. No global V patches are applied; bump the pins after a green run
# with WITTY_V_REF=master.
v_ref=${WITTY_V_REF:-abb0ed032a38b4830b3198cd508ef89ce24699bb}
temp_root="$RUNNER_TEMP"
if [[ "$RUNNER_OS" == Windows ]]; then
  temp_root=$(cygpath -u "$temp_root")
fi
v_root=$(mktemp -d "$temp_root/v.XXXXXX")

# V's build fetches the latest vlang/vc, whose compiler can reject older V sources. Give a
# checkout the vc snapshot of its era: `vc` clones a local mirror that holds only that
# commit, so the build's `git pull` in it changes nothing.
pin_vc() {
  local mirror
  mirror=$(mktemp -d "$temp_root/vc-mirror.XXXXXX")
  git init --quiet --bare "$mirror"
  git -C "$mirror" fetch --quiet --depth 1 https://github.com/vlang/vc "${2}:refs/heads/master"
  git clone --quiet --branch master "file://$mirror" "$1/vc"
}
git init --quiet "$v_root"
git -C "$v_root" remote add origin https://github.com/vlang/v.git
git -C "$v_root" fetch --quiet --depth 1 origin "$v_ref"
git -C "$v_root" checkout --quiet --detach FETCH_HEAD
git -C "$v_root" log -1 --format='V source %H'

pin_vc "$v_root" "${WITTY_VC_REF:-188583a143782b69329b3d453217a2b5a05c2668}"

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

# Native macOS debug and Linux executables can use FastC from the same upstream V
# commit when compiled with all backends enabled.
fastc_ref=${WITTY_FASTC_REF:-abb0ed032a38b4830b3198cd508ef89ce24699bb}
if [[ "$RUNNER_OS" != Windows && "$fastc_ref" != none ]]; then
  fastc_root=$(mktemp -d "$temp_root/vfastc.XXXXXX")
  git init --quiet "$fastc_root"
  git -C "$fastc_root" remote add origin https://github.com/vlang/v.git
  git -C "$fastc_root" fetch --quiet --depth 1 origin "$fastc_ref"
  git -C "$fastc_root" checkout --quiet --detach FETCH_HEAD
  git -C "$fastc_root" log -1 --format='FastC source %H'
  pin_vc "$fastc_root" "${WITTY_FASTC_VC_REF:-188583a143782b69329b3d453217a2b5a05c2668}"
  make -C "$fastc_root" CC=clang VFLAGS='-cc clang'
  (cd "$fastc_root" && ./v -prod -no-prod-options -cflags -O2 -all-backends -o vfast cmd/v)
  "$fastc_root/vfast" version
  echo "FASTC=$fastc_root/vfast" >> "$GITHUB_ENV"
fi
echo "$v_root" >> "$GITHUB_PATH"
