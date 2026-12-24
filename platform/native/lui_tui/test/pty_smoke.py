"""POSIX smoke test: build demo/todos.exe and pass its path as the argument."""

import fcntl
import os
import pty
import select
import struct
import subprocess
import sys
import termios
import time


def smoke(executable):
    master, slave = pty.openpty()

    def resize(cols):
        size = struct.pack("HHHH", 12, cols, 0, 0)
        fcntl.ioctl(slave, termios.TIOCSWINSZ, size)

    def until(end):
        deadline = time.monotonic() + 5
        data = bytearray()
        while end not in data:
            timeout = max(0, deadline - time.monotonic())
            if not select.select([master], [], [], timeout)[0]:
                raise AssertionError((end, data))
            data.extend(os.read(master, 8192))
        return data

    resize(60)
    saved = termios.tcgetattr(slave)
    process = subprocess.Popen([executable], stdin=slave, stdout=slave, stderr=slave)
    try:
        initial = until(b"\x1b[?25h")
        assert b"Todos" in initial and b"\x1b[?2004h" in initial
        assert not termios.tcgetattr(slave)[3] & (termios.ECHO | termios.ICANON)
        os.write(master, "\x1b[200~Read 中\x1b[201~".encode())
        edit = until(b"\x1b[?25h")
        assert "Read 中".encode() in edit and b"Todos" not in edit
        assert b"\x1b[2;8H" in edit
        os.write(master, b"\r")
        assert b"1 remaining" in until(b"\x1b[?25h")
        resize(20)
        assert b"Todos" in until(b"\x1b[?25h")
        os.write(master, b"\x03")
        assert b"\x1b[?2004l" in until(b"\x1b[?1049l")
        assert process.wait(timeout=5) == 0
        # A canonical read clears macOS's transient PENDIN flag.
        os.write(master, b"\n")
        assert select.select([slave], [], [], 2)[0]
        assert os.read(slave, 1) == b"\n"
        assert termios.tcgetattr(slave) == saved
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)


if __name__ == "__main__":
    smoke(sys.argv[1])
