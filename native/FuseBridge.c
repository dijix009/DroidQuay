#define FUSE_USE_VERSION 35
#define FUSE_DARWIN_ENABLE_EXTENSIONS 0
#include <fuse.h>
#include <fuse_lowlevel.h>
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

#ifdef DQ_TRIAL
extern int trial_pending(const char *);
#endif
static int open_readonly(const char *path, struct fuse_file_info *fi) {
#ifdef DQ_TRIAL
    if (trial_pending(path) == 1) { fi->fh = 1; return 0; }
#endif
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
#ifndef DQ_TRIAL
    v->f_flag = ST_RDONLY;
#endif
    return 0;
}

#ifdef DQ_TRIAL
extern int trial_rename(const char *, const char *);
static int relocate(const char *from, const char *to, unsigned flags) {
    return (flags & ~RENAME_NOREPLACE) ? -EINVAL : trial_rename(from, to);
}
extern int create_directory(const char *);
extern int remove_directory(const char *);
static int make_dir(const char *p, mode_t mode) { return create_directory(p); }
extern int trial_create(const char *);
extern int trial_write(const char *, const void *, int32_t, int64_t);
extern int trial_finish(const char *);
extern int trial_unlink(const char *);
extern int trial_metadata(const char *);
// Android MTP has no macOS xattrs. Do not send AppleDouble files to the phone.
static int metadata_set(const char *path, const char *name, const char *val, size_t n, int flags) {
    if (n && !strcmp(name, "com.apple.ResourceFork")) return -ENOTSUP;
    return trial_metadata(path);
}
static int metadata_get(const char *path, const char *name, char *out, size_t n) {
    return -ENOATTR;
}
static int metadata_list(const char *path, char *out, size_t n) { return 0; }
static int metadata_remove(const char *path, const char *name) { return -ENOATTR; }
extern int trial_resize(const char *, int64_t);
static int stage_attributes(const char *path, struct fuse_darwin_attr *a, int mask, struct fuse_file_info *fi) {
    return trial_resize(path, (mask & FUSE_SET_ATTR_SIZE) ? a->size : -1);
}

static int size_upload(const char *p, off_t n, struct fuse_file_info *fi) { return trial_resize(p,n); }
static int mode_upload(const char *p, mode_t m, struct fuse_file_info *fi) { return trial_resize(p,-1); }
static int owner_upload(const char *p, uid_t u, gid_t g, struct fuse_file_info *fi) { return trial_resize(p,-1); }
static int time_upload(const char *p, const struct timespec t[2], struct fuse_file_info *fi) { return trial_resize(p,-1); }
static int new_file(const char *path, mode_t mode, dev_t dev) {
    return S_ISREG(mode) ? trial_create(path) : -EROFS;
}
static int create_upload(const char *path, mode_t mode, struct fuse_file_info *fi) {
    int result = trial_create(path);
    if (!result) fi->fh = 1;
    return result;
}

static int write_upload(const char *path, const char *buf, size_t count, off_t offset,
                        struct fuse_file_info *fi) {
    if (!fi->fh || count > INT32_MAX) return -EROFS;
    return trial_write(path, buf, (int32_t)count, offset);
}

static int finish_upload(const char *path, struct fuse_file_info *fi) {
    return fi->fh ? trial_finish(path) : 0;
}
#endif

int mount_galaxy(const char *mountpoint) {
    const struct fuse_operations ops = {
        .getattr = attributes, .readdir = directory, .open = open_readonly,
        .read = read_data, .statfs = space,
#ifdef DQ_TRIAL
        .rename = relocate, .mkdir = make_dir, .rmdir = remove_directory,
        .setxattr = metadata_set, .getxattr = metadata_get,
        .listxattr = metadata_list, .removexattr = metadata_remove,
        .truncate = size_upload, .chmod = mode_upload, .chown = owner_upload, .utimens = time_upload, .setattr = stage_attributes, .mknod = new_file, .create = create_upload, .write = write_upload, .release = finish_upload,
        .flush = finish_upload, .unlink = trial_unlink,
#endif
    };
    char *args[] = {"DroidQuay", "-f", "-s", "-o",
#ifdef DQ_TRIAL
        "backend=fskit,local,volname=Galaxy,fsname=DroidQuay",
#else
        "backend=fskit,local,ro,volname=Galaxy,fsname=DroidQuay",
#endif
        (char *)mountpoint, NULL};
    return fuse_main(6, args, &ops, NULL);
}
