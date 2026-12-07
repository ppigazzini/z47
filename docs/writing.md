# Writing

This page owns the rules for everything z47 writes for a reader: the **doc
pages** under `docs/` and the root docs (`README.md`, `CONTRIBUTING.md`,
`AGENTS.md`), the **code comments** in z47's own sources, and the **commit
messages**. The rules that hold for all three come first, because all three
fail the same way; then what is specific to each, and which gates hold any of
it.

Read it before writing any of the three. `../AGENTS.md` carries the short form;
when the two disagree this page is right, and a change to a rule edits both in
one commit.

Last verified: 2026-12-07.

## The Rules

These hold for a page, a comment, and a commit body alike.

**State the contract first.** Open with the shortest accurate statement of what
the page, comment, or commit covers. "This page explains how `build.zig` routes
work into the host, firmware, distribution, generator, and verification
domains" is a contract. "This page was reorganized" is archaeology.

**Use authoritative mood.** Say what the repo does, requires, or guarantees, in
short declarative sentences. Narration of how it came to be belongs in a commit.

**Claim parity no wider than a lane proved it.** z47 claims function parity with
upstream, bounded by what the lanes reach. Say which lane proved what: the
testSuite, a named parity lane, the negative control. Never describe the port,
an owner, or a result as bit-for-bit, byte-exact, or equivalent: no lane in this
repository can establish that, and [the tests page](tests-and-verification.md)
says what each lane cannot see.

**Bind a fact to the command that prints it.** A pass count, a lane count, a
case total, a path count, a pin: each is wrong from the next commit that moves
it. Quote the command or the file that owns the value, not the value.
`zig build test` prints its own case total; `check-parity-lanes-gated.py` knows
how many lanes there are; `UPSTREAM_COMMIT` lives in
`../.github/project/upstream-pin.env`, and no page repeats it. Where a value is
deliberately pinned as a golden or a baseline, name the file that holds it and
the command that regenerates it.

**Verify a claim before repeating it.** Paths, targets, flags, step names, and
counts are checkable in seconds: `git ls-files` for a path, `zig build --help`
for a target, `grep -n` for a symbol, the gate's own banner for a step. A
remembered path, an earlier session's summary, or another page's sentence is a
claim to check, not a source. A plausible wrong one survives review.

**Name the owner and the invariant, not just the mechanism.** Say which file and
symbol owns the behavior and what must stay true about it. "The gate checks the
pin" is accurate and useless; what a reader needs is that
`check-imported-tree-pin.py` holds `upstream/` byte-identical to
`UPSTREAM_COMMIT`, so an edit under `upstream/` fails CI and destroys the
reference the harnesses compile against.

**A contract without a named verification surface is a wish.** Every documented
contract names the gate, lane, script, or test that holds it. Where nothing
holds it, say so.

**Separate upstream fact from z47 decision.** "Upstream's `.gitignore` ignores a
root `/build`" is checkable against the pinned tree. "z47 keeps its build logic
in `build/` and negates that rule below the imported block" is a z47 decision
someone must be able to revisit. Blur the two and a reader cannot tell which one
they are allowed to change. The
calculator's vocabulary is upstream's and z47's is this repository's;
[the glossary](glossary.md) keeps the two tiers apart.

**Describe a gap as a gap, never as a design.** A hole framed as a decision
stays open, because nobody fixes a design. Say what is missing, what it costs
today, and whether it is not yet built or ruled out, with the reason.

**Never rationalize a defect into a convention.** When a sentence starts to
explain why the odd thing is fine, check whether it is. A divergence from
upstream is a divergence, however correct the Zig looks; written down as
behavior, the mask becomes the spec.

**State the limit.** Anything that omits its own boundary invites over-trust.
`zig build sim` and `zig build test:unit` are not the gate; the gate reproduces
the Linux lanes only; a green lane with no mutant means the lane ran, not that
it can fail. Say what the thing does *not* cover.

**Be explicit about uncertainty.** If something was not built, run, or tested,
say so, and say which claims are measured, which are read from the source, and
which are inferred.

**No history outside the commit.** "Used to be", "was fixed in", "since the
oracle work began", and "no longer" (as a story rather than a rule) are out of
date the day after they are written and tell a reader nothing about the tree in
front of them. A page and a comment state what is true now; the before and after
belongs in the commit message.

**Never send a reader to a file they do not have.** `__DEV/` is ignored and
exists only on its author's machine, so a tracked page, comment, or commit never
names a file under it, and never cites a report, milestone, or review ID from
it. Write the fact the ID labels, not the label.

**One example beats three paragraphs**, and **pair every prohibition with an
alternative.** "Do not pin the case total" leaves a reader stuck; "do not pin
the case total -- `zig build test` prints it" does not.

**Cut anything that does not help implement or verify.** Length is not
thoroughness; it is where rot hides. Add no section that exists to look
complete: a summary of the section above it, a recap of what a gate prints, a
next-steps list nobody asked for.

## Doc Pages

[The docs index](README.md) is the home page, on GitHub and on the site alike.
Its "Read In Order" list goes by reading order, not importance, in the sections
the site's nav shows: the port and its Zig/C boundary, then the build, CI and
verification, maintenance, and the references. A page goes in the section a
reader looking for its subject opens, and moves between sections without a
rename, since the files sit flat in `docs/`.

**A page owns one subject and opens with its contract.** Prefer linking the page
that owns a topic to repeating its contract; a fact stated on two pages is a
fact that will disagree with itself.

**A page's file name is its subject, with no ordinal,** so a page added between
two others renames none. Prose names a page by its subject, "the CI page", or
links it. Renaming a page updates every inbound reference in the same commit:
`git grep -n <old-name>` over the tree outside `upstream/` finds them.

**A link says what the reader finds there.** Its text is the page's subject or
the heading its anchor names, "[the docs site flow](maintainer-workflow.md#docs-site-flow)",
never a page number.

**A page links a file outside `docs/` by its GitHub URL**
(`https://github.com/ppigazzini/z47/blob/main/<path>`, `tree/main/` for a
directory), or names its path in a code span. The site cannot follow a relative
link out of `docs/`, and `zensical build --strict` fails on the ones it reads
as pages.

**Each page carries a "Last verified" line**: the date its claims were last
checked against the tree, and the Zig version where the page depends on one.
Move it only after re-checking the page, never as part of an unrelated edit.

**A diagram is a `mermaid` block, never an image.** It is text the page carries,
which GitHub and the site draw alike and grep reads. Each node names a page, a
step, or a file the text beside it states.

**Anything a reader could get from a vendor manual belongs in
[the references page](official-references.md)** as a link.

Two repositories are in scope and they are not the same thing. Upstream C47 is
the product, hosted at `UPSTREAM_REPOSITORY_URL`, whose GitLab path keeps the
`c43` name; z47 is the port. Say which one a sentence is about.

Spelling is not held: the set mixes British and American forms, and no gate
reads either. Keep one page to one, and let a quotation keep its source's
spelling in a "quoted span" or a `code span`.

### Hot And Cold

Pages do not age alike, and treating them the same is why they rot. A page is
**hot** when what it describes moves with most changes, **warm** when it moves
seldom but a move makes the page wrong at once, and **cold** when it barely
moves. How often a page moved is the measure:
`git log --follow --since=<date> --format=%h -- docs/<page> | wc -l`.

**Change hot code, re-read its page in the same commit.** A doc is wrong from
the moment the change lands, and nobody knows which claim broke better than the
person who broke it.

| page | temperature, and what dates it |
| --- | --- |
| [Docs index](README.md) | cold -- a page added, removed, renamed, or retitled; `check-docs-site.py` holds it to `../mkdocs.yml` |
| [Project and upstream](project-and-upstream.md) | warm -- the ownership split and the retained C, which a resync can move |
| [Build and source layout](build-and-source-layout.md) | warm -- an entrypoint, a pin file, or an output path |
| [Zig build graph](zig-build-graph.md) | warm -- a public step, an option, or a build domain |
| [Host and generated surfaces](host-and-generated-surfaces.md) | warm -- a host dependency or a generated artifact |
| [Firmware and distribution](firmware-and-distribution.md) | warm -- a budget, a package variant, or a firmware target |
| [Zig/C boundaries and rewrite policy](zig-c-boundaries-and-rewrite-policy.md) | hot -- every seam, retained C surface, and rule for new code |
| [CI and release workflow](ci-and-release-workflow.md) | hot -- every workflow, job, trigger, runner image, and action pin |
| [Tests and verification](tests-and-verification.md) | hot -- every lane, gate step, and verification surface |
| [Debugging](debugging.md) | warm -- a detector, what it is blind to, or a false-pass hazard |
| [Maintainer workflow](maintainer-workflow.md) | cold, but its resync flow tracks the runbook |
| this page | cold for the rules; warm for [the gates](#the-gates), which track `../mkdocs.yml`, `../.github/workflows/pages.yml`, and `../.pre-commit-config.yaml` |
| [Official references](official-references.md) | warm -- pages outside this repository, which move with no commit here |
| [Glossary](glossary.md) | cold, but a renamed owner or gate dates its entry |

The pages that describe upstream behavior or the retained C track a tree z47
does not control: re-read them on a pin advance, not only on a local change.
Cold does not mean unowned. It means that when the page is wrong, it has
usually been wrong for a long time.

## Code Comments

The rules above hold for comments in z47's Zig, C harnesses, Python, and shell,
plus these. Comments are authoritative about the code they sit beside. The
imported tree under `upstream/` is upstream's, and z47 writes no comment there.

**Imperative mood for what code does, declarative for what must hold.** "Return
the owner of each changed C file", not "This function returns". An invariant is
stated as one.

**Write only the constraint the code cannot show.** Never restate the next line.
Zig's types already carry a slice's length and an error set; the comment carries
what they cannot.

**Name the invariant and what breaks without it.**

```sh
# --no-index is required: check-ignore hides tracked files by default, which would
# make this pass for exactly the roots it is meant to protect.
```

That survives a refactor. "Check the ignore rules" does not.

**Say why code is absent when the absence is deliberate.** A reader cannot see
a check that is not there, and the next one adds it back.

**Cite upstream by file and function.** "`store.c`'s `fnStoreConfig`" stays
true across a pin advance; a line number holds for the current pin only and goes
stale at the next advance with no gate noticing.

**A hot owner's comments mark where it departs from its C.** A hot owner stays a
1:1 transliteration of its upstream file, because a resync applies upstream's C
diff to it textually ([the boundaries page](zig-c-boundaries-and-rewrite-policy.md)
owns the rule). A comment says where the Zig departs from the C and why; a
departure with none reads as a transliteration error, and the next resync's diff
lands on it blind.

**No meta, no history, no report or milestone identifiers.** Where the code came
from and why the change is right are the commit message's job.

## Commit Messages

The commit is the durable record of *why*, and the only place history belongs.

- **One logical change per commit.** Conventional Commits subject,
  `type(scope): summary`, 72 characters or fewer, lower case after the colon,
  no full stop. `git log` carries the type and scope vocabulary in use; follow it
  rather than inventing a scope.
- **Body wrapped at 80**, carrying the evidence a fresh clone would otherwise
  lack: the commands that ran, what the gate reported, and what it exited with,
  not "should work".
- **Say what was not run**, and why: the deploy that only `main` reaches, the
  Windows lane only CI adjudicates.
- **A resync commit records what was deliberately not ported**, because that is
  the half a later reader cannot reconstruct from the diff, and what it found
  already wrong before the range.
- **A commit that moves a value a page states edits the page** in the same
  commit, or the page binds the value to a command instead.
- **Never add a `Co-Authored-By:`** for a tool or an assistant, or a
  generated-by trailer: a footer naming a non-author is a false claim about who
  wrote the change, and every blame view repeats it.
- **Commit locally and stop.** Pushing is the maintainer's call.

## The Gates

What holds any of this mechanically, and what does not:

- `uv run --only-group docs zensical build --strict` builds the pages as the
  site and fails a link or an anchor that leads nowhere and a page the nav
  leaves out. The `pages` workflow runs it on every push and pull request that
  touches the site's inputs.
- `../.github/project/check-docs-site.py` holds the nav and the `llms.txt`
  sections of `../mkdocs.yml` to the index's "Read In Order" list, section for
  section, page for page and description for description, and the root README
  to its links to the site and both llms files. The `pages` workflow and the
  local gate run it.
- `pre-commit` strips trailing whitespace and fixes final newlines in `docs/` and
  the other z47-owned paths `../.pre-commit-config.yaml` lists.

No gate reads what prose *claims*: a stale count, a wrong path in a code span,
history, a `__DEV/` reference, an inflated parity claim, a British or American
spelling, and a commit message's shape and evidence all pass every check here.
They are the reader's and the reviewer's job, which is why the rules above say
to bind a fact to its command rather than trust the next reader to re-check it.
