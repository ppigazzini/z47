#!/usr/bin/env python3
"""Softmenu-table parity audit: the Zig menu_* mirrors must match upstream softmenus.c.

`src/shell/display/softmenus/softmenus.zig` owns `softmenu[]` and every
`menu_*[]` table it points at. Those tables were dumped from the C once, at the
M3.3 port, and nothing has compared them against upstream since -- so a resync
that changes a menu leaves the Zig copy silently stale. The testSuite cannot see
it: it drives commands, not softkey layouts.

Ground truth is the C preprocessor, not a regex. softmenus.c is preprocessed once
per configuration in CONFIGURATIONS, which resolves the per-target `#if`s and
expands every ITM_/MNU_ constant to its number, and the resulting initialisers are
compared against the Zig literals with that configuration's build options applied
to their comptime gates. The configurations are the C47 and R47 models on the
host and on DMCP5: a table gated on the model or the board can only be judged in
a configuration that sets it, and a single host C47 pass once let every C47
firmware ship the R47 menus. The DM42 packages are not among them: their
OPTION_* strips are set by dm42Package in build/firmware.zig, and a Python copy
of that table would be a second source that can drift.

gtk/gdk and the DMCP SDK header are stubbed with empty headers: this only
preprocesses, so the real headers are never needed. The six catalogs that come from the generated
softmenuCatalogs.h (menu_FCNS and friends) need that header; if no build output
is present they are reported as SKIPPED, never silently dropped.

WHICH generated header is not a detail. It is read from src/generated/ of the
imported tree, where `zig build generated` -- the last step of the host-parity
battery -- puts the one the current build produced. The .zig-cache fallback exists
for a tree that built without running `generated`, and it refuses when the cached
copies disagree rather than taking whichever one `glob` yields first: CI restores a
build cache across runs, and picking arbitrarily once compared the Zig owner
against a header generated before the menu_FCNS ITM_SLVP fix and reported a
360-entry drift that did not exist.

SKIPPED is not enough on its own. It prints, but the verdict line still says OK,
and that is how menu_FCNS carried a 364-entry drift -- a missing ITM_SLVP -- right
through the commit that re-ported the other 17 tables: the only CI lane running
this audit does no `zig build`, so all six catalogs skipped on every run. Pass
--require-generated in a lane that HAS build output to turn a skip into a failure.

Exit codes: 0 clean or drift exactly at baseline, 1 new drift or drift that
changed, 2 the audit could not run.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from upstream_paths import upstream_path

# Host build values for the frontier options softmenus.zig gates its tables on
# (build/frontier/frontier.zig defaults; only the dmcp* variants override).
HOST_OPTIONS = {
    "dmcp_build": False,
    "built_for_r47": False,
    "old_hw": False,
    "option_vector": True,
    "option_elec": True,
    "option_slvp_poly": True,
    "option_algdep": True,
    "option_eigen": True,
    "option_xfn_1000": True,
    "option_tvm_amort": True,
    "option_drg_cfg": True,
    "ir_printing": True,
    "extra_info": True,
    "strip_15": False,
    "strip_16": False,
    "strip_17": False,
    "strip_17b": False,
    "strip_17c": False,
    "strip_21_hp35": False,
    "strip_ortho": False,
    "strip_bessel": False,
    "strip_elliptic": False,
}

HOST_DEFINES = ("-DPC_BUILD=1", "-DLINUX=1", "-DOS64BIT=1")
# DMCP5 (NEW_HW) keeps the host option values (build/firmware.zig applies the
# DM42 package strips only to OLD_HW objects) apart from the board itself and
# EXTRA_INFO_ON_CALC_ERROR, which upstream compiles out of every DMCP build.
DMCP5_DEFINES = ("-DDMCP_BUILD=1", "-DNEW_HW=1", "-DOS32BIT=1")
DMCP5_OPTIONS = {"dmcp_build": True, "extra_info": False}
R47 = ("-DCALCMODEL=USER_R47",)

# (label, preprocessor defines, frontier option overrides). The first is the
# host C47 build, whose findings keep their bare menu name in the baseline; the
# others are recorded as `<menu>@<label>`.
CONFIGURATIONS = (
    ("c47-host", HOST_DEFINES, {}),
    ("r47-host", HOST_DEFINES + R47, {"built_for_r47": True}),
    ("c47-dmcp5", DMCP5_DEFINES, DMCP5_OPTIONS),
    ("r47-dmcp5", DMCP5_DEFINES + R47, {**DMCP5_OPTIONS, "built_for_r47": True}),
)

# Menus whose initialiser lives in the generated softmenuCatalogs.h.
GENERATED_CATALOGS = {
    "menu_CONST",
    "menu_FCNS",
    "menu_FCNS_EIM",
    "menu_SYSFL",
    "menu_alpha_INTL",
    "menu_alpha_intl",
}

# The whitespace before [] is not cosmetic: menu_TamMenu is declared `menu_TamMenu []`
# upstream, and a pattern that demanded `menu_TamMenu[]` dropped it from the comparison
# set entirely -- a table absent from BOTH sides reports as neither drift nor absence.
C_MENU_RE = re.compile(r"\b(menu_\w+)\s*\[\]\s*=\s*\{(.*?)\}\s*;", re.S)
ZIG_MENU_RE = re.compile(r"const (menu_\w+) linksection\(code_\w+\) = \[_\]i16\{(.*?)\};", re.S)
# A whole table can be gated too: `= if (COND) [_]i16{...} else [_]i16{...};`.
ZIG_WHOLE_GATED_RE = re.compile(
    r"const (menu_\w+) linksection\(code_\w+\) = if \((.+?)\) \[_\]i16\{(.*?)\} else \[_\]i16\{(.*?)\};",
    re.S,
)
# A uniform table: `const NAME: [N]i16 linksection(...) = @splat(ITEM);`.
ZIG_SPLAT_RE = re.compile(
    r"const (menu_\w+): \[(\d+)\]i16 linksection\(code_\w+\) = @splat\((-?\d+)\);"
)
ZIG_GATED_RE = re.compile(r"\(if \((.+?)\) (.+?) else (.+?)\)", re.S)
ZIG_AS_RE = re.compile(r"@as\(i16, (-?\d+)\)")


def preprocess(repo: Path, catalogs_dir: Path | None, defines: tuple[str, ...]) -> str:
    cc = os.environ.get("CC") or shutil.which("cc") or shutil.which("gcc")
    if cc is None:
        raise SystemExit2("no C preprocessor found (set CC)")
    with tempfile.TemporaryDirectory() as tmp:
        stub = Path(tmp)
        for header in ("gtk/gtk.h", "gdk/gdk.h", "dmcp.h"):
            path = stub / header
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("")
        for header in ("version.h", "softmenuCatalogs.h", "constantPointers.h"):
            if catalogs_dir is None or not (catalogs_dir / header).exists():
                (stub / header).write_text("")
        includes = ["-I", str(stub)]
        if catalogs_dir is not None:
            includes += ["-I", str(catalogs_dir)]
        includes += [
            "-I",
            str(upstream_path(repo, "src/c47")),
            "-I",
            str(upstream_path(repo, "dep/decNumberICU")),
        ]
        cmd = [
            cc,
            "-E",
            "-P",
            *defines,
            *includes,
            str(upstream_path(repo, "src/c47/softmenus.c")),
        ]
        done = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
        if done.returncode != 0:
            raise SystemExit2("preprocessing softmenus.c failed:\n" + done.stderr[-2000:])
        return done.stdout


class SystemExit2(Exception):
    """Audit could not run (exit 2), as distinct from a drift finding (exit 1)."""


def c_menus(preprocessed: str) -> dict[str, list[int] | None]:
    out: dict[str, list[int] | None] = {}
    for match in C_MENU_RE.finditer(preprocessed):
        tokens = [t.strip() for t in match.group(2).split(",") if t.strip()]
        try:
            out[match.group(1)] = [int(eval(t, {"__builtins__": {}}, {})) for t in tokens]
        except Exception:
            out[match.group(1)] = None
    return out


def split_top_level(body: str) -> list[str]:
    items, depth, current = [], 0, ""
    for char in body:
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
        if char == "," and depth == 0:
            items.append(current)
            current = ""
        else:
            current += char
    if current.strip():
        items.append(current)
    return [i for i in items if i.strip()]


def gate_holds(condition: str, options: dict[str, bool]) -> bool:
    expression = condition
    for name, value in options.items():
        expression = re.sub(rf"\b{name}\b", str(value), expression)
    return bool(eval(expression.replace("!", " not "), {"__builtins__": {}}, {}))


def zig_value(token: str, options: dict[str, bool]) -> int:
    token = token.strip()
    gated = ZIG_GATED_RE.fullmatch(token)
    if gated:
        condition, when_true, when_false = gated.groups()
        return zig_value(when_true if gate_holds(condition, options) else when_false, options)
    coerced = ZIG_AS_RE.fullmatch(token)
    return int(coerced.group(1)) if coerced else int(token)


def zig_table(body: str, options: dict[str, bool]) -> list[int]:
    return [zig_value(t, options) for t in split_top_level(re.sub(r"//.*", "", body))]


def zig_menus(source: str, options: dict[str, bool]) -> dict[str, list[int] | None]:
    out: dict[str, list[int] | None] = {}
    for match in ZIG_MENU_RE.finditer(source):
        try:
            out[match.group(1)] = zig_table(match.group(2), options)
        except Exception:
            out[match.group(1)] = None
    for match in ZIG_WHOLE_GATED_RE.finditer(source):
        name, condition, when_true, when_false = match.groups()
        try:
            out[name] = zig_table(
                when_true if gate_holds(condition, options) else when_false, options
            )
        except Exception:
            out[name] = None
    for name, length, value in ZIG_SPLAT_RE.findall(source):
        out[name] = [int(value)] * int(length)
    return out


def digest(c_values: list[int], zig_values: list[int]) -> str:
    payload = repr(c_values) + "|" + repr(zig_values)
    return hashlib.sha256(payload.encode()).hexdigest()[:16]


def find_catalogs_dir(repo: Path) -> Path | None:
    """Where to read the generated softmenuCatalogs.h -- and version.h and
    constantPointers.h -- from.

    `zig build generated` is the last step of run-host-parity-battery.sh, which CI
    runs immediately before this audit, and it copies the header the CURRENT build
    produced into src/generated/ of the imported tree. Read that, and nothing else,
    when it is there: it is one coherent set, written by one build.

    The .zig-cache fallback is for a tree that has built something but not run
    `generated`. It must not pick arbitrarily. CI restores a build cache ACROSS
    RUNS, so `o/*/softmenuCatalogs.h` can hold copies from several commits, and
    `glob` order is whatever the filesystem hands back -- which is how this audit
    compared the Zig owner against a header generated BEFORE the menu_FCNS ITM_SLVP
    fix and reported a 360-entry drift that did not exist, on a tree where the same
    command passed locally. Copies that disagree mean the audit cannot know which
    build it is judging, so it refuses instead of guessing.
    """
    generated = upstream_path(repo, "src/generated")
    if (generated / "softmenuCatalogs.h").is_file():
        return generated

    cache = repo / ".zig-cache"
    if not cache.is_dir():
        return None
    candidates = sorted(cache.glob("o/*/softmenuCatalogs.h"))
    if not candidates:
        return None
    distinct = {hashlib.sha256(path.read_bytes()).hexdigest() for path in candidates}
    if len(distinct) > 1:
        raise SystemExit2(
            f"{len(candidates)} cached softmenuCatalogs.h copies with {len(distinct)} "
            f"distinct contents, and no {generated.name}/softmenuCatalogs.h to say which "
            f"build is current -- run `zig build generated` first"
        )
    return candidates[0].parent


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-root", default=".")
    parser.add_argument("--baseline", default=None)
    parser.add_argument("--write-baseline", action="store_true")
    parser.add_argument(
        "--require-generated",
        action="store_true",
        help=(
            "fail if any menu could not be judged, instead of reporting it as SKIPPED. "
            "Run this in a lane that has build output: without it the six generated "
            "catalogs are unreadable and skip, which reads as clean -- that is how "
            "menu_FCNS held a 364-entry drift through a re-port of the other 17 tables."
        ),
    )
    args = parser.parse_args()

    repo = Path(args.repo_root).resolve()
    baseline_path = (
        Path(args.baseline)
        if args.baseline
        else repo / ".github/project/softmenu-parity-baseline.json"
    )
    owner = repo / "src/shell/display/softmenus/softmenus.zig"

    source = owner.read_text(encoding="utf-8", errors="replace")
    try:
        catalogs_dir = find_catalogs_dir(repo)
        preprocessed = {
            label: preprocess(repo, catalogs_dir, defines) for label, defines, _ in CONFIGURATIONS
        }
    except SystemExit2 as error:
        print(f"softmenu-table parity: CANNOT RUN -- {error}")
        return 2

    drifted: dict[str, dict[str, object]] = {}
    missing: list[str] = []
    skipped: list[str] = []
    # Menus this run could not judge either way. A baseline entry for one of
    # these must NOT read as "fixed": the governance job can run with no build
    # output, and then every generated catalog is unreadable rather than clean.
    unjudged: set[str] = set()
    compared = 0

    for index, (label, _, overrides) in enumerate(CONFIGURATIONS):
        from_c = c_menus(preprocessed[label])
        from_zig = zig_menus(source, {**HOST_OPTIONS, **overrides})

        def key(name: str, label: str = label, index: int = index) -> str:
            return name if index == 0 else f"{name}@{label}"

        for name in sorted(set(from_c)):
            c_values = from_c[name]
            if c_values is None:
                skipped.append(f"{key(name)} (C initialiser not constant-foldable)")
                unjudged.add(key(name))
                continue
            if name not in from_zig:
                if name in GENERATED_CATALOGS:
                    skipped.append(f"{key(name)} (generated catalog, no Zig literal)")
                    unjudged.add(key(name))
                else:
                    missing.append(key(name))
                continue
            zig_values = from_zig[name]
            if zig_values is None:
                skipped.append(f"{key(name)} (Zig literal not evaluable)")
                unjudged.add(key(name))
                continue
            compared += 1
            if c_values != zig_values:
                drifted[key(name)] = {
                    "c_len": len(c_values),
                    "zig_len": len(zig_values),
                    "differing": sum(
                        1 for x, y in zip(c_values, zig_values, strict=False) if x != y
                    )
                    + abs(len(c_values) - len(zig_values)),
                    "digest": digest(c_values, zig_values),
                }

        if absent_catalogs := sorted(n for n in GENERATED_CATALOGS if n not in from_c):
            unjudged.update(key(n) for n in absent_catalogs)
            skipped.append(
                f"{len(absent_catalogs)} generated catalogs absent in {label}, no build output "
                f"to read softmenuCatalogs.h from: {', '.join(absent_catalogs)}"
            )

    print(
        f"softmenu-table parity: compared {compared} menu tables over {len(CONFIGURATIONS)} "
        "configurations, "
        f"{len(drifted)} drifted, {len(missing)} absent from the Zig owner, {len(skipped)} skipped"
    )
    for entry in skipped:
        print(f"  SKIPPED {entry}")
    for name, info in sorted(drifted.items()):
        print(
            f"  DRIFT   {name}: C {info['c_len']} entries, Zig {info['zig_len']}, "
            f"{info['differing']} differ"
        )
    for name in missing:
        print(f"  ABSENT  {name}: in softmenus.c, no Zig literal")

    clean_note = (
        "Every menu_* table in softmenus.zig matches the pinned softmenus.c, and "
        "softmenu[] carries the same descriptors in the same ranks. Keep it that "
        "way: a resync that changes a menu must re-port the Zig table in the same "
        "commit, or this fails."
    )
    drifted_note = (
        "Known softmenu-table drift, frozen per menu by a digest of the (C, Zig) "
        "value pairs. New drift, or a change to a listed one, fails; a menu that "
        "becomes clean also fails, so the baseline is re-pinned rather than left "
        "claiming a fixed menu is broken."
    )
    current = {
        "note": clean_note if not drifted and not missing else drifted_note,
        "drifted": drifted,
        "absent": sorted(missing),
    }

    if args.write_baseline:
        baseline_path.write_text(json.dumps(current, indent=1, sort_keys=True) + "\n")
        print(
            f"softmenu-table parity: wrote baseline ({len(drifted)} drifted, {len(missing)} absent)"
        )
        return 0

    if not baseline_path.exists():
        print(f"FAIL: no baseline at {baseline_path} -- create it with --write-baseline")
        return 1

    baseline = json.loads(baseline_path.read_text())
    known = baseline.get("drifted", {})
    known_absent = set(baseline.get("absent", []))

    failures: list[str] = []
    for name, info in sorted(drifted.items()):
        if name not in known:
            failures.append(
                f"NEW drift in {name} ({info['differing']} entries differ from softmenus.c)"
            )
        elif known[name].get("digest") != info["digest"]:
            failures.append(f"{name} drifted differently than the baseline records")
    for name in sorted(set(known) - set(drifted) - unjudged):
        failures.append(f"{name} now matches softmenus.c -- re-pin with --write-baseline")
    for name in sorted(set(missing) - known_absent):
        failures.append(f"NEW menu absent from the Zig owner: {name}")
    for name in sorted(known_absent - set(missing) - unjudged):
        failures.append(f"{name} is now present -- re-pin with --write-baseline")
    if args.require_generated and skipped:
        # The whole point of this mode: a skip is an unjudged menu, and an unjudged
        # menu is indistinguishable from a clean one in the summary line.
        failures.extend(
            f"unjudged menu in a lane that must judge all of them: {s}" for s in skipped
        )

    if failures:
        print("\nSOFTMENU TABLE PARITY FAILED:")
        for failure in failures:
            print(f"  {failure}")
        print(
            "\nA menu_* table that disagrees with softmenus.c is a softkey the user\n"
            "cannot reach, or one that runs the wrong command. Re-port the table."
        )
        return 1

    print(
        f"\ncheck-softmenu-table-parity: OK ({len(drifted)} drifted and {len(missing)} absent, all at baseline)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
