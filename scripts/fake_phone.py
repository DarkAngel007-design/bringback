"""A pretend Android phone, for testing the Mac without a real one.

It uses Python's own TLS (OpenSSL), not the Mac app's (BoringSSL), so a test that passes shows
that two separate programs agree and not just one library with itself.

To pair with the real app by hand, build it in debug, show the QR code, click "Copy for the Fake
Phone", then run `uv run python -m scripts.fake_phone`.
"""

import datetime
import hashlib
import hmac
import json
import socket
import ssl
import subprocess
import tempfile
import threading
from collections.abc import Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Self

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

TIMEOUT_SECONDS = 5


class WrongDevice(Exception):
    """The other side is not the device we paired with."""


class PairingRefused(Exception):
    """The Mac said no. Holds its reply, with the message and next step to show the person."""

    def __init__(self, reply: dict[str, Any]) -> None:
        super().__init__(reply["message"])
        self.reply = reply


def pairing_code(mac_key: str, phone_key: str, secret: str) -> str:
    """The six digits both screens show. Must match `PairingSecret.code` in Core."""
    message = b"bringback pairing v1" + bytes.fromhex(mac_key) + bytes.fromhex(phone_key)
    digest = hmac.new(bytes.fromhex(secret), message, hashlib.sha256).digest()
    return f"{int.from_bytes(digest[:8], 'big') % 1_000_000:06d}"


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
class Attempt:
    """The Mac accepted the secret. Show the code, then wait for the person at the Mac."""

    code: str
    host: str
    port: int
    mac_key: str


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

    def start_pairing(self, qr_text: str, name: str = "Pixel 8") -> Attempt:
        """Scan the QR code and send the secret, but only to the Mac the code names."""
        qr = json.loads(qr_text)
        body = json.dumps({"v": 1, "secret": qr["secret"], "name": name}).encode()
        host = qr["hosts"][0]
        self._check(self.request(qr["port"], qr["key"], "POST", "/v1/pair", body, host=host))
        code = pairing_code(qr["key"], self.fingerprint, qr["secret"])
        return Attempt(code, host, qr["port"], qr["key"])

    def finish_pairing(self, attempt: Attempt, patience: float = TIMEOUT_SECONDS) -> None:
        """Wait for the answer. A real phone saves the Mac's key only when this returns."""
        self._check(
            self.request(
                attempt.port,
                attempt.mac_key,
                "GET",
                "/v1/pair",
                host=attempt.host,
                patience=patience,
            )
        )

    @staticmethod
    def _check(reply: Reply) -> None:
        answer = json.loads(reply.body)
        if answer.get("state") == "refused":
            raise PairingRefused(answer)
        if reply.status != 200:
            raise ConnectionError(f"unexpected answer {reply.status}")

    def request(
        self,
        port: int,
        expecting: str,
        method: str = "GET",
        path: str = "/v1/hello",
        body: bytes = b"",
        *,
        host: str = "127.0.0.1",
        patience: float = TIMEOUT_SECONDS,
        show_certificate: bool = True,
        newest_tls: ssl.TLSVersion = ssl.TLSVersion.TLSv1_3,
        session: ssl.SSLSession | None = None,
        context: ssl.SSLContext | None = None,
    ) -> Reply:
        """Connect to the Mac, check its key, then send one request."""
        context = context or self.client_context(show_certificate, newest_tls)
        with (
            socket.create_connection((host, port), timeout=patience) as raw,
            context.wrap_socket(raw, session=session) as link,
        ):
            certificate = link.getpeercert(binary_form=True)
            if certificate is None or fingerprint(certificate) != expecting:
                raise WrongDevice
            head_out = (
                f"{method} {path} HTTP/1.1\r\nHost: mac\r\nConnection: close\r\n"
                f"Content-Length: {len(body)}\r\n\r\n"
            )
            link.sendall(head_out.encode() + body)
            answer = b""
            while part := link.recv(65536):
                answer += part
            if not answer:
                raise ConnectionResetError("the Mac closed the connection without answering")
            head, _, content = answer.partition(b"\r\n\r\n")
            return Reply(int(head.split()[1]), content, link.session)

    def client_context(
        self,
        show_certificate: bool = True,
        newest_tls: ssl.TLSVersion = ssl.TLSVersion.TLSv1_3,
    ) -> ssl.SSLContext:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        # Python would check who issued the certificate. `request` checks the saved key instead.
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


def main() -> None:
    """Pair with the Mac app, using the QR text on the clipboard."""
    copied = subprocess.run(["/usr/bin/pbpaste"], check=True, capture_output=True, text=True).stdout
    try:
        json.loads(copied)["secret"]
    except (ValueError, KeyError, TypeError):
        raise SystemExit(
            'The clipboard does not hold a pairing code. Click "Copy for the Fake Phone" first.'
        ) from None
    with tempfile.TemporaryDirectory() as folder:
        phone = FakePhone.create(Path(folder))
        try:
            attempt = phone.start_pairing(copied, "Fake phone")
            print(f"This phone shows: {attempt.code[:3]} {attempt.code[3:]}")
            print("Answer in the Mac's panel. Waiting...", flush=True)
            phone.finish_pairing(attempt, patience=130)
        except PairingRefused as refused:
            reply = refused.reply
            raise SystemExit(f"{reply['message']} {reply['next_step']}") from None
        except OSError as error:
            raise SystemExit(f"Could not reach the Mac: {error}. Show a new code.") from None
    print("Paired.")


if __name__ == "__main__":
    main()
