#include <stdlib.h>
#include <libmtp.h>

static LIBMTP_mtpdevice_t *phone;
static int vendor;

void disconnect_usb(void);

enum connection { READY, ABSENT, MULTIPLE, DETECT_FAILED, OPEN_FAILED, LOCKED };

int open_mtp(void) {
    LIBMTP_raw_device_t *devices = NULL;
    int count = 0;
    LIBMTP_Init();
    LIBMTP_error_number_t rc = LIBMTP_Detect_Raw_Devices(&devices, &count);
    if (rc != LIBMTP_ERROR_NONE || count != 1) {
        free(devices);
        if (rc == LIBMTP_ERROR_NO_DEVICE_ATTACHED) return ABSENT;
        if (rc != LIBMTP_ERROR_NONE) return DETECT_FAILED;
        return count ? MULTIPLE : ABSENT;
    }
    vendor = devices[0].device_entry.vendor_id;
    phone = LIBMTP_Open_Raw_Device_Uncached(devices);
    free(devices);
    if (!phone) return OPEN_FAILED;
    if (!phone->storage) LIBMTP_Get_Storage(phone, 0);
    if (!phone->storage) {
        disconnect_usb();
        return LOCKED;
    }
    return READY;
}

void disconnect_usb(void) {
    if (phone) LIBMTP_Release_Device(phone);
    phone = NULL;
}

int vendor_id(void) {
    return vendor;
}

typedef void (*emit_fn)(const char *, uint32_t, uint32_t, int, uint64_t, int64_t);

int children(uint32_t storage, uint32_t parent, emit_fn emit) {
    if (!storage) {
        for (LIBMTP_devicestorage_t *s = phone->storage; s; s = s->next)
            emit(s->StorageDescription, s->id, LIBMTP_FILES_AND_FOLDERS_ROOT, 1, 0, 0);
        return 0;
    }
    LIBMTP_Clear_Errorstack(phone);
    LIBMTP_file_t *f = LIBMTP_Get_Files_And_Folders(phone, storage, parent);
    if (!f && LIBMTP_Get_Errorstack(phone)) return -1;
    while (f) {
        LIBMTP_file_t *next = f->next;
        emit(f->filename, storage, f->item_id, f->filetype == LIBMTP_FILETYPE_FOLDER,
             f->filesize, f->modificationdate);
        f->next = NULL;
        LIBMTP_destroy_file_t(f);
        f = next;
    }
    return 0;
}

int chunk(uint32_t id, uint64_t offset, uint32_t size, unsigned char *out) {
    LIBMTP_Clear_Errorstack(phone);
    unsigned char *data = NULL;
    unsigned int got = 0;
    int rc = LIBMTP_GetPartialObject(phone, id, offset, size, &data, &got);
    if (rc || !data || !got || got > size) {
        free(data);
        return -1;
    }
    for (unsigned int i = 0; i < got; ++i) out[i] = data[i];
    free(data);
    return (int)got;
}

#ifndef DROIDQUAY_READ_ONLY
#include <string.h>

/* Only called with a freshly resolved, non-root test directory. */
uint32_t upload_new(uint32_t storage, uint32_t parent, const char *name,
                    const char *source, uint64_t size) {
    if (!phone || !parent || parent == LIBMTP_FILES_AND_FOLDERS_ROOT ||
        !name || !*name || *name == '.' || strpbrk(name, "/\\") || !size)
        return 0;
    LIBMTP_file_t *f = LIBMTP_new_file_t();
    if (!f) return 0;
    f->filename = strdup(name);
    f->filesize = size;
    f->filetype = LIBMTP_FILETYPE_UNKNOWN;
    f->storage_id = storage;
    f->parent_id = parent;
    uint32_t id = 0;
    if (f->filename && !LIBMTP_Send_File_From_File(phone, source, f, NULL, NULL))
        id = f->item_id;
    LIBMTP_destroy_file_t(f);
    return id;
}

#endif
uint64_t storage_capacity(void) {
    return phone && phone->storage ? phone->storage->MaxCapacity : 0;
}

uint64_t storage_free(void) {
    return phone && phone->storage ? phone->storage->FreeSpaceInBytes : 0;
}

#ifdef DQ_TRIAL
int delete_trial_file(uint32_t storage, uint32_t parent, uint32_t id,
                      const char *name, uint64_t size) {
    if (!phone || !id || !parent || parent == UINT32_MAX) return -1;
    LIBMTP_file_t *f = LIBMTP_Get_Filemetadata(phone, id);
    if (!f) return -1;
    int match = f->item_id == id && f->parent_id == parent &&
        f->storage_id == storage && f->filetype != LIBMTP_FILETYPE_FOLDER &&
        f->filesize == size && f->filename && !strcmp(f->filename, name);
    LIBMTP_destroy_file_t(f);
    return match ? LIBMTP_Delete_Object(phone, id) : -1;
}
#endif

#ifdef DQ_TRIAL
uint32_t trial_mkdir(uint32_t storage, uint32_t parent, const char *name) {
    if (!phone || !parent || parent == UINT32_MAX || !name || !*name ||
        *name == '.' || strpbrk(name, "/\\")) return 0;
    char *copy = strdup(name);
    if (!copy) return 0;
    uint32_t id = LIBMTP_Create_Folder(phone, copy, parent, storage);
    free(copy);
    return id;
}

int trial_rmdir(uint32_t storage, uint32_t parent, uint32_t id, const char *name) {
    if (!phone || !parent || !id || id == UINT32_MAX || parent == UINT32_MAX) return -1;
    LIBMTP_file_t *f = LIBMTP_Get_Filemetadata(phone, id);
    if (!f) return -1;
    int match = f->item_id == id && f->parent_id == parent &&
        f->storage_id == storage && f->filetype == LIBMTP_FILETYPE_FOLDER &&
        f->filename && !strcmp(f->filename, name);
    LIBMTP_destroy_file_t(f);
    if (!match) return -1;
    LIBMTP_Clear_Errorstack(phone);
    LIBMTP_file_t *files = LIBMTP_Get_Files_And_Folders(phone, storage, id);
    if (files) { LIBMTP_destroy_file_t(files); return -1; }
    if (LIBMTP_Get_Errorstack(phone)) return -1;
    return LIBMTP_Delete_Object(phone, id);
}
#endif

#ifdef DQ_TRIAL
int trial_relocate(uint32_t storage, uint32_t parent, uint32_t id, const char *name,
                   uint32_t target, const char *dest, int directory) {
    if (!phone || !id || !parent || !target || parent == UINT32_MAX ||
        target == UINT32_MAX || !*dest || *dest == '.' || strpbrk(dest, "/\\")) return -1;
    LIBMTP_file_t *f = LIBMTP_Get_Filemetadata(phone, id);
    if (!f) return -1;
    int match = f->item_id == id && f->parent_id == parent &&
        f->storage_id == storage && (f->filetype == LIBMTP_FILETYPE_FOLDER) == directory &&
        f->filename && !strcmp(f->filename, name);
    LIBMTP_destroy_file_t(f);
    if (!match) return -1;
    if (parent != target)
        return strcmp(name, dest) ? -1 : LIBMTP_Move_Object(phone, id, storage, target);
    char *copy = strdup(dest);
    if (!copy) return -1;
    int rc = LIBMTP_Set_Object_Filename(phone, id, copy);
    free(copy);
    return rc;
}
#endif
