"""Finds chemical structures in text, so that they stay in shape and nobody rewrites them.

In Markdown a drawing stands between two lines of three backticks. Code decides what is a drawing,
because the model marked them only some of the time.
"""

import re
from collections.abc import Sequence

FENCE = "```"

_ATOM = r"(?:Cl|Br|Na|Mg|Ca|Fe|[CHONPSRXFIK])"
# Written so that there is only one way to match. Otherwise a long line could take for ever.
_GROUP = rf"[(\[]*{_ATOM}(?:{_ATOM}|[0-9₀-₉'⁺⁻+()\[\]])*"
_BOND = r"[-\u2013\u2014=≡]"  # also the longer dashes
_FORMULA = re.compile(rf"{_BOND}?\s*{_GROUP}(?:\s*{_BOND}\s*{_GROUP}|\s+{_GROUP})*\s*{_BOND}?")
_BONDED = re.compile(rf"{_GROUP}\s*{_BOND}\s*{_GROUP}")
_UPRIGHT = re.compile(r"[|‖│/\\\s]*[|‖│][|‖│/\\\s]*")
_MARK = re.compile(r"\[drawing (\d+)\]", re.IGNORECASE)


def _belongs(line: str) -> bool:
    line = line.strip()
    return line == "+" or bool(_UPRIGHT.fullmatch(line) or _FORMULA.fullmatch(line))


def is_formula(text: str) -> bool:
    """Whether this is a chemical formula, in which one wrong letter makes another substance."""
    plain = text.translate(str.maketrans("₀₁₂₃₄₅₆₇₈₉⁺⁻", "0123456789+-")).strip(" -")
    return bool(_FORMULA.fullmatch(plain) or _BONDED.search(plain))


def _has_bond(line: str) -> bool:
    return bool(_UPRIGHT.fullmatch(line) or _BONDED.search(line))


def _spine(line: str) -> int:
    """Where the carbon stands that the lines above and below hang on to."""
    found = re.match(rf"(?!C(?!l)){_GROUP}\s*{_BOND}\s*(?=C)", line)
    return found.end() if found else 0


def _in_shape(lines: Sequence[str]) -> list[str]:
    """Put the carbons under each other, unless structures already stand side by side."""
    if any(re.search(r"\S\s{3,}\S", line) for line in lines):
        return [line.rstrip() for line in lines]
    lines = [line.strip() for line in lines]
    widest = max(_spine(line) for line in lines)
    return [" " * (widest - _spine(line)) + line for line in lines]


def mark_drawings(text: str) -> str:
    """Put each structure between fences. It has three lines or more, and two with bonds."""
    result: list[str] = []
    run: list[str] = []

    def finish() -> None:
        if len(run) >= 3 and sum(map(_has_bond, run)) >= 2:
            result.extend([FENCE, *_in_shape(run), FENCE])
        else:
            result.extend(run)
        run.clear()

    for line in text.splitlines():
        if _belongs(line):
            run.append(line)
        else:
            finish()
            result.append(line)
    finish()
    return "\n".join(result)


def take_out(texts: Sequence[str]) -> tuple[list[str], list[str]]:
    """Replace each drawing by a mark such as [drawing 1], and return the drawings too."""
    drawings: list[str] = []

    def mark(found: re.Match[str]) -> str:
        drawings.append(found[1])
        return f"[drawing {len(drawings)}]"

    pattern = re.compile(rf"^{FENCE}\n(.*?)\n{FENCE}$", re.DOTALL | re.MULTILINE)
    return [pattern.sub(mark, text) for text in texts], drawings


def is_mark(line: str) -> bool:
    return bool(_MARK.fullmatch(line.strip()))


def lost_marks(text: str, source: str) -> list[str]:
    """Marks of the source that are not in the text."""
    kept = set(_MARK.findall(text))
    return [f"[drawing {number}]" for number in _MARK.findall(source) if number not in kept]


def put_back(markdown: str, drawings: Sequence[str], heading: str) -> str:
    """Replace each mark by its drawing. One that has no mark any more goes to the end."""
    waiting = dict(enumerate(drawings, start=1))
    lines: list[str] = []
    for line in markdown.splitlines():
        numbers = [int(number) for number in _MARK.findall(line)]
        if not any(1 <= number <= len(drawings) for number in numbers):
            lines.append(line)
            continue
        if rest := _MARK.sub("", line).strip(" -:#"):
            lines.append(line[: len(line) - len(line.lstrip("-# "))] + rest)
        for number in numbers:
            if drawing := waiting.pop(number, None):
                lines += ["", FENCE, drawing, FENCE, ""]
    if waiting:
        lines += ["", f"## {heading}"]
        for drawing in waiting.values():
            lines += ["", FENCE, drawing, FENCE]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip() + "\n"
