"""Opens the virtual phone on the screen and pairs it with a pretend Mac.

The real Mac app works with one phone, so this never touches its pairing. The pretend Mac is the
same code as in the real app, without its windows. What the phone does shows up here, and what is
typed here goes to the phone:

    some words            to the phone's clipboard
    https://example.com   as a link to open
    /path/to/a file.jpg   as a file
    quit

Run it with `./scripts/virtual_phone.sh`.
"""

import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
import threading
import time
import xml.etree.ElementTree as ET
from collections.abc import Callable
from pathlib import Path
from queue import Queue
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
APP = "io.github.darkangel007_design.bringback"
SDK = Path(os.environ.get("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
APK = ROOT / "android/app/build/outputs/apk/debug/app-debug.apk"
MAC = ROOT / "mac/Core/.build/debug/link-check"
PIN = "1234"


class Phone:
    """The virtual phone, and never a real one: its name always starts with "emulator"."""

    def __init__(self) -> None:
        self.adb = SDK / "platform-tools/adb"
        self.name = self.find() or self.start()

    def find(self) -> str | None:
        listed = subprocess.run([self.adb, "devices"], capture_output=True, text=True, check=True)
        found = re.search(r"^(emulator-\d+)\tdevice$", listed.stdout, re.MULTILINE)
        return found[1] if found else None

    def start(self) -> str:
        emulator = SDK / "emulator/emulator"
        names = subprocess.run([emulator, "-list-avds"], capture_output=True, text=True, check=True)
        known = [name for name in names.stdout.split() if not name.startswith("INFO")]
        if not known:
            sys.exit(
                "There is no virtual phone yet. Add one in Android Studio, under Device Manager."
            )
        print("Starting the virtual phone. This takes about half a minute…")
        subprocess.Popen(
            [emulator, "-avd", known[0], "-no-boot-anim", "-no-snapshot-save"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return wait_for("the virtual phone", self.find, seconds=120)

    def __call__(self, *command: str) -> str:
        done = subprocess.run(
            [self.adb, "-s", self.name, *command], capture_output=True, text=True, timeout=60
        )
        return done.stdout

    def shell(self, command: str) -> str:
        return self("shell", command)

    def on_screen(self) -> dict[str, tuple[int, int]]:
        """Every text on the screen, and where its middle is."""
        self.shell("uiautomator dump /sdcard/ui.xml")
        try:
            tree = ET.fromstring(self("exec-out", "cat", "/sdcard/ui.xml"))  # noqa: S314
        except ET.ParseError:
            return {}
        found = {}
        for node in tree.iter("node"):
            left, top, right, bottom = map(int, re.findall(r"\d+", node.get("bounds", "0 0 0 0")))
            for text in (node.get("text"), node.get("content-desc")):
                if text:
                    found[text] = ((left + right) // 2, (top + bottom) // 2)
        return found

    def tap(self, text: str) -> None:
        across, down = wait_for(f"“{text}”", lambda: self.on_screen().get(text))
        self.shell(f"input tap {across} {down}")


def wait_for[T](what: str, look: Callable[[], T | None], seconds: float = 30) -> T:
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        found = look()
        if found:
            return found
        time.sleep(0.4)
    sys.exit(f"Waited too long for {what}. Run this again.")


class PretendMac:
    """Answers come one for each question. What happens by itself comes in between."""

    def __init__(self, happened: Callable[[dict[str, Any]], None]) -> None:
        self.happened = happened
        self.process = subprocess.Popen(
            [MAC],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
        )
        self.answers: Queue[dict[str, Any]] = Queue()
        threading.Thread(target=self.listen, daemon=True).start()
        self.answers.get(timeout=20)

    def listen(self) -> None:
        for line in self.process.stdout or []:
            message = json.loads(line)
            if "watched" in message:
                self.happened(message)
            else:
                self.answers.put(message)

    def ask(self, command: str) -> dict[str, Any]:
        if self.process.stdin is None:
            raise RuntimeError("The pretend Mac has no input")
        self.process.stdin.write(command + "\n")
        self.process.stdin.flush()
        return self.answers.get(timeout=90)


def describe(message: dict[str, Any]) -> str | None:
    """What to print for something that the phone did, or nothing for the small things."""
    match message:
        case {"watched": "text", "text": text, "opens": "yes"}:
            return f"Your Mac would open {text}"
        case {"watched": "text", "text": text}:
            return f"On the Mac's clipboard: {text}"
        case {"watched": "remote", "did": "open"} | {"watched": "remote", "did": "status"}:
            return None
        case {"watched": "remote", "did": "closed"}:
            return "The remote is locked again"
        case {"watched": "remote", "did": did}:
            return f"Remote: {did}"
        case {"watched": "live", "event": "here"}:
            return "The phone is connected"
        case {"watched": "live", "event": "gone"}:
            return "The phone is gone"
        case {"watched": "live", "event": "unpaired"}:
            return "The phone has unpaired. Start this script again to pair it."
        case {"watched": "live", "event": "start", "name": name}:
            return f"Sliding {name} over"
    return None


def pair(phone: Phone, mac: PretendMac) -> None:
    phone.shell(f"pm clear {APP}")
    for name in ("CAMERA", "ACCESS_LOCAL_NETWORK", "POST_NOTIFICATIONS"):
        phone.shell(f"pm grant {APP} android.permission.{name}")
    for _ in range(4):
        phone.shell(f"am force-stop {APP}; am start -W -n {APP}/bringback.app.MainActivity")
        # Right after the virtual phone has started, the first try can get lost.
        end = time.monotonic() + 8
        while time.monotonic() < end and "Scan the Code" not in phone.on_screen():
            time.sleep(0.4)
        if "Scan the Code" in phone.on_screen():
            break
    phone.tap("Scan the Code")
    offer = json.loads(mac.ask("pair 120")["qr"])
    # The name that a virtual phone has for the Mac it runs on.
    offer["hosts"] = ["10.0.2.2"]
    code = shlex.quote(json.dumps(offer, separators=(",", ":")))
    phone.shell(f"am start -n {APP}/bringback.app.MainActivity --es qr {code}")
    mac.ask("event")
    mac.ask("confirm")


def main() -> None:
    for needed, how in (
        (MAC, "cd mac/Core && swift build --product link-check"),
        (APK, "cd android && ./gradlew :app:assembleDebug"),
    ):
        if not needed.exists():
            sys.exit(f"{needed.name} is not built yet. Run this first: {how}")
    phone = Phone()
    wait_for("Android", lambda: phone.shell("getprop sys.boot_completed").strip() == "1", 120)
    phone.shell("input keyevent WAKEUP; wm dismiss-keyguard")
    print("Installing Bringback…")
    phone("install", "-r", str(APK))

    def happened(message: dict[str, Any]) -> None:
        if message.get("event") == "here":
            # The other way round, the Mac cannot reach into the virtual phone by itself.
            port = f"tcp:{message['port']}"
            phone("forward", port, port)
        if line := describe(message):
            print(f"  {line}")

    folder = Path(tempfile.mkdtemp(prefix="bringback-pretend-mac-")).resolve()
    mac = PretendMac(happened)
    mac.ask("watch")
    mac.ask(f"receive real {folder}")
    pair(phone, mac)
    port = mac.ask("serve")["port"]
    phone.shell(f"am start -n {APP}/bringback.app.MainActivity --es mac 10.0.2.2:{port}")
    if "successfully" not in phone.shell(f"locksettings verify --old {PIN}"):
        phone.shell(f"locksettings set-pin {PIN}")
    threading.Thread(target=watch, args=(folder,), daemon=True).start()

    print(
        "\nReady. Use the phone in its window."
        f"\nThe PIN for the phone and for the remote is {PIN}."
        f"\nFiles that you send land in {folder}"
        "\n\nType words, a link or the path of a file to send it to the phone, or quit.\n"
    )
    for line in sys.stdin:
        text = line.strip()
        if text == "quit":
            break
        if text:
            path = Path(shlex.split(text)[0] if text[0] in "'\"" else text.replace("\\ ", " "))
            is_file = path.is_absolute() and path.is_file()
            answer = mac.ask(f"deliver {path}" if is_file else f"say {text}")
            print(f"  {answer.get('error', 'Sent')}")
    mac.process.terminate()


def watch(folder: Path) -> None:
    """Says when a file has arrived."""
    seen: set[str] = set()
    while True:
        now = {file.name for file in folder.iterdir() if not file.name.startswith(".")}
        for name in sorted(now - seen):
            print(f"  Arrived on the Mac: {name}")
        seen = now
        time.sleep(1)


if __name__ == "__main__":
    main()
