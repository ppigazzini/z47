#!/usr/bin/env bash
# Tests import-upstream-pin.py against a throwaway repository.
#
# WHY THIS EXISTS. The import is the only sanctioned way to change the imported
# tree, and a maintainer runs it by hand at the start of a resync, so a defect in
# it shows only when the next resync needs it. Each case builds the state it
# needs in a scratch repository: an upstream commit with a file, a directory and
# a gitlink, and a z47 commit that mounts it under upstream/ minus its
# [not-carried] paths. check-imported-tree-pin.py then judges every result the
# script stages.
#
# Run from the repo root.
set -uo pipefail

cd "$(dirname "$0")/../.." || exit 1
IMPORT="$PWD/.github/project/import-upstream-pin.py"
PIN_CHECK="$PWD/.github/project/check-imported-tree-pin.py"
DIVERGENCES=".github/project/imported-tree-divergences.txt"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
repo="$work/repo"
failures=0

check() {
    if [ "$3" = "$2" ]; then echo "  ok   $1"
    else echo "  FAIL $1: expected $2, got $3"; failures=$((failures + 1)); fi
}

g() { git -C "$repo" -c user.name=test -c user.email=test@invalid -c commit.gpgsign=false "$@"; }

divergences() {
    printf '[not-carried]\n'
    printf '%s\n' "$@"
    printf '\n[patched]\n'
}

echo "test-import-upstream-pin:"

# The upstream commit: src/a.c carried, src/b.c never carried, res/SCRIPTS and
# the dep/lib gitlink carried or not as a case decides.
git init -q -b up "$repo"
mkdir -p "$repo/src" "$repo/res/SCRIPTS"
echo a >"$repo/src/a.c"
echo b >"$repo/src/b.c"
echo x >"$repo/res/SCRIPTS/x.t47"
g add src res
gitlink=1111111111111111111111111111111111111111
g update-index --add --cacheinfo "160000,$gitlink,dep/lib"
g commit -q -m upstream
pin="$(g rev-parse HEAD)"

# The z47 commit: upstream/ holds the pin minus src/b.c, res/SCRIPTS and dep/lib.
g checkout -q --orphan main
g rm -rq --cached .
rm -rf "$repo/src" "$repo/res"
mkdir -p "$repo/.github/project" "$repo/upstream/src"
printf 'UPSTREAM_COMMIT=%s\nUPSTREAM_ROOT=upstream\nUPSTREAM_PIN_UPDATED=2000-01-01\n' "$pin" \
    >"$repo/.github/project/upstream-pin.env"
divergences src/b.c res/SCRIPTS dep/lib >"$repo/$DIVERGENCES"
echo a >"$repo/upstream/src/a.c"
g add .github upstream
g commit -q -m z47
python3 "$PIN_CHECK" --repo-root "$repo" >/dev/null 2>&1
check "the starting tree is at its pin" 0 $?

# 1. The current pin and unchanged lists: nothing to import, nothing staged.
out="$(python3 "$IMPORT" "$pin" --repo-root "$repo" 2>&1)"
check "a run at the pin with unchanged lists exits 0" 0 $?
case "$out" in *"nothing to import"*) r=said ;; *) r="$out" ;; esac
check "it says there is nothing to import" said "$r"
check "it stages nothing" "" "$(g status --porcelain)"

# 2. A dirty tracked file besides the divergences file: refused, nothing staged.
divergences src/b.c dep/lib >"$repo/$DIVERGENCES"
echo '# dirty' >>"$repo/upstream/src/a.c"
python3 "$IMPORT" "$pin" --repo-root "$repo" >/dev/null 2>&1
check "another dirty tracked file is refused" 1 $?
check "the refusal stages nothing" "" "$(g diff --cached --name-only)"
g checkout -q -- .

# 3. res/SCRIPTS and dep/lib out of [not-carried] at the current pin: both carried.
divergences src/b.c >"$repo/$DIVERGENCES"
python3 "$IMPORT" "$pin" --repo-root "$repo" >/dev/null 2>&1
check "carrying two paths at the pin exits 0" 0 $?
check "the gitlink is carried at upstream's commit" "160000 $gitlink 0	upstream/dep/lib" \
    "$(g ls-files -s upstream/dep/lib)"
check "the directory is carried" x "$(cat "$repo/upstream/res/SCRIPTS/x.t47" 2>/dev/null)"
check "the edited divergences file is staged" "$DIVERGENCES" \
    "$(g diff --cached --name-only -- "$DIVERGENCES")"
check "the pin file is left alone" "" "$(g diff --cached --name-only -- .github/project/upstream-pin.env)"
g commit -q -m carry
python3 "$PIN_CHECK" --repo-root "$repo" >/dev/null 2>&1
check "the carried tree is at its pin" 0 $?

# 4. dep/lib back into [not-carried]: the gitlink is dropped again.
divergences src/b.c dep/lib >"$repo/$DIVERGENCES"
python3 "$IMPORT" "$pin" --repo-root "$repo" >/dev/null 2>&1
check "dropping a path at the pin exits 0" 0 $?
check "the gitlink is dropped" "" "$(g ls-files -s upstream/dep/lib)"
g commit -q -m drop
python3 "$PIN_CHECK" --repo-root "$repo" >/dev/null 2>&1
check "the reduced tree is at its pin" 0 $?

if [ "$failures" -ne 0 ]; then
    echo "test-import-upstream-pin: $failures FAILED"
    exit 1
fi
echo "test-import-upstream-pin: all cases passed"
