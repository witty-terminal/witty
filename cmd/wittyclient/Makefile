CC ?= cc
CFLAGS ?= -std=c11 -O2 -Wall -Wextra -Werror -fno-asynchronous-unwind-tables
STRIP ?= strip

all: wittyclient

wittyclient: wittyclient.c
	$(CC) $(CFLAGS) -o $@ $<
	$(STRIP) $@ 2>/dev/null || true

clean:
	rm -f wittyclient

.PHONY: all clean
