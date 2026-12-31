import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import sys
from unittest.mock import patch, call, Mock
import galaxy
import http.client
import threading
import unittest
from urllib.parse import quote

from galaxy import sessions
from quay import Server, Node, application

TRIAL = "DroidQuay-Test-123456789abc"


class Fixture:
    def __init__(self):
        self.files = {"existing": Node(1, 5, False, 7)}
        self.sent = []

    def children(self, node):
        return {0: {"Storage": Node(1, 1)}, 1: {"Download": Node(1, 2)},
                2: {TRIAL: Node(1, 3)}, 3: self.files}[node.id]

    def upload(self, parent, name, path, size):
        self.sent.append((parent.id, name, path.read_bytes()))
        self.files[name] = Node(1, 6, False, size)
        return self.files[name]


class Upload(unittest.TestCase):
    def setUp(self):
        self.phone = Fixture()
        self.server = Server(("127.0.0.1", 0), application(self.phone, "/t", TRIAL),
                             numthreads=1)
        self.server.prepare()
        threading.Thread(target=self.server.serve, daemon=True).start()
        self.addCleanup(self.server.stop)
        self.folder = "/t/Storage/Download/" + TRIAL + "/"

    def put(self, path, data=b"new"):
        client = http.client.HTTPConnection(*self.server.bind_addr, timeout=5)
        client.request("PUT", quote(path), data)
        response = client.getresponse()
        response.read()
        client.close()
        return response.status

    def test_scope(self):
        for path in ["/t/Storage/Download/other", "/t/Storage/other",
                     self.folder + "existing", self.folder + "EXISTING",
                     self.folder + ".DS_Store", self.folder + "bad:name"]:
            self.assertIn(self.put(path), (403, 409))
        self.assertFalse(self.phone.sent)

    def test_reservation(self):
        path = self.folder + "café.bin"
        self.assertEqual(self.put(path, b""), 201)
        self.assertFalse(self.phone.sent)
        self.assertEqual(self.put(path), 204)
        self.assertEqual(self.put(path), 403)
        self.assertEqual(self.phone.sent, [(3, "café.bin", b"new")])

    def test_session(self):
        tree = {"IORegistryEntryChildren": [{"idVendor": 1256, "sessionID": 42},
                                           {"idVendor": 1, "sessionID": 4}]}
        self.assertEqual(list(sessions(tree)), [42])

    def test_reconnect_after_eject(self):
        phone = Mock(profile=galaxy.SAMSUNG)
        # One check on discovery and another before mounting. A manual eject
        # must not remount until the physical USB session changes.
        events = [10, 10, 10, None, 11, 11, KeyboardInterrupt]
        with patch.object(galaxy, "attached", side_effect=events), \
                patch.object(galaxy, "Phone", return_value=phone), \
                patch.object(galaxy, "serve") as serve, patch("time.sleep"):
            with self.assertRaises(KeyboardInterrupt):
                galaxy.watch("mount", TRIAL)
        self.assertEqual(serve.call_args_list, [call(phone, TRIAL, 10, "mount"),
                                               call(phone, TRIAL, 11, "mount")])
        self.assertEqual(phone.lib.disconnect_usb.call_count, 2)


@unittest.skipUnless(sys.platform == "darwin" and os.getenv("DROIDQUAY_MOUNT") == "1",
                     "opt in to a local synthetic mount")
class MountedUpload(unittest.TestCase):
    def test_create(self):
        phone = Fixture()
        prefix = "/" + secrets.token_hex(20)
        server = Server(("127.0.0.1", 0), application(phone, prefix, TRIAL), numthreads=1)
        server.prepare()
        threading.Thread(target=server.serve, daemon=True).start()
        self.addCleanup(server.stop)
        url = f"http://127.0.0.1:{server.bind_addr[1]}{prefix}/"
        root = Path(tempfile.mkdtemp())
        self.addCleanup(root.rmdir)
        result = subprocess.run(["mount_webdav", "-o", "nobrowse", url, root],
                                capture_output=True)
        self.assertEqual(result.returncode, 0)
        self.addCleanup(subprocess.run, ["umount", root], check=True)
        name = "café 한글.bin"
        path = root / "Storage" / "Download" / TRIAL / name
        payload = os.urandom(1048577)
        with path.open("xb") as dest:
            dest.write(payload)
        self.assertEqual(len(phone.sent), 1)
        parent, filename, data = phone.sent[0]
        self.assertEqual((parent, filename), (3, name))
        self.assertTrue(data == payload)
