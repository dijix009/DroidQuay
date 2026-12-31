// Linked only into the offline test executable. No USB library required.
#include "ReadBridge.h"
#include <string.h>

int open_mtp(void) { return 0; }
int vendor_id(void) { return 0x04e8; }
void disconnect_usb(void) {}
uint64_t storage_capacity(void) { return 1ULL << 36; }
uint64_t storage_free(void) { return 1ULL << 35; }

int children(uint32_t storage, uint32_t parent,
             void (*emit)(const char *, uint32_t, uint32_t, int, uint64_t, int64_t)) {
    if (!storage) emit("Internal", 1, UINT32_MAX, 1, 0, 0);
    else if (parent == UINT32_MAX) emit("café.bin", 1, 42, 0, (1ULL << 32) + 71, 0);
    else return -1;
    return 0;
}

int chunk(uint32_t id, uint64_t offset, uint32_t count, unsigned char *out) {
    if (id != 42 || count > 1048576) return -1;
    memset(out, offset >> 32, count);
    return (int)count;
}
