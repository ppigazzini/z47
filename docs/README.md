# z47 Development Docs

This directory is the maintained z47 developer-doc surface for the checked-in
Zig-first port workspace.

These pages are code-facing maintainer docs, not end-user usage docs.

They are also a site, <https://ppigazzini.github.io/z47/>, with this index as its
home page, and `llms.txt` and `llms-full.txt` beside it for a language model:
a manifest of the pages in the sections and order below, and their whole text.
[The maintainer workflow page](maintainer-workflow.md#docs-site-flow) says how
the site is built and what holds it to this index.

Last verified: 2026-10-23, Zig `0.17.0` stable. The upstream pin is
`UPSTREAM_COMMIT` in `../.github/project/upstream-pin.env`, and no page repeats
its value. Each page carries its own "Last verified" date.

## Port Status In One Paragraph

The calculator core is fully ported to Zig. The product builds (the GTK host
simulator and the DMCP/DMCP5 firmware) compile no hand-written first-party
calculator C, only the C their generators emit. The upstream calculator C
(`upstream/src/`) is retained as the verification reference: the shared testSuite
and the per-owner parity lanes check the Zig against it, bounded by what those
lanes reach. `upstream/dep/` also supplies the retained third-party C;
[project-and-upstream.md](project-and-upstream.md) lists it with the rest
of the split and the command that counts it. Ongoing work is idiomatic-Zig
refinement and periodic upstream resync, not further core porting.

These pages document tracked, maintained repo surfaces only. They do not define
ignored local worktrees, ignored build outputs, or other ignored paths.

## Maintainer Doc Flow

```mermaid
flowchart TD
  subgraph S1 [The port]
    A[project and upstream]
    F[Zig and C boundaries]
  end
  subgraph S2 [Build]
    B[build and source layout]
    C[Zig build graph]
    D[host and generated surfaces]
    E[firmware and distribution]
  end
  subgraph S3 [CI and verification]
    G[CI and release workflow]
    H[tests and verification]
    H2[debugging]
  end
  subgraph S4 [Maintenance]
    I[maintainer workflow]
    W[writing]
  end
  subgraph S5 [Reference]
    J[official references]
    K[glossary]
  end

  A --> F
  F --> B
  B --> C
  B --> D
  C --> E
  D --> H
  E --> G
  F --> H
  G --> H
  H --> H2
  H2 --> I
  I --> W
  W --> J
  J --> K
```

## Read In Order

The sections are the site's nav sections, and the order within and across them
is the order to read in.

### The port

- [project-and-upstream.md](project-and-upstream.md): what z47 is, what the
  imported upstream C47 tree is, what the repo owns, and where the port boundary
  now sits (core fully in Zig; C retained for parity)
- [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md):
  the seam-and-core architecture, retained C surfaces, approved boundaries, the
  rules for adding a new Zig or C seam, and the pointer-cast rule and its two
  exceptions

### Build

- [build-and-source-layout.md](build-and-source-layout.md): canonical build
  entrypoints, ownership layout, checked-in pins, outputs, and local maintainer
  flow
- [zig-build-graph.md](zig-build-graph.md): how `build.zig` routes work into
  the host, firmware, distribution, generator, and verification domains
- [host-and-generated-surfaces.md](host-and-generated-surfaces.md): host
  simulator, generated artifacts, docs build, and retained host dependency
  contracts
- [firmware-and-distribution.md](firmware-and-distribution.md): DMCP and
  DMCP5 firmware targets, package variants, and host-package rules

### CI and verification

- [ci-and-release-workflow.md](ci-and-release-workflow.md): GitHub Actions
  lane split, governance guards, artifacts, and local reproduction map
- [tests-and-verification.md](tests-and-verification.md): the one-command
  local gate, focused rerun lanes, parity oracles, and generated-artifact checks
- [debugging.md](debugging.md): what each detector can and cannot see, the
  C-vs-Zig differential procedure, and the false-pass catalogue

### Maintenance

- [maintainer-workflow.md](maintainer-workflow.md): how to keep the doc set
  and root entrypoints aligned with the live repo, plus the upstream resync flow
- [writing.md](writing.md): the rules for the doc pages, the code comments,
  and the commit messages, which pages run hot, and which gates hold any of it

### Reference

- [official-references.md](official-references.md): canonical upstream, Zig,
  dependency, and workflow references, plus the companion upstream-behaviour doc
  set
- [glossary.md](glossary.md): the two tiers of vocabulary -- the
  calculator's terms, which upstream owns, and the terms this port invented

## By Task

- build break, missing target, wrong output path, or stale build note:
  [build-and-source-layout.md](build-and-source-layout.md) and
  [zig-build-graph.md](zig-build-graph.md)
- host simulator, generated-artifact, or docs-build change:
  [host-and-generated-surfaces.md](host-and-generated-surfaces.md) and
  [tests-and-verification.md](tests-and-verification.md)
- firmware, DMCP package, or distribution change:
  [firmware-and-distribution.md](firmware-and-distribution.md),
  [ci-and-release-workflow.md](ci-and-release-workflow.md), and
  [tests-and-verification.md](tests-and-verification.md)
- Zig/C boundary, `translate-c` root, direct `extern`, or generated-seam change:
  [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md)
  and [tests-and-verification.md](tests-and-verification.md)
- upstream resync (pin advance):
  [maintainer-workflow.md](maintainer-workflow.md) and the committed
  `.github/project/upstream-resync-runbook.md`
- CI lane, governance guard, package artifact, or release-proof change:
  [ci-and-release-workflow.md](ci-and-release-workflow.md) and
  [tests-and-verification.md](tests-and-verification.md)
- writing or reviewing a page, a code comment, or a commit message:
  [writing.md](writing.md)
- maintainer-doc update workflow or page-routing change:
  [maintainer-workflow.md](maintainer-workflow.md)
- a green lane and a wrong answer, or a divergence with no crash:
  [debugging.md](debugging.md)
- memory safety: what is defended, what proves it, and what is still open --
  the posture and rules in
  [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md),
  what each detector can and cannot see in
  [debugging.md](debugging.md), and the external basis in
  [official-references.md](official-references.md)
- one target red and every other target green, or a stray write on a lane you
  cannot run locally: [debugging.md](debugging.md)
- a term in any of these pages you do not recognise:
  [glossary.md](glossary.md)

## Build Entry Points

Maintainer entrypoints (see
[the build and source layout page](build-and-source-layout.md) and
[the Zig build graph](zig-build-graph.md) for the full graph):

- `zig build` or `zig build sim`: canonical host build entrypoint
- `zig build both`: build both host simulators (C47 and R47)
- `zig build test`: the shared upstream testSuite, run unmodified (it also
  refreshes `build/generated/testPgms.bin`, and the run prints the case total)
- `zig build test:unit`: native Zig unit tests with no C oracle
- `zig build generated`: regenerate the host generator outputs (gitignored, under
  `upstream/src/generated/`) and the tracked `build/generated/testPgms.bin`
- `zig build constants`, `zig build catalogs`, `zig build fonts`,
  `zig build testPgms`: individual generator lanes
- `zig build docs`: canonical docs build for the imported `upstream/docs/code`
- `zig build dmcp` or `zig build dmcp5`: canonical firmware entrypoints
- `zig build dist_linux`, `zig build dist_macos`, or `zig build dist_windows`:
  host-package entrypoints on the matching host OS

Verification entrypoints:

- `PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh`: the local
  gate, run before pushing; [tests-and-verification.md](tests-and-verification.md)
  lists what it runs, and its closing banner lists what only CI runs.
- the parity lanes (`zig build <lane>`: the steps `check-parity-lanes-gated.py`
  matches by their `_parity`, `_oracle`, `_diff`, `_suite`, `_test`, `-parity`
  or `-test` suffix, plus `saveload_roundtrip`) check owners against their
  retained upstream C or, for a few, against golden values; see
  [tests-and-verification.md](tests-and-verification.md)

## Repo-Owned Automation Layout

- `build.zig` is the small repo-root router for options and top-level steps.
- `build/` owns the host, firmware, distribution, generator, and test-domain
  build registration plus the Zig host and firmware HAL replacements.
- `src/` owns the ported calculator core (the Zig owners).
- `.github/` owns CI workflows, pins, governance guards, and packaging helpers.
- `docs/` owns the maintained developer-doc set for the live repo, and
  `mkdocs.yml` the site built from it.

If a change affects both the maintained doc set and one of the tracked build or
workflow contracts, update the affected docs and tracked source files in one
pass.
