"""Validate local links and ATX headings in repository Markdown, offline."""
import os
from pathlib import Path
import re
import sys
from urllib.parse import unquote, urlsplit

ROOT = Path.cwd()
LINK = re.compile(r'(?:\]\(\s*|^ {0,3}\[[^\]]+\]:\s*)(?:<([^>]+)>|([^\s)]+))')


def documents():
    # Also support a clean checkout-index export, which has no Git metadata.
    for directory, folders, names in os.walk(ROOT):
        folders[:] = [f for f in folders if f not in {".git", ".build", ".swiftpm", "DerivedData", "build"}]
        for name in sorted(names):
            source = Path(directory, name)
            if source.suffix.lower() == ".md" and not source.is_symlink():
                yield source


def lines(source):
    fence = None
    for number, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
        if fence:
            if fence.fullmatch(line):
                fence = None
            continue
        opening = re.match(r"^ {0,3}(`{3,}|~{3,})", line)
        if opening:
            marker = opening[1]
            fence = re.compile(r" {0,3}" + marker + marker[0] + r"*\s*")
            continue
        yield number, line


def check():
    anchors = {}
    links = []
    for source in documents():
        headings = anchors[source] = set()
        for number, line in lines(source):
            heading = re.match(r"^ {0,3}#{1,6}\s+(.+)", line)
            if heading:
                title = re.sub(r"\s+#+$", "", heading[1]).strip().lower()
                base = re.sub(r"[^\w -]", "", title).replace(" ", "-")
                slug = base
                suffix = 0
                while slug in headings:
                    suffix += 1
                    slug = f"{base}-{suffix}"
                headings.add(slug)
            for match in LINK.finditer(re.sub(r"(`+).*?\1", "", line)):
                url = urlsplit(match[1] or match[2])
                if not url.scheme and not url.netloc:
                    links.append((source, number, url))
    failed = False
    for source, number, url in links:
        target = (source.parent / unquote(url.path)).resolve() if url.path else source
        if not target.is_relative_to(ROOT) or not target.exists():
            error = "missing target"
        elif url.fragment and unquote(url.fragment) not in anchors.get(target, ()):
            error = "missing anchor"
        else:
            continue
        print(f"{source.relative_to(ROOT)}:{number}: {error}", file=sys.stderr)
        failed = True
    print(f"Checked {len(links)} local links in {len(anchors)} Markdown files.")
    return int(failed)


if __name__ == "__main__":
    sys.exit(check())
