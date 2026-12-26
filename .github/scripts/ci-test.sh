#!/usr/bin/env bash
set -euo pipefail

# Compile and run every *_test.v for the host target. Failures are collected
# and reported together; any failure fails the step.
if [[ -f build_support/known_test_failures.txt ]]; then
  if awk '!/^[[:space:]]*($|#)/ { found = 1; print } END { exit !found }' build_support/known_test_failures.txt; then
    printf 'build_support/known_test_failures.txt must be empty (no silent xfails)\n' >&2
    exit 1
  fi
fi

root=$PWD
if [[ "${RUNNER_OS:-}" == Windows ]]; then
  root=$(cygpath -am "$root")
fi
# Tests are Debug builds of the tip channel, as on branches, so on a release
# tag checkout give them a -test prerelease of the normalized tag version.
if [[ -n "${RELEASE_TAG:-}" ]]; then
  set -- "$@" "-Dversion-string=${RELEASE_TAG#v}-test"
fi
v -b c -path "$root|@vlib|@vmodules" run tools/build test "$@"
