"""Runs the small Swift programs that do what Python cannot: read photos and lay out PDFs."""

import os
import subprocess
from collections.abc import Sequence
from pathlib import Path

REPOSITORY = Path(__file__).parents[2]


class ToolError(Exception):
    """A tool could not do its work. The message can be shown to the person."""


def helper_path(program: str) -> Path:
    """The finished app names its own copies, such as BRINGBACK_READ_TEXT for `read-text`."""
    chosen = os.environ.get("BRINGBACK_" + program.upper().replace("-", "_"))
    path = Path(chosen) if chosen else REPOSITORY / "mac/Core/.build/debug" / program
    if not path.is_file():
        raise ToolError(
            f"The program {program} is missing. "
            f"Build it with: swift build --package-path mac/Core --product {program}"
        )
    return path


def run_helper(
    program: str, arguments: Sequence[str], *, seconds: float, send: bytes = b""
) -> bytes:
    """Run a program and return what it writes. `arguments` must be full paths, never options."""
    try:
        return subprocess.run(  # noqa: S603 our own program, and no shell
            [helper_path(program), *arguments],
            input=send,
            capture_output=True,
            timeout=seconds,
            check=True,
        ).stdout
    except subprocess.TimeoutExpired as error:
        raise ToolError(f"The program {program} took too long.") from error
    except (subprocess.CalledProcessError, OSError) as error:
        raise ToolError(f"The program {program} stopped unexpectedly.") from error
