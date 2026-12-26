"""The one place that knows which model is used. See decisions 027 and 028."""

from pydantic_ai.models import Model
from pydantic_ai.models.ollama import OllamaModel
from pydantic_ai.providers.ollama import OllamaProvider

LOCAL_MODEL = "qwen3.5:9b"
OLLAMA = "http://localhost:11434/v1"


def local_model() -> Model:
    """The model on this Mac. Nothing leaves the computer."""
    return OllamaModel(LOCAL_MODEL, provider=OllamaProvider(base_url=OLLAMA))
