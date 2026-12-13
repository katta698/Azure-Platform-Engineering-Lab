#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Console-first figures, enforced instead of remembered.

    python scripts/check_figure_annotations.py
    python scripts/check_figure_annotations.py --self-test

The practice (see CLAUDE.md, confirmed 2026-12-01) says a console figure
carries numbered callouts, the callouts live in a committed JSON sidecar, the
un-annotated capture is kept as NAME.raw.png so the figure can be re-annotated
after the environment is gone, and a terminal figure is allowed only where the
console has no surface -- with the caption saying why in one sentence.

Four rules, applied to weeks 16 and later, because that is where the practice
starts. Earlier weeks taught through terminal cards and are not retrofitted.

    1. a slot captured as terminal must state why the console cannot show it
    2. a console slot that exists on disk keeps its NAME.raw.png
    3. a console slot that exists on disk has a sidecar with at least one mark
    4. every slot has an entry in FIGURE_NOTES.md

Rule 1 is the one worth arguing about. The practice says that if the sentence
explaining the CLI cannot be written, the figure should have been a console
capture -- so the check asks for the sentence rather than the intention.
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FIRST_WEEK = 16

# | 01 | `01-auth-blade.png` | console | what it proves | check |
ROW = re.compile(r"^\|\s*(\d+)\s*\|\s*`([^`]+\.png)`\s*\|([^|]*)\|([^|]*)\|", re.M)

# "app page" counts as a visual capture, not a CLI one. The rule this gate
# enforces is console-over-COMMAND: a terminal figure has to justify itself
# because it could usually have been a screenshot of a screen. A screenshot of
# the app's own page already IS a screen -- it is the thing being built -- and
# demanding "why can the console not show this" of it is a category error.
# Week 17 hit this with the refused secret: the app reports which step failed,
# which is better evidence than a curl, and the gate asked it to apologise.
CONSOLE = re.compile(r"console|portal|app page|browser", re.I)

# The sentence rule 1 asks for. Deliberately a small set of literal phrasings:
# a vaguer pattern would accept any mention of the word console and the rule
# would stop meaning anything.
WHY_NOT_CONSOLE = re.compile(
    r"no (console|portal) surface"
    r"|(console|portal) has no"
    r"|not (visible|reported|shown) in the (console|portal)"
    r"|(console|portal) does not (show|report|surface)",
    re.I,
)

# `## 03 - the authentication blade` in FIGURE_NOTES.md
NOTE = re.compile(r"^##\s*(\d+)\b", re.M)


def sidecar_names(png):
    """The sidecar spellings accepted for a figure, in preference order.

    annotate.py is documented with `<figure.png> <figure.marks.json>`; the
    practice write-up shows a plain `.json`. Both are accepted so the check
    does not become an argument about a suffix.
    """
    stem = png[:-4] if png.endswith(".png") else png
    return (stem + ".marks.json", stem + ".json")


def marks_ok(text):
    """True if a sidecar carries at least one usable mark."""
    try:
        data = json.loads(text)
    except ValueError:
        return False
    marks = data.get("marks")
    if not isinstance(marks, list) or not marks:
        return False
    for m in marks:
        if not isinstance(m, dict) or "n" not in m:
            return False
        at = m.get("at")
        if not (isinstance(at, (list, tuple)) and len(at) == 2):
            return False
    return True


def failures(plan_text, notes_text, on_disk, sidecars):
    """[(slot, filename, rule, detail)] for everything the practice refuses.

    Pure, so --self-test drives it without touching the filesystem.
    `on_disk` is a set of PNG filenames; `sidecars` is {filename: text}.
    """
    bad = []
    noted = set(NOTE.findall(notes_text))

    for num, png, method, proves in ROW.findall(plan_text):
        method = method.strip()
        is_console = bool(CONSOLE.search(method))

        if not is_console and not WHY_NOT_CONSOLE.search(proves):
            bad.append((num, png, "no-reason",
                        "captured as '%s' and does not say why the console "
                        "cannot show it" % (method or "?")))

        if is_console and png in on_disk:
            stem = png[:-4]
            if stem + ".raw.png" not in on_disk:
                bad.append((num, png, "no-raw",
                            "annotated figure with no %s.raw.png beside it"
                            % stem))
            found = [n for n in sidecar_names(png) if n in sidecars]
            if not found:
                bad.append((num, png, "no-sidecar",
                            "no callout sidecar (%s)" % sidecar_names(png)[0]))
            elif not marks_ok(sidecars[found[0]]):
                bad.append((num, png, "bad-sidecar",
                            "%s carries no usable mark {n, at:[x,y]}" % found[0]))

        if num not in noted:
            bad.append((num, png, "no-note",
                        "no '## %s' entry in FIGURE_NOTES.md" % num))

    return bad


def self_test():
    PLAN = (
        "| # | Slot | Method | What it must prove | Check |\n"
        "| --- | --- | --- | --- | --- |\n"
        "| 01 | `01-auth-blade.png` | console | Entra-only auth | greyed out |\n"
        "| 02 | `02-failover-group.png` | console | the listener | primary named |\n"
        "| 03 | `03-write-window.png` | terminal | how long writes failed, which"
        " the portal has no surface for | seconds measured |\n"
        "| 04 | `04-latency.png` | terminal | the p50 | a number |\n"
        "| 05 | `05-not-captured-yet.png` | console | the teardown | zero |\n"
    )
    NOTES = "## 01 - x\n## 02 - y\n## 03 - z\n## 04 - w\n## 05 - v\n"
    GOOD = '{"marks": [{"n": 1, "at": [10, 20], "say": "here"}]}'

    on_disk = {"01-auth-blade.png", "01-auth-blade.raw.png",
               "02-failover-group.png"}
    sidecars = {"01-auth-blade.marks.json": GOOD,
                "02-failover-group.json": '{"marks": []}'}
    got = failures(PLAN, NOTES, on_disk, sidecars)
    rules = {(n, r) for n, _, r, _ in got}

    cases = [
        ("a terminal slot that says why the console cannot show it passes",
         ("03", "no-reason") not in rules),
        ("a terminal slot with no such sentence is caught",
         ("04", "no-reason") in rules),
        ("a console figure with raw + marks passes clean",
         not [r for n, _, r, _ in got if n == "01"]),
        ("a console figure with no .raw.png is caught",
         ("02", "no-raw") in rules),
        ("an empty marks list is caught, not accepted as a sidecar",
         ("02", "bad-sidecar") in rules),
        ("a slot not yet captured is not asked for annotations",
         not [r for n, _, r, _ in got if n == "05"]),
        ("a missing note is caught",
         ("01", "no-note") in {(n, r) for n, _, r, _ in
                               failures(PLAN, "## 02 - y\n", on_disk, sidecars)}),
        ("a mark without a target point is not usable",
         not marks_ok('{"marks": [{"n": 1}]}')),
        ("a sidecar that is not JSON is not usable",
         not marks_ok("marks: 1")),
    ]
    bad = 0
    for label, ok in cases:
        print("  [%s] %s" % ("PASS" if ok else "DEAD", label))
        bad += not ok
    print()
    if bad:
        print("%d case(s) DO NOT WORK." % bad)
        return 1
    print("All %d console-first cases pass." % len(cases))
    return 0


def week_number(folder):
    m = re.match(r"week-(\d+)", os.path.basename(folder))
    return int(m.group(1)) if m else None


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("weeks", nargs="*", help="substring of a week folder")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        return self_test()

    checked = 0
    bad = []
    for plan in sorted(glob.glob(os.path.join(REPO, "week-*", "docs",
                                              "FIGURE_PLAN.md"))):
        week = os.path.dirname(os.path.dirname(plan))
        name = os.path.basename(week)
        num = week_number(week)
        if num is None or num < FIRST_WEEK:
            continue
        if args.weeks and not any(w in name for w in args.weeks):
            continue

        shots = os.path.join(week, "docs", "blog", "screenshots")
        on_disk = set(os.listdir(shots)) if os.path.isdir(shots) else set()
        sidecars = {f: open(os.path.join(shots, f), encoding="utf-8").read()
                    for f in on_disk if f.endswith(".json")}

        notes_path = os.path.join(week, "docs", "FIGURE_NOTES.md")
        notes = ""
        if os.path.isfile(notes_path):
            notes = open(notes_path, encoding="utf-8").read()
        else:
            bad.append((name, "-", "no-notes-file",
                        "docs/FIGURE_NOTES.md does not exist; the captions and "
                        "the reference PDF both come from it"))

        plan_text = open(plan, encoding="utf-8").read()
        checked += 1
        for slot, png, rule, detail in failures(plan_text, notes, on_disk,
                                                sidecars):
            bad.append((name, "%s %s" % (slot, png), rule, detail))

    print("  %d week(s) checked against the console-first practice "
          "(week %d onward)" % (checked, FIRST_WEEK))
    if not bad:
        print("  every console figure keeps its raw capture, its callouts and "
              "its note.")
        return 0
    print()
    for week, slot, rule, detail in bad:
        print("    [%s] %s  %s" % (rule.upper(), week, slot))
        print("           %s" % detail)
    print()
    print("  A console figure without its sidecar cannot be re-annotated once")
    print("  the resources are gone, and a CLI figure nobody can justify is a")
    print("  console figure that was not taken.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
