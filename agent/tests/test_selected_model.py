"""Exercise each provider SDK without sending requests to a provider."""

import asyncio

import httpx2 as httpx
import pytest
from pydantic_ai import Agent
from pydantic_ai.exceptions import ModelAPIError

from agent.model import selected_model, warm_up


@pytest.mark.parametrize(
    ("provider", "key", "model", "host"),
    [
        ("openai", "OPENAI_API_KEY", "gpt-4o", "api.openai.com"),
        ("openrouter", "OPENROUTER_API_KEY", "openai/gpt-4o", "openrouter.ai"),
        ("anthropic", "ANTHROPIC_API_KEY", "claude-sonnet-4-5", "api.anthropic.com"),
        ("google", "GOOGLE_API_KEY", "gemini-2.5-flash", "generativelanguage.googleapis.com"),
    ],
)
def test_provider_request_is_bound_to_selected_service(
    monkeypatch: pytest.MonkeyPatch, provider: str, key: str, model: str, host: str
) -> None:
    monkeypatch.setenv("BRINGBACK_PROVIDER", provider)
    monkeypatch.setenv("BRINGBACK_MODEL", model)
    monkeypatch.setenv(key, "synthetic-test-key")
    requests = []

    async def reject(
        client: httpx.AsyncClient, request: httpx.Request, **kwargs: object
    ) -> httpx.Response:
        requests.append(request)
        return httpx.Response(
            401, json={"error": {"message": "synthetic rejection", "code": 401}}, request=request
        )

    monkeypatch.setattr(httpx.AsyncClient, "send", reject)
    warm_up()
    assert requests == []
    with pytest.raises(ModelAPIError):
        asyncio.run(Agent(selected_model()).run("Synthetic fixture"))
    assert requests
    assert all(request.url.host == host for request in requests)
    assert model in requests[0].content.decode() or model in str(requests[0].url)


def test_local_selection_ignores_cloud_key(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("BRINGBACK_PROVIDER", "local")
    monkeypatch.setenv("OPENAI_API_KEY", "synthetic-test-key")
    monkeypatch.setenv("BRINGBACK_MODEL", "example:latest")
    assert selected_model().model_name == "example:latest"
