#include "FuseBridge.h"
#include <assert.h>
#include <string.h>
static int uploaded;
static int created;
int open_mtp(void) { return 0; }
int vendor_id(void) { return 0x04e8; }
void disconnect_usb(void) {}
uint64_t storage_capacity(void) { return 1000000; }
uint64_t storage_free(void) { return 900000; }
int children(uint32_t storage, uint32_t parent,
             void (*emit)(const char *, uint32_t, uint32_t, int, uint64_t, int64_t)) {
    switch (parent) {
        case 0: emit("Internal",1,1,1,0,0); break;
        case 1: emit("Download",1,2,1,0,0); break;
        case 2: emit("DroidQuay-Test-123456789abc",1,3,1,0,0); break;
        case 3:
            if (created) emit("new",1,7,1,0,0);
            emit("existing",1,4,0,1,0);
            if (uploaded) emit("café",1,5,0,3,0);
            break;
        case 7: break;
        default: return -1;
    }
    return 0;
}
int chunk(uint32_t id, uint64_t off, uint32_t n, unsigned char *buf) {
    assert(id == 5 && off == 0 && n == 3);
    memcpy(buf, "abc", 3);
    return 3;
}
uint32_t upload_new(uint32_t storage, uint32_t parent, const char *name,
                    const char *source, uint64_t size) {
    assert(!uploaded && storage == 1 && parent == 3 && !strcmp(name,"café") && size == 3);
    uploaded = 1;
    return 5;
}
int delete_trial_file(uint32_t storage, uint32_t parent, uint32_t id,
                      const char *name, uint64_t size) {
    assert(uploaded && storage == 1 && parent == 3 && id == 5 && !strcmp(name,"café") && size == 3);
    uploaded = 0;
    return 0;
}
uint32_t trial_mkdir(uint32_t s, uint32_t p, const char *name) {
    assert(s == 1 && p == 3 && !strcmp(name, "new"));
    created = 1;
    return 7;
}
int trial_rmdir(uint32_t s, uint32_t p, uint32_t id, const char *name) {
    assert(s == 1 && p == 3 && id == 7 && !strcmp(name, "new"));
    created = 0;
    return 0;
}
int trial_relocate(uint32_t s, uint32_t p, uint32_t id, const char *name,
                   uint32_t target, const char *dest, int directory) {
    assert(0 && "blocked rename reached USB");
    return -1;
}
