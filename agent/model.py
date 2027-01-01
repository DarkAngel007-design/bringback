"""The one place that knows which model is used. See decisions 027, 028 and 040."""

import asyncio
import json
import os
from typing import Any
from urllib.error import URLError
from urllib.request import Request, urlopen

from pydantic_ai.exceptions import ModelAPIError
from pydantic_ai.messages import ModelResponse
from pydantic_ai.models import Model, infer_model
from pydantic_ai.models.ollama import OllamaModel
from pydantic_ai.profiles import ModelProfile, merge_profile
from pydantic_ai.providers.ollama import OllamaProvider

LOCAL_MODEL = "qwen3.5:9b"
OLLAMA = "http://localhost:11434"

# Ollama gives a model room for 4,096 tokens and silently drops what does not fit. A sharp picture
# of a page alone takes 3,700. A request cannot ask for more, so we add an entry of our own to
# Ollama. It uses the same model file and takes about 1 MB.
ROOM = 8192
OUR_ENTRY = "bringback-" + LOCAL_MODEL


class RoomyModel(OllamaModel):
    """Adds our entry to Ollama before the first question."""

    _is_ready = False

    async def request(self, *args: Any, **kwargs: Any) -> ModelResponse:  # noqa: ANN401
        if not self._is_ready:
            await asyncio.to_thread(_add_our_entry)
            self._is_ready = True
        return await super().request(*args, **kwargs)


def _add_our_entry() -> None:
    entry = {
        "model": OUR_ENTRY,
        "from": LOCAL_MODEL,
        "parameters": {"num_ctx": ROOM},
        "stream": False,
    }
    request = Request(  # noqa: S310 always this Mac
        f"{OLLAMA}/api/create",
        json.dumps(entry).encode(),
        {"Content-Type": "application/json"},
    )
    try:
        with urlopen(request, timeout=30) as answer:  # noqa: S310
            answer.read()
    except (URLError, TimeoutError) as error:
        raise ModelAPIError(OUR_ENTRY, f"Ollama could not prepare it: {error}") from error


def warm_up() -> None:
    """Load the model, and keep it for half an hour. Loading takes several seconds."""
    if os.getenv("BRINGBACK_PROVIDER", "local") != "local":
        return
    model = os.getenv("BRINGBACK_MODEL") or LOCAL_MODEL
    if model == LOCAL_MODEL:
        _add_our_entry()
        model = OUR_ENTRY
    request = Request(  # noqa: S310 always this Mac
        f"{OLLAMA}/api/generate",
        json.dumps({"model": model, "keep_alive": "30m"}).encode(),
        {"Content-Type": "application/json"},
    )
    with urlopen(request, timeout=60) as answer:  # noqa: S310
        answer.read()


def local_model() -> Model:
    """The model on this Mac. Nothing leaves the computer."""
    provider = OllamaProvider(base_url=f"{OLLAMA}/v1")
    # Pydantic AI does not know that Qwen can turn its thinking off, and would drop that wish
    # without a word. Looking at a photo then used up the whole answer on thinking.
    profile = merge_profile(
        provider.model_profile(LOCAL_MODEL), ModelProfile(supports_thinking=True)
    )
    return RoomyModel(OUR_ENTRY, provider=provider, profile=profile)


def selected_model() -> Model:
    """The desktop supplies credentials only for the explicitly selected provider."""
    provider = os.getenv("BRINGBACK_PROVIDER", "local")
    name = os.getenv("BRINGBACK_MODEL", "").strip()
    if provider == "local":
        if not name or name == LOCAL_MODEL:
            return local_model()
        if "cloud" in name.lower().split(":")[-1] or name.lower().endswith("-cloud"):
            raise ValueError("Choose an installed local Ollama model in Bringback Settings.")
        return OllamaModel(name, provider=OllamaProvider(base_url=f"{OLLAMA}/v1"))
    if provider not in {"openai", "openrouter", "google", "anthropic"} or not name:
        raise ValueError("Select a provider and model in Bringback Settings.")
    return infer_model(f"{provider}:{name}")
