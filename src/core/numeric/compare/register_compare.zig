// SPDX-License-Identifier: GPL-3.0-only
// Zig owner for src/c47/mathematics/compare.c and incDec.c.
//
// Canonical exports kept at the C boundary:
//   - fnXLessThan ... fnXNotEqual, fnXAlmostEqual (compare.c)
//   - registerCmp / registerMax / registerMin    (compare.c)
//   - fnDec / fnInc                              (incDec.c)
//   - incDecLonI / incDecReal / incDecShoI       (incDec.c, used by iteration.c)
//
// This file must only be analyzed in product builds (command_wrappers.zig
// imports it only off the fake harness surface): the parity fake runtime
// defines registerMin/registerMax/realCompare* itself.

const std = @import("std");
const abi = @import("abi");
const comparison_reals = @import("comparison_reals.zig");
const math_real_predicates = @import("real_predicates.zig");
const runtime = @import("../command_wrappers/runtime.zig");
const unit_hooks = @import("../units/unit_hooks.zig");
const math_integer_division_cells = @import("../arithmetic/integer_division_cells.zig");
const register_classify = @import("register_classify.zig"); // std-only register-band classification

const calcRegister_t = runtime.calcRegister_t;

// ---- Register numbering (src/c47/defines.h, enum REG_NUMBERS) ----
const FIRST_GLOBAL_REGISTER: u16 = 0;
const LAST_SPARE_REGISTER: u16 = 125; // REGISTER_W
const TEMP_REGISTER_1: u16 = 135;
const FIRST_NAMED_VARIABLE: u16 = 256;
const FIRST_RESERVED_VARIABLE: u16 = 2000;
const LAST_RESERVED_VARIABLE: u16 = 2047; // RESERVED_VARIABLE_LY
const FIRST_LOCAL_REGISTER: u16 = 7000;

const CMP_EXTENSIVE: i32 = 2;
const TI_TRUE: u8 = runtime.TI_FALSE + 1;

const INC_FLAG: u8 = 0;
const DEC_FLAG: u8 = 1;

const COMPARE_MODE_LESS_THAN: u8 = 0x1;
const COMPARE_MODE_EQUAL: u8 = 0x2;
const COMPARE_MODE_LESS_EQUAL: u8 = 0x3;
const COMPARE_MODE_GREATER_THAN: u8 = 0x4;
const COMPARE_MODE_NOT_EQUAL: u8 = 0x5;
const COMPARE_MODE_GREATER_EQUAL: u8 = 0x6;

// ---- Product externs not covered by the shared runtime ----
extern var numberOfNamedVariables: u16;
extern fn badTypeError(reg: calcRegister_t) void;
extern fn compareString(stra: [*c]const u8, strb: [*c]const u8, comparison_type: i32) i32;
extern fn convertShortIntegerRegisterToReal34Register(source: calcRegister_t, destination: calcRegister_t) void;
extern fn convertComplex34MatrixRegisterToComplex34Matrix(regist: calcRegister_t, matrix: *runtime.complex34Matrix_t) void;
extern fn fnSwapX(regist: u16) void;
extern fn decQuadZero(result: *runtime.real34_t) *runtime.real34_t;
// Upstream macro currentNumberOfLocalRegisters expands to
// currentSubroutineLevelData->numberOfLocalRegisters (defines.h); the
// struct layout is abi.SubroutineLevelHeader, shared with
// src/core/state/register_metadata/register_metadata_local_registers.zig.
const subroutine_level_header_t = abi.SubroutineLevelHeader;
extern var currentSubroutineLevelData: ?*subroutine_level_header_t;

fn localRegisterCount() u16 {
    const level = currentSubroutineLevelData orelse return 0;
    return level.numberOfLocalRegisters;
}

// Upstream macro TO_BYTES(CONFIG_SIZE_IN_BLOCKS) over
// sizeof(dtConfigDescriptor_t) == 840 bytes (the layout is replicated with a
// comptime size check in src/shell/store.zig and src/shell/recall.zig).
const config_size_bytes: u32 = 840;

fn asRegister(regist: u16) calcRegister_t {
    return @bitCast(regist);
}

fn bufPrintZ(buffer: []u8, comptime format: []const u8, args: anytype) [:0]const u8 {
    const slice = std.mem.print(buffer[0 .. buffer.len - 1], format, args) catch buffer[0..0];
    buffer[slice.len] = 0;
    return buffer[0..slice.len :0];
}

const registerStringData = abi.registerString;

fn registerConfigData(reg: calcRegister_t) [*]const u8 {
    return abi.registerBytes(reg);
}

fn realCompare(
    operand1: *const runtime.real_t,
    operand2: *const runtime.real_t,
    res: *runtime.real_t,
    real_context: *runtime.realContext_t,
) void {
    _ = runtime.decNumberCompare(res, operand1, operand2, real_context);
}

const realIsPositive = math_real_predicates.realIsPositive;

// ============================================================================
// compare.c
// ============================================================================

fn compareTypeError(regist: calcRegister_t) void {
    runtime.temporaryInformation = runtime.TI_FALSE;
    badTypeError(regist);
}

// Convert tagged real storage to the common unit used for comparison: a time
// in seconds to hours, a tagged angle to the current angular mode, the latter
// at 75 digits when radians are on either side.
fn normaliseRegisterRealForComparison(regist: calcRegister_t, value: *runtime.real_t) void {
    const data_type = runtime.getRegisterDataType(regist);

    if (data_type == runtime.dtTime) {
        runtime.realDivide(value, runtime.z47_math_wrappers_const_3600(), value, &runtime.ctxtReal39);
    } else if (data_type == runtime.dtReal34) {
        const mode = runtime.getRegisterAngularMode(regist);

        if (mode != runtime.amNone and mode != runtime.currentAngularMode) {
            const context = if (mode == runtime.amRadian or runtime.currentAngularMode == runtime.amRadian) &runtime.ctxtReal75 else &runtime.ctxtReal39;
            runtime.convertAngleFromTo(value, mode, runtime.currentAngularMode, context);
        }
    }
}

// Read a real-compatible register and normalise its comparison unit.
fn getRegisterAsComparisonReal(regist: calcRegister_t, value: *runtime.real_t) bool {
    if (!runtime.getRegisterAsAnyRealQuiet(regist, value)) {
        return false;
    }
    normaliseRegisterRealForComparison(regist, value);
    return true;
}

// Compares a Real34 and long-integer pair exactly when the real carries no
// angle, or one in the current unit. True when that comparison applies.
fn compareMixedRealLong(regist1: calcRegister_t, regist2: calcRegister_t, comparison: *i8) bool {
    const type1 = runtime.getRegisterDataType(regist1);
    const type2 = runtime.getRegisterDataType(regist2);
    var value: i32 = undefined;
    const real_register = if (type1 == runtime.dtReal34 and type2 == runtime.dtLongInteger)
        regist1
    else if (type1 == runtime.dtLongInteger and type2 == runtime.dtReal34)
        regist2
    else
        return false;

    const mode = runtime.getRegisterAngularMode(real_register);
    if (mode != runtime.amNone and mode != runtime.currentAngularMode) {
        return false;
    }
    if (!comparison_reals.compareFiniteReal34LongIntegerRegisters(regist1, regist2, &value)) {
        return false;
    }

    comparison.* = @intCast(value);
    return true;
}

pub export fn registerCmp(regist1: calcRegister_t, regist2: calcRegister_t, res: *i8) callconv(.c) bool {
    const type1 = runtime.getRegisterDataType(regist1);
    const type2 = runtime.getRegisterDataType(regist2);

    if (comptime runtime.option_unit_algebra) {
        // Unit values compare as SI absolutes when the dimensions agree, so MIN and
        // MAX pick the winner and keep its own unit.
        var si1: runtime.real_t = undefined;
        var si2: runtime.real_t = undefined;
        var difference: runtime.real_t = undefined;
        switch (unit_hooks.compareOrder(regist1, regist2, &si1, &si2)) {
            abi.units.UNIT_CMP_REFUSED => return false,
            abi.units.UNIT_CMP_OK => {
                _ = runtime.decNumberCompare(&difference, &si1, &si2, &runtime.ctxtReal39);
                res.* = if (runtime.realIsZero(&difference)) 0 else if (realIsPositive(&difference)) 1 else -1;
                return true;
            },
            else => {},
        }
    }

    if (type1 == runtime.dtString and type2 == runtime.dtString) {
        res.* = @truncate(compareString(registerStringData(regist1), registerStringData(regist2), CMP_EXTENSIVE));
    } else if ((type1 == runtime.dtShortInteger or type1 == runtime.dtLongInteger) and
        (type2 == runtime.dtShortInteger or type2 == runtime.dtLongInteger))
    {
        var int1: runtime.mpz_struct = undefined;
        var int2: runtime.mpz_struct = undefined;

        // These should never fail
        if (runtime.getRegisterAsLongIntQuiet(regist1, &int1, null) != @as(c_int, runtime.ERROR_NONE)) {
            runtime.__gmpz_clear(&int1);
            return false;
        }

        if (runtime.getRegisterAsLongIntQuiet(regist2, &int2, null) != 0) {
            runtime.__gmpz_clear(&int2);
            runtime.__gmpz_clear(&int1);
            return false;
        }

        res.* = @truncate(@as(i32, runtime.__gmpz_cmp(&int1, &int2)));
        runtime.__gmpz_clear(&int1);
        runtime.__gmpz_clear(&int2);
    } else {
        var rcmp: runtime.real_t = undefined;
        var real1: runtime.real_t = undefined;
        var real2: runtime.real_t = undefined;

        if (compareMixedRealLong(regist1, regist2, res)) {
            return true;
        }
        if (!getRegisterAsComparisonReal(regist1, &real1) or !getRegisterAsComparisonReal(regist2, &real2)) {
            return false;
        }
        if (runtime.realIsNaN(&real1) or runtime.realIsNaN(&real2)) {
            return false;
        }
        realCompare(&real1, &real2, &rcmp, &runtime.ctxtReal39);
        res.* = if (runtime.realIsZero(&rcmp)) 0 else if (realIsPositive(&rcmp)) 1 else -1;
    }
    return true;
}

// A NaN operand is the answer of both MIN and MAX; between zeros of opposite
// sign MAX takes the positive one and MIN the negative one.
fn registerMinMax(regist1: calcRegister_t, regist2: calcRegister_t, dest: calcRegister_t, maximum: c_int) void {
    var cmp: i8 = undefined;
    var r_min = regist1;
    var r_max = regist2;
    var real1: runtime.real_t = undefined;
    var real2: runtime.real_t = undefined;

    const unit_order = unit_hooks.compareOrder(regist1, regist2, &real1, &real2);
    if (unit_order == abi.units.UNIT_CMP_OK or
        (unit_order == abi.units.UNIT_CMP_NONE and getRegisterAsComparisonReal(regist1, &real1) and getRegisterAsComparisonReal(regist2, &real2)))
    {
        const nan1 = runtime.realIsNaN(&real1);
        const nan2 = runtime.realIsNaN(&real2);

        if (nan1 or nan2) {
            const where = if (nan1 == nan2) regist1 else if (nan1) regist2 else regist1;
            if (where != dest) {
                runtime.copySourceRegisterToDestRegister(where, dest);
            }
            return;
        }

        if (runtime.realIsZero(&real1) and runtime.realIsZero(&real2) and runtime.realIsNegative(&real1) != runtime.realIsNegative(&real2)) {
            const choose_first = if (maximum != 0) realIsPositive(&real1) else runtime.realIsNegative(&real1);
            const where = if (choose_first) regist1 else regist2;
            if (where != dest) {
                runtime.copySourceRegisterToDestRegister(where, dest);
            }
            return;
        }
    }

    if (registerCmp(r_min, r_max, &cmp)) {
        if (cmp == 0 and (dest == regist1 or dest == regist2)) {
            return;
        }
        if (cmp > 0) {
            r_min = regist2;
            r_max = regist1;
        }
        const where = if (maximum != 0) r_max else r_min;
        if (where != dest) {
            runtime.copySourceRegisterToDestRegister(where, dest);
        }
    } else {
        badTypeError(regist1);
    }
}

pub export fn registerMax(regist1: calcRegister_t, regist2: calcRegister_t, dest: calcRegister_t) callconv(.c) void {
    registerMinMax(regist1, regist2, dest, 1);
}

pub export fn registerMin(regist1: calcRegister_t, regist2: calcRegister_t, dest: calcRegister_t) callconv(.c) void {
    registerMinMax(regist1, regist2, dest, 0);
}

// Snapshot the register-address layout for the pure classifier: the fixed band
// constants plus the two live counts read from globals.
fn currentMap() register_classify.RegisterMap {
    return .{
        .first_local = FIRST_LOCAL_REGISTER,
        .local_count = localRegisterCount(),
        .first_named = FIRST_NAMED_VARIABLE,
        .named_count = numberOfNamedVariables,
        .first_reserved = FIRST_RESERVED_VARIABLE,
        .last_reserved = LAST_RESERVED_VARIABLE,
        .first_global = FIRST_GLOBAL_REGISTER,
        .last_spare = LAST_SPARE_REGISTER,
        .temp_1 = TEMP_REGISTER_1,
    };
}

// Encodes two 8-bit type IDs into one 16-bit key (low byte = REGISTER_X type).
// Stays a wrapper so the many comptime typePair(...) switch labels are unchanged.
fn typePair(lo: u32, hi: u32) u16 {
    return register_classify.typePair(lo, hi);
}

fn cmpSign(v: i32) i32 {
    return register_classify.cmpSign(v);
}

fn modeIsEquality(mode: u8) bool {
    return mode == COMPARE_MODE_EQUAL or mode == COMPARE_MODE_NOT_EQUAL;
}

fn isComparableRegister(r: u16) bool {
    return register_classify.isComparable(currentMap(), r);
}

fn cmpToResult(result: i32, mode: u8) void {
    if (result < 0) {
        runtime.setTemporaryInformation((mode & COMPARE_MODE_LESS_THAN) != 0);
    } else if (result > 0) {
        runtime.setTemporaryInformation((mode & COMPARE_MODE_GREATER_THAN) != 0);
    } else {
        runtime.setTemporaryInformation((mode & COMPARE_MODE_EQUAL) != 0);
    }
}

fn compareRealsToTemporaryInformation(a: *const runtime.real_t, b: *const runtime.real_t, mode: u8) void {
    // Ordered comparison and equality are false for NaN; inequality is true.
    if (runtime.realIsNaN(a) or runtime.realIsNaN(b)) {
        runtime.setTemporaryInformation(mode == COMPARE_MODE_NOT_EQUAL);
        return;
    }

    var diff: runtime.real_t = undefined;
    realCompare(a, b, &diff, &runtime.ctxtReal39);

    const cmp: i32 = if (runtime.realIsZero(&diff)) 0 else if (runtime.realIsNegative(&diff)) -1 else 1;
    cmpToResult(cmp, mode);
}

fn compareComplexToTemporaryInformation(
    a: *const runtime.cplx_t,
    b: *const runtime.cplx_t,
    mode: u8,
    regist_for_error: u16,
) void {
    // Complex numbers do not have a total ordering; only == and != are supported
    if (!modeIsEquality(mode)) {
        compareTypeError(asRegister(regist_for_error));
        return;
    }
    const equal = comparison_reals.realCompareEqual(&a.Real, &b.Real) and comparison_reals.realCompareEqual(&a.Imag, &b.Imag);
    runtime.setTemporaryInformation(if (mode == COMPARE_MODE_EQUAL) equal else !equal);
}

fn compareMatrix01(regist: u16, mode: u8, type_x: u32) void {
    var m_cplx: runtime.complex34Matrix_t = undefined;
    var m_real: runtime.real34Matrix_t = undefined;
    var actual_mode: u8 = COMPARE_MODE_NOT_EQUAL;
    var zero34: runtime.real34_t = undefined;
    const r: *const runtime.real34_t = runtime.registerReal34Ptr(asRegister(regist));

    _ = decQuadZero(&zero34);

    // Check for zero and identity matrices
    different: {
        if (type_x == runtime.dtReal34Matrix) {
            runtime.linkToRealMatrixRegister(runtime.REGISTER_X, &m_real);
            const elements: [*]runtime.real34_t = m_real.matrixElements;
            const rows: i32 = m_real.header.matrixRows;
            const columns: i32 = m_real.header.matrixColumns;
            var k: usize = 0;
            var i: i32 = 0;
            while (i < rows) : (i += 1) {
                var j: i32 = 0;
                while (j < columns) : ({
                    j += 1;
                    k += 1;
                }) {
                    if (!comparison_reals.real34CompareEqual(&elements[k], if (i == j) r else &zero34)) {
                        break :different;
                    }
                }
            }
        } else {
            runtime.linkToComplexMatrixRegister(runtime.REGISTER_X, &m_cplx);
            const elements: [*]runtime.complex34_t = m_cplx.matrixElements;
            const rows: i32 = m_cplx.header.matrixRows;
            const columns: i32 = m_cplx.header.matrixColumns;
            var k: usize = 0;
            var i: i32 = 0;
            while (i < rows) : (i += 1) {
                var j: i32 = 0;
                while (j < columns) : ({
                    j += 1;
                    k += 1;
                }) {
                    if (!comparison_reals.real34CompareEqual(&elements[k].real, if (i == j) r else &zero34) or
                        !runtime.real34IsZero(&elements[k].imag))
                    {
                        break :different;
                    }
                }
            }
        }
        actual_mode = COMPARE_MODE_EQUAL;
    }

    runtime.setTemporaryInformation(mode == actual_mode);
}

// In matrices, we consider NaNs to be equal which is counter to normal
fn matrixCompareRealEqual(a: *const runtime.real34_t, b: *const runtime.real34_t) bool {
    return comparison_reals.real34CompareEqual(a, b) or (runtime.real34IsNaN(a) and runtime.real34IsNaN(b));
}

// Both matrices are read in place; a real matrix contributes a zero imaginary
// part to every element.
fn compareMatrices(regist: u16, mode: u8, type_x: u32, type_r: u32) void {
    var x_real: runtime.real34Matrix_t = undefined;
    var r_real: runtime.real34Matrix_t = undefined;
    var x_complex: runtime.complex34Matrix_t = undefined;
    var r_complex: runtime.complex34Matrix_t = undefined;
    var x_rows: i32 = undefined;
    var x_columns: i32 = undefined;
    var r_rows: i32 = undefined;
    var r_columns: i32 = undefined;
    const zero34: *const runtime.real34_t = runtime.z47_math_wrappers_const34_0();

    if (type_x == runtime.dtComplex34Matrix) {
        runtime.linkToComplexMatrixRegister(runtime.REGISTER_X, &x_complex);
        x_rows = x_complex.header.matrixRows;
        x_columns = x_complex.header.matrixColumns;
    } else {
        runtime.linkToRealMatrixRegister(runtime.REGISTER_X, &x_real);
        x_rows = x_real.header.matrixRows;
        x_columns = x_real.header.matrixColumns;
    }
    if (type_r == runtime.dtComplex34Matrix) {
        runtime.linkToComplexMatrixRegister(asRegister(regist), &r_complex);
        r_rows = r_complex.header.matrixRows;
        r_columns = r_complex.header.matrixColumns;
    } else {
        runtime.linkToRealMatrixRegister(asRegister(regist), &r_real);
        r_rows = r_real.header.matrixRows;
        r_columns = r_real.header.matrixColumns;
    }

    if (x_rows == r_rows and x_columns == r_columns) {
        runtime.temporaryInformation = TI_TRUE;
        const element_count: i32 = x_rows * x_columns;
        var i: i32 = 0;
        while (i < element_count) : (i += 1) {
            const index: usize = @intCast(i);
            const x_re: *const runtime.real34_t = if (type_x == runtime.dtComplex34Matrix) &@as([*]runtime.complex34_t, x_complex.matrixElements)[index].real else &@as([*]runtime.real34_t, x_real.matrixElements)[index];
            const x_im: *const runtime.real34_t = if (type_x == runtime.dtComplex34Matrix) &@as([*]runtime.complex34_t, x_complex.matrixElements)[index].imag else zero34;
            const r_re: *const runtime.real34_t = if (type_r == runtime.dtComplex34Matrix) &@as([*]runtime.complex34_t, r_complex.matrixElements)[index].real else &@as([*]runtime.real34_t, r_real.matrixElements)[index];
            const r_im: *const runtime.real34_t = if (type_r == runtime.dtComplex34Matrix) &@as([*]runtime.complex34_t, r_complex.matrixElements)[index].imag else zero34;

            if (!matrixCompareRealEqual(x_re, r_re) or !matrixCompareRealEqual(x_im, r_im)) {
                runtime.temporaryInformation = runtime.TI_FALSE;
                break;
            }
        }
    } else {
        runtime.temporaryInformation = runtime.TI_FALSE;
    }
    if (mode == COMPARE_MODE_NOT_EQUAL) {
        if (runtime.temporaryInformation == TI_TRUE) {
            runtime.temporaryInformation = runtime.TI_FALSE;
        } else {
            runtime.temporaryInformation = TI_TRUE;
        }
    }
}

fn compareRegisters(regist: u16, mode: u8) void {
    // Precondition: only proceed for valid/comparable registers regardless types
    if (!isComparableRegister(regist)) {
        return;
    }
    const x_type = runtime.getRegisterDataType(runtime.REGISTER_X);
    const r_type = runtime.getRegisterDataType(asRegister(regist));
    const type_pair = typePair(x_type, r_type);

    var x: runtime.cplx_t = undefined;
    var r: runtime.cplx_t = undefined;

    // Unit values compare as SI absolutes when the dimensions agree: 12 degC is above
    // 52 degF, as on the HP-48. Mixed dimensions, or one side with no unit, are a type
    // error, and that error alone: TI_FALSE would take the Z line and hide the message.
    switch (unit_hooks.compareOrder(runtime.REGISTER_X, asRegister(regist), &x.Real, &r.Real)) {
        abi.units.UNIT_CMP_OK => {
            compareRealsToTemporaryInformation(&x.Real, &r.Real, mode);
            return;
        },
        abi.units.UNIT_CMP_REFUSED => {
            badTypeError(asRegister(regist));
            return;
        },
        else => {},
    }

    switch (type_pair) {
        // String vs String
        typePair(runtime.dtString, runtime.dtString) => {
            const c = compareString(registerStringData(runtime.REGISTER_X), registerStringData(asRegister(regist)), CMP_EXTENSIVE);
            cmpToResult(c, mode);
        },

        // Config vs Config (equality only)
        typePair(runtime.dtConfig, runtime.dtConfig) => {
            if (!modeIsEquality(mode)) {
                compareTypeError(asRegister(regist));
                return;
            }
            const length = config_size_bytes;
            const order = std.mem.order(u8, registerConfigData(runtime.REGISTER_X)[0..length], registerConfigData(asRegister(regist))[0..length]);
            const c: i32 = switch (order) {
                .lt => -1,
                .eq => 0,
                .gt => 1,
            };
            cmpToResult(cmpSign(c), mode);
        },

        // Matrix vs Matrix (equality only)
        typePair(runtime.dtReal34Matrix, runtime.dtReal34Matrix),
        typePair(runtime.dtComplex34Matrix, runtime.dtComplex34Matrix),
        typePair(runtime.dtReal34Matrix, runtime.dtComplex34Matrix),
        typePair(runtime.dtComplex34Matrix, runtime.dtReal34Matrix),
        => {
            if (!modeIsEquality(mode)) {
                compareTypeError(asRegister(regist));
                return;
            }

            compareMatrices(regist, mode, x_type, r_type);
        },

        // Matrix vs the zero or identity real in TEMP_REGISTER_1 (equality only)
        typePair(runtime.dtReal34Matrix, runtime.dtReal34),
        typePair(runtime.dtComplex34Matrix, runtime.dtReal34),
        => {
            if (regist != TEMP_REGISTER_1 or !modeIsEquality(mode)) {
                compareTypeError(asRegister(regist));
                return;
            }
            compareMatrix01(regist, mode, x_type);
        },

        // Integer pairs (short/long mix)
        typePair(runtime.dtShortInteger, runtime.dtShortInteger),
        typePair(runtime.dtLongInteger, runtime.dtLongInteger),
        typePair(runtime.dtShortInteger, runtime.dtLongInteger),
        typePair(runtime.dtLongInteger, runtime.dtShortInteger),
        => {
            var x_int: runtime.mpz_struct = undefined;
            var r_int: runtime.mpz_struct = undefined;

            if (!runtime.getRegisterAsLongInt(runtime.REGISTER_X, &x_int, null)) {
                runtime.__gmpz_clear(&x_int);
                compareTypeError(runtime.REGISTER_X);
                return;
            }

            if (!runtime.getRegisterAsLongInt(asRegister(regist), &r_int, null)) {
                compareTypeError(asRegister(regist));
                runtime.__gmpz_clear(&r_int);
                runtime.__gmpz_clear(&x_int);
                compareTypeError(runtime.REGISTER_X);
                return;
            }

            cmpToResult(@as(i32, runtime.__gmpz_cmp(&x_int, &r_int)), mode);
            runtime.__gmpz_clear(&r_int);
            runtime.__gmpz_clear(&x_int);
        },

        // (complex, real, shortI, longI) x (complex, real, shortI, longI)
        // with at least one complex/real operand
        typePair(runtime.dtComplex34, runtime.dtComplex34),
        typePair(runtime.dtComplex34, runtime.dtReal34),
        typePair(runtime.dtComplex34, runtime.dtShortInteger),
        typePair(runtime.dtComplex34, runtime.dtLongInteger),
        typePair(runtime.dtReal34, runtime.dtComplex34),
        typePair(runtime.dtReal34, runtime.dtReal34),
        typePair(runtime.dtReal34, runtime.dtShortInteger),
        typePair(runtime.dtReal34, runtime.dtLongInteger),
        typePair(runtime.dtShortInteger, runtime.dtComplex34),
        typePair(runtime.dtShortInteger, runtime.dtReal34),
        typePair(runtime.dtLongInteger, runtime.dtComplex34),
        typePair(runtime.dtLongInteger, runtime.dtReal34),
        => {
            var is_complex = false;
            var comparison: i8 = undefined;

            if (compareMixedRealLong(runtime.REGISTER_X, asRegister(regist), &comparison)) {
                cmpToResult(comparison, mode);
                return;
            }

            // getRegisterAsComplexOrAnyReal sets isComplex to true or leaves it
            // unchanged, effectively implementing a logical OR.
            if (!runtime.getRegisterAsComplexOrAnyReal(runtime.REGISTER_X, &x, &is_complex)) {
                compareTypeError(runtime.REGISTER_X);
                return;
            }
            if (!runtime.getRegisterAsComplexOrAnyReal(asRegister(regist), &r, &is_complex)) {
                compareTypeError(asRegister(regist));
                return;
            }

            normaliseRegisterRealForComparison(runtime.REGISTER_X, &x.Real);
            normaliseRegisterRealForComparison(asRegister(regist), &r.Real);

            if (is_complex) {
                compareComplexToTemporaryInformation(&x, &r, mode, regist);
            } else {
                compareRealsToTemporaryInformation(&x.Real, &r.Real, mode);
            }
        },

        // (time, real, shoI, longI) x (time, real, shoI, longI)
        // short & long integers will be casted as real, see above
        typePair(runtime.dtReal34, runtime.dtTime),
        typePair(runtime.dtTime, runtime.dtReal34),
        typePair(runtime.dtLongInteger, runtime.dtTime),
        typePair(runtime.dtShortInteger, runtime.dtTime),
        typePair(runtime.dtTime, runtime.dtLongInteger),
        typePair(runtime.dtTime, runtime.dtShortInteger),
        typePair(runtime.dtTime, runtime.dtTime),
        => {
            var cannot_be_complex = false;
            if (!runtime.getRegisterAsComplexOrAnyReal(runtime.REGISTER_X, &x, &cannot_be_complex)) {
                compareTypeError(runtime.REGISTER_X);
                return;
            }
            if (!runtime.getRegisterAsComplexOrAnyReal(asRegister(regist), &r, &cannot_be_complex)) {
                compareTypeError(asRegister(regist));
                return;
            }

            normaliseRegisterRealForComparison(runtime.REGISTER_X, &x.Real);
            normaliseRegisterRealForComparison(asRegister(regist), &r.Real);

            compareRealsToTemporaryInformation(&x.Real, &r.Real, mode);
        },

        // Unsupported combinations
        else => {
            compareTypeError(asRegister(regist));
            var message_buffer: [64]u8 = undefined;
            const message = bufPrintZ(&message_buffer, "local register .{f}", .{abi.cZeroPadded(@as(i32, regist) - FIRST_LOCAL_REGISTER, 2)});
            runtime.moreInfoOnError("In function compareRegisters:", message, "is not defined!", null);
        },
    }
}

pub export fn fnXLessThan(regist: u16) callconv(.c) void {
    compareRegisters(regist, COMPARE_MODE_LESS_THAN);
}

pub export fn fnXLessEqual(regist: u16) callconv(.c) void {
    compareRegisters(regist, COMPARE_MODE_LESS_EQUAL);
}

pub export fn fnXGreaterThan(regist: u16) callconv(.c) void {
    compareRegisters(regist, COMPARE_MODE_GREATER_THAN);
}

pub export fn fnXGreaterEqual(regist: u16) callconv(.c) void {
    compareRegisters(regist, COMPARE_MODE_GREATER_EQUAL);
}

pub export fn fnXEqualsTo(regist: u16) callconv(.c) void {
    compareRegisters(regist, COMPARE_MODE_EQUAL);
}

pub export fn fnXNotEqual(regist: u16) callconv(.c) void {
    compareRegisters(regist, COMPARE_MODE_NOT_EQUAL);
}

fn almostEqualMatrix(regist: u16) void {
    if (runtime.getRegisterDataType(runtime.REGISTER_X) == runtime.dtReal34Matrix and
        runtime.getRegisterDataType(asRegister(regist)) == runtime.dtReal34Matrix)
    {
        var x: runtime.real34Matrix_t = undefined;
        var r: runtime.real34Matrix_t = undefined;
        runtime.convertReal34MatrixRegisterToReal34Matrix(runtime.REGISTER_X, &x);
        runtime.convertReal34MatrixRegisterToReal34Matrix(asRegister(regist), &r);
        if (runtime.lastErrorCode != 0) { // a convert ran out of RAM; free locals and return before rounding
            runtime.realMatrixFree(&x);
            runtime.realMatrixFree(&r);
            return;
        }
        math_integer_division_cells.roundRema();
        fnSwapX(regist);
        math_integer_division_cells.roundRema();
        fnSwapX(regist);
        compareRegisters(regist, COMPARE_MODE_EQUAL);
        runtime.convertReal34MatrixToReal34MatrixRegister(&r, asRegister(regist));
        runtime.convertReal34MatrixToReal34MatrixRegister(&x, runtime.REGISTER_X);
        runtime.realMatrixFree(&r);
        runtime.realMatrixFree(&x);
    } else {
        const x_is_cxma = runtime.getRegisterDataType(runtime.REGISTER_X) == runtime.dtComplex34Matrix;
        const r_is_cxma = runtime.getRegisterDataType(asRegister(regist)) == runtime.dtComplex34Matrix;
        var x: runtime.complex34Matrix_t = undefined;
        var r: runtime.complex34Matrix_t = undefined;
        var m: runtime.real34Matrix_t = undefined;

        if (x_is_cxma) {
            convertComplex34MatrixRegisterToComplex34Matrix(runtime.REGISTER_X, &x);
        } else {
            runtime.convertReal34MatrixRegisterToComplex34Matrix(runtime.REGISTER_X, &x);
            runtime.convertReal34MatrixRegisterToReal34Matrix(runtime.REGISTER_X, &m);
        }
        if (r_is_cxma) {
            convertComplex34MatrixRegisterToComplex34Matrix(asRegister(regist), &r);
        } else {
            runtime.convertReal34MatrixRegisterToComplex34Matrix(asRegister(regist), &r);
            runtime.convertReal34MatrixRegisterToReal34Matrix(asRegister(regist), &m);
        }
        if (runtime.lastErrorCode != 0) { // a convert ran out of RAM; free locals and return before rounding
            runtime.complexMatrixFree(&x);
            runtime.complexMatrixFree(&r);
            if (!x_is_cxma or !r_is_cxma) {
                runtime.realMatrixFree(&m);
            }
            return;
        }

        if (x_is_cxma) {
            math_integer_division_cells.roundCxma();
        } else {
            math_integer_division_cells.roundRema();
        }
        fnSwapX(regist);
        if (r_is_cxma) {
            math_integer_division_cells.roundCxma();
        } else {
            math_integer_division_cells.roundRema();
        }
        fnSwapX(regist);

        compareRegisters(regist, COMPARE_MODE_EQUAL);

        if (r_is_cxma) {
            runtime.convertComplex34MatrixToComplex34MatrixRegister(&r, asRegister(regist));
        } else {
            runtime.convertReal34MatrixToReal34MatrixRegister(&m, asRegister(regist));
        }
        if (x_is_cxma) {
            runtime.convertComplex34MatrixToComplex34MatrixRegister(&x, runtime.REGISTER_X);
        } else {
            runtime.convertReal34MatrixToReal34MatrixRegister(&m, runtime.REGISTER_X);
        }

        runtime.complexMatrixFree(&r);
        runtime.complexMatrixFree(&x);
        if (!x_is_cxma or !r_is_cxma) {
            runtime.realMatrixFree(&m);
        }
    }
}

// compare.c takes its snapshot through registerValueConversions.h's
// saveRegisterSnapshot/restoreRegisterSnapshot rather than through a macro pair
// of its own, so every data type is captured -- including dtDate and the ones
// held as a copy of the register's own blocks, which the macro pair dropped.
// The struct is abi.RegisterSnapshot, shared with the owner that writes it.
const snap_t = abi.RegisterSnapshot;
extern fn saveRegisterSnapshot(reg: calcRegister_t, s: *snap_t) callconv(.c) void;
extern fn restoreRegisterSnapshot(reg: calcRegister_t, s: *snap_t) callconv(.c) void;

fn almostEqualScalar(regist: u16, type_pair: u16) void {
    var snap1: snap_t = undefined;
    var snap2: snap_t = undefined;

    // Snapshot real values before rounding
    saveRegisterSnapshot(runtime.REGISTER_X, &snap1);
    saveRegisterSnapshot(asRegister(regist), &snap2);

    switch (type_pair) {
        typePair(runtime.dtComplex34, runtime.dtComplex34),
        typePair(runtime.dtComplex34, runtime.dtReal34),
        typePair(runtime.dtComplex34, runtime.dtShortInteger),
        typePair(runtime.dtComplex34, runtime.dtLongInteger),
        => math_integer_division_cells.roundCplx(),

        typePair(runtime.dtReal34, runtime.dtComplex34),
        typePair(runtime.dtReal34, runtime.dtReal34),
        typePair(runtime.dtReal34, runtime.dtShortInteger),
        typePair(runtime.dtReal34, runtime.dtLongInteger),
        => math_integer_division_cells.roundReal(),

        // when SI vs Real or Complex, cast to real
        typePair(runtime.dtShortInteger, runtime.dtComplex34),
        typePair(runtime.dtShortInteger, runtime.dtReal34),
        => {
            convertShortIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            math_integer_division_cells.roundReal();
        },

        // when LI vs Real or Complex, cast to real
        typePair(runtime.dtLongInteger, runtime.dtComplex34),
        typePair(runtime.dtLongInteger, runtime.dtReal34),
        => {
            runtime.convertLongIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            math_integer_division_cells.roundReal();
        },

        // when time vs Real or longinteger
        typePair(runtime.dtTime, runtime.dtReal34) => {
            math_integer_division_cells.roundTime();
            runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
        },

        typePair(runtime.dtShortInteger, runtime.dtTime) => {
            convertShortIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            runtime.convertReal34RegisterToTimeRegister(runtime.REGISTER_X, runtime.REGISTER_X);
            math_integer_division_cells.roundTime();
            runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
        },

        typePair(runtime.dtLongInteger, runtime.dtTime),
        typePair(runtime.dtReal34, runtime.dtTime),
        => {
            // (LongInteger, Time) falls through to (Real34, Time) in C
            if (type_pair == typePair(runtime.dtLongInteger, runtime.dtTime)) {
                runtime.convertLongIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            }
            runtime.convertReal34RegisterToTimeRegister(runtime.REGISTER_X, runtime.REGISTER_X);
            math_integer_division_cells.roundTime();
            runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
        },

        typePair(runtime.dtTime, runtime.dtShortInteger),
        typePair(runtime.dtTime, runtime.dtLongInteger),
        => {
            math_integer_division_cells.roundTime();
            runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
        },

        typePair(runtime.dtTime, runtime.dtTime) => math_integer_division_cells.roundTime(),

        else => {
            fnSwapX(regist);
            compareTypeError(asRegister(regist));
            restoreRegisterSnapshot(runtime.REGISTER_X, &snap1);
            restoreRegisterSnapshot(asRegister(regist), &snap2);
            return;
        },
    }
    if (regist != TEMP_REGISTER_1) {
        fnSwapX(regist);
        switch (type_pair) {
            typePair(runtime.dtComplex34, runtime.dtComplex34),
            typePair(runtime.dtReal34, runtime.dtComplex34),
            typePair(runtime.dtShortInteger, runtime.dtComplex34),
            typePair(runtime.dtLongInteger, runtime.dtComplex34),
            => math_integer_division_cells.roundCplx(),

            typePair(runtime.dtComplex34, runtime.dtReal34),
            typePair(runtime.dtReal34, runtime.dtReal34),
            typePair(runtime.dtShortInteger, runtime.dtReal34),
            typePair(runtime.dtLongInteger, runtime.dtReal34),
            => math_integer_division_cells.roundReal(),

            // when SI vs Real or Complex, cast to real
            typePair(runtime.dtComplex34, runtime.dtShortInteger),
            typePair(runtime.dtReal34, runtime.dtShortInteger),
            => {
                convertShortIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
                math_integer_division_cells.roundReal();
            },

            // when LI vs Real or Complex, cast to real
            typePair(runtime.dtComplex34, runtime.dtLongInteger),
            typePair(runtime.dtReal34, runtime.dtLongInteger),
            => {
                runtime.convertLongIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
                math_integer_division_cells.roundReal();
            },

            typePair(runtime.dtReal34, runtime.dtTime) => {
                math_integer_division_cells.roundTime();
                runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            },

            typePair(runtime.dtTime, runtime.dtShortInteger) => {
                convertShortIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
                runtime.convertReal34RegisterToTimeRegister(runtime.REGISTER_X, runtime.REGISTER_X);
                math_integer_division_cells.roundTime();
                runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            },

            typePair(runtime.dtTime, runtime.dtLongInteger),
            typePair(runtime.dtTime, runtime.dtReal34),
            => {
                // (Time, LongInteger) falls through to (Time, Real34) in C
                if (type_pair == typePair(runtime.dtTime, runtime.dtLongInteger)) {
                    runtime.convertLongIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
                }
                runtime.convertReal34RegisterToTimeRegister(runtime.REGISTER_X, runtime.REGISTER_X);
                math_integer_division_cells.roundTime();
                runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            },

            typePair(runtime.dtShortInteger, runtime.dtTime),
            typePair(runtime.dtLongInteger, runtime.dtTime),
            => {
                math_integer_division_cells.roundTime();
                runtime.convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
            },

            typePair(runtime.dtTime, runtime.dtTime) => math_integer_division_cells.roundTime(),

            else => {
                fnSwapX(regist);
                compareTypeError(asRegister(regist));
                restoreRegisterSnapshot(runtime.REGISTER_X, &snap1);
                restoreRegisterSnapshot(asRegister(regist), &snap2);
                return;
            },
        }
        fnSwapX(regist);
    }

    compareRegisters(regist, COMPARE_MODE_EQUAL);

    restoreRegisterSnapshot(runtime.REGISTER_X, &snap1);
    restoreRegisterSnapshot(asRegister(regist), &snap2);
}

pub export fn fnXAlmostEqual(regist: u16) callconv(.c) void {
    const x_type = runtime.getRegisterDataType(runtime.REGISTER_X);
    const r_type = runtime.getRegisterDataType(asRegister(regist));
    const type_pair = typePair(x_type, r_type);
    switch (type_pair) {
        typePair(runtime.dtReal34Matrix, runtime.dtReal34Matrix),
        typePair(runtime.dtReal34Matrix, runtime.dtComplex34Matrix),
        typePair(runtime.dtComplex34Matrix, runtime.dtReal34Matrix),
        typePair(runtime.dtComplex34Matrix, runtime.dtComplex34Matrix),
        => almostEqualMatrix(regist),

        typePair(runtime.dtComplex34, runtime.dtComplex34),
        typePair(runtime.dtComplex34, runtime.dtReal34),
        typePair(runtime.dtComplex34, runtime.dtShortInteger),
        typePair(runtime.dtComplex34, runtime.dtLongInteger),
        typePair(runtime.dtReal34, runtime.dtComplex34),
        typePair(runtime.dtReal34, runtime.dtReal34),
        typePair(runtime.dtReal34, runtime.dtShortInteger),
        typePair(runtime.dtReal34, runtime.dtLongInteger),
        typePair(runtime.dtShortInteger, runtime.dtComplex34),
        typePair(runtime.dtShortInteger, runtime.dtReal34),
        typePair(runtime.dtLongInteger, runtime.dtComplex34),
        typePair(runtime.dtLongInteger, runtime.dtReal34),
        typePair(runtime.dtReal34, runtime.dtTime),
        typePair(runtime.dtTime, runtime.dtReal34),
        typePair(runtime.dtLongInteger, runtime.dtTime),
        typePair(runtime.dtTime, runtime.dtLongInteger),
        typePair(runtime.dtShortInteger, runtime.dtTime),
        typePair(runtime.dtTime, runtime.dtShortInteger),
        typePair(runtime.dtTime, runtime.dtTime),
        => almostEqualScalar(regist, type_pair),

        typePair(runtime.dtShortInteger, runtime.dtShortInteger),
        typePair(runtime.dtShortInteger, runtime.dtLongInteger),
        typePair(runtime.dtLongInteger, runtime.dtShortInteger),
        typePair(runtime.dtLongInteger, runtime.dtLongInteger),
        => compareRegisters(regist, COMPARE_MODE_EQUAL), // No need to round

        else => compareTypeError(asRegister(regist)),
    }
}

// ============================================================================
// incDec.c
// ============================================================================

fn incDecError() void {
    runtime.displayCalcErrorMessage(runtime.ERROR_INVALID_DATA_TYPE_FOR_OP, runtime.ERR_REGISTER_LINE);

    runtime.moreInfoOnError("In function incDecError:", "Cannot increment/decrement, incompatible type.", null, null);
}

pub export fn incDecLonI(regist: u16, flag: u8) callconv(.c) void {
    var r: runtime.mpz_struct = undefined;

    runtime.convertLongIntegerRegisterToLongInteger(asRegister(regist), &r);

    if (flag == INC_FLAG) {
        runtime.__gmpz_add_ui(&r, &r, 1);
    } else {
        runtime.__gmpz_sub_ui(&r, &r, 1);
    }

    runtime.convertLongIntegerToLongIntegerRegister(&r, asRegister(regist));

    runtime.__gmpz_clear(&r);
}

// One Real34 step in place, so a value with 34 significant digits moves by
// exactly one.
fn incDecReal34(regist: u16, flag: u8, step: *const runtime.real34_t) void {
    const value = runtime.registerReal34Ptr(asRegister(regist));

    if (flag == INC_FLAG) {
        runtime.real34Add(value, step, value);
    } else {
        runtime.real34Subtract(value, step, value);
    }
}

pub export fn incDecReal(regist: u16, flag: u8) callconv(.c) void {
    incDecReal34(regist, flag, runtime.z47_math_wrappers_const34_1());
}

fn incDecCplx(regist: u16, flag: u8) void {
    incDecReal34(regist, flag, runtime.z47_math_wrappers_const34_1());
}

pub export fn incDecTime(regist: u16, flag: u8) callconv(.c) void {
    // "count hours", value in seconds; step by 1 h = 3600 s to match DSZ/ISZ.
    incDecReal34(regist, flag, runtime.z47_math_wrappers_const34_3600());
}

pub export fn incDecShoI(regist: u16, flag: u8) callconv(.c) void {
    var r_sign: i16 = undefined;
    var r_value: u64 = undefined;

    runtime.convertShortIntegerRegisterToUInt64(asRegister(regist), &r_sign, &r_value);

    if (r_sign != 0) { // register regist negative
        if (flag != INC_FLAG) {
            r_value +%= 1;
        } else {
            r_value -%= 1;
        }
    } else { // register regist positive
        if (flag == INC_FLAG) {
            r_value +%= 1;
        } else {
            r_value -%= 1;
        }
    }

    runtime.convertUInt64ToShortIntegerRegister(r_sign, r_value, runtime.getRegisterTag(asRegister(regist)), asRegister(regist));
}

// Mirrors the incDec dispatch table from upstream incDec.c.
fn incDecDispatch(regist: u16, flag: u8) void {
    switch (runtime.getRegisterDataType(asRegister(regist))) {
        runtime.dtLongInteger => incDecLonI(regist, flag),
        runtime.dtReal34 => incDecReal(regist, flag),
        runtime.dtComplex34 => incDecCplx(regist, flag),
        runtime.dtTime => incDecTime(regist, flag),
        runtime.dtShortInteger => incDecShoI(regist, flag),
        else => incDecError(),
    }
}

fn retainedIncDec(regist: u16, flag: u8, comptime function_name: [:0]const u8) void {
    if (@as(u32, regist) < @as(u32, FIRST_LOCAL_REGISTER) + localRegisterCount()) {
        // The value steps, the unit expression stays.
        const saved_unit = unit_hooks.stripToReal(asRegister(regist));
        incDecDispatch(regist, flag);
        unit_hooks.rewrap(asRegister(regist), saved_unit);
    } else {
        var message_buffer: [64]u8 = undefined;
        const message = bufPrintZ(&message_buffer, "local register .{f}", .{abi.cZeroPadded(@as(i32, regist) - FIRST_LOCAL_REGISTER, 2)});
        runtime.moreInfoOnError("In function " ++ function_name ++ ":", message, "is not defined!", null);
    }
}

pub export fn fnDec(regist: u16) callconv(.c) void {
    retainedIncDec(regist, DEC_FLAG, "fnDec");
}

pub export fn fnInc(regist: u16) callconv(.c) void {
    retainedIncDec(regist, INC_FLAG, "fnInc");
}
