#!/usr/bin/env bash
set -euo pipefail
sdk=$(mktemp -d)
trap 'rm -rf "$sdk"' EXIT
mkdir "$sdk/share"
cp -R "$1"/{include,lib} "$sdk/"
cp -R "$1/share/pkgconfig" "$sdk/share/"
export PKG_CONFIG_PATH="$sdk/share/pkgconfig"
grep -Fx "prefix=\${pcfiledir}/../.." "$PKG_CONFIG_PATH/libwitty-vt.pc"
case $(uname -s) in
  MINGW*|MSYS*)
    # LLVM MinGW on ARM64, GCC on x64. Both link directly to the DLL.
    "${V_BOOTSTRAP_CC:-gcc}" -I"$sdk/include" build_support/reference_probes/vt_examples/c-vt-paste.c \
      "$sdk/lib/libwitty-vt.dll" -o "$sdk/lib/paste.exe"
    "$sdk/lib/paste.exe"
    exit 0 ;;
esac
test "$(cd "$(pkg-config --variable=prefix libwitty-vt)" && pwd -P)" = "$(cd "$sdk" && pwd -P)"
flags=$(pkg-config --cflags --libs libwitty-vt)
read -r -a args <<< "$flags"
for source in build_support/reference_probes/vt_examples/*.c; do
  cc "$source" "${args[@]}" -Wl,-rpath,"$sdk/lib" -o "$sdk/example"
  LD_BIND_NOW=1 "$sdk/example" </dev/null
done
