import subprocess
from pathlib import Path

import pytest

from agent.tools.helper import REPOSITORY, ToolError
from agent.tools.make_pdf import as_document, make_pdf

WHITEBOARD = Path(__file__).parent / "whiteboard.png"

NOTES = "# Plan\n\n## Now\n\n- Call Tom\n- Buy milk\n\nSee you.\n"


@pytest.fixture(scope="module")
def helper() -> None:
    build = ["swift", "build", "--package-path", str(REPOSITORY / "mac/Core")]
    subprocess.run([*build, "--product", "write-pdf"], check=True, capture_output=True)


def test_markdown_becomes_a_document() -> None:
    assert as_document(NOTES, "unused") == {
        "title": "Plan",
        "blocks": [
            {"kind": "heading", "text": "Now"},
            {"kind": "point", "text": "Call Tom"},
            {"kind": "point", "text": "Buy milk"},
            {"kind": "paragraph", "text": "See you."},
        ],
    }


def test_text_without_a_title_uses_the_file_name() -> None:
    assert as_document("Hello", "notes")["title"] == "notes"


def test_nothing_to_write_is_a_clear_error(tmp_path: Path) -> None:
    with pytest.raises(ToolError, match="nothing"):
        make_pdf(" \n", tmp_path / "a.pdf")


@pytest.mark.parametrize("answer", ["", "nonsense", '{"v":1}', '{"v":1,"pages":1}'])
def test_broken_program_is_a_clear_error(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, answer: str
) -> None:
    """The last one says that it worked, but there is no file."""
    program = tmp_path / "write-pdf"
    program.write_text(f"#!/bin/sh\ncat > /dev/null\necho '{answer}'\n")
    program.chmod(0o755)
    monkeypatch.setenv("BRINGBACK_WRITE_PDF", str(program))
    with pytest.raises(ToolError):
        make_pdf(NOTES, tmp_path / "a.pdf")


@pytest.mark.mac
@pytest.mark.usefixtures("helper")
def test_makes_a_real_pdf_and_never_replaces_one(tmp_path: Path) -> None:
    file = tmp_path / "my notes.pdf"
    assert make_pdf(NOTES, file) == 1
    before = file.read_bytes()
    assert before.startswith(b"%PDF-")
    with pytest.raises(ToolError, match="already"):
        make_pdf("# Other", file)
    assert file.read_bytes() == before


@pytest.mark.mac
@pytest.mark.usefixtures("helper")
def test_photos_get_their_own_pages(tmp_path: Path) -> None:
    photo = tmp_path / "photo.jpg"
    convert = ["sips", "-s", "format", "jpeg", str(WHITEBOARD), "--out", str(photo)]
    subprocess.run(convert, check=True, capture_output=True)
    assert make_pdf(NOTES, tmp_path / "a.pdf", [photo.read_bytes()] * 2) == 3
    with pytest.raises(ToolError, match="photo"):
        make_pdf(NOTES, tmp_path / "b.pdf", [b"broken"])
    assert not (tmp_path / "b.pdf").exists()


def test_drawing_keeps_its_spaces() -> None:
    drawn = as_document("# Sugar\n\n- Sweet\n\n```\n    CHO\n    |\nH - C - OH\n```\n\n- End", "x")
    assert drawn["blocks"] == [
        {"kind": "point", "text": "Sweet"},
        {"kind": "drawing", "text": "    CHO\n    |\nH - C - OH"},
        {"kind": "point", "text": "End"},
    ]
    assert as_document("```\nC - H", "x")["blocks"] == [{"kind": "drawing", "text": "C - H"}]
