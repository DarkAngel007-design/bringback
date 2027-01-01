"""Check every example message against its schema.

Swift and Kotlin will run the same examples through their own code, so a file in
`examples/` is a promise that all three languages agree on.
"""

import copy
import json
from pathlib import Path
from typing import Any

import pytest
from jsonschema import Draft202012Validator
from jsonschema.exceptions import ValidationError
from referencing import Registry, Resource

PROTOCOL = Path(__file__).parents[1]
SCHEMAS = PROTOCOL / "schemas"
EXAMPLES = PROTOCOL / "examples"

# Every message type, with where its invalid example must fail and which rule must catch it.
# Without this, an invalid example could be refused for the wrong reason and still look fine.
EXPECTED_FAILURES = {
    "file.offer": ("$.body.name", "not"),  # a path in place of a file name
    "job.create": ("$.body.file_ids", "minItems"),  # a job with no files
    "job.status": ("$.body.state", "enum"),  # a state that does not exist
    "plan.review": ("$.body", "required"),  # does not say which model will be used
    "plan.decision": ("$.body", "required"),  # does not say which plan is approved
    "job.result": ("$", "required"),  # does not say which job finished
    "error": ("$.body", "required"),  # does not say what to do next
    "phone.ready": ("$.body.port", "minimum"),  # a port that nothing can listen on
    "drag.start": ("$.body.count", "minimum"),  # slides nothing at all
    "drag.move": ("$.body.out", "maximum"),  # further away than there is
    "drag.end": ("$.body", "required"),  # does not say whether it was dropped
    "text.send": ("$.body.text", "pattern"),  # would open something that is not a web page
    "anywhere.hello": ("$.body.id", "pattern"),  # is not a key
    "anywhere.reply": ("$.body", "required"),  # says on, but not where
    "remote.hello": ("$.body", "additionalProperties"),  # tries to talk its way in
    "remote.enroll": ("$.body.key", "pattern"),  # is not a key
    "remote.open": ("$.body", "required"),  # has no signature
    "remote.command": ("$.body.action", "enum"),  # wants more than there is
    "remote.reply": ("$.body", "required"),  # says ready, but not what to sign
    "screen.ask": ("$.body.wanted", "type"),  # asks for more than this one time
    "display.ask": ("$.body", "required"),  # does not say what it wants
    "display.open": ("$.body.height", "minimum"),  # is as flat as a line
    "sound.open": ("$.body.quality", "enum"),  # wants it louder
    "snip.take": ("$.body.area.width", "exclusiveMinimum"),  # a frame without a width
    "control.input": ("$.body.key", "enum"),  # wants a key that nobody offers
    "control.state": ("$.body", "required"),  # does not say whether the room can see it
    "touch.input": ("$.body.y", "maximum"),  # a finger next to the phone
    "phone.turn": ("$.body.state", "enum"),  # neither in use nor waiting
    "phone.take": ("$.body", "additionalProperties"),  # tries to speak for another phone
    "desk.ask": ("$.body.want", "enum"),  # wants to look around
    "desk.do": ("$.body.app", "minimum"),  # an app that cannot be
    "desk.state": ("$.body.menus[0]", "required"),  # does not say how to choose it
    "unlock.ask": ("$.body.password", "pattern"),  # presses return in the middle
    "guard.alert": ("$.body.what", "enum"),  # nothing that a Mac notices
    "unlock.reply": ("$.body.result", "enum"),  # does not say what happened
    "battery.ask": ("$.body", "additionalProperties"),  # wants to say how often
    "phone.battery": ("$.body.level", "maximum"),  # fuller than full
    "pair.end": ("$.body", "additionalProperties"),  # tries to unpair somebody else
}
ENVELOPE_TYPES = sorted(EXPECTED_FAILURES)

# These are plain HTTPS requests and answers, so they do not use the envelope.
EXPECTED_FAILURES |= {
    "pair.qr": ("$.secret", "minLength"),  # a secret short enough to guess
    "pair.request": ("$", "required"),  # does not hold the secret
    "file.reply": ("$", "required"),  # does not say where to start
    "pair.reply": ("$", "required"),  # refuses without saying what to do next
}
MESSAGE_TYPES = sorted(EXPECTED_FAILURES)

type Message = dict[str, Any]


def load(path: Path) -> Message:
    message: Message = json.loads(path.read_text(encoding="utf-8"))
    return message


def example(kind: str, message_type: str) -> Message:
    return load(EXAMPLES / kind / f"{message_type}.json")


REGISTRY: Registry[Any] = Registry().with_resources(
    (schema["$id"], Resource.from_contents(schema))
    for schema in map(load, sorted(SCHEMAS.glob("*.json")))
)


def errors(message_type: str, message: Message) -> list[ValidationError]:
    schema = load(SCHEMAS / f"{message_type}.schema.json")
    return list(Draft202012Validator(schema, registry=REGISTRY).iter_errors(message))


def test_every_type_has_a_schema_and_both_examples() -> None:
    schemas = {path.name.removesuffix(".schema.json") for path in SCHEMAS.glob("*.json")}
    assert schemas - {"common"} == set(MESSAGE_TYPES)
    for kind in ("valid", "invalid"):
        assert {path.stem for path in (EXAMPLES / kind).glob("*.json")} == set(MESSAGE_TYPES)


@pytest.mark.parametrize("path", sorted(SCHEMAS.glob("*.json")), ids=lambda path: path.name)
def test_schema_is_valid_json_schema(path: Path) -> None:
    Draft202012Validator.check_schema(load(path))


@pytest.mark.parametrize("message_type", MESSAGE_TYPES)
def test_valid_example_is_accepted(message_type: str) -> None:
    assert errors(message_type, example("valid", message_type)) == []


@pytest.mark.parametrize("message_type", MESSAGE_TYPES)
def test_invalid_example_is_refused_for_the_right_reason(message_type: str) -> None:
    found = errors(message_type, example("invalid", message_type))
    assert [(error.json_path, error.validator) for error in found] == [
        EXPECTED_FAILURES[message_type]
    ]


@pytest.mark.parametrize("message_type", ENVELOPE_TYPES)
def test_envelope_is_strict(message_type: str) -> None:
    valid = example("valid", message_type)
    other_type = "error" if message_type != "error" else "job.create"
    assert errors(message_type, valid | {"v": 2})
    assert errors(message_type, valid | {"type": other_type})
    assert errors(message_type, valid | {"surprise": True})
    assert errors(message_type, valid | {"body": valid["body"] | {"surprise": True}})


@pytest.mark.parametrize("bad_id", ["msg_../x", "msg_a/b", "msg_01\n", "msg_", "job_01"])
def test_unsafe_id_is_refused(bad_id: str) -> None:
    assert errors("job.create", example("valid", "job.create") | {"id": bad_id})


@pytest.mark.parametrize("bad_name", ["", ".", "..", "a/b", "a\\b", "notes.pdf\n", "a\x00.pdf"])
def test_unsafe_file_name_is_refused(bad_name: str) -> None:
    message = copy.deepcopy(example("valid", "file.offer"))
    message["body"]["name"] = bad_name
    assert errors("file.offer", message)


@pytest.mark.parametrize("message_type", sorted(set(MESSAGE_TYPES) - set(ENVELOPE_TYPES)))
def test_message_without_envelope_is_strict(message_type: str) -> None:
    valid = example("valid", message_type)
    assert errors(message_type, valid | {"v": 2})
    assert errors(message_type, valid | {"surprise": True})


@pytest.mark.parametrize("bad_name", ["", " ", "a\nb", "a\u202eb", "a" * 65])
def test_misleading_device_name_is_refused(bad_name: str) -> None:
    assert errors("pair.request", example("valid", "pair.request") | {"name": bad_name})


def test_failed_job_must_say_why() -> None:
    message = copy.deepcopy(example("valid", "job.status"))
    message["body"] = {"state": "failed"}
    assert errors("job.status", message)
    message["body"]["reason"] = "The text in photo 2 could not be read."
    assert errors("job.status", message) == []
