#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# RUN the suites build.sh compiled (`cargo test --no-run`), the same ones upstream's ci.yml runs:
# known-answer encodings, error positions and specification validation in lib/v3, lib, lib/macro(+internal),
# the CLI's unit tests, the fuzz crate's own tests, and bin/test.sh (golden stdout/stderr/exit-code CLI cases).
unset RUSTFLAGS
passed=0; failed=0; skipped=0; ran=0
tally() { # reads cargo's "test result: ok. N passed; F failed; I ignored" lines on stdin
  while read -r p f i; do
    passed=$((passed + p)); failed=$((failed + f)); skipped=$((skipped + i)); ran=$((ran + 1))
  done < <(sed -n 's/^test result: [a-z]*\. \([0-9]*\) passed; \([0-9]*\) failed; \([0-9]*\) ignored.*/\1 \2 \3/p')
}
for spec in lib/v3: lib: lib/macro/internal: lib/macro: bin: lib/fuzz:--lib; do
  crate=${spec%%:*}; args=${spec#*:}
  out=$(cd "$SRC/$crate" && cargo test $args 2>&1); rc=$?
  echo "$out"
  tally <<<"$out"
  [ "$rc" -eq 0 ] || failed=$((failed + 1))
done
# bin/test.sh: one green (ESC[32m) or red (ESC[1;31m) number per golden CLI case.
out=$(cd "$SRC/bin" && ./test.sh 2>&1); rc=$?
echo "$out"
cases_ok=$(printf '%s' "$out" | grep -o $'\033\\[32m[0-9]*' | wc -l)
cases_bad=$(printf '%s' "$out" | grep -o $'\033\\[1;31m[0-9]*' | wc -l)
passed=$((passed + cases_ok)); failed=$((failed + cases_bad)); ran=$((ran + 1))
{ [ "$rc" -eq 0 ] && [ "$cases_ok" -gt 0 ]; } || [ "$cases_bad" -gt 0 ] || failed=$((failed + 1))
# No result lines (e.g. cargo neutered or missing) must not look like a pass.
if [ "$ran" -eq 0 ] || [ "$passed" -eq 0 ]; then failed=$((failed + 1)); fi
emit_ctrf "cargo-test" "$passed" "$failed" "$skipped"
