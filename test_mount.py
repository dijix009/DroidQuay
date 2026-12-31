"""Opt-in real macOS WebDAV mount with generated data only."""
import hashlib
import struct
import zlib
import os
import secrets
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

from quay import Node, Server, application

BLOCK = bytes(range(256)) * 4096
NAME = "café & 한글.bin"
SIZE = 128 * len(BLOCK) + 71


def png_chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data)))


PNG = (bytes.fromhex("89504e470d0a1a0a")
       + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 2, 0, 0, 0))
       + png_chunk(b"IDAT", zlib.compress((bytes(1) + bytes([20, 140, 180]) * 64) * 64))
       + png_chunk(b"IEND", b""))


class Fixture:
    def children(self, node):
        if not node.storage:
            return {"Test": Node(1, 1)}
        return {"preview.png": Node(1, 3, False, len(PNG), 1700000000),
                NAME: Node(1, 2, False, SIZE, 1700000000)}

    def read(self, node, offset, count):
        if node.id == 3:
            return PNG[offset:offset + count]
        start = offset % len(BLOCK)
        return (BLOCK + BLOCK)[start:start + count]


@unittest.skipUnless(sys.platform == "darwin" and os.getenv("DROIDQUAY_MOUNT") == "1",
                     "set DROIDQUAY_MOUNT=1 for a local macOS mount")
class Mount(unittest.TestCase):
    def test_copy(self):
        prefix = "/" + secrets.token_hex(20) + "/Fixture"
        server = Server(("127.0.0.1", 0), application(Fixture(), prefix), numthreads=1)
        server.prepare()
        threading.Thread(target=server.serve, daemon=True).start()
        self.addCleanup(server.stop)
        url = f"http://127.0.0.1:{server.bind_addr[1]}{prefix}/"
        root = Path(tempfile.mkdtemp())
        self.addCleanup(root.rmdir)
        result = subprocess.run(["mount_webdav", "-o", "rdonly,nobrowse", url, root],
                                capture_output=True)
        self.assertEqual(result.returncode, 0)
        self.addCleanup(subprocess.run, ["umount", root], check=True)
        folder = root / "Test"
        self.assertIn(NAME, os.listdir(folder))
        expected = hashlib.sha256()
        for _ in range(128):
            expected.update(BLOCK)
        expected.update(BLOCK[:71])
        with (folder / NAME).open("rb") as source, tempfile.TemporaryFile() as dest:
            while data := source.read(len(BLOCK)):
                dest.write(data)
            self.assertEqual(dest.tell(), SIZE)
            dest.seek(0)
            self.assertEqual(hashlib.file_digest(dest, "sha256").digest(), expected.digest())
        with tempfile.TemporaryDirectory() as output:
            subprocess.run(["qlmanage", "-t", "-s", "64", "-o", output,
                            folder / "preview.png"], timeout=20, check=True, capture_output=True)
            self.assertTrue(any(p.stat().st_size for p in Path(output).glob("*.png")))
