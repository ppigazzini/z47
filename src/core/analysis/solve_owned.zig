// SPDX-License-Identifier: GPL-3.0-only
const consts = abi.constants;
//
// Zig owner for src/c47/solver/solve.c: the central generic equation solver
// (Brent, plus the Newton method OPTION_TVM_NEWTON adds; a build without that
// option runs the brent-only solver).
// Transitively COVERED via tvm.txt / validate_tvm (solver() is exercised by the
// TVM application). Faithful line-by-line translation preserving the exact order
// of every real_t / real34_t operation.
//
// Exports the real-name public symbols referenced cross-file: solver (C int;
// tvm/sumprod/integrate extern it), fnSolve, fnSolveVar. fnPgmSlv is NOT defined
// here (solve.zig's dispatcher owns it; the renamed z47_solver_fnPgmSlv is dead).
// The static helpers (_executeSolver, _executeSolverReal, _linearInterpolation,
// _inverseQuadraticInterpolation, _showProgress) stay private; execSolverProgram,
// the stacked program run _executeSolver shares with graph.c's RPN grapher, is pub.
//
// Every PC_BUILD printf in solve.c also needs SOLVERDEBUG or SOLVERDEBUG2, which
// the file #undefs on every build, so none is ported. _showProgress paints the
// bracket panel through the shared progress-panel owner.
// The EXTRA_INFO_ON_CALC_ERROR hints are called unconditionally, with the C's
// text and arguments; moreInfoOnError itself is the no-op on the builds where
// the macro is 0 (firmware and testSuite).
// ctxtSolver/ctxtSolverHi == ctxtReal39; solverTvmTol=34, solverTvmZer=35.

const runtime = @import("solve_runtime.zig");
const progress_panel = @import("progress_panel.zig");
const differentiate = @import("differentiate.zig");
const solve_build_options = @import("solve_build_options");
const dmcp_build: bool = solve_build_options.is_dmcp_build;
const old_hw: bool = solve_build_options.is_old_hw;
const option_tvm_newton: bool = runtime.option_tvm_newton;

// DECNUMDIGITS=75, DECDPUN=3 => DECNUMUNITS=ceil(75/3)=25; decNumberUnit=u16.
const abi = @import("abi"); // shared ABI bindings
const equation = @import("equation.zig");
const solve = @import("solve.zig");
const tvm = @import("tvm.zig");
const real_t = abi.Real;
const real34_t = abi.Real34;
const realContext_t = abi.RealContext;

const calcRegister_t = runtime.calcRegister_t;
const bool_t = bool;

// ---------------------------------------------------------------------------
// defines.h values (verified)
// ---------------------------------------------------------------------------
const FIRST_LABEL: u16 = 2200; // INVALID_VARIABLE=2199 precedes FIRST_LABEL; the //2044 C comment is stale
const LAST_LABEL: u16 = 6999;
const INVALID_VARIABLE: u16 = 2199;
const FIRST_NAMED_VARIABLE: u16 = 256;
const LAST_NAMED_VARIABLE: u16 = 1999;

const REGISTER_X: calcRegister_t = 100;
const REGISTER_Y: calcRegister_t = 101;
const REGISTER_Z: calcRegister_t = 102;
const REGISTER_T: calcRegister_t = 103;
const REGISTER_K: calcRegister_t = 111;
const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;
const NIM_REGISTER_LINE: calcRegister_t = REGISTER_X;

const RESERVED_VARIABLE_FV: u16 = 2034;
const RESERVED_VARIABLE_IPONA: u16 = 2035;
const RESERVED_VARIABLE_NPPER: u16 = 2036;
const RESERVED_VARIABLE_PMT: u16 = 2038;
const RESERVED_VARIABLE_PV: u16 = 2039;
const RESERVED_VARIABLE_PPERONA: calcRegister_t = 2037;
const RESERVED_VARIABLE_CPERONA: calcRegister_t = 2043;
const FIRST_RESERVED_VARIABLE: u16 = 2000; // = LAST_NAMED_VARIABLE(1999)+1; 2029 was RESERVED_VARIABLE_SPARE4

const ERROR_NONE: u8 = 0;
const ERROR_OVERFLOW_PLUS_INF: u8 = 4;
const ERROR_OVERFLOW_MINUS_INF: u8 = 5;
const ERROR_LABEL_NOT_FOUND: u8 = 6;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;
const ERROR_NO_ROOT_FOUND: u8 = 20;
const ERROR_LARGE_DELTA_AND_OPPOSITE_SIGN: u8 = 41;
const ERROR_SOLVER_REACHED_LOCAL_EXTREMUM: u8 = 42;
const ERROR_INITIAL_GUESS_OUT_OF_DOMAIN: u8 = 43;
const ERROR_SYNTAX_ERROR_IN_EQUATION: u8 = 45;
const ERROR_FUNCTION_VALUES_LOOK_CONSTANT: u8 = 44;
const ERROR_NO_PROGRAM_SPECIFIED: u8 = 54;
const ERROR_SOLVER_ABORT: u8 = 60;
const ERROR_RAM_FULL: u8 = 11;

// Total PLOT, INT and SOLVE engines that may run at once, in any combination, counted by
// engineNestingDepth (defines.h): OLD_HW (DM42) 1, NEW_HW (DM42n/DMCP5) 3, host 4.
// The DM42's measured stack use leaves it the least room.
const MAX_ENGINE_NESTING_DEPTH: u16 = if (dmcp_build and old_hw) 1 else if (dmcp_build) 3 else 4;
// Whether INT or SOLVE may run inside a plot: 0 (false) on OLD_HW, 1 (true) otherwise.
const PLOT_NESTING_ALLOWED: bool = !(dmcp_build and old_hw);
const PGM_WAITING: u8 = 2;

const FLAG_ASLIFT: u32 = 0xc023;
const FLAG_INTING: u32 = 0xc025;
const FLAG_SOLVING: u32 = 0xc026;

const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtString: u32 = 5;
const amNone: u32 = 5;
const NOPARAM: u16 = 9876;

const SOLVER_STATUS_READY_TO_EXECUTE: u16 = 0x0001;
const SOLVER_STATUS_INTERACTIVE: u16 = 0x0002;
const SOLVER_STATUS_EQUATION_MODE: u16 = 0x200c;
const SOLVER_STATUS_EQUATION_1ST_DERIVATIVE: u16 = 0x0008;
const SOLVER_STATUS_EQUATION_2ND_DERIVATIVE: u16 = 0x000C;
const SOLVER_STATUS_USES_FORMULA: u16 = 0x0100;
const SOLVER_STATUS_TVM_APPLICATION: u16 = 0x1000;
const SOLVER_STATUS_RPN_GRAPHER: u16 = 0x4000;

const SOLVER_RESULT_NORMAL: c_int = 0;
const SOLVER_RESULT_SIGN_REVERSAL: c_int = 1;
const SOLVER_RESULT_EXTREMUM: c_int = 2;
const SOLVER_RESULT_BAD_GUESS: c_int = 3;
const SOLVER_RESULT_CONSTANT: c_int = 4;
const SOLVER_RESULT_OTHER_FAILURE: c_int = 5;
const SOLVER_RESULT_ABORTED: c_int = 6;

const TI_SOLVER_VARIABLE: u8 = 51;
const TI_DERIV_STEP: u8 = 145;
const CMP_NAME: i32 = 3;
const STD_delta_SUB_d: [*:0]const u8 = "\x83\xb4\xa4\x9f"; // STD_delta STD_SUB_d, the derivative's step variable
const TI_SOLVER_FAILED: u8 = 52;
const TI_SOLVER_VARIABLE_RESULT: u8 = 110;

const ITM_STO: i16 = 44;
const ITM_SOLVE: i16 = 1608;
const ITM_PLTf: i16 = 2734;

const REAL_SOLVER: u8 = 106; // status-message code passed to errorMessageOf

const SCRUPD_MANUAL_MENU: u8 = 0x04;

const force: u8 = 1;
const timed: u8 = 0;
const halfSec_clearZ: bool = true;
const halfSec_clearT: bool = true;
const halfSec_disp: bool = true;

// solverTvmTol/solverTvmZer from solve.c (#define)
const solverTvmTol: i32 = 34;
const solverTvmZer: i32 = solverTvmTol + 1;

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------
extern var lastErrorCode: u8;
extern var roundingMode: u8;
extern var varMenu42: bool; // c47.c globals (42S MVAR alpha-register routing)
extern var alphaRegister: u16;
extern var temporaryInformation: u8;
extern var programRunStop: u8;
extern var currentKeyCode: u8;
extern var dynamicMenuItem: i16;
extern var currentSolverNestingDepth: u16;
extern var engineNestingDepth: u16;
extern var plotEngineActive: u16;
extern var engineNestingWasRefused: bool;
extern var thereIsSomethingToUndo: bool;
extern var currentSolverStatus: u16;
extern var currentSolverProgram: u16;
extern var currentSolverVariable: u16;
extern var currentMvarLabel: u16;
extern var currentFormula: u16;
extern var numberOfLabels: u16;
extern var significantDigits: u8;
// Set and cleared with the graph accuracy reduction in execute_rpn_function_graphAcc.
extern var graphAccActive: bool;

// defines.h: significantDigits == 0 ? 12 : significantDigits.
fn significantDigitsForEqnGraphs() i32 {
    return if (significantDigits == 0) 12 else significantDigits;
}
extern var screenUpdatingMode: u8;
extern var entryStatus: u8;
extern var errorMessage: [*c]u8;
extern var tmpString: [*c]align(4) u8;

extern var ctxtReal4: realContext_t;
extern var ctxtReal34: realContext_t;
extern var ctxtReal39: realContext_t;

// Context aliases (solve.c #define ctxtSolver ctxtReal39, ctxtSolverHi ctxtReal39)
fn ctxtSolver() *realContext_t {
    return &ctxtReal39;
}
fn ctxtSolverHi() *realContext_t {
    return &ctxtReal39;
}

// Upstream keeps the error messages in a static pool reached through this
// accessor (error.c), with no array symbol; errorMessageOf(code) returns the
// message pointer for one error/status code.
extern fn errorMessageOf(errorCode: u8) [*c]const u8;

// softmenu globals
const dynamicSoftmenu_t = abi.DynamicSoftmenu;
const softmenuStack_t = abi.SoftmenuStack;
// C `dynamicSoftmenu[N]` / `softmenuStack[N]` are ARRAYS: the symbol address IS
// the data. `extern var x: [*]T` loads the array's first 8 bytes AS the pointer
// -> dynamicSoftmenu[softmenuStack[0].softmenuId] dereferenced garbage
// and crashed in fnSolveVar (the grapher/solver variable path). Bind the array
// address like the frontier owners.
const dynamicSoftmenu = @extern([*c]dynamicSoftmenu_t, .{ .name = "dynamicSoftmenu" });
// softmenus.c owns the "is the top of the stack a dynamic softmenu" test; taking
// it here rather than re-deriving it keeps one owner for the rule.
extern fn currentDynamicSoftmenu() ?*dynamicSoftmenu_t;
const softmenuStack = @extern([*c]softmenuStack_t, .{ .name = "softmenuStack" });

// ---------------------------------------------------------------------------
// Constants blob accessors (offsets verified vs generated constantPointers.h)
// ---------------------------------------------------------------------------

fn const_NaN() *const real_t {
    return consts.c812();
}
fn const_minusInfinity() *const real_t {
    return consts.c1684();
}
fn const_plusInfinity() *const real_t {
    return consts.c1696();
}
fn const_1on2() *const real_t {
    return consts.c4580();
}
fn const_1() *const real_t {
    return consts.c4856();
}
fn const_2() *const real_t {
    return consts.c4928();
}
fn const_1e_16() *const real_t {
    return consts.c4484();
}
fn const_1e_32() *const real_t {
    return consts.c5708();
}
fn const_100() *const real_t {
    return consts.c7532();
}
fn const34_153() *const real34_t {
    return consts.q16568();
}

// ---------------------------------------------------------------------------
// decNumber primitives / real_t macro reproductions
// ---------------------------------------------------------------------------
extern fn decNumberCopy(res: *real_t, source: *const real_t) *real_t;
extern fn decNumberAdd(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberSubtract(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberMultiply(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberDivide(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberFMA(res: *real_t, f1: *const real_t, f2: *const real_t, term: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberFromString(res: *real_t, source: [*:0]const u8, ctxt: *realContext_t) *real_t;
const decNumberFromInt32 = runtime.decNumberFromInt32;

fn realCopy(source: *const real_t, destination: *real_t) void {
    _ = decNumberCopy(destination, source);
}
fn realAdd(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberAdd(res, op1, op2, ctxt);
}
fn realSubtract(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberSubtract(res, op1, op2, ctxt);
}
fn realMultiply(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberMultiply(res, op1, op2, ctxt);
}
fn realDivide(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberDivide(res, op1, op2, ctxt);
}
fn realFMA(f1: *const real_t, f2: *const real_t, term: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberFMA(res, f1, f2, term, ctxt);
}
fn stringToReal(source: [*:0]const u8, destination: *real_t, ctxt: *realContext_t) void {
    _ = decNumberFromString(destination, source, ctxt);
}
fn int32ToReal(source: i32, destination: *real_t) void {
    _ = decNumberFromInt32(destination, source);
}
fn realChangeSign(operand: *real_t) void {
    operand.bits ^= 0x80;
}
fn realSetNegativeSign(operand: *real_t) void {
    operand.bits |= 0x80;
}
fn realSetPositiveSign(operand: *real_t) void {
    operand.bits &= 0x7F;
}
const realIsZero = abi.realIsZero;
fn realIsNegative(source: *const real_t) bool {
    return (source.bits & 0x80) == 0x80;
}
fn realIsSpecial(source: *const real_t) bool {
    return (source.bits & 0x70) != 0;
}
fn realIsInfinite(source: *const real_t) bool {
    return (source.bits & 0x40) != 0;
}

extern fn realSetOne(value: *real_t) void;
extern fn realSetZero(value: *real_t) void;
extern fn realSetNaN(value: *real_t) void;
extern fn realCompareEqual(number1: *const real_t, number2: *const real_t) bool;
extern fn realCompareAbsLessThan(number1: *const real_t, number2: *const real_t) bool;
extern fn realGetExponentComp(val: *const real_t) i32;
extern fn convergenceTolerence(tol: *real_t) void;
extern fn WP34S_RelativeError(x: *const real_t, y: *const real_t, tol: *const real_t, ctxt: *realContext_t) bool;

// ---------------------------------------------------------------------------
// real34_t macro reproductions
// ---------------------------------------------------------------------------
extern fn decimal128ToNumber(source: *const real34_t, destination: *real_t) *real_t;
extern fn decimal128FromNumber(dest: *real34_t, src: *const real_t, ctxt: *realContext_t) *real34_t;
extern fn decQuadSubtract(res: *real34_t, op1: *const real34_t, op2: *const real34_t, ctxt: *realContext_t) *real34_t;
extern fn decQuadMultiply(res: *real34_t, op1: *const real34_t, op2: *const real34_t, ctxt: *realContext_t) *real34_t;
extern fn decQuadFromInt32(dest: *real34_t, source: i32) *real34_t;
extern fn decQuadZero(dest: *real34_t) *real34_t;
extern fn decQuadIsZero(source: *const real34_t) bool;
extern fn decQuadIsInfinite(source: *const real34_t) bool;
extern fn decQuadMinus(res: *real34_t, operand: *const real34_t, ctxt: *realContext_t) *real34_t;
extern fn decQuadNextPlus(res: *real34_t, operand: *const real34_t, ctxt: *realContext_t) *real34_t;
extern fn decQuadNextMinus(res: *real34_t, operand: *const real34_t, ctxt: *realContext_t) *real34_t;

fn real34ToReal(source: *const real34_t, destination: *real_t) void {
    _ = decimal128ToNumber(source, destination);
}
fn realToReal34(source: *const real_t, destination: *real34_t) void {
    _ = decimal128FromNumber(destination, source, &ctxtReal34);
}
fn real34Copy(source: *const real34_t, destination: *real34_t) void {
    destination.* = source.*;
}
fn real34Subtract(op1: *const real34_t, op2: *const real34_t, res: *real34_t) void {
    _ = decQuadSubtract(res, op1, op2, &ctxtReal34);
}
fn real34Multiply(op1: *const real34_t, op2: *const real34_t, res: *real34_t) void {
    _ = decQuadMultiply(res, op1, op2, &ctxtReal34);
}
fn real34SetZero(destination: *real34_t) void {
    _ = decQuadZero(destination);
}
fn real34IsZero(source: *const real34_t) bool {
    return decQuadIsZero(source);
}
fn real34IsInfinite(source: *const real34_t) bool {
    return decQuadIsInfinite(source);
}
fn real34ChangeSign(operand: *real34_t) void {
    operand.bytes[15] ^= 0x80;
}
fn real34Minus(operand: *const real34_t, res: *real34_t) void {
    _ = decQuadMinus(res, operand, &ctxtReal34);
}
fn real34NextPlus(operand: *const real34_t, res: *real34_t) void {
    _ = decQuadNextPlus(res, operand, &ctxtReal34);
}
fn real34NextMinus(operand: *const real34_t, res: *real34_t) void {
    _ = decQuadNextMinus(res, operand, &ctxtReal34);
}
fn int32ToReal34(source: i32, destination: *real34_t) void {
    _ = decQuadFromInt32(destination, source);
}

fn real34IsPositive(source: *const real34_t) bool {
    return (source.bytes[15] & 0x80) == 0x00;
}
extern fn real34CompareEqual(number1: *const real34_t, number2: *const real34_t) bool;

// ---------------------------------------------------------------------------
// Register / stack / program externs
// ---------------------------------------------------------------------------
extern fn getRegisterDataPointer(reg: calcRegister_t) ?*align(4) anyopaque;
const registerReal34Ptr = abi.registerReal34;
const registerImag34Ptr = abi.registerImag34;
const registerStringPtr = abi.registerString;
const STR_LGINT_HEADER_SIZE: usize = 4; // sizeof(strLgIntHeader_t)

extern fn getRegisterDataType(reg: calcRegister_t) u32;
extern fn reallocateRegister(regist: calcRegister_t, data_type: u32, data_len: u16, tag: u32) bool;
extern fn clearRegister(regist: calcRegister_t) void;
extern fn convertRealToReal34ResultRegister(real: *const real_t, dest: calcRegister_t) void;
extern fn copySourceRegisterToDestRegister(rSource: calcRegister_t, rDest: calcRegister_t) void;
extern fn getRegisterAsReal34Quiet(reg: calcRegister_t, val: *real34_t) bool;

extern fn getSystemFlag(sf: i32) bool;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
extern fn saveForUndo() void;
extern fn liftStack() void;
extern fn fnToReal(unused: u16) void;
extern fn fnDrop(unused: u16) void;
extern fn fnFillStack(unused: u16) void;
extern fn fnUndo(unused: u16) void;
extern fn execProgram(label: u16) void;
extern fn reallyRunFunction(func: i16, param: u16) void;
extern fn setRoundingMode(RM: u16) void;

// The mode an iterative engine runs its function at; the engine's result is stored once by RM.
const RM_ENGINE: u8 = 0; // RM_HALF_EVEN
extern fn runProgram(singleStep: bool, menuLabel: u16) void;
extern fn runFunction(item: i16) void;
extern fn adjustResult(res: calcRegister_t, drop_y: bool, set_cpx_res: bool, op1: calcRegister_t, op2: calcRegister_t, op3: calcRegister_t) void;
extern fn displayCalcErrorMessage(error_code: u8, err_message_register_line: calcRegister_t) void;
extern fn findNamedLabel(label_name: [*:0]const u8, label_type: u8) calcRegister_t;
extern fn findOrAllocateNamedVariable(variableName: [*:0]const u8) calcRegister_t;
extern fn letteredRegisterName(regist: calcRegister_t) u8;
const refreshScreen = abi.host.requestRefresh; // routed through the host-callback boundary
extern fn showSoftmenu(id: i16) void;
extern fn compareString(stra: [*c]const u8, strb: [*c]const u8, comparison_type: i32) i32;
extern fn getRegisterAsRealQuiet(reg: calcRegister_t, val: *real_t) bool;
extern fn fnDeleteVariable(regist: u16) void;
extern fn printStatus(row: u8, line1: [*c]const u8, forced: u8) void;
extern fn getNthString(ptr: [*c]u8, n: i16) [*c]u8;
// exitKeyWaiting now routes through the host-callback boundary (abi.host),
// severing the direct engine->shell link; it reports "no abort" when headless.
const exitKeyWaiting = abi.host.exitKeyWaiting;
const checkHalfSec = abi.host.checkHalfSec; // routed through the host-callback boundary
const progressHalfSecUpdate_Integer = abi.host.progressHalfSecUpdate_Integer; // routed through the host-callback boundary

// libc helpers
extern fn strlen(s: [*c]const u8) usize;
extern fn xcopy(dest: ?*anyopaque, source: ?*const anyopaque, n: u32) ?*anyopaque;
fn stringByteLength(s: [*c]const u8) i32 {
    return @intCast(strlen(s));
}
fn TO_BLOCKS(n: u32) u16 {
    return @intCast((n + 3) >> 2); // BYTES_PER_BLOCK=4, BPB=2
}

// tvm.c callback (defined in tvm.zig)

// ===========================================================================
// fnSolve
// ===========================================================================
// fnPgmSlv is owned by solve.zig (the dispatcher). We extern it here.

pub export fn fnSolve(labelOrVariable: u16) linksection(runtime.code_section) callconv(.c) void {
    if (runtime.isLocalLabelOrLabelOrStackRegister(labelOrVariable)) {
        // Interactive mode
        solve.fnPgmSlv(labelOrVariable);
        if (lastErrorCode == ERROR_NONE) {
            currentSolverStatus = SOLVER_STATUS_INTERACTIVE;
        }
        adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);
    } else if ((currentSolverStatus & SOLVER_STATUS_USES_FORMULA) == 0 and (FIRST_NAMED_VARIABLE <= labelOrVariable and labelOrVariable <= LAST_NAMED_VARIABLE) and currentSolverProgram >= numberOfLabels) {
        displayCalcErrorMessage(ERROR_NO_PROGRAM_SPECIFIED, ERR_REGISTER_LINE);
        runtime.infoLabelNotFound("In function fnSolve:", labelOrVariable);
        adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);
    } else if (FIRST_NAMED_VARIABLE <= labelOrVariable and labelOrVariable <= LAST_NAMED_VARIABLE) {
        // Execute
        var z: real34_t = undefined;
        var y: real34_t = undefined;
        var x: real34_t = undefined;
        var tmp: real_t = undefined;
        var resultCode: c_int = 0;

        if (engineNestingRefused(false)) {
            return;
        }
        if (getRegisterAsReal34Quiet(REGISTER_Y, &y) and getRegisterAsReal34Quiet(REGISTER_X, &x)) {
            fnDrop(NOPARAM);
            fnDrop(NOPARAM);
            saveForUndo(); // repeat after dropping the input parameters
            currentSolverVariable = labelOrVariable;
            screenUpdatingMode &= ~SCRUPD_MANUAL_MENU;
            refreshScreen(0);
            resultCode = solver(@bitCast(labelOrVariable), &y, &x, &z, &y, &x);
            const evaluationErrorCode = lastErrorCode; // a syntax error in the formula fails the first evaluation and is reported as itself

            fnUndo(0);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            liftStack();
            real34ToReal(&z, &tmp);
            convertRealToReal34ResultRegister(&tmp, REGISTER_Z);
            real34ToReal(&y, &tmp);
            convertRealToReal34ResultRegister(&tmp, REGISTER_Y);
            real34ToReal(&x, &tmp);
            convertRealToReal34ResultRegister(&tmp, REGISTER_X);
            int32ToReal34(resultCode, registerReal34Ptr(REGISTER_T));
            switch (resultCode) {
                SOLVER_RESULT_NORMAL => {
                    copySourceRegisterToDestRegister(REGISTER_X, @bitCast(labelOrVariable));
                    temporaryInformation = TI_SOLVER_VARIABLE_RESULT;
                    lastErrorCode = ERROR_NONE;
                },
                SOLVER_RESULT_SIGN_REVERSAL => {
                    temporaryInformation = TI_SOLVER_FAILED;
                    displayCalcErrorMessage(ERROR_LARGE_DELTA_AND_OPPOSITE_SIGN, ERR_REGISTER_LINE);
                },
                SOLVER_RESULT_EXTREMUM => {
                    temporaryInformation = TI_SOLVER_FAILED;
                    displayCalcErrorMessage(ERROR_SOLVER_REACHED_LOCAL_EXTREMUM, ERR_REGISTER_LINE);
                },
                SOLVER_RESULT_BAD_GUESS => {
                    temporaryInformation = TI_SOLVER_FAILED;
                    displayCalcErrorMessage(if (evaluationErrorCode == ERROR_SYNTAX_ERROR_IN_EQUATION) ERROR_SYNTAX_ERROR_IN_EQUATION else ERROR_INITIAL_GUESS_OUT_OF_DOMAIN, ERR_REGISTER_LINE);
                },
                SOLVER_RESULT_CONSTANT => {
                    temporaryInformation = TI_SOLVER_FAILED;
                    displayCalcErrorMessage(ERROR_FUNCTION_VALUES_LOOK_CONSTANT, ERR_REGISTER_LINE);
                },
                SOLVER_RESULT_OTHER_FAILURE => {
                    temporaryInformation = TI_SOLVER_FAILED;
                    displayCalcErrorMessage(ERROR_NO_ROOT_FOUND, ERR_REGISTER_LINE);
                },
                SOLVER_RESULT_ABORTED => {
                    temporaryInformation = TI_SOLVER_FAILED;
                    displayCalcErrorMessage(ERROR_SOLVER_ABORT, ERR_REGISTER_LINE);
                    programRunStop = PGM_WAITING; // R/S halts the whole program on the SOLVE step
                },
                else => {},
            }
            adjustResult(REGISTER_X, false, false, REGISTER_X, REGISTER_Y, -1);
        } else {
            displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
            runtime.infoNotARealNumber("In function fnSolve:", getRegisterDataType(REGISTER_X));
            adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);
        }
    } else {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        runtime.infoUnexpectedParameter("In function fnSolve:", labelOrVariable);
        adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);
    }
}

// ===========================================================================
// fnSolveVar
// ===========================================================================
pub export fn fnSolveVar(unusedButMandatoryParameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    printStatus(1, errorMessageOf(REAL_SOLVER), force);
    // The menu content is only there to read while the top of the softmenu stack
    // IS a dynamic softmenu; on a static one the id ranks in softmenu[] instead and
    // addresses past dynamicSoftmenu[].
    const dynamic = currentDynamicSoftmenu() orelse return;
    if (dynamicMenuItem < 0 or dynamicMenuItem >= dynamic.numItems) {
        return;
    }
    const variable_str: [*c]u8 = getNthString(dynamic.menuContent, dynamicMenuItem);
    const regist: u16 = @bitCast(@as(i16, @truncate(findOrAllocateNamedVariable(variable_str))));
    const nameLength: u16 = @intCast(stringByteLength(variable_str) + 1);
    if (currentMvarLabel != INVALID_VARIABLE) {
        if ((currentSolverStatus & SOLVER_STATUS_INTERACTIVE) != 0) { // MNU_MVAR was displayed by the Solver
            reallyRunFunction(ITM_STO, regist);
        } else { // MNU_MVAR was displayed by VARMNU
            if ((entryStatus & 0x01) != 0) { // MVAR menu key pressed after a user entry: save the value in the variable
                entryStatus &= 0xfe;
                currentSolverVariable = regist;
                reallyRunFunction(ITM_STO, regist);
                temporaryInformation = TI_SOLVER_VARIABLE;
            } else { // store the variable name in the alpha register (42S) or K, and continue program execution
                const alpha_register: calcRegister_t = if (varMenu42) @intCast(alphaRegister) else REGISTER_K;
                _ = reallocateRegister(alpha_register, dtString, TO_BLOCKS(nameLength), amNone);
                _ = xcopy(registerStringPtr(alpha_register), variable_str, nameLength);
                dynamicMenuItem = -1;
                runProgram(false, INVALID_VARIABLE);
            }
        }
    } else if ((currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_1ST_DERIVATIVE or (currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_2ND_DERIVATIVE) {
        if (compareString(variable_str, STD_delta_SUB_d, CMP_NAME) == 0) { // the step key: it takes a value like any other, but it is not what the derivative is taken against
            var given: real_t = undefined;

            if (getRegisterAsRealQuiet(REGISTER_X, &given) and realIsInfinite(&given)) {
                entryStatus &= 0xfe;
                fnDeleteVariable(regist); // an infinite step is no step: the variable goes, which is the only way to be rid of it, and the engine picks the step again
            } else if ((entryStatus & 0x01) != 0) {
                entryStatus &= 0xfe;
                reallyRunFunction(ITM_STO, regist);
            }
            temporaryInformation = TI_DERIV_STEP; // names the step itself: the selection is untouched, so TI_SOLVER_VARIABLE would name the variable last chosen
            return;
        }
        currentSolverVariable = regist;
        if ((entryStatus & 0x01) != 0) { // MVAR menu key pressed after a user entry: save the value in the variable
            entryStatus &= 0xfe;
            reallyRunFunction(ITM_STO, regist);
            temporaryInformation = TI_SOLVER_VARIABLE;
        } else { // MVAR menu key pressed without a user entry: the value stands, so differentiate with respect to this variable
            if ((currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_1ST_DERIVATIVE) {
                differentiate.fn1stDerivEq(NOPARAM);
            } else {
                differentiate.fn2ndDerivEq(NOPARAM);
            }
        }
    } else if ((currentSolverStatus & SOLVER_STATUS_READY_TO_EXECUTE) != 0) {
        // The armed engine decides what the second press of an MVAR key runs:
        // with the RPN grapher armed it is PLOTf over the chosen variable, and
        // only otherwise the solver. Running SOLVE unconditionally makes a
        // PLOT session solve for a root instead of drawing the sweep.
        if ((currentSolverStatus & SOLVER_STATUS_RPN_GRAPHER) != 0) {
            reallyRunFunction(ITM_PLTf, regist);
        } else {
            reallyRunFunction(ITM_SOLVE, regist);
        }
    } else {
        currentSolverVariable = regist;
        reallyRunFunction(ITM_STO, regist);
        currentSolverStatus |= SOLVER_STATUS_READY_TO_EXECUTE;
        temporaryInformation = TI_SOLVER_VARIABLE;
    }
}

// ===========================================================================
// _executeSolver
// ===========================================================================
/// Runs the solver's program with the program, the variable and the control
/// flags stacked around it, so a nested SOLVE cannot leak into the outer point
/// (enables PLOT(SOLVE), SOLVE(SOLVE)). Saving only the program left the outer
/// engine reading whichever variable and status the inner one finished with, so
/// every later sample of the outer sweep evaluated against the wrong target.
pub fn execSolverProgram() linksection(runtime.code_section) void {
    const savedCurrentSolverProgram: u16 = currentSolverProgram;
    const savedCurrentSolverVariable: u16 = currentSolverVariable;
    const savedCurrentSolverStatus: u16 = currentSolverStatus;
    dynamicMenuItem = -1;
    execProgram(currentSolverProgram + FIRST_LABEL);
    currentSolverProgram = savedCurrentSolverProgram;
    currentSolverVariable = savedCurrentSolverVariable;
    currentSolverStatus = savedCurrentSolverStatus;
}

fn _executeSolver(variable: calcRegister_t, val: *const real34_t, res: *real34_t) linksection(runtime.code_section) void {
    const engineRoundingMode = roundingMode; // RM_ENGINE inside solver(), RM for a plot sample
    runtime.convertReal34ToReal34Register(val, REGISTER_X);
    if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0) {
        copySourceRegisterToDestRegister(REGISTER_X, variable);
    } else {
        reallyRunFunction(ITM_STO, @bitCast(variable));
        fnFillStack(NOPARAM);
    }
    if (lastErrorCode == ERROR_SOLVER_ABORT) {
        realToReal34(const_NaN(), res);
        return;
    }
    if ((currentSolverStatus & SOLVER_STATUS_USES_FORMULA) != 0) {
        equation.parseEquation(currentFormula, 1, tmpString, tmpString + 1024);
    } else {
        execSolverProgram();
    }
    setRoundingMode(engineRoundingMode); // a mode the function sets does not reach the engine
    if (lastErrorCode == ERROR_OVERFLOW_PLUS_INF) {
        realToReal34(const_plusInfinity(), res);
        lastErrorCode = ERROR_NONE;
    } else if (lastErrorCode == ERROR_OVERFLOW_MINUS_INF) {
        realToReal34(const_minusInfinity(), res);
        lastErrorCode = ERROR_NONE;
    } else if (lastErrorCode != ERROR_NONE) {
        realToReal34(const_NaN(), res);
    } else if (getRegisterAsReal34Quiet(REGISTER_X, res)) {
        // ;
    } else if (getRegisterDataType(REGISTER_X) == dtComplex34 and real34IsZero(registerReal34Ptr(REGISTER_X))) {
        real34Copy(registerImag34Ptr(REGISTER_X), res);
        real34ChangeSign(res);
    } else {
        realToReal34(const_NaN(), res);
    }
}

fn _executeSolverReal(variable: calcRegister_t, val: *const real_t, res: *real_t, deriv: ?*real_t) linksection(runtime.code_section) void {
    if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0) {
        // pass real_t value via ioVal, result comes back in same variable as real_t
        realCopy(val, res);
        tvm.tvmEquation(variable, res, deriv);
    } else {
        var val34: real34_t = undefined;
        var res34: real34_t = undefined;
        realToReal34(val, &val34);
        _executeSolver(variable, &val34, &res34);
        real34ToReal(&res34, res);
    }
}

fn _linearInterpolation(a: *const real_t, b: *const real_t, fa: *const real_t, fb: *const real_t, res: ?*real_t, slope: ?*real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var amb: real_t = undefined;
    var famfb: real_t = undefined;
    realSubtract(a, b, &amb, realContext);
    realSubtract(fa, fb, &famfb, realContext);
    if (slope) |s| {
        realDivide(&famfb, &amb, s, realContext);
    }
    if (res) |r| {
        realDivide(&amb, &famfb, &amb, realContext);
        realMultiply(&amb, fb, &amb, realContext);
        realSubtract(b, &amb, r, realContext);
    }
}

fn _inverseQuadraticInterpolation(a: *const real_t, b: *const real_t, c: *const real_t, fa: *const real_t, fb: *const real_t, fc: *const real_t, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var val: real_t = undefined;
    var num: real_t = undefined;
    var den: real_t = undefined;
    var tmp: real_t = undefined;

    realMultiply(fb, fc, &num, realContext);
    realMultiply(&num, a, &num, realContext);
    realSubtract(fa, fb, &den, realContext);
    realSubtract(fa, fc, &tmp, realContext);
    realMultiply(&den, &tmp, &den, realContext);
    realDivide(&num, &den, &val, realContext);

    realMultiply(fa, fc, &num, realContext);
    realMultiply(&num, b, &num, realContext);
    realSubtract(fb, fa, &den, realContext);
    realSubtract(fb, fc, &tmp, realContext);
    realMultiply(&den, &tmp, &den, realContext);
    realDivide(const_1(), &den, &den, realContext);
    realFMA(&num, &den, &val, &val, realContext);

    realMultiply(fa, fb, &num, realContext);
    realMultiply(&num, c, &num, realContext);
    realSubtract(fc, fa, &den, realContext);
    realSubtract(fc, fb, &tmp, realContext);
    realMultiply(&den, &tmp, &den, realContext);
    realDivide(const_1(), &den, &den, realContext);
    realFMA(&num, &den, &val, res, realContext);
}

fn _showProgress(a: *const real34_t, b: *const real34_t, fa: *const real34_t, fb: *const real34_t) linksection(runtime.code_section) void {
    // The panel is for a bare solve only: a TVM application or a formula draws
    // its own screen, and a nested solve would paint over the outer one.
    if ((currentSolverStatus & (SOLVER_STATUS_TVM_APPLICATION & SOLVER_STATUS_USES_FORMULA)) == 0 and currentSolverNestingDepth == 1) {
        progress_panel.showSolverBracket(a, b, fa, fb);
    }
}

// ===========================================================================
// engineNestingRefused
// ===========================================================================
// True when a further PLOT, INT or SOLVE may not start. INT and SOLVE nest to
// MAX_ENGINE_NESTING_DEPTH. PLOT runs only as the outermost engine, because the
// draw matrix DrwMX, its register regStatsXY and the screen are single, and
// where PLOT_NESTING_ALLOWED is false nothing at all runs inside a plot. Each
// engine calls this at its entry, ahead of that engine's own saveForUndo.
pub export fn engineNestingRefused(isPlot: bool) linksection(runtime.code_section) callconv(.c) bool {
    if (if (isPlot)
        engineNestingDepth == 0
    else
        engineNestingDepth < MAX_ENGINE_NESTING_DEPTH and (PLOT_NESTING_ALLOWED or plotEngineActive == 0))
    {
        engineNestingWasRefused = false;
        return false;
    }
    programRunStop = PGM_WAITING;
    thereIsSomethingToUndo = false;
    engineNestingWasRefused = true;
    return true;
}

// ===========================================================================
// solver (the central Brent+Newton root finder)
// ===========================================================================
const SOLVER_METHOD_BRENT: u8 = 0;
const SOLVER_METHOD_NEWTON: u8 = 1;

// The OPTION_TVM_NEWTON working reals are allocated and null-checked together at
// the head of solver(); with the option out none of them exists and nothing
// reads the result.
fn newtonReal(p: ?*real_t) *real_t {
    return if (option_tvm_newton) p.? else undefined;
}

// cp/a and pp/a solves run the inward seed scan below when both seeds take the same sign, so Brent gets a bracket instead of marching the top end onto the asymptote;
// tvmScanOtherModes extends the scan to other solver variables and stays off, because their roots can take a negative value the positive inward step cannot reach.
const tvmScanOtherModes: bool_t = false;

// The staged scan's integer schedule. Each row is {step numerator, step denominator, start numerator, start denominator, limit exponent}.
// The step is the ratio a sample moves by, the start the ratio pp/a is first divided (low bound) or multiplied (high bound) by, and the limit 10^exponent where a stage stops.
// The two schedules are separate so they can differ later; for now the upper is the lower inverted, so both bounds take the step and start ratios of the lower row and their own limit.
const ScanStage = [5]i32;
const tvmScanLower = [3]ScanStage{
    .{ 200, 100, 110, 100, -6 }, // step /2.00, first sample pp/a / 1.1 , descend to 1e-6
    .{ 110, 100, 101, 100, -3 }, // step /1.10, first sample pp/a / 1.01, descend to 1e-3
    .{ 1000, 100, 101, 100, -10 }, // step /10.0, first sample pp/a / 1.01, descend to 1e-10
};
const tvmScanUpper = [3]ScanStage{
    .{ 200, 100, 110, 100, 6 }, // step *2.00, first sample pp/a * 1.1 , ascend to 1e6
    .{ 110, 100, 101, 100, 3 }, // step *1.10, first sample pp/a * 1.01, ascend to 1e3
    .{ 1000, 100, 101, 100, 10 }, // step *10.0, first sample pp/a * 1.01, ascend to 1e10
};
// The whole bracket search gives up after this many samples; a cp/a or pp/a solve with no bracket by then has no root to iterate on.
const scanSampleLimit: i32 = 100;

pub export fn solver(variable: calcRegister_t, y: *const real34_t, x: *const real34_t, resZ: *real34_t, resY: *real34_t, resX: *real34_t) linksection(runtime.code_section) callconv(.c) c_int {
    currentKeyCode = 255;
    const userRoundingMode = roundingMode;
    setRoundingMode(RM_ENGINE); // the iteration takes no mode from RM
    defer setRoundingMode(userRoundingMode);

    // The working reals come from the heap, not the frame: twenty-five decNumbers
    // at 60 bytes, and twelve more where OPTION_TVM_NEWTON is in. The frame stands
    // for the whole solve while every evaluation of the user program or formula
    // runs below it; upstream measured the DM42 frame falling from 1952 bytes to
    // 552. The reals that were declared inside the iteration loop are taken here as
    // well, so the loop allocates nothing; each is still written before it is read
    // on every pass. `defer` frees them on every exit, which is what upstream's
    // `goto freeWork` does for each of its returns.
    //
    // Without OPTION_TVM_NEWTON the twelve Newton reals are neither declared nor
    // allocated upstream; `null` stands for "not taken" here, and every reader of
    // them sits behind the same gate.
    const newton_x_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const prev_fx_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const prev_x_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const brent_best_x_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const brent_best_fx_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const relativeWidth_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const fullBracket_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const newton_trial_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const newton_fx_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const newton_deriv_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const newton_step_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const tol_converged_p = if (option_tvm_newton) runtime.mallocReal() else null;
    const aa_p = runtime.mallocReal();
    const bb_p = runtime.mallocReal();
    const bb1_p = runtime.mallocReal();
    const bb2_p = runtime.mallocReal();
    const faa_p = runtime.mallocReal();
    const fbb_p = runtime.mallocReal();
    const fbb1_p = runtime.mallocReal();
    const mm_p = runtime.mallocReal();
    const ss_p = runtime.mallocReal();
    const secantSlopeA_p = runtime.mallocReal();
    const secantSlopeB_p = runtime.mallocReal();
    const deltaB_p = runtime.mallocReal();
    const smb_p = runtime.mallocReal();
    const tol_p = runtime.mallocReal();
    const fbp1_p = runtime.mallocReal();
    const tmp_p = runtime.mallocReal();
    const tolAlmostZero_p = runtime.mallocReal();
    const minBracketSpacing_p = runtime.mallocReal();
    const antiLevel_p = runtime.mallocReal();
    const bracketWidth_p = runtime.mallocReal();
    const tol1_p = runtime.mallocReal();
    const resXr_p = runtime.mallocReal();
    const resZr_p = runtime.mallocReal();
    defer if (option_tvm_newton) {
        runtime.freeReal(newton_x_p);
        runtime.freeReal(prev_fx_p);
        runtime.freeReal(prev_x_p);
        runtime.freeReal(brent_best_x_p);
        runtime.freeReal(brent_best_fx_p);
        runtime.freeReal(relativeWidth_p);
        runtime.freeReal(fullBracket_p);
        runtime.freeReal(newton_trial_p);
        runtime.freeReal(newton_fx_p);
        runtime.freeReal(newton_deriv_p);
        runtime.freeReal(newton_step_p);
        runtime.freeReal(tol_converged_p);
    };
    defer {
        runtime.freeReal(aa_p);
        runtime.freeReal(bb_p);
        runtime.freeReal(bb1_p);
        runtime.freeReal(bb2_p);
        runtime.freeReal(faa_p);
        runtime.freeReal(fbb_p);
        runtime.freeReal(fbb1_p);
        runtime.freeReal(mm_p);
        runtime.freeReal(ss_p);
        runtime.freeReal(secantSlopeA_p);
        runtime.freeReal(secantSlopeB_p);
        runtime.freeReal(deltaB_p);
        runtime.freeReal(smb_p);
        runtime.freeReal(tol_p);
        runtime.freeReal(fbp1_p);
        runtime.freeReal(tmp_p);
        runtime.freeReal(tolAlmostZero_p);
        runtime.freeReal(minBracketSpacing_p);
        runtime.freeReal(antiLevel_p);
        runtime.freeReal(bracketWidth_p);
        runtime.freeReal(tol1_p);
        runtime.freeReal(resXr_p);
        runtime.freeReal(resZr_p);
    }
    const newtonWorkMissing = option_tvm_newton and (newton_x_p == null or prev_fx_p == null or prev_x_p == null or brent_best_x_p == null or brent_best_fx_p == null or relativeWidth_p == null or fullBracket_p == null or newton_trial_p == null or newton_fx_p == null or newton_deriv_p == null or newton_step_p == null or tol_converged_p == null);
    if (newtonWorkMissing or aa_p == null or bb_p == null or bb1_p == null or bb2_p == null or faa_p == null or fbb_p == null or fbb1_p == null or mm_p == null or ss_p == null or secantSlopeA_p == null or secantSlopeB_p == null or deltaB_p == null or smb_p == null or tol_p == null or fbp1_p == null or tmp_p == null or tolAlmostZero_p == null or minBracketSpacing_p == null or antiLevel_p == null or bracketWidth_p == null or tol1_p == null or resXr_p == null or resZr_p == null) {
        displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
        return SOLVER_RESULT_OTHER_FAILURE;
    }
    const newton_x = newtonReal(newton_x_p);
    const prev_fx = newtonReal(prev_fx_p);
    const prev_x = newtonReal(prev_x_p);
    const brent_best_x = newtonReal(brent_best_x_p);
    const brent_best_fx = newtonReal(brent_best_fx_p);
    const aa = aa_p.?;
    const bb = bb_p.?;
    const bb1 = bb1_p.?;
    const bb2 = bb2_p.?;
    const faa = faa_p.?;
    const fbb = fbb_p.?;
    const fbb1 = fbb1_p.?;
    const mm = mm_p.?;
    const ss = ss_p.?;
    const secantSlopeA = secantSlopeA_p.?;
    const secantSlopeB = secantSlopeB_p.?;
    const deltaB = deltaB_p.?;
    const smb = smb_p.?;
    const tol = tol_p.?;
    const fbp1 = fbp1_p.?;
    const tmp = tmp_p.?;
    const tolAlmostZero = tolAlmostZero_p.?;
    const minBracketSpacing = minBracketSpacing_p.?;
    const antiLevel = antiLevel_p.?;
    const bracketWidth = bracketWidth_p.?;
    const relativeWidth = newtonReal(relativeWidth_p);
    const fullBracket = newtonReal(fullBracket_p);
    const newton_trial = newtonReal(newton_trial_p);
    const newton_fx = newtonReal(newton_fx_p);
    const newton_deriv = newtonReal(newton_deriv_p);
    const newton_step = newtonReal(newton_step_p);
    const tol_converged = newtonReal(tol_converged_p);
    const tol1 = tol1_p.?;
    const resXr = resXr_p.?;
    const resZr = resZr_p.?;

    var currentMethod: u8 = SOLVER_METHOD_BRENT;
    // OPTION_TVM_NEWTON state; inert where the option is out, since every reader
    // of it is behind the same gate and the method never leaves brent.
    var newton_polish_mode: bool_t = false;
    var newton_polish_count: c_int = 0;
    var first_newton_iter: bool_t = true;
    var stall_count: c_int = 0;
    var newton_iter_count: c_int = 0;
    var newtonDisabled: bool_t = false;
    if (option_tvm_newton) {
        realSetNaN(brent_best_x);
        realSetNaN(brent_best_fx);
    }
    var newtonInitialized: bool_t = false;

    var antiLevel34: real34_t = undefined;
    var bp1: *real_t = mm;
    var extendRange: bool_t = false;
    var originallyLevel: bool_t = false;
    var extremum: bool_t = false;
    var result: c_int = SOLVER_RESULT_NORMAL;
    const was_inting: bool_t = getSystemFlag(@bitCast(FLAG_INTING));
    var loop: c_int = 0;
    var getOutOfLevel: i16 = 17;
    var fbIsAlmostZero: bool_t = false;
    var zeroSampled: bool_t = false;
    // Set by the cp/a and pp/a bracket scan inside the retry loop, which starts it
    // over at false on every pass, and read again after the loop.
    var scanBracketed: bool_t = false;

    if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0) {
        realSetOne(tol);
        tol.exponent -= if (significantDigits == 0 or significantDigits == 34) solverTvmTol else significantDigits;

        realSetOne(tolAlmostZero);
        tolAlmostZero.exponent -= if (significantDigits == 0 or significantDigits == 34) solverTvmZer else (@as(i32, significantDigits) + 1);

        realSetOne(minBracketSpacing);
        minBracketSpacing.exponent -= if (significantDigits == 0 or significantDigits == 34) solverTvmTol else significantDigits;
    } else if (graphAccActive) {
        // graphAccActive is true only inside execute_rpn_function_graphAcc, where
        // the contexts are narrowed to significantDigitsForEqnGraphs + 3. Follow
        // the grapher and converge to graph precision; asking for more than the
        // narrowed context can deliver spins to the iteration cap.
        realSetOne(tol);
        tol.exponent -= significantDigitsForEqnGraphs();
        realSetOne(minBracketSpacing);
        minBracketSpacing.exponent -= significantDigitsForEqnGraphs();
        stringToReal("1e-34", tolAlmostZero, ctxtSolver()); // residual floor stays at real34 precision
    } else {
        if (significantDigits == 0 or significantDigits >= 34) {
            realCopy(consts.const_1e_37(), tol);
        } else {
            realSetOne(tol);
            tol.exponent -= significantDigits;
        }
        stringToReal("1e-34", tolAlmostZero, ctxtSolver());
        realCopy(const_1e_32(), minBracketSpacing);
    }
    realSetOne(tol1);
    tol1.exponent = -120;

    if (engineNestingRefused(false)) { // ahead of the flags and both depth counters
        return SOLVER_RESULT_ABORTED;
    }
    engineNestingDepth += 1;
    currentSolverNestingDepth += 1;
    setSystemFlag(FLAG_SOLVING);
    clearSystemFlag(FLAG_INTING);

    real34ToReal(y, aa);
    real34ToReal(y, bb1);
    real34ToReal(x, bb);
    realSetNaN(bb2);

    // determine the tolerance (ULP) with which levelness will be detected
    real34NextPlus(x, &antiLevel34);
    if (real34IsInfinite(&antiLevel34)) {
        real34NextMinus(x, &antiLevel34);
        real34Subtract(x, &antiLevel34, &antiLevel34);
    } else {
        real34Subtract(x, &antiLevel34, &antiLevel34);
    }

    // The C uses `retryLevel:` as a goto target reached from two sites. The
    // region from the nudge down to the fbb==fbb1 check forms a loop: nudge,
    // setup+eval, and loop back when fbb==fbb1 && getOutOfLevel>=0. The first
    // entry runs the nudge only if bb==aa.
    const initialGuessesEqual: bool_t = realCompareEqual(bb, aa);
    var doNudge: bool_t = initialGuessesEqual;
    retry: while (true) {
        if (doNudge) {
            getOutOfLevel -= 1;
            if (getOutOfLevel >= 0) {
                real34Multiply(&antiLevel34, const34_153(), &antiLevel34); // increase it for the next round
                real34Minus(&antiLevel34, &antiLevel34); // flip sign
                real34ToReal(&antiLevel34, antiLevel);
                if (real34IsPositive(&antiLevel34)) {
                    realAdd(bb, antiLevel, bb, ctxtSolver()); // Add to the right hand starting value
                } else {
                    realAdd(aa, antiLevel, aa, ctxtSolver()); // Add to the left hand starting value
                    realAdd(bb1, antiLevel, bb1, ctxtSolver());
                }
            }
        }

        realSubtract(bb, aa, ss, ctxtSolver());
        if (initialGuessesEqual and realCompareAbsLessThan(ss, minBracketSpacing)) {
            realCopy(minBracketSpacing, ss);
            if (runtime.realCompareLessThan(bb, aa)) {
                realSetNegativeSign(ss);
            }
            realSubtract(aa, ss, aa, ctxtSolver());
            realAdd(bb, ss, bb, ctxtSolver());
            realCopy(aa, bb1);
        }

        _executeSolverReal(variable, bb1, fbb1, null);
        if (lastErrorCode != ERROR_NONE) {
            result = SOLVER_RESULT_BAD_GUESS;
        }
        realCopy(fbb1, faa);

        // calculation
        _executeSolverReal(variable, bb, fbb, null);

        if (lastErrorCode != ERROR_NONE) {
            result = SOLVER_RESULT_BAD_GUESS;
        }

        if (realIsSpecial(fbb) or realIsSpecial(fbb1)) {
            result = SOLVER_RESULT_BAD_GUESS;
        } else if (realIsNegative(fbb) == realIsNegative(fbb1)) {
            extendRange = true;
        }

        // Staged scan for cp/a and pp/a, driven by the tvmScanLower/tvmScanUpper schedule.
        // Each stage advances both bounds outward from pp/a together, the low bound down and the high bound up, one sample each per round on one shared budget, and brackets at the
        // first sign change between two consecutive defined samples on either bound, f at pp/a the first.  A sample whose rate term is undefined is skipped and the previous one dropped.
        // ss, scanPrev, scanFprev and scanLimit are the low bound's sample, previous sample, its value and its floor; scanHiPos, scanHiPrev, scanHiFprev and scanHiLimit are the high bound's.
        // mm, tmp, smb, bracketWidth, scanCentre and scanFcentre are scratch here.
        scanBracketed = false;
        {
            // The scan allocates no reals of its own.  It runs before the iteration, so the iteration's work reals, each written before it is read below, are free here and the scan
            // borrows them under its own names.  tmp and smb are free inside the while once the stage ratios are built, so they take the two stage limits.  The names end with this block.
            const scanCentre = secantSlopeA;
            const scanFcentre = secantSlopeB;
            const scanPrev = deltaB;
            const scanFprev = fbp1;
            const scanLimit = tmp;
            const scanHiPos = tol1;
            const scanHiPrev = resXr;
            const scanHiFprev = resZr;
            const scanHiLimit = smb;
            var scanAborted: bool_t = false; // the EXIT key, or a nested engine that already aborted, stops the bracket search; the solve then returns through the no-root exit below
            var scanSamples: i32 = 0;
            if (variable == RESERVED_VARIABLE_CPERONA or variable == RESERVED_VARIABLE_PPERONA or tvmScanOtherModes) {
                real34ToReal(registerReal34Ptr(RESERVED_VARIABLE_PPERONA), scanCentre); // the user's pp/a, the scan centre
                if (!realIsNegative(scanCentre) and !realIsZero(scanCentre)) {
                    _executeSolverReal(variable, scanCentre, scanFcentre, null); // f at pp/a, the first sample each arm compares against
                    scanSamples += 1;
                    const centreDefined: bool_t = lastErrorCode == ERROR_NONE and !realIsSpecial(scanFcentre);
                    if (lastErrorCode != ERROR_NONE) {
                        lastErrorCode = ERROR_NONE;
                    }
                    // Straddle of the user's pp/a takes priority: samples a 1.1 step either side of pp/a with opposite signs bracket the root between them before either arm sweeps outward.
                    int32ToReal(110, tmp);
                    int32ToReal(100, smb);
                    realDivide(tmp, smb, bracketWidth, ctxtSolver()); // 1.1
                    realDivide(scanCentre, bracketWidth, ss, ctxtSolver()); // pp/a / 1.1, the lower end
                    realMultiply(scanCentre, bracketWidth, scanPrev, ctxtSolver()); // pp/a * 1.1, the upper end
                    _executeSolverReal(variable, ss, mm, null); // f at the lower end
                    scanSamples += 1;
                    if (lastErrorCode != ERROR_NONE) {
                        lastErrorCode = ERROR_NONE;
                        realSetNaN(mm);
                    }
                    _executeSolverReal(variable, scanPrev, scanFprev, null); // f at the upper end
                    scanSamples += 1;
                    if (lastErrorCode != ERROR_NONE) {
                        lastErrorCode = ERROR_NONE;
                        realSetNaN(scanFprev);
                    }
                    if (!realIsSpecial(mm) and !realIsSpecial(scanFprev) and (realIsNegative(mm) != realIsNegative(scanFprev))) {
                        realCopy(ss, bb);
                        realCopy(mm, fbb);
                        realCopy(scanPrev, aa);
                        realCopy(scanFprev, faa);
                        realCopy(aa, bb1);
                        realCopy(faa, fbb1);
                        extendRange = false;
                        scanBracketed = true;
                    }
                    for (tvmScanLower, tvmScanUpper) |lower, upper| {
                        if (scanBracketed or scanAborted or scanSamples >= scanSampleLimit) {
                            break;
                        }
                        int32ToReal(lower[0], tmp);
                        int32ToReal(lower[1], smb);
                        realDivide(tmp, smb, bracketWidth, ctxtSolver()); // the stage step ratio, shared by both bounds
                        int32ToReal(lower[2], tmp);
                        int32ToReal(lower[3], smb);
                        realDivide(tmp, smb, mm, ctxtSolver()); // the stage start ratio, shared by both bounds
                        realDivide(scanCentre, mm, ss, ctxtSolver()); // low bound first sample is pp/a / start ratio
                        realMultiply(scanCentre, mm, scanHiPos, ctxtSolver()); // high bound first sample is pp/a * start ratio
                        realSetOne(scanLimit);
                        scanLimit.exponent = lower[4]; // 10^exponent, the low floor
                        realSetOne(scanHiLimit);
                        scanHiLimit.exponent = upper[4]; // 10^exponent, the high ceiling
                        realCopy(scanCentre, scanPrev); // each bound's previous sample starts at pp/a
                        realCopy(scanFcentre, scanFprev);
                        realCopy(scanCentre, scanHiPrev);
                        realCopy(scanFcentre, scanHiFprev);
                        var loPrevDefined: bool_t = centreDefined;
                        var hiPrevDefined: bool_t = centreDefined;
                        var loDone: bool_t = false;
                        var hiDone: bool_t = false;
                        while (scanSamples < scanSampleLimit and !scanBracketed and !scanAborted and !(loDone and hiDone)) {
                            if (checkHalfSec()) {
                                _ = progressHalfSecUpdate_Integer(timed, "Scan: ", scanSamples, halfSec_clearZ, halfSec_clearT, halfSec_disp);
                            }
                            if (exitKeyWaiting() or programRunStop == PGM_WAITING) { // EXIT key, or a nested engine already aborted: stop the search the same way the iteration below does
                                _ = progressHalfSecUpdate_Integer(force + 1, "Interrupted Scan:", scanSamples, halfSec_clearZ, halfSec_clearT, halfSec_disp);
                                programRunStop = PGM_WAITING;
                                displayCalcErrorMessage(ERROR_SOLVER_ABORT, REGISTER_T);
                                scanAborted = true;
                                break;
                            }
                            if (!loDone) {
                                if (!runtime.realCompareLessThan(scanLimit, ss)) { // low bound reached the floor
                                    loDone = true;
                                } else {
                                    _executeSolverReal(variable, ss, mm, null); // f at the low bound
                                    scanSamples += 1;
                                    if (lastErrorCode == ERROR_NONE and !realIsSpecial(mm)) {
                                        if (loPrevDefined and (realIsNegative(mm) != realIsNegative(scanFprev))) {
                                            realCopy(ss, bb); // the current sample is the lower end of the bracket
                                            realCopy(mm, fbb);
                                            realCopy(scanPrev, aa);
                                            realCopy(scanFprev, faa);
                                            realCopy(aa, bb1);
                                            realCopy(faa, fbb1);
                                            extendRange = false;
                                            scanBracketed = true;
                                        } else {
                                            realCopy(ss, scanPrev); // the current sample becomes the previous sample
                                            realCopy(mm, scanFprev);
                                            loPrevDefined = true;
                                        }
                                    } else {
                                        lastErrorCode = ERROR_NONE;
                                        loPrevDefined = false;
                                    }
                                    realDivide(ss, bracketWidth, ss, ctxtSolver()); // the low bound descends by the stage step
                                }
                            }
                            if (!hiDone and !scanBracketed and scanSamples < scanSampleLimit) {
                                if (!runtime.realCompareLessThan(scanHiPos, scanHiLimit)) { // high bound reached the ceiling
                                    hiDone = true;
                                } else {
                                    _executeSolverReal(variable, scanHiPos, mm, null); // f at the high bound
                                    scanSamples += 1;
                                    if (lastErrorCode == ERROR_NONE and !realIsSpecial(mm)) {
                                        if (hiPrevDefined and (realIsNegative(mm) != realIsNegative(scanHiFprev))) {
                                            realCopy(scanHiPrev, bb); // the previous sample is the lower end of the bracket
                                            realCopy(scanHiFprev, fbb);
                                            realCopy(scanHiPos, aa);
                                            realCopy(mm, faa);
                                            realCopy(aa, bb1);
                                            realCopy(faa, fbb1);
                                            extendRange = false;
                                            scanBracketed = true;
                                        } else {
                                            realCopy(scanHiPos, scanHiPrev); // the current sample becomes the previous sample
                                            realCopy(mm, scanHiFprev);
                                            hiPrevDefined = true;
                                        }
                                    } else {
                                        lastErrorCode = ERROR_NONE;
                                        hiPrevDefined = false;
                                    }
                                    realMultiply(scanHiPos, bracketWidth, scanHiPos, ctxtSolver()); // the high bound ascends by the stage step
                                }
                            }
                        }
                    }
                }
            }
        }

        realSetOne(tol1); // the scan used tol1 for its high bound: back to 1e-120 for the iteration
        tol1.exponent = -120;

        if (scanBracketed) {
            result = SOLVER_RESULT_NORMAL;
        }

        if (result == SOLVER_RESULT_BAD_GUESS) {
            realToReal34(fbb, resZ);
            realToReal34(bb1, resY);
            realToReal34(bb, resX);
            engineNestingDepth -= 1;
            currentSolverNestingDepth -= 1;
            if (currentSolverNestingDepth == 0) {
                clearSystemFlag(FLAG_SOLVING);
            } else if (was_inting) {
                clearSystemFlag(FLAG_SOLVING);
                setSystemFlag(FLAG_INTING);
            }
            return result;
        }

        if (realCompareEqual(fbb, fbb1)) {
            if (getOutOfLevel >= 0) {
                doNudge = true;
                continue :retry;
            } else {
                originallyLevel = true;
            }
        }
        break :retry;
    }

    if (realCompareAbsLessThan(faa, fbb)) {
        realCopy(bb, tmp);
        realCopy(aa, bb);
        realCopy(tmp, aa);
        realCopy(tmp, bb1);
        realCopy(fbb, tmp);
        realCopy(faa, fbb);
        realCopy(tmp, faa);
        realCopy(tmp, fbb1);
    }

    if (realIsZero(faa) or realIsZero(fbb)) { // already is a root?
        engineNestingDepth -= 1;
        currentSolverNestingDepth -= 1;
        if (currentSolverNestingDepth == 0) {
            clearSystemFlag(FLAG_SOLVING);
        } else if (was_inting) {
            clearSystemFlag(FLAG_SOLVING);
            setSystemFlag(FLAG_INTING);
        }
        real34SetZero(resZ);
        real34SetZero(resY);
        realToReal34(if (realIsZero(faa)) aa else bb, resX);

        runtime.convertReal34ToReal34Register(resX, REGISTER_X);
        copySourceRegisterToDestRegister(REGISTER_X, variable);

        return SOLVER_RESULT_NORMAL;
    }

    if ((variable == RESERVED_VARIABLE_CPERONA or variable == RESERVED_VARIABLE_PPERONA) and !scanBracketed) { // the bracket search found no sign change within its sample budget: no root, so return without running the iteration
        engineNestingDepth -= 1;
        currentSolverNestingDepth -= 1;
        if (currentSolverNestingDepth == 0) {
            clearSystemFlag(FLAG_SOLVING);
        } else if (was_inting) {
            clearSystemFlag(FLAG_SOLVING);
            setSystemFlag(FLAG_INTING);
        }
        realToReal34(fbb, resZ);
        realToReal34(bb1, resY);
        realToReal34(bb, resX);
        _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
        real34Copy(resX, registerReal34Ptr(REGISTER_X));
        copySourceRegisterToDestRegister(REGISTER_X, variable);
        return SOLVER_RESULT_OTHER_FAILURE;
    }

    // result of the iteration is delivered via labeled blocks that emulate the
    // C `goto solver_polish_exit` / `goto solver_final_print` targets.
    polish_exit: {
        final_print: {
            // =========== ITERATION START =============
            while (true) {
                loop += 1;
                if (checkHalfSec()) {
                    var ssbuf: [10]u8 = undefined;
                    // strcpy stores the six characters and the terminating NUL;
                    // progressHalfSecUpdate_Integer takes a C string.
                    ssbuf[0..7].* = "Iter: \x00".*;
                    ssbuf[4] = if (currentMethod == SOLVER_METHOD_BRENT) ':' else '=';
                    if (progressHalfSecUpdate_Integer(timed, ssbuf[0..6 :0].ptr, loop, halfSec_clearZ, halfSec_clearT, halfSec_disp)) {
                        var a34: real34_t = undefined;
                        var b34: real34_t = undefined;
                        var fa34: real34_t = undefined;
                        var fb34: real34_t = undefined;
                        realToReal34(aa, &a34);
                        realToReal34(bb, &b34);
                        realToReal34(faa, &fa34);
                        realToReal34(fbb, &fb34);
                        _showProgress(&a34, &b34, &fa34, &fb34);
                    }
                }

                // A key/EXIT, or a nested engine that already aborted: PGM_WAITING
                // survives where lastErrorCode does not.
                if (exitKeyWaiting() or programRunStop == PGM_WAITING) {
                    _ = progressHalfSecUpdate_Integer(force + 1, "Interrupted Iter:", loop, halfSec_clearZ, halfSec_clearT, halfSec_disp);
                    programRunStop = PGM_WAITING;
                    displayCalcErrorMessage(ERROR_SOLVER_ABORT, REGISTER_T);
                    break;
                }

                // No relative width test ends at a root at zero. The first time aa and bb have opposite signs, zero is sampled, and an exact zero there is the root.
                if (!zeroSampled and realIsNegative(aa) != realIsNegative(bb)) {
                    const errorCode: u8 = lastErrorCode;
                    zeroSampled = true;
                    realSetZero(ss);
                    _executeSolverReal(variable, ss, tmp, null);
                    lastErrorCode = errorCode; // an error of the function at zero is discarded with the sample
                    if (realIsZero(tmp)) {
                        realSetZero(bb);
                        fbIsAlmostZero = true;
                        break;
                    }
                }

                // pre-calculation
                if (realIsSpecial(bb2)) {
                    realSubtract(bb, bb1, deltaB, ctxtSolverHi());
                } else {
                    realSubtract(bb1, bb2, deltaB, ctxtSolverHi());
                }
                realSetPositiveSign(deltaB);

                _linearInterpolation(aa, bb, faa, fbb, null, secantSlopeA, ctxtSolverHi());

                // interpolation
                if (!(realCompareEqual(faa, fbb) or realCompareEqual(faa, fbb1) or realCompareEqual(fbb, fbb1))) { // inverse quadratic
                    _linearInterpolation(bb, bb1, fbb, fbb1, null, secantSlopeB, ctxtSolverHi());
                    _inverseQuadraticInterpolation(aa, bb, bb1, faa, fbb, fbb1, ss, ctxtSolverHi());
                } else { // linear interpolation
                    _linearInterpolation(bb, bb1, fbb, fbb1, ss, secantSlopeB, ctxtSolverHi());
                }

                realSubtract(ss, bb, smb, ctxtSolverHi());
                realMultiply(smb, const_2(), smb, ctxtSolverHi());
                realSetPositiveSign(smb);

                realSubtract(bb, bb1, bracketWidth, ctxtSolver());
                realSetPositiveSign(bracketWidth);

                if (currentMethod != SOLVER_METHOD_NEWTON or !newtonInitialized) {
                    // bisection
                    realAdd(aa, bb, mm, ctxtSolver());
                    realMultiply(mm, const_1on2(), mm, ctxtSolver());
                }

                // OPTION_TVM_NEWTON: method selection
                if (option_tvm_newton) {
                    if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0 and
                        (variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_IPONA)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_NPPER)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_PV)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_PMT)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_FV))) and
                        currentMethod != SOLVER_METHOD_NEWTON and loop >= 5)
                    {
                        realSubtract(bb, aa, fullBracket, ctxtSolver());
                        realSetPositiveSign(fullBracket);
                        realDivide(fullBracket, bb, relativeWidth, ctxtSolver());
                        realSetPositiveSign(relativeWidth);

                        var handoff: bool_t = false;
                        if (realGetExponentComp(bb) >= -25) {
                            if (realGetExponentComp(relativeWidth) <= -2) {
                                handoff = true;
                            } else if (realGetExponentComp(relativeWidth) <= 1 and realGetExponentComp(fbb) <= -10) {
                                handoff = true;
                            }
                        } else {
                            if (realGetExponentComp(bracketWidth) <= -35) {
                                handoff = true;
                            }
                        }

                        if (handoff and !newtonDisabled) {
                            currentMethod = SOLVER_METHOD_NEWTON;
                            realCopy(bb, newton_x);
                            newtonInitialized = true;
                        }
                    }
                }

                // next point - select based on current method
                if (option_tvm_newton and currentMethod == SOLVER_METHOD_NEWTON and newtonInitialized) {
                    // Newton step: x_new = x - f(x)/f'(x)
                    realCopy(newton_x, newton_trial);
                    _executeSolverReal(variable, newton_trial, newton_fx, newton_deriv);

                    if (realIsZero(newton_deriv) or realIsSpecial(newton_fx)) {
                        currentMethod = SOLVER_METHOD_BRENT;
                        newtonInitialized = false;
                        bp1 = mm;
                    } else {
                        realDivide(newton_fx, newton_deriv, newton_step, ctxtSolver());
                        realSubtract(newton_x, newton_step, newton_x, ctxtSolver());
                        newton_iter_count += 1;
                        if (newton_iter_count > 12) {
                            realToReal34(newton_fx, resZ);
                            realToReal34(newton_x, resY);
                            realToReal34(newton_x, resX);
                            runtime.convertReal34ToReal34Register(resX, REGISTER_X);
                            copySourceRegisterToDestRegister(REGISTER_X, variable);
                            engineNestingDepth -= 1;
                            currentSolverNestingDepth -= 1;
                            if (currentSolverNestingDepth == 0) {
                                clearSystemFlag(FLAG_SOLVING);
                            }
                            first_newton_iter = true;
                            return SOLVER_RESULT_NORMAL;
                        }

                        realCopy(newton_x, newton_trial);
                        _executeSolverReal(variable, newton_trial, newton_fx, null);
                        bp1 = newton_x;
                    }
                } else {
                    if (extendRange) {
                        realSubtract(bb, aa, tmp, ctxtSolver());
                        realMultiply(tmp, const_2(), tmp, ctxtSolver());
                        realAdd(bb, tmp, ss, ctxtSolver()); // Use ss instead of b
                        bp1 = ss;
                    } else if (realCompareEqual(bb, ss)) {
                        bp1 = mm;
                    } else if (((runtime.realCompareLessThan(aa, ss) and runtime.realCompareLessThan(ss, bb)) or
                        (runtime.realCompareLessThan(bb, ss) and runtime.realCompareLessThan(ss, aa))) and
                        runtime.realCompareLessThan(smb, deltaB))
                    {
                        bp1 = ss;
                    } else {
                        bp1 = mm;
                    }
                }

                // calculation
                _executeSolverReal(variable, bp1, fbp1, null);

                // OPTION_TVM_NEWTON: convergence / divergence
                if (option_tvm_newton and currentMethod == SOLVER_METHOD_NEWTON and newtonInitialized) {
                    if (newton_polish_mode) {
                        newton_polish_count += 1;
                        if (newton_polish_count > 2) {
                            newton_polish_mode = false;
                            if (realCompareAbsLessThan(fbp1, fbb)) {
                                realToReal34(fbp1, resZ);
                                realToReal34(newton_x, resY);
                                realToReal34(newton_x, resX);
                                runtime.convertReal34ToReal34Register(resX, REGISTER_X);
                                copySourceRegisterToDestRegister(REGISTER_X, variable);
                                engineNestingDepth -= 1;
                                currentSolverNestingDepth -= 1;
                                if (currentSolverNestingDepth == 0) {
                                    clearSystemFlag(FLAG_SOLVING);
                                }
                                return SOLVER_RESULT_NORMAL;
                            } else {
                                realToReal34(brent_best_fx, resZ);
                                realToReal34(brent_best_x, resY);
                                realToReal34(brent_best_x, resX);
                                runtime.convertReal34ToReal34Register(resX, REGISTER_X);
                                copySourceRegisterToDestRegister(REGISTER_X, variable);
                                engineNestingDepth -= 1;
                                currentSolverNestingDepth -= 1;
                                if (currentSolverNestingDepth == 0) {
                                    clearSystemFlag(FLAG_SOLVING);
                                }
                                return SOLVER_RESULT_NORMAL;
                            }
                        }
                    }

                    // Is Newton diverging
                    if (!first_newton_iter and realCompareAbsLessThan(prev_fx, fbp1)) {
                        currentMethod = SOLVER_METHOD_BRENT;
                        newtonInitialized = false;
                        newtonDisabled = true;
                        newton_iter_count = 0;
                        first_newton_iter = true;
                        stall_count = 0;
                    } else if (!first_newton_iter and realCompareEqual(newton_x, prev_x)) {
                        realSetOne(tol_converged);
                        tol_converged.exponent = -37;

                        if (realCompareAbsLessThan(fbp1, tol_converged)) {
                            realToReal34(fbp1, resZ);
                            realToReal34(newton_x, resY);
                            realToReal34(newton_x, resX);
                            runtime.convertReal34ToReal34Register(resX, REGISTER_X);
                            copySourceRegisterToDestRegister(REGISTER_X, variable);
                            engineNestingDepth -= 1;
                            currentSolverNestingDepth -= 1;
                            if (currentSolverNestingDepth == 0) {
                                clearSystemFlag(FLAG_SOLVING);
                            }
                            first_newton_iter = true;
                            stall_count = 0;
                            return SOLVER_RESULT_NORMAL;
                        } else {
                            stall_count += 1;
                            if (stall_count >= 3) {
                                currentMethod = SOLVER_METHOD_BRENT;
                                newtonInitialized = false;
                                first_newton_iter = true;
                                stall_count = 0;
                            }
                        }
                    } else {
                        realCopy(fbp1, prev_fx);
                        realCopy(newton_x, prev_x);
                        stall_count = 0;
                        if (!first_newton_iter and realCompareAbsLessThan(fbp1, tolAlmostZero)) {
                            realToReal34(fbp1, resZ);
                            realToReal34(newton_x, resY);
                            realToReal34(newton_x, resX);
                            runtime.convertReal34ToReal34Register(resX, REGISTER_X);
                            copySourceRegisterToDestRegister(REGISTER_X, variable);
                            engineNestingDepth -= 1;
                            currentSolverNestingDepth -= 1;
                            if (currentSolverNestingDepth == 0) {
                                clearSystemFlag(FLAG_SOLVING);
                            }
                            first_newton_iter = true; // Reset for next solve
                            return SOLVER_RESULT_NORMAL;
                        }
                        first_newton_iter = false; // Mark that Newton has now run
                    }
                }

                // Calculate convergence flags (needed for exit conditions)
                var bb_bb1_converged: bool_t = undefined;
                if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0 or graphAccActive) {
                    bb_bb1_converged = WP34S_RelativeError(bb, bb1, tol, ctxtSolver());
                } else if (realCompareAbsLessThan(bb, bb1)) {
                    bb_bb1_converged = WP34S_RelativeError(bb1, bb, tol, ctxtSolver());
                } else {
                    bb_bb1_converged = WP34S_RelativeError(bb, bb1, tol, ctxtSolver());
                }
                const b1_b2_Equal: bool_t = realCompareEqual(bb1, bb2);
                const b_b1_Equal: bool_t = realCompareEqual(bb, bb1);

                // Bracket update - only for Brent method
                if (currentMethod != SOLVER_METHOD_NEWTON or !newtonInitialized) {
                    if (extendRange and (realIsNegative(secantSlopeA) != realIsNegative(secantSlopeB)) and !realIsZero(secantSlopeA) and !realIsZero(secantSlopeB)) {
                        extendRange = false;
                        extremum = (realIsNegative(fbb) == realIsNegative(fbp1));
                    }

                    if (!realIsSpecial(bp1) and !realIsSpecial(fbp1)) {
                        if (extendRange) {
                            if ((realIsNegative(fbb) != realIsNegative(fbp1)) or (realIsNegative(fbb) != realIsNegative(faa))) {
                                extendRange = false;
                                originallyLevel = false;
                            }
                            if ((realIsNegative(faa) == realIsNegative(fbp1)) and realCompareAbsLessThan(fbb, fbp1)) {
                                extendRange = false;
                                originallyLevel = false;
                                extremum = true;
                            }
                        } else if (realIsNegative(faa) == realIsNegative(fbp1)) {
                            realCopy(bb, aa);
                            realCopy(fbb, faa);
                        } else {
                            extendRange = false;
                            extremum = false;
                            if (!realCompareEqual(fbb, faa)) {
                                originallyLevel = false;
                            }
                        }

                        if (realCompareAbsLessThan(faa, fbp1)) {
                            realCopy(bp1, tmp);
                            realCopy(aa, bp1);
                            realCopy(tmp, aa);
                            realCopy(fbp1, tmp);
                            realCopy(faa, fbp1);
                            realCopy(tmp, faa);
                            realCopy(aa, bb);
                            realCopy(faa, fbb);
                        }

                        if (bp1 == ss) {
                            realSetNaN(bb2);
                        } else {
                            realCopy(bb1, bb2);
                        }
                        realCopy(bb, bb1);
                        realCopy(fbb, fbb1);
                        realCopy(bp1, bb);
                        realCopy(fbp1, fbb);
                    } else if (originallyLevel and (realIsInfinite(bb) or realIsInfinite(aa))) {
                        result = SOLVER_RESULT_CONSTANT;
                    } else if (extendRange) {
                        extendRange = false;
                        originallyLevel = false;
                        extremum = true;
                    } else if (realIsNegative(faa) != realIsNegative(fbb)) {
                        result = SOLVER_RESULT_SIGN_REVERSAL;
                    } else {
                        result = SOLVER_RESULT_EXTREMUM;
                    }

                    // Stricter residual tolerance near zero
                    if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0 or graphAccActive) {
                        fbIsAlmostZero = realCompareAbsLessThan(fbb, if (realCompareAbsLessThan(bb, const_1e_16())) tol1 else tolAlmostZero);
                    } else {
                        fbIsAlmostZero = realIsZero(fbb);
                    }

                    if (result != SOLVER_RESULT_NORMAL) {
                        break;
                    }
                }

                var positionConverged: bool_t = bb_bb1_converged;
                if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) == 0 and !graphAccActive and !extendRange) {
                    if (realCompareAbsLessThan(bb, aa)) {
                        positionConverged = WP34S_RelativeError(aa, bb, tol, ctxtSolver());
                    } else {
                        positionConverged = WP34S_RelativeError(bb, aa, tol, ctxtSolver());
                    }
                }

                // End conditions
                if ((!realIsSpecial(bb2) and b1_b2_Equal) and
                    ((extendRange or positionConverged) or extremum))
                {
                    break;
                }
                if (!originallyLevel and ((!extendRange and positionConverged) or
                    (((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0 or graphAccActive) and b_b1_Equal) or fbIsAlmostZero))
                {
                    // OPTION_TVM_NEWTON: hand the converged brent bracket to one
                    // Newton polish step; without the option the loop just ends.
                    if (!option_tvm_newton) {
                        break;
                    } else if (currentMethod == SOLVER_METHOD_BRENT and
                        (currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0 and
                        (variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_IPONA)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_NPPER)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_PV)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_PMT)) or
                            variable == @as(calcRegister_t, @bitCast(RESERVED_VARIABLE_FV))))
                    {
                        currentMethod = SOLVER_METHOD_NEWTON;
                        realCopy(bb, newton_x);
                        newtonInitialized = true;
                        newton_polish_mode = true;
                        newton_polish_count = 0;
                        realCopy(bb, brent_best_x);
                        realCopy(fbb, brent_best_fx);
                        // Don't break - do Newton polish
                    } else if (newton_polish_mode and newton_polish_count > 0) {
                        newton_polish_mode = false;
                        newton_polish_count = 0;
                        if (realCompareAbsLessThan(fbp1, brent_best_fx)) {
                            realToReal34(fbp1, resZ);
                            realToReal34(newton_x, resY);
                            realToReal34(newton_x, resX);
                        } else {
                            realToReal34(brent_best_fx, resZ);
                            realToReal34(brent_best_x, resY);
                            realToReal34(brent_best_x, resX);
                        }
                        break :final_print; // goto solver_polish_exit
                    } else {
                        break;
                    }
                }
                if (loop > (if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0) @as(c_int, 2000) else @as(c_int, 10000))) {
                    result = SOLVER_RESULT_OTHER_FAILURE;
                    break;
                }
            }
            //==== ITER END ====

            _executeSolverReal(variable, bb, tmp, null);
            realToReal34(tmp, resZ);
            realToReal34(bb1, resY);
            realToReal34(bb, resX);
            runtime.convertReal34ToReal34Register(resX, REGISTER_X);
            copySourceRegisterToDestRegister(REGISTER_X, variable);
            break :polish_exit; // goto solver_final_print
        }
        // solver_polish_exit:
        runtime.convertReal34ToReal34Register(resX, REGISTER_X);
        copySourceRegisterToDestRegister(REGISTER_X, variable);
    }

    // solver_final_print:
    if ((extendRange and !originallyLevel) or extremum) {
        result = SOLVER_RESULT_EXTREMUM;
    }

    currentSolverNestingDepth -= 1;
    if (currentSolverNestingDepth == 0) {
        clearSystemFlag(FLAG_SOLVING);
    } else if (was_inting) {
        clearSystemFlag(FLAG_SOLVING);
        setSystemFlag(FLAG_INTING);
    }

    if (fbIsAlmostZero) {
        result = SOLVER_RESULT_NORMAL;
    }

    if (result == SOLVER_RESULT_EXTREMUM) { // Check if the result is really an extremum
        const retainSolvingFlag: bool_t = getSystemFlag(@bitCast(FLAG_SOLVING));
        setSystemFlag(FLAG_SOLVING);
        realCopy(minBracketSpacing, tmp);
        while (true) {
            real34ToReal(resX, resXr);
            real34ToReal(resZ, resZr);
            realAdd(resXr, tmp, aa, ctxtSolver());
            realSubtract(resXr, tmp, bb, ctxtSolver());
            _executeSolverReal(variable, aa, faa, null);
            _executeSolverReal(variable, bb, fbb, null);
            realSubtract(faa, resZr, faa, ctxtSolver());
            realSubtract(fbb, resZr, fbb, ctxtSolver());
            if (realIsSpecial(faa) or realIsSpecial(fbb)) {
                result = SOLVER_RESULT_OTHER_FAILURE;
                break;
            } else if ((currentSolverStatus & SOLVER_STATUS_TVM_APPLICATION) != 0 and (realIsSpecial(aa) or realIsSpecial(bb))) {
                result = SOLVER_RESULT_CONSTANT;
                break;
            } else if (realIsZero(faa) or realIsZero(fbb)) {
                realMultiply(tmp, const_100(), tmp, ctxtSolver());
            } else if (realIsNegative(faa) == realIsNegative(fbb)) { // true extremum
                break;
            } else { // not an extremum
                result = SOLVER_RESULT_OTHER_FAILURE;
                break;
            }
        }
        if (!retainSolvingFlag) {
            clearSystemFlag(FLAG_SOLVING);
        }
    }

    // After the extremum check above, which re-runs the user program: releasing
    // the nesting slot any earlier lets that run start an engine the cap exists
    // to refuse.
    engineNestingDepth -= 1;

    if (result == SOLVER_RESULT_NORMAL and real34IsInfinite(registerReal34Ptr(variable)) and extendRange and real34IsZero(resZ)) {
        result = SOLVER_RESULT_CONSTANT;
    }

    if (lastErrorCode == ERROR_SOLVER_ABORT) {
        result = SOLVER_RESULT_ABORTED;
    }

    return result;
}
