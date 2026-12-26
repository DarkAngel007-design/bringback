"""The agent. This runs before any other part of it is loaded."""

import os

# Pydantic AI looks for a newer version of itself once a day. Offline must mean offline.
os.environ["PYDANTIC_AI_NO_VERSION_CHECK"] = "1"
os.environ["PYDANTIC_AI_NO_BANNER"] = "1"
