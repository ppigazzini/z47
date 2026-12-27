// SPDX-License-Identifier: GPL-3.0-only
const consts = abi.constants;
//
// Zig owner for src/c47/solver/graph.c: the function-plot engine and the
// complex solver. graph_eqn walks the x-range with adaptive step size
// (high-res tracking, jump-back fine stepping, discontinuity / vertical
// asymptote detection) and accumulates points in the DrwMX matrix;
// complexSolver is the modified-3-point-secant complex root finder behind
// cpxSlv; fnEqSolvGraph dispatches Draw / realSlv / cpxSlv from the equation
// app. Every non-static C symbol keeps its real name: drawMxN, fnClDrawMx, the
// asymptote/high-res helpers, check_osc, graph_stat, fnComplexSolver,
// fnEqSolvGraph, plus the osc/DXR/DYR/DXI/DYI globals and the three
// TO_QSPI asymptote offset tables.
//
// Faithful, line-by-line port of the C. graph_eqn, complexSolver,
// fnComplexSolver, fnPlot and the body of fnEqSolvGraph sit
// inside graph.c's own OPTION_GRAPHICS blocks. That option is defined by default
// and re-defined for DMCP packages 1-4; its only #undef is in the
// !TWO_FILE_PGM && !NEW_HW block, which no target z47 builds reaches. So
// everything here is ported unconditionally. The PC_BUILD-active console
// output (the missing-variable notices, the kick/revert notices,
// printSolverResult) is reproduced under !is_dmcp_build, since those blocks
// are compiled into the current host builds. VERBOSE_SOLVER_ITERDATA is NOT: it is commented out and undef'd at
// the source, so its two per-iteration lines print nowhere upstream. The
// ENABLE_COMPLEXSOLVER_FILE_OUTPUT blocks are compile-time dead (== 0).
// Cold code (user-invoked plots) but kept in main .text (43+ KB flash free);
// tag with linksection(runtime.code_section) only if a package overflows.

const runtime = @import("solve_runtime.zig");
const solve_build_options = @import("solve_build_options");
const is_dmcp_build: bool = solve_build_options.is_dmcp_build;

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const abi = @import("abi"); // shared ABI bindings
const equation = @import("equation.zig");
const solve_owned = @import("solve_owned.zig");
const sumprod = @import("sumprod.zig");
const real_t = abi.Real;
const real34_t = abi.Real34;
const realContext_t = abi.RealContext;
const calcRegister_t = i16;
const matrixHeader_t = abi.MatrixHeader;
const real34Matrix_t = abi.Real34Matrix;
const font_t = opaque {};

const cplx_t = abi.Complex;

// PLOT_DIGITS is the storage size of the graph's real_t buffers; it has to
// exceed GRAPH_WORKING_DIGITS so every result fits. REAL_MAX_DIGITS rounds 16 up
// to 21 digits, which decNumber holds in 24 bytes where a full real_t takes 60,
// and that difference is what keeps graph_eqn's frame and its heap block inside
// a 6 kB DM42 program stack.
const PLOT_DIGITS = 16;
const PLOT_REAL_MAX_DIGITS = ((PLOT_DIGITS + 2) / 6) * 6 + 3;
// decNumberUnit is a u16 and DECDPUN is 3, as realType.h's REAL_SIZE_IN_BYTES.
const PLOT_REAL_SIZE_IN_BYTES = 10 + @sizeOf(u16) * (PLOT_REAL_MAX_DIGITS / 3);

/// REAL_T_PTR(name, PLOT_DIGITS): the storage is the short array, and every user
/// reads it through the real_t pointer r() returns. That pointer is a cast,
/// because a union with a real_t member, which is how a larger REAL_T_PTR is
/// stored, is as large as a real_t and would undo the saving above. Nothing
/// writes more digits than ctxtGraphsLocal's, which is what keeps every access
/// inside the array.
const PlotReal = extern struct {
    data: [PLOT_REAL_SIZE_IN_BYTES / 4]u32,

    fn r(self: *PlotReal) *real_t {
        return @ptrCast(self);
    }
};

const PlotPoint = extern struct {
    x: PlotReal, // x-coordinate
    y: PlotReal, // y-coordinate
    grad: PlotReal, // gradient at the point
    stored: bool,
};

const AsymptoteInfo = extern struct {
    x: PlotReal, // x-coordinate of asymptote
    gapWidth: PlotReal, // width of the discontinuity gap
    maxHeight: PlotReal, // standard maximum height for rendering
    hasPositive: bool, // approaches +infinity
    hasNegative: bool, // approaches -infinity
};

// Direction selectors only, no math content here. Stay as small ints.
const PointOffset = extern struct {
    dx: i8, // -1, 0 or +1
    dy: i8, // -1, 0 or +1
};

comptime {
    if (@sizeOf(real_t) != 60) @compileError("real_t must be 60 bytes");
}

// ---------------------------------------------------------------------------
// Constants (verified against defines.h / items.h / graph.h / screen.h)
// ---------------------------------------------------------------------------
const NUMBERITERATIONS: c_int = 9999;

const SS1: f64 = 1.8; // grad2/grad2 threshold for 50% dx
const SS2: f64 = 2.4; // grad2/grad2 threshold for jumping back
const FINE: c_int = 9; // number of steps to jump
const JMP: f64 = 0.8; // Jump back
const dJMP: f64 = 0.2; // Fine movement in p.u. ddx
const STEP_OFFSET: f64 = 0.99999; // Stay off exact integers
const MIN_IMPROVEMENT_RATIO: f64 = 1.25; // Minimum improvement needed to justify high-res
const HIGH_RES_SAMPLE_COUNT: c_int = 3; // Number of high-res points to evaluate
const REVERT_THRESHOLD: f64 = 0.8; // When to revert to previous dx

// Working precision for all graph-walk math. 14 digits instead of 39 is a real
// speedup and pixels only need ~5. graph_eqn seeds ctxtGraphsLocal from
// ctxtReal39 at entry, then narrows it to GRAPH_WORKING_DIGITS; every real_t
// operation in graph_eqn and its helpers uses ctxtGraphs (= &ctxtGraphsLocal).
const GRAPH_WORKING_DIGITS: i32 = 14;
var ctxtGraphsLocal: realContext_t = undefined;
const ctxtGraphs = &ctxtGraphsLocal;

const MAX_ASYMPTOTES = 10;
const ASYMPTOTE_HEIGHT_RATIO: f64 = 0.8; // 80% of y-axis range
const MIN_GAP_WIDTH_RATIO: f64 = 0.001; // Minimum gap width as ratio of x-range

const REGISTER_X: calcRegister_t = 100;
const REGISTER_Y: calcRegister_t = 101;
const REGISTER_Z: calcRegister_t = 102;
const REGISTER_T: calcRegister_t = 103;
const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;
const NIM_REGISTER_LINE: calcRegister_t = REGISTER_X;
const TEMP_REGISTER_1: calcRegister_t = 135;
const INVALID_VARIABLE: calcRegister_t = 2199;
const FIRST_NAMED_VARIABLE: calcRegister_t = 256;
const LAST_NAMED_VARIABLE: calcRegister_t = 1999;
const LAST_LABEL: i32 = 6999;
const RESERVED_VARIABLE_UX: calcRegister_t = 2041;
const RESERVED_VARIABLE_LX: calcRegister_t = 2042;
const RESERVED_VARIABLE_UEST: calcRegister_t = 2044;
const RESERVED_VARIABLE_LEST: calcRegister_t = 2045;

const ERROR_NONE: u8 = 0;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_NO_ROOT_FOUND: u8 = 20;
const ERROR_RAM_FULL: u8 = 11;
const ERROR_NO_SUMMATION_DATA: u8 = 28;
const ERROR_NOT_ENOUGH_MEMORY_FOR_NEW_MATRIX: u8 = 39;

const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const amNone: c_int = 5;
const amNoneU: u32 = 5;

const CM_NORMAL: u8 = 0;
const formulaHeader_t = abi.FormulaHeader;
const C47_NULL: u16 = 65535;
const ERROR_NO_EQUATION_DEFINED: u8 = 65;
const CM_PLOT_STAT: u8 = 8;
const CM_GRAPH: u8 = 15;
const CM_NO_UNDO: u8 = 16;

const PGM_STOPPED: u8 = 0;
const PGM_RUNNING: u8 = 1;
const PGM_PAUSED: u8 = 3;

const SCRUPD_AUTO: u8 = 0x00;
const SCRUPD_SKIP_STATUSBAR_ONE_TIME: u8 = 0x10;

const TI_SOLVER_FAILED: u8 = 52;
const TI_SOLVER_VARIABLE_RESULT: u8 = 110;

const PLOT_NOTHING: u16 = 5;
const NOPARAM: u16 = 9876;

const SCREEN_WIDTH_GRAPH: f64 = 400; // SCREEN_WIDTH

const FLAG_CPXPLOT: c_int = 0x804B;
const FLAG_GRFRHS: c_int = 0x8076;
const FLAG_IMPLOT: c_int = 0x8012;
const REAL34_SIZE_IN_BLOCKS: u16 = 4;
const PGM_WAITING: u8 = 2;
const FLAG_CPXRES: c_uint = 0x8004;
const FLAG_FRACT: c_int = 0x8007;
const FLAG_FRACT_U: c_uint = 0x8007;
const FLAG_ASLIFT: c_uint = 0xc023;
const FLAG_PBOX: c_int = 0x804E;
const FLAG_PCROS: c_int = 0x804F;
const FLAG_PPLUS: c_int = 0x8050;
const FLAG_PLINE: c_int = 0x8051;
const FLAG_PLINE_U: c_uint = 0x8051;

const ITM_RAD: i16 = 1557;
const ITM_STO: i16 = 44;

const SOLVER_STATUS_READY_TO_EXECUTE: u16 = 0x0001;
const SOLVER_STATUS_RPN_GRAPHER: u16 = 0x4000;
const SOLVER_STATUS_USES_FORMULA: u16 = 0x0100;
const ERROR_SOLVER_ABORT: u8 = 60;
const ERROR_SYNTAX_ERROR_IN_EQUATION: u8 = 45;
const ERROR_NESTING_TOO_DEEP: u8 = 66;
const SOLVER_RESULT_NORMAL: f64 = 0;
const SOLVER_RESULT_OTHER_FAILURE: f64 = 5;
const SOLVER_RESULT_CONJUGATES: f64 = 200;

const COMPLEX_SOLVER: u8 = 103; // status-message code passed to errorMessageOf

const EQUATION_PARSER_MVAR: u16 = 0;
const EQUATION_PARSER_XEQ: u16 = 1;
const AIM_BUFFER_LENGTH: usize = 1024;

const EQ_CPXSOLVE: u16 = 0;
const EQ_CPXSOLVE_LU: u16 = 1;
const EQ_REALSOLVE: u16 = 2;
const EQ_REALSOLVE_LU: u16 = 3;
const EQ_PLOT: u16 = 4;
const EQ_PLOT_LU: u16 = 5;

const noInitDrwMx: u16 = 0;
const initDrwMx: u16 = 1;

// registerValueConversions.h: `3.402823466e+38f`. The f suffix rounds to a
// float first, so the sentinel is FLT_MAX, not the double nearest the decimal.
const DOUBLE_NOT_INIT: f64 = @as(f32, 3.402823466e+38); // maximum float value

const SIGMA_NONE: i8 = 0;

// screen.h
const timed: u8 = 0;
const force: u8 = 1;
const halfSec_clearZ: bool = true;
const halfSec_clearT: bool = true;
const halfSec_disp: bool = true;
const vmNormal: c_int = 0;

// decNumber bits.
const DECINF: u8 = 0x40;
const DECNAN: u8 = 0x20;
const DECSNAN: u8 = 0x10;

// ---------------------------------------------------------------------------
// Constant blob (offsets from the generated constantPointers.h)
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Exported globals (non-static in the C)
// ---------------------------------------------------------------------------
pub export var osc: i16 = 0;
pub export var DXR: u8 = 0;
pub export var DYR: u8 = 0;
pub export var DXI: u8 = 0;
pub export var DYI: u8 = 0;

// Three possible templates for asymptotes (TO_QSPI tables in the C).
pub export const asymptote_offsets_both linksection(runtime.code_data_section) = [3]PointOffset{
    .{ .dx = -1, .dy = -1 }, // (x - offset, -height)
    .{ .dx = -1, .dy = 1 }, // (x - offset, +height)
    .{ .dx = 1, .dy = 1 }, // (x + offset, +height)
};
pub export const asymptote_offsets_positive linksection(runtime.code_data_section) = [3]PointOffset{
    .{ .dx = -1, .dy = 0 }, // (x - offset, 0)
    .{ .dx = -1, .dy = 1 }, // (x - offset, +height)
    .{ .dx = 1, .dy = 1 }, // (x + offset, +height)
};
pub export const asymptote_offsets_negative linksection(runtime.code_data_section) = [3]PointOffset{
    .{ .dx = -1, .dy = 0 }, // (x - offset, 0)
    .{ .dx = -1, .dy = -1 }, // (x - offset, -height)
    .{ .dx = 1, .dy = -1 }, // (x + offset, -height)
};

// Static globals.
var cpxSlvBestX: cplx_t = undefined;
var cpxSlvBestMagnitudeY: real_t = undefined;
var cpxSlvUserRoundingMode: u8 = 0; // RM while the complex solver runs at RM_ENGINE

// ---------------------------------------------------------------------------
// External globals
// ---------------------------------------------------------------------------
extern var lastErrorCode: u8;
extern var roundingMode: u8;
extern var temporaryInformation: u8;
extern var calcMode: u8;
extern var programRunStop: u8;
extern var engineNestingDepth: u16;
extern var plotEngineActive: u16;
extern var thereIsSomethingToUndo: bool;
extern var currentAngularMode: u32;
extern var screenUpdatingMode: u8;
extern var currentKeyCode: u8;
extern var significantDigits: u8;
extern var hourGlassIconEnabled: bool;
extern var reDraw: bool;
extern var solverEstimatesUsed: bool;
extern var lastPlotMode: u16;
extern var currentSolverVariable: u16;
extern var currentSolverStatus: u16;
extern var currentFormula: u16;
extern var numberOfFormulae: u16;
extern var allFormulae: [*c]formulaHeader_t;
extern var graphVariabl1: calcRegister_t;
extern var regStatsXY: calcRegister_t;
extern var plotStatMx: [8]u8;
extern var plotXYroute: bool;
extern var PLOT_ZOOM: i8;
extern var x_min: *real_t;
extern var x_max: *real_t;
extern var y_min: *real_t;
extern var y_max: *real_t;
extern var SAVED_SIGMA_lastAddRem: i8;
extern var tmpString: [*c]align(4) u8;
extern var aimBuffer: [*c]u8;
extern var ctxtReal34: realContext_t;
extern var ctxtReal39: realContext_t;
extern var ctxtReal51: realContext_t;
extern var ctxtReal75: realContext_t;
extern const standardFont: font_t;
// Upstream keeps errorMessages[][] in a static pool reached via this accessor
// (error.c), with no array symbol. errorMessageOf(code) -> message pointer.
extern fn errorMessageOf(errorCode: u8) [*c]const u8;

// ---------------------------------------------------------------------------
// Function externs (resolve at the final link; plotstat.c is still C)
// ---------------------------------------------------------------------------
extern fn fnStore(r: u16) void;
extern fn reallyRunFunction(func: i16, param: u16) void;
extern fn setRoundingMode(RM: u16) void;

// The mode an iterative engine runs its function at; the engine's result is stored once by RM.
const RM_ENGINE: u8 = 0; // RM_HALF_EVEN
extern fn fnFillStack(unusedButMandatoryParameter: u16) void;
extern fn fnRCL(inp: i16) void;
extern fn adjustResult(res: calcRegister_t, dropY: bool, setCpxRes: bool, errorReg: calcRegister_t, op1: calcRegister_t, op2: calcRegister_t) void;
extern fn findNamedVariable(variableName: [*c]const u8) calcRegister_t;
extern fn findOrAllocateNamedVariable(variableName: [*c]const u8) calcRegister_t;
extern var allNamedVariables: ?[*]abi.NamedVariableHeader; // named-variable header table (length-prefixed names)
extern var numberOfNamedVariables: u16;
extern fn getNthString(ptr: [*c]u8, n: i16) [*c]u8;
extern fn fnDeleteVariable(regist: u16) void;
extern fn isStatsMatrix(rows: *u16, mx: [*c]const u8) bool;
extern fn isStatsMatrixN(rows: *u16, regStats: calcRegister_t) bool;
extern fn linkToRealMatrixRegister(regist: calcRegister_t, linkedMatrix: *real34Matrix_t) void;
extern fn allocateNamedMatrix(name: [*c]const u8, rows: u16, cols: u16) calcRegister_t;
extern fn appendRowAtMatrixRegister(regist: calcRegister_t) bool;
extern fn realMatrixInit(matrix: *real34Matrix_t, rows: u16, cols: u16) bool;
extern fn displayCalcErrorMessage(error_code: u8, err_message_line: calcRegister_t) void;
extern fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void;
extern fn printf(fmt: [*:0]const u8, ...) c_int;
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn saveForUndo() void;
extern fn fnUndo(unusedButMandatoryParameter: u16) void;
extern fn fillStackWithReal0() void;
extern fn fnClearStack(unusedButMandatoryParameter: u16) void;
extern fn liftStack() void;
extern fn getSystemFlag(sf: c_int) bool;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
extern fn runFunction(func: i16) void;
extern fn fnSetSignificantDigits(S: u16) void;
extern fn fnPline(unusedButMandatoryParameter: u16) void;
extern fn fnPlotSQ(unusedButMandatoryParameter: u16) void;
extern fn statMxN() i32;
extern fn fnImaginaryPart(unusedButMandatoryParameter: u16) void;
extern fn fnRealPart(unusedButMandatoryParameter: u16) void;
extern fn copySourceRegisterToDestRegister(rSource: calcRegister_t, rDest: calcRegister_t) void;
extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) *align(4) anyopaque;
extern fn getRegisterAsReal(reg: calcRegister_t, val: *real_t) bool;
extern fn getRegisterAsComplex(reg: calcRegister_t, z: *cplx_t) bool;
extern fn convertDoubleToReal34Register(x: f64, destination: calcRegister_t) void;
extern fn convertDoubleToReal34RegisterPush(x: f64, destination: calcRegister_t) void;
extern fn convertDoubleToReal(x: f64, destination: *real_t, ctxt: *realContext_t) void;
extern fn convertRegisterToDouble(regist: calcRegister_t) f64;
extern fn convertRealToResultRegister(x: *const real_t, dest: calcRegister_t, angle: c_int) void;
extern fn convertComplexToResultRegister(z: *const cplx_t, dest: calcRegister_t) void;
extern fn complexMagnitude(a: *const cplx_t, c: *real_t, realContext: *realContext_t) void;
extern fn divComplexComplex(numer: *const cplx_t, denom: *const cplx_t, quotient: *cplx_t, realContext: *realContext_t) void;
extern fn mulComplexComplex(factor1: *const cplx_t, factor2: *const cplx_t, product: *cplx_t, realContext: *realContext_t) void;
extern fn addComplex(a: *const cplx_t, b: *const cplx_t, res: *cplx_t, realContext: *realContext_t) void;
extern fn subComplex(a: *const cplx_t, b: *const cplx_t, res: *cplx_t, realContext: *realContext_t) void;
extern fn realSetZero(r: *real_t) void;
extern fn realSetOne(r: *real_t) void;
extern fn realCompareEqual(a: *const real_t, b: *const real_t) bool;
extern fn realCompareLessEqual(a: *const real_t, b: *const real_t) bool;
extern fn realCompareAbsLessThan(a: *const real_t, b: *const real_t) bool;
extern fn showHideHourGlass() void;
const refreshScreen = abi.host.requestRefresh; // routed through the host-callback boundary
extern fn realSetNaN(value: *real_t) void;
extern fn refreshStatusBar() void;
extern fn clearScreenOld(clearStatusBar: bool, clearRegisterLines: bool, clearSoftkeys: bool) void;
extern fn showString(str: [*c]const u8, font: *const font_t, x: u32, y: u32, video_mode: c_int, show_leading_cols: bool, show_ending_cols: bool) u32;
extern fn printStatus(row: u8, line1: [*c]const u8, forced: u8) void;
const checkHalfSec = abi.host.checkHalfSec; // routed through the host-callback boundary
const progressHalfSecUpdate_Integer = abi.host.progressHalfSecUpdate_Integer; // routed through the host-callback boundary
// exitKeyWaiting now routes through the host-callback boundary (abi.host),
// severing the direct engine->shell link; it reports "no abort" when headless.
const exitKeyWaiting = abi.host.exitKeyWaiting;

// decNumber / decQuad externs behind the real* / real34* macros.
extern fn decNumberCopy(r: *real_t, src: *const real_t) *real_t;
extern fn decNumberAdd(r: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberMultiply(r: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberFromString(r: *real_t, s: [*c]const u8, ctx: *realContext_t) *real_t;
extern fn decNumberToString(r: *const real_t, s: [*c]u8) [*c]u8;
extern fn decimal128ToNumber(src: *const real34_t, dst: *real_t) *real_t;
extern fn decimal128FromNumber(dst: *real34_t, src: *const real_t, ctx: *realContext_t) *real34_t;
extern fn decQuadIsInfinite(v: *const real34_t) u32;
extern fn decQuadIsNaN(v: *const real34_t) u32;
extern fn decQuadIsZero(v: *const real34_t) u32;
extern fn decQuadToString(v: *const real34_t, s: [*c]u8) [*c]u8;
extern fn decQuadToInt32(v: *const real34_t, ctx: *realContext_t, round: c_int) i32;
extern fn realToFloat(vv: *const real_t, v: *f32) void;
extern fn realToDouble(vv: *const real_t, v: *f64) void;

// Additional decNumber primitives for the real_t graph walk.
extern fn decNumberSubtract(r: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberDivide(r: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberFMA(r: *real_t, f1: *const real_t, f2: *const real_t, term: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberPlus(r: *real_t, a: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberCopyAbs(r: *real_t, src: *const real_t) *real_t;
const decNumberFromInt32 = runtime.decNumberFromInt32;
extern fn decQuadZero(v: *real34_t) *real34_t;
extern fn realCompareGreaterEqual(a: *const real_t, b: *const real_t) bool;
extern fn getRegisterAsRealQuiet(reg: calcRegister_t, val: *real_t) bool;
extern fn fnSwapXY(unusedButMandatoryParameter: u16) void;

// graphAccActive: nested SOLVE reads this to pick the graph convergence
// tolerance; execute_rpn_function_graphAcc sets it around each sample eval.
extern var graphAccActive: bool;
// c47.c global: set for the sweep so parseEquation returns an equation's left
// hand side instead of evaluating both sides.
extern var eqnDrawLhsOnly: bool;
extern var eqnDrawRhsOnly: bool;

// lcd_refresh is a DMCP ROM function-table entry on the firmware and the HAL's
// function of the same name on the host.
const dm42_pkg_xip: bool = solve_build_options.dm42_pkg_xip;
const rom = @import("dmcp_rom");

// libm.
extern fn fabs(x: f64) f64;
extern fn fmax(x: f64, y: f64) f64;
extern fn fmin(x: f64, y: f64) f64;
extern fn atan2(y: f64, x: f64) f64;
extern fn sqrt(x: f64) f64;

// ---------------------------------------------------------------------------
// Inline wrappers (the C macros)
// ---------------------------------------------------------------------------
const ctxtSolver2 = &ctxtReal39;

const reg34 = abi.registerReal34;
const regImag34 = abi.registerImag34;
fn realCopy(src: *const real_t, dst: *real_t) void {
    _ = decNumberCopy(dst, src);
}
fn realAdd(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberAdd(res, a, b, ctx);
}
fn realMultiply(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberMultiply(res, a, b, ctx);
}
fn stringToReal(src: [*c]const u8, dst: *real_t, ctx: *realContext_t) void {
    _ = decNumberFromString(dst, src, ctx);
}
fn real34ToReal(src: *const real34_t, dst: *real_t) void {
    _ = decimal128ToNumber(src, dst);
}
fn realToReal34(src: *const real_t, dst: *real34_t) void {
    _ = decimal128FromNumber(dst, src, &ctxtReal34);
}
const real34IsSpecial = abi.real34IsSpecial;
fn real34IsInfinite(v: *const real34_t) bool {
    return decQuadIsInfinite(v) != 0;
}
fn real34IsNaN(v: *const real34_t) bool {
    return decQuadIsNaN(v) != 0;
}
fn real34IsZero(v: *const real34_t) bool {
    return decQuadIsZero(v) != 0;
}
fn real34IsNegative(v: *const real34_t) bool {
    return (v.bytes[15] & 0x80) == 0x80;
}
fn real34ToInt32(v: *const real34_t) i32 {
    return decQuadToInt32(v, &ctxtReal34, 5); // DEC_ROUND_DOWN
}
const realIsZero = abi.realIsZero;
fn realIsNaN(v: *const real_t) bool {
    return (v.bits & (DECNAN | DECSNAN)) != 0;
}
fn realIsInfinite(v: *const real_t) bool {
    return (v.bits & DECINF) != 0;
}
fn realGetSign(v: *const real_t) u8 {
    return v.bits & 0x80;
}
fn realGetExponent(v: *const real_t) i32 {
    return v.digits + v.exponent - 1;
}
fn realSubtract(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberSubtract(res, a, b, ctx);
}
fn realDivide(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberDivide(res, a, b, ctx);
}
fn realFMA(f1: *const real_t, f2: *const real_t, term: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberFMA(res, f1, f2, term, ctx);
}
fn realPlus(operand: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberPlus(res, operand, ctx);
}
fn realCopyAbs(source: *const real_t, destination: *real_t) void {
    _ = decNumberCopyAbs(destination, source);
}
fn realDivideBy2(operand: *real_t, ctx: *realContext_t) void {
    _ = decNumberMultiply(operand, operand, consts.const_1on2(), ctx);
}
fn int32ToReal(source: i32, destination: *real_t) void {
    _ = decNumberFromInt32(destination, source);
}
fn real34SetZero(destination: *real34_t) void {
    _ = decQuadZero(destination);
}
fn realIsSpecial(v: *const real_t) bool {
    return (v.bits & 0x70) != 0;
}
fn realIsNegative(v: *const real_t) bool {
    return (v.bits & 0x80) == 0x80;
}
fn realIsPositive(v: *const real_t) bool {
    return (v.bits & 0x80) == 0x00;
}
fn realToDoubleVal(r: *const real_t) f64 {
    var d: f64 = undefined;
    realToDouble(r, &d);
    return d;
}
// The C wraps realIs*/realChangeSign in noinline graphIs* shims to dodge a
// GCC bounds-check false positive on the small graph buffers; in Zig they are
// plain forwarders.
fn graphIsZero(x: *const real_t) bool {
    return realIsZero(x);
}
fn graphIsNegative(x: *const real_t) bool {
    return realIsNegative(x);
}
fn graphIsPositive(x: *const real_t) bool {
    return realIsPositive(x);
}
fn graphChangeSign(x: *real_t) void {
    x.bits ^= 0x80;
}
fn realChangeSign(v: *real_t) void {
    v.bits ^= 0x80;
}
// significantDigitsForEqnGraphs / significantDigitsForScreen (defines.h).
fn significantDigitsForEqnGraphs() i32 {
    return if (significantDigits == 0) 12 else significantDigits;
}
const significantDigitsForScreen: i32 = 3;

// ===========================================================================
// fnPlot (static)
// ===========================================================================
fn fnPlot(unusedButMandatoryParameter: u16) void {
    _ = unusedButMandatoryParameter;
    lastPlotMode = PLOT_NOTHING;
    _ = strcpy(&plotStatMx, "DrwMX");
    fnPlotSQ(0);
    //  C47 advanced plot ^^
}

// ===========================================================================
// execute_rpn_function (static)
// ===========================================================================
fn execute_rpn_function() void {
    if (graphVariabl1 <= 0 or @as(i32, graphVariabl1) > LAST_LABEL) {
        if (comptime !is_dmcp_build) {
            _ = printf("Error: No graph variable %u\n", @as(c_uint, @bitCast(@as(c_int, graphVariabl1))));
        }
        return;
    }

    const regStats: calcRegister_t = graphVariabl1;
    if (regStats != INVALID_VARIABLE) {
        fnStore(@bitCast(regStats)); // place X register into x

        if ((currentSolverStatus & SOLVER_STATUS_RPN_GRAPHER) != 0) {
            // RPN grapher: run the program over the plot variable at this sample. A
            // complex result stays typed so it reaches the plotter; any other type
            // becomes real34, NaN where it has no real value.
            reallyRunFunction(ITM_STO, currentSolverVariable);
            fnFillStack(NOPARAM);
            solve_owned.execSolverProgram();
            if (getRegisterDataType(REGISTER_X) != dtComplex34) {
                var res34: real34_t = undefined;
                if (!runtime.getRegisterAsReal34Quiet(REGISTER_X, &res34)) {
                    var nanR: real_t = undefined;
                    realSetNaN(&nanR);
                    realToReal34(&nanR, &res34);
                }
                runtime.convertReal34ToReal34Register(&res34, REGISTER_X);
            }
        } else {
            equation.parseEquation(currentFormula, EQUATION_PARSER_XEQ, tmpString, tmpString + AIM_BUFFER_LENGTH);
        }
        adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);

        if (lastErrorCode != 0) { // failed sample: NaN it so stale register content is not plotted
            var nanR: real_t = undefined;
            realSetNaN(&nanR);
            _ = reallocateRegister(REGISTER_X, dtReal34, 0, @bitCast(amNone));
            realToReal34(&nanR, reg34(REGISTER_X));
            if (lastErrorCode != ERROR_SOLVER_ABORT and lastErrorCode != ERROR_SYNTAX_ERROR_IN_EQUATION) { // keep an abort alive to stop the plot, and a syntax error to stop the complex solver; ordinary eval errors just NaN this sample
                lastErrorCode = 0;
            }
        }
        fnRCL(regStats);

        // ENABLE_COMPLEXSOLVER_FILE_OUTPUT == 2 block: compile-time dead.
    } else { // invalid plot variable: NaN REGISTER_Y so the caller does not sample stale content
        var nanR: real_t = undefined;
        realSetNaN(&nanR);
        _ = reallocateRegister(REGISTER_Y, dtReal34, 0, @bitCast(amNone));
        realToReal34(&nanR, reg34(REGISTER_Y));
        lastErrorCode = 0;
    }
}

// ===========================================================================
// PLOTTER
// ===========================================================================
pub export fn drawMxN() callconv(.c) i32 {
    var rows: u16 = 0;
    if (plotStatMx[0] != 'D') {
        return 0;
    }
    const regStats: calcRegister_t = findNamedVariable(&plotStatMx);
    if (regStats == INVALID_VARIABLE) {
        return 0;
    }
    if (isStatsMatrix(&rows, &plotStatMx)) {
        var stats: real34Matrix_t = undefined;
        linkToRealMatrixRegister(regStats, &stats);
        return stats.header.matrixRows;
    } else {
        return 0;
    }
}

pub export fn fnClDrawMx(origin: u8) callconv(.c) void {
    _ = origin;
    PLOT_ZOOM = 0;
    const regStats: calcRegister_t = findNamedVariable("DrwMX");
    if (regStats != INVALID_VARIABLE) {
        fnDeleteVariable(@bitCast(regStats));
    }
}

fn AddtoDrawMx() void {
    var x: real_t = undefined;
    var y: real_t = undefined;
    var rows: u16 = 0;
    var cols: u16 = undefined;
    var regStats: calcRegister_t = regStatsXY;
    if (!isStatsMatrixN(&rows, regStats)) {
        regStats = allocateNamedMatrix(&plotStatMx, 1, 2); // already preps the 1x2; the old linked-copy realMatrixInit was never stored back nor freed
        regStatsXY = regStats;
    } else {
        if (appendRowAtMatrixRegister(regStats)) {} else {
            regStats = INVALID_VARIABLE;
        }
    }
    if (regStats != INVALID_VARIABLE) {
        real34ToReal(reg34(REGISTER_X), &x);
        real34ToReal(reg34(REGISTER_Y), &y);

        var stats: real34Matrix_t = undefined;
        linkToRealMatrixRegister(regStats, &stats);
        rows = stats.header.matrixRows;
        cols = stats.header.matrixColumns;
        realToReal34(&x, &stats.matrixElements.?[(@as(u32, rows) - 1) * cols]);
        realToReal34(&y, &stats.matrixElements.?[(@as(u32, rows) - 1) * cols + 1]);
    } else {
        // Leave the graph screen, or the error line is never rendered and the
        // next fnPlot repaints over it.
        calcMode = CM_NORMAL;
        displayCalcErrorMessage(ERROR_NOT_ENOUGH_MEMORY_FOR_NEW_MATRIX, ERR_REGISTER_LINE); // Invalid input data type for this operation
        var buffer: [64]u8 = undefined;
        const message = runtime.bufPrintZ(&buffer, "additional matrix line not added; rows = {d}", .{rows}) catch "additional matrix line not added";
        moreInfoOnError("In function AddtoDrawMx:", message, null, null);
    }
}

// ===========================================================================
// real_t register / evaluation leaves
// ===========================================================================
fn convertRealToReal34Register(x: *const real_t, destination: calcRegister_t) void {
    _ = reallocateRegister(destination, dtReal34, 0, @bitCast(amNone));
    realToReal34(x, reg34(destination));
}

fn convertRealToReal34RegisterPush(x: *const real_t, destination: calcRegister_t) void {
    setSystemFlag(FLAG_ASLIFT);
    liftStack();
    convertRealToReal34Register(x, destination);
    setSystemFlag(FLAG_ASLIFT);
}

// Read a register as real_t. For complex registers, return Re or Im per
// FLAG_IMPLOT. The register value is rounded into the destination at the graph
// working precision (realPlus via ctxtGraphs).
fn convertRegisterToReal(source: calcRegister_t, destination: *real_t) void {
    var tmp: real_t = undefined;
    if (getRegisterDataType(source) == dtComplex34) {
        if (getSystemFlag(FLAG_IMPLOT)) {
            real34ToReal(regImag34(source), &tmp);
        } else {
            real34ToReal(reg34(source), &tmp);
        }
        realPlus(&tmp, destination, ctxtGraphs);
        return;
    }
    if (getSystemFlag(FLAG_IMPLOT)) {
        realSetZero(destination);
        return;
    }
    if (!getRegisterAsRealQuiet(source, &tmp)) {
        realSetNaN(destination);
        return;
    }
    realPlus(&tmp, destination, ctxtGraphs);
}

// Normalised read for the jump-back analysis: out = (v - origin) / span,
// dimensionless and O(1) at any data magnitude.
fn normCoord(v: *const real_t, origin: *const real_t, span: *const real_t) f64 {
    var t: real_t = undefined;
    realSubtract(v, origin, &t, ctxtGraphs);
    realDivide(&t, span, &t, ctxtGraphs);
    return realToDoubleVal(&t);
}

// Reduce REGISTER_Y to either Re or Im (per FLAG_IMPLOT) before AddtoDrawMx.
fn reduceRegisterYToComponent() void {
    if (getRegisterDataType(REGISTER_Y) == dtComplex34) {
        fnSwapXY(NOPARAM);
        if (getSystemFlag(FLAG_IMPLOT)) {
            fnImaginaryPart(NOPARAM);
        } else {
            fnRealPart(NOPARAM);
        }
        fnSwapXY(NOPARAM);
    } else if (getSystemFlag(FLAG_IMPLOT)) {
        _ = reallocateRegister(REGISTER_Y, dtReal34, REAL34_SIZE_IN_BLOCKS, @bitCast(amNone));
        real34SetZero(reg34(REGISTER_Y));
    }
}

// Wrapper around execute_rpn_function that narrows ctxtReal34/39/51/75 to
// graph-eqn precision (LOW_GRAPH_ACC is active) around one sample evaluation.
fn execute_rpn_function_graphAcc() void {
    const s34 = ctxtReal34.digits;
    const s39 = ctxtReal39.digits;
    const s51 = ctxtReal51.digits;
    const s75 = ctxtReal75.digits;
    const savedGraphAccActive = graphAccActive;
    graphAccActive = true; // a nested SOLVE reads this to pick the graph convergence tolerance
    const sdigs = significantDigitsForEqnGraphs();
    ctxtReal34.digits = sdigs;
    ctxtReal39.digits = sdigs + 3;
    ctxtReal51.digits = sdigs + 12;
    ctxtReal75.digits = sdigs + 18;
    execute_rpn_function();
    ctxtReal34.digits = s34;
    ctxtReal39.digits = s39;
    ctxtReal51.digits = s51;
    ctxtReal75.digits = s75;
    graphAccActive = savedGraphAccActive;
    if (lastErrorCode == ERROR_SYNTAX_ERROR_IN_EQUATION) { // a plot sample of a formula with a syntax error is NaN, as for any other evaluation error
        lastErrorCode = ERROR_NONE;
    }
}

// Swap the range if entered reversed; widen a span too small to plot at the
// graph working precision. Uses ctxtReal39, not ctxtGraphs. (Wired in by the
// range-reconcile slice; compiled ahead of its caller.)
pub export fn graphRangeGuard(lo: *real_t, hi: *real_t) callconv(.c) void {
    var span: real_t = undefined;
    var mag: real_t = undefined;
    var tmpR: real_t = undefined;
    if (runtime.realCompareGreaterThan(lo, hi)) { // swap if entered in incorrect sequence
        realCopy(hi, &tmpR);
        realCopy(lo, hi);
        realCopy(&tmpR, lo);
    }
    realSubtract(hi, lo, &span, &ctxtReal39); // span = hi - lo, >= 0 after the swap
    realCopyAbs(lo, &mag); // mag = |lo|
    realCopyAbs(hi, &tmpR); // tmpR = |hi|
    if (runtime.realCompareGreaterThan(&tmpR, &mag)) {
        realCopy(&tmpR, &mag); // mag = max(|lo|, |hi|)
    }
    realSetOne(&tmpR);
    tmpR.exponent = 3 - GRAPH_WORKING_DIGITS; // 100x the ULP of the graph working precision
    realMultiply(&mag, &tmpR, &tmpR, &ctxtReal39); // narrowest plottable span
    if (realCompareLessEqual(&span, &tmpR)) { // span too small to plot at working precision
        if (realIsZero(&mag)) { // typically 0 - 0: change to -1 to 1
            int32ToReal(-1, lo);
            int32ToReal(1, hi);
        } else { // widen by 10% of the magnitude
            convertDoubleToReal(0.1, &tmpR, &ctxtReal39);
            realMultiply(&mag, &tmpR, &tmpR, &ctxtReal39);
            realSubtract(lo, &tmpR, lo, &ctxtReal39);
            realAdd(hi, &tmpR, hi, &ctxtReal39);
        }
    }
}

// ===========================================================================
// High-res / discontinuity helpers
// ===========================================================================
pub export fn validateDiscontinuityResolution(buffer: [*]PlotPoint, count: c_int, yBefore: *const real_t, yAfter: *const real_t, discontinuityThreshold: *const real_t) callconv(.c) bool {
    if (count < 3) {
        return false;
    }

    // Check if the fine-stepped points show smooth transition
    var maxJump: real_t = undefined;
    var totalVariation: real_t = undefined;
    var jump: real_t = undefined;
    var diff: real_t = undefined;
    realSetZero(&maxJump);
    realSetZero(&totalVariation);

    // Check continuity between consecutive fine points
    var i: c_int = 1;
    while (i < count) : (i += 1) {
        realSubtract(buffer[@intCast(i)].y.r(), buffer[@intCast(i - 1)].y.r(), &diff, ctxtGraphs);
        realCopyAbs(&diff, &jump);
        realAdd(&totalVariation, &jump, &totalVariation, ctxtGraphs);
        if (runtime.realCompareGreaterThan(&jump, &maxJump)) {
            realCopy(&jump, &maxJump);
        }
    }

    // Also check connection to endpoints
    var startJump: real_t = undefined;
    var endJump: real_t = undefined;
    realSubtract(buffer[0].y.r(), yBefore, &diff, ctxtGraphs);
    realCopyAbs(&diff, &startJump);
    realSubtract(yAfter, buffer[@intCast(count - 1)].y.r(), &diff, ctxtGraphs);
    realCopyAbs(&diff, &endJump);

    if (runtime.realCompareGreaterThan(&startJump, &maxJump)) {
        realCopy(&startJump, &maxJump);
    }
    if (runtime.realCompareGreaterThan(&endJump, &maxJump)) {
        realCopy(&endJump, &maxJump);
    }

    // If the maximum jump in fine steps is still above threshold, discontinuity persists
    const discontinuityResolved: bool = runtime.realCompareLessThan(&maxJump, discontinuityThreshold);

    // Additional check: fine points should show reasonable continuity
    var avgVariation: real_t = undefined;
    var threeAvg: real_t = undefined;
    var halfThresh: real_t = undefined;
    var countMinus1: real_t = undefined;
    int32ToReal(count - 1, &countMinus1);
    realDivide(&totalVariation, &countMinus1, &avgVariation, ctxtGraphs);
    realMultiply(consts.const_3(), &avgVariation, &threeAvg, ctxtGraphs);
    realCopy(discontinuityThreshold, &halfThresh);
    realDivideBy2(&halfThresh, ctxtGraphs);

    const below3xAvg: bool = runtime.realCompareLessThan(&maxJump, &threeAvg);
    const belowHalfThresh: bool = runtime.realCompareLessThan(&maxJump, &halfThresh);
    const smoothTransition: bool = below3xAvg or belowHalfThresh;

    return discontinuityResolved and smoothTransition;
}

pub export fn calculateNewStepSize(discontinuityDetected: c_int, grad1: *const real_t, grad2: *const real_t, grad2IncreaseDetected: bool, dx0: *const real_t, newDx: *real_t) callconv(.c) void {
    if (discontinuityDetected > 0 and discontinuityDetected <= FINE) {
        var djmpReal: real_t = undefined;
        stringToReal("0.2", &djmpReal, ctxtGraphs); // _R_STR_OF(dJMP)
        realMultiply(&djmpReal, dx0, newDx, ctxtGraphs);
        return;
    } else if (graphIsZero(grad2) or graphIsZero(grad1)) {
        realCopy(dx0, newDx);
        return;
    } else if (grad2IncreaseDetected) {
        var ratio1: real_t = undefined;
        var ratio2: real_t = undefined;
        var ss1Real: real_t = undefined;
        realDivide(grad2, grad1, &ratio1, ctxtGraphs);
        realDivide(grad1, grad2, &ratio2, ctxtGraphs);
        stringToReal("1.8", &ss1Real, ctxtGraphs); // _R_STR_OF(SS1)
        const scaleHalf: bool = runtime.realCompareGreaterThan(&ratio1, &ss1Real) or runtime.realCompareGreaterThan(&ratio2, &ss1Real);
        if (scaleHalf) {
            realMultiply(dx0, consts.const_1on2(), newDx, ctxtGraphs);
        } else {
            realCopy(dx0, newDx);
        }
        return;
    } else {
        realCopy(dx0, newDx);
        return;
    }
}

pub export fn enterHighResMode(inHighResMode: *bool, highResCount: *c_int, highResStartX: *real_t, baselineCurvatureChange: *real_t, cumulativeCurvatureChange: *real_t, x: *const real_t, curvatureChange: *const real_t) callconv(.c) void {
    inHighResMode.* = true;
    highResCount.* = 0;
    realCopy(x, highResStartX);
    realCopy(curvatureChange, baselineCurvatureChange);
    realSetZero(cumulativeCurvatureChange);
}

pub export fn commitHighResPointsInOrder(buffer: [*]PlotPoint, count: c_int) callconv(.c) void {
    var i: c_int = 0;
    while (i < count) : (i += 1) {
        if (!buffer[@intCast(i)].stored) {
            convertRealToReal34RegisterPush(buffer[@intCast(i)].x.r(), REGISTER_X);
            execute_rpn_function_graphAcc();
            reduceRegisterYToComponent();
            AddtoDrawMx();
            buffer[@intCast(i)].stored = true;
        }
    }
}

pub export fn abandonHighResMode(highResCount: *c_int, inHighResMode: *bool) callconv(.c) void {
    highResCount.* = 0;
    inHighResMode.* = false;
    // High-res points are simply discarded, not added to plot
}

pub export fn resetHighResTracking(highResCount: *c_int, inHighResMode: *bool, cumulativeCurvatureChange: *real_t) callconv(.c) void {
    highResCount.* = 0;
    inHighResMode.* = false;
    realSetZero(cumulativeCurvatureChange);
}

pub export fn detectTrueDiscontinuity(y0: *const real_t, y1: *const real_t, y2: *const real_t, grad0: *const real_t, grad1: *const real_t, grad2: *const real_t, yAvg: *const real_t, count: c_int) callconv(.c) bool {
    // Distinguish between genuine discontinuities and normal peaks
    if (real34IsSpecial(reg34(REGISTER_X)) or ((getRegisterDataType(REGISTER_X) == dtComplex34) and (real34IsSpecial(regImag34(REGISTER_X))))) {
        return true;
    }
    if (count < 4) {
        return false;
    }

    var absY1: real_t = undefined;
    var absY2: real_t = undefined;
    var hundredYAvg: real_t = undefined;
    var tenYAvg: real_t = undefined;
    realCopyAbs(y1, &absY1);
    realCopyAbs(y2, &absY2);
    realMultiply(consts.const_100(), yAvg, &hundredYAvg, ctxtGraphs);
    realMultiply(consts.const_10(), yAvg, &tenYAvg, ctxtGraphs);

    const absY2GtHundred: bool = runtime.realCompareGreaterThan(&absY2, &hundredYAvg);
    const absY1LtTen: bool = runtime.realCompareLessThan(&absY1, &tenYAvg);
    const extremeMagnitudeJump: bool = absY2GtHundred and absY1LtTen;

    var gradientDiscontinuity: bool = false;
    if (!graphIsZero(grad0) and !graphIsZero(grad1) and !graphIsZero(grad2)) {
        // Calculate expected gradient based on trend
        var diffG1G0: real_t = undefined;
        var expectedGrad: real_t = undefined;
        var absExpectedGrad: real_t = undefined;
        var absGrad2: real_t = undefined;
        var epsilon: real_t = undefined;
        var denom: real_t = undefined;
        var gradientRatio: real_t = undefined;
        var diffTmp: real_t = undefined;
        var absY2mY1: real_t = undefined;
        var absY1mY0: real_t = undefined;
        var twentyAbsY1mY0: real_t = undefined;
        var fiveYAvg: real_t = undefined;
        var const20: real_t = undefined;
        var const50: real_t = undefined;

        realSubtract(grad1, grad0, &diffG1G0, ctxtGraphs); // grad1 - grad0
        realAdd(grad1, &diffG1G0, &expectedGrad, ctxtGraphs); // grad1 + (grad1 - grad0)
        realCopyAbs(&expectedGrad, &absExpectedGrad);
        realCopyAbs(grad2, &absGrad2);
        stringToReal("1e-10", &epsilon, ctxtGraphs);
        realAdd(&absExpectedGrad, &epsilon, &denom, ctxtGraphs);
        realDivide(&absGrad2, &denom, &gradientRatio, ctxtGraphs);

        realSubtract(y2, y1, &diffTmp, ctxtGraphs);
        realCopyAbs(&diffTmp, &absY2mY1);
        realSubtract(y1, y0, &diffTmp, ctxtGraphs);
        realCopyAbs(&diffTmp, &absY1mY0);

        int32ToReal(20, &const20);
        int32ToReal(50, &const50);
        realMultiply(&const20, &absY1mY0, &twentyAbsY1mY0, ctxtGraphs);
        realMultiply(consts.const_5(), yAvg, &fiveYAvg, ctxtGraphs);

        const ratioGt50: bool = runtime.realCompareGreaterThan(&gradientRatio, &const50);
        const y2mY1Gt20Y1mY0: bool = runtime.realCompareGreaterThan(&absY2mY1, &twentyAbsY1mY0);
        const y2mY1Gt5YAvg: bool = runtime.realCompareGreaterThan(&absY2mY1, &fiveYAvg);

        // Only flag if gradient changes by more than 50x AND the function values suggest discontinuity
        gradientDiscontinuity = ratioGt50 and y2mY1Gt20Y1mY0 and y2mY1Gt5YAvg;
    }

    // Check for sign oscillation that indicates numerical instability not smooth peaks
    var signOscillationInstability: bool = false;
    if (count >= 6) {
        // Look for rapid alternating signs with increasing magnitude - indicates instability
        const y0Pos: bool = !graphIsNegative(y0) and !graphIsZero(y0);
        const y1Pos: bool = !graphIsNegative(y1) and !graphIsZero(y1);
        const y2Pos: bool = !graphIsNegative(y2) and !graphIsZero(y2);
        if (y0Pos != y1Pos and y1Pos != y2Pos) {
            // Alternating signs - check if magnitudes are increasing dramatically
            var mag0: real_t = undefined;
            var mag1: real_t = undefined;
            var mag2: real_t = undefined;
            var fiveMag1: real_t = undefined;
            var fiveMag0: real_t = undefined;
            var tenYAvg2: real_t = undefined;
            realCopyAbs(y0, &mag0);
            realCopyAbs(y1, &mag1);
            realCopyAbs(y2, &mag2);
            realMultiply(consts.const_5(), &mag1, &fiveMag1, ctxtGraphs);
            realMultiply(consts.const_5(), &mag0, &fiveMag0, ctxtGraphs);
            realMultiply(consts.const_10(), yAvg, &tenYAvg2, ctxtGraphs);
            const mag2Gt5Mag1: bool = runtime.realCompareGreaterThan(&mag2, &fiveMag1);
            const mag1Gt5Mag0: bool = runtime.realCompareGreaterThan(&mag1, &fiveMag0);
            const mag2Gt10YAvg: bool = runtime.realCompareGreaterThan(&mag2, &tenYAvg2);
            signOscillationInstability = mag2Gt5Mag1 and mag1Gt5Mag0 and mag2Gt10YAvg;
        }
    }

    return extremeMagnitudeJump or gradientDiscontinuity or signOscillationInstability;
}

// ===========================================================================
// Asymptote detection and rendering
// ===========================================================================
pub export fn detectAndCharacterizeAsymptote(xLeft: *const real_t, yLeft: *const real_t, xRight: *const real_t, yRight: *const real_t, xGap: *const real_t, gapWidth: *const real_t, xMin: *const real_t, xMax: *const real_t, yMin: *const real_t, yMax: *const real_t, asymptote: *AsymptoteInfo) callconv(.c) bool {
    // Check if gap is significant enough
    var xRange: real_t = undefined;
    var yRange: real_t = undefined;
    var minRatio: real_t = undefined;
    var minGap: real_t = undefined;
    realSubtract(xMax, xMin, &xRange, ctxtGraphs);
    stringToReal("0.001", &minRatio, ctxtGraphs); // _R_STR_OF(MIN_GAP_WIDTH_RATIO)
    realMultiply(&minRatio, &xRange, &minGap, ctxtGraphs);
    if (runtime.realCompareLessThan(gapWidth, &minGap)) {
        return false;
    }

    // Sample only 2 points on each side to minimize memory usage
    var leftMaxY: real_t = undefined;
    var rightMaxY: real_t = undefined;
    var leftMinY: real_t = undefined;
    var rightMinY: real_t = undefined;
    realCopy(yLeft, &leftMaxY);
    realCopy(yLeft, &leftMinY);
    realCopy(yRight, &rightMaxY);
    realCopy(yRight, &rightMinY);

    var zeroPoint7: real_t = undefined;
    var zeroPoint2: real_t = undefined;
    var iReal: real_t = undefined;
    var fineFactor: real_t = undefined;
    var leftFactor: real_t = undefined;
    var spanLeft: real_t = undefined;
    var spanRight: real_t = undefined;
    var sampleX: real_t = undefined;
    var sampleY: real_t = undefined;
    stringToReal("0.7", &zeroPoint7, ctxtGraphs);
    stringToReal("0.2", &zeroPoint2, ctxtGraphs);
    realSubtract(xGap, xLeft, &spanLeft, ctxtGraphs);
    realSubtract(xRight, xGap, &spanRight, ctxtGraphs);

    // Sample just 2 points on each side (minimal sampling)
    var i: c_int = 1;
    while (i <= 2) : (i += 1) {
        int32ToReal(i, &iReal);
        realDivide(&zeroPoint2, consts.const_2(), &fineFactor, ctxtGraphs); // 0.2 / 2
        realMultiply(&fineFactor, &iReal, &fineFactor, ctxtGraphs); // (0.2/2) * i
        realAdd(&zeroPoint7, &fineFactor, &leftFactor, ctxtGraphs); // 0.7 + ...

        // Left side samples (approaching asymptote from left)
        realMultiply(&spanLeft, &leftFactor, &sampleX, ctxtGraphs);
        realAdd(xLeft, &sampleX, &sampleX, ctxtGraphs);
        convertRealToReal34RegisterPush(&sampleX, REGISTER_X);
        execute_rpn_function_graphAcc();

        // Skip if we get invalid results
        if (real34IsInfinite(reg34(REGISTER_Y)) or real34IsNaN(reg34(REGISTER_Y))) {
            continue;
        }

        convertRegisterToReal(REGISTER_Y, &sampleY);
        if (runtime.realCompareGreaterThan(&sampleY, &leftMaxY)) {
            realCopy(&sampleY, &leftMaxY);
        }
        if (runtime.realCompareLessThan(&sampleY, &leftMinY)) {
            realCopy(&sampleY, &leftMinY);
        }

        // Right side samples (approaching asymptote from right)
        realMultiply(&spanRight, &fineFactor, &sampleX, ctxtGraphs);
        realAdd(xGap, &sampleX, &sampleX, ctxtGraphs);
        convertRealToReal34RegisterPush(&sampleX, REGISTER_X);
        execute_rpn_function_graphAcc();

        if (real34IsInfinite(reg34(REGISTER_Y)) or real34IsNaN(reg34(REGISTER_Y))) {
            continue;
        }

        convertRegisterToReal(REGISTER_Y, &sampleY);
        if (runtime.realCompareGreaterThan(&sampleY, &rightMaxY)) {
            realCopy(&sampleY, &rightMaxY);
        }
        if (runtime.realCompareLessThan(&sampleY, &rightMinY)) {
            realCopy(&sampleY, &rightMinY);
        }
    }

    // Determine if we have a vertical asymptote based on extreme values
    var extremeThreshold: real_t = undefined;
    var yMaxPlus: real_t = undefined;
    var yMinMinus: real_t = undefined;
    realSubtract(yMax, yMin, &yRange, ctxtGraphs);
    realMultiply(&yRange, consts.const_2(), &extremeThreshold, ctxtGraphs); // Values beyond 2x the plot range
    realAdd(yMax, &extremeThreshold, &yMaxPlus, ctxtGraphs);
    realSubtract(yMin, &extremeThreshold, &yMinMinus, ctxtGraphs);

    const leftGoesPositive: bool = runtime.realCompareGreaterThan(&leftMaxY, &yMaxPlus);
    const leftGoesNegative: bool = runtime.realCompareLessThan(&leftMinY, &yMinMinus);
    const rightGoesPositive: bool = runtime.realCompareGreaterThan(&rightMaxY, &yMaxPlus);
    const rightGoesNegative: bool = runtime.realCompareLessThan(&rightMinY, &yMinMinus);

    // Must have extreme behavior on at least one side
    if (!(leftGoesPositive or leftGoesNegative or rightGoesPositive or rightGoesNegative)) {
        return false;
    }

    // Fill asymptote info
    var heightRatio: real_t = undefined;
    realCopy(xGap, asymptote.x.r());
    realCopy(gapWidth, asymptote.gapWidth.r());
    asymptote.hasPositive = leftGoesPositive or rightGoesPositive;
    asymptote.hasNegative = leftGoesNegative or rightGoesNegative;
    stringToReal("0.8", &heightRatio, ctxtGraphs); // _R_STR_OF(ASYMPTOTE_HEIGHT_RATIO)
    realMultiply(&yRange, &heightRatio, asymptote.maxHeight.r(), ctxtGraphs);

    return true;
}

pub export fn renderAsymptote(asymptote: *AsymptoteInfo) callconv(.c) void {
    var xCenter: real_t = undefined;
    var offset: real_t = undefined;
    var x: real_t = undefined;
    var y: real_t = undefined;
    var c10000: real_t = undefined;
    realCopy(asymptote.x.r(), &xCenter);
    stringToReal("1e-3", &offset, ctxtGraphs); // Small x offset
    int32ToReal(10000, &c10000);

    var offsets: ?[*]const PointOffset = null;

    if (asymptote.hasPositive and asymptote.hasNegative) {
        offsets = &asymptote_offsets_both;
    } else if (asymptote.hasPositive) {
        offsets = &asymptote_offsets_positive;
    } else if (asymptote.hasNegative) {
        offsets = &asymptote_offsets_negative;
    }

    if (offsets) |offs| {
        var i: usize = 0;
        while (i < 3) : (i += 1) {
            // x = xCenter + dx * offset
            realCopy(&xCenter, &x);
            if (offs[i].dx > 0) {
                realAdd(&x, &offset, &x, ctxtGraphs);
            } else if (offs[i].dx < 0) {
                realSubtract(&x, &offset, &x, ctxtGraphs);
            }
            // y = (dy == 0) ? 0 : dy * asymptoteHeight
            if (offs[i].dy == 0) {
                realSetZero(&y);
            } else if (offs[i].dy > 0) {
                realCopy(&c10000, &y);
            } else {
                realCopy(&c10000, &y);
                graphChangeSign(&y);
            }
            convertRealToReal34Register(&x, REGISTER_X);
            convertRealToReal34Register(&y, REGISTER_Y);
            AddtoDrawMx();
        }
    }
}

pub export fn detectTrueDiscontinuityWithAsymptote(y0: *const real_t, y1: *const real_t, y2: *const real_t, grad0: *const real_t, grad1: *const real_t, grad2: *const real_t, yAvg: *const real_t, count: c_int, x0: *const real_t, x1: *const real_t, x2: *const real_t, xMin: *const real_t, xMax: *const real_t, yMin: *const real_t, yMax: *const real_t, asymptotes: [*c]AsymptoteInfo, asymptoteCount: *c_int) callconv(.c) bool {
    _ = x1;
    // NaN/infinite samples are domain gaps, not discontinuities
    if (realIsSpecial(y0) or realIsSpecial(y1) or realIsSpecial(y2)) {
        return false;
    }

    // If not a vertical asymptote, do discontinuity detection
    const hasDiscontinuity: bool = detectTrueDiscontinuity(y0, y1, y2, grad0, grad1, grad2, yAvg, count);

    if (hasDiscontinuity and count >= 4 and asymptoteCount.* < MAX_ASYMPTOTES) {
        // Check if this discontinuity might be an asymptote using the detailed method
        var gapWidth: real_t = undefined;
        var xGap: real_t = undefined;
        var diff: real_t = undefined;
        var sumX: real_t = undefined;
        realSubtract(x2, x0, &diff, ctxtGraphs);
        realCopyAbs(&diff, &gapWidth);
        realAdd(x0, x2, &sumX, ctxtGraphs);
        realCopy(&sumX, &xGap);
        realDivideBy2(&xGap, ctxtGraphs); // (x0 + x2) / 2

        var candidateAsymptote: AsymptoteInfo = undefined;

        if (detectAndCharacterizeAsymptote(x0, y0, x2, y2, &xGap, &gapWidth, xMin, xMax, yMin, yMax, &candidateAsymptote)) {
            // Store the asymptote
            asymptotes[@intCast(asymptoteCount.*)] = candidateAsymptote;
            asymptoteCount.* += 1;

            // Render the asymptote immediately
            renderAsymptote(&candidateAsymptote);

            // Return false to prevent normal discontinuity handling
            return false;
        }
    }

    return hasDiscontinuity;
}

// ===========================================================================
// graph_eqn (static)
// ===========================================================================
// graph_eqn's working set, taken from the heap in one block so a nested plot
// through PGMPLT gets its own and the frame stays small.
const GraphWork = extern struct {
    x: PlotReal,
    x01: PlotReal,
    y01: PlotReal,
    y02: PlotReal,
    y00: PlotReal,
    dy: PlotReal,
    dx0: PlotReal,
    dx: PlotReal,
    grad2: PlotReal,
    grad1: PlotReal,
    grad0: PlotReal,
    prevDx: PlotReal,
    yAvg: PlotReal,
    x_min_r: PlotReal,
    x_max_r: PlotReal,
    y_min_r: PlotReal,
    y_max_r: PlotReal,
    jumpBackStartX: PlotReal,
    jumpBackStartY: PlotReal,
    jumpBackX: PlotReal,
    jumpBackDx: PlotReal,
    jbY: PlotReal,
    discontinuityThreshold: PlotReal,
    curvatureChange: PlotReal,
    newDx: PlotReal,
    improvementRatio: PlotReal,
    highResStartX: PlotReal,
    cumulativeCurvatureChange: PlotReal,
    baselineCurvatureChange: PlotReal,
    savedXBeforeHighres: PlotReal,
    savedDxBeforeHighres: PlotReal,
    tmpA: PlotReal,
    tmpB: PlotReal,
    asymptotes: [MAX_ASYMPTOTES]AsymptoteInfo,
};

fn graph_eqn(mode: u16) void {
    var plotAborted: bool = false; // R/S/EXIT or a nested-engine abort: skip the draw and exit dead
    // The working reals and the asymptote records come from the heap, not the
    // frame: together they are around 1.6 kB on a 6 kB DM42 program stack. Taken
    // per call, so a nested plot through PGMPLT gets its own set. The allocation
    // comes first, so a RAM-full refusal is raised from CM_NORMAL, where the
    // error line renders, and takes no undo snapshot.
    const wk = abi.allocWorkBlock(GraphWork) orelse {
        displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
        return;
    };
    defer abi.freeWorkBlock(wk);

    currentKeyCode = 255;
    calcMode = CM_GRAPH;
    thereIsSomethingToUndo = false; // this plot is the engine that runs, and takes its image here
    saveForUndo();
    regStatsXY = findNamedVariable(&plotStatMx);

    // Configure the graph-local context: 14 working digits, full ctxtReal39 otherwise.
    ctxtGraphsLocal = ctxtReal39;
    ctxtGraphsLocal.digits = GRAPH_WORKING_DIGITS;

    var count: i16 = 0;
    var ss0: i16 = 0;
    var ss1: i16 = 0;
    var ss2: i16 = 0;
    var discontinuityDetected: u8 = 0;
    var grad2IncreaseDetected: bool = false;
    var loop: c_int = 0;
    var jumpedBack: bool = false;
    const x = wk.x.r();
    const x01 = wk.x01.r();
    const y01 = wk.y01.r();
    const y02 = wk.y02.r();
    const y00 = wk.y00.r();
    const dy = wk.dy.r();
    const dx0 = wk.dx0.r();
    const dx = wk.dx.r();
    const grad2 = wk.grad2.r();
    const grad1 = wk.grad1.r();
    const grad0 = wk.grad0.r();
    const prevDx = wk.prevDx.r();
    const yAvg = wk.yAvg.r();
    const x_min_r = wk.x_min_r.r();
    const x_max_r = wk.x_max_r.r();
    const y_min_r = wk.y_min_r.r();
    const y_max_r = wk.y_max_r.r();
    const jumpBackStartX = wk.jumpBackStartX.r();
    const jumpBackStartY = wk.jumpBackStartY.r();
    const jumpBackX = wk.jumpBackX.r();
    const jumpBackDx = wk.jumpBackDx.r();
    const jbY = wk.jbY.r();
    const discontinuityThreshold = wk.discontinuityThreshold.r();
    const curvatureChange = wk.curvatureChange.r();
    const newDx = wk.newDx.r();
    const improvementRatio = wk.improvementRatio.r();
    const highResStartX = wk.highResStartX.r();
    const cumulativeCurvatureChange = wk.cumulativeCurvatureChange.r();
    const baselineCurvatureChange = wk.baselineCurvatureChange.r();
    const savedXBeforeHighres = wk.savedXBeforeHighres.r();
    const savedDxBeforeHighres = wk.savedDxBeforeHighres.r();
    const tmpA = wk.tmpA.r();
    const tmpB = wk.tmpB.r();
    const asymptotes = &wk.asymptotes;
    var asymptoteCount: c_int = 0;

    realPlus(x_min, x_min_r, ctxtGraphs); // x_min_r = x_min rounded to the graph working digits
    realPlus(x_max, x_max_r, ctxtGraphs);
    realPlus(y_min, y_min_r, ctxtGraphs);
    realPlus(y_max, y_max_r, ctxtGraphs);
    realCopy(x_min_r, x01);
    realSetZero(y01);
    realSetZero(y02);
    realSetZero(y00);
    realSetZero(dy);
    realSubtract(x_max_r, x_min_r, tmpA, ctxtGraphs);
    int32ToReal(400, tmpB); // SCREEN_WIDTH_GRAPH
    realDivide(tmpA, tmpB, tmpA, ctxtGraphs);
    realMultiply(tmpA, consts.const_10(), dx0, ctxtGraphs);
    if (getSystemFlag(FLAG_CPXPLOT)) { // complex plot: 100 equal steps across the x range
        realSubtract(x_max_r, x_min_r, tmpA, ctxtGraphs);
        realDivide(tmpA, consts.const_100(), dx0, ctxtGraphs);
    }
    realCopy(dx0, dx);
    realSetOne(grad2);
    realSetOne(grad1);
    realSetOne(grad0);
    realCopy(dx0, prevDx);
    realCopy(consts.const_1on10(), yAvg);

    if (graphVariabl1 < FIRST_NAMED_VARIABLE or graphVariabl1 > LAST_NAMED_VARIABLE) {
        regStatsXY = INVALID_VARIABLE;
        return;
    }

    fillStackWithReal0();

    convertRealToReal34RegisterPush(x_max_r, REGISTER_X);
    execute_rpn_function_graphAcc();
    convertRegisterToReal(REGISTER_Y, tmpA);
    realCopyAbs(tmpA, tmpA);
    realFMA(consts.const_2(), tmpA, yAvg, yAvg, ctxtGraphs); // yAvg += 2 * |f(x_max)|

    if (mode == initDrwMx) {
        fnClDrawMx(3);
        _ = strcpy(&plotStatMx, "DrwMX");
        asymptoteCount = 0; // Reset asymptote tracking for new plot
    }

    // Main loop, default is 40 x 6 point gaps, across the 240 wide screen
    //  If the gradient is increasing, then the dx is reduced.
    var highResBuffer: [@intCast(HIGH_RES_SAMPLE_COUNT)]PlotPoint = undefined;
    var highResCount: c_int = 0;
    var inHighResMode: bool = false;
    realSetZero(highResStartX);
    realSetZero(cumulativeCurvatureChange);
    realSetZero(baselineCurvatureChange);
    realSetZero(savedXBeforeHighres);
    realCopy(dx0, savedDxBeforeHighres);

    realCopy(x_min_r, x);
    while (true) {
        // x <= x_max ?
        if (runtime.realCompareGreaterThan(x, x_max_r)) break;

        // R/S/EXIT or a nested-engine abort stops the plot
        if (lastErrorCode == ERROR_SOLVER_ABORT or programRunStop == PGM_WAITING or exitKeyWaiting()) {
            lastErrorCode = ERROR_SOLVER_ABORT;
            if (programRunStop == PGM_RUNNING) {
                programRunStop = PGM_WAITING;
            }
            plotAborted = true;
            break;
        }

        jumpedBack = false;
        // x = max(x_min, min(x_max, x))
        if (runtime.realCompareGreaterThan(x, x_max_r)) realCopy(x_max_r, x);
        if (runtime.realCompareLessThan(x, x_min_r)) realCopy(x_min_r, x);

        convertRealToReal34RegisterPush(x, REGISTER_X);
        execute_rpn_function_graphAcc();

        if (lastErrorCode == ERROR_SOLVER_ABORT or programRunStop == PGM_WAITING or exitKeyWaiting()) {
            lastErrorCode = ERROR_SOLVER_ABORT;
            if (programRunStop == PGM_RUNNING) {
                programRunStop = PGM_WAITING;
            }
            plotAborted = true;
            break;
        }

        advance: {
            // Handle complex plotting
            if (getSystemFlag(FLAG_CPXPLOT)) {
                fnRCL(REGISTER_Y);
                fnStore(@bitCast(TEMP_REGISTER_1));
                fnImaginaryPart(0);
                fnRCL(TEMP_REGISTER_1);
                fnRealPart(0);
                AddtoDrawMx();
                break :advance; // goto incrementX
            }

            reduceRegisterYToComponent();
            convertRegisterToReal(REGISTER_Y, y02);

            // === Begin of skip and jump section
            if (count > 0) {
                realSubtract(y02, y01, dy, ctxtGraphs);
                if (!realCompareEqual(x, x01)) {
                    realSubtract(x, x01, tmpA, ctxtGraphs);
                    realDivide(dy, tmpA, grad2, ctxtGraphs);
                } else {
                    realSetZero(grad2);
                }

                // Update sign states
                ss0 = ss1;
                ss1 = ss2;
                ss2 = if (graphIsZero(grad2)) @as(i16, 0) else if (graphIsNegative(grad2)) @as(i16, -1) else @as(i16, 1);
                realCopy(grad1, grad0);
                realCopy(grad2, grad1);

                // Detect gradient anomalies using improved logic
                if (!graphIsZero(grad1) and !graphIsZero(grad2)) {
                    var absY02OverY01: real_t = undefined;
                    var absY01OverY02: real_t = undefined;
                    var absG2OverG1: real_t = undefined;
                    var absG1OverG2: real_t = undefined;
                    var absY00: real_t = undefined;
                    var absY01: real_t = undefined;
                    var absY02: real_t = undefined;
                    var twoAbsY01: real_t = undefined;
                    var absG2mG1: real_t = undefined;
                    var absG1mG0: real_t = undefined;
                    var tenAbsG1mG0: real_t = undefined;
                    var ss2_r: real_t = undefined;
                    var oneOhOne: real_t = undefined;

                    stringToReal("1.01", &oneOhOne, ctxtGraphs);
                    convertDoubleToReal(SS2, &ss2_r, ctxtGraphs);

                    realDivide(y02, y01, tmpA, ctxtGraphs);
                    realCopyAbs(tmpA, &absY02OverY01);
                    realDivide(y01, y02, tmpA, ctxtGraphs);
                    realCopyAbs(tmpA, &absY01OverY02);
                    realDivide(grad2, grad1, tmpA, ctxtGraphs);
                    realCopyAbs(tmpA, &absG2OverG1);
                    realDivide(grad1, grad2, tmpA, ctxtGraphs);
                    realCopyAbs(tmpA, &absG1OverG2);
                    realCopyAbs(y00, &absY00);
                    realCopyAbs(y01, &absY01);
                    realCopyAbs(y02, &absY02);
                    realMultiply(consts.const_2(), &absY01, &twoAbsY01, ctxtGraphs);
                    realSubtract(grad2, grad1, tmpA, ctxtGraphs);
                    realCopyAbs(tmpA, &absG2mG1);
                    realSubtract(grad1, grad0, tmpA, ctxtGraphs);
                    realCopyAbs(tmpA, &absG1mG0);
                    realMultiply(consts.const_10(), &absG1mG0, &tenAbsG1mG0, ctxtGraphs);

                    const a1: bool = runtime.realCompareGreaterThan(&absY02OverY01, &oneOhOne);
                    const a2: bool = runtime.realCompareGreaterThan(&absG2OverG1, &ss2_r);
                    const yRatioCheck1: bool = a1 and a2;

                    const b1: bool = runtime.realCompareGreaterThan(&absY01OverY02, &oneOhOne);
                    const b2: bool = runtime.realCompareGreaterThan(&absG1OverG2, &ss2_r);
                    const yRatioCheck2: bool = b1 and b2;

                    // Conservative oscillation detection - only flag if truly problematic
                    const y02BigEnough: bool = runtime.realCompareGreaterThan(&absY02, &twoAbsY01);
                    const y00BigEnough: bool = runtime.realCompareGreaterThan(&absY00, &twoAbsY01);
                    const signOscillation1: bool = (ss0 == 1 and ss1 == -1 and ss2 == 1) and y02BigEnough and y00BigEnough;
                    const signOscillation2: bool = (ss0 == -1 and ss1 == 1 and ss2 == -1) and y02BigEnough and y00BigEnough;

                    // Zero crossing detection - only if accompanied by large gradient changes
                    const bigGradJump: bool = runtime.realCompareGreaterThan(&absG2mG1, &tenAbsG1mG0);
                    const y01Pos: bool = !graphIsZero(y01) and graphIsPositive(y01);
                    const y02Neg: bool = graphIsNegative(y02);
                    const y01Neg: bool = graphIsNegative(y01);
                    const y02Pos: bool = !graphIsZero(y02) and graphIsPositive(y02);
                    const zeroCrossing1: bool = (ss1 == 1 and ss2 == -1 and y01Pos and y02Neg) and bigGradJump;
                    const zeroCrossing2: bool = (ss1 == -1 and ss2 == 1 and y01Neg and y02Pos) and bigGradJump;

                    grad2IncreaseDetected = yRatioCheck1 or yRatioCheck2 or signOscillation1 or signOscillation2 or zeroCrossing1 or zeroCrossing2;
                } else {
                    grad2IncreaseDetected = false;
                }

                // Update running average (count == 0 path intentionally absent)
                realCopyAbs(y02, tmpA);
                if (runtime.realCompareGreaterThan(tmpA, yAvg)) {
                    int32ToReal(@as(i32, count), tmpB);
                    realDivide(tmpA, tmpB, tmpA, ctxtGraphs); // |y02|/count
                    realAdd(yAvg, tmpA, yAvg, ctxtGraphs);
                }

                // Use improved discontinuity detection
                if (discontinuityDetected == 0) {
                    var x00: real_t = undefined;
                    if (count > 1) {
                        realSubtract(x01, dx, &x00, ctxtGraphs);
                    } else {
                        realCopy(x_min_r, &x00);
                    }
                    const trueDiscontinuity: bool = detectTrueDiscontinuityWithAsymptote(y00, y01, y02, grad0, grad1, grad2, yAvg, count, &x00, x01, x, x_min_r, x_max_r, y_min_r, y_max_r, asymptotes, &asymptoteCount);
                    if (trueDiscontinuity) {
                        discontinuityDetected = @intCast(FINE);
                    }
                }

                // Jump-back logic for discontinuities and gradient increases
                if ((discontinuityDetected == FINE) or (discontinuityDetected == 0 and grad2IncreaseDetected)) {
                    // If in high-res mode, abandon it since we're jumping back anyway
                    if (inHighResMode) {
                        abandonHighResMode(&highResCount, &inHighResMode);
                    }

                    // Store the current position and original discontinuity trigger
                    realCopy(x, jumpBackStartX);
                    realCopy(y02, jumpBackStartY);
                    const wasDiscontinuity: bool = (discontinuityDetected == FINE);
                    // discontinuityThreshold = wasDiscontinuity ? |y02 - y01| * 0.1 : 0
                    if (wasDiscontinuity) {
                        realSubtract(y02, y01, tmpA, ctxtGraphs);
                        realCopyAbs(tmpA, tmpA);
                        realMultiply(tmpA, consts.const_1on10(), discontinuityThreshold, ctxtGraphs);
                    } else {
                        realSetZero(discontinuityThreshold);
                    }

                    // x -= dx * JMP
                    convertDoubleToReal(JMP, tmpA, ctxtGraphs);
                    realMultiply(dx, tmpA, tmpB, ctxtGraphs);
                    realSubtract(x, tmpB, x, ctxtGraphs);
                    jumpedBack = true;
                    convertRealToReal34RegisterPush(x, REGISTER_X);
                    execute_rpn_function_graphAcc();
                    reduceRegisterYToComponent();
                    convertRegisterToReal(REGISTER_Y, y02);
                    // grad2 = (y02 - y01) / (x - x01)
                    realSubtract(y02, y01, tmpA, ctxtGraphs);
                    realSubtract(x, x01, tmpB, ctxtGraphs);
                    realDivide(tmpA, tmpB, grad2, ctxtGraphs);
                    ss0 = ss1;
                    ss1 = ss2;
                    ss2 = if (graphIsZero(grad2)) @as(i16, 0) else if (graphIsNegative(grad2)) @as(i16, -1) else @as(i16, 1);

                    // Sample the fine-stepped points
                    var jumpBackBuffer: [@intCast(FINE)]PlotPoint = undefined;
                    var jumpBackCount: c_int = 0;
                    realCopy(x, jumpBackX);
                    // jumpBackDx = dJMP * dx0
                    convertDoubleToReal(dJMP, tmpA, ctxtGraphs);
                    realMultiply(tmpA, dx0, jumpBackDx, ctxtGraphs);

                    var jbStep: c_int = 0;
                    while (jbStep < FINE) : (jbStep += 1) {
                        // jumpBackX < jumpBackStartX ?
                        if (realCompareGreaterEqual(jumpBackX, jumpBackStartX)) break;

                        convertRealToReal34RegisterPush(jumpBackX, REGISTER_X);
                        execute_rpn_function_graphAcc();
                        reduceRegisterYToComponent();
                        convertRegisterToReal(REGISTER_Y, jbY);

                        jumpBackBuffer[@intCast(jumpBackCount)].stored = false;
                        realCopy(jumpBackX, jumpBackBuffer[@intCast(jumpBackCount)].x.r());
                        realCopy(jbY, jumpBackBuffer[@intCast(jumpBackCount)].y.r());
                        jumpBackCount += 1;
                        realAdd(jumpBackX, jumpBackDx, jumpBackX, ctxtGraphs);
                    }

                    var shouldCommitPoints: bool = false;

                    if (wasDiscontinuity) {
                        // For discontinuity cases, validate that fine points actually resolve the discontinuity
                        const discontinuityResolved: bool = validateDiscontinuityResolution(&jumpBackBuffer, jumpBackCount, y01, jumpBackStartY, discontinuityThreshold);
                        if (discontinuityResolved) {
                            shouldCommitPoints = true;
                            discontinuityDetected = 0; // Clear discontinuity flag
                        } else {
                            discontinuityDetected = 0; // Clear flag
                            shouldCommitPoints = false;
                        }
                    } else {
                        // For gradient increase cases, evaluate in normalised (double) coordinates
                        if (jumpBackCount >= 3) {
                            var spanX: real_t = undefined;
                            var spanY: real_t = undefined;
                            realSubtract(jumpBackStartX, x01, &spanX, ctxtGraphs); // spanX = jumpBackStartX - x01
                            realSubtract(jumpBackStartY, y01, &spanY, ctxtGraphs); // spanY = jumpBackStartY - y01
                            if (realIsZero(&spanY)) { // flat region
                                realCopy(&spanX, &spanY);
                            }
                            if (realIsZero(&spanX)) { // zero-width region: keep the points
                                shouldCommitPoints = true;
                            } else {
                                // Calculate curvature variation in the jump-back region
                                var maxCurvD: f64 = 0;
                                var i: c_int = 1;
                                while (i < jumpBackCount - 1) : (i += 1) {
                                    const xi: f64 = normCoord(jumpBackBuffer[@intCast(i)].x.r(), x01, &spanX);
                                    const xim1: f64 = normCoord(jumpBackBuffer[@intCast(i - 1)].x.r(), x01, &spanX);
                                    const xip1: f64 = normCoord(jumpBackBuffer[@intCast(i + 1)].x.r(), x01, &spanX);
                                    const yi: f64 = normCoord(jumpBackBuffer[@intCast(i)].y.r(), y01, &spanY);
                                    const yim1: f64 = normCoord(jumpBackBuffer[@intCast(i - 1)].y.r(), y01, &spanY);
                                    const yip1: f64 = normCoord(jumpBackBuffer[@intCast(i + 1)].y.r(), y01, &spanY);
                                    const g1d: f64 = (yi - yim1) / (xi - xim1);
                                    const g2d: f64 = (yip1 - yi) / (xip1 - xi);
                                    const curvChangeD: f64 = fabs(g2d - g1d);
                                    if (curvChangeD > maxCurvD) {
                                        maxCurvD = curvChangeD;
                                    }
                                }
                                // Compare with linear interpolation
                                const jumpBackStartYd: f64 = normCoord(jumpBackStartY, y01, &spanY);
                                const jumpBackStartXd: f64 = normCoord(jumpBackStartX, x01, &spanX);
                                const y01d: f64 = 0.0;
                                const x01d: f64 = 0.0;
                                const linearSlopeD: f64 = (jumpBackStartYd - y01d) / (jumpBackStartXd - x01d);
                                var interpErrD: f64 = 0;
                                var j: c_int = 0;
                                while (j < jumpBackCount) : (j += 1) {
                                    const xi: f64 = normCoord(jumpBackBuffer[@intCast(j)].x.r(), x01, &spanX);
                                    const yi: f64 = normCoord(jumpBackBuffer[@intCast(j)].y.r(), y01, &spanY);
                                    const expectedYd: f64 = y01d + linearSlopeD * (xi - x01d);
                                    const errD: f64 = fabs(yi - expectedYd);
                                    if (errD > interpErrD) {
                                        interpErrD = errD;
                                    }
                                }
                                // Points are useful if they show significant non-linear behavior
                                const jumpBackPointsUseful: bool = (interpErrD > 0.1 * fabs(jumpBackStartYd - y01d)) or (maxCurvD > fabs(linearSlopeD) * 0.5);
                                shouldCommitPoints = jumpBackPointsUseful;
                            }
                        }
                    }

                    if (shouldCommitPoints) { // fine points
                        var i: c_int = 0;
                        while (i < jumpBackCount) : (i += 1) {
                            convertRealToReal34RegisterPush(jumpBackBuffer[@intCast(i)].x.r(), REGISTER_X);
                            execute_rpn_function_graphAcc();
                            reduceRegisterYToComponent();
                            AddtoDrawMx();
                        }

                        // Also plot the original grid point (jumpBackStartX, jumpBackStartY)
                        convertRealToReal34RegisterPush(jumpBackStartX, REGISTER_X);
                        execute_rpn_function_graphAcc();
                        reduceRegisterYToComponent();
                        AddtoDrawMx();

                        // Set position to continue from the original grid point
                        realCopy(jumpBackStartX, x);
                        realCopy(jumpBackStartY, y02);
                        realCopy(dx0, dx); // Reset to original step size
                        jumpedBack = false; // Clear flag since we've handled the plotting
                    } else { // not fine points
                        // Restore to the original grid point and continue normal processing
                        realCopy(jumpBackStartX, x);
                        realCopy(jumpBackStartY, y02);
                        realCopy(dx0, dx); // Revert to original step size
                        jumpedBack = false; // Clear flag so the original point gets plotted normally

                        // Recalculate gradient for the original point
                        realSubtract(y02, y01, tmpA, ctxtGraphs);
                        realSubtract(x, x01, tmpB, ctxtGraphs);
                        realDivide(tmpA, tmpB, grad2, ctxtGraphs);
                        ss0 = ss1;
                        ss1 = ss2;
                        ss2 = if (graphIsZero(grad2)) @as(i16, 0) else if (graphIsNegative(grad2)) @as(i16, -1) else @as(i16, 1);
                    }
                }

                // Calculate curvature change for resolution assessment
                realSetZero(curvatureChange);
                if (count > 1 and !graphIsZero(grad0) and !graphIsZero(grad1)) {
                    // curvatureChange = |(grad2 - grad1) - (grad1 - grad0)|
                    realSubtract(grad2, grad1, tmpA, ctxtGraphs);
                    realSubtract(grad1, grad0, tmpB, ctxtGraphs);
                    realSubtract(tmpA, tmpB, tmpA, ctxtGraphs);
                    realCopyAbs(tmpA, curvatureChange);
                }

                // Determine new step size and resolution mode
                calculateNewStepSize(discontinuityDetected, grad1, grad2, grad2IncreaseDetected, dx0, newDx);

                // Check if we're entering high-resolution mode (only if not jumped back)
                // newDx < prevDx * REVERT_THRESHOLD ?
                convertDoubleToReal(REVERT_THRESHOLD, tmpA, ctxtGraphs);
                realMultiply(prevDx, tmpA, tmpB, ctxtGraphs);
                const newDxBelowThresh: bool = runtime.realCompareLessThan(newDx, tmpB);
                const curvNonZero: bool = !graphIsZero(curvatureChange) and graphIsPositive(curvatureChange);
                if (!jumpedBack and !inHighResMode and newDxBelowThresh and discontinuityDetected == 0 and curvNonZero) {
                    realCopy(x01, savedXBeforeHighres); // Save the last good x position
                    realCopy(prevDx, savedDxBeforeHighres);
                    enterHighResMode(&inHighResMode, &highResCount, highResStartX, baselineCurvatureChange, cumulativeCurvatureChange, x, curvatureChange);
                }

                // If in high-res mode, buffer the point and assess improvement
                if (inHighResMode and !jumpedBack) {
                    realAdd(cumulativeCurvatureChange, curvatureChange, cumulativeCurvatureChange, ctxtGraphs);

                    if (highResCount < HIGH_RES_SAMPLE_COUNT) { // Buffer high-res points in order
                        realCopy(x, highResBuffer[@intCast(highResCount)].x.r());
                        realCopy(y02, highResBuffer[@intCast(highResCount)].y.r());
                        realCopy(grad2, highResBuffer[@intCast(highResCount)].grad.r());
                        highResBuffer[@intCast(highResCount)].stored = false;
                        highResCount += 1;
                    } else {
                        // improvementRatio = (baseline > 0) ? cumCurv / (baseline * count_r) : 1
                        const baselinePos: bool = !graphIsZero(baselineCurvatureChange) and graphIsPositive(baselineCurvatureChange);
                        if (baselinePos) {
                            realMultiply(baselineCurvatureChange, consts.const_3(), tmpB, ctxtGraphs);
                            realDivide(cumulativeCurvatureChange, tmpB, improvementRatio, ctxtGraphs);
                        } else {
                            realSetOne(improvementRatio);
                        }

                        convertDoubleToReal(MIN_IMPROVEMENT_RATIO, tmpA, ctxtGraphs);
                        if (realCompareGreaterEqual(improvementRatio, tmpA)) { // High-res beneficial, commit buffered points
                            commitHighResPointsInOrder(&highResBuffer, highResCount);
                            resetHighResTracking(&highResCount, &inHighResMode, cumulativeCurvatureChange);
                            // Continue with current step size
                        } else { // High-res didn't help, abandon and continue from last good point with larger dx
                            abandonHighResMode(&highResCount, &inHighResMode);
                            realAdd(savedXBeforeHighres, savedDxBeforeHighres, x, ctxtGraphs);
                            realCopy(savedDxBeforeHighres, dx);
                            break :advance; // goto incrementX
                        }
                    }
                }

                realCopy(dx, prevDx);
                realCopy(newDx, dx);
            }
            // < End of skip and jump section

            // Add point to plot (skip if in high-res buffering mode or jumped back)
            // dx >= 0 ?
            if (!jumpedBack and !graphIsNegative(dx) and !inHighResMode) {
                AddtoDrawMx();
            }

            // Update state for next iteration
            if (count > 0) {
                realCopy(grad2, grad1);
            }
            realCopy(y01, y00); // Update y00 for improved discontinuity detection
            realCopy(y02, y01);
            realCopy(x, x01);

            if (discontinuityDetected != 0) {
                discontinuityDetected -= 1;
            }

            count += 1;
            if (count > 60) {
                break;
            }

            loop += 1;
            if (checkHalfSec()) {
                _ = progressHalfSecUpdate_Integer(timed, "Iter: ", loop, halfSec_clearZ, halfSec_clearT, halfSec_disp); // timed
            }

            if (exitKeyWaiting()) {
                _ = progressHalfSecUpdate_Integer(force + 1, "Interrupted Iter:", loop, halfSec_clearZ, halfSec_clearT, halfSec_disp);
                lastErrorCode = ERROR_SOLVER_ABORT;
                if (programRunStop == PGM_RUNNING) {
                    programRunStop = PGM_WAITING; // stop the outer program too, else it runs on and re-plots
                }
                plotAborted = true;
                break;
            }
        }

        // incrementX: x += STEP_OFFSET * dx
        convertDoubleToReal(STEP_OFFSET, tmpA, ctxtGraphs);
        realMultiply(tmpA, dx, tmpB, ctxtGraphs);
        realAdd(x, tmpB, x, ctxtGraphs);
    }

    if (inHighResMode and highResCount > 0) {
        abandonHighResMode(&highResCount, &inHighResMode);
    }

    if (!plotAborted) { // leave the interrupted stack intact; a completed plot clears it as before
        fillStackWithReal0();
    }

    // LOW_GRAPH_ACC: narrow to screen digits for the plot render, then restore.
    const s34 = ctxtReal34.digits;
    const s39 = ctxtReal39.digits;
    const s51 = ctxtReal51.digits;
    const s75 = ctxtReal75.digits;
    if (significantDigitsForEqnGraphs() <= 6) {
        ctxtReal34.digits = significantDigitsForScreen;
        ctxtReal39.digits = significantDigitsForScreen + 3;
    }

    const showGraph: bool = !plotAborted;
    if (showGraph) {
        if (!(calcMode == CM_PLOT_STAT or calcMode == CM_GRAPH)) { // !GRAPHMODE: change over hourglass to the left side
            clearScreenOld(true, !true, !true); // clrStatusBar, !clrRegisterLines, !clrSoftkeys
        }
        calcMode = CM_GRAPH;
        hourGlassIconEnabled = true; // clear the current portion of statusbar
        showHideHourGlass();
        refreshStatusBar();
        fnPlot(0);
    } else { // interrupted plot: stop dead on the PLT step, do not enter the graph view
        calcMode = CM_NORMAL;
        screenUpdatingMode = SCRUPD_AUTO;
        screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
    }

    ctxtReal34.digits = s34;
    ctxtReal39.digits = s39;
    ctxtReal51.digits = s51;
    ctxtReal75.digits = s75;
}

// ===========================================================================
// graph_stat
// ===========================================================================
pub export fn graph_stat(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    saveForUndo();
    _ = strcpy(&plotStatMx, "STATS");
    plotXYroute = true; // plotXYn: PLSTAT is the only route allowed

    if (statMxN() != 0) {
        lastPlotMode = PLOT_NOTHING;
        calcMode = CM_GRAPH;
        reDraw = true;

        if (!getSystemFlag(FLAG_PLINE) and !getSystemFlag(FLAG_PCROS) and !getSystemFlag(FLAG_PBOX) and !getSystemFlag(FLAG_PPLUS)) {
            fnPline(NOPARAM);
        }

        fillStackWithReal0();
        fnPlotSQ(0);
    } else {
        calcMode = CM_NORMAL;
        displayCalcErrorMessage(ERROR_NO_SUMMATION_DATA, ERR_REGISTER_LINE);
        moreInfoOnError("In function graph_stat:", "There is no statistical/plot data available!", null, null);
    }
}

// ===========================================================================
// COMPLEX SOLVER helpers
// ===========================================================================
fn checkRealZeroTol(a: *const real_t, tol: *const real_t) bool {
    return realIsZero(a) or realCompareAbsLessThan(a, tol);
}

fn checkComplexZeroTol(z: *const cplx_t, tol: *const real_t) bool {
    return checkRealZeroTol(&z.Real, tol) and checkRealZeroTol(&z.Imag, tol);
}

// Now provided by registerValueConversions (shared, real master); use that one.
extern fn convertComplexRegisterToRealIfZeroImag(regist: calcRegister_t) void;

fn divFunctionComplex(a: *const cplx_t, b: *const cplx_t, res: *cplx_t) void {
    if ((realIsZero(&a.Real) and realIsZero(&a.Imag)) or realIsNaN(&a.Real) or realIsNaN(&a.Imag) or realIsNaN(&b.Real) or realIsNaN(&b.Imag)) {
        realSetZero(&res.Real);
        realSetZero(&res.Imag);
        return;
    }
    if (realIsZero(&b.Real) and realIsZero(&b.Imag)) {
        stringToReal("1E30", &res.Real, ctxtSolver2);
        realSetZero(&res.Imag);
        return;
    }
    divComplexComplex(a, b, res, ctxtSolver2);
}

pub export fn check_osc(new: *real_t, old: *real_t, ii: *u8) callconv(.c) bool {
    if ((realGetSign(new) ^ realGetSign(old)) != 0) {
        ii.* = (ii.* << 1) + 1;
    } else {
        ii.* = ii.* << 1;
    }

    switch (ii.* & 0b00111111) {
        0b010101, 0b101010, 0b111111 => return true,
        else => {},
    }
    switch (ii.*) {
        0b01101101, 0b11011011, 0b10110110, 0b00100100, 0b01001001, 0b10010010, 0b11001100, 0b10011001, 0b00110011, 0b01100110 => return true,
        else => {},
    }
    return false;
}

// PC_BUILD console result dump (host sim and testSuite are PC_BUILD).
// Upstream prints REGISTER_IMAG34_DATA(REGISTER_X) whatever X holds. When the
// solver leaves a real in X that reads the sixteen bytes after the register's
// payload, which belong to the next pool allocation, and prints them as the
// imaginary part. A real X prints a zero imaginary part here instead; nothing
// but this console line reads the value.
fn printSolverResult(iterationCounter: c_int) void {
    if (comptime !is_dmcp_build) {
        var str: [200]u8 = undefined;
        _ = decQuadToString(reg34(REGISTER_X), &str);
        _ = printf("\n\n\x1b[1m%2u: %-36s ", @as(c_uint, significantDigits), @as([*c]const u8, &str));
        var zero_imag: real34_t = undefined;
        const imag: *const real34_t = if (getRegisterDataType(REGISTER_X) == dtComplex34) regImag34(REGISTER_X) else decQuadZero(&zero_imag);
        _ = decQuadToString(imag, &str);
        if (real34IsNegative(imag)) {
            _ = printf("- ix%-36s", @as([*c]const u8, &str) + 1);
        } else {
            _ = printf("+ ix%-36s", @as([*c]const u8, &str));
        }
        _ = printf(" (iter:%2i code:%i)\x1b[0m\n\n", iterationCounter, real34ToInt32(reg34(REGISTER_T)));
    }
}

fn printComplexToConsole(z: *const cplx_t, before: [*:0]const u8, after: [*:0]const u8) void {
    if (comptime !is_dmcp_build) {
        var str: [100]u8 = undefined;
        _ = decNumberToString(&z.Real, &str);
        _ = printf("%s%43s + ", before, @as([*c]const u8, &str));
        _ = decNumberToString(&z.Imag, &str);
        _ = printf("%43si %s", @as([*c]const u8, &str), after);
    }
}

// complexSolver's working values, one heap block of them.
const ComplexSolverWork = struct {
    f: real_t,
    tol: real_t,
    tolClose: real_t,
    oldMagnitudeY: real_t,
    magnitudeY: real_t,
    X0: cplx_t,
    X1: cplx_t,
    X2: cplx_t,
    X2N: cplx_t,
    dX: cplx_t,
    dXold: cplx_t,
    Y0: cplx_t,
    Y1: cplx_t,
    Y2: cplx_t,
    Y2N: cplx_t,
    dY: cplx_t,
    dYold: cplx_t,
    temp0: cplx_t,
    temp1: cplx_t,
    temp2: cplx_t,
    temp3: cplx_t,
};

fn copyComplex(from: *const cplx_t, to: *cplx_t) void {
    realCopy(&from.Real, &to.Real);
    realCopy(&from.Imag, &to.Imag);
}

// saves best solution to cpxSlvBestX and returns true if converging
fn execute_rpn_function_reals(from: *const cplx_t, to: *cplx_t, magnitude: *real_t) bool {
    if ((currentSolverStatus & SOLVER_STATUS_RPN_GRAPHER) != 0 and programRunStop == PGM_WAITING) { // stopped by R/S, EXIT or an engine inside the program: no further run
        lastErrorCode = ERROR_SOLVER_ABORT;
        realSetNaN(&to.Real);
        realSetNaN(&to.Imag);
        realSetNaN(magnitude);
        return false;
    }
    convertComplexToResultRegister(from, REGISTER_X);
    execute_rpn_function();
    setRoundingMode(RM_ENGINE); // a mode the function sets does not reach the engine
    _ = getRegisterAsComplex(REGISTER_Y, to);
    complexMagnitude(to, magnitude, ctxtSolver2);
    if (realCompareLessEqual(magnitude, &cpxSlvBestMagnitudeY)) {
        copyComplex(from, &cpxSlvBestX);
        if (runtime.realCompareLessThan(magnitude, &cpxSlvBestMagnitudeY)) {
            realCopy(magnitude, &cpxSlvBestMagnitudeY);
        }
        return true;
    }
    return false;
}

fn powCplxNat(base: *const cplx_t, exp: *const u8, res: *cplx_t) void {
    var tmp: cplx_t = undefined;
    copyComplex(base, &tmp);
    var i: u8 = 1;
    while (i < exp.*) : (i += 1) {
        mulComplexComplex(&tmp, base, &tmp, ctxtSolver2);
    }
    copyComplex(&tmp, res);
}

// ===========================================================================
// complexSolver (static) — input parameters in REGISTER_X / REGISTER_Y
// ===========================================================================
fn complexSolver() void {
    currentKeyCode = 255;
    if (graphVariabl1 <= 0 or @as(i32, graphVariabl1) > LAST_LABEL) {
        if (comptime !is_dmcp_build) {
            _ = printf("Error: No complex solver variable %u\n", @as(c_uint, @bitCast(@as(c_int, graphVariabl1))));
        }
        return;
    }

    calcMode = CM_NO_UNDO;

    runFunction(ITM_RAD);
    setSystemFlag(FLAG_CPXRES);
    var oscillationIterationCounter: i16 = 0;
    var oscillations: i16 = 0;
    var convergent: i16 = 0;
    var iterAfterBest: i16 = 0;
    var iterationCounter: c_int = 0;
    var checkNaN: bool = false;
    var Y2IsZero: bool = false;
    var Y2IsCloseToZero: bool = false;
    const dXdYIsZero: bool = false;
    osc = 0;
    DXR = 0;
    DYR = 0;
    DXI = 0;
    DYI = 0;
    var kicker: i16 = 1;
    var yPower: u8 = 1;

    // The working values come from the heap, not the frame: five reals at 60 bytes
    // and sixteen complex at 120 is 2220 bytes, and the frame stands for the whole
    // solve while every evaluation of the user formula runs below it. Upstream
    // measured the DM42 frame falling from 2320 bytes to 208. `defer` gives the
    // block back on every exit, which is what upstream's `goto freeWork` does for
    // each of its returns.
    //
    // The body reaches each value as a field of `work` rather than through a
    // pointer bound to it once, as upstream's names are. Zig 0.17.1's self-hosted
    // x86_64 backend, which compiles Debug builds on x86_64 Linux, miscomputes a
    // run of that many field pointers held live at once: it rebuilt one from a
    // register it had just reused, and the NaN test read past the block.
    const work = abi.allocWorkBlock(ComplexSolverWork) orelse {
        displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
        calcMode = CM_NORMAL;
        return;
    };
    defer abi.freeWorkBlock(work);

    // Initialize
    if (!getRegisterAsComplex(REGISTER_X, &work.X1) or !getRegisterAsComplex(REGISTER_Y, &work.X0)) {
        fnUndo(0);
        calcMode = CM_NORMAL;
        return;
    }
    copyComplex(&work.X0, &cpxSlvBestX);

    realCopy(consts.c5568(), &cpxSlvBestMagnitudeY);

    // if input parameters X0 and X1 are the same, add a random number to X0
    if (realCompareEqual(&work.X0.Real, &work.X1.Real) and realCompareEqual(&work.X0.Imag, &work.X1.Imag)) {
        if (comptime !is_dmcp_build) {
            _ = printf(">>> ADD 1 to second input parameter to prevent infinite result\n");
        }
        realAdd(&work.X1.Real, consts.c4856(), &work.X1.Real, ctxtSolver2);
    }

    realSetZero(&work.dXold.Real);
    realSetZero(&work.dXold.Imag);
    copyComplex(&work.dXold, &work.dYold);
    copyComplex(&work.dXold, &work.X2N);
    copyComplex(&work.dXold, &work.dX);
    // initial value for difference comparison must be larger than tolerance
    realCopy(consts.c4520(), &work.dX.Real);
    copyComplex(&work.dX, &work.dY);

    realCopy(consts.c4580(), &work.f); // factor ()

    // set tolerance from significantDigits and use higher precision in execute_rpn_function();
    const signDig: u16 = if (significantDigits != 0) significantDigits else 34;
    const tolDig: i32 = if (graphAccActive) significantDigitsForEqnGraphs() else signDig; // under a plot the contexts are narrowed, and the tolerance with them

    realSetOne(&work.tol);
    work.tol.exponent -= if (tolDig <= 4) 4 else (if (tolDig > 32) 32 else tolDig);
    realSetOne(&work.tolClose);
    work.tolClose.exponent -= if (tolDig <= 4) 3 else (if (tolDig > 27) 27 else tolDig - 1);
    fnSetSignificantDigits(34);

    _ = execute_rpn_function_reals(&work.X0, &work.Y0, &work.magnitudeY);
    _ = execute_rpn_function_reals(&work.X1, &work.Y1, &work.oldMagnitudeY);

    // check if an initial value is a solution
    if (checkRealZeroTol(&cpxSlvBestMagnitudeY, &work.tol)) {
        Y2IsZero = true;
    } else {
        subComplex(&work.Y1, &work.Y0, &work.temp1, ctxtSolver2); // dy=y1-y0
        // avoid equal Y as it causes double iterations
        if (checkComplexZeroTol(&work.temp1, &work.tol)) {
            realCopy(consts.c4508(), &work.temp0.Real);
            realSetZero(&work.temp0.Imag);
            addComplex(&work.X0, &work.temp0, &work.X0, ctxtSolver2);
            _ = execute_rpn_function_reals(&work.X0, &work.Y0, &work.magnitudeY);
            subComplex(&work.Y1, &work.Y0, &work.temp1, ctxtSolver2); // dy=y1-y0
        }
        subComplex(&work.X1, &work.X0, &work.temp0, ctxtSolver2); // dx=x1-x0
        divFunctionComplex(&work.temp0, &work.temp1, &work.temp0); // dx/dy
        mulComplexComplex(&work.temp0, &work.Y1, &work.temp0, ctxtSolver2); // deltaX = Y1 x dx/dy
        subComplex(&work.X1, &work.temp0, &work.X2, ctxtSolver2); // x2=x1-deltaX
        if (realIsZero(&work.X2.Imag)) {
            realMultiply(&work.X2.Real, consts.c4544(), &work.X2.Imag, ctxtSolver2);
        }
    }

    //###############################################################################################################
    //#################################################### Iteration start ##########################################
    while (iterationCounter < NUMBERITERATIONS and !checkNaN and !Y2IsZero and !dXdYIsZero) {
        if (lastErrorCode != 0) {
            if (comptime !is_dmcp_build) {
                _ = printf(">>> ERROR CODE INITIALLY NON-ZERO = %d <<<<<\n", @as(c_int, lastErrorCode));
            }
            break;
        }

        // Identify oscillations in real or imag: increment osc flag
        osc = @intFromBool(check_osc(&work.dY.Real, &work.dYold.Real, &DYR));
        osc = (osc << 1) + @as(i16, @intFromBool(check_osc(&work.dY.Imag, &work.dYold.Imag, &DYI)));
        osc = (osc << 1) + @as(i16, @intFromBool(check_osc(&work.dX.Real, &work.dXold.Real, &DXR)));
        osc = (osc << 1) + @as(i16, @intFromBool(check_osc(&work.dX.Imag, &work.dXold.Imag, &DXI)));

        // If osc flag is active, that is any delta polarity change, then increment oscillation count
        if (osc != 0 and (realGetExponent(&work.magnitudeY) - realGetExponent(&work.oldMagnitudeY) >= -2)) { // only increment if convergence is less than ca. 1 %, otherwise assume it is a damped oscillation
            oscillations += 1;
        } else {
            oscillations = @max(0, oscillations - 1);
        }

        // If converging, increment convergence counter
        if (runtime.realCompareLessThan(&work.magnitudeY, &work.oldMagnitudeY)) {
            convergent += 1;
        } else {
            if (Y2IsCloseToZero) {
                Y2IsZero = true; // if close to solution stop if converge strike is over
            } else {
                convergent = @max(-3, convergent - 2);
            }
        }
        realCopy(&work.magnitudeY, &work.oldMagnitudeY);

        if (!Y2IsZero) { // only do the convergence and oscillation checks if Y is not zero
            if (convergent > 6 and oscillations > 3) {
                convergent = 2;
                oscillations = 1;
            }

            if (((convergent <= -2 and kicker > @as(i16, yPower) * 3) or kicker > 8) and yPower < 5) {
                osc = 0;
                convergent = 0;
                oscillations = 0;
                kicker = 3;
                if (yPower > 1) {
                    _ = execute_rpn_function_reals(&work.X0, &work.Y0, &work.oldMagnitudeY);
                    _ = execute_rpn_function_reals(&work.X1, &work.Y1, &work.magnitudeY);
                }
                yPower += 2;
                powCplxNat(&work.Y0, &yPower, &work.Y0);
                powCplxNat(&work.Y1, &yPower, &work.Y1);
            }
            copyComplex(&work.X2, &work.temp0);
            // If increment is oscillating it is assumed that it is unstable and needs to have a complex starting value
            if (iterationCounter == 0 or ((oscillations >= 2) and (oscillationIterationCounter > 10) // prime - 1 to not sync with oscillation
            and (convergent <= 2))) {
                oscillationIterationCounter = 0;
                oscillations = 0;
                convergent = 0;
                // 2^kicker by exact doubling. kicker is a small integer, so the powers
                // of two are exact either way and libm's pow stays out of the link.
                var p2: f64 = 1.0;
                {
                    var k2 = kicker;
                    while (k2 > 0) : (k2 -= 1) p2 *= 2.0;
                    while (k2 < 0) : (k2 += 1) p2 *= 0.5;
                }
                const kick: f64 = 0.8123 * @as(f64, @floatFromInt(kicker)) * @as(f64, @floatFromInt(kicker)) * p2;
                convertDoubleToReal(if (@rem(kicker, 2) != 0) -kick else kick, &work.temp1.Real, ctxtSolver2);
                convertDoubleToReal(kick, &work.temp1.Imag, ctxtSolver2);
                addComplex(&work.temp1, &work.X0, &work.X2, ctxtSolver2);
                if (comptime !is_dmcp_build) {
                    _ = printf("------- Kick #%d, iter:%u ", @as(c_int, kicker), @as(c_uint, @intCast(iterationCounter)));
                    printComplexToConsole(&work.temp1, "added: ", "\n");
                }
                kicker += 1;
            }
        }

        //@@@@@@@@@@@@@@@@@ CALCULATE NEW Y2, AND PLAUSIBILITY @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
        // if same as cpxSlvBestX we probably hit the precision limit for this equation?
        subComplex(&cpxSlvBestX, &work.X2, &work.temp1, ctxtSolver2);
        complexMagnitude(&work.temp1, &work.temp1.Real, ctxtSolver2);
        Y2IsCloseToZero = Y2IsCloseToZero or (runtime.realCompareLessThan(&cpxSlvBestMagnitudeY, consts.c4508()) and realIsZero(&work.temp1.Real) and realIsZero(&work.temp1.Imag));

        iterAfterBest = if (execute_rpn_function_reals(&work.X2, &work.Y2N, &work.magnitudeY)) 0 else iterAfterBest + 1;
        powCplxNat(&work.Y2N, &yPower, &work.Y2);
        if (realIsInfinite(&work.Y2.Real) or realIsInfinite(&work.Y2.Imag)) {
            // Revert kick
            if (comptime !is_dmcp_build) {
                _ = printf("----- Inf.Y iter:%u  revert kick", @as(c_uint, @intCast(iterationCounter)));
            }
            copyComplex(&work.temp0, &work.X2);
            _ = execute_rpn_function_reals(&work.X2, &work.Y2N, &work.magnitudeY);
            powCplxNat(&work.Y2N, &yPower, &work.Y2);
            kicker -= 2;
        }

        // check if an acceptable solution is found
        Y2IsZero = Y2IsZero or checkRealZeroTol(&work.magnitudeY, &work.tol);
        checkNaN = checkNaN or realIsNaN(&work.X2.Real) or realIsNaN(&work.X2.Imag) or
            realIsNaN(&work.Y2N.Real) or realIsNaN(&work.Y2N.Imag);
        Y2IsCloseToZero = Y2IsCloseToZero or checkRealZeroTol(&work.magnitudeY, &work.tolClose);

        //*************** DETERMINE DX and DY, to calculate the slope (or the inverse of the slope in this case) *******************
        copyComplex(&work.dX, &work.dXold); // store old DELTA values, for oscillation check
        copyComplex(&work.dY, &work.dYold); // store old DELTA values, for oscillation check

        // ---------- Modified 3 point Secant ------------
        if ((iterationCounter == 0) or (!Y2IsZero and !dXdYIsZero and !checkNaN)) {
            subComplex(&work.Y2, &work.Y1, &work.dY, ctxtSolver2); // Y2-Y1 = dY
            subComplex(&work.X2, &work.X1, &work.dX, ctxtSolver2); // X2-X1 = dX
            divFunctionComplex(&work.dY, &work.dX, &work.temp0); // dY/dX = temp0

            subComplex(&work.Y2, &work.Y0, &work.temp3, ctxtSolver2);

            mulComplexComplex(&work.temp0, &work.temp3, &work.temp3, ctxtSolver2);

            subComplex(&work.Y0, &work.Y1, &work.temp1, ctxtSolver2);
            subComplex(&work.X0, &work.X1, &work.temp2, ctxtSolver2);
            divFunctionComplex(&work.temp1, &work.temp2, &work.temp1);

            subComplex(&work.temp0, &work.temp1, &work.temp1, ctxtSolver2);
            mulComplexComplex(&work.temp1, &work.Y2, &work.temp1, ctxtSolver2);
            subComplex(&work.temp3, &work.temp1, &work.temp1, ctxtSolver2);

            subComplex(&work.Y2, &work.Y0, &work.X2N, ctxtSolver2);
            // get the 1/slope
            divFunctionComplex(&work.X2N, &work.temp1, &work.X2N);
            mulComplexComplex(&work.X2N, &work.Y1, &work.X2N, ctxtSolver2); // increment to x is: y1 . DX/DY
            // if converges slow without oscillating then accelerate.
            if (convergent > 10) {
                convertDoubleToReal(1.0 + @as(f64, @floatFromInt(convergent)) * 0.1, &work.f, ctxtSolver2); // factor ()
                realCopy(&work.f, &work.temp3.Real);
                realSetZero(&work.temp3.Imag);
                mulComplexComplex(&work.X2N, &work.temp3, &work.X2N, ctxtSolver2); // increment to x is: y1 . DX/DY
            }

            subComplex(&work.X1, &work.X2N, &work.X2N, ctxtSolver2); // subtract as per Newton, x1 - f/f' store temporarily to new x2n
        }

        //#############################################

        copyComplex(&work.Y1, &work.Y0); // old y1 copied to y0
        copyComplex(&work.X1, &work.X0); // old x1 copied to x0
        copyComplex(&work.Y2, &work.Y1); // old y2 copied to y1
        copyComplex(&work.X2, &work.X1); // old x2 copied to x1
        copyComplex(&work.X2N, &work.X2); // new x2

        iterationCounter += 1;
        oscillationIterationCounter += 1;

        if (checkHalfSec()) {
            if (progressHalfSecUpdate_Integer(timed, "Iter: ", iterationCounter, halfSec_clearZ, halfSec_clearT, halfSec_disp)) { // timed
                sumprod.showProgressReal(&work.X1, !realIsZero(&work.X1.Imag));
            }
        }

        if (exitKeyWaiting()) {
            _ = showString("key Waiting ...", &standardFont, 20, 40, vmNormal, false, false);
            _ = progressHalfSecUpdate_Integer(force + 1, "Interrupted Iter:", iterationCounter, halfSec_clearZ, halfSec_clearT, halfSec_disp);
            lastErrorCode = ERROR_SOLVER_ABORT;
            if (programRunStop == PGM_RUNNING or (currentSolverStatus & SOLVER_STATUS_RPN_GRAPHER) != 0) {
                programRunStop = PGM_WAITING; // halt the outer program too, as every other abort point does
            }
            calcMode = CM_NORMAL;
            screenUpdatingMode = SCRUPD_AUTO;
            screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
            break;
        }

        // ENABLE_COMPLEXSOLVER_FILE_OUTPUT == 1 block: compile-time dead.
    } // Iteration end

    refreshScreen(200);

    checkNaN = checkNaN or
        realIsNaN(&work.X1.Real) or realIsNaN(&work.X1.Imag) or
        realIsNaN(&work.X2.Real) or realIsNaN(&work.X2.Imag);

    var conjugates: bool = false;
    // Test if zeroed complex parts is better
    copyComplex(&cpxSlvBestX, &work.temp0);
    if (checkRealZeroTol(&work.temp0.Real, &work.tolClose)) {
        realSetZero(&work.temp0.Real);
        _ = execute_rpn_function_reals(&work.temp0, &work.temp1, &work.magnitudeY);
    }
    copyComplex(&cpxSlvBestX, &work.temp0);
    if (checkRealZeroTol(&work.temp0.Imag, &work.tolClose)) {
        realSetZero(&work.temp0.Imag);
        _ = execute_rpn_function_reals(&work.temp0, &work.temp1, &work.magnitudeY);
    } else { // consider conjugates if X not close to Real
        realChangeSign(&work.temp0.Imag);
        _ = execute_rpn_function_reals(&work.temp0, &work.temp1, &work.magnitudeY);
        conjugates = checkRealZeroTol(&work.magnitudeY, &work.tolClose);
    }

    const FLAG_FRACTN: bool = getSystemFlag(FLAG_FRACT);
    clearSystemFlag(FLAG_FRACT_U);

    fnSetSignificantDigits(signDig);
    // reset stack and lift to reasonable height
    fnUndo(0);
    liftStack();
    setSystemFlag(FLAG_ASLIFT);
    liftStack();

    if (!Y2IsZero) {
        temporaryInformation = TI_SOLVER_FAILED;
        const namesItself = lastErrorCode == ERROR_SYNTAX_ERROR_IN_EQUATION or lastErrorCode == ERROR_SOLVER_ABORT or lastErrorCode == ERROR_NESTING_TOO_DEEP;
        displayCalcErrorMessage(if (namesItself) lastErrorCode else ERROR_NO_ROOT_FOUND, ERR_REGISTER_LINE);
        convertDoubleToReal34Register(SOLVER_RESULT_OTHER_FAILURE, REGISTER_T);
    } else {
        temporaryInformation = TI_SOLVER_VARIABLE_RESULT;
        lastErrorCode = ERROR_NONE;
        convertDoubleToReal34Register(if (conjugates) SOLVER_RESULT_CONJUGATES else SOLVER_RESULT_NORMAL, REGISTER_T);
    }

    setRoundingMode(cpxSlvUserRoundingMode); // the results are rounded once, by RM
    convertRealToResultRegister(&cpxSlvBestMagnitudeY, REGISTER_Z, amNone);
    convertComplexToResultRegister(&work.X1, REGISTER_Y);
    convertComplexRegisterToRealIfZeroImag(REGISTER_Y);
    convertComplexToResultRegister(&cpxSlvBestX, REGISTER_X);
    convertComplexRegisterToRealIfZeroImag(REGISTER_X);
    copySourceRegisterToDestRegister(REGISTER_X, graphVariabl1);

    printSolverResult(iterationCounter);

    if (FLAG_FRACTN) {
        setSystemFlag(FLAG_FRACT_U);
    }

    calcMode = CM_NORMAL;
    SAVED_SIGMA_lastAddRem = SIGMA_NONE; // prevent undo of last stats add action. REMOVE when STATS are not used anymore
    return;
}

// ===========================================================================
// fnComplexSolver
// ===========================================================================
pub export fn fnComplexSolver() callconv(.c) void {
    printStatus(1, errorMessageOf(COMPLEX_SOLVER), force);
    thereIsSomethingToUndo = false; // this solve is the engine that runs, and takes its image here
    saveForUndo();
    // VERBOSE_SOLVER00/0 pre-conditioning block: never defined.
    const savedAngularMode = currentAngularMode; // complexSolver sets RAD
    cpxSlvUserRoundingMode = roundingMode;
    setRoundingMode(RM_ENGINE); // the iteration takes no mode from RM
    complexSolver();
    setRoundingMode(cpxSlvUserRoundingMode);
    currentAngularMode = savedAngularMode;
}

// ===========================================================================
// fnCSolve
// ===========================================================================

// graph.c compiles CSOLVE only under OPTION_CSOLVE.
comptime {
    if (runtime.option_csolve) {
        @export(&fnCSolve, .{ .name = "fnCSolve" });
    }
}

/// The statics of the complex solver, saved for a CSOLVE one level out.
const ComplexSolverStatics = struct {
    calcMode: u8,
    bestX: cplx_t,
    bestMagnitudeY: real_t,
    userRoundingMode: u8,
    osc: i16,
    DXR: u8,
    DYR: u8,
    DXI: u8,
    DYI: u8,
    outerImage: ?*runtime.undoImage_t,
};

/// CSOLVE: as SOLVE, for a complex root. A label opens the MVAR menu of the program.
/// A variable is solved for in the program selected with PGMSLV, never in the
/// formula, from the two guesses in Y and X. The angular mode is the same after the
/// solve as before. The complex solver keeps its best root, the rounding mode of the
/// user and the signs of the last steps in static variables; where engines can nest
/// they are saved here for a CSOLVE one level out. calcMode is CM_NO_UNDO only while
/// the complex solver runs.
fn fnCSolve(labelOrVariable: u16) linksection(runtime.code_section) callconv(.c) void {
    currentSolverStatus &= ~SOLVER_STATUS_USES_FORMULA;
    if (solve_owned.solverOperandIsVariable(labelOrVariable, runtime.SOLVER_STATUS_INTERACTIVE | runtime.SOLVER_STATUS_COMPLEX)) {
        if (solve_owned.engineNestingRefused(false)) {
            return;
        }
        const enginesNest = runtime.MAX_ENGINE_NESTING_DEPTH > 1;
        const savedSolverStatus = currentSolverStatus;
        const savedGraphVariable = graphVariabl1;
        const saved: if (enginesNest) ComplexSolverStatics else void = if (enginesNest) .{
            .calcMode = calcMode,
            .bestX = cpxSlvBestX,
            .bestMagnitudeY = cpxSlvBestMagnitudeY,
            .userRoundingMode = cpxSlvUserRoundingMode,
            .osc = osc,
            .DXR = DXR,
            .DYR = DYR,
            .DXI = DXI,
            .DYI = DYI,
            .outerImage = runtime.keepUndoImage(),
        };

        lastErrorCode = ERROR_NONE; // the error of an earlier command is not an error of the first sample
        currentSolverVariable = labelOrVariable;
        graphVariabl1 = @bitCast(labelOrVariable);
        currentSolverStatus |= SOLVER_STATUS_RPN_GRAPHER;
        if (programRunStop == PGM_WAITING) { // a program halted earlier is not a stop of this solve
            programRunStop = PGM_STOPPED;
        }
        const wasInting = solve_owned.enterSolver();
        fnComplexSolver();
        solve_owned.leaveSolver(wasInting);
        if (enginesNest) {
            cpxSlvBestX = saved.bestX;
            cpxSlvBestMagnitudeY = saved.bestMagnitudeY;
            cpxSlvUserRoundingMode = saved.userRoundingMode;
            osc = saved.osc;
            DXR = saved.DXR;
            DYR = saved.DYR;
            DXI = saved.DXI;
            DYI = saved.DYI;
            runtime.restoreUndoImage(saved.outerImage);
            if (engineNestingDepth > 0) { // the plot or the CSOLVE around this solve keeps its mode
                calcMode = saved.calcMode;
            }
        }
        graphVariabl1 = savedGraphVariable;
        currentSolverStatus = savedSolverStatus;
    } else {
        adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);
    }
}

// ===========================================================================
// fnEqSolvGraph
// ===========================================================================
pub export fn fnEqSolvGraph(func: u16) callconv(.c) void {
    // OPTION_GRAPHICS is always on for z47 builds.
    // Ahead of the switch below, which reallocates the reserved UX/LX registers and reassigns
    // graphVariabl1. fnMvarPlot refuses a programmed PLTf earlier; this covers the menu entries.
    // Where one engine runs at a time, this covers the solve items too.
    if ((runtime.MAX_ENGINE_NESTING_DEPTH == 1 or func == EQ_PLOT or func == EQ_PLOT_LU) and solve_owned.engineNestingRefused(true)) {
        return;
    }

    // No equation defined: error out before any stack or reserved-variable writes;
    // running these items without a formula crashed in parseEquation (NULL allFormulae).
    // A program plot has no formula by design (execute_rpn_function runs its program), so exempt it from the guard when the func is a plot func, RPN_GRAPHER is set,
    // and currentSolverVariable is valid. The valid variable keeps this clear of the parseEquation fallback below, so its NULL deref stays unreachable,
    // and the func check keeps the guard live for the solve items.
    const rpnProgramPlot: bool = (func == EQ_PLOT or func == EQ_PLOT_LU) and
        (currentSolverStatus & SOLVER_STATUS_RPN_GRAPHER) != 0 and
        currentSolverVariable >= FIRST_NAMED_VARIABLE and
        currentSolverVariable <= LAST_NAMED_VARIABLE;
    if (!rpnProgramPlot and (currentFormula >= numberOfFormulae or allFormulae[currentFormula].pointerToFormulaData == C47_NULL)) {
        calcMode = CM_NORMAL;
        displayCalcErrorMessage(ERROR_NO_EQUATION_DEFINED, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnEqSolvGraph:", "no equation defined", null, null);
        return;
    }
    hourGlassIconEnabled = true;
    showHideHourGlass();
    rom.lcd_refresh();

    var x: real_t = undefined;
    var y: real_t = undefined;

    switch (func) {
        EQ_CPXSOLVE_LU, EQ_REALSOLVE_LU => {
            if (getRegisterAsReal(RESERVED_VARIABLE_LEST, &y) and getRegisterAsReal(RESERVED_VARIABLE_UEST, &x)) {
                liftStack();
                setSystemFlag(FLAG_ASLIFT);
                _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNoneU);
                liftStack();
                _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNoneU);
                realToReal34(&x, reg34(REGISTER_X));
                realToReal34(&y, reg34(REGISTER_Y));
                solverEstimatesUsed = true;
            }
        },
        EQ_CPXSOLVE, EQ_REALSOLVE => {
            if (getRegisterAsReal(REGISTER_X, &x) and getRegisterAsReal(REGISTER_Y, &y)) {
                _ = reallocateRegister(RESERVED_VARIABLE_UEST, dtReal34, 0, amNoneU);
                _ = reallocateRegister(RESERVED_VARIABLE_LEST, dtReal34, 0, amNoneU);
                realToReal34(&x, reg34(RESERVED_VARIABLE_UEST));
                realToReal34(&y, reg34(RESERVED_VARIABLE_LEST));
                solverEstimatesUsed = false;
            }
        },
        EQ_PLOT_LU => { // uses limits
            if (getRegisterAsReal(RESERVED_VARIABLE_LX, &y) and getRegisterAsReal(RESERVED_VARIABLE_UX, &x)) {
                liftStack();
                setSystemFlag(FLAG_ASLIFT);
                _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNoneU);
                liftStack();
                _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNoneU);
                realToReal34(&x, reg34(REGISTER_X));
                realToReal34(&y, reg34(REGISTER_Y));
            }
        },
        EQ_PLOT => { // uses X, Y
            if (getRegisterAsReal(REGISTER_X, &x) and getRegisterAsReal(REGISTER_Y, &y)) {
                if (realIsSpecial(&x) or realIsSpecial(&y) or realCompareEqual(&x, &y)) {
                    // Screen the raw incoming range: keep the old UX/LX and error.
                    // Leave the graph screen so the error line renders, as
                    // graph_stat and fnPlotStat do.
                    calcMode = CM_NORMAL;
                    displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
                    moreInfoOnError("In function fnEqSolvGraph:", "plot range limits must be finite and distinct", null, null);
                    return;
                }
                _ = reallocateRegister(RESERVED_VARIABLE_UX, dtReal34, 0, amNoneU);
                _ = reallocateRegister(RESERVED_VARIABLE_LX, dtReal34, 0, amNoneU);
                realToReal34(&x, reg34(RESERVED_VARIABLE_UX));
                realToReal34(&y, reg34(RESERVED_VARIABLE_LX));
            }
        },
        else => {
            return;
        },
    }

    if (!(currentSolverVariable >= FIRST_NAMED_VARIABLE and currentSolverVariable <= LAST_NAMED_VARIABLE)) {
        // No plot variable assigned (e.g. a programmed Draw after X.SWAP loaded a
        // fresh formula): auto-assign the sole variable like the interactive MVAR
        // menu does; a formula with several variables still errors below.
        equation.parseEquation(currentFormula, EQUATION_PARSER_MVAR, aimBuffer, tmpString);
        if (tmpString[0] != 0 and getNthString(tmpString, 1)[0] == 0) {
            currentSolverVariable = @bitCast(findOrAllocateNamedVariable(tmpString));
        }
    }

    graphVariabl1 = @bitCast(currentSolverVariable);
    if (graphVariabl1 >= FIRST_NAMED_VARIABLE and graphVariabl1 <= LAST_NAMED_VARIABLE) {
        // VERBOSE diagnostic only.
    } else {
        // Leave the graph screen so the error line renders.
        calcMode = CM_NORMAL;
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        var buffer: [48]u8 = undefined;
        // C passes a calcRegister_t to "%u", so a negative variable number
        // prints as the unsigned reinterpretation of the promoted int.
        const message = runtime.bufPrintZ(&buffer, "unexpected parameter {d}", .{@as(c_uint, @bitCast(@as(c_int, graphVariabl1)))}) catch "unexpected parameter";
        moreInfoOnError("In function fnEqSolvGraph:", message, null, null);
        return;
    }

    // initialize x
    currentSolverStatus &= ~SOLVER_STATUS_READY_TO_EXECUTE;

    switch (func) {
        EQ_REALSOLVE_LU, EQ_REALSOLVE => {
            if (currentSolverVariable >= FIRST_NAMED_VARIABLE) {
                solve_owned.fnSolve(currentSolverVariable);
            }
        },

        EQ_CPXSOLVE_LU, EQ_CPXSOLVE => {
            fnComplexSolver();
        },

        EQ_PLOT_LU, EQ_PLOT => {
            //      PLOT_ZMY = 0; removed default zeroing of the zoom factor in eqn
            var loX: real_t = undefined;
            var hiX: real_t = undefined;
            const rangeOK = getRegisterAsReal(REGISTER_X, &hiX) and getRegisterAsReal(REGISTER_Y, &loX);

            // fnClDrawMx deletes DrwMX, and deleting a named variable shifts every
            // higher-indexed slot down by one -- so a plot variable allocated above
            // DrwMX (e.g. a programmed `PLTf 'x'`) has its cached register go stale.
            // Snapshot the plot variable's name first, then re-resolve it by name
            // after the delete so the sampler stores into the right register.
            var plotVarName: [16]u8 = undefined;
            plotVarName[0] = 0; // empty-name sentinel; filled below when a plot variable is set
            const named_end: u16 = @as(u16, @intCast(FIRST_NAMED_VARIABLE)) + numberOfNamedVariables;
            if (currentSolverVariable >= FIRST_NAMED_VARIABLE and currentSolverVariable < named_end) {
                if (allNamedVariables) |vars| {
                    const stored = &vars[@intCast(currentSolverVariable - FIRST_NAMED_VARIABLE)].variableName;
                    const len = @min(stored[0], plotVarName.len - 1);
                    @memcpy(plotVarName[0..len], stored[1..][0..len]);
                    plotVarName[len] = 0;
                }
            }

            fnClDrawMx(5);
            _ = strcpy(&plotStatMx, "DrwMX");

            if (plotVarName[0] != 0) {
                const reResolved = findNamedVariable(&plotVarName);
                if (reResolved != INVALID_VARIABLE) {
                    currentSolverVariable = @bitCast(reResolved);
                    graphVariabl1 = reResolved;
                }
            }

            if (rangeOK and !realCompareEqual(&hiX, &loX)) { // pre-condition the plotter: x_min = Y, x_max = X; graphRangeGuard swaps them if X < Y
                realCopy(&loX, x_min);
                realCopy(&hiX, x_max);
            }
            graphRangeGuard(x_min, x_max); // swap reversed limits; widen spans too small to plot at working precision

            engineNestingDepth += 1; // one engine level for the whole sweep
            plotEngineActive += 1;
            // Draw on an equation plots its left hand side, or with GRFRHS its right
            // hand side; an expression has no = and plots unchanged.
            eqnDrawRhsOnly = getSystemFlag(FLAG_GRFRHS);
            eqnDrawLhsOnly = !eqnDrawRhsOnly;
            graph_eqn(noInitDrwMx);
            eqnDrawRhsOnly = false;
            eqnDrawLhsOnly = false;
            plotEngineActive -= 1;
            engineNestingDepth -= 1;

            if (!getSystemFlag(FLAG_PCROS) and !getSystemFlag(FLAG_PBOX) and !getSystemFlag(FLAG_PPLUS)) {
                setSystemFlag(FLAG_PLINE_U);
            }

            reDraw = true;
            screenUpdatingMode = SCRUPD_AUTO;
            screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
            refreshScreen(239);
            if (programRunStop == PGM_RUNNING or programRunStop == PGM_PAUSED) {
                // The refresh above dropped a running program back to CM_NORMAL, so
                // a following programmed SNAP would capture the register display
                // instead of the plot. Re-arm the graph so the SNAP re-renders it.
                calcMode = CM_GRAPH;
                reDraw = true;
            }
        },
        else => {},
    }
}

// ===========================================================================
// fnPlotf
// ===========================================================================
pub export fn fnPlotf(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnEqSolvGraph(EQ_PLOT); // picks up X1 X2 from the stack
    if (lastErrorCode == ERROR_NONE) {
        // On a rejected range CM_NORMAL is already set; skip fnPlotSQ so it does
        // not force CM_GRAPH back and hide the error.
        fnPlotSQ(NOPARAM);
    }
}
