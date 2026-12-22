"""A single local TLS connection. No trust-store updates or authentication exceptions."""
import os
from pathlib import Path
import socket
import ssl
import struct
import subprocess
import sys
import tempfile


def serve(directory, trusted, named):
    if trusted:
        cert = os.environ["UNBOUND_TEST_CERTIFICATE"]
        key = os.environ["UNBOUND_TEST_KEY"]
        body = sys.stdin.buffer.read(1 << 20)
        if not body.startswith(b"%PDF-"):
            return False
    else:
        cert, key = directory / "fixture.pem", directory / "key.pem"
        subprocess.run([
            "/usr/bin/openssl", "req", "-x509", "-nodes", "-newkey", "rsa:2048",
            "-days", "1", "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
            "-keyout", key, "-out", cert,
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)

    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert, key)
    name_matches = not named

    def verify_name(_peer, name, _context):
        nonlocal name_matches
        if named:
            name_matches = name == "manuals.example.com"

    context.sni_callback = verify_name
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
        listener.settimeout(8)
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        sys.stdout.buffer.write(struct.pack("!H", listener.getsockname()[1]))
        sys.stdout.buffer.flush()
        peer, _ = listener.accept()
        with peer:
            peer.settimeout(5)
            try:
                with context.wrap_socket(peer, server_side=True) as secured:
                    data = secured.recv(16384)
                    if not trusted:
                        return name_matches and data == b""
                    if not data.startswith(b"GET /guide HTTP/1."):
                        return False
                    secured.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/pdf\r\n"
                                    b"Cache-Control: no-store\r\nConnection: close\r\nContent-Length: "
                                    + str(len(body)).encode("ascii") + b"\r\n\r\n" + body)
                    return True
            except (ssl.SSLError, ConnectionResetError, BrokenPipeError):
                return name_matches and not trusted


if __name__ == "__main__":
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="unbound-tls-") as work:
        sys.exit(0 if serve(Path(work), sys.argv[1] == "trusted", sys.argv[1] == "named") else 1)
