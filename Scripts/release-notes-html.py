#!/usr/bin/env python3
"""Render a release-notes Markdown file as the HTML embedded in appcast.xml.

Sparkle shows the item's <description> in its update window. A
releaseNotesLink to the GitHub release page showed the site's header instead
of the notes, so the notes travel inside the feed.

Covers the subset the notes use: headings, bullet lists, paragraphs, and
inline **bold**, *italic*, `code` and [links](url). Stdlib only.

Usage: release-notes-html.py <notes.md>   (prints the HTML on stdout)
"""
import html
import re
import sys

STYLE = (
    "<style>"
    ":root{color-scheme:light dark}"
    "body{font:13px -apple-system,system-ui,sans-serif;margin:8px 12px;line-height:1.4}"
    "h1{font-size:15px;margin:4px 0 8px}h2{font-size:13px;margin:12px 0 4px}"
    "h3{font-size:12px;margin:10px 0 4px}ul{margin:4px 0;padding-left:18px}"
    "li{margin:2px 0}p{margin:6px 0}code{font:12px ui-monospace,monospace}"
    "</style>"
)


def inline(text: str) -> str:
    # Pull code spans out first so their content is never formatted.
    spans: list[str] = []

    def keep(match: re.Match) -> str:
        spans.append(f"<code>{html.escape(match.group(1))}</code>")
        return f"\x00{len(spans) - 1}\x00"

    text = re.sub(r"`([^`]+)`", keep, text)
    text = html.escape(text, quote=False)
    text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)",
                  lambda m: f'<a href="{html.escape(m.group(2))}">{m.group(1)}</a>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    text = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<i>\1</i>", text)
    return re.sub(r"\x00(\d+)\x00", lambda m: spans[int(m.group(1))], text)


def render(markdown: str) -> str:
    out: list[str] = []
    paragraph: list[str] = []
    in_list = False

    def flush_paragraph() -> None:
        if paragraph:
            out.append(f"<p>{inline(' '.join(paragraph))}</p>")
            paragraph.clear()

    def close_list() -> None:
        nonlocal in_list
        if in_list:
            out.append("</ul>")
            in_list = False

    for raw in markdown.splitlines():
        line = raw.rstrip()
        heading = re.match(r"^(#{1,6})\s+(.*)$", line)
        item = re.match(r"^[-*]\s+(.*)$", line)
        if heading:
            flush_paragraph()
            close_list()
            level = len(heading.group(1))
            out.append(f"<h{level}>{inline(heading.group(2))}</h{level}>")
        elif item:
            flush_paragraph()
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{inline(item.group(1))}</li>")
        elif not line.strip():
            flush_paragraph()
            close_list()
        elif in_list and raw.startswith((" ", "\t")):
            # Continuation of the previous bullet.
            out[-1] = out[-1][:-5] + " " + inline(line.strip()) + "</li>"
        else:
            close_list()
            paragraph.append(line.strip())
    flush_paragraph()
    close_list()
    body = "\n".join(out)
    # The HTML goes inside a CDATA section: it must never close it.
    return STYLE + "\n" + body.replace("]]>", "]]&gt;")


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as f:
        print(render(f.read()))
