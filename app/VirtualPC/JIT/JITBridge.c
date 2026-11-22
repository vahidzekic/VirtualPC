#include "JITBridge.h"
#include <mach/mach.h>
#include <sys/mman.h>

int JITMakeRWAlias(void *rx, size_t len, void **rwOut) {
    vm_address_t rw = 0;
    vm_prot_t cur = 0, max = 0;
    kern_return_t kr = vm_remap(mach_task_self(), &rw, len, 0, VM_FLAGS_ANYWHERE,
                                mach_task_self(), (vm_address_t)rx, FALSE,
                                &cur, &max, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS) return (int)kr;
    kr = vm_protect(mach_task_self(), rw, len, FALSE, VM_PROT_READ | VM_PROT_WRITE);
    if (kr != KERN_SUCCESS) {
        vm_deallocate(mach_task_self(), rw, len);
        return (int)kr;
    }
    *rwOut = (void *)rw;
    return 0;
}

int JITRegionLooksValid(void *rx, size_t len) {
    if (rx == NULL || ((uintptr_t)rx & 0x3FFF) != 0) return 0;
    vm_address_t addr = (vm_address_t)rx;
    vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    kern_return_t kr = vm_region_64(mach_task_self(), &addr, &size, VM_REGION_BASIC_INFO_64,
                                    (vm_region_info_t)&info, &count, &object);
    if (kr != KERN_SUCCESS || addr != (vm_address_t)rx || size < len) return 0;
    return (info.protection & VM_PROT_EXECUTE) != 0;
}
