"""Requests for the Mac and the phone. A scripted model stands in for the real one."""

import asyncio
import datetime as dt
from typing import Any

import pytest
from pydantic import ValidationError

from agent.planner.actions import ACTIONS
from agent.planner.ask import Question, plan_request
from agent.planner.describe import describe
from agent.planner.plan import CannotDo, Plan
from agent.planner.planner import PlanError
from agent.tests.scripted import Script

NOW = dt.datetime(2026, 12, 27, 19, 0)


def step(step_id: str, tool: str, *inputs: str, **args: Any) -> dict[str, Any]:  # noqa: ANN401
    return {"id": step_id, "tool": tool, "inputs": list(inputs), "args": args}


def steps(*wanted: dict[str, Any]) -> dict[str, Any]:
    return {"steps": list(wanted)}


GOING_OUT = steps(
    step("s1", "find_file", words="booking"),
    step("s2", "file_to_phone", "s1"),
    step("s3", "lock_mac"),
)


def ask(script: Script, words: str = "I'm going out") -> Plan | Question | CannotDo:
    return asyncio.run(plan_request(words, script.model, NOW))


def test_a_good_plan_comes_back() -> None:
    script = Script(GOING_OUT)
    assert ask(script) == Plan.model_validate(GOING_OUT)
    assert "I'm going out" in script.question


def test_the_model_hears_of_these_tools_and_no_others() -> None:
    script = Script(GOING_OUT)
    ask(script)
    assert all(tool in script.schemas[0] for tool in ACTIONS)
    assert "make_pdf" not in script.schemas[0]


def test_the_model_gets_the_days_and_does_not_have_to_count() -> None:
    script = Script(GOING_OUT)
    ask(script)
    said = str(script.asked[0])
    assert "Now it is Sunday, 2026-12-27, 19:00" in said
    assert "- Tuesday: 2026-12-29" in said


def test_it_may_ask_or_say_that_it_cannot() -> None:
    assert ask(Script({"question": "On which day?"})) == Question(question="On which day?")
    assert ask(Script({"cannot_do": "No tool buys."})) == CannotDo(cannot_do="No tool buys.")


@pytest.mark.parametrize(
    ("bad", "reason"),
    [
        (
            steps(step("s1", "lock_mac"), step("s2", "open_app", name="Safari")),
            "Lock last",
        ),
        (
            steps(step("s1", "calendar_on_phone", title="Gym", day="2026-12-27", time="18:00")),
            "in the past",
        ),
        (steps(step("s1", "calendar_on_phone", title="Gym", day="2026-12-26")), "in the past"),
        (steps(step("s1", "lock_mac"), step("s2", "lock_mac")), "s2 does the same as s1"),
        (steps(step("s1", "find_file", words="booking")), "Nothing uses the result of s1"),
        (steps(step("s1", "lock_mac"), step("s2", "open_file", "s1")), "s1 is nothing"),
        (steps(step("s1", "file_to_phone", "s2")), "not a file or earlier step"),
    ],
    ids=[
        "open after lock",
        "past hour",
        "past day",
        "twice",
        "find only",
        "no file",
        "unknown file",
    ],
)
def test_a_plan_that_breaks_a_rule_is_sent_back(bad: dict[str, Any], reason: str) -> None:
    script = Script(bad, GOING_OUT)
    assert isinstance(ask(script), Plan)
    assert reason in script.complaint


def ask_fast(script: Script, words: str = "I'm going out") -> Plan | Question | CannotDo:
    return asyncio.run(plan_request(words, script.model, NOW, tries_fast=True))


def test_a_simple_plan_needs_no_thinking() -> None:
    script = Script(GOING_OUT)
    assert isinstance(ask_fast(script), Plan)
    assert script.thought == [False]


@pytest.mark.parametrize(
    "hasty",
    [
        steps(step("s1", "text_to_phone", text="I'm late")),
        steps(step("s1", "calendar_on_phone", title="Gym", day="2026-12-29")),
        {"question": "Which file?"},
        {"not_for_me": True},
        {"cannot_do": "I have no tool."},
    ],
)
def test_it_thinks_about_everything_else(hasty: dict[str, Any]) -> None:
    script = Script(hasty, GOING_OUT)
    answer = ask_fast(script)
    assert isinstance(answer, Plan)
    assert [s.tool for s in answer.steps] == ["find_file", "file_to_phone", "lock_mac"]
    assert script.thought == [False, True]


@pytest.mark.parametrize(
    "words",
    [
        "Open the budget, no wait, the invoice",
        "Lock the Mac at 11 tonight",
        "Lock the Mac in ten minutes",
        "Open Mail when the file is here",
        "open mail actually don't",
    ],
)
def test_it_thinks_about_times_conditions_and_second_thoughts(words: str) -> None:
    script = Script(steps(step("s1", "open_app", name="Mail")))
    ask_fast(script, words)
    assert script.thought == [True]


def test_two_bad_fast_plans_are_enough() -> None:
    twice = steps(step("s1", "lock_mac"), step("s2", "lock_mac"))
    script = Script(twice, twice, GOING_OUT)
    assert isinstance(ask_fast(script), Plan)
    assert script.thought == [False, False, True]


def test_a_step_without_settings_may_leave_them_out() -> None:
    bare = {"steps": [{"id": "s1", "tool": "lock_mac"}]}
    assert isinstance(ask(Script(bare)), Plan)


def test_today_without_a_time_is_not_the_past() -> None:
    today = steps(step("s1", "calendar_on_phone", title="Gym", day="2026-12-27"))
    assert isinstance(ask(Script(today)), Plan)


def test_three_bad_plans_are_an_error_and_never_a_plan() -> None:
    bad = steps(step("s1", "find_file", words="booking"))
    with pytest.raises(PlanError, match="other words"):
        ask(Script(bad, bad, bad))


@pytest.mark.parametrize("words", [" ", "a" * 2001])
def test_an_empty_or_endless_request_never_reaches_the_model(words: str) -> None:
    script = Script()
    with pytest.raises(PlanError):
        ask(script, words)
    assert script.asked == []


@pytest.mark.parametrize(
    "bad",
    [
        step("s1", "open_link", url="file:///etc/passwd"),
        step("s1", "open_link", url="shortcuts://run-shortcut?name=x"),
        step("s1", "open_link", url="https://a.com/ b"),
        step("s1", "open_app", name=" "),
        step("s1", "open_app", name="Safari\nand more"),
        step("s1", "open_app", "file_01", name="Safari"),
        step("s1", "file_to_phone"),
        step("s1", "lock_mac", force=True),
        step("s1", "play_music", wish="delete"),
        step("s1", "set_volume", wish="set"),
        step("s1", "set_volume", wish="louder", percent=500),
        step("s1", "run_command", command="ls"),
        step("s1", "delete_file", "file_01"),
    ],
    ids=lambda bad: f"{bad['tool']} {bad['args']}"[:50],
)
def test_the_forms_refuse_a_bad_step(bad: dict[str, Any]) -> None:
    with pytest.raises(ValidationError):
        Plan.model_validate(steps(bad))


def test_every_action_is_described_in_plain_words() -> None:
    plan = Plan.model_validate(
        steps(
            step("s1", "open_app", name="Safari"),
            step("s2", "open_link", url="https://example.com"),
            step("s3", "find_file", words="fee receipt"),
            step("s4", "open_file", "s3"),
            step("s5", "file_to_phone", "s3"),
            step("s6", "text_to_phone", text="Milk"),
            step("s7", "calendar_on_phone", title="Gym", day="2026-12-28", time="18:00"),
            step("s8", "calendar_on_phone", title="Rent", day="2027-01-01"),
            step("s9", "play_music", wish="next", app="Spotify"),
            step("s10", "set_volume", wish="set", percent=30),
            step("s11", "lock_mac"),
            step("s12", "draft_email", surface="default", subject="Synthetic agenda"),
            step("s13", "surface_action", target="example.org", operation="focus", label="Search"),
        )
    )
    assert {s.tool for s in plan.steps} == set(ACTIONS), "a new action needs a sentence here"
    assert describe(plan, []) == [
        "Open Safari on the Mac",
        "Open https://example.com on the Mac",
        "Look on the Mac for the file “fee receipt”",
        "Open the file from step 3 on the Mac",
        "Put the file from step 3 on your phone",
        "Put this on your phone: Milk",
        "Prepare “Gym” in the calendar on your phone, Monday, 28 December 2026 at 18:00",
        "Prepare “Rent” in the calendar on your phone, Friday, 1 January 2027",
        "Skip to the next song in Spotify",
        "Set the volume to 30%",
        "Lock the Mac. You unlock it yourself",
        "Open an email draft: Synthetic agenda",
        "example.org: focus Search",
    ]


@pytest.mark.parametrize("words", ["show me flights to Goa", "open Notes", "play the music"])
def test_it_never_locks_the_mac_unless_somebody_wants_that(words: str) -> None:
    opens = step("s1", "open_app", name="Notes")
    script = Script(steps(opens, step("s2", "lock_mac")), steps(opens))
    plan = ask(script, words)
    assert isinstance(plan, Plan)
    assert [s.tool for s in plan.steps] == ["open_app"]
    assert "Nobody asked to lock" in script.complaint


@pytest.mark.parametrize("words", ["lock it", "I'm leaving", "I'm going out, get it ready"])
def test_it_may_lock_when_the_person_leaves(words: str) -> None:
    assert isinstance(ask(Script(steps(step("s1", "lock_mac"))), words), Plan)


@pytest.mark.parametrize(
    ("words", "day", "is_right"),
    [
        ("gym on Friday at seven", "2027-01-01", True),
        ("gym on Friday at seven", "2027-01-02", False),
        ("gym on Friday at seven", "2027-01-08", False),
        ("gym on Tuesday, no sorry, Wednesday", "2026-12-30", True),
        ("gym on Mondays and Fridays", "2026-12-28", True),
        ("gym next Friday", "2027-01-08", True),
        ("gym next Friday", "2027-01-09", False),
        ("gym on Friday the week after", "2027-01-08", True),
        ("gym on the first", "2027-01-01", True),
    ],
)
def test_an_entry_is_on_the_day_that_was_named(words: str, day: str, is_right: bool) -> None:
    right = steps(step("s1", "calendar_on_phone", title="Gym", day="2027-01-01"))
    script = Script(steps(step("s1", "calendar_on_phone", title="Gym", day=day)), right)
    plan = ask(script, words)
    assert isinstance(plan, Plan)
    assert len(script.asked) == (1 if is_right else 2)
    if not is_right:
        assert "Friday, 2027-01-01" in script.complaint


def test_draft_uses_requested_surface_and_preserves_manual_handoff() -> None:
    wrong = steps(step("s1", "draft_email", surface="gmail", subject="", body=""))
    right = steps(step("s1", "draft_email", surface="default", subject="", body=""))
    script = Script(wrong, right)
    answer = ask(script, "Open a new email draft. Stop there, I will type it myself.")
    assert answer == Plan.model_validate(right)


def test_manual_composition_rejects_model_written_body() -> None:
    wrong = steps(step("s1", "draft_email", surface="default", body="Unrequested body."))
    right = steps(step("s1", "draft_email", surface="default"))
    script = Script(wrong, right)
    assert ask(script, "Open a draft. I'll type the body myself.") == Plan.model_validate(right)


def test_named_stopping_point_prevents_later_steps() -> None:
    first = step("s1", "surface_action", target="example.org", operation="press", label="Compose")
    extra = step(
        "s2",
        "surface_action",
        target="example.org",
        operation="fill",
        label="To",
        value="fixture@example.org",
    )
    script = Script(steps(first, extra), steps(first))
    assert ask(script, "Stop after clicking Compose.") == Plan.model_validate(steps(first))


@pytest.mark.parametrize(
    "words",
    [
        "Schedule delivery tomorrow but stop before confirming.",
        "Save as a draft only.",
        "Don't schedule it.",
        "Open this draft and let me type the body.",
    ],
)
def test_no_commit_at_handoff(words: str) -> None:
    target = "mail.example.org"
    first = step("s1", "surface_action", target=target, operation="focus", label="Body")
    commit = step(
        "s2",
        "surface_action",
        target=target,
        operation="schedule",
        label="Schedule send",
        value="2030-01-01T10:00",
    )
    script = Script(steps(first, commit), steps(first))
    assert ask(script, words) == Plan.model_validate(steps(first))


def test_scheduling_rejects_immediate_send_and_past_times() -> None:
    def action(operation: str, label: str, value: str = "") -> dict[str, Any]:
        return steps(
            step(
                "s1", "surface_action", target="Mail", operation=operation, label=label, value=value
            )
        )

    good = action("schedule", "Send Later", "2026-12-28T10:00")
    script = Script(
        action("press", "Send"), action("schedule", "Send Later", "2025-12-28T10:00"), good
    )
    assert ask(script, "Schedule this draft tomorrow at 10 am") == Plan.model_validate(good)


def test_review_survives_validation_for_unfamiliar_workflow() -> None:
    proposal = steps(step("s1", "open_app", name="Fixture Studio"))
    proposal["review"] = True
    result = ask(Script(proposal), "Arrange a workspace for the design critique")
    assert isinstance(result, Plan)
    assert result.review
