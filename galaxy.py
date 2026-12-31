"""Supervise one Samsung USB session at a time on macOS."""
import argparse
import os
from pathlib import Path
import plistlib
import secrets
import subprocess
import threading
import time

from quay import Phone, Server, application
from profiles import SAMSUNG


def sessions(tree):
    if tree.get("idVendor") == 0x04e8 and tree.get("sessionID"):
        yield tree["sessionID"]
    for child in tree.get("IORegistryEntryChildren", []):
        yield from sessions(child)


def attached():
    tree = plistlib.loads(subprocess.check_output(["ioreg", "-a", "-p", "IOUSB", "-l"]))
    ids = list(sessions(tree))
    return ids[0] if len(ids) == 1 else None


def serve(phone, trial, session, root):
    prefix = "/" + secrets.token_hex(20) + "/Galaxy"
    server = Server(("127.0.0.1", 0), application(phone, prefix, trial), numthreads=1)
    server.prepare()
    worker = threading.Thread(target=server.serve, daemon=True)
    worker.start()
    url = f"http://127.0.0.1:{server.bind_addr[1]}{prefix}/"
    mounted = False
    try:
        options = "nobrowse" if trial else "nobrowse,rdonly"
        result = subprocess.run(["mount_webdav", "-o", options, "-v", "Galaxy", url, root],
                                capture_output=True)
        if result.returncode:
            raise ConnectionError("Mount failed")
        mounted = True
        print("Capacity", phone.lib.storage_capacity(), phone.lib.storage_free(), flush=True)
        print("Galaxy mounted", flush=True)
        subprocess.run(["open", "-a", "Finder", root], capture_output=True)
        while attached() == session:
            if not os.path.ismount(root):
                mounted = False
                print("Ejected", flush=True)
                return
            time.sleep(2)
        print("Galaxy detached", flush=True)
    finally:
        if mounted:
            while os.path.ismount(root):
                if subprocess.run(["umount", root], capture_output=True).returncode == 0:
                    break
                print("Close open files to release Galaxy", flush=True)
                time.sleep(3)
        server.stop()
        worker.join()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--trial", help="existing DroidQuay-Test folder under Download")
    args = parser.parse_args()
    root = Path.home() / "Library/Application Support/DroidQuay/Galaxy"
    import signal
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if root.is_symlink() or os.path.ismount(root) or any(root.iterdir()):
        raise SystemExit("Mount point already in use")
    watch(root, args.trial)


def watch(root, trial):
    previous = None
    while True:
        session = attached()
        if session and session != previous:
            try:
                phone = Phone()
                try:
                    if phone.profile != SAMSUNG or attached() != session:
                        raise ConnectionError("Samsung session changed")
                    serve(phone, trial, session, root)
                    previous = session
                finally:
                    phone.lib.disconnect_usb()
            except OSError as error:
                print(error, flush=True)
        elif not session:
            previous = None
        time.sleep(3)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
