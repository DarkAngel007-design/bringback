"""A pretend Android phone, for testing the Mac without a real one.

It uses Python's own TLS (OpenSSL), not the Mac app's (BoringSSL), so a test that passes shows
that two separate programs agree and not just one library with itself.
"""

import datetime
import hashlib
import socket
import ssl
import threading
from collections.abc import Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Self

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

HELLO = b"GET /v1/hello HTTP/1.1\r\nHost: device\r\nConnection: close\r\n\r\n"
TIMEOUT_SECONDS = 5


class WrongDevice(Exception):
    """The other side is not the device we paired with."""


def fingerprint(certificate_der: bytes) -> str:
    """The SHA-256 of the certificate's public key. Must match `Fingerprint` in Core."""
    key = x509.load_der_x509_certificate(certificate_der).public_key()
    encoded = key.public_bytes(
        serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    return hashlib.sha256(encoded).hexdigest()


@dataclass(frozen=True)
class Reply:
    status: int
    body: bytes
    session: ssl.SSLSession | None


@dataclass(frozen=True)
class FakePhone:
    pem: Path  # the private key and certificate, in one file
    certificate_der: bytes

    @classmethod
    def create(cls, folder: Path) -> Self:
        key = ec.generate_private_key(ec.SECP256R1())
        name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Fake phone")])
        now = datetime.datetime.now(datetime.UTC)
        certificate = (
            x509.CertificateBuilder()
            .subject_name(name)
            .issuer_name(name)
            .public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - datetime.timedelta(days=1))
            .not_valid_after(now + datetime.timedelta(days=30))
            .sign(key, hashes.SHA256())
        )
        pem = folder / f"{certificate.serial_number}.pem"
        pem.touch(mode=0o600)
        pem.write_bytes(
            key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
            + certificate.public_bytes(serialization.Encoding.PEM)
        )
        return cls(pem, certificate.public_bytes(serialization.Encoding.DER))

    @property
    def fingerprint(self) -> str:
        return fingerprint(self.certificate_der)

    def hello(
        self,
        port: int,
        expecting: str,
        *,
        show_certificate: bool = True,
        newest_tls: ssl.TLSVersion = ssl.TLSVersion.TLSv1_3,
        session: ssl.SSLSession | None = None,
        context: ssl.SSLContext | None = None,
    ) -> Reply:
        """Connect to the Mac, check its key, then say hello."""
        context = context or self.client_context(show_certificate, newest_tls)
        with (
            socket.create_connection(("127.0.0.1", port), timeout=TIMEOUT_SECONDS) as raw,
            context.wrap_socket(raw, session=session) as link,
        ):
            certificate = link.getpeercert(binary_form=True)
            if certificate is None or fingerprint(certificate) != expecting:
                raise WrongDevice
            link.sendall(HELLO)
            answer = b""
            while part := link.recv(65536):
                answer += part
            if not answer:
                raise ConnectionResetError("the Mac closed the connection without answering")
            head, _, body = answer.partition(b"\r\n\r\n")
            return Reply(int(head.split()[1]), body, link.session)

    def client_context(
        self,
        show_certificate: bool = True,
        newest_tls: ssl.TLSVersion = ssl.TLSVersion.TLSv1_3,
    ) -> ssl.SSLContext:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        # Python would check who issued the certificate. `hello` checks the saved key instead.
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
        context.maximum_version = newest_tls
        if show_certificate:
            context.load_cert_chain(self.pem)
        return context

    @contextmanager
    def serving(self, trusted_certificate_der: bytes) -> Iterator[tuple[int, list[bytes]]]:
        """Run the phone's own server. Yields its port and the requests it has received."""
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_3
        context.load_cert_chain(self.pem)
        context.verify_mode = ssl.CERT_REQUIRED
        context.verify_flags |= ssl.VERIFY_X509_PARTIAL_CHAIN
        context.load_verify_locations(cadata=trusted_certificate_der)
        requests: list[bytes] = []

        def answer(listener: socket.socket) -> None:
            while True:
                try:
                    raw, _ = listener.accept()
                except OSError:
                    return  # the listener was closed, so the test is over
                raw.settimeout(TIMEOUT_SECONDS)
                try:
                    with context.wrap_socket(raw, server_side=True) as link:
                        if request := link.recv(65536):
                            requests.append(request)
                            link.sendall(
                                b"HTTP/1.1 200 OK\r\nContent-Length: 7\r\n"
                                b'Connection: close\r\n\r\n{"v":1}'
                            )
                except OSError:
                    raw.close()  # a refused device, which is what some tests want

        with socket.create_server(("127.0.0.1", 0)) as listener:
            thread = threading.Thread(target=answer, args=(listener,), daemon=True)
            thread.start()
            try:
                yield listener.getsockname()[1], requests
            finally:
                listener.close()
