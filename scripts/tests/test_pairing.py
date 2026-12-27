"""Pairing between the Mac's Core and a pretend phone, and attempts to cheat it."""

import json
import threading
import time
from pathlib import Path

import pytest
from jsonschema import Draft202012Validator

from protocol.tests.test_examples import EXAMPLES, REGISTRY, SCHEMAS, load
from scripts.fake_phone import FakePhone, PairingRefused, WrongDevice, pairing_code
from scripts.tests.conftest import REFUSED, Mac


def check(message_type: str, message: object) -> None:
    schema = load(SCHEMAS / f"{message_type}.schema.json")
    Draft202012Validator(schema, registry=REGISTRY).validate(message)


def refusal(error: pytest.ExceptionInfo[PairingRefused]) -> str:
    """The reply must be one the phone can show: valid, with a message and a next step."""
    check("pair.reply", error.value.reply)
    return str(error.value.reply["message"])


def test_codes_match_the_shared_examples() -> None:
    rows = json.loads((EXAMPLES / "pairing-codes.json").read_text())
    assert rows
    for row in rows:
        assert pairing_code(row["mac_key"], row["phone_key"], row["secret"]) == row["code"]


@pytest.mark.mac
def test_pairing_works_and_only_after_the_click(mac: Mac, phone: FakePhone) -> None:
    server = mac.ask("serve")["port"]
    qr = mac.ask("pair 60")["qr"]
    check("pair.qr", json.loads(qr))
    attempt = phone.start_pairing(qr, "My phone")
    assert mac.ask("event") == {"event": "compare", "name": "My phone", "code": attempt.code}

    # The secret alone is not enough. Nobody has clicked yet.
    with pytest.raises(REFUSED):
        phone.request(server, mac.fingerprint)

    assert mac.ask("confirm") == {"ok": True}
    phone.finish_pairing(attempt)
    assert mac.ask("event") == {"event": "paired", "name": "My phone"}
    assert mac.ask("phone") == {"key": phone.fingerprint, "name": "My phone"}
    assert phone.request(server, mac.fingerprint).status == 200


@pytest.mark.mac
def test_phone_hears_the_answer_while_it_waits(mac: Mac, phone: FakePhone) -> None:
    attempt = phone.start_pairing(mac.ask("pair 60")["qr"])
    done: list[bool] = []

    def wait() -> None:
        phone.finish_pairing(attempt)
        done.append(True)

    waiting = threading.Thread(target=wait, daemon=True)
    waiting.start()
    time.sleep(0.3)
    assert done == []  # still waiting for the person
    mac.ask("confirm")
    waiting.join(timeout=5)
    assert done == [True]


@pytest.mark.mac
def test_declined_phone_is_told_and_not_trusted(mac: Mac, phone: FakePhone) -> None:
    server = mac.ask("serve")["port"]
    attempt = phone.start_pairing(mac.ask("pair 60")["qr"])
    mac.ask("decline")
    with pytest.raises(PairingRefused) as error:
        phone.finish_pairing(attempt)
    assert "cancelled" in refusal(error)
    assert mac.ask("phone")["key"] == ""
    with pytest.raises(REFUSED):
        phone.request(server, mac.fingerprint)


@pytest.mark.mac
def test_second_phone_cannot_use_the_same_code(mac: Mac, phone: FakePhone, tmp_path: Path) -> None:
    """Someone photographs the QR code. Whoever is second gets an error and no digits."""
    qr = mac.ask("pair 60")["qr"]
    attempt = phone.start_pairing(qr)
    other = FakePhone.create(tmp_path)
    with pytest.raises(PairingRefused) as error:
        other.start_pairing(qr)
    assert "already used" in refusal(error)
    with pytest.raises(PairingRefused):
        other.finish_pairing(attempt)
    mac.ask("confirm")
    phone.finish_pairing(attempt)
    with pytest.raises(PairingRefused):
        other.start_pairing(qr)
    assert mac.ask("phone")["key"] == phone.fingerprint


@pytest.mark.mac
def test_guessing_the_secret_fails_and_does_not_block_the_real_phone(
    mac: Mac, phone: FakePhone, tmp_path: Path
) -> None:
    qr = mac.ask("pair 60")["qr"]
    guess = json.dumps(json.loads(qr) | {"secret": "0" * 32})
    with pytest.raises(PairingRefused) as error:
        FakePhone.create(tmp_path).start_pairing(guess)
    assert "not the one" in refusal(error)
    attempt = phone.start_pairing(qr)
    assert mac.ask("event")["code"] == attempt.code


@pytest.mark.mac
def test_same_phone_may_ask_again(mac: Mac, phone: FakePhone) -> None:
    """The first reply can get lost on bad Wi-Fi."""
    qr = mac.ask("pair 60")["qr"]
    assert phone.start_pairing(qr) == phone.start_pairing(qr)


@pytest.mark.mac
def test_code_expires(mac: Mac, phone: FakePhone) -> None:
    qr = mac.ask("pair 0.2")["qr"]
    assert mac.ask("event") == {"event": "expired"}
    with pytest.raises(PairingRefused) as error:
        phone.start_pairing(qr)
    assert "expired" in refusal(error)


@pytest.mark.mac
def test_unanswered_question_expires(mac: Mac, phone: FakePhone) -> None:
    attempt = phone.start_pairing(mac.ask("pair 0.5")["qr"])
    with pytest.raises(PairingRefused) as error:
        phone.finish_pairing(attempt)
    assert "expired" in refusal(error)
    assert "nothingToConfirm" in mac.ask("confirm")["error"]
    assert mac.ask("phone")["key"] == ""


@pytest.mark.mac
def test_phone_keeps_the_secret_from_an_impostor_mac(mac: Mac, phone: FakePhone) -> None:
    qr = json.dumps(json.loads(mac.ask("pair 60")["qr"]) | {"key": phone.fingerprint})
    with pytest.raises(WrongDevice):
        phone.start_pairing(qr)


@pytest.mark.mac
def test_a_new_phone_is_used_and_the_old_one_waits(
    mac: Mac, phone: FakePhone, tmp_path: Path
) -> None:
    server = mac.ask("serve")["port"]
    new = FakePhone.create(tmp_path)
    keys = []
    for device in (phone, new):
        attempt = device.start_pairing(mac.ask("pair 60")["qr"])
        mac.ask("confirm")
        device.finish_pairing(attempt)
        assert device.request(server, mac.fingerprint).status == 200
        keys.append(mac.ask("phone")["key"])
    # Still saved, but it gets nothing while the other one is in use.
    assert phone.request(server, mac.fingerprint).status == 409
    mac.ask(f"use {keys[0]}")
    assert phone.request(server, mac.fingerprint).status == 200
    assert new.request(server, mac.fingerprint).status == 409


@pytest.mark.mac
@pytest.mark.parametrize("body", [b"", b"nonsense", b'{"v":1}', b"[" * 4000])
def test_nonsense_is_refused_politely(mac: Mac, phone: FakePhone, body: bytes) -> None:
    qr = json.loads(mac.ask("pair 60")["qr"])
    reply = phone.request(qr["port"], qr["key"], "POST", "/v1/pair", body)
    assert reply.status == 403
    check("pair.reply", json.loads(reply.body))


@pytest.mark.mac
def test_pairing_port_does_nothing_else(mac: Mac, phone: FakePhone) -> None:
    qr = json.loads(mac.ask("pair 60")["qr"])
    assert phone.request(qr["port"], qr["key"]).status == 404
    # Far longer than any pairing message, so the Mac says no without keeping it.
    assert phone.request(qr["port"], qr["key"], "POST", "/v1/pair", b"x" * 100_000).status == 403
