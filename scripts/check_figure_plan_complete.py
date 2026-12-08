#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""A figure plan must DECLARE the evidence every week owes, not just keep its promises.

    python scripts/check_figure_plan_complete.py
    python scripts/check_figure_plan_complete.py --self-test

Why this exists
---------------
Jay, 2026-12-08, on the missing deployment screenshot:

    "this is 1000th time I'm saying you missed the HCP apply screenshot
    again. May I know why are we missing the deployment or the apply
    screenshot every single time?"

The answer was a design flaw in my own gates. Three of them existed:

    check_figures_before_destroy   is every DECLARED slot captured?
    check_figure_evidence          does a card contain what its NAME promises?
    check_figure_annotations       does every DECLARED console slot have its
                                   sidecar and note?

Every one of them reads the plan and validates what is in it. None asks
whether something is missing FROM it. So week 16 shipped with no apply slot at
all, and all three gates reported clean on a week carrying no deployment
evidence. An omitted row was invisible to every check I owned.

This checks the plan for completeness instead: four kinds of evidence every
week of this lab owes a reader, matched against the slot names.
"""
from __future__ import annotations

import argparse
import glob
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Console-first started at week 16, but this requirement is older than that --
# a week has always owed its reader proof that it deployed. Earlier weeks are
# reported as DEBT rather than hidden, the same way figure_evidence_debt works.
ENFORCE_FROM = 16

REQUIRED = {
    "deploy": (r"apply|deploy|hcp-run",
               "proof the week DEPLOYED -- the apply itself, not its aftermath"),
    "validate": (r"validate|verif|proof|claim|measur|window|refus|denied|live|serving",
                 "proof it WORKED -- the week's own claim, measured"),
    "teardown": (r"teardown|cleanup|destroy|empty|nothing-left",
                 "proof it is GONE"),
    "cost": (r"cost|bill|invoice|spend|price",
             "what it COST, read from the bill"),
}

SLOT = re.compile(r"^\|\s*\d+\s*\|\s*`([^`]+\.png)`", re.M)


def missing_kinds(plan_text):
    """Which required kinds of evidence a plan never declares a slot for."""
    names = " ".join(SLOT.findall(plan_text)).lower()
    return [(kind, why) for kind, (pattern, why) in sorted(REQUIRED.items())
            if not re.search(pattern, names)]


def self_test():
    full = ("| 01 | `01-price-check.png` |\n"
            "| 02 | `02-terraform-apply.png` |\n"
            "| 03 | `03-failover-window.png` |\n"
            "| 04 | `04-teardown.png` |\n"
            "| 05 | `05-cost.png` |\n")
    week16 = ("| 01 | `01-price-check.png` |\n"
              "| 04 | `04-failover-group.png` |\n"
              "| 06 | `06-write-window.png` |\n"
              "| 08 | `08-teardown.png` |\n"
              "| 09 | `09-cost.png` |\n")
    cases = [
        ("a complete plan passes", missing_kinds(full) == []),
        ("week 16's real plan is caught for having no apply slot",
         "deploy" in [k for k, _ in missing_kinds(week16)]),
        ("and is NOT wrongly flagged for the three it does have",
         [k for k, _ in missing_kinds(week16)] == ["deploy"]),
        ("an empty plan is missing everything", len(missing_kinds("")) == 4),
        ("a cleanup slot satisfies teardown",
         "teardown" not in [k for k, _ in missing_kinds("| 01 | `01-cleanup.png` |")]),
        ("a deploy.sh-shaped name satisfies deploy",
         "deploy" not in [k for k, _ in missing_kinds("| 01 | `01-deploy-run.png` |")]),
    ]
    bad = 0
    for label, ok in cases:
        print("  [%s] %s" % ("PASS" if ok else "DEAD", label))
        bad += not ok
    print()
    if bad:
        print("%d case(s) DO NOT WORK." % bad)
        return 1
    print("All %d plan-completeness cases pass." % len(cases))
    return 0


def week_number(path):
    m = re.match(r"week-(\d+)", os.path.basename(path))
    return int(m.group(1)) if m else None


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        return self_test()

    blocking, debt, checked = [], [], 0
    for plan in sorted(glob.glob(os.path.join(REPO, "week-*", "docs", "FIGURE_PLAN.md"))):
        week = os.path.dirname(os.path.dirname(plan))
        name = os.path.basename(week)
        num = week_number(week)
        gaps = missing_kinds(open(plan, encoding="utf-8").read())
        checked += 1
        if not gaps:
            continue
        (blocking if (num or 0) >= ENFORCE_FROM else debt).append((name, gaps))

    print("  %d figure plan(s) checked for completeness" % checked)
    for name, gaps in debt:
        print("    [DEBT] %s declares no slot for: %s"
              % (name, ", ".join(k for k, _ in gaps)))
    if not blocking:
        if not debt:
            print("  every plan declares deploy, validate, teardown and cost evidence.")
        return 0
    print()
    for name, gaps in blocking:
        print("    [FAIL] %s" % name)
        for kind, why in gaps:
            print("           no %-9s slot -- %s" % (kind, why))
    print()
    print("  A plan that never declares a slot cannot fail any other gate for")
    print("  missing it. Declare it, or retire it in UNUSED.txt with a reason.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
