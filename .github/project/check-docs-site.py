#!/usr/bin/env python3
"""The docs site's nav and llms.txt follow docs/README.md's reading order.

mkdocs.yml builds docs/ into the site pages.yml publishes. Its nav must list the
README first, then each page of the README's "Read In Order" list in that order,
and its llms.txt section the same pages in the same order, each page but the
README described as the README describes it, whitespace aside. So the reading
order is written once, in the README, and a page added, moved or reworded there
and not in mkdocs.yml fails here. The repository README must link the site and
both llms files.

WHAT IT DOES NOT CHECK. A page under docs/ that no nav entry lists, and a link or
an anchor that leads nowhere: `zensical build --strict` fails on those, and this
does not repeat it. Nor whether a description is true of its page.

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

ITEM = re.compile(r"^- \[[^\]]+\]\(([^)#]+)\):\s*(.*?)(?=^- |\Z)", re.MULTILINE | re.DOTALL)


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


def reading_order(index: str) -> list[tuple[str, str]]:
    """Each page of "Read In Order", with its description, in order."""
    section = index.partition("## Read In Order\n")[2].split("\n## ", 1)[0]
    return [(page, words(text)) for page, text in ITEM.findall(section)]


def nav_pages(config: dict[str, Any]) -> list[str]:
    return [
        str(page)
        for entry in config.get("nav") or []
        for page in (entry.values() if isinstance(entry, dict) else [entry])
    ]


def llms_lines(config: dict[str, Any]) -> list[tuple[str, str]]:
    found: list[tuple[str, str]] = []
    for plugin in config.get("plugins") or []:
        if isinstance(plugin, dict) and "llmstxt" in plugin:
            for entries in (plugin["llmstxt"].get("sections") or {}).values():
                for entry in entries:
                    found.extend((str(page), words(str(text))) for page, text in entry.items())
    return found


def problems(config: dict[str, Any], index: str, root_readme: str) -> list[str]:
    order = reading_order(index)
    if not order:
        return [f"{INDEX} has no Read In Order list to hold the site to"]
    pages = ["README.md", *(page for page, _ in order)]
    found: list[str] = []
    nav = nav_pages(config)
    if nav != pages:
        found.append(f"{CONFIG} nav lists {nav}; {INDEX} reads {pages}")
    lines = llms_lines(config)
    if [page for page, _ in lines] != pages:
        found.append(f"{CONFIG} llms.txt lists {[p for p, _ in lines]}; {INDEX} reads {pages}")
    described = dict(order)
    found.extend(
        f"{CONFIG} llms.txt describes {page} as {text!r}; {INDEX} as {described[page]!r}"
        for page, text in lines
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
    found = problems(
        config,
        (repo_root / INDEX).read_text(encoding="utf-8"),
        (repo_root / ROOT_README).read_text(encoding="utf-8"),
    )
    for problem in found:
        print(f"DOCS SITE: {problem}")
    if found:
        print(f"check-docs-site: FAIL ({len(found)} problem(s))")
        return 1
    print(f"check-docs-site: OK (nav and llms.txt list {len(nav_pages(config))} pages in order)")
    return 0


SEED_CONFIG = """site_url: https://example.org/z47/
nav:
  - Home: README.md
  - One: one.md
  - Two: two.md
markdown_extensions:
  - pymdownx.superfences:
      custom_fences:
        - format: !!python/name:pymdownx.superfences.fence_code_format
plugins:
  - search
  - llmstxt:
      sections:
        Read in order:
          - README.md: The index.
          - one.md: the first page
          - two.md: the second
              page
"""
SEED_INDEX = """# Docs

## Read In Order

- [one.md](one.md): the first
  page
- [two.md](two.md): the second page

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
            "  - One: one.md\n  - Two: two.md\n",
            "  - Two: two.md\n  - One: one.md\n",
        ),
        "a page llms.txt leaves out": ("          - two.md: the second\n              page\n", ""),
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
        "a page the index dropped": SEED_INDEX.replace("- [two.md](two.md): the second page\n", ""),
        "an index with no reading order": SEED_INDEX.replace("## Read In Order", "## Pages"),
    }
    for what, index in index_seeds.items():
        if index == SEED_INDEX or not problems(load_config(SEED_CONFIG), index, SEED_README):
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
