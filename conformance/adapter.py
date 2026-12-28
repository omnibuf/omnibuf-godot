#!/usr/bin/env python3
"""Binary-safe length-prefixed stdin/stdout bridge to headless Godot.

All OmniBuf wire decoding, blind JSON serialization, struct round-tripping,
and ConformanceRequest/ConformanceResponse framing happen inside GDScript
(conformance/conformance_godot.gd using addons/omnibuf/).
"""

from __future__ import annotations

import os
import shutil
import socket
import struct
import subprocess
import sys
from pathlib import Path


def read_exact(stream, size: int) -> bytes:
    buf = bytearray()
    while len(buf) < size:
        chunk = stream.read(size - len(buf))
        if not chunk:
            return bytes(buf)
        buf.extend(chunk)
    return bytes(buf)


def recv_exact(sock: socket.socket, size: int) -> bytes:
    buf = bytearray()
    while len(buf) < size:
        chunk = sock.recv(size - len(buf))
        if not chunk:
            return bytes(buf)
        buf.extend(chunk)
    return bytes(buf)


def find_godot() -> str:
    env_godot = os.environ.get("GODOT_BIN")
    if env_godot:
        return env_godot
    found = shutil.which("godot")
    if found:
        return found
    raise FileNotFoundError("godot executable not found in PATH or GODOT_BIN")


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    godot_bin = find_godot()

    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", 0))
    port = server.getsockname()[1]
    server.listen(1)
    server.settimeout(30.0)

    cmd = [
        godot_bin,
        "--headless",
        "--quiet",
        "--path",
        str(repo_root),
        "--script",
        "res://conformance/conformance_godot.gd",
        "--",
        f"--port={port}",
    ]
    proc = subprocess.Popen(
        cmd,
        stdin=subprocess.DEVNULL,
        stdout=sys.stderr,
        stderr=sys.stderr,
    )

    try:
        conn, _ = server.accept()
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        server.close()

        stdin_buf = sys.stdin.buffer
        stdout_buf = sys.stdout.buffer

        while True:
            hdr = read_exact(stdin_buf, 4)
            if not hdr:
                break
            if len(hdr) < 4:
                sys.stderr.write("conformance-godot: truncated request length prefix\n")
                return 1
            (req_len,) = struct.unpack("<I", hdr)
            payload = read_exact(stdin_buf, req_len) if req_len > 0 else b""
            if len(payload) < req_len:
                sys.stderr.write("conformance-godot: truncated request payload\n")
                return 1

            conn.sendall(hdr + payload)

            resp_hdr = recv_exact(conn, 4)
            if len(resp_hdr) < 4:
                sys.stderr.write("conformance-godot: truncated response length prefix\n")
                return 1
            (resp_len,) = struct.unpack("<I", resp_hdr)
            resp_payload = recv_exact(conn, resp_len) if resp_len > 0 else b""
            if len(resp_payload) < resp_len:
                sys.stderr.write("conformance-godot: truncated response payload\n")
                return 1

            stdout_buf.write(resp_hdr)
            if resp_payload:
                stdout_buf.write(resp_payload)
            stdout_buf.flush()

        conn.shutdown(socket.SHUT_WR)
        conn.close()
        return proc.wait(timeout=15)
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    raise SystemExit(main())
