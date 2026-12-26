"""The agent must not contact anyone by itself."""

import subprocess
import sys
from pathlib import Path

from agent.tools.helper import REPOSITORY

# Run with a scripted model, while every attempt to reach another computer is recorded.
PROGRAM = """
import asyncio, socket, sys, threading
tried = []
real = socket.getaddrinfo
def watch(host, *rest, **more):
    tried.append(host)
    raise OSError("no network in this test")
socket.getaddrinfo = watch
from agent.tools.write_notes import write_notes
from pydantic_ai.messages import ModelResponse, ToolCallPart
from pydantic_ai.models.function import FunctionModel
notes = {"title": "Hello", "sections": [{"heading": "", "points": ["world"]}]}
def respond(messages, info):
    return ModelResponse([ToolCallPart(info.output_tools[0].name, notes)])
print(asyncio.run(write_notes(["Hello world"], FunctionModel(respond))))
for thread in threading.enumerate():
    if thread is not threading.current_thread():
        thread.join(timeout=3)
sys.exit(f"tried to reach {tried}" if tried else 0)
"""


def test_writing_notes_contacts_nobody_and_prints_no_banner(tmp_path: Path) -> None:
    """Pydantic AI shows a banner on the first run, and goes online from the second run on. It
    remembers that in the user's folder, so this starts with an empty one."""
    home = str(tmp_path)
    surroundings = {"PATH": "/usr/bin:/bin", "HOME": home, "XDG_CACHE_HOME": home}
    surroundings["PYTHONPATH"] = str(REPOSITORY)
    # Without a terminal, it only shows itself to a coding assistant, so pretend to be one.
    surroundings["AI_AGENT"] = "test"
    # A file of its own, because it stays quiet for a program given on the command line.
    program = tmp_path / "program.py"
    program.write_text(PROGRAM)
    for _ in range(2):
        done = subprocess.run(
            [sys.executable, str(program)],
            env=surroundings,
            capture_output=True,
            text=True,
            timeout=60,
        )
        assert done.returncode == 0, done.stderr
        assert "pydantic" not in (done.stdout + done.stderr).lower()
