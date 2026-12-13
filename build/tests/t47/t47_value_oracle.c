// SPDX-License-Identifier: GPL-3.0-only
//
// The parity reference for the t47_value_parity lane: upstream's own
// src/t47/value.c, compiled into the full-core harness a second time under
// `oracle_` names, so it links beside the Zig owner that ports it
// (build/host/t47_value.zig).
//
// Every symbol value.c gives external linkage. Derived mechanically:
//   nm -g --defined-only <value.o> | awk '{print $3}'
// Re-derive it that way after a resync.
//
// Nothing here may be edited to make the lane pass.

#define dslNum oracle_dslNum
#define convertRegisterToString oracle_convertRegisterToString
#define dslParseParam oracle_dslParseParam
#define dslParseFlagArg oracle_dslParseFlagArg
#define dslParseRegisterArg oracle_dslParseRegisterArg
#define parseValueToTempRegister oracle_parseValueToTempRegister

#include "../../../upstream/src/t47/value.c"
