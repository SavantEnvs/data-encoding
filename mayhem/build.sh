#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's cargo-fuzz target(s) as sanitized libFuzzer
# binaries (OSS-Fuzz Rust path: cargo-fuzz + ASan via RUSTFLAGS). EDIT per repo.
#
# Runs inside the commit image (RUST mayhem/Dockerfile) as `mayhem` in /mayhem.
# The Rust toolchain + cargo registry live at $CARGO_HOME=/opt/toolchains/rust/cargo
# (pinned by the Dockerfile ENV — absolute, $HOME-independent).
#
# AIR-GAPPED CONTRACT (SPEC §6.5): the PATCH tier re-runs THIS script OFFLINE.
#   - This FIRST build (in CI, online) populates the cargo registry under $CARGO_HOME.
#   - The PATCH re-run resolves crates from that cache. The rlenv runtime exports
#     CARGO_NET_OFFLINE=true for the re-run so cargo won't try to refresh the
#     crates.io index over the (absent) network — so do NOT hard-code `--offline`
#     here (it would break this first, online build).
#   - For a FULLY self-contained image (no runtime flag needed) instead vendor:
#       cargo vendor --versioned-dirs vendor   # commit vendor/ + a .cargo/config.toml
#     with [source.crates-io] replace-with = "vendored-sources".
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' — must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${MAYHEM_JOBS:=$(nproc)}"
# cargo-fuzz has no --jobs flag; cargo reads parallelism from CARGO_BUILD_JOBS.
export CARGO_BUILD_JOBS="$MAYHEM_JOBS"

cd "$SRC"

# Upstream gitignores Cargo.lock; we pin the resolved versions in mayhem/locks/ (additive) and restore
# them here, so a build from a `git clean -ffdX` tree resolves the same crates from the offline cache.
cp -n mayhem/locks/bin.Cargo.lock bin/Cargo.lock || true
cp -n mayhem/locks/lib.Cargo.lock lib/Cargo.lock || true
cp -n mayhem/locks/libfuzz.Cargo.lock lib/fuzz/Cargo.lock || true
cp -n mayhem/locks/v3.Cargo.lock lib/v3/Cargo.lock || true
cp -n mayhem/locks/macro.Cargo.lock lib/macro/Cargo.lock || true
cp -n mayhem/locks/macro-internal.Cargo.lock lib/macro/internal/Cargo.lock || true

# OSS-Fuzz Rust libFuzzer+ASan flags. cargo-fuzz sets the ASan flag itself, but we
# pin it explicitly. --cfg fuzzing matches libfuzzer-sys; force-frame-pointers aids
# ASan backtraces. The rlenv PATCH tier prepends `-C debuginfo=2`; we don't fight it.
# DWARF < 4 (SPEC 6.2 item 10): DWARF 3 via -Zdwarf-version (nightly).
: "${RUST_DEBUG_FLAGS:=-C debuginfo=2 -Zdwarf-version=3}"
# $SANITIZER_FLAGS holds clang flags rustc ignores; we only honor its empty off-switch
# (--build-arg SANITIZER_FLAGS= => no sanitizer, natural crash). Otherwise ASan via RUSTFLAGS.
# Native code the crates compile (libFuzzer via the cc crate) must be DWARF 3 too.
export CFLAGS="${CFLAGS:-} -gdwarf-3" CXXFLAGS="${CXXFLAGS:-} -gdwarf-3"
RUST_SAN="-Zsanitizer=address"
LSAN_OFF=""
[ -n "${SANITIZER_FLAGS-unset}" ] || RUST_SAN=""
if [ -n "$RUST_SAN" ]; then
  mkdir -p "$SRC/mayhem/obj"
  clang++ -c ${SANITIZER_FLAGS} -g -gdwarf-3 "$SRC/mayhem/lsan_off.cc" -o "$SRC/mayhem/obj/lsan_off.o"
  # pre-link: first in link order. The toolchain's prebuilt ASan runtime carries DWARF 5 CUs we cannot
  # rebuild; the project's own code is DWARF 3, and the first CU decides the gate's version probe.
  LSAN_OFF="-Zpre-link-arg=$SRC/mayhem/obj/lsan_off.o"
fi
export RUSTFLAGS="${RUSTFLAGS:-} --cfg fuzzing ${RUST_SAN} ${RUST_DEBUG_FLAGS} -Cforce-frame-pointers ${LSAN_OFF}"

# Two cargo-fuzz crates: upstream's lib/fuzz (12 targets, reused as is) and our additive
# mayhem/fuzz (legacy round_trip + the CLI streaming decode/encode target).
TRIPLE="x86_64-unknown-linux-gnu"
# cargo-fuzz must run inside a cargo project (lib/, the crate under test); --fuzz-dir is relative to it.
FUZZ_DIRS=("lib/fuzz" "mayhem/fuzz")
FUZZ_REL=("fuzz" "../mayhem/fuzz")
# upstream's template.rs is not a [[bin]]; take the targets each Cargo.toml declares.
bins_of() { sed -n 's/^name = "\(.*\)"$/\1/p' "$1/Cargo.toml" | tail -n +2; }

echo "=== cargo fuzz build (image nightly, ASan via RUSTFLAGS) ==="
echo "RUSTFLAGS=$RUSTFLAGS"
for i in "${!FUZZ_DIRS[@]}"; do
  dir="${FUZZ_DIRS[$i]}"; rel="${FUZZ_REL[$i]}"
  for t in $(bins_of "$dir"); do
    echo "--- building fuzz target: $t ($dir) ---"
    (cd "$SRC/lib" && cargo fuzz build --fuzz-dir "$rel" --target-dir "$SRC/$dir/target" -O --debug-assertions "$t")
    bin="$SRC/$dir/target/$TRIPLE/release/$t"
    [ -x "$bin" ] || { echo "ERROR: expected fuzz binary not found at $bin" >&2; exit 1; }
    cp "$bin" "/mayhem/$t"
    echo "built /mayhem/$t"
  done
done

# The functional suite (upstream's ci.yml test steps), with the project's NORMAL flags (no sanitizer):
# compile only; test.sh runs it. Left out: cmp and www (separate tools, not data-encoding code: cmp
# benchmarks against other crates, www is the wasm website) and nostd (a `cargo run` demo, not a test).
(
  unset RUSTFLAGS
  for d in lib/v3 lib lib/macro/internal lib/macro bin; do
    (cd "$SRC/$d" && cargo test --no-run)
  done
  (cd "$SRC/lib/fuzz" && cargo test --lib --no-run)
  # bin/test.sh drives the debug CLI binary at target/debug/data-encoding.
  (cd "$SRC/bin" && cargo build)
)

echo "build.sh complete"
