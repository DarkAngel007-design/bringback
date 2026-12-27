from typing import Any

import pytest

from scripts.virtual_phone import describe


@pytest.mark.parametrize(
    ("message", "said"),
    [
        ({"watched": "text", "text": "Milk", "opens": "no"}, "On the Mac's clipboard: Milk"),
        (
            {"watched": "text", "text": "https://a.b", "opens": "yes"},
            "Your Mac would open https://a.b",
        ),
        ({"watched": "remote", "did": "lock"}, "Remote: lock"),
        ({"watched": "remote", "did": "status"}, None),
        ({"watched": "live", "event": "move", "id": "drag_1"}, None),
    ],
)
def test_says_what_the_phone_did(message: dict[str, Any], said: str | None) -> None:
    assert describe(message) == said
