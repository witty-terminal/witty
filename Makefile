V ?= v
VFLAGS ?= -cc clang
PREFIX ?= v-out
WITTY_PGO_CC ?= clang
VINIX_TARGET ?= aarch64-vinix
VINIX_PREFIX ?= v-out/$(VINIX_TARGET)

export V VFLAGS PREFIX TEST_FILTER BENCH_ARGS WITTY_PGO_CC FASTC VINIX_TARGET VINIX_PREFIX

TARGETS := install debug release test test-lib-vt check check-vt-invariance \
	bench pgo pgo-gcc pgo-bench fastc vinix check-vinix patch-v clean doctor \
	fmt fmt-check vet help

.PHONY: $(TARGETS)

$(TARGETS):
	@"$(V)" run make.vsh $@
