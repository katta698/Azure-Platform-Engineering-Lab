#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Render a week's figures and their notes into one PDF.

    python scripts/make_figure_pdf.py week-30-ebs-snapshot-protection

Reads `docs/FIGURE_NOTES.md` (one `## NN - title` section per figure, each a
bullet list) and pairs each section with the matching `docs/blog/screenshots/
NN-*.png`. A figure with no note, or a note with no figure, is reported rather
than skipped quietly.

The PDF is written outside the repo by default: it is a rebuild of files that
are already committed, so committing it only doubles their weight.
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import html
import os
import re
import sys
import tempfile
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

CSS = """
body { font-family: Segoe UI, Arial, sans-serif; color: #232F3E; margin: 0; }
.fig { page-break-after: always; padding: 28px 34px; }
.fig:last-child { page-break-after: auto; }
h1 { font-size: 20px; margin: 0 0 2px 0; }
.sub { color: #687078; font-size: 12px; margin-bottom: 14px; }
img { width: 100%; border: 1px solid #d5d9dd; border-radius: 6px; }
ul { font-size: 13px; line-height: 1.55; padding-left: 18px; margin-top: 14px; }
li { margin-bottom: 6px; }
b, strong { color: #232F3E; }
.cover { padding: 120px 60px; }
.cover h1 { font-size: 32px; }
.cover p { font-size: 14px; color: #687078; line-height: 1.6; }
"""


def parse_notes(path: Path):
    """Return [(number, title, [bullet_html, ...])] in file order."""
    out, cur = [], None
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^##\s+(\d{2})\s+[—-]\s+(.*)$", line.strip())
        if m:
            cur = (m.group(1), m.group(2).strip(), [])
            out.append(cur)
            continue
        if cur is not None and line.strip().startswith("- "):
            cur[2].append(inline(line.strip()[2:]))
    return out


def inline(s: str) -> str:
    s = html.escape(s)
    s = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", s)
    s = re.sub(r"`(.+?)`", r"<code>\1</code>", s)
    s = re.sub(r"\*(.+?)\*", r"<i>\1</i>", s)
    return s


def data_uri(p: Path) -> str:
    return "data:image/png;base64," + base64.b64encode(p.read_bytes()).decode()


async def render(html_text: str, out: Path):
    from playwright.async_api import async_playwright
    tmp = Path(tempfile.gettempdir()) / "figure_pdf.html"
    tmp.write_text(html_text, encoding="utf-8")
    async with async_playwright() as p:
        b = await p.chromium.launch()
        page = await b.new_page()
        await page.goto(tmp.as_uri())
        await page.wait_for_timeout(600)
        await page.pdf(path=str(out), format="A4", landscape=True,
                       print_background=True,
                       margin={"top": "0", "bottom": "0", "left": "0", "right": "0"})
        await b.close()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("week", help="week directory name")
    ap.add_argument("--out", default=None)
    a = ap.parse_args()

    root = Path(__file__).resolve().parent.parent / a.week
    notes = parse_notes(root / "docs" / "FIGURE_NOTES.md")
    shots = root / "docs" / "blog" / "screenshots"

    missing, blocks = [], []
    title = a.week.replace("-", " ")
    blocks.append(
        '<div class="fig cover"><h1>%s</h1>'
        '<p>Every figure in the lab, in the order a reader performs them, with '
        'what the screen is, why the step exists, and what is worth knowing. '
        'Built from the committed screenshots and their notes.</p></div>'
        % html.escape(title))

    for num, head, bullets in notes:
        found = sorted(shots.glob("%s-*.png" % num))
        found = [f for f in found if not f.name.endswith(".raw.png")]
        if not found:
            missing.append(num)
            continue
        blocks.append(
            '<div class="fig"><h1>%s &nbsp;&middot;&nbsp; %s</h1>'
            '<div class="sub">%s</div><img src="%s"><ul>%s</ul></div>'
            % (num, html.escape(head), html.escape(found[0].name),
               data_uri(found[0]),
               "".join("<li>%s</li>" % b for b in bullets)))

    out = Path(a.out) if a.out else Path(tempfile.gettempdir()) / ("%s-figures.pdf" % a.week)
    doc = "<html><head><meta charset='utf-8'><style>%s</style></head><body>%s</body></html>" % (
        CSS, "".join(blocks))
    asyncio.run(render(doc, out))

    print("Wrote %s  (%d figure(s))" % (out, len(blocks) - 1))
    if missing:
        print("No screenshot for note(s): %s" % ", ".join(missing))
    noted = {n for n, _, _ in notes}
    for f in sorted(shots.glob("*.png")):
        if f.name.endswith(".raw.png"):
            continue
        if f.name[:2] not in noted:
            print("No note for figure: %s" % f.name)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
