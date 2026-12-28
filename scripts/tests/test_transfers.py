"""Files between the Mac's Core and a pretend phone, in both directions, and everything that can
go wrong on the way."""

import hashlib
import json
import os
import subprocess
import threading
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest
from jsonschema import Draft202012Validator

from protocol.tests.test_examples import REGISTRY, SCHEMAS, load
from scripts.fake_phone import Dropped, FakePhone, Inbox, Outgoing, find_mac
from scripts.tests.conftest import REFUSED, Mac

pytestmark = pytest.mark.mac

MB = 1_000_000


def check(message_type: str, message: object) -> None:
    schema = load(SCHEMAS / f"{message_type}.schema.json")
    Draft202012Validator(schema, registry=REGISTRY).validate(message)


def visible(folder: Path) -> dict[str, bytes]:
    """What the person sees in the folder. Half-finished files must never show up here."""
    return {p.name: p.read_bytes() for p in folder.iterdir() if not p.name.startswith(".")}


@pytest.fixture
def folder(tmp_path: Path) -> Path:
    return tmp_path / "Received files"


@pytest.fixture
def port(mac: Mac, phone: FakePhone, folder: Path) -> int:
    mac.ask(f"trust {phone.fingerprint}")
    assert mac.ask(f"receive real {folder}") == {"ok": True}
    listening: int = mac.ask("serve")["port"]
    return listening


# Phone to Mac


def test_20_files_in_a_row(mac: Mac, phone: FakePhone, port: int, folder: Path) -> None:
    files = {f"photo {n}.jpg": os.urandom(n * 50_000) for n in range(20)}
    for name, content in files.items():
        answer = phone.send(port, mac.fingerprint, Outgoing(name, content))
        check("file.reply", answer)
        assert answer["state"] == "done"
    assert visible(folder) == files


@pytest.mark.parametrize(
    ("name", "saved"),
    [
        ("film.mkv", "film.mkv"),
        ("app.apk", "app.apk"),
        ("no ending", "no ending"),
        ("archive.tar.gz", "archive.tar.gz"),
        ("données été.txt", "données été.txt"),
        ("写真 📷.heic", "写真 📷.heic"),
        # A leading dot would hide the file, so the Mac keeps it visible. See decision 072.
        (".hidden", "_.hidden"),
    ],
)
def test_any_type_of_file(
    mac: Mac, phone: FakePhone, port: int, folder: Path, name: str, saved: str
) -> None:
    content = os.urandom(1000)
    assert phone.send(port, mac.fingerprint, Outgoing(name, content))["state"] == "done"
    assert (folder / saved).read_bytes() == content


def test_lost_connection_continues_where_it_stopped(
    mac: Mac, phone: FakePhone, port: int, folder: Path
) -> None:
    file = Outgoing("film.mp4", os.urandom(5 * MB))
    reached = 0
    for _ in range(3):
        assert phone.offer(port, mac.fingerprint, file) == {
            "v": 1,
            "state": "send",
            "offset": reached,
        }
        with pytest.raises(Dropped):
            phone.upload(port, mac.fingerprint, file, reached, stop_after=MB)
        assert visible(folder) == {}
        reached = arrived(phone, port, mac, file, at_least=reached + MB)
    assert phone.send(port, mac.fingerprint, file)["state"] == "done"
    assert visible(folder) == {"film.mp4": file.content}


def arrived(phone: FakePhone, port: int, mac: Mac, file: Outgoing, at_least: int) -> int:
    """The Mac may still be writing the last bytes when the phone notices the drop."""
    for _ in range(100):
        offset: int = phone.offer(port, mac.fingerprint, file)["offset"]
        if offset >= at_least:
            return offset
        # Offering again makes the Mac stop reading the old connection, so send the rest.
        with pytest.raises(Dropped):
            phone.upload(port, mac.fingerprint, file, offset, stop_after=at_least - offset)
    raise AssertionError("the Mac never caught up")


def test_continues_after_the_app_was_killed(
    link_check: Path, phone: FakePhone, folder: Path
) -> None:
    file = Outgoing("film.mp4", os.urandom(3 * MB))

    def start() -> tuple[Mac, int]:
        process = subprocess.Popen(
            [link_check], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
        )
        mac = Mac(process)
        mac.ask(f"trust {phone.fingerprint}")
        mac.ask(f"receive real {folder}")
        return mac, mac.ask("serve")["port"]

    mac, port = start()
    phone.offer(port, mac.fingerprint, file)
    with pytest.raises(Dropped):
        phone.upload(port, mac.fingerprint, file, 0, stop_after=2 * MB)
    reached = arrived(phone, port, mac, file, at_least=2 * MB)
    mac.kill()

    mac, port = start()
    assert phone.offer(port, mac.fingerprint, file)["offset"] == reached
    assert phone.send(port, mac.fingerprint, file)["state"] == "done"
    assert visible(folder) == {"film.mp4": file.content}
    mac.kill()


def test_damaged_file_is_never_shown(mac: Mac, phone: FakePhone, port: int, folder: Path) -> None:
    file = Outgoing(
        "photo.jpg", b"what arrived", sha256=hashlib.sha256(b"what was sent").hexdigest()
    )
    assert phone.send(port, mac.fingerprint, file) == {"v": 1, "state": "send", "offset": 0}
    assert visible(folder) == {}


def forget(phone: FakePhone, port: int, mac: Mac, file_id: str) -> int:
    return phone.request(port, mac.fingerprint, "DELETE", f"/v1/files/{file_id}").status


def test_cancelled_file_leaves_nothing_behind(
    mac: Mac, phone: FakePhone, port: int, folder: Path
) -> None:
    file = Outgoing("film.mp4", os.urandom(3 * MB))
    phone.offer(port, mac.fingerprint, file)
    with pytest.raises(Dropped):
        phone.upload(port, mac.fingerprint, file, 0, stop_after=2 * MB)
    arrived(phone, port, mac, file, at_least=2 * MB)
    assert forget(phone, port, mac, file.file_id) == 200
    assert list((folder / ".arriving").iterdir()) == []
    assert forget(phone, port, mac, file.file_id) == 404
    # The person may change their mind. Then it starts from the beginning.
    assert phone.offer(port, mac.fingerprint, file)["offset"] == 0
    assert phone.send(port, mac.fingerprint, file)["state"] == "done"
    assert visible(folder) == {"film.mp4": file.content}


def test_a_file_that_has_arrived_cannot_be_taken_back(
    mac: Mac, phone: FakePhone, port: int, folder: Path
) -> None:
    file = Outgoing("photo.jpg", b"content")
    assert phone.send(port, mac.fingerprint, file)["state"] == "done"
    assert forget(phone, port, mac, file.file_id) == 404
    assert visible(folder) == {"photo.jpg": b"content"}


def test_only_its_own_phone_can_cancel_a_file(
    mac: Mac, phone: FakePhone, port: int, folder: Path, tmp_path: Path
) -> None:
    file = Outgoing("film.mp4", os.urandom(MB))
    assert phone.offer(port, mac.fingerprint, file)["state"] == "send"
    # Paired as well, and now the one in use.
    other = FakePhone.create(tmp_path)
    mac.ask(f"trust {other.fingerprint}")
    assert forget(other, port, mac, file.file_id) == 404
    assert (folder / ".arriving" / file.file_id / "data").exists()


@pytest.mark.parametrize("file_id", ["", "..", "file_../../x", "file_%2e%2e", "other_1"])
def test_cancelling_cannot_reach_other_folders(
    mac: Mac, phone: FakePhone, port: int, folder: Path, file_id: str
) -> None:
    phone.send(port, mac.fingerprint, Outgoing("photo.jpg", b"content"))
    assert forget(phone, port, mac, file_id) == 404
    assert visible(folder) == {"photo.jpg": b"content"}


def test_same_name_never_replaces_a_file(
    mac: Mac, phone: FakePhone, port: int, folder: Path
) -> None:
    for content in (b"one", b"two", b"three"):
        phone.send(port, mac.fingerprint, Outgoing("photo.jpg", content))
    assert visible(folder) == {"photo.jpg": b"one", "photo 2.jpg": b"two", "photo 3.jpg": b"three"}


def test_lost_answer_does_not_make_a_second_copy(
    mac: Mac, phone: FakePhone, port: int, folder: Path
) -> None:
    file = Outgoing("photo.jpg", b"content")
    assert phone.send(port, mac.fingerprint, file)["state"] == "done"
    assert phone.send(port, mac.fingerprint, file)["state"] == "done"
    assert visible(folder) == {"photo.jpg": b"content"}


def test_full_disk_is_refused_before_anything_is_sent(
    mac: Mac, phone: FakePhone, folder: Path
) -> None:
    mac.ask(f"trust {phone.fingerprint}")
    mac.ask(f"receive {105 * MB} {folder}")  # 100 MB is always kept free
    port = mac.ask("serve")["port"]
    answer = phone.offer(port, mac.fingerprint, Outgoing("film.mp4", bytes(8 * MB)))
    check("file.reply", answer)
    assert answer["state"] == "refused"
    assert "3 MB more is needed" in answer["message"]
    assert phone.send(port, mac.fingerprint, Outgoing("small.txt", b"fits"))["state"] == "done"


def test_disk_that_fills_up_on_the_way(
    mac: Mac, phone: FakePhone, tmp_path: Path, request: pytest.FixtureRequest
) -> None:
    """A real, tiny disk. The Mac is told it has plenty of space, so it finds out the hard way."""
    image, disk = tmp_path / "tiny.dmg", tmp_path / "disk"
    quiet = {"check": True, "capture_output": True}
    subprocess.run(["hdiutil", "create", "-size", "8m", "-fs", "HFS+", str(image)], **quiet)
    subprocess.run(
        ["hdiutil", "attach", str(image), "-nobrowse", "-mountpoint", str(disk)], **quiet
    )
    request.addfinalizer(
        lambda: subprocess.run(["hdiutil", "detach", "-force", str(disk)], **quiet)
    )
    mac.ask(f"trust {phone.fingerprint}")
    mac.ask(f"receive {10**12} {disk}")
    port = mac.ask("serve")["port"]
    file = Outgoing("film.mp4", os.urandom(12 * MB))
    answer = phone.send(port, mac.fingerprint, file)
    check("file.reply", answer)
    assert answer["state"] == "refused"
    assert "not enough free space" in answer["message"]
    assert "film.mp4" not in visible(disk)
    # What arrived is kept, and the count still matches the disk after the failed write.
    offset = phone.offer(port, mac.fingerprint, file)["offset"]
    kept = next((disk / ".arriving").glob("*/data")).read_bytes()
    assert offset == len(kept) > 0
    assert file.content.startswith(kept)


@pytest.mark.parametrize("name", ["../escape.txt", "/etc/passwd", "..", "a/b", "a\\b", "a\nb", ""])
def test_name_that_is_a_path_is_refused(
    mac: Mac, phone: FakePhone, port: int, folder: Path, name: str
) -> None:
    assert phone.offer(port, mac.fingerprint, Outgoing(name, b"x"))["state"] == "refused"
    assert not (folder.parent / "escape.txt").exists()
    assert visible(folder) == {}


@pytest.mark.parametrize("file_id", ["file_../../x", "file_a/b", "other_1", "file_%2e%2e"])
def test_id_that_is_a_path_is_refused(mac: Mac, phone: FakePhone, port: int, file_id: str) -> None:
    file = Outgoing("a.txt", b"x", file_id=file_id)
    assert phone.offer(port, mac.fingerprint, file)["state"] == "refused"
    assert phone.request(
        port, mac.fingerprint, "PUT", f"/v1/files/{file_id}", b"x", headers="Upload-Offset: 0\r\n"
    ).status in (404, 409)


def test_bytes_from_the_wrong_place_are_not_taken(
    mac: Mac, phone: FakePhone, port: int, folder: Path
) -> None:
    file = Outgoing("a.txt", b"0123456789")
    phone.offer(port, mac.fingerprint, file)
    assert phone.upload(port, mac.fingerprint, file, 5) == {"v": 1, "state": "send", "offset": 0}
    assert phone.send(port, mac.fingerprint, file)["state"] == "done"
    assert visible(folder) == {"a.txt": file.content}


def test_id_cannot_be_reused_for_another_file(mac: Mac, phone: FakePhone, port: int) -> None:
    first = Outgoing("a.txt", b"first")
    phone.offer(port, mac.fingerprint, first)
    second = Outgoing("b.txt", b"second", file_id=first.file_id)
    assert phone.offer(port, mac.fingerprint, second)["state"] == "refused"


def test_bytes_nobody_offered_are_refused(mac: Mac, phone: FakePhone, port: int) -> None:
    file = Outgoing("a.txt", b"x")
    assert (
        phone.request(
            port,
            mac.fingerprint,
            "PUT",
            f"/v1/files/{file.file_id}",
            b"x",
            headers="Upload-Offset: 0\r\n",
        ).status
        == 404
    )


def test_more_bytes_than_offered_are_refused(
    mac: Mac, phone: FakePhone, port: int, folder: Path
) -> None:
    file = Outgoing("a.txt", b"short")
    phone.offer(port, mac.fingerprint, file)
    file.content = b"much longer than it said"
    assert phone.upload(port, mac.fingerprint, file, 0)["state"] == "refused"
    assert visible(folder) == {}


def test_unknown_phone_cannot_send(
    mac: Mac, phone: FakePhone, port: int, folder: Path, tmp_path: Path
) -> None:
    with pytest.raises(REFUSED):
        FakePhone.create(tmp_path).offer(port, mac.fingerprint, Outgoing("a.txt", b"x"))
    assert visible(folder) == {}


def test_several_files_at_once(mac: Mac, phone: FakePhone, port: int, folder: Path) -> None:
    files = {f"{n}.bin": os.urandom(2 * MB) for n in range(6)}
    threads = [
        threading.Thread(target=phone.send, args=(port, mac.fingerprint, Outgoing(name, content)))
        for name, content in files.items()
    ]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(timeout=30)
    assert visible(folder) == files


# Mac to phone

Send = Callable[..., dict[str, Any]]


@pytest.fixture
def send(mac: Mac, phone: FakePhone, tmp_path: Path) -> Send:
    def run(inbox: Inbox, content: bytes, name: str = "my file.bin") -> dict[str, Any]:
        path = tmp_path / name
        path.write_bytes(content)
        with phone.serving(mac.certificate_der, inbox.respond) as (port, _):
            return mac.ask(f"send {port} {phone.fingerprint} {path}")

    return run


def test_mac_sends_a_file(send: Send) -> None:
    inbox, content = Inbox(), os.urandom(3 * MB)
    assert send(inbox, content, "données.pdf") == {"ok": True}
    assert list(inbox.finished.values()) == [content]
    check("file.offer", inbox.offers[0])
    assert inbox.offers[0]["body"]["mime_type"] == "application/pdf"


def test_mac_sends_an_empty_file(send: Send) -> None:
    inbox = Inbox()
    assert send(inbox, b"") == {"ok": True}
    assert list(inbox.finished.values()) == [b""]


def test_mac_keeps_going_when_the_connection_keeps_dropping(send: Send) -> None:
    """More drops than it allows without progress. Each one got further, so it must not give up."""
    inbox, content = Inbox(drop_after=[MB] * 8), os.urandom(10 * MB)
    assert send(inbox, content) == {"ok": True}
    assert list(inbox.finished.values()) == [content]
    assert len({json.dumps(offer["body"], sort_keys=True) for offer in inbox.offers}) == 1


def test_mac_sends_a_damaged_file_again(send: Send) -> None:
    inbox, content = Inbox(damage=1), os.urandom(MB)
    assert send(inbox, content) == {"ok": True}
    assert list(inbox.finished.values()) == [content]


def test_mac_stops_when_a_file_never_arrives_intact(send: Send) -> None:
    assert send(Inbox(damage=99), b"x" * 1000) == {"error": "fileChanged"}


def test_mac_passes_on_why_the_phone_refused(send: Send) -> None:
    answer = send(Inbox(refuse=True), b"x")
    assert "The phone is full." in answer["error"]
    assert "Free up space." in answer["error"]


def test_large_files_need_little_memory(
    mac: Mac, phone: FakePhone, port: int, folder: Path, send: Send
) -> None:
    """What makes any size possible: neither side may keep the file in memory."""
    content = bytes(400 * MB)
    assert phone.send(port, mac.fingerprint, Outgoing("in.bin", content))["state"] == "done"
    assert (folder / "in.bin").stat().st_size == len(content)
    assert send(Inbox(), content, "out.bin") == {"ok": True}
    assert mac.ask("memory")["mb"] < 100


# Finding the phone


def test_mac_finds_the_phone_and_sends_to_it(mac: Mac, phone: FakePhone, tmp_path: Path) -> None:
    """Over the real network, with a second phone announcing itself as well."""
    inbox, content = Inbox(), os.urandom(MB)
    path = tmp_path / "a.bin"
    path.write_bytes(content)
    other = FakePhone.create(tmp_path)
    with (
        phone.serving(mac.certificate_der, inbox.respond, address="") as (port, _),
        other.announced(1),
        phone.announced(port),
    ):
        found = mac.ask(f"find {phone.fingerprint}")
        assert found["port"] == port
        assert not found["host"].startswith("127.")
        assert mac.ask(f"send {port} {phone.fingerprint} {path}") == {"ok": True}
    assert list(inbox.finished.values()) == [content]


def test_phone_finds_the_mac_and_sends_to_it(mac: Mac, phone: FakePhone, folder: Path) -> None:
    """Over the real network, from the announcement to the file."""
    mac.ask(f"trust {phone.fingerprint}")
    mac.ask(f"receive real {folder}")
    port = mac.ask("serve")["port"]
    assert mac.ask(f"announce {port}") == {"allowed": True}
    host, found = find_mac(mac.fingerprint)
    assert found == port
    # The test server listens on this Mac only, so the name is not used to connect.
    assert host.endswith(".local")
    assert phone.send(found, mac.fingerprint, Outgoing("a.txt", b"hello"))["state"] == "done"
    assert visible(folder) == {"a.txt": b"hello"}
