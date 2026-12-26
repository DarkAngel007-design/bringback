import pytest

from agent.tools.drawings import lost_marks, mark_drawings, put_back, take_out

SUGAR = "CH2OH\n|\nC = O\n|\nHO - C - H\n|\nCH2 - O - P"
DRAWN = "     CH2OH\n     |\n     C = O\n     |\nHO - C - H\n     |\n     CH2 - O - P"


def test_structure_is_marked_and_its_carbons_line_up() -> None:
    marked = mark_drawings(f"Fructose\n{SUGAR}\nis a ketose")
    assert marked == f"Fructose\n```\n{DRAWN}\n```\nis a ketose"


def test_structures_side_by_side_stay_as_they_are() -> None:
    both = "CHO        CH2OH\n|          |\nH-C-OH     C=O\n|          |\nCH2OH      CH2OH"
    assert mark_drawings(both) == f"```\n{both}\n```"


@pytest.mark.parametrize(
    "text",
    [
        "Milk\nEggs\nBread",
        "OH\nNO\nHI",  # no bonds
        "C - H\nis a bond",
        "10 - 12 Physics\n12 - 14 Chemistry\n14 - 16 Biology",
        "Fructose-6-phosphate\nErythrose-4-phosphate\nG3P + DHAP",
        "- Call Tom\n- Buy milk\n- Pay rent",
        "",
    ],
)
def test_ordinary_text_is_left_alone(text: str) -> None:
    assert mark_drawings(text) == text


def test_long_line_is_decided_quickly() -> None:
    """A careless pattern would need years for this."""
    assert "x" in mark_drawings("C2H5(OH)2" * 300 + "x")


def test_drawings_are_taken_out_and_come_back_in_place() -> None:
    texts, drawings = take_out([mark_drawings(f"Fructose\n{SUGAR}"), mark_drawings(SUGAR)])
    assert texts == ["Fructose\n[drawing 1]", "[drawing 2]"]
    assert drawings == [DRAWN, DRAWN]
    notes = "# Sugar\n\n- Fructose: [drawing 1]\n- [drawing 2]\n- Sweet\n"
    fence = f"```\n{DRAWN}\n```"
    assert put_back(notes, drawings, "Rest") == (
        f"# Sugar\n\n- Fructose\n\n{fence}\n\n{fence}\n\n- Sweet\n"
    )


def test_no_drawing_is_lost_or_shown_twice() -> None:
    notes = "# Sugar\n\n- [drawing 1]\n- [drawing 1]\n- [drawing 9]\n"
    result = put_back(notes, ["C - H", "O - H"], "Rest")
    assert result.count("C - H") == 1
    assert result.endswith("## Rest\n\n```\nO - H\n```\n")
    assert lost_marks(notes, "[drawing 1]\n[drawing 2]") == ["[drawing 2]"]
