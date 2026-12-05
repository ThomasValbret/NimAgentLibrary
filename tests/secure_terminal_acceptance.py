"""Actual POSIX PTY: secure control dispatch, no echo, cancel, flush, restore."""
import errno
import os
import pty
import select
import subprocess
import sys
import termios
import time

def run(binary):
    master, slave = pty.openpty()
    before = termios.tcgetattr(slave)
    proc = subprocess.Popen([binary], stdin=slave, stdout=slave, stderr=slave,
                            env=dict(os.environ, TERM="dumb"))
    data = bytearray()
    cursor = 0

    def until(token):
        nonlocal cursor
        deadline = time.monotonic() + 30
        while True:
            i = data.find(token, cursor)
            if i >= 0:
                cursor = i + len(token)
                return
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([master], [], [], max(0, remaining))[0]:
                raise AssertionError("Missing expected terminal marker")
            chunk = os.read(master, 4096)
            if not chunk:
                raise AssertionError("Terminal exited before expected marker")
            data.extend(chunk)

    def send(value):
        assert os.write(master, value) == len(value)

    def restored():
        assert termios.tcgetattr(slave) == before, "Terminal flags not restored"

    try:
        until(b"User: ")
        send(b"/secret UNKNOWN\n")
        until(b"Unknown secure input name")
        until(b"User: ")
        restored()
        send(b"/secret API_KEY\n")
        until(b"Secure input (hidden;")
        assert not termios.tcgetattr(slave)[3] & termios.ECHO
        send(b"cancelled-canary\x03")
        until(b"Secure input cancelled")
        until(b"User: ")
        restored()
        send(b"/secret API_KEY\n")
        until(b"Secure input (hidden;")
        assert not termios.tcgetattr(slave)[3] & termios.ECHO
        send(b"canary-hidden-42\npaste-tail-canary\n")
        until(b"Secret accepted by host")
        until(b"User: ")
        restored()
        send(b"/quit\n")
        until(b"PASS secure enrollment fixture")
        assert proc.wait(timeout=10) == 0
        assert all(marker not in data for marker in
                   (b"cancelled-canary", b"canary-hidden-42", b"paste-tail-canary"))
        print("PASS local PTY: denied name, hidden input, cancel, flush, restore, one enrollment")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)
        os.close(slave)

if __name__ == "__main__":
    run(os.path.abspath(sys.argv[1]))
