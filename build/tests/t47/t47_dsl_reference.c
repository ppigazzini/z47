// SPDX-License-Identifier: GPL-3.0-only
//
// Upstream's T47 DSL, compiled as C into a simulator whose host layer is z47's.
// No Zig owner of the DSL joins that simulator, so it is included unrenamed. It
// presses keys through z47's script hooks and calls the calculator through the
// C-ABI exports of z47's owners.

#include "../../../upstream/src/t47/dsl.c"
