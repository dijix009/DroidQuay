#define FUSE_USE_VERSION 35
#define FUSE_DARWIN_ENABLE_EXTENSIONS 0
#include <fuse.h>
#include <errno.h>
#include <string.h>
#include "FuseBridge.h"

extern int galaxy_stat(const char *, struct stat *);
extern int galaxy_list(const char *, void *, int64_t);
extern int galaxy_read(const char *, void *, int64_t, int32_t);

struct listing { void *buf; fuse_fill_dir_t fill; };

int emit_name(void *state, const char *name, int64_t next) {
    struct listing *list = state;
    return list->fill(list->buf, name, NULL, next, 0);
}

static int attributes(const char *path, struct stat *st, struct fuse_file_info *fi) {
    memset(st, 0, sizeof(*st));
    return galaxy_stat(path, st);
}

static int directory(const char *path, void *buf, fuse_fill_dir_t fill, off_t off,
                     struct fuse_file_info *fi, enum fuse_readdir_flags flags) {
    struct listing list = {buf, fill};
    return galaxy_list(path, &list, off);
}

static int open_readonly(const char *path, struct fuse_file_info *fi) {
    if ((fi->flags & (O_ACCMODE | O_TRUNC | O_CREAT)) != O_RDONLY) return -EROFS;
    struct stat st;
    int err = attributes(path, &st, fi);
    if (err) return err;
    return S_ISDIR(st.st_mode) ? -EISDIR : 0;
}

static int read_data(const char *path, char *buf, size_t count, off_t off,
                     struct fuse_file_info *fi) {
    return count > INT32_MAX ? -EINVAL : galaxy_read(path, buf, off, (int32_t)count);
}

static int space(const char *path, struct statvfs *v) {
    memset(v, 0, sizeof(*v));
    v->f_frsize = v->f_bsize = 4096;
    v->f_blocks = storage_capacity() / 4096;
    v->f_bavail = v->f_bfree = storage_free() / 4096;
    v->f_namemax = 255;
    v->f_flag = ST_RDONLY;
    return 0;
}

int mount_galaxy(const char *mountpoint) {
    const struct fuse_operations ops = {
        .getattr = attributes, .readdir = directory, .open = open_readonly,
        .read = read_data, .statfs = space
    };
    char *args[] = {"DroidQuay", "-f", "-s", "-o",
        "backend=fskit,local,ro,volname=Galaxy,fsname=DroidQuay",
        (char *)mountpoint, NULL};
    return fuse_main(6, args, &ops, NULL);
}
