// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const solve_build_options = @import("solve_build_options");
const abi = @import("abi");

// Heavy/cold solver owners (tvm, sumprod) run from executable QSPI (XIP) on the
// flash-limited DM42 old_hw firmware to keep main FLASH free; host/dmcp5/macOS
// keep the normal section (no-op there). Same mechanism as the math owners.
const dm42_pkg_xip: bool = solve_build_options.dm42_pkg_xip;

/// defines.h's OPTION_INFSUMS: the infinity sum and the early stop it carries. The
/// plain programmable sum and product are outside it. Every consumer of this
/// module gets the option from the one build-options producer, so it is read
/// straight rather than defaulted.
pub const option_infsums: bool = solve_build_options.option_infsums;

/// defines.h's OPTION_TVM_FORMULAS: tvm.c's analytical closed forms and the
/// fnTvmVar arm that tries them before the iterative solver. Without it the FIN
/// application is solver-only.
pub const option_tvm_formulas = solve_build_options.option_tvm_formulas;

/// defines.h's OPTION_TVM_NEWTON: the Newton-Raphson method inside solve.c's
/// solver() and the derivatives tvmEquation supplies it with. Without it the FIN
/// solver is brent-only.
pub const option_tvm_newton = solve_build_options.option_tvm_newton;

/// defines.h's OPTION_TVM_AMORT: the AMORT half of tvm.c. Without it the five
/// AMORT commands are empty.
pub const option_tvm_amort = solve_build_options.option_tvm_amort;
/// defines.h's OPTION_CSOLVE: CSOLVE, a complex root of a program.
pub const option_csolve = solve_build_options.option_csolve;

/// defines.h's MAX_ENGINE_NESTING_DEPTH: the PLOT, INT and SOLVE engines that may
/// run at once, in any combination, counted by engineNestingDepth. 1 on OLD_HW
/// (DM42), whose measured stack use leaves it the least room, 3 on NEW_HW and 4 on
/// the host. At 1 no engine runs inside another one.
pub const MAX_ENGINE_NESTING_DEPTH: u16 = if (!solve_build_options.is_dmcp_build) 4 else if (solve_build_options.is_old_hw) 1 else 3;

pub const code_section = abi.codeSection(dm42_pkg_xip);
pub const code_data_section = abi.codeDataSection(dm42_pkg_xip);

pub const bool_t = bool;
pub const calcRegister_t = i16;
// decimal128 register value. The shared abi spelling, not a private 16-byte
// struct, so the progress panel can hand the register values it reads straight
// to the display entry points below.
pub const real34_t = abi.Real34;
/// The display's opaque font handle (fonts.h): owners only ever take its address.
pub const font_t = opaque {};
pub const FIRST_LABEL: u16 = 2200; // INVALID_VARIABLE=2199 precedes FIRST_LABEL; the //2044 C comment is stale
pub const LAST_LABEL: u16 = 6999;
pub const FIRST_UC_LOCAL_LABEL: u16 = 100; // A, the first upper-case local label
pub const LAST_LOCAL_LABEL: u16 = 123; // l, the last lower-case local label
pub const REGISTER_X: calcRegister_t = 100;
pub const REGISTER_Y: calcRegister_t = 101;
pub const REGISTER_Z: calcRegister_t = 102;
pub const REGISTER_T: calcRegister_t = 103;
pub const INVALID_VARIABLE: u16 = 2199;
pub const FIRST_NAMED_VARIABLE: u16 = 256;
pub const LAST_NAMED_VARIABLE: u16 = 1999;
pub const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;
pub const NIM_REGISTER_LINE: calcRegister_t = REGISTER_X;
pub const ERROR_NONE: u8 = 0;
pub const ERROR_LABEL_NOT_FOUND: u8 = 6;
pub const ERROR_OUT_OF_RANGE: u8 = 8;
pub const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;
pub const ERROR_NO_PROGRAM_SPECIFIED: u8 = 54;
pub const FLAG_ENDPMT: u32 = 0xc029;
pub const SOLVER_STATUS_USES_FORMULA: u16 = 0x0100;
pub const SOLVER_STATUS_INTERACTIVE: u16 = 0x0002;
pub const SOLVER_STATUS_EQUATION_GRAPHER: u16 = 0x2000;
pub const SOLVER_STATUS_RPN_GRAPHER: u16 = 0x4000;
pub const SOLVER_STATUS_COMPLEX: u16 = 0x8000; // the MVAR menu runs CSOLVE
pub const SCRUPD_MANUAL_MENU: u8 = 4;

pub extern var currentSolverProgram: u16;
pub extern var currentSolverStatus: u16;
pub extern var currentSolverVariable: u16;
pub extern var numberOfLabels: u16;
pub extern var screenUpdatingMode: u8;
pub extern var lastErrorCode: u8;

pub extern fn getRegisterDataType(reg: calcRegister_t) u32;
pub extern fn getRegisterAsReal34Quiet(reg: calcRegister_t, val: *real34_t) bool;
pub extern fn convertReal34ToReal34Register(real34: *const real34_t, dest: calcRegister_t) void;
pub extern fn convertReal34ToComplex34Register(real34: *const real34_t, imag34: *const real34_t, dest: calcRegister_t) void;
pub extern fn saveForUndo() void;
// stack.c's undo image of an engine one level out. The two functions exist only
// where engines can nest, and an engine that cannot be nested keeps nothing.
pub const undoImage_t = opaque {};
const nested_undo = struct {
    extern fn keepUndoImage() ?*undoImage_t;
    extern fn restoreUndoImage(image: ?*undoImage_t) void;
};
pub fn keepUndoImage() ?*undoImage_t {
    return if (MAX_ENGINE_NESTING_DEPTH > 1) nested_undo.keepUndoImage() else null;
}
pub fn restoreUndoImage(image: ?*undoImage_t) void {
    if (MAX_ENGINE_NESTING_DEPTH > 1) nested_undo.restoreUndoImage(image);
}
pub extern fn fnUndo(unused_but_mandatory_parameter: u16) void;
pub extern fn fnPlotf(unused_but_mandatory_parameter: u16) void;
pub const refreshScreen = abi.host.requestRefresh; // routed through the host-callback boundary
pub extern fn adjustResult(res: calcRegister_t, drop_y: bool, set_cpx_res: bool, error_reg: calcRegister_t, op1: calcRegister_t, op2: calcRegister_t) void;

pub fn isNamedVariable(v: u16) bool {
    return v >= FIRST_NAMED_VARIABLE and v <= LAST_NAMED_VARIABLE;
}
pub fn isLabelOrStackRegister(v: u16) bool {
    return (v >= FIRST_LABEL and v <= LAST_LABEL) or (v >= REGISTER_X and v <= REGISTER_T);
}
// The operand band the interactive arm of SOLVE, the integral, PLT f and the derivatives accept: a local label A to l as
// well as a global label or a lettered register. The local-label band starts at FIRST_UC_LOCAL_LABEL and already covers
// REGISTER_X..REGISTER_T, which findProgramLabel resolves as local labels first.
pub fn isLocalLabelOrLabelOrStackRegister(v: u16) bool {
    return (v >= FIRST_UC_LOCAL_LABEL and v <= LAST_LOCAL_LABEL) or isLabelOrStackRegister(v);
}

pub extern fn letteredRegisterName(regist: calcRegister_t) u8;
// namedLabels_t label-scope selector (typeDefinitions.h): GLOBAL_LABELS ==
// STRING_LABEL_VARIABLE (253), LOCAL_LABELS == LOCAL_LABEL_VARIABLE (249),
// ALL_LABELS == 0.
pub const GLOBAL_LABELS: u8 = 253;
pub extern fn findNamedLabel(label_name: [*:0]const u8, label_type: u8) calcRegister_t;
// manage.c findProgramLabel: resolves a local label, an already-resolved named label or a lettered register to a label
// list index, reporting the reason itself. INVALID_VARIABLE means "already reported".
pub extern fn findProgramLabel(label: u16, caller: [*:0]const u8) calcRegister_t;
pub extern fn clearSystemFlag(flag: u32) void;
pub extern fn setSystemFlag(flag: u32) void;
pub extern fn displayCalcErrorMessage(error_code: u8, register_line: calcRegister_t) void;
pub extern fn z47_solver_fnIntegrate(label_or_variable: u16) void;
pub extern fn z47_solver_fnIntegrateYX(label_or_variable: u16) void;
pub extern fn z47_solver_fnProgrammableSum(label: u16) void;
pub extern fn z47_solver_fnProgrammableProduct(label: u16) void;
pub extern fn z47_solver_fnProgrammableiSum(label: u16) void;
pub extern fn z47_solver_fnProgrammableiProduct(label: u16) void;

const label_range = @import("label_range.zig"); // std-only label/register band predicates
fn labelBands() label_range.Bands {
    return .{ .first_label = FIRST_LABEL, .last_label = LAST_LABEL, .reg_x = REGISTER_X, .reg_t = REGISTER_T, .invalid_variable = INVALID_VARIABLE };
}
pub fn isLabel(label: u16) bool {
    return label_range.isLabel(labelBands(), label);
}

pub fn isStackRegister(label: u16) bool {
    return label_range.isStackRegister(labelBands(), label);
}

pub fn isInvalidVariable(variable: u16) bool {
    return label_range.isInvalidVariable(labelBands(), variable);
}

pub fn labelToProgram(label: u16) u16 {
    return label_range.labelToProgram(labelBands(), label);
}

// Console diagnostics (EXTRA_INFO_ON_CALC_ERROR). The C sprintf()s each message
// into the shared errorMessage scratch and hands it to moreInfoOnError, which
// only prints it; the text is formatted into a caller-local buffer here so the
// scratch is left alone.
pub extern fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void;

// The display surface the solver, the integrator and the sum/product engines
// paint their live value panel with (progress_panel.zig). displayFormatDigits is
// saved and restored around each panel, so the panel's own 34-digit reading does
// not outlive it.
pub extern var displayFormat: u8;
pub extern var displayFormatDigits: u8;
pub extern var tmpString: [*c]u8;
pub extern const standardFont: font_t;
pub extern fn clearRegisterLine(regist: calcRegister_t, clear_top: bool, clear_bottom: bool) void;
pub extern fn showString(str: [*c]const u8, font: *const font_t, x: u32, y: u32, video_mode: c_int, show_leading_cols: bool, show_ending_cols: bool) u32;
pub extern fn real34ToDisplayString(real34: *const real34_t, tag: u32, display_string: [*c]u8, font: *const font_t, max_width: i16, display_has_n_digits: i16, limit_exponent: bool, front_space: bool, limit_irfrac: c_int) void;
pub extern fn longIntegerRegisterToDisplayString(regist: calcRegister_t, display_string: [*c]u8, str_lg: i32, max_width: i16, max_exp: i16, allow_large_li: bool) void;
pub extern fn convertLongIntegerToLongIntegerRegister(op: *const abi.Mpz, destination: calcRegister_t) void;
pub extern fn force_refresh(mode: u8) void;
pub extern fn getSystemFlag(sf: c_int) bool;
pub extern fn strcat(dest: [*c]u8, src: [*c]const u8) [*c]u8;
pub extern fn real34CompareGreaterThan(x: *const real34_t, y: *const real34_t) bool;
pub extern fn real34CompareGreaterEqual(x: *const real34_t, y: *const real34_t) bool;
// decQuad predicates return decNumber's 0/nonzero, not a bool.
pub extern fn decQuadIsNaN(v: *const real34_t) u32;
pub extern fn decQuadIsSignaling(v: *const real34_t) u32;
pub extern fn decQuadIsInfinite(v: *const real34_t) u32;
pub extern fn decQuadIsZero(v: *const real34_t) u32;

pub fn bufPrintZ(buffer: []u8, comptime format: []const u8, args: anytype) ![:0]u8 {
    return std.mem.printSentinel(buffer, format, args, 0);
}

pub fn infoNotANamedLabel(fnName: [*:0]const u8, buf: [*:0]const u8) void {
    var buffer: [80]u8 = undefined;
    const message = bufPrintZ(&buffer, "string '{s}' is not a named label", .{buf}) catch "string is not a named label";
    moreInfoOnError(fnName, message, null, null);
}

pub fn infoUnexpectedParameter(fnName: [*:0]const u8, label: u16) void {
    var buffer: [40]u8 = undefined;
    const message = bufPrintZ(&buffer, "unexpected parameter {d}", .{label}) catch "unexpected parameter";
    moreInfoOnError(fnName, message, null, null);
}

pub fn infoLabelNotFound(fnName: [*:0]const u8, labelOrVariable: u16) void {
    var buffer: [40]u8 = undefined;
    const message = bufPrintZ(&buffer, "label {d} not found", .{labelOrVariable}) catch "label not found";
    moreInfoOnError(fnName, message, null, null);
}

pub fn infoNoProgramForVariable(fnName: [*:0]const u8, variable: u16) void {
    var buffer: [40]u8 = undefined;
    const message = bufPrintZ(&buffer, "no program for variable {d}", .{variable}) catch "no program for the variable";
    moreInfoOnError(fnName, message, null, null);
}

pub fn infoVariableNotReadable(fnName: [*:0]const u8, name: [*:0]const u8, dataType: u32) void {
    var buffer: [80]u8 = undefined;
    const message = bufPrintZ(&buffer, "variable {s} contains DataType {d},", .{ name, dataType }) catch "a variable contains a type";
    moreInfoOnError(fnName, message, "which the equation evaluator does not take.", "");
}

/// The four-argument form: the trailing "" is an empty string, not NULL, so
/// moreInfoOnError takes its four-part branch.
pub fn infoNotARealNumber(fnName: [*:0]const u8, dataType: u32) void {
    var buffer: [40]u8 = undefined;
    const message = bufPrintZ(&buffer, "DataType {d}", .{dataType}) catch "DataType";
    moreInfoOnError(fnName, message, "is not a real number.", "");
}

pub fn reportLabelNotFound(buf: [*:0]const u8) void {
    displayCalcErrorMessage(ERROR_LABEL_NOT_FOUND, ERR_REGISTER_LINE);
    infoNotANamedLabel("In function fnPgmSlv:", buf);
}

pub fn reportOutOfRange(label: u16) void {
    displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    infoUnexpectedParameter("In function fnPgmSlv:", label);
}

pub fn reportLabelNotFoundPgmInt(buf: [*:0]const u8) void {
    displayCalcErrorMessage(ERROR_LABEL_NOT_FOUND, ERR_REGISTER_LINE);
    infoNotANamedLabel("In function fnPgmInt:", buf);
}

pub fn reportOutOfRangePgmInt(label: u16) void {
    displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    infoUnexpectedParameter("In function fnPgmInt:", label);
}

pub fn clearUsesFormulaStatus() void {
    currentSolverStatus &= ~SOLVER_STATUS_USES_FORMULA;
}

pub fn tvmBeginMode() void {
    clearSystemFlag(FLAG_ENDPMT);
}

pub fn tvmEndMode() void {
    setSystemFlag(FLAG_ENDPMT);
}

// comparisonReals.c's real_t orderings, declared once for the whole solver object.
// Five owners in it each carried their own copy of these two, which is five chances
// for the signatures to drift apart against one C definition.
pub extern fn realCompareLessThan(number1: *const abi.Real, number2: *const abi.Real) bool;
pub extern fn realCompareGreaterThan(number1: *const abi.Real, number2: *const abi.Real) bool;
// decNumber's int32 conversion, the body of realType.h's int32ToReal macro, declared
// once for the whole solver object.
pub extern fn decNumberFromInt32(res: *abi.Real, source: i32) *abi.Real;
