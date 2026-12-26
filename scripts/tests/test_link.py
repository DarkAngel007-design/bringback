"""The secure link between the Mac's Core and a pretend phone, in both directions."""

import ssl
from pathlib import Path

import pytest

from scripts.fake_phone import FakePhone, WrongDevice, fingerprint
from scripts.tests.conftest import REFUSED, Mac

pytestmark = pytest.mark.mac


def test_both_sides_compute_the_same_fingerprint(mac: Mac) -> None:
    assert fingerprint(mac.certificate_der) == mac.fingerprint


def test_paired_phone_connects_20_times(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    for _ in range(20):
        reply = phone.request(port, mac.fingerprint)
        assert (reply.status, reply.body) == (200, b'{"v":1}')


def test_mac_refuses_an_unknown_phone(mac: Mac, phone: FakePhone, tmp_path: Path) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(REFUSED):
        FakePhone.create(tmp_path).request(port, mac.fingerprint)


def test_mac_refuses_a_phone_that_shows_no_certificate(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(REFUSED):
        phone.request(port, mac.fingerprint, show_certificate=False)


def test_mac_refuses_old_tls(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(REFUSED):
        phone.request(port, mac.fingerprint, newest_tls=ssl.TLSVersion.TLSv1_2)


def test_phone_refuses_an_impostor_mac(mac: Mac, phone: FakePhone) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    with pytest.raises(WrongDevice):
        phone.request(port, phone.fingerprint)


def test_removed_phone_cannot_come_back(mac: Mac, phone: FakePhone) -> None:
    """TLS can resume an earlier session without checking keys again. That must not help here."""
    mac.ask(f"trust {phone.fingerprint}")
    port = mac.ask("serve")["port"]
    context = phone.client_context()
    session = phone.request(port, mac.fingerprint, context=context).session
    mac.ask("forget")
    with pytest.raises(REFUSED):
        phone.request(port, mac.fingerprint, context=context)
    with pytest.raises(REFUSED):
        phone.request(port, mac.fingerprint, context=context, session=session)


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
