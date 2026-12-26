#!/usr/bin/env bash
set -euo pipefail

# Global V patches have been retired; Witty builds against unpatched upstream V.
# Kept as a safe no-op for compatibility with `make patch-v`.
v_root=${1:-}
if [[ -n "$v_root" && ! -f "$v_root/vlib/v/gen/c/struct.v" ]]; then
  printf 'V source checkout not found at %s. Set V to the executable inside a V source checkout.\n' "$v_root" >&2
  exit 1
fi
echo "patch-v: no global V patches are required (unpatched upstream V supported)."
