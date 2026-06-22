#!/usr/bin/env bats

setup() {
    SUW_BIN="${SUW_BIN:-./bin/x86-64/ShakeUpWrap}"
    TEST_TMPDIR="$(mktemp -d "${BATS_TMPDIR:-/tmp}/suw-large.XXXXXX")"

    # Must mirror the on-disk format constants in src/suw.h:
    # SUW_CHUNK_SIZE = 4 MiB, SUW_SALT_SIZE = 32, SUW_TAGLEN = 64.
    CHUNK_SIZE=$((4 * 1024 * 1024))
    SALT_SIZE=32
    TAGLEN=64
    MB=$((1024 * 1024))

    if [[ ! -x "$SUW_BIN" ]]; then
        echo "ShakeUpWrap binary not found or not executable: $SUW_BIN" >&2
        return 1
    fi
}

teardown() {
    rm -rf "$TEST_TMPDIR"
}

make_file() {
    local path="$1"
    local size="$2"

    rm -f "$path"

    local full_mb=$((size / MB))
    local rem=$((size % MB))

    if (( full_mb > 0 )); then
        dd if=/dev/urandom of="$path" bs="$MB" count="$full_mb" status=none
    else
        : > "$path"
    fi

    if (( rem > 0 )); then
        dd if=/dev/urandom of="$path" bs=1 count="$rem" oflag=append conv=notrunc status=none
    fi

    [[ "$(stat -c '%s' "$path")" -eq "$size" ]]
}

roundtrip_file() {
    local name="$1"
    local size="$2"

    local pt="$TEST_TMPDIR/$name.pt"
    local key="$TEST_TMPDIR/$name.key"
    local ct="$TEST_TMPDIR/$name.suw"
    local out="$TEST_TMPDIR/$name.out"

    make_file "$pt" "$size"

    run "$SUW_BIN" -e -k "$key" -o "$ct" < "$pt"
    [ "$status" -eq 0 ]

    [ -f "$key" ]
    [ "$(stat -c '%s' "$key")" -eq 64 ]

    run "$SUW_BIN" -d -k "$key" -o "$out" < "$ct"
    [ "$status" -eq 0 ]

    cmp "$pt" "$out"
}

@test "roundtrip chunk minus one byte" {
    roundtrip_file "chunk_minus_1_byte" $((CHUNK_SIZE - 1))
}

@test "roundtrip chunk minus one MiB" {
    roundtrip_file "chunk_minus_1_mib" $((CHUNK_SIZE - MB))
}

@test "roundtrip exact chunk" {
    roundtrip_file "chunk_exact" "$CHUNK_SIZE"
}

@test "roundtrip chunk plus one byte" {
    roundtrip_file "chunk_plus_1_byte" $((CHUNK_SIZE + 1))
}

@test "roundtrip chunk plus one MiB" {
    roundtrip_file "chunk_plus_1_mib" $((CHUNK_SIZE + MB))
}

@test "roundtrip two chunks minus one byte" {
    roundtrip_file "two_chunks_minus_1_byte" $((2 * CHUNK_SIZE - 1))
}

@test "roundtrip two exact chunks" {
    roundtrip_file "two_chunks_exact" $((2 * CHUNK_SIZE))
}

@test "roundtrip two chunks plus one byte" {
    roundtrip_file "two_chunks_plus_1_byte" $((2 * CHUNK_SIZE + 1))
}

@test "roundtrip many chunks plus partial" {
    # Exercises the parallel pipeline with more chunks than typical core counts
    # and a final partial chunk.
    roundtrip_file "many_chunks_partial" $((5 * CHUNK_SIZE + MB))
}

@test "truncated exact-chunk ciphertext is rejected and -o output is not left behind" {
    local pt="$TEST_TMPDIR/pt"
    local key="$TEST_TMPDIR/key"
    local ct="$TEST_TMPDIR/ct"
    local bad="$TEST_TMPDIR/bad"
    local out="$TEST_TMPDIR/out"

    make_file "$pt" "$CHUNK_SIZE"

    run "$SUW_BIN" -e -k "$key" -o "$ct" < "$pt"
    [ "$status" -eq 0 ]

    local ct_size
    ct_size="$(stat -c '%s' "$ct")"
    head -c $((ct_size - 1)) "$ct" > "$bad"

    run "$SUW_BIN" -d -k "$key" -o "$out" < "$bad"
    [ "$status" -ne 0 ]
    [ ! -e "$out" ]
}

@test "modified exact-chunk ciphertext is rejected and -o output is not left behind" {
    local pt="$TEST_TMPDIR/pt"
    local key="$TEST_TMPDIR/key"
    local ct="$TEST_TMPDIR/ct"
    local bad="$TEST_TMPDIR/bad"
    local out="$TEST_TMPDIR/out"

    make_file "$pt" "$CHUNK_SIZE"

    run "$SUW_BIN" -e -k "$key" -o "$ct" < "$pt"
    [ "$status" -eq 0 ]

    cp "$ct" "$bad"

    local ct_size
    ct_size="$(stat -c '%s' "$bad")"
    local offset=$((ct_size / 2))

    printf '\x00' | dd of="$bad" bs=1 seek="$offset" count=1 conv=notrunc status=none

    run "$SUW_BIN" -d -k "$key" -o "$out" < "$bad"
    [ "$status" -ne 0 ]
    [ ! -e "$out" ]
}

@test "removing the final chunk from two-chunk ciphertext is rejected" {
    local pt="$TEST_TMPDIR/pt"
    local key="$TEST_TMPDIR/key"
    local ct="$TEST_TMPDIR/ct"
    local bad="$TEST_TMPDIR/bad"
    local out="$TEST_TMPDIR/out"

    make_file "$pt" $((2 * CHUNK_SIZE))

    run "$SUW_BIN" -e -k "$key" -o "$ct" < "$pt"
    [ "$status" -eq 0 ]

    # The file layout is: [salt header][chunk 0][chunk 1]...
    # The salt header is SALT_SIZE bytes; an exact two-chunk plaintext emits two
    # full encrypted chunks of CHUNK_SIZE + TAGLEN, the second one final. Keep
    # only the salt plus the first chunk: the decryptor will treat that chunk as
    # final, but it was authenticated as non-final (and bound to index 0), so
    # authentication must fail.
    local enc_first=$((SALT_SIZE + CHUNK_SIZE + TAGLEN))
    head -c "$enc_first" "$ct" > "$bad"

    run "$SUW_BIN" -d -k "$key" -o "$out" < "$bad"
    [ "$status" -ne 0 ]
    [ ! -e "$out" ]
}

@test "reordering chunks in two-chunk ciphertext is rejected" {
    local pt="$TEST_TMPDIR/pt"
    local key="$TEST_TMPDIR/key"
    local ct="$TEST_TMPDIR/ct"
    local bad="$TEST_TMPDIR/bad"
    local out="$TEST_TMPDIR/out"

    make_file "$pt" $((2 * CHUNK_SIZE))

    run "$SUW_BIN" -e -k "$key" -o "$ct" < "$pt"
    [ "$status" -eq 0 ]

    # Layout: [salt][chunk 0][chunk 1], each chunk CHUNK_SIZE + TAGLEN. Swap the
    # two chunk bodies while keeping the salt header. Each chunk's AAD binds its
    # index and final flag, so a swap must fail authentication.
    local enc=$((CHUNK_SIZE + TAGLEN))
    dd if="$ct" of="$bad" bs=1 count="$SALT_SIZE" status=none
    dd if="$ct" bs=1 skip=$((SALT_SIZE + enc)) count="$enc" status=none >> "$bad"
    dd if="$ct" bs=1 skip="$SALT_SIZE" count="$enc" status=none >> "$bad"

    [ "$(stat -c '%s' "$bad")" -eq "$(stat -c '%s' "$ct")" ]

    run "$SUW_BIN" -d -k "$key" -o "$out" < "$bad"
    [ "$status" -ne 0 ]
    [ ! -e "$out" ]
}

@test "splicing a chunk from another file is rejected" {
    local pt="$TEST_TMPDIR/pt"
    local key1="$TEST_TMPDIR/key1"
    local key2="$TEST_TMPDIR/key2"
    local ct1="$TEST_TMPDIR/ct1"
    local ct2="$TEST_TMPDIR/ct2"
    local bad="$TEST_TMPDIR/bad"
    local out="$TEST_TMPDIR/out"

    make_file "$pt" "$MB"

    run "$SUW_BIN" -e -k "$key1" -o "$ct1" < "$pt"
    [ "$status" -eq 0 ]
    run "$SUW_BIN" -e -k "$key2" -o "$ct2" < "$pt"
    [ "$status" -eq 0 ]

    # Take the salt header from file 2 but the chunk body from file 1. The salt
    # is bound into every chunk's AAD, so the chunk no longer authenticates
    # under the spliced header even though its own key is used.
    dd if="$ct2" of="$bad" bs=1 count="$SALT_SIZE" status=none
    dd if="$ct1" bs=1 skip="$SALT_SIZE" status=none >> "$bad"

    run "$SUW_BIN" -d -k "$key1" -o "$out" < "$bad"
    [ "$status" -ne 0 ]
    [ ! -e "$out" ]
}

@test "tampering with the salt header is rejected" {
    local pt="$TEST_TMPDIR/pt"
    local key="$TEST_TMPDIR/key"
    local ct="$TEST_TMPDIR/ct"
    local bad="$TEST_TMPDIR/bad"
    local out="$TEST_TMPDIR/out"

    make_file "$pt" "$MB"

    run "$SUW_BIN" -e -k "$key" -o "$ct" < "$pt"
    [ "$status" -eq 0 ]

    cp "$ct" "$bad"
    # Flip a byte inside the salt header; the salt is authenticated via the AAD.
    printf '\xff' | dd of="$bad" bs=1 seek=0 count=1 conv=notrunc status=none

    run "$SUW_BIN" -d -k "$key" -o "$out" < "$bad"
    [ "$status" -ne 0 ]
    [ ! -e "$out" ]
}
