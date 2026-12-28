"""The microphone driver, and what apps hear from it. A mistake in it could silence a Mac."""

import os
import subprocess
from pathlib import Path

import pytest

from scripts.tests.conftest import Mac

BUILD = Path(__file__).parents[2] / "mac/Microphone/build.sh"


@pytest.mark.mac
def test_the_driver_answers_everything_and_sound_goes_through() -> None:
    done = subprocess.run([BUILD, "--check"], capture_output=True, text=True, timeout=120)
    assert done.returncode == 0, done.stdout + done.stderr


def heard(answer: dict[str, object]) -> list[int]:
    """How loud each moment was. Skips on a Mac without the driver, such as GitHub's."""
    if answer.get("error") == "no driver":
        pytest.skip("The microphone driver is not installed")
    slices = answer["heard"]
    assert isinstance(slices, list), answer
    return slices


@pytest.mark.mac
def test_apps_hear_the_phone_through_the_driver(mac: Mac) -> None:
    slices = heard(mac.ask("voice 2"))
    # It may take a moment to begin, and the end is silent.
    assert min(slices[3:15]) > 7_000, slices


@pytest.mark.mac
@pytest.mark.skipif(
    "BRINGBACK_CHANGE_MICROPHONE" not in os.environ,
    reason="It changes this Mac's microphone for three seconds, in the middle of any call",
)
def test_the_voice_goes_on_once_the_mac_uses_the_phone(mac: Mac) -> None:
    """The change itself once stopped the voice after half a second."""
    slices = heard(mac.ask("microphone 3"))
    assert min(slices[10:25]) > 7_000, slices
