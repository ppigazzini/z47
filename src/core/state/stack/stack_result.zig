// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const real34_sign = @import("real34_sign.zig"); // std-only real34 sign-byte ops

const build_options = @import("stack_state_build_options");
const mutation_owned = @import("stack_mutation.zig");
const memory_owned = @import("../runtime/register_memory.zig");
const undo_owned = @import("stack_undo.zig");

const runtime = @import("../runtime/stack_runtime.zig");
const use_fake_stack_state_harness_surface = build_options.use_fake_stack_state_harness_surface;
const testsuite_build = build_options.is_testsuite_build;

const matrix_header_size_in_blocks: u16 = 1;
const amAngleMask: u32 = 15;
const amDMS: u32 = 3;
const FLAG_CPXRES: u16 = 0x8004;
const ERROR_OVERFLOW_PLUS_INF: u8 = 4;
const ERROR_OVERFLOW_MINUS_INF: u8 = 5;
const TI_FROM_DMS: u8 = 79;
const TI_FROM_HMS: u8 = 82;
const TI_FROM_DATEX: u8 = 84;

const abi = @import("abi"); // shared ABI bindings
const real_t = abi.Real;
const real34_t = abi.Real34;

const complex34_t = abi.Complex34;

extern var significantDigits: u8;
extern var temporaryInformation: u8;

extern fn setRegisterTag(reg: runtime.calcRegister_t, tag: u32) void;
extern fn decQuadIsInfinite(value: *const real34_t) u32;
extern fn decQuadIsZero(value: *const real34_t) u32;
extern fn decimal128ToNumber(source: *const real34_t, destination: *real_t) *real_t;
extern fn convertLongIntegerRegisterToReal34Register(source: runtime.calcRegister_t, destination: runtime.calcRegister_t) void;
extern fn convertShortIntegerRegisterToReal34Register(source: runtime.calcRegister_t, destination: runtime.calcRegister_t) void;
extern fn convertTimeRegisterToReal34Register(source: runtime.calcRegister_t, destination: runtime.calcRegister_t) void;
extern fn convertDateRegisterToReal34Register(source: runtime.calcRegister_t, destination: runtime.calcRegister_t) void;
extern fn convertRealToResultRegister(x: *const real_t, dest: runtime.calcRegister_t, angle: c_int) void;
extern fn setLastintegerBasetoZero() void;
extern fn unitToSIReal(reg: runtime.calcRegister_t) bool;
extern fn checkTimeRange(time34: *const real34_t) void;
extern fn checkDateRange(date34: *const real34_t) void;
extern fn displayCalcErrorMessage(error_code: u8, err_message_register_line: runtime.calcRegister_t) void;
extern fn fnSetFlag(flag: u16) void;
extern var ctxtReal34: abi.RealContext;
extern fn roundToSignificantDigits(source: *const real_t, destination: *real_t, digits: u16, real_context: *abi.RealContext) void;
extern fn decimal128FromNumber(destination: *real34_t, source: *const real_t, real_context: *abi.RealContext) *real34_t;

fn real34ToReal(source: *const real34_t, destination: *real_t) void {
    _ = decimal128ToNumber(source, destination);
}

const registerReal34Ptr = abi.registerReal34;
const registerImag34Ptr = abi.registerImag34;

fn getRegisterAngularMode(reg: runtime.calcRegister_t) u32 {
    return runtime.getRegisterTag(reg) & amAngleMask;
}

fn setRegisterAngularMode(reg: runtime.calcRegister_t, mode: u32) void {
    setRegisterTag(reg, mode);
}

fn real34IsInfinite(value: *const real34_t) bool {
    return decQuadIsInfinite(value) != 0;
}

fn real34IsZero(value: *const real34_t) bool {
    return decQuadIsZero(value) != 0;
}

fn real34IsNegative(value: *const real34_t) bool {
    return real34_sign.isNegative(value);
}

fn real34SetPositiveSign(value: *real34_t) void {
    real34_sign.setPositiveSign(value);
}

fn complex34SizeInBlocks() u16 {
    return runtime.real34SizeInBlocks() * 2;
}

const realMatrixElementsPtr = abi.registerReal34MatrixElements;
const complexMatrixElementsPtr = abi.registerComplex34MatrixElements;

fn realMatrixElementCount(res: runtime.calcRegister_t) usize {
    return ((@as(usize, @intCast(runtime.getRegisterFullSizeInBlocks(res))) - matrix_header_size_in_blocks) / @as(usize, @intCast(runtime.real34SizeInBlocks())));
}

fn complexMatrixElementCount(res: runtime.calcRegister_t) usize {
    return ((@as(usize, @intCast(runtime.getRegisterFullSizeInBlocks(res))) - matrix_header_size_in_blocks) / @as(usize, @intCast(complex34SizeInBlocks())));
}

fn normalizeResultRealRegister(value: *real34_t) void {
    if (real34IsInfinite(value)) {
        displayCalcErrorMessage(
            if (real34IsNegative(value)) ERROR_OVERFLOW_MINUS_INF else ERROR_OVERFLOW_PLUS_INF,
            runtime.REGISTER_Z,
        );
    } else if (real34IsZero(value)) {
        real34SetPositiveSign(value);
    }
}

fn tryToRealComplexZero() bool {
    if (runtime.getRegisterDataType(runtime.REGISTER_X) != runtime.dtComplex34) {
        return false;
    }

    if (!real34IsZero(registerImag34Ptr(runtime.REGISTER_X))) {
        return false;
    }

    // The real part is read out before the register is retyped, and written back
    // through the result converter so the value carries the significant-digit
    // rounding every other real result gets.
    var b: real_t = undefined;
    real34ToReal(registerReal34Ptr(runtime.REGISTER_X), &b);
    convertRealToResultRegister(&b, runtime.REGISTER_X, @bitCast(runtime.amNone));
    return true;
}

fn tryToRealReal34() bool {
    if (runtime.getRegisterDataType(runtime.REGISTER_X) != runtime.dtReal34) {
        return false;
    }

    runtime.copySourceRegisterToDestRegister(runtime.REGISTER_X, runtime.REGISTER_L);
    const tag = runtime.getRegisterTag(runtime.REGISTER_X);
    if (abi.register_tag.expFixed(tag)) {
        // .d clears the fixed exponent first; the angle bits and the Polar bit are kept.
        setRegisterTag(runtime.REGISTER_X, abi.register_tag.withoutExpFixed(tag));
    } else if (getRegisterAngularMode(runtime.REGISTER_X) != runtime.amNone) {
        if (getRegisterAngularMode(runtime.REGISTER_X) == amDMS) {
            temporaryInformation = TI_FROM_DMS;
        }
        setRegisterAngularMode(runtime.REGISTER_X, runtime.amNone);
    }

    return true;
}

fn tryToRealLongInteger() bool {
    if (runtime.getRegisterDataType(runtime.REGISTER_X) != runtime.dtLongInteger) {
        return false;
    }

    runtime.copySourceRegisterToDestRegister(runtime.REGISTER_X, runtime.REGISTER_L);
    convertLongIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
    return true;
}

fn tryToRealShortInteger() bool {
    if (runtime.getRegisterDataType(runtime.REGISTER_X) != runtime.dtShortInteger) {
        return false;
    }

    runtime.copySourceRegisterToDestRegister(runtime.REGISTER_X, runtime.REGISTER_L);
    convertShortIntegerRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
    setLastintegerBasetoZero();
    return true;
}

/// The number in coherent SI base units, kg as the base; UVAL answers the stored
/// number.
fn tryToRealUnitReal34() bool {
    if (comptime !build_options.option_unit_algebra) return false;
    if (runtime.getRegisterDataType(runtime.REGISTER_X) != runtime.dtUnitReal34) {
        return false;
    }

    runtime.copySourceRegisterToDestRegister(runtime.REGISTER_X, runtime.REGISTER_L); // LASTx keeps the unit
    _ = unitToSIReal(runtime.REGISTER_X);
    adjustResult(runtime.REGISTER_X, false, false, runtime.REGISTER_X, -1, -1); // 9E6144 km overflows, as it does in UBASE
    return true;
}

fn tryToRealTime() bool {
    if (runtime.getRegisterDataType(runtime.REGISTER_X) != runtime.dtTime) {
        return false;
    }

    temporaryInformation = TI_FROM_HMS;
    runtime.copySourceRegisterToDestRegister(runtime.REGISTER_X, runtime.REGISTER_L);
    convertTimeRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
    return true;
}

fn tryToRealDate() bool {
    if (runtime.getRegisterDataType(runtime.REGISTER_X) != runtime.dtDate) {
        return false;
    }

    temporaryInformation = TI_FROM_DATEX;
    runtime.copySourceRegisterToDestRegister(runtime.REGISTER_X, runtime.REGISTER_L);
    convertDateRegisterToReal34Register(runtime.REGISTER_X, runtime.REGISTER_X);
    return true;
}

fn reportToRealInvalidType() void {
    displayCalcErrorMessage(runtime.ERROR_INVALID_DATA_TYPE_FOR_OP, runtime.ERR_REGISTER_LINE);
}

// Check the result register for infinities and negative zeroes, one rectangular
// component at a time.
fn adjustRealRegisterComponents(res: runtime.calcRegister_t, result_data_type: u32) void {
    switch (result_data_type) {
        runtime.dtReal34, runtime.dtUnitReal34, runtime.dtTime, runtime.dtDate => normalizeResultRealRegister(registerReal34Ptr(res)),
        runtime.dtComplex34 => {
            normalizeResultRealRegister(registerReal34Ptr(res));
            normalizeResultRealRegister(registerImag34Ptr(res));
        },
        runtime.dtReal34Matrix => {
            const elements = realMatrixElementsPtr(res);
            for (0..realMatrixElementCount(res)) |index| {
                normalizeResultRealRegister(&elements[index]);
            }
        },
        runtime.dtComplex34Matrix => {
            const elements = complexMatrixElementsPtr(res);
            for (0..complexMatrixElementCount(res)) |index| {
                normalizeResultRealRegister(&elements[index].real);
                normalizeResultRealRegister(&elements[index].imag);
            }
        },
        else => {},
    }
}

/// Round one stored Real34 result to the selected significant digits; unchanged
/// when SDIGS is 0 or 34 (registers.c).
pub export fn roundReal34ResultToSignificantDigits(val: *real34_t) callconv(.c) void {
    if (significantDigits > 0 and significantDigits < 34) {
        var tmp: real_t = undefined;
        real34ToReal(val, &tmp);
        roundToSignificantDigits(&tmp, &tmp, significantDigits, &ctxtReal34);
        var rounded: real34_t = undefined;
        _ = decimal128FromNumber(&rounded, &tmp, &ctxtReal34);
        val.* = rounded;
    }
}

// Round the result to the significant-digit setting, one rectangular component
// at a time, matrices element by element. This runs BEFORE the public-result
// check, so an infinity created by SDIGS takes the same special-result route as
// an infinity created by the function.
fn roundResultToSignificantDigits(res: runtime.calcRegister_t, result_data_type: u32) void {
    if (significantDigits == 0 or significantDigits >= 34) {
        return;
    }

    switch (result_data_type) {
        // The real34 leads a unit value, so SDIGS rounds it like any other result.
        runtime.dtReal34, runtime.dtUnitReal34 => roundReal34ResultToSignificantDigits(registerReal34Ptr(res)),
        runtime.dtComplex34 => {
            roundReal34ResultToSignificantDigits(registerReal34Ptr(res));
            roundReal34ResultToSignificantDigits(registerImag34Ptr(res));
        },
        runtime.dtReal34Matrix => {
            const elements = realMatrixElementsPtr(res);
            for (0..realMatrixElementCount(res)) |index| {
                roundReal34ResultToSignificantDigits(&elements[index]);
            }
        },
        runtime.dtComplex34Matrix => {
            const elements = complexMatrixElementsPtr(res);
            for (0..complexMatrixElementCount(res)) |index| {
                roundReal34ResultToSignificantDigits(&elements[index].real);
                roundReal34ResultToSignificantDigits(&elements[index].imag);
            }
        },
        else => {},
    }
}

fn adjustResultArgumentIsComplex(reg: runtime.calcRegister_t) bool {
    if (reg < 0) {
        return false;
    }

    const data_type = runtime.getRegisterDataType(reg);
    return data_type == runtime.dtComplex34 or data_type == runtime.dtComplex34Matrix;
}

pub fn toReal(unused_but_mandatory_parameter: u16) void {
    _ = unused_but_mandatory_parameter;

    if (use_fake_stack_state_harness_surface) {
        if (runtime.tryFnToRealComplexZero()) {
            return;
        }

        if (runtime.tryFnToRealLongInteger()) {
            return;
        }

        if (runtime.tryFnToRealShortInteger()) {
            return;
        }

        if (runtime.tryFnToRealTime()) {
            return;
        }

        if (runtime.tryFnToRealDate()) {
            return;
        }

        if (runtime.tryFnToRealReal34()) {
            return;
        }

        reportToRealInvalidType();
        return;
    }

    if (tryToRealComplexZero()) {
        return;
    }

    if (tryToRealLongInteger()) {
        return;
    }

    if (tryToRealShortInteger()) {
        return;
    }

    if (tryToRealUnitReal34()) {
        return;
    }

    if (tryToRealTime()) {
        return;
    }

    if (tryToRealDate()) {
        return;
    }

    if (tryToRealReal34()) {
        return;
    }

    reportToRealInvalidType();
}

// The testSuite's own error undo. Only the testSuite has it: there a command
// runs without reallyRunFunction, so nothing else puts the stack back. Inside a
// running program no per-step undo snapshot was taken, so there is nothing to
// undo to. The simulator and the firmware leave the undo to reallyRunFunction.
fn undoErroredResult() void {
    if (testsuite_build and runtime.programRunStop != runtime.PGM_RUNNING) {
        undo_owned.undo();
    }
}

pub fn adjustResult(
    res: runtime.calcRegister_t,
    drop_y: bool,
    set_cpx_res: bool,
    op1: runtime.calcRegister_t,
    op2: runtime.calcRegister_t,
    op3: runtime.calcRegister_t,
) void {
    const one_argument_is_complex = adjustResultArgumentIsComplex(op1) or
        adjustResultArgumentIsComplex(op2) or
        adjustResultArgumentIsComplex(op3);

    if (use_fake_stack_state_harness_surface) {
        if (runtime.adjustResultScalarCore(res) or runtime.adjustResultRealMatrixCore(res) or runtime.adjustResultComplexMatrixCore(res)) {
            if (runtime.lastErrorCode != runtime.ERROR_NONE) {
                return;
            }
        } else if (runtime.lastErrorCode != runtime.ERROR_NONE) {
            undoErroredResult();
            return;
        }

        if (set_cpx_res and one_argument_is_complex and runtime.getRegisterDataType(res) != runtime.dtString and !runtime.getSystemFlag(FLAG_CPXRES)) {
            runtime.adjustResultSetCpxRes();
        }

        if (drop_y) {
            mutation_owned.dropY();
        }
        return;
    }

    const result_data_type = runtime.getRegisterDataType(res);

    if (runtime.lastErrorCode == runtime.ERROR_NONE) {
        roundResultToSignificantDigits(res, result_data_type);
    }

    if (!runtime.getSystemFlag(runtime.FLAG_SPCRES) and runtime.lastErrorCode == runtime.ERROR_NONE) {
        adjustRealRegisterComponents(res, result_data_type);
    }

    if (runtime.lastErrorCode == runtime.ERROR_NONE) {
        if (result_data_type == runtime.dtTime) {
            checkTimeRange(registerReal34Ptr(res));
        }
        if (result_data_type == runtime.dtDate) {
            checkDateRange(registerReal34Ptr(res));
        }
    }

    if (runtime.lastErrorCode != runtime.ERROR_NONE) {
        undoErroredResult();
        return;
    }

    // FLAG_CPXRES is one of the refreshStateFlags, so setSystemFlag draws the whole
    // softmenu again for its marker: the flag is written only where it changes.
    if (set_cpx_res and one_argument_is_complex and result_data_type != runtime.dtString and !runtime.getSystemFlag(FLAG_CPXRES)) {
        fnSetFlag(FLAG_CPXRES);
    }

    if (drop_y) {
        mutation_owned.dropY();
    }
}
