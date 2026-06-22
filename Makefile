# Standalone build for ShakeUpWrap.
#
# Links the XKCP ShakingUpAE primitive from the pinned git submodule. The XKCP
# static library is built on demand via its own make target; this Makefile then
# compiles the tool against the generated headers.

CC      ?= cc
CFLAGS  ?= -O2 -g0 -fomit-frame-pointer
CFLAGS  += -Wall -Wextra
LDFLAGS ?=

# This (io_uring) build streams plaintext through an asynchronous reader based
# on Linux io_uring, so it links liburing in addition to XKCP.
LDLIBS  ?= -luring

# XKCP source tree (override XKCP_DIR / XKCP_TARGET to use an existing build).
XKCP_DIR    ?= third_party/xkcp
XKCP_TARGET ?= x86-64

XKCP_LIBDIR  := $(XKCP_DIR)/bin/$(XKCP_TARGET)
XKCP_LIB     := $(XKCP_LIBDIR)/libXKCP.a
XKCP_HEADERS := $(XKCP_LIBDIR)/libXKCP.a.headers

BIN     := bin/ShakeUpWrap
SRCS    := src/ShakeUpWrap.c src/suw.c
OBJS    := $(SRCS:src/%.c=bin/%.o)

.PHONY: all clean test xkcp

all: $(BIN)

# Build the XKCP static library from the submodule if it is missing.
$(XKCP_LIB):
	@if [ ! -f "$(XKCP_DIR)/Makefile" ]; then \
		echo "XKCP submodule not initialised. Run:"; \
		echo "    git submodule update --init --recursive --depth 1"; \
		exit 1; \
	fi
	$(MAKE) -C $(XKCP_DIR) $(XKCP_TARGET)/libXKCP.a

xkcp: $(XKCP_LIB)

bin/%.o: src/%.c $(XKCP_LIB) | bin
	$(CC) $(CFLAGS) -I src -I $(XKCP_HEADERS) -c $< -o $@

$(BIN): $(OBJS) $(XKCP_LIB)
	$(CC) $(CFLAGS) $(OBJS) $(XKCP_LIB) $(LDFLAGS) $(LDLIBS) -o $@

bin:
	mkdir -p bin

# Run the bats conformance suite against the freshly built binary.
test: $(BIN)
	SUW_BIN="$(CURDIR)/$(BIN)" bats tests

clean:
	rm -rf bin
