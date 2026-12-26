"""The one place that knows which model is used. See decisions 027 and 028."""

from pydantic_ai.models import Model
from pydantic_ai.models.ollama import OllamaModel
from pydantic_ai.profiles import ModelProfile, merge_profile
from pydantic_ai.providers.ollama import OllamaProvider

LOCAL_MODEL = "qwen3.5:9b"
OLLAMA = "http://localhost:11434/v1"


def local_model() -> Model:
    """The model on this Mac. Nothing leaves the computer."""
    provider = OllamaProvider(base_url=OLLAMA)
    # Pydantic AI does not know that Qwen can turn its thinking off, and would drop that wish
    # without a word. Looking at a photo then used up the whole answer on thinking.
    profile = merge_profile(
        provider.model_profile(LOCAL_MODEL), ModelProfile(supports_thinking=True)
    )
    return OllamaModel(LOCAL_MODEL, provider=provider, profile=profile)
