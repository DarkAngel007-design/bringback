"""The microphone driver, without installing it. A mistake in it could silence a Mac."""

import subprocess
from pathlib import Path

import pytest

BUILD = Path(__file__).parents[2] / "mac/Microphone/build.sh"


@pytest.mark.mac
def test_the_driver_answers_everything_and_sound_goes_through() -> None:
    done = subprocess.run([BUILD, "--check"], capture_output=True, text=True, timeout=120)
    assert done.returncode == 0, done.stdout + done.stderr
