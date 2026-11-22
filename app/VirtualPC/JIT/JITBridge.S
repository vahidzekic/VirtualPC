// Naked arm64 funkcije za StikDebug brk #0xf00d protokol. Debugger hvata brk, radi posao,
// postavlja x0 i pomera PC preko brk instrukcije.
#if defined(__arm64__)
    .text
    .p2align 2
    .globl _JIT26PrepareRegion
_JIT26PrepareRegion:
    mov x16, #1
    brk #0xf00d
    ret

    .p2align 2
    .globl _JIT26Detach
_JIT26Detach:
    mov x16, #0
    brk #0xf00d
    ret
#endif
