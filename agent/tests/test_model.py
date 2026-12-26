"""The local model, against a pretend Ollama."""

import asyncio
import json
import threading
from collections.abc import Iterator
from http.server import BaseHTTPRequestHandler, HTTPServer
from typing import Any

import pytest
from pydantic_ai import Agent
from pydantic_ai.exceptions import ModelAPIError
from pydantic_ai.settings import ModelSettings

from agent import model as tool
from agent.model import LOCAL_MODEL, OUR_ENTRY, ROOM, local_model

REPLY = {
    "id": "1",
    "object": "chat.completion",
    "created": 1,
    "model": OUR_ENTRY,
    "choices": [
        {"index": 0, "finish_reason": "stop", "message": {"role": "assistant", "content": "Hi"}}
    ],
}


@pytest.fixture
def asked(monkeypatch: pytest.MonkeyPatch) -> Iterator[list[tuple[str, dict[str, Any]]]]:
    """Everything that was sent to the pretend Ollama."""
    seen: list[tuple[str, dict[str, Any]]] = []

    class Ollama(BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            body = self.rfile.read(int(self.headers["Content-Length"]))
            seen.append((self.path, json.loads(body)))
            answer = json.dumps(REPLY if "chat" in self.path else {"status": "success"}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(answer)))
            self.end_headers()
            self.wfile.write(answer)

        def log_message(self, *_: object) -> None:
            """Stay quiet."""

    server = HTTPServer(("127.0.0.1", 0), Ollama)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    monkeypatch.setattr(tool, "OLLAMA", f"http://127.0.0.1:{server.server_port}")
    yield seen
    server.shutdown()
    server.server_close()


def test_model_gets_more_room_once_and_does_not_think(
    asked: list[tuple[str, dict[str, Any]]],
) -> None:
    agent = Agent(local_model(), model_settings=ModelSettings(thinking=False))

    async def ask_twice() -> None:
        await agent.run("Hello")
        await agent.run("Hello again")

    asyncio.run(ask_twice())
    assert [path for path, _ in asked] == [
        "/api/create",
        "/v1/chat/completions",
        "/v1/chat/completions",
    ]
    entry, question = asked[0][1], asked[1][1]
    assert (entry["from"], entry["parameters"]) == (LOCAL_MODEL, {"num_ctx": ROOM})
    assert question["model"] == entry["model"] == OUR_ENTRY
    # Pydantic AI drops this without a word if it does not know that the model can.
    assert question["reasoning_effort"] == "none"


def test_closed_ollama_is_an_error_that_the_tools_understand(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(tool, "OLLAMA", "http://127.0.0.1:1")
    with pytest.raises(ModelAPIError):
        asyncio.run(Agent(local_model()).run("Hello"))
