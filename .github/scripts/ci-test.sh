#!/usr/bin/env bash
set -euo pipefail

# Compile and run every *_test.v for the host target. Failures are collected
# and reported together; any failure fails the step.
root=$PWD
if [[ "${RUNNER_OS:-}" == Windows ]]; then
  root=$(cygpath -am "$root")
fi
v -path "$root|@vlib|@vmodules" run tools/build test "$@"
