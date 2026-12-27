"""Stands in for a model: gives prepared answers, and remembers what it was asked."""

from typing import Any

from pydantic_ai.messages import (
    ModelMessage,
    ModelResponse,
    ToolCallPart,
    ToolReturnPart,
    UserPromptPart,
)
from pydantic_ai.models.function import AgentInfo, FunctionModel
from pydantic_ai.profiles import ModelProfile


class Script:
    def __init__(self, *answers: dict[str, Any]) -> None:
        self.answers = list(answers)
        self.asked: list[list[ModelMessage]] = []
        self.schemas: list[str] = []
        self.thought: list[object] = []
        self.model = FunctionModel(self._respond, profile=ModelProfile(supports_thinking=True))

    def _respond(self, messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        assert info.function_tools == [], "a model must never get a tool that does anything"
        self.asked.append(messages)
        self.thought.append(info.model_request_parameters.thinking)
        self.schemas.append(str([tool.parameters_json_schema for tool in info.output_tools]))
        answer = self.answers.pop(0)
        # With several kinds of answer there is one output tool each. Take the one that fits.
        fitting = next(
            tool
            for tool in info.output_tools
            if set(answer) <= set(tool.parameters_json_schema["properties"])
        )
        return ModelResponse([ToolCallPart(fitting.name, answer)])

    def _parts(self, kind: type[Any]) -> str:
        parts = self.asked[-1][-1].parts
        return " ".join(str(part.content) for part in parts if isinstance(part, kind))

    @property
    def question(self) -> str:
        return self._parts(UserPromptPart)

    @property
    def complaint(self) -> str:
        """What the last question said was wrong with the answer before."""
        return self._parts(ToolReturnPart)
