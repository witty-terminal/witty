#!/usr/bin/env bash
set -euo pipefail

# Compile and run every *_test.v for the host target. Failures are collected
# and reported together; any failure fails the step.
root=$PWD
if [[ "${RUNNER_OS:-}" == Windows ]]; then
  root=$(cygpath -am "$root")
fi
# On a release tag checkout, Git version detection rejects tags that are not
# build.zig's vX.Y.Z. Tests are Debug builds of the tip channel, as on branches,
# so give them a prerelease of the tag rather than the stable release version.
if [[ -n "${RELEASE_TAG:-}" ]]; then
  set -- "$@" "-Dversion-string=${RELEASE_TAG#v}-test"
fi
v -path "$root|@vlib|@vmodules" run tools/build test "$@"
