import argparse
import unicodedata
import ctypes as c
import io
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time
from dataclasses import dataclass

from cheroot.wsgi import Server
from wsgidav.dav_provider import DAVCollection, DAVNonCollection, DAVProvider
from wsgidav.wsgidav_app import WsgiDAVApp

from profiles import GENERIC, VENDORS

U, L = c.c_uint32, c.c_uint64
Emit = c.CFUNCTYPE(None, c.c_char_p, U, U, c.c_int, L, c.c_int64)


@dataclass(frozen=True)
class Node:
    storage: int = 0
    id: int = 0
    folder: bool = True
    size: int = 0
    modified: int = 0


class Phone:
    def __init__(self):
        lib = self.lib = c.CDLL(str(Path(__file__).with_name("bridge.so").resolve()))
        lib.open_mtp.restype = c.c_int
        lib.children.argtypes = [U, U, Emit]
        lib.chunk.argtypes = [U, L, U, c.c_void_p]
        lib.disconnect_usb.restype = None
        status = lib.open_mtp()
        if status:
            raise ConnectionError({
                1: "No MTP phone. Check the data cable and select File transfer.",
                2: "Multiple MTP devices. Connect only one.",
                3: "USB discovery failed. Check accessory access on the Mac.",
                4: "Cannot open phone. Unlock it and quit competing transfer apps.",
                5: "No shared storage. Unlock the phone and allow data access.",
            }.get(status, "Unknown USB failure."))
        self.profile = VENDORS.get(lib.vendor_id(), GENERIC)

    def children(self, node):
        result = {}

        @Emit
        def add(raw, storage, ident, folder, size, modified):
            name = (raw or b"Storage").decode("utf8", "replace")
            if name in ("", ".", "..") or "/" in name or "\\" in name:
                return
            name = unicodedata.normalize("NFC", name)
            while name in result:
                name += f" ({storage}-{ident})"
            result[name] = Node(storage, ident, bool(folder), size, modified)

        if self.lib.children(node.storage, node.id, add):
            raise OSError("USB listing failed. Unlock or reconnect the phone.")
        return result

    def read(self, node, offset, count):
        buf = c.create_string_buffer(count)
        got = self.lib.chunk(node.id, offset, count, buf)
        if got <= 0:
            raise OSError("USB partial read failed")
        return buf.raw[:got]


class Stream(io.RawIOBase):
    def __init__(self, phone, node):
        self.phone, self.node, self.pos = phone, node, 0

    def readable(self):
        return True

    def seekable(self):
        return True

    def seek(self, offset, whence=os.SEEK_SET):
        pos = (0, self.pos, self.node.size)[whence] + offset
        if pos < 0:
            raise ValueError("Negative seek")
        self.pos = pos
        return pos

    def readinto(self, buf):
        count = min(len(buf), self.node.size - self.pos, 1024 * 1024)
        if count <= 0:
            return 0
        data = self.phone.read(self.node, self.pos, count)
        buf[:len(data)] = data
        self.pos += len(data)
        return len(data)


class Folder(DAVCollection):
    def get_member_names(self):
        return list(self.provider.listing(self.node))


class File(DAVNonCollection):
    def get_content_length(self):
        return self.node.size

    def get_last_modified(self):
        return self.node.modified or None

    def support_ranges(self):
        return True

    def support_etag(self):
        return True

    def get_etag(self):
        n = self.node
        return f"{n.storage}-{n.id}-{n.modified}-{n.size}"

    def get_content(self):
        return io.BufferedReader(Stream(self.provider.phone, self.node), 524288)


class Storage(DAVProvider):
    def __init__(self, phone):
        super().__init__()
        self.phone = phone
        self.cache = {}

    def is_readonly(self):
        return True

    def listing(self, node):
        now = time.monotonic()
        if node not in self.cache or self.cache[node][0] < now:
            entries = self.phone.children(node)
            self.cache[node] = (time.monotonic() + 8, entries)
        return self.cache[node][1]

    def get_resource_inst(self, path, environ):
        node = Node()
        for part in filter(None, path.split("/")):
            if not node.folder:
                return None
            node = self.listing(node).get(unicodedata.normalize("NFC", part))
            if node is None:
                return None
        resource = (Folder if node.folder else File)(path, environ)
        resource.node = node
        return resource


def application(phone, prefix):
    app = WsgiDAVApp({
        "mount_path": prefix,
        "provider_mapping": {"/": Storage(phone)},
        "simple_dc": {"user_mapping": {"*": True}},
        "dir_browser": {"enable": False},
        "lock_storage": False,
        "verbose": 0,
    })

    def gate(env, start):
        path = env["PATH_INFO"]
        if not path.startswith(prefix + "/") or env["REQUEST_METHOD"] not in (
                "GET", "HEAD", "OPTIONS", "PROPFIND"):
            start("403 Forbidden", [("Content-Length", "0")])
            return []
        env["SCRIPT_NAME"] = prefix
        env["PATH_INFO"] = path[len(prefix):]
        return app(env, start)

    return gate


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--probe", action="store_true", help="check storage without mounting")
    parser.add_argument("--wait", action="store_true", help="retry USB discovery every 4 seconds")
    args = parser.parse_args()
    previous = None
    while True:
        try:
            phone = Phone()
            break
        except ConnectionError as error:
            if not args.wait:
                raise SystemExit(str(error)) from None
            if previous != str(error):
                print(error, flush=True)
                previous = str(error)
            time.sleep(4)
    if args.probe:
        try:
            print(phone.profile.name, "storage volumes:", len(phone.children(Node())))
        finally:
            phone.lib.disconnect_usb()
        return
    prefix = "/" + secrets.token_hex(20) + "/" + phone.profile.name
    # One worker serializes all access to the libmtp session.
    server = Server(("127.0.0.1", 0), application(phone, prefix), numthreads=1)
    try:
        server.prepare()
        url = f"http://127.0.0.1:{server.bind_addr[1]}{prefix}/"
        print(f"Finder → Go → Connect to Server → {url}", flush=True)
        print("Camera:", phone.profile.camera, " Screenshots:", phone.profile.screenshots)
        if sys.platform == "darwin":
            subprocess.Popen(["osascript", "-e", f'mount volume "{url}"'])
        server.serve()
    except KeyboardInterrupt:
        pass
    finally:
        server.stop()
        phone.lib.disconnect_usb()


if __name__ == "__main__":
    main()
