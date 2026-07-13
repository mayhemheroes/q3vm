#!/usr/bin/env bash
#
# mayhem/test.sh — RUN q3vm's OWN upstream test suite (built by build.sh) and emit CTRF.
#
# This is exactly what upstream's `make test` runs (see the top-level Makefile `test:` target):
#   1) ./q3vm example/bytecode.qvm            — runs a real LCC-compiled .qvm and prints
#                                               "Hello World! - fib(5) = 5" (known-answer output).
#   2) ./test/q3vm_test/q3vm_test test.qvm    — upstream's unit suite: exercises VM_Create/VM_Call
#                                               over nominal + malloc-fail + corrupted-bytecode
#                                               cases and asserts the nominal result == 333,
#                                               printing "All tests passed [x]" and exiting 0 only
#                                               then; a wrong VM result prints "Test suite failed"
#                                               and exits non-zero.
#
# Oracle is on the OUTPUT + exit status, not merely "didn't crash": a PATCH that neuters the VM to
# _exit(0) (or the gate's sabotage check) makes VM_Call return the wrong value, so q3vm_test fails
# its 333 assertion and the fib(5) marker never appears → this script fails. CTRF counts are the two
# upstream suites above. (The Makefile's other targets — valgrind/cppcheck/clangcheck/gcov — are
# static-analysis/tooling passes, not unit tests, and are intentionally not part of this oracle.)
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "$SRC"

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

Q3VM="$SRC/q3vm"
UNIT="$SRC/test/q3vm_test/q3vm_test"
TESTQVM="$SRC/test/test.qvm"
EXQVM="$SRC/example/bytecode.qvm"

passed=0; failed=0

# ---- Suite 1: run a real LCC-compiled program (known-answer output) ----
if [ ! -x "$Q3VM" ] || [ ! -f "$EXQVM" ]; then
  echo "q3vm binary or example/bytecode.qvm missing — build.sh did not build it" >&2
  emit_ctrf "q3vm" 0 1
  exit 1
fi
echo "=== running: q3vm example/bytecode.qvm ==="
ex_out="$("$Q3VM" "$EXQVM" 2>&1)"; ex_rc=$?
printf '%s\n' "$ex_out"
if [ "$ex_rc" -eq 0 ] && printf '%s' "$ex_out" | grep -q "fib(5) = 5"; then
  echo "[suite1] PASS"; passed=$((passed+1))
else
  echo "[suite1] FAIL (rc=$ex_rc, expected 'fib(5) = 5')"; failed=$((failed+1))
fi

# ---- Suite 2: upstream unit test (asserts VM result == 333) ----
if [ ! -x "$UNIT" ] || [ ! -f "$TESTQVM" ]; then
  echo "q3vm_test runner or test/test.qvm missing — build.sh did not build it" >&2
  emit_ctrf "q3vm" "$passed" $((failed+1))
  exit 1
fi
echo "=== running: q3vm_test test/test.qvm ==="
# q3vm_test resolves test.qvm relative to its CWD when given the path argument.
unit_out="$(cd "$SRC/test/q3vm_test" && "$UNIT" "$TESTQVM" 2>&1)"; unit_rc=$?
printf '%s\n' "$unit_out" | tail -20
if [ "$unit_rc" -eq 0 ] && printf '%s' "$unit_out" | grep -q "All tests passed"; then
  echo "[suite2] PASS"; passed=$((passed+1))
else
  echo "[suite2] FAIL (rc=$unit_rc, expected 'All tests passed')"; failed=$((failed+1))
fi

emit_ctrf "q3vm" "$passed" "$failed"
