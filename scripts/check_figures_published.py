#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""A figure committed to this repo must appear in the published post.

    python scripts/check_figures_published.py
    python scripts/check_figures_published.py --self-test

Why this exists
---------------
Measured 2026-12-08 across all sixteen weeks: weeks 12, 13 and 14 each commit
an `02-terraform-apply.png` that appears in NO post. Week 14's is a correct,
honest capture of the apply -- `Plan: 20 to add`, the creation timings, the
server taking 9m6s -- captured on 22 November and never published. None of
those three posts mentions `terraform apply` at all.

So the complaint that the apply screenshot is always missing was true, and the
cause was not always a missing capture. Sometimes it was captured and then
left in the repo.

Rule 5 of the console-first practice says every figure goes in the published
post. This is that rule, enforced. A figure nobody can see is a figure that
was not taken, as far as a reader is concerned.

The blog lives in a separate checkout, so this is skipped -- loudly -- when
that checkout is not present.
"""
from __future__ import annotations

import argparse
import glob
import io
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BLOG = os.environ.get("AZURE_BLOG_POSTS", r"C:/Projects/Engineering/katta698-azure/posts")

# Weeks published before the practice was written. Reported, never hidden.
ENFORCE_FROM = 15


def unpublished(figures, post_text):
    """Figure filenames the post never references. Pure, for --self-test."""
    return [f for f in sorted(figures) if f not in post_text]


def self_test():
    post = '<img src="https://raw.../01-a.png" /> and <img src=".../03-c.png" />'
    cases = [
        ("a figure the post shows is not reported",
         "01-a.png" not in unpublished(["01-a.png", "03-c.png"], post)),
        ("a committed figure the post never shows IS reported",
         unpublished(["01-a.png", "02-b.png"], post) == ["02-b.png"]),
        ("an empty post means everything is unpublished",
         len(unpublished(["01-a.png", "02-b.png"], "")) == 2),
        ("no figures, no complaint", unpublished([], post) == []),
    ]
    bad = 0
    for label, ok in cases:
        print("  [%s] %s" % ("PASS" if ok else "DEAD", label))
        bad += not ok
    print()
    if bad:
        print("%d case(s) DO NOT WORK." % bad)
        return 1
    print("All %d publication cases pass." % len(cases))
    return 0


def week_number(folder):
    m = re.match(r"week-(\d+)", os.path.basename(folder))
    return int(m.group(1)) if m else None


def find_post(folder):
    """The post for a week folder, matched on the week number rather than the
    slug -- week-01-landing-zone publishes as week-01-azure-landing-zone."""
    num = week_number(folder)
    if num is None:
        return None
    for p in sorted(glob.glob(os.path.join(BLOG, "week-%02d-*.html" % num))):
        body = io.open(p, encoding="utf-8", errors="replace").read()
        if "Azure" in body and "gcp" not in os.path.basename(p):
            return p
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        return self_test()

    if not os.path.isdir(BLOG):
        print("  the blog checkout is not at %s -- this gate checked NOTHING." % BLOG)
        print("  Set AZURE_BLOG_POSTS if it lives elsewhere.")
        return 0

    blocking, debt, checked = [], [], 0
    for shots in sorted(glob.glob(os.path.join(REPO, "week-*", "docs", "blog", "screenshots"))):
        folder = os.path.dirname(os.path.dirname(os.path.dirname(shots)))
        name = os.path.basename(folder)
        figs = [os.path.basename(f) for f in glob.glob(os.path.join(shots, "*.png"))
                if not f.endswith(".raw.png")]
        if not figs:
            continue
        post = find_post(folder)
        checked += 1
        if post is None:
            debt.append((name, ["(no published post found)"]))
            continue
        gone = unpublished(figs, io.open(post, encoding="utf-8", errors="replace").read())
        if not gone:
            continue
        (blocking if (week_number(folder) or 0) >= ENFORCE_FROM else debt).append((name, gone))

    print("  %d week(s) checked: committed figures against the published post" % checked)
    for name, gone in debt:
        print("    [DEBT] %s -- committed but never published: %s" % (name, ", ".join(gone)))
    if not blocking:
        if not debt:
            print("  every committed figure appears in its post.")
        return 0
    print()
    for name, gone in blocking:
        print("    [FAIL] %s" % name)
        for f in gone:
            print("           %s is committed and appears in no post" % f)
    print()
    print("  A figure a reader cannot see was not taken, as far as they know.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
