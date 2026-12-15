#!/usr/bin/env python3
"""Envía un Access-Request RADIUS SIN el atributo Message-Authenticator.

radclient (FreeRADIUS 3.2.5+) agrega Message-Authenticator automáticamente, así
que no sirve para comprobar que el servidor descarta peticiones sin él
(mitigación de BlastRADIUS, CVE-2024-3596). Este script construye el paquete a
mano según RFC 2865 (solo biblioteca estándar).

Lee RADIUS_HOST, RADIUS_SECRET, RADIUS_USER y RADIUS_PASSWORD del entorno (los
secretos nunca van como argumentos). Imprime "Access-Accept", "Access-Reject" o
"sin-respuesta".
"""
import hashlib
import os
import secrets
import socket
import struct

ACCESS_REQUEST, ACCESS_ACCEPT, ACCESS_REJECT = 1, 2, 3
USER_NAME, USER_PASSWORD = 1, 2


def attribute(attr_type: int, value: bytes) -> bytes:
    return struct.pack("!BB", attr_type, len(value) + 2) + value


def hide_password(password: bytes, secret: bytes, authenticator: bytes) -> bytes:
    """Ofuscación de User-Password (RFC 2865, sección 5.2)."""
    padded = password + b"\x00" * (-len(password) % 16)
    result, previous = b"", authenticator
    for i in range(0, len(padded), 16):
        digest = hashlib.md5(secret + previous).digest()
        block = bytes(a ^ b for a, b in zip(padded[i:i + 16], digest))
        result += block
        previous = block
    return result


def main() -> None:
    host = os.environ.get("RADIUS_HOST", "192.168.50.5")
    secret = os.environ["RADIUS_SECRET"].encode()
    user = os.environ["RADIUS_USER"].encode()
    password = os.environ["RADIUS_PASSWORD"].encode()

    authenticator = secrets.token_bytes(16)
    attrs = attribute(USER_NAME, user) + attribute(
        USER_PASSWORD, hide_password(password, secret, authenticator))
    identifier = secrets.randbelow(256)
    packet = struct.pack("!BBH", ACCESS_REQUEST, identifier, 20 + len(attrs)) + authenticator + attrs

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(3)
        sock.sendto(packet, (host, 1812))
        try:
            reply, _ = sock.recvfrom(4096)
        except socket.timeout:
            print("sin-respuesta")
            return
    code = reply[0]
    print({ACCESS_ACCEPT: "Access-Accept", ACCESS_REJECT: "Access-Reject"}.get(code, f"codigo-{code}"))


if __name__ == "__main__":
    main()
