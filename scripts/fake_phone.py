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
import shlex
import socket
import ssl
import subprocess
import tempfile
import threading
import uuid
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Self

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

TIMEOUT_SECONDS = 5


class WrongDevice(Exception):
    """The other side is not the device we paired with."""


class Dropped(Exception):
    """The test asked for the connection to be lost here."""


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
    certificate: bytes


@dataclass(frozen=True)
class Attempt:
    """The Mac accepted the secret. Show the code, then wait for the person at the Mac."""

    code: str
    host: str
    port: int
    mac_key: str
    mac_certificate: bytes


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
        reply = self.request(qr["port"], qr["key"], "POST", "/v1/pair", body, host=host)
        self._check(reply)
        code = pairing_code(qr["key"], self.fingerprint, qr["secret"])
        return Attempt(code, host, qr["port"], qr["key"], reply.certificate)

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
        headers: str = "",
        stop_after: int | None = None,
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
                f"{headers}Content-Length: {len(body)}\r\n\r\n"
            )
            link.sendall(head_out.encode())
            if stop_after is not None:
                link.sendall(body[:stop_after])
                raise Dropped
            link.sendall(body)
            answer = b""
            while part := link.recv(65536):
                answer += part
            if not answer:
                raise ConnectionResetError("the Mac closed the connection without answering")
            head, _, content = answer.partition(b"\r\n\r\n")
            return Reply(int(head.split()[1]), content, link.session, certificate)

    def offer(
        self, port: int, expecting: str, file: "Outgoing", host: str = "127.0.0.1"
    ) -> dict[str, Any]:
        """Tell the Mac about a file. The answer says where to start."""
        reply = self.request(
            port, expecting, "POST", "/v1/files", file.message(), host=host, patience=60
        )
        answer: dict[str, Any] = json.loads(reply.body)
        return answer

    def upload(
        self,
        port: int,
        expecting: str,
        file: "Outgoing",
        offset: int,
        stop_after: int | None = None,
        host: str = "127.0.0.1",
    ) -> dict[str, Any]:
        reply = self.request(
            port,
            expecting,
            "PUT",
            f"/v1/files/{file.file_id}",
            file.content[offset:],
            headers=f"Upload-Offset: {offset}\r\n",
            stop_after=stop_after,
            host=host,
            patience=60,
        )
        answer: dict[str, Any] = json.loads(reply.body)
        return answer

    def send(
        self, port: int, expecting: str, file: "Outgoing", host: str = "127.0.0.1"
    ) -> dict[str, Any]:
        """Send a whole file, continuing from wherever the Mac says."""
        answer = self.offer(port, expecting, file, host)
        if answer["state"] == "send":
            answer = self.upload(port, expecting, file, answer["offset"], host=host)
        return answer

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
    def serving(
        self,
        trusted_certificate_der: bytes,
        respond: "Callable[[ssl.SSLSocket], None] | None" = None,
        address: str = "127.0.0.1",
    ) -> Iterator[tuple[int, list[bytes]]]:
        """Run the phone's own server. Yields its port and the requests it has received.

        `respond` takes over each connection, for tests that need more than a hello. `address` is
        where to listen, and an empty one means everywhere.
        """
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
                        if respond:
                            respond(link)
                        elif request := link.recv(65536):
                            requests.append(request)
                            link.sendall(
                                b"HTTP/1.1 200 OK\r\nContent-Length: 7\r\n"
                                b'Connection: close\r\n\r\n{"v":1}'
                            )
                except OSError:
                    raw.close()  # a refused device, which is what some tests want

        with socket.create_server((address, 0)) as listener:
            thread = threading.Thread(target=answer, args=(listener,), daemon=True)
            thread.start()
            try:
                yield listener.getsockname()[1], requests
            finally:
                listener.close()

    @contextmanager
    def announced(self, port: int) -> Iterator[None]:
        """Tell the local network where this phone is, with the tool that comes with macOS."""
        name, hint = f"phone-{self.fingerprint[:6]}", f"id={self.fingerprint[:16]}"
        command = ["/usr/bin/dns-sd", "-R", name, "_bringback._tcp", "local", str(port), hint]
        with subprocess.Popen(command, stdout=subprocess.DEVNULL) as process:  # noqa: S603 our own values
            try:
                yield
            finally:
                process.terminate()


@dataclass
class Outgoing:
    """A file on the phone that is being sent to the Mac."""

    name: str
    content: bytes
    file_id: str = field(default_factory=lambda: f"file_{uuid.uuid4().hex}")
    sha256: str | None = None  # set this to lie about the content

    def message(self) -> bytes:
        body = {
            "file_id": self.file_id,
            "name": self.name,
            "size_bytes": len(self.content),
            "sha256": self.sha256 or hashlib.sha256(self.content).hexdigest(),
            "mime_type": "application/octet-stream",
        }
        return json.dumps(
            {"v": 1, "type": "file.offer", "id": f"msg_{uuid.uuid4().hex}", "body": body}
        ).encode()


@dataclass
class Inbox:
    """The phone's side of receiving. It can lose connections and damage files on purpose."""

    drop_after: list[int] = field(default_factory=list)  # bytes to take before each lost connection
    damage: int = 0  # how many finished files to call damaged
    refuse: bool = False
    offers: list[dict[str, Any]] = field(default_factory=list)
    partial: dict[str, bytearray] = field(default_factory=dict)
    finished: dict[str, bytes] = field(default_factory=dict)
    on_finish: Callable[[str, bytes], None] | None = None

    def respond(self, link: ssl.SSLSocket) -> None:
        buffer = b""
        while b"\r\n\r\n" not in buffer:
            part = link.recv(65536)
            if not part:
                return
            buffer += part
        head, _, rest = buffer.partition(b"\r\n\r\n")
        request, *lines = head.decode().split("\r\n")
        headers = {k.lower(): v.strip() for k, v in (line.split(":", 1) for line in lines)}
        length = int(headers.get("content-length", "0"))
        method, path, _ = request.split()
        if method == "POST":
            while len(rest) < length:
                rest += link.recv(65536)
            answer = self._offer(json.loads(rest))
        else:
            taken = self._take(
                link, path.rsplit("/", 1)[1], int(headers["upload-offset"]), rest, length
            )
            if taken is None:
                return
            answer = taken
        body = json.dumps({"v": 1, **answer}).encode()
        link.sendall(
            f"HTTP/1.1 200 OK\r\nContent-Length: {len(body)}\r\nConnection: close\r\n\r\n".encode()
            + body
        )

    def _offer(self, message: dict[str, Any]) -> dict[str, Any]:
        self.offers.append(message)
        if self.refuse:
            return {
                "state": "refused",
                "message": "The phone is full.",
                "next_step": "Free up space.",
            }
        file_id = message["body"]["file_id"]
        if file_id in self.finished:
            return {"state": "done"}
        return {"state": "send", "offset": len(self.partial.setdefault(file_id, bytearray()))}

    def _take(
        self, link: ssl.SSLSocket, file_id: str, offset: int, first: bytes, length: int
    ) -> dict[str, Any] | None:
        have = self.partial[file_id]
        if offset != len(have):
            return {"state": "send", "offset": len(have)}
        limit = self.drop_after.pop(0) if self.drop_after else None
        have += first
        while len(have) < offset + length:
            if limit is not None and len(have) - offset >= limit:
                return None
            part = link.recv(65536)
            if not part:
                return None
            have += part
        offer = next(o["body"] for o in self.offers if o["body"]["file_id"] == file_id)
        if self.damage or hashlib.sha256(have).hexdigest() != offer["sha256"]:
            self.damage = max(0, self.damage - 1)
            have.clear()
            return {"state": "send", "offset": 0}
        self.finished[file_id] = bytes(have)
        if self.on_finish:
            self.on_finish(offer["name"], self.finished[file_id])
        return {"state": "done"}


def find_mac(mac_key: str) -> tuple[str, int]:
    """Look up where the Mac is, with the tool that comes with macOS."""
    command = ["/usr/bin/dns-sd", "-L", f"mac-{mac_key[:6]}", "_bringback._tcp", "local"]
    with subprocess.Popen(command, stdout=subprocess.PIPE, text=True) as process:  # noqa: S603 our own values
        stop = threading.Timer(TIMEOUT_SECONDS, process.terminate)
        stop.start()
        try:
            assert process.stdout is not None  # noqa: S101 we asked for a pipe
            for line in process.stdout:
                if "can be reached at" in line:
                    host, port = line.split("can be reached at")[1].split()[0].rsplit(":", 1)
                    return host.rstrip("."), int(port)
        finally:
            stop.cancel()
            process.terminate()
    raise ConnectionError("the Mac is not on this network")


def send_file(phone: FakePhone, mac_key: str, path: Path) -> None:
    try:
        host, port = find_mac(mac_key)
        answer = phone.send(port, mac_key, Outgoing(path.name, path.read_bytes()), host=host)
    except (OSError, WrongDevice) as error:
        print(f"Could not send {path.name}: {error}", flush=True)
        return
    if answer["state"] == "refused":
        print(f"{answer['message']} {answer['next_step']}", flush=True)
    else:
        print(f"Sent {path.name}", flush=True)


def receive_files(phone: FakePhone, mac_key: str, mac_certificate: bytes) -> None:
    """Stay on the network: save what the Mac sends, and send what the person types."""
    folder = Path.home() / "Downloads" / "Fake phone"
    folder.mkdir(parents=True, exist_ok=True)

    def save(name: str, content: bytes) -> None:
        # The name comes from the network, so keep only its last part.
        (folder / Path(name).name).write_bytes(content)
        print(f"Received {name} ({len(content):,} bytes)", flush=True)

    inbox = Inbox(on_finish=save)
    with (
        phone.serving(mac_certificate, inbox.respond, address="") as (port, _),
        phone.announced(port),
    ):
        print(f"Ready for files. They are saved in {folder}.")
        print("To send one to the Mac, drag it into this window and press Return.")
        print("Press Control-C to stop.", flush=True)
        try:
            while True:
                for path in shlex.split(input()):
                    send_file(phone, mac_key, Path(path))
        except (KeyboardInterrupt, EOFError):
            print("Stopped.")


def main() -> None:
    """Pair with the Mac app, using the QR text on the clipboard. Then receive files."""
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
        receive_files(phone, attempt.mac_key, attempt.mac_certificate)


if __name__ == "__main__":
    main()
