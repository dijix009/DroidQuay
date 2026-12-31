#include "ReadBridge.h"
#include <sys/stat.h>
int mount_galaxy(const char *mountpoint);
int emit_name(void *state, const char *name, int64_t next);
uint32_t upload_new(uint32_t, uint32_t, const char *, const char *, uint64_t);
int delete_trial_file(uint32_t, uint32_t, uint32_t, const char *, uint64_t);
uint32_t trial_mkdir(uint32_t, uint32_t, const char *);
int trial_rmdir(uint32_t, uint32_t, uint32_t, const char *);
int trial_relocate(uint32_t, uint32_t, uint32_t, const char *, uint32_t, const char *, int);
