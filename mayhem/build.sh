#!/usr/bin/env bash
#
# mayhem/build.sh — build q3vm's fuzz harness (+ standalone reproducer) and the project's OWN
# upstream test suite. q3vm is a self-contained C89 project (single-file VM in src/vm/vm.c plus a
# bundled LCC C compiler + q3asm assembler); everything builds offline from the checkout, so the
# air-gapped re-run (docker run --network none bash mayhem/build.sh) resolves nothing from the net.
set -euo pipefail

# clang rejects an empty SOURCE_DATE_EPOCH — unset rather than pass "".
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# Build contract from the base image (override-able). SANITIZER_FLAGS uses `=` so an explicit empty
# value (the sanitizer off-switch) is honored; DEBUG_FLAGS carries DWARF<4 independently.
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
# SanitizerCoverage for the VM object so libFuzzer is coverage-guided on vm.c itself (ASan/UBSan
# alone add NO coverage). -fsanitize=fuzzer-no-link instruments without pulling in the libFuzzer
# main, so vm.o links into BOTH the fuzzer (with the engine) and the standalone reproducer (without).
: "${FUZZ_COV:=-fsanitize=fuzzer-no-link}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE STANDALONE_FUZZ_MAIN FUZZ_COV MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
VMSRC="$SRC/src/vm"

# ---------------------------------------------------------------------------
# 1) Compile the VM (src/vm/vm.c — the FUZZED CODE) INSTRUMENTED: ASan+UBSan + fuzzer coverage +
#    DWARF<4. $DEBUG_FLAGS comes AFTER $SANITIZER_FLAGS so its -gdwarf-3 wins over the base's -g.
# ---------------------------------------------------------------------------
$CC $SANITIZER_FLAGS $FUZZ_COV $DEBUG_FLAGS -std=c99 -I"$VMSRC" \
    -c "$VMSRC/vm.c" -o /tmp/vm.o

# ---------------------------------------------------------------------------
# 2) Link the harness TWICE: with the libFuzzer engine (→ /mayhem/fuzz_q3vm) and with the
#    standalone run-once driver (→ /mayhem/fuzz_q3vm-standalone; no libFuzzer runtime). Both
#    respect $SANITIZER_FLAGS + $DEBUG_FLAGS. -lm for the VM's float ops.
# ---------------------------------------------------------------------------
$CC $SANITIZER_FLAGS $FUZZ_COV $DEBUG_FLAGS -std=c99 -I"$VMSRC" $LIB_FUZZING_ENGINE \
    "$SRC/mayhem/fuzz_q3vm.c" /tmp/vm.o -o /mayhem/fuzz_q3vm -lm

$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o /tmp/standalone_main.o
$CC $SANITIZER_FLAGS $FUZZ_COV $DEBUG_FLAGS -std=c99 -I"$VMSRC" \
    "$SRC/mayhem/fuzz_q3vm.c" /tmp/vm.o /tmp/standalone_main.o -o /mayhem/fuzz_q3vm-standalone -lm

# ---------------------------------------------------------------------------
# 3) Build the project's OWN upstream test suite with the project's NORMAL flags/compiler (gcc, a
#    clean build independent of the sanitized fuzz build) so mayhem/test.sh only RUNS it. Built in
#    dependency order via explicit sub-invocations: first the tools (q3vm interpreter, q3asm
#    assembler, bundled LCC compiler), then the LCC+q3asm-produced bytecode images
#    (example/bytecode.qvm + test/test.qvm), then the q3vm_test unit runner. We do NOT override
#    CFLAGS here: this project's Makefiles build their flag sets with `+=`, so a command-line CFLAGS
#    override would wipe the required flags (and break the LCC bytecode path). Coverage is left off.
# ---------------------------------------------------------------------------
make -j"$MAYHEM_JOBS" q3vm q3asm lcc
make -j"$MAYHEM_JOBS" example/bytecode.qvm test/test.qvm
make -C test/q3vm_test -j"$MAYHEM_JOBS"

echo "[build] done:"
ls -l /mayhem/fuzz_q3vm /mayhem/fuzz_q3vm-standalone
ls -l "$SRC/q3vm" "$SRC/example/bytecode.qvm" "$SRC/test/test.qvm" "$SRC/test/q3vm_test/q3vm_test"
