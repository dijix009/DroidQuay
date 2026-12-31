#include "ReadBridge.h"
#include <sys/stat.h>
int mount_galaxy(const char *mountpoint);
int emit_name(void *state, const char *name, int64_t next);
