"""Runs the real Core code for the tests, through the `link-check` tool."""

import base64
import json
import ssl
import subprocess
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest

from scripts.fake_phone import FakePhone

CORE = Path(__file__).parents[2] / "mac" / "Core"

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

    def kill(self) -> None:
        """Stop at once, as when the app crashes or the Mac loses power."""
        self._process.kill()
        self._process.wait()
        for pipe in (self._process.stdin, self._process.stdout):
            assert pipe is not None
            pipe.close()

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
