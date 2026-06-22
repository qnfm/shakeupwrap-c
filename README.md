# ShakeUpWrap (standalone C)

A small command-line encryption/decryption tool built on
[XKCP](https://github.com/XKCP/XKCP)'s ShakingUpAE (`SHAKE_Wrap`) primitive.

This is the standalone C version of XKCP's in-tree `util/ShakeUpWrap` utility:
the same source, packaged as its own project that consumes XKCP as a pinned git
submodule instead of living inside the XKCP tree.

It is a streaming filter:

* plaintext is read from `stdin` during encryption,
* ciphertext is read from `stdin` during decryption,
* output is written to `stdout` unless `-o` is given,
* a fresh 64-byte key is generated per encryption and stored in the file given
  by `-k` (it must not already exist); the same file is read back to decrypt.

Plaintext is processed in 4 MiB chunks; each chunk is authenticated with its
index and a final-chunk flag, so truncation, reordering and tampering are
detected. A fresh random salt is stored in a small per-file header and bound
into every chunk, so chunks cannot be spliced between files.

## Build

XKCP is vendored as a pinned git submodule and built automatically. Requires
`make`, a C compiler and `xsltproc` (XKCP's build system).

```sh
git clone <this repo>
cd shakeupwrap-c
git submodule update --init --recursive --depth 1   # fetch XKCP + XKCBuild
make
```

`make` builds `third_party/xkcp/bin/x86-64/libXKCP.a` from the submodule the
first time, then compiles and links the tool. The binary is `bin/ShakeUpWrap`.

Overrides:

* `XKCP_DIR` — use an existing XKCP checkout instead of the submodule.
* `XKCP_TARGET` — XKCP build target (default `x86-64`).
* `CC`, `CFLAGS`, `LDFLAGS` — standard toolchain overrides.

## Usage

```sh
ShakeUpWrap -e -k KEYFILE [-o OUTFILE] < plaintext
ShakeUpWrap -d -k KEYFILE [-o OUTFILE] < ciphertext
```

Example:

```sh
bin/ShakeUpWrap -e -k secret.key -o data.suw < data
bin/ShakeUpWrap -d -k secret.key -o data.out < data.suw
```

## Tests

`tests/` contains the `bats` conformance suite (roundtrips across chunk
boundaries, truncation/tamper rejection, CLI behaviour):

```sh
make test          # builds, then runs: SUW_BIN=bin/ShakeUpWrap bats tests
```

## Layout

```
Makefile            # builds libXKCP.a from the submodule, then the tool
src/suw.c, suw.h    # core encrypt/decrypt + key handling
src/ShakeUpWrap.c   # CLI entry point
tests/*.bats        # conformance tests
third_party/xkcp    # XKCP, pinned git submodule (the crypto)
```

See `README.upstream.md` for the original in-tree documentation.
