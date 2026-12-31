#include <stdint.h>
int open_mtp(void);
int vendor_id(void);
void disconnect_usb(void);
int children(uint32_t, uint32_t, void (*)(const char *, uint32_t, uint32_t, int, uint64_t, int64_t));
int chunk(uint32_t, uint64_t, uint32_t, unsigned char *);
