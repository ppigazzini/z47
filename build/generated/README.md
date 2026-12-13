# z47-owned generated-artefact baselines

`testPgms.bin` here is **z47's own regeneration baseline**, not a build input.

`zig build testpgms` regenerates it from the item table through z47's port of
upstream's `generateTestPgms`, and CI's "Compare tracked generated artifacts" step
`git diff --exit-code`s it. That makes it a self-regression check on the ported
generator: it fires when z47's generator output changes, whatever the cause.

It is NOT a parity claim, and it deliberately lives outside `upstream/`. It used to
be written into `upstream/res/testPgms/testPgms.bin`, which meant a z47 build product
sat inside the vendored tree and the imported tree could never match its pin.

z47's generator and upstream's agree: where upstream's committed
`res/testPgms/testPgms.bin` has differed from this baseline, upstream's copy lagged
its own generator, and its next regeneration matched z47's output. Whether the two
agree at the current pin is what
`cmp build/generated/testPgms.bin upstream/res/testPgms/testPgms.bin` prints.

What actually runs and ships is upstream's copy: the host package stages it from the
imported tree, and the simulator and testSuite open `res/testPgms/testPgms.bin`
relative to the imported root.
