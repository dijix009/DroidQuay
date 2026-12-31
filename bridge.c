#include <stdlib.h>
#include <libmtp.h>

static LIBMTP_mtpdevice_t *phone;
static int vendor;

const char *connect_usb(void) {
    LIBMTP_raw_device_t *devices = NULL;
    int count = 0;
    LIBMTP_Init();
    if (LIBMTP_Detect_Raw_Devices(&devices, &count) == LIBMTP_ERROR_NONE && count == 1) {
        vendor = devices[0].device_entry.vendor_id;
        phone = LIBMTP_Open_Raw_Device_Uncached(devices);
    }
    free(devices);
    if (!phone) return NULL;
    if (!phone->storage && LIBMTP_Get_Storage(phone, 0) < 0) return NULL;
    return phone->storage ? "connected" : NULL;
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
