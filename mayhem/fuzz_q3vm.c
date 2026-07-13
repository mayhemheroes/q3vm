/* In-process libFuzzer harness for q3vm.
 *
 * The upstream Mayhem target was the standalone `q3vm @@` CLI: load a .qvm
 * bytecode image from a file, VM_Create() it (parse+validate the header, byte-
 * compile the code), then VM_Call() the interpreter loop. This harness drives
 * the exact same code path in-process over the fuzzer-provided buffer so the
 * loader AND the interpreter (src/vm/vm.c) are exercised with instrumentation,
 * without fork/exec per input. Target name stays `q3vm` (see Mayhemfile).
 *
 * The VM host contract (vm.h) requires the embedder to supply Com_Error,
 * Com_malloc and Com_free. q3vm's own test suite (test/q3vm_test/q3vm_test.c)
 * uses a Com_Error that simply RETURNS (it does not exit/longjmp): every
 * vm.c error site is written as `Com_Error(...); return -1;`, so a returning
 * Com_Error is the sanctioned, safe behaviour. We mirror that here.
 */
#include "vm.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* Host callback: the VM reports a fatal condition and then returns -1 at the
 * call site, so this must simply return (matching q3vm's test harness). */
void Com_Error(vmErrorCode_t level, const char* error)
{
    (void)level;
    (void)error;
}

void* Com_malloc(size_t size, vm_t* vm, vmMallocType_t type)
{
    (void)vm;
    (void)type;
    return malloc(size);
}

void Com_free(void* p, vm_t* vm, vmMallocType_t type)
{
    (void)vm;
    (void)type;
    free(p);
}

/* Minimal system-call trap for bytecode the interpreter may invoke. Returning
 * 0 is sufficient to keep the interpreter running over fuzzed programs. */
static intptr_t systemCalls(vm_t* vm, intptr_t* args)
{
    (void)vm;
    (void)args;
    return 0;
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
    /* VM_Create takes an int length; keep inputs within a sane bound. */
    if (size < 4 || size > (8u * 1024u * 1024u))
    {
        return 0;
    }

    /* The VM keeps a pointer to the image for the lifetime of the vm, so the
     * buffer must outlive VM_Call and only be freed after VM_Free. */
    uint8_t* image = (uint8_t*)malloc(size);
    if (!image)
    {
        return 0;
    }
    memcpy(image, data, size);

    vm_t vm;
    memset(&vm, 0, sizeof(vm)); /* zero-init so VM_Free is safe even if create fails */

    if (VM_Create(&vm, "fuzz", image, (int)size, systemCalls) == 0)
    {
        VM_Call(&vm, 0);
    }

    VM_Free(&vm);
    free(image);
    return 0;
}
