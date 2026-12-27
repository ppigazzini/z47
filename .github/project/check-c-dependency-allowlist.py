#!/usr/bin/env python3
"""Audit the C dependency allowlist and first-party baseline.

This tool scans build wiring files for path-like string literals used by C wiring,
classifies them, and fails if new first-party entries are introduced relative to
a checked-in baseline file. A config with a missing or unknown key, or with a
glob that matches no file, fails too: a scan of nothing finds nothing.

`--self-test` proves each of those failures on a scratch tree.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from c_dependency_audit import (
    CONFIG_KEYS,
    load_baseline,
    load_config,
    scan_classified_entries,
    update_baseline_command,
    write_baseline,
)


def self_test() -> int:
    """Run the audit on a scratch tree, once intact and once per way it must fail."""
    intact = {
        "description": "self-test",
        "scan_globs": ["build.zig", "build/**/*.zig"],
        "allowed_external_prefixes": ["dep/"],
        "first_party_prefixes": ["src/"],
        "generated_prefixes": ["generated/"],
        "ignored_prefixes": [],
        "baseline_file": "baseline.txt",
    }
    wired = 'const wired = "src/wired.c";\n'
    # What the case shows, its config, the source it scans, and what the output must name.
    cases: list[tuple[str, dict, str, str | None]] = [
        ("an intact config over a clean tree", intact, "", None),
        ("a first-party C source", intact, wired, "src/wired.c"),
        ("an unknown key", {**intact, "extra": []}, "", "unknown key 'extra'"),
        ("an empty scan_globs", {**intact, "scan_globs": []}, "", "scan_globs is empty"),
        (
            "one glob of two that matches no file",
            {**intact, "scan_globs": ["build.zig", "moved/**/*.zig"]},
            "",
            "'moved/**/*.zig' matches no file",
        ),
    ]
    for key in sorted(CONFIG_KEYS):
        without = {name: value for name, value in intact.items() if name != key}
        cases.append((f"a config without {key}", without, "", f"missing key '{key}'"))

    failures = 0
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "build").mkdir()
        (root / "build.zig").write_text("", encoding="utf-8")
        for what, cfg, source, named in cases:
            (root / "build/steps.zig").write_text(source, encoding="utf-8")
            (root / "config.json").write_text(json.dumps(cfg), encoding="utf-8")
            command = [sys.executable, __file__, "--repo-root", tmp, "--config", "config.json"]
            run = subprocess.run(command, capture_output=True, text=True, check=False)
            output = run.stdout + run.stderr
            expected = 0 if named is None else 1
            if run.returncode != expected or (named or "") not in output:
                failures += 1
                print(f"  FAIL {what}: exit {run.returncode}\n{output}", file=sys.stderr)
    if failures:
        print(f"check-c-dependency-allowlist: --self-test FAILED {failures} case(s)")
        return 1
    print(f"check-c-dependency-allowlist: --self-test OK ({len(cases)} cases)")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Audit C dependency allowlist and first-party baseline"
    )
    parser.add_argument("--repo-root", default=".", help="Repository root path")
    parser.add_argument("--config", help="Path to JSON allowlist config")
    parser.add_argument("--self-test", action="store_true", help="prove this gate fires")
    parser.add_argument(
        "--update-baseline", action="store_true", help="Rewrite baseline from current scan"
    )
    parser.add_argument(
        "--max-first-party",
        type=int,
        default=None,
        help="Fail if detected first-party entries exceed this value",
    )
    parser.add_argument(
        "--print-first-party-count",
        action="store_true",
        help="Print detected first-party entry count and exit",
    )
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if not args.config:
        parser.error("--config is required")

    repo_root = Path(args.repo_root).resolve()
    config_path = (
        (repo_root / args.config).resolve() if not os.path.isabs(args.config) else Path(args.config)
    )
    cfg = load_config(config_path)
    # The config as the regenerate command should spell it: repo-relative when it
    # lives in the repo.
    try:
        config_rel = config_path.relative_to(repo_root).as_posix()
    except ValueError:
        config_rel = str(config_path)

    scan_files, classified = scan_classified_entries(repo_root, cfg)

    baseline_path = (repo_root / cfg["baseline_file"]).resolve()

    if args.print_first_party_count:
        print(len(classified["first-party"]))
        return 0

    if args.update_baseline:
        write_baseline(baseline_path, classified["first-party"], config_rel)
        print(f"Updated baseline: {baseline_path}")
        print(f"First-party entries: {len(classified['first-party'])}")
        return 0

    baseline = load_baseline(baseline_path)
    new_first_party = sorted(classified["first-party"] - baseline)

    print("C dependency audit summary")
    print(f"- scanned files: {len(scan_files)}")
    print(f"- external entries: {len(classified['external'])}")
    print(f"- first-party entries: {len(classified['first-party'])}")
    print(f"- generated entries: {len(classified['generated'])}")
    print(f"- ignored entries: {len(classified['ignored'])}")
    print("- unknown-c entries: 0")

    if new_first_party:
        print("\nERROR: new first-party C dependency entries detected:")
        for e in new_first_party:
            print(f"  {e}")
        print("\nIf intentional, update baseline with:")
        print(f"  {update_baseline_command(config_rel)}")
        return 1

    if args.max_first_party is not None and len(classified["first-party"]) > args.max_first_party:
        print("\nERROR: first-party C dependency cap exceeded:")
        print(f"  detected={len(classified['first-party'])} cap={args.max_first_party}")
        return 1

    print("\nPASS: no new first-party C dependency entries detected.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
