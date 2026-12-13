#!/usr/bin/env bash
#
# Builds upstream's t47 at the pinned commit the way upstream builds it: a fresh
# fetch of UPSTREAM_REPOSITORY_URL at UPSTREAM_COMMIT with its submodules, then
# upstream's own `make t47`, which sets up build.sim.t47 with meson, runs
# `ninja simr47` and copies r47 to t47. The result is <out-dir>/t47, the
# reference `zig build t47_product_parity -Dupstream-t47=<out-dir>/t47` reads.
#
# The imported tree under upstream/ is not built instead: it leaves out paths
# upstream's meson.build enters, meson's submodule update and version stamp would
# run against z47's checkout, and a reference built from z47's tree would share
# what the lane is there to measure.
#
# <out-dir>/commit records the commit the t47 there was built from. A run with
# the pin unchanged keeps it, so CI can cache <out-dir> by the pin.
#
# Usage:
#   bash .github/project/build-upstream-t47.sh <out-dir>
# Needs git, make, meson, ninja, a C compiler, python3, pkg-config, the
# development files of GTK 3, GMP and FreeType 2, xlsxio's xlsxio_xlsx2csv on
# PATH (upstream's font generator converts its sorting table with it), and
# network to fetch.
set -euo pipefail

out="${1:?usage: build-upstream-t47.sh <out-dir>}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
pin_file="$script_dir/upstream-pin.env"
# shellcheck disable=SC1090
. "$pin_file"

mkdir -p "$out"
out="$(cd -- "$out" && pwd)"
if [[ -x "$out/t47" && "$(cat "$out/commit" 2>/dev/null)" == "$UPSTREAM_COMMIT" ]]; then
    echo "build-upstream-t47: $out/t47 is upstream's t47 at $UPSTREAM_COMMIT"
    exit 0
fi

# Only what this script writes is removed: the checkout, the executable and the
# record, never <out-dir> itself.
rm -rf -- "$out/c43"
rm -f -- "$out/t47" "$out/commit"
git init -q "$out/c43"
git -C "$out/c43" fetch -q --no-tags --depth 1 "$UPSTREAM_REPOSITORY_URL" "$UPSTREAM_COMMIT" ||
    git -C "$out/c43" fetch -q --no-tags "$UPSTREAM_REPOSITORY_URL" "$UPSTREAM_BRANCH"
git -C "$out/c43" checkout -q "$UPSTREAM_COMMIT"
git -C "$out/c43" submodule update -q --init --recursive --depth 1

make -C "$out/c43" t47
cp "$out/c43/t47" "$out/t47"
echo "$UPSTREAM_COMMIT" >"$out/commit"
echo "build-upstream-t47: built $out/t47 from upstream at $UPSTREAM_COMMIT"
