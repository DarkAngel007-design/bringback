"""The secure link between the Mac's Core and a pretend phone, in both directions."""

import base64
import json
import ssl
import subprocess
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest

from scripts.fake_phone import FakePhone, WrongDevice, fingerprint

CORE = Path(__file__).parents[2] / "mac" / "Core"

pytestmark = pytest.mark.mac

# What a refused connection looks like depends on when the Mac hangs up.
REFUSED = (ssl.SSLError, ConnectionError)


class Mac:
    """Drives the `link-check` tool, which runs the real Core code."""

    def __init__(self, process: subprocess.Popen[str]) -> None:
        self._process = process
        hello = self._read()
        self.fingerprint: str = hello["fingerprint"]
        self.certificate_der = base64.b64decode(hello["certificate"])

    def ask(self, command: str) -> dict[str, Any]:
        assert self._process.stdin is not None
        self._process.stdin.write(command + "\n")
        self._process.stdin.flush()
        return self._read()

    def _read(self) -> dict[str, Any]:
        assert self._process.stdout is not None
        answer: dict[str, Any] = json.loads(self._process.stdout.readline())
        return answer


@pytest.fixture(scope="session")
def link_check() -> Path:
    build = ["swift", "build", "--package-path", str(CORE), "--product", "link-check"]
    subprocess.run(build, check=True)
    folder = subprocess.run(
        [*build, "--show-bin-path"], check=True, capture_output=True, text=True
    ).stdout.strip()
    return Path(folder) / "link-check"


@pytest.fixture
def mac(link_check: Path) -> Iterator[Mac]:
    with subprocess.Popen(
        [link_check], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
    ) as process:
        yield Mac(process)
        process.terminate()


@pytest.fixture
def phone(tmp_path: Path) -> FakePhone:
    return FakePhone.create(tmp_path)


def test_both_sides_compute_the_same_fingerprint(mac: Mac) -> None:
    assert fingerprint(mac.certificate_der) == mac.fingerprint


def test_paired_phone_connects_20_times(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    for _ in range(20):
        reply = phone.hello(port, mac.fingerprint)
        assert (reply.status, reply.body) == (200, b'{"v":1}')


def test_mac_refuses_an_unknown_phone(mac: Mac, phone: FakePhone, tmp_path: Path) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(REFUSED):
        FakePhone.create(tmp_path).hello(port, mac.fingerprint)


def test_mac_refuses_a_phone_that_shows_no_certificate(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(REFUSED):
        phone.hello(port, mac.fingerprint, show_certificate=False)


def test_mac_refuses_old_tls(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(REFUSED):
        phone.hello(port, mac.fingerprint, newest_tls=ssl.TLSVersion.TLSv1_2)


def test_phone_refuses_an_impostor_mac(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(WrongDevice):
        phone.hello(port, phone.fingerprint)


def test_removed_phone_cannot_come_back(mac: Mac, phone: FakePhone) -> None:
    """TLS can resume an earlier session without checking keys again. That must not help here."""
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    context = phone.client_context()
    session = phone.hello(port, mac.fingerprint, context=context).session
    mac.ask(f"forget {phone.fingerprint}")
    with pytest.raises(REFUSED):
        phone.hello(port, mac.fingerprint, context=context)
    with pytest.raises(REFUSED):
        phone.hello(port, mac.fingerprint, context=context, session=session)


def test_mac_connects_to_the_phone(mac: Mac, phone: FakePhone) -> None:
    with phone.serving(mac.certificate_der) as (port, requests):
        assert mac.ask(f"call {port} {phone.fingerprint}") == {"status": 200, "body": '{"v":1}'}
    assert len(requests) == 1


def test_mac_sends_nothing_to_an_impostor_phone(mac: Mac, phone: FakePhone) -> None:
    with phone.serving(mac.certificate_der) as (port, requests):
        assert "error" in mac.ask(f"call {port} {mac.fingerprint}")
    assert requests == []


def test_phone_refuses_an_unknown_mac(mac: Mac, phone: FakePhone) -> None:
    with phone.serving(phone.certificate_der) as (port, requests):
        assert "error" in mac.ask(f"call {port} {phone.fingerprint}")
    assert requests == []
