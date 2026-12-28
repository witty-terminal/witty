V ?= v
VFLAGS ?= -cc clang
export VFLAGS
PREFIX ?= v-out
WITTY_PGO_CC ?= clang
VINIX_TARGET ?= aarch64-vinix
VINIX_PREFIX ?= v-out/$(VINIX_TARGET)
V_BIN := $(shell command -v "$(V)" 2>/dev/null)
BUILD_TOOL := .witty-build/host/witty-build

.PHONY: install debug release test check check-vt-invariance bench pgo pgo-gcc pgo-bench clean doctor help fastc vinix check-vinix patch-v

# Default target: build and install development Witty into $(PREFIX)
install: $(BUILD_TOOL)
	VEXE="$(V_BIN)" "$(BUILD_TOOL)" install --prefix "$(PREFIX)"

# Debug build installed into $(PREFIX)
debug: $(BUILD_TOOL)
	VEXE="$(V_BIN)" "$(BUILD_TOOL)" install -Doptimize=Debug --prefix "$(PREFIX)"

# Optimized release build using the C backend (Linux FastC workaround)
release: $(BUILD_TOOL)
	WITTY_BACKEND=c VEXE="$(V_BIN)" "$(BUILD_TOOL)" install -Doptimize=ReleaseFast -Dstrip=true --prefix "$(PREFIX)"

# Run the V test suite via tools/build (optional: TEST_FILTER=name)
test: $(BUILD_TOOL)
	VEXE="$(V_BIN)" "$(BUILD_TOOL)" test $(if $(TEST_FILTER),-Dtest-filter=$(TEST_FILTER),)

# Verify VT parser invariance across SIMD-enabled and -d no_simd builds
check-vt-invariance: $(BUILD_TOOL)
	@snap=$$(mktemp "$${TMPDIR:-/tmp}/witty_vt_snap.XXXXXX"); \
	trap 'rm -f "$$snap"' EXIT; \
	WITTY_VT_SNAPSHOT_FILE="write:$$snap" WITTY_TEST_ONLY="terminal/stream_chunk_invariance_test.v" VEXE="$(V_BIN)" "$(BUILD_TOOL)" test && \
	VFLAGS="$(VFLAGS) -d no_simd" WITTY_VT_SNAPSHOT_FILE="verify:$$snap" WITTY_TEST_ONLY="terminal/stream_chunk_invariance_test.v" VEXE="$(V_BIN)" "$(BUILD_TOOL)" test

# Type-check the Witty codebase using the C backend
check:
	"$(V)" run .github/scripts/install_ui.vsh
	"$(V)" -b c -path "$(CURDIR)|$(CURDIR)/.witty-build/ui-modules|@vlib|@vmodules" -d managed_native -d app_runtime_ui -d ui_custom_rendering -check .

# Build internal benchmark binaries (witty-bench, witty-gen); pass BENCH_ARGS to run
bench: $(BUILD_TOOL)
	WITTY_BACKEND=c VEXE="$(V_BIN)" "$(BUILD_TOOL)" install -Doptimize=ReleaseFast -Demit-bench -Demit-exe=false --prefix "$(PREFIX)"
	@if [ -n "$(BENCH_ARGS)" ]; then \
		"$(PREFIX)/bin/witty-bench" $(BENCH_ARGS); \
	else \
		printf 'Built %s/bin/witty-bench and %s/bin/witty-gen. Pass BENCH_ARGS=... to execute.\n' "$(PREFIX)" "$(PREFIX)"; \
	fi

# Two-pass LTO + PGO release build (set WITTY_PGO_CC=gcc for GCC PGO)
pgo: $(BUILD_TOOL)
	WITTY_BACKEND=c VEXE="$(V_BIN)" WITTY_PGO_CC="$(WITTY_PGO_CC)" "$(BUILD_TOOL)" pgo -Doptimize=ReleaseFast -Dcc="$(WITTY_PGO_CC)" --prefix "$(PREFIX)"

# Two-pass GCC -O3 + -flto=auto + PGO release build
pgo-gcc: $(BUILD_TOOL)
	WITTY_BACKEND=c VEXE="$(V_BIN)" WITTY_PGO_CC=gcc "$(BUILD_TOOL)" pgo -Doptimize=ReleaseFast -Dcc=gcc -Dlto=full --prefix "$(PREFIX)"

# Two-pass LTO + PGO benchmark build (honors WITTY_PGO_CC=clang|gcc); pass BENCH_ARGS to run
pgo-bench: $(BUILD_TOOL)
	WITTY_BACKEND=c VEXE="$(V_BIN)" WITTY_PGO_CC="$(WITTY_PGO_CC)" "$(BUILD_TOOL)" pgo -Doptimize=ReleaseFast -Dcc="$(WITTY_PGO_CC)" -Demit-bench -Demit-exe=false --prefix "$(PREFIX)"
	@if [ -n "$(BENCH_ARGS)" ]; then \
		"$(PREFIX)/bin/witty-bench" $(BENCH_ARGS); \
	else \
		printf 'Built PGO (%s) %s/bin/witty-bench and %s/bin/witty-gen. Pass BENCH_ARGS=... to execute.\n' "$(WITTY_PGO_CC)" "$(PREFIX)" "$(PREFIX)"; \
	fi

# Fast incremental native macOS debug build via FastC
fastc: $(BUILD_TOOL)
	VEXE="$(V_BIN)" FASTC="$(FASTC)" "$(BUILD_TOOL)" fastc

# Build and install for Vinix
vinix:
	"$(V)" -b c -path "$(CURDIR)|@vlib|@vmodules" run tools/build install "-Dtarget=$(VINIX_TARGET)" --prefix "$(VINIX_PREFIX)"

# Verify Vinix build configuration
check-vinix:
	"$(V)" -b c -path "$(CURDIR)|@vlib|@vmodules" run tools/build check-vinix "-Dtarget=$(VINIX_TARGET)"

# Compatibility target for older build instructions.
patch-v:
	@bash .github/scripts/patch-v.sh

# Remove build caches and generated tool artifacts
clean:
	rm -rf .witty-build v-out tools/*/*.c

# Diagnose toolchain, system libraries, graphics backends, version sync, and upstream V status
doctor:
	@set -eu; \
	status=0; \
	os_name=$$(uname -s); \
	printf '== Witty Toolchain Doctor ==\n'; \
	if [ -n "$(V_BIN)" ] && "$(V_BIN)" version >/dev/null 2>&1; then \
		printf '[ok] V compiler: %s (%s)\n' "$$("$(V_BIN)" version)" "$(V_BIN)"; \
	else \
		printf '[FAIL] V compiler not found: %s\n' "$(V)"; \
		status=1; \
	fi; \
	cc_found=0; \
	for tool in clang clang++ gcc g++; do \
		if command -v "$$tool" >/dev/null 2>&1; then \
			ver=$$("$$tool" --version 2>/dev/null | head -n 1); \
			printf '[ok] %s: %s\n' "$$tool" "$$ver"; \
			cc_found=1; \
		else \
			printf '[info] %s: not found\n' "$$tool"; \
		fi; \
	done; \
	if [ "$$cc_found" -eq 0 ]; then \
		printf '[FAIL] No C/C++ compiler (clang/gcc) found\n'; \
		status=1; \
	fi; \
	if command -v pkg-config >/dev/null 2>&1; then \
		printf '[ok] pkg-config: %s\n' "$$(pkg-config --version)"; \
		for pkg in freetype2 harfbuzz fontconfig libpng zlib oniguruma; do \
			if pkg-config --exists "$$pkg" 2>/dev/null; then \
				printf '[ok] pkg-config %s: %s\n' "$$pkg" "$$(pkg-config --modversion "$$pkg" 2>/dev/null || echo present)"; \
			else \
				printf '[info] pkg-config %s: missing (bundled fallback)\n' "$$pkg"; \
			fi; \
		done; \
	else \
		printf '[WARN] pkg-config not found\n'; \
	fi; \
	if [ "$$os_name" = "Darwin" ]; then \
		if command -v xcrun >/dev/null 2>&1 && xcrun -f metal >/dev/null 2>&1; then \
			printf '[ok] Metal toolchain: %s\n' "$$(xcrun -f metal)"; \
		else \
			printf '[FAIL] Metal toolchain (xcrun -f metal) unavailable\n'; \
			status=1; \
		fi; \
		if command -v xcrun >/dev/null 2>&1 && xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1; then \
			printf '[ok] macOS SDK: %s\n' "$$(xcrun --sdk macosx --show-sdk-path)"; \
		else \
			printf '[FAIL] macOS SDK unavailable\n'; \
			status=1; \
		fi; \
	else \
		gl_ok=0; \
		if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists gl 2>/dev/null; then \
			printf '[ok] OpenGL pkg-config (gl): %s\n' "$$(pkg-config --modversion gl 2>/dev/null || echo present)"; \
			gl_ok=1; \
		elif [ -f /usr/include/GL/gl.h ] || [ -f /usr/include/GL/glcorearb.h ]; then \
			printf '[ok] OpenGL headers found in /usr/include/GL\n'; \
			gl_ok=1; \
		fi; \
		if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists egl 2>/dev/null; then \
			printf '[ok] EGL pkg-config (egl): %s\n' "$$(pkg-config --modversion egl 2>/dev/null || echo present)"; \
		fi; \
		if [ "$$gl_ok" -eq 0 ]; then \
			printf '[WARN] OpenGL development package (gl) not detected\n'; \
		fi; \
	fi; \
	if [ ! -f VERSION ]; then \
		printf '[FAIL] VERSION file missing at repo root\n'; \
		status=1; \
	elif [ ! -f v.mod ]; then \
		printf '[FAIL] v.mod missing at repo root\n'; \
		status=1; \
	else \
		ver_file=$$(tr -d '[:space:]' < VERSION); \
		vmod_ver=$$(sed -n "s/^[[:space:]]*version:[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" v.mod | head -n 1); \
		if [ -z "$$ver_file" ] || [ "$$ver_file" != "$$vmod_ver" ]; then \
			printf '[FAIL] Version mismatch: VERSION=%s vs v.mod=%s\n' "$$ver_file" "$$vmod_ver"; \
			status=1; \
		else \
			printf '[ok] Version sync: VERSION=%s == v.mod=%s\n' "$$ver_file" "$$vmod_ver"; \
		fi; \
	fi; \
	if [ -n "$(V_BIN)" ]; then \
		ui_path=""; \
		if [ -f "$(CURDIR)/.witty-build/ui-modules/ui/.witty-ui" ]; then \
			ui_path="|$(CURDIR)/.witty-build/ui-modules"; \
		fi; \
		if check_out=$$("$(V_BIN)" -b c -path "$(CURDIR)$$ui_path|@vlib|@vmodules" -d managed_native -d app_runtime_ui -d ui_custom_rendering -check . 2>&1); then \
			printf '[ok] Upstream V -check .: passed\n'; \
		else \
			err_count=$$(printf '%s\n' "$$check_out" | grep -c 'error:' || true); \
			printf '[WARN] Upstream V -check .: failed (%s error lines; see make check)\n' "$$err_count"; \
		fi; \
	fi; \
	exit "$$status"

# Print available targets
help:
	@printf 'Witty Makefile targets:\n'
	@printf '  install      Build and install Witty into PREFIX (default: %s)\n' "$(PREFIX)"
	@printf '  debug        Build and install a Debug build\n'
	@printf '  release      Build and install a stripped ReleaseFast C-backend build\n'
	@printf '  test         Run the test suite (optional: TEST_FILTER=name)\n'
	@printf '  check        Run V type checking against the repo\n'
	@printf '  bench        Build benchmark tools (pass BENCH_ARGS=... to run)\n'
	@printf '  pgo          Two-pass LTO + PGO release build (WITTY_PGO_CC=clang|gcc)\n'
	@printf '  pgo-gcc      Two-pass GCC -O3 + -flto=auto + PGO release build\n'
	@printf '  pgo-bench    Two-pass LTO + PGO build of benchmark tools\n'
	@printf '  fastc        Fast incremental native macOS debug build\n'
	@printf '  vinix        Build and install for Vinix (%s)\n' "$(VINIX_TARGET)"
	@printf '  check-vinix  Verify Vinix build configuration\n'
	@printf '  patch-v      Compatibility target (no V patches required)\n'
	@printf '  clean        Remove .witty-build, v-out, and generated tool C files\n'
	@printf '  doctor       Check V, C/C++ toolchain, pkg-config, OpenGL/Metal, and VERSION sync\n'

# The build tool is compiled once and rebuilt when the compiler, this Makefile, or a file
# it was compiled from changes; V's -dump-files lists the sources for the dependency file.
# Embedded data files are not listed, so build_assets/native is named explicitly, as are the
# tool's own modules, so that a new source file is noticed too.
$(BUILD_TOOL): Makefile $(V_BIN) $(wildcard build_assets/native/*.json tools/build/*.v build_support/*.v buildcfg/*.v)
	@mkdir -p "$(@D)"
	"$(V)" -b c -path "$(CURDIR)|@vlib|@vmodules" -dump-files "$@.files" -o "$@" tools/build
	@{ printf '%s:' '$@'; sed 's/ /\\ /g; s/^/ /' "$@.files" | tr -d '\n'; printf '\n'; \
		sed 's/ /\\ /g; s/$$/:/' "$@.files"; } > "$@.d"
	@rm -f "$@.files"

-include $(BUILD_TOOL).d
