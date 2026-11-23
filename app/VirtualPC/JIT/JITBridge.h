#ifndef JITBridge_h
#define JITBridge_h

#include <stddef.h>
#include <stdint.h>

/// StikDebug "universal" protokol (iOS 26+/TXM). Smeju se zvati SAMO kad je CS_DEBUGGED postavljen,
/// inače brk #0xf00d ruši aplikaciju (SIGTRAP).
/// x16 = 1: debugger alocira RX region dužine len (addr = NULL) i vraća adresu u x0.
void *JIT26PrepareRegion(void *addr, size_t len);
/// x16 = 0: debugger se odvaja.
void JIT26Detach(void);

/// Pravi RW alias RX regiona (vm_remap + vm_protect), za W^X: QEMU piše kroz RW, izvršava kroz RX.
/// Vraća 0 kad uspe.
int JITMakeRWAlias(void *rx, size_t len, void **rwOut);

/// Brza provera da adresa liči na pravi region (poravnata na 16 KB, ima PROT_EXEC).
int JITRegionLooksValid(void *rx, size_t len);

#endif
