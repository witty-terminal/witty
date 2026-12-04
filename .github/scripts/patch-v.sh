#!/usr/bin/env bash
set -euo pipefail

# Apply Witty's V patches to a V checkout. Patches already applied are skipped.
# Usage: patch-v.sh V_ROOT [Linux|macOS|Windows]
v_root=${1:?usage: patch-v.sh V_ROOT [Linux|macOS|Windows]}
if [[ ! -f "$v_root/vlib/v/gen/c/struct.v" ]]; then
  printf 'V source checkout not found at %s. Set V to the executable inside a V source checkout.\n' "$v_root" >&2
  exit 1
fi
os_name=${2:-${RUNNER_OS:-}}
if [[ -z "$os_name" ]]; then
  case "$(uname -s)" in
    Darwin) os_name=macOS ;;
    MINGW* | MSYS* | CYGWIN*) os_name=Windows ;;
    *) os_name=Linux ;;
  esac
fi

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# Later patches touch the same files as earlier ones, so a reverse check alone
# cannot tell that an earlier patch is applied once a later one is.
applied_list="$(git -C "$v_root" rev-parse --absolute-git-dir)/witty-applied-patches"
touch "$applied_list"
apply_patch() {
  local patch="$script_dir/../patches/$1.patch"
  if ! git -C "$v_root" apply --reverse --check "$patch" 2>/dev/null; then
    # A checkout reset can leave the record behind. Only rely on it when a
    # later patch overlaps this one and Git cannot apply it again.
    if [[ "${2:-}" == overlaps ]] && grep -qxF "$1" "$applied_list" &&
      ! git -C "$v_root" apply --check "$patch" 2>/dev/null; then
      return
    fi
    git -C "$v_root" apply "$patch"
    echo "applied $1"
  fi
  if [[ "${2:-}" == overlaps ]] && ! grep -qxF "$1" "$applied_list"; then
    echo "$1" >> "$applied_list"
  fi
}

apply_patch v-gg-render-buffers overlaps
apply_patch v-gg-grow-text-atlas
apply_patch v-gg-load-swapchain
apply_patch v-gg-defer-font-init
apply_patch v-sokol-macos-hidden-window
if [[ "$os_name" != Windows ]]; then
  # V emits some callback typedefs after their structs and can drop optional enum typedefs.
  apply_patch v-c-declarations
fi
if [[ "$os_name" == macOS ]]; then
  # Backport vlang/v@533482141e for the progress tint's linear sRGB conversion.
  apply_patch v-image-color-oklab
  apply_patch v-sokol-metal-formats overlaps
  apply_patch v-sokol-metal-shader-stages
  apply_patch v-sokol-metal-command-buffer
  apply_patch v-sokol-metal-inline-uniforms
  apply_patch v-sokol-macos-view-opacity
fi
if [[ "$os_name" == Linux ]]; then
  apply_patch v-sokol-gl-contexts
fi
