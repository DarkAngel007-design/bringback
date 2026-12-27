"""Claude as a second model, through the Claude Code program on this Mac.

It runs on the plan of whoever is signed in to Claude Code, so building and testing needs no API
key. That is allowed for your own use only. An app for other people has to use their API key. See
decision 062.

Claude Code can normally read files and run commands. Here it gets no tool at all and none of the
settings on this Mac, so all it can do is fill in the form it is given.
"""

import asyncio
import json
import os
import shutil
import tempfile
from collections.abc import Sequence
from typing import Any

from pydantic_ai.messages import (
    ModelMessage,
    ModelRequest,
    ModelResponse,
    RetryPromptPart,
    ToolCallPart,
    ToolReturnPart,
    UserPromptPart,
)
from pydantic_ai.models import Model, ModelRequestParameters
from pydantic_ai.settings import ModelSettings
from pydantic_ai.tools import ToolDefinition
from pydantic_ai.usage import RequestUsage

from agent.tools.helper import ToolError

OPUS = "claude-opus-5-6"
SONNET = "claude-sonnet-5-6"
HAIKU = "claude-haiku-5-5"

SECONDS = 120
# Only what the program needs to start and to find its own sign-in. An API key would be billed.
PASSED_ON = ("HOME", "PATH", "USER", "LANG", "TMPDIR")


class ClaudeCode(Model):
    def __init__(self, name: str = OPUS) -> None:
        super().__init__()
        self._name = name
        # What all answers so far would have cost with an API key.
        self.dollars = 0.0

    @property
    def model_name(self) -> str:
        return self._name

    @property
    def system(self) -> str:
        return "claude-code"

    async def request(
        self,
        messages: list[ModelMessage],
        model_settings: ModelSettings | None,
        model_request_parameters: ModelRequestParameters,
    ) -> ModelResponse:
        _, wanted = self.prepare_request(model_settings, model_request_parameters)
        if wanted.function_tools:
            raise ToolError("Claude Code gets no tools here.")
        instructions = "\n\n".join(p.content for p in wanted.instruction_parts or [])
        reply = await self._ask(instructions, _conversation(messages), _form(wanted.output_tools))

        self.dollars += reply.get("total_cost_usd") or 0
        used = reply.get("usage") or {}
        answer = (reply.get("structured_output") or {}).get("answer") or {}
        if not isinstance(answer.get("kind"), str):
            raise ToolError("Claude Code gave no answer that fits. Try again.")
        return ModelResponse(
            [ToolCallPart(answer["kind"], answer.get("value") or {})],
            usage=RequestUsage(
                input_tokens=used.get("input_tokens") or 0,
                output_tokens=used.get("output_tokens") or 0,
            ),
            model_name=self._name,
        )

    async def _ask(self, instructions: str, words: str, form: dict[str, Any]) -> dict[str, Any]:
        program = shutil.which("claude")
        if not program:
            raise ToolError("Claude Code is not installed. See https://claude.com/claude-code")
        command = [
            program,
            "--print",
            "--safe-mode",  # no plugins, hooks, skills or CLAUDE.md
            "--tools",
            "",
            "--strict-mcp-config",
            "--setting-sources",
            "",
            "--no-session-persistence",
            "--output-format",
            "json",
            "--model",
            self._name,
            "--effort",
            "medium",
            "--system-prompt",
            instructions,
            "--json-schema",
            json.dumps(form),
        ]
        # An empty folder, because it tells the model where it was started.
        with tempfile.TemporaryDirectory(prefix="bringback-") as folder:
            running = await asyncio.create_subprocess_exec(
                *command,
                cwd=folder,
                env={name: os.environ[name] for name in PASSED_ON if name in os.environ},
                stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL,
            )
            try:
                # The words go in here, not into the command, where other programs could see them.
                said, _ = await asyncio.wait_for(running.communicate(words.encode()), SECONDS)
            except TimeoutError as error:
                raise ToolError("Claude Code took too long.") from error
            finally:
                if running.returncode is None:
                    running.kill()
                    await running.wait()
        try:
            reply = json.loads(said)
        except ValueError as error:
            raise ToolError("Claude Code stopped unexpectedly.") from error
        if not isinstance(reply, dict) or reply.get("is_error"):
            reason = reply.get("result") if isinstance(reply, dict) else None
            raise ToolError(f"Claude Code says: {reason or 'something went wrong'}")
        return reply


def _conversation(messages: Sequence[ModelMessage]) -> str:
    """Claude Code takes one text, so an answer that was sent back is written into it."""
    parts: list[str] = []
    for message in messages:
        for part in message.parts:
            match part:
                case UserPromptPart():
                    parts.append(str(part.content))
                case ToolCallPart():
                    parts.append(f"Your last answer was: {part.args_as_json_str()}")
                case RetryPromptPart():
                    parts.append(f"It cannot be used. {part.model_response()}")
                case ToolReturnPart() if isinstance(message, ModelRequest):
                    parts.append(f"It cannot be used. {part.model_response_str()}")
                case _:
                    pass
    return "\n\n".join(parts)


def _form(kinds: Sequence[ToolDefinition]) -> dict[str, Any]:
    """One form in which the model picks the kind of answer, and fills in that kind."""
    definitions: dict[str, Any] = {}
    choices = []
    for kind in kinds:
        schema = dict(kind.parameters_json_schema)
        definitions |= schema.pop("$defs", {})
        if kind.description:
            schema["description"] = kind.description
        choices.append(
            {
                "type": "object",
                "properties": {"kind": {"const": kind.name}, "value": schema},
                "required": ["kind", "value"],
                "additionalProperties": False,
            }
        )
    form = {
        "type": "object",
        "properties": {"answer": {"anyOf": choices}},
        "required": ["answer"],
        "additionalProperties": False,
        "$defs": definitions,
    }
    return _plain(form)


def _plain(schema: Any) -> Any:  # noqa: ANN401 any part of a JSON Schema
    """Without `discriminator`, a word from OpenAPI that JSON Schema does not know."""
    if isinstance(schema, dict):
        return {
            key: _plain(value)
            for key, value in schema.items()
            if key != "discriminator" or not isinstance(value, dict) or "propertyName" not in value
        }
    if isinstance(schema, list):
        return [_plain(item) for item in schema]
    return schema
