// SPDX-License-Identifier: GPL-3.0-only
//
// translate-c root for Jim Tcl's public API, the interpreter upstream's T47 DSL
// is written against. jim.h's layout depends on the configuration (jim_wide
// follows HAVE_LONG_LONG from jim-config.h, and Jim_Interp holds an unsigned
// long, 32 bits on Windows), so the binding takes it from the header compiled
// with the same include directories as the library, never from a copy.
#include "jim.h"
