#!/usr/bin/env python3
"""The docs site's nav and llms.txt follow docs/README.md's reading order.

mkdocs.yml builds docs/ into the site pages.yml publishes. The README's "Read In
Order" list comes in sections, a `### <title>` heading over the pages each holds.
The nav must list the README first, then each section under the README's title
for it, with the same pages in the same order. The llms.txt sections must be
"Start here", holding the README, then the same sections with the same pages,
each page described as the README describes it, whitespace aside. So the
sections and the reading order are written once, in the README, and a page or a
section added, moved, renamed or reworded there and not in mkdocs.yml fails
here. The repository README must link the site and both llms files.

WHAT IT DOES NOT CHECK. A page under docs/ that no nav entry lists, and a link or
an anchor that leads nowhere: `zensical build --strict` fails on those, and this
does not repeat it. Nor a page's title in the nav, nor whether a description is
true of its page.

PyYAML reads mkdocs.yml: the docs dependency group installs it with zensical, and
.venv has it as a dependency of pre-commit.

Usage:
  check-docs-site.py [--repo-root .]
  check-docs-site.py --self-test   # prove the check fires
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path
from typing import Any

try:
    import yaml
except ModuleNotFoundError:  # pragma: no cover - environment, not logic
    # A missing input and a passing check must not print the same thing.
    print("cannot measure: PyYAML is not installed; run it under `uv run --only-group docs`")
    raise SystemExit(2) from None

CONFIG = "mkdocs.yml"
INDEX = "docs/README.md"
ROOT_README = "README.md"
LLMS_FILES = ("", "llms.txt", "llms-full.txt")
START = "Start here"

HEADING = re.compile(r"^### (.+?)[ \t]*$", re.MULTILINE)
ITEM = re.compile(r"^- \[[^\]]+\]\(([^)#]+)\):\s*(.*?)(?=^- |\Z)", re.MULTILINE | re.DOTALL)

# A section's title and its pages, each with its description.
Section = tuple[str, list[tuple[str, str]]]


class ConfigLoader(yaml.SafeLoader):
    """A safe loader that reads a `!!python/...` tag as its text, never as code."""


ConfigLoader.add_multi_constructor(
    "tag:yaml.org,2002:python/",
    lambda _loader, suffix, _node: f"!!python/{suffix}",
)


def load_config(text: str) -> dict[str, Any]:
    loaded = yaml.load(text, Loader=ConfigLoader)
    if not isinstance(loaded, dict):
        raise TypeError(f"{CONFIG} is not a mapping")
    return loaded


def words(text: str) -> str:
    return " ".join(text.split())


def reading_order(index: str) -> list[Section]:
    """Each section of "Read In Order" with its pages, in order.

    Pages listed before the first heading come back as a section titled "",
    which problems() reports.
    """
    body = index.partition("## Read In Order\n")[2].split("\n## ", 1)[0]
    parts = HEADING.split(body)
    sections = [("", parts[0]), *zip(parts[1::2], parts[2::2], strict=True)]
    found: list[Section] = []
    for title, text in sections:
        pages = [(page, words(description)) for page, description in ITEM.findall(text)]
        if title or pages:
            found.append((title, pages))
    return found


def nav_entries(config: dict[str, Any]) -> list[object]:
    """Each top-level nav entry: a page as its file, a section as (title, files)."""
    found: list[object] = []
    for entry in config.get("nav") or []:
        for title, value in entry.items() if isinstance(entry, dict) else [("", entry)]:
            if isinstance(value, list):
                pages = [
                    str(page)
                    for item in value
                    for page in (item.values() if isinstance(item, dict) else [item])
                ]
                found.append((str(title), pages))
            else:
                found.append(str(value))
    return found


def llms_sections(config: dict[str, Any]) -> list[Section]:
    for plugin in config.get("plugins") or []:
        if isinstance(plugin, dict) and "llmstxt" in plugin:
            return [
                (
                    str(title),
                    [
                        (str(page), words(str(text)))
                        for entry in entries or []
                        for page, text in entry.items()
                    ],
                )
                for title, entries in (plugin["llmstxt"].get("sections") or {}).items()
            ]
    return []


def problems(config: dict[str, Any], index: str, root_readme: str) -> list[str]:
    order = reading_order(index)
    if not order:
        return [f"{INDEX} has no Read In Order list to hold the site to"]
    found = [
        f"{INDEX} lists {[page for page, _ in pages]} under no ### section heading"
        for title, pages in order
        if not title
    ]
    found.extend(
        f"{INDEX} section {title!r} lists no page" for title, pages in order if title and not pages
    )
    sections = [(title, [page for page, _ in pages]) for title, pages in order if title]
    nav = nav_entries(config)
    if nav != ["README.md", *sections]:
        found.append(f"{CONFIG} nav reads {nav}; {INDEX} reads {['README.md', *sections]}")
    lines = llms_sections(config)
    llms = [(title, [page for page, _ in pages]) for title, pages in lines]
    if llms != [(START, ["README.md"]), *sections]:
        found.append(
            f"{CONFIG} llms.txt reads {llms}; {INDEX} reads {[(START, ['README.md']), *sections]}"
        )
    described = {page: text for _, pages in order for page, text in pages}
    found.extend(
        f"{CONFIG} llms.txt describes {page} as {text!r}; {INDEX} as {described[page]!r}"
        for _, pages in lines
        for page, text in pages
        if page in described and text != described[page]
    )
    site = str(config.get("site_url", ""))
    if not site.endswith("/"):
        found.append(f"{CONFIG} site_url {site!r} does not end in /")
    found.extend(
        f"{ROOT_README} does not link {site + name}"
        for name in LLMS_FILES
        if f"({site}{name})" not in root_readme
    )
    return found


def check(repo_root: Path) -> int:
    config = load_config((repo_root / CONFIG).read_text(encoding="utf-8"))
    index = (repo_root / INDEX).read_text(encoding="utf-8")
    found = problems(config, index, (repo_root / ROOT_README).read_text(encoding="utf-8"))
    for problem in found:
        print(f"DOCS SITE: {problem}")
    if found:
        print(f"check-docs-site: FAIL ({len(found)} problem(s))")
        return 1
    order = reading_order(index)
    pages = sum(len(pages) for _, pages in order)
    print(
        f"check-docs-site: OK (nav and llms.txt follow the index: "
        f"{pages} pages in {len(order)} sections, and the home page)"
    )
    return 0


SEED_CONFIG = """site_url: https://example.org/z47/
nav:
  - Home: README.md
  - First:
      - One: one.md
      - Two: two.md
  - Second:
      - Three: three.md
markdown_extensions:
  - pymdownx.superfences:
      custom_fences:
        - format: !!python/name:pymdownx.superfences.fence_code_format
plugins:
  - search
  - llmstxt:
      sections:
        Start here:
          - README.md: The index.
        First:
          - one.md: the first page
          - two.md: the second
              page
        Second:
          - three.md: the third page
"""
SEED_INDEX = """# Docs

## Read In Order

The sections are the nav's.

### First

- [one.md](one.md): the first
  page
- [two.md](two.md): the second page

### Second

- [three.md](three.md): the third page

## By Task
"""
SEED_README = (
    "[site](https://example.org/z47/) [m](https://example.org/z47/llms.txt) "
    "[f](https://example.org/z47/llms-full.txt)\n"
)


def self_test() -> int:
    failures: list[str] = []
    if problems(load_config(SEED_CONFIG), SEED_INDEX, SEED_README):
        failures.append("the clean seed fails")
    config_seeds = {
        "a nav in another order": (
            "      - One: one.md\n      - Two: two.md\n",
            "      - Two: two.md\n      - One: one.md\n",
        ),
        "a nav page under another section": (
            "      - Two: two.md\n  - Second:\n",
            "  - Second:\n      - Two: two.md\n",
        ),
        "a nav section under another title": ("  - Second:\n", "  - Later:\n"),
        "a nav section flattened": (
            "  - First:\n      - One: one.md\n      - Two: two.md\n",
            "  - One: one.md\n  - Two: two.md\n",
        ),
        "a page llms.txt leaves out": ("          - two.md: the second\n              page\n", ""),
        "an llms.txt section under another title": ("        Second:\n", "        Later:\n"),
        "an llms.txt with no Start here": (
            "        Start here:\n          - README.md: The index.\n",
            "",
        ),
        "a description off the index's": ("the first page", "page one"),
        "a site_url with no trailing slash": ("example.org/z47/\n", "example.org/z47\n"),
    }
    for what, (old, new) in config_seeds.items():
        if SEED_CONFIG.count(old) != 1:
            failures.append(f"seed {what!r} does not edit the config once")
            continue
        if not problems(load_config(SEED_CONFIG.replace(old, new)), SEED_INDEX, SEED_README):
            failures.append(f"{what} passes")
    index_seeds = {
        "a page the index dropped": ("- [two.md](two.md): the second page\n", ""),
        "an index with no reading order": ("## Read In Order", "## Pages"),
        "a page under no section heading": ("### First\n\n", ""),
        "an index section under another title": ("### Second", "### Later"),
        "an index section with no page": ("## By Task", "### Empty\n\n## By Task"),
        "an index page moved to another section": (
            "- [two.md](two.md): the second page\n\n### Second\n\n",
            "\n### Second\n\n- [two.md](two.md): the second page\n",
        ),
    }
    for what, (old, new) in index_seeds.items():
        if SEED_INDEX.count(old) != 1:
            failures.append(f"seed {what!r} does not edit the index once")
            continue
        if not problems(load_config(SEED_CONFIG), SEED_INDEX.replace(old, new), SEED_README):
            failures.append(f"{what} passes")
    readme = SEED_README.replace("llms-full.txt", "llms-all.txt")
    if not problems(load_config(SEED_CONFIG), SEED_INDEX, readme):
        failures.append("a README missing the llms-full.txt link passes")
    for failure in failures:
        print(f"self-test: {failure}")
    if failures:
        print("check-docs-site self-test: FAIL")
        return 1
    print("check-docs-site self-test: OK (the clean seed passes; every seeded drift fails)")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-root", default=".")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    return check(Path(args.repo_root).resolve())


if __name__ == "__main__":
    sys.exit(main())
