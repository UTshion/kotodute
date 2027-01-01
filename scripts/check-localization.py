#!/usr/bin/env python3
"""Every Japanese text in the Swift sources needs its English in Shared/Localizable.xcstrings.

    python3 scripts/check-localization.py

Fails when a text has no English, when the two disagree about their placeholders, or when the
catalog holds a text that no source uses. Texts must go through SwiftUI (`Text("…")`) or `L("…")`.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Shared/Localizable.xcstrings"
TARGETS = ["LocalVoiceKeyboard", "Keyboard", "TranscriptionAU", "Shared"]
# Kana tables, filler words: input and output of the keyboard, not texts of the app.
NOT_TEXTS = {"KanaTables.swift", "KeyboardLayout.swift", "TextPostProcessor.swift"}
KEYCAPS = {"゛゜小"}
JAPANESE = re.compile("[ぁ-んァ-ヶ一-龠]|^・$")
PLACEHOLDER = re.compile(r"%(?:\d\$)?(?:@|lld)")
# Calls whose first argument SwiftUI looks up by itself.
LOOKED_UP = re.compile(
    r"(?:\b(?:L|Text|Tab|Picker|Toggle|Section|Label|Button|LabeledContent|SharePreview|TextField|ProgressView)\("
    r"|\.(?:navigationTitle|confirmationDialog|accessibilityLabel|value)\(|\bprompt: )$")


def read_literal(source, start, found):
    """Reads the literal that starts at `start` → (end, text with \\0 for each interpolation)."""
    i, text = start + 1, ""
    while source[i] != '"':
        if source.startswith("\\(", i):
            depth, i, text = 1, i + 2, text + "\0"
            while depth:
                if source[i] == '"':
                    begin = i
                    i, inner = read_literal(source, i, found)
                    found.append((begin, inner))
                    continue
                depth += (source[i] == "(") - (source[i] == ")")
                i += 1
        elif source[i] == "\\":
            text, i = text + source[i:i + 2], i + 2
        else:
            text, i = text + source[i], i + 1
    return i + 1, text


def literals(source):
    found, i = [], 0
    while i < len(source):
        if source.startswith("//", i):
            i = source.find("\n", i) % (len(source) + 1)
        elif source.startswith('"""', i):
            i = source.index('"""', i + 3) + 3
        elif source[i] == '"':
            begin = i
            i, text = read_literal(source, i, found)
            found.append((begin, text))
        else:
            i += 1
    return found


def values(localization):
    if "stringUnit" in localization:
        return [localization["stringUnit"]["value"]]
    return [form["stringUnit"]["value"] for form in localization["variations"]["plural"].values()]


def main():
    strings = json.loads(CATALOG.read_text(encoding="utf-8"))["strings"]
    catalog, problems, used = {}, [], set()
    for key, entry in strings.items():
        catalog.setdefault(PLACEHOLDER.sub("\0", key), []).append(key)
        english = entry.get("localizations", {}).get("en")
        if not english:
            problems.append(f"no English: {key}")
            continue
        for value in values(english):
            # "%1$lld" may repeat; the kinds and their order have to agree.
            kinds = [re.sub(r"\d\$", "", p) for p in PLACEHOLDER.findall(key)]
            got = PLACEHOLDER.findall(value)
            numbered = all("$" in p for p in got)
            if not numbered and got != kinds or numbered and got and max(int(p[1]) for p in got) != len(kinds):
                problems.append(f"placeholders differ: {key} → {value}")
    for path in sorted(p for target in TARGETS for p in (ROOT / target).rglob("*.swift") if p.name not in NOT_TEXTS):
        source = path.read_text(encoding="utf-8")
        for begin, text in literals(source):
            if not JAPANESE.search(text) or text in KEYCAPS:
                continue
            where = f"{path.relative_to(ROOT)}:{source.count(chr(10), 0, begin) + 1}"
            if not LOOKED_UP.search(source[:begin]):
                problems.append(f"{where}: not looked up, use L(…): {text!r}")
            if text in catalog:
                used.add(text)
            else:
                problems.append(f"{where}: not in the catalog: {text!r}")
    problems += [f"not used: {key}" for text, keys in catalog.items() if text not in used for key in keys]
    for problem in problems:
        print(problem.replace("\0", "\\(…)"))
    print(f"{len(strings)} texts, {len(problems)} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
