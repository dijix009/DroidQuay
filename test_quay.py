import http.client
import threading
import unittest
from quay import application, Node, Server


class Mock:
    def children(self, node):
        return {0: {"DCIM": Node(1, 1)}, 1: {"café &.jpg": Node(1, 2, False, 6, 100)}}[node.id]

    def read(self, node, offset, count):
        return b"abcdef"[offset:offset + count]


class Finder(unittest.TestCase):
    def test_server(self):
        server = Server(("127.0.0.1", 0), application(Mock(), "/private/Galaxy"), numthreads=1)
        server.prepare()
        threading.Thread(target=server.serve, daemon=True).start()
        self.addCleanup(server.stop)

        def request(method, path, **headers):
            client = http.client.HTTPConnection(*server.bind_addr, timeout=3)
            client.request(method, path, headers=headers)
            res = client.getresponse()
            body = res.read()
            client.close()
            return res.status, body

        folder = "/private/Galaxy/DCIM/"
        file = folder + "caf%C3%A9%20%26.jpg"
        self.assertEqual(request("OPTIONS", "/private/Galaxy/")[0], 200)
        status, xml = request("PROPFIND", folder, Depth="1")
        self.assertEqual(status, 207)
        self.assertIn(file.encode(), xml)
        self.assertEqual(request("GET", file), (200, b"abcdef"))
        self.assertEqual(request("GET", file.replace("%C3%A9", "e%CC%81")), (200, b"abcdef"))
        self.assertEqual(request("GET", file, Range="bytes=2-4"), (206, b"cde"))
        self.assertEqual(request("HEAD", file), (200, b""))
        self.assertEqual(request("GET", folder+"missing")[0], 404)
        for method in ["PUT", "DELETE", "MOVE", "MKCOL"]:
            self.assertEqual(request(method, file)[0], 403)
        self.assertEqual(request("GET", "/")[0], 403)


class LargeFile(unittest.TestCase):
    def test_seek_past_four_gib(self):
        from quay import Stream

        class Reader:
            def read(self, node, offset, count):
                self.request = offset, count
                return b"x" * count

        phone = Reader()
        size = 2**32 + 73
        stream = Stream(phone, Node(1, 2, False, size))
        stream.seek(-10, 2)
        self.assertEqual(stream.read(100), b"x" * 10)
        self.assertEqual(phone.request, (size - 10, 10))
        self.assertEqual(stream.read(1), b"")
        stream.seek(0)
        self.assertEqual(stream.readinto(bytearray(2**21)), 2**20)
