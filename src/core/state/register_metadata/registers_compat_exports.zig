// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("abi");
const register_runtime = @import("register_metadata_runtime.zig");
const reg_param_product = @import("../runtime/stack_runtime_reg_param_product.zig");
const product_real = @import("../runtime/stack_runtime_product_real.zig");
const stack_runtime = @import("../runtime/stack_runtime.zig");
const register_metadata_variables = @import("register_metadata_variables.zig");
const payload_owned = @import("register_metadata_payload.zig");
const codec = @import("register_descriptor_codec.zig"); // std-only descriptor bit-field codec

// The parity harness links register_metadata_oracle.c, which defines its own
// allReservedVariables fixture table. In that build the Zig owner must not also
// export the symbol or the link fails with a duplicate definition. In the
// product build the Zig table is the sole definition consumed by the runtime
// helper C and the Zig variable accessors.

const SCREEN_WIDTH: i16 = 400; // defines.h

const register_descriptor_t = u32;
const register_header_t = abi.RegisterHeader;

// reservedVariableDescStr_t centralized in abi (oracle-verified == C).
const reserved_variable_desc_t = abi.ReservedVariableDescStr;

const reserved_variable_header_t = abi.ReservedVariableHeader;

const reserved_variable_count: usize = @intCast(register_runtime.LAST_RESERVED_VARIABLE - register_runtime.FIRST_RESERVED_VARIABLE + 1);

const INDPM_REGISTER: u16 = 1;
const INDPM_FLAG: u16 = 2;
const INDPM_LABEL: u16 = 3;
const INDPM_MENU: u16 = 4;

const LAST_LOCAL_LABEL: i16 = 123;
const FIRST_LOCAL_FLAG: i16 = 112;
const LAST_LOCAL_FLAG: i16 = 143;
const FLAG_M: i16 = 211;
const LAST_SPARE_REGISTERS_IN_KS_CODE: i16 = 224;
const FIRST_GLOBAL_REGISTER_IN_KS_CODE: i16 = 0;
const LAST_GLOBAL_REGISTER_IN_KS_CODE: i16 = 111;
const FIRST_LOCAL_REGISTER_IN_KS_CODE: i16 = 112;
const FIRST_STAT_REGISTER_IN_KS_CODE: i16 = 211;
const NUMBER_OF_LOCAL_REGISTERS: i16 = 99;

const FAILED_INDIRECTION: i16 = 9999;

const dtLongInteger = stack_runtime.dtLongInteger;
const dtReal34 = stack_runtime.dtReal34;
const dtString = stack_runtime.dtString;
const dtShortInteger = stack_runtime.dtShortInteger;

const ERROR_NONE = stack_runtime.ERROR_NONE;
const ERROR_OUT_OF_RANGE = stack_runtime.ERROR_OUT_OF_RANGE;
const ERROR_INVALID_DATA_TYPE_FOR_OP = stack_runtime.ERROR_INVALID_DATA_TYPE_FOR_OP;

const ALL_LABELS: u8 = 0; // namedLabels_t: search local then global
extern fn findNamedLabel(label_name: [*:0]const u8, label_type: u8) stack_runtime.calcRegister_t;
extern fn findMenu(menu_name: [*:0]const u8) i16;
extern fn convertShortIntegerRegisterToUInt64(reg: stack_runtime.calcRegister_t, sign: *i16, value: *u64) void;

// The word-size mask updateShortIntegerMasks() derives. Owned by
// core/state/scalars/calc_mode_state.zig; read here only.
extern var shortIntegerMask: u64;

const FIRST_GLOBAL_REGISTER: stack_runtime.calcRegister_t = 0;
const C47_NULL: u16 = 65535; // defines.h: the null register-data pointer

/// Port of registers.c `clampShortIntegerRegistersToWordSize`.
///
/// FOUND MISSING by the differential: compiling c43's saveRestoreCalcState.c as
/// the calc-state oracle left this symbol undefined, because the registers.c port
/// never carried it and z47's `doLoad` / `doLoadDataFile` called only its
/// companion `updateShortIntegerMasks()`. c43 calls the pair. Without the clamp,
/// a state or data file that reassigns `shortIntegerWordSize` -- an older build
/// that let a bit escape the word, or a hand-crafted OTHER_CONFIGURATION_STUFF
/// section -- leaves out-of-range bits live in every short-integer register, and
/// every later short-integer operation reads them.
///
/// Masks every register class that can hold a short integer: the whole global
/// block (numbered, stack, stat, spare, saved-stack, temp), the allocated named
/// variables, and the allocated local registers. A register of a base outside 2
/// to 16 is cleared with the error: backup.cfg restores the raw header,
/// restoreRegister() refuses the base before it is stored.
pub export fn clampShortIntegerRegistersToWordSize() void {
    var regist: stack_runtime.calcRegister_t = FIRST_GLOBAL_REGISTER;
    while (regist <= stack_runtime.LAST_GLOBAL_REGISTER) : (regist += 1) {
        clampShortIntegerRegister(regist);
    }

    var i: u16 = 0;
    while (i < register_runtime.numberOfNamedVariables) : (i += 1) {
        clampShortIntegerRegister(register_runtime.FIRST_NAMED_VARIABLE + @as(stack_runtime.calcRegister_t, @intCast(i)));
    }

    var local: u8 = 0;
    const local_count = stack_runtime.currentLocalRegisterCount();
    while (local < local_count) : (local += 1) {
        clampShortIntegerRegister(stack_runtime.FIRST_LOCAL_REGISTER + @as(stack_runtime.calcRegister_t, local));
    }
}

const ERROR_INVALID_INTEGER_INPUT: u8 = 9;

fn clampShortIntegerRegister(regist: stack_runtime.calcRegister_t) void {
    if (stack_runtime.getRegisterDataType(regist) != dtShortInteger) return;
    // REGISTER_SHORT_INTEGER_DATA(a) is `(uint64_t *)getRegisterDataPointer(a)`.
    // A dtShortInteger register always has a payload, so a null here would be the
    // descriptor lying about the type -- let it trap rather than silently skip.
    const ptr: *align(1) u64 = abi.registerShortInteger(regist);
    ptr.* &= shortIntegerMask;
    // PC_BUILD: backup.cfg, which only the simulator restores.
    if (comptime builtin.target.os.tag != .freestanding) {
        const base = stack_runtime.getRegisterTag(regist); // getRegisterShortIntegerBase
        if (!abi.config_bounds.isShortIntegerBase(base)) {
            stack_runtime.displayCalcErrorMessage(ERROR_INVALID_INTEGER_INPUT, stack_runtime.ERR_REGISTER_LINE);
            if (comptime extra_info) {
                _ = sprintf(errorMessage, "base %u refused for register %d, the base of the integer must be from 2 to 16!", @as(c_uint, base), @as(c_int, regist));
                moreInfoOnError("In function clampShortIntegerRegister:", errorMessage, null, null);
            }
            stack_runtime.clearRegister(regist);
        }
    }
}

// Indirect-addressing support: constants, runtime globals, and the long-integer
// boundary used by the ported indirectAddressing resolver below.
const FLAG_W: i16 = 224;
const INVALID_MENU: i16 = 3536; // items.h: LAST_ITEM
const ERROR_LABEL_NOT_FOUND: u8 = 6;
const ERROR_ENTER_NEW_NAME: u8 = 26;
const ERROR_UNDEF_SOURCE_VAR: u8 = 36;
const ERROR_UNDEF_MENU: u8 = 59;

extern var lastErrorCode: u8;
extern fn convertLongIntegerRegisterToLongInteger(regist: stack_runtime.calcRegister_t, result: *stack_runtime.longInteger_t) void;
extern fn __gmpz_cmp_si(op: *const stack_runtime.longInteger_t, value: c_long) c_int;
extern fn __gmpz_cmp_ui(op: *const stack_runtime.longInteger_t, value: c_ulong) c_int;
extern fn __gmpz_get_ui(op: *const stack_runtime.longInteger_t) c_ulong;
extern fn __gmpz_clear(op: *stack_runtime.longInteger_t) void;

// EXTRA_INFO_ON_CALC_ERROR: indirectAddressing's nine console hints, and the
// errorMessage / tmpString formatting that builds them, are compiled out on the
// firmware and in the testSuite. The testSuite shares the simulator's target, so
// only the build option can tell the two apart.
const extra_info: bool = @import("register_metadata_build_options").extra_info_on_calc_error;
const ERROR_MESSAGE_LENGTH: i32 = 512;
const noBaseOverride: u8 = 0;

extern var tmpString: [*c]u8;
extern fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void;
extern fn shortIntegerToDisplayString(regist: stack_runtime.calcRegister_t, display_string: [*]u8, determine_font: bool, base_override: u8, max_width: i16) void;

fn indirectError(error_code: u8) i16 {
    stack_runtime.displayCalcErrorMessage(error_code, stack_runtime.ERR_REGISTER_LINE);
    return FAILED_INDIRECTION;
}

/// Close one of the three register-value refusals. The renderer has just put the
/// value's text into errorMessage; the sentence around it is the same whichever
/// data type produced it, and it is built in tmpString because errorMessage is
/// still holding the value.
fn indirectValueHint(regist: stack_runtime.calcRegister_t) void {
    _ = sprintf(tmpString, "register %d = %s:", @as(c_int, regist), errorMessage);
    moreInfoOnError("In function indirectAddressing:", tmpString, "this value is negative or too big!", null);
}

/// The hints that are one already-formatted sentence in errorMessage, with
/// nothing after it.
fn indirectMessageHint() void {
    moreInfoOnError("In function indirectAddressing:", errorMessage, null, null);
}
extern fn realCompareAbsLessThan(number1: *const product_real.ProductReal, number2: *const product_real.ProductReal) bool;
extern fn realToIntegralValue(source: *const product_real.ProductReal, destination: *product_real.ProductReal, mode: product_real.product_rounding_t, real_context: *product_real.ProductRealContext) void;
extern fn realToInt32C47(source: *const product_real.ProductReal, err: ?*bool) i32;

fn makeDescriptor(pointer_to_data: u16, data_type: u8, tag: u8, read_only: u8, not_used: u8) u32 {
    const bits: abi.RegisterHeaderBits = .{
        .pointerToRegisterData = pointer_to_data,
        .dataType = @intCast(data_type),
        .tag = tag,
        .readOnly = @intCast(read_only),
        .notUsed = @intCast(not_used),
    };
    return @bitCast(bits);
}

fn desc(comptime text: []const u8) reserved_variable_desc_t {
    comptime {
        if (text.len >= 28) @compileError("reserved variable description too long");
    }

    var out: [28]u8 = @splat(0);
    inline for (text, 0..) |ch, i| {
        out[i] = ch;
    }
    return .{ .Desc = out };
}

fn regName(a: u8, b: u8, c: u8, d: u8, e: u8, f: u8, g: u8, h: u8) [8]u8 {
    return .{ a, b, c, d, e, f, g, h };
}

fn makeReserved(pointer_to_data: u16, data_type: u8, tag: u8, read_only: u8, not_used: u8, name: [8]u8) reserved_variable_header_t {
    return .{
        .header = .{ .descriptor = makeDescriptor(pointer_to_data, data_type, tag, read_only, not_used) },
        .reservedVariableName = name,
    };
}

fn regKStoC(reg_ks: i16) i16 {
    const stat_or_spare: i16 = if (FIRST_STAT_REGISTER_IN_KS_CODE <= reg_ks and reg_ks <= LAST_SPARE_REGISTERS_IN_KS_CODE) 1 else 0;
    const local: i16 = if (FIRST_LOCAL_REGISTER_IN_KS_CODE <= reg_ks and reg_ks <= FIRST_LOCAL_REGISTER_IN_KS_CODE + NUMBER_OF_LOCAL_REGISTERS - 1) 1 else 0;

    return reg_ks -
        stat_or_spare * NUMBER_OF_LOCAL_REGISTERS +
        local * (@as(i16, stack_runtime.FIRST_LOCAL_REGISTER) - FIRST_LOCAL_REGISTER_IN_KS_CODE);
}

fn registerReal34Ptr(reg: stack_runtime.calcRegister_t) *product_real.ProductReal34 {
    return abi.registerReal34(reg);
}

fn registerStringData(reg: stack_runtime.calcRegister_t) [*c]const u8 {
    const bytes = abi.registers.getRegisterDataPointer(reg) orelse return "";
    return bytes + 4;
}

fn parseRealRegisterToNonNegativeInt(reg: stack_runtime.calcRegister_t, max_value: i16, value_out: *i16) bool {
    var x: product_real.ProductReal = undefined;
    var integer_part: product_real.ProductReal = undefined;
    var max_plus_one: product_real.ProductReal = undefined;

    product_real.productReal34ToReal(registerReal34Ptr(reg), &x);
    product_real.productUInt32ToReal(@intCast(@as(i32, max_value) + 1), &max_plus_one);

    if (!realCompareAbsLessThan(&x, &max_plus_one)) {
        return false;
    }
    // registers.c refuses on real34CompareLessThan(value, const34_0), a decimal
    // comparison: -0 compares EQUAL to zero and is accepted, yielding index 0. The
    // sign bit alone is set for -0 too, so it cannot stand in for the comparison.
    if (product_real.productRealIsNegative(&x) and !product_real.productRealIsZero(&x)) {
        return false;
    }

    realToIntegralValue(&x, &integer_part, product_real.PRODUCT_DEC_ROUND_DOWN, product_real.realContext39());
    value_out.* = @intCast(realToInt32C47(&integer_part, null));
    return true;
}

pub export const varDescr: [reserved_variable_count]reserved_variable_desc_t = .{
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
    desc(" Future Value ="),
    desc(" I%YR = APR ="),
    desc(" n pay periods ="),
    desc(" Pay periods YR ="),
    desc(" Payment ="),
    desc(" Present Value ="),
    desc(" Interest per period ="),
    desc(""),
    desc(""),
    desc(" Compounding periods YR ="),
    desc(""),
    desc(""),
    desc(""),
    desc(""),
};

// Upstream declares this `TO_QSPI const reservedVariableHeader_t
// allReservedVariables[]` (registers.c): the table is read-only -- callers read
// .header.pointerToRegisterData and write *through* it, never into the entry --
// so it belongs in flash, not RAM. Declaring it `var` here put 576 bytes into
// .data, which on the DM42 shares the 8Kb below the DMCP system data block with
// .bss. Every consumer already binds it as `extern const`.
// 0-25 are the LETTERED reserved variables. Their pointerToRegisterData is
// C47_NULL, not 0: registers.c reads it as "this entry owns no payload", and
// reservedAllowsDataTypeWrite refuses a data-type write on exactly that test. A 0
// here would make every lettered reserved variable look writable, and block 0 of
// the RAM slab look like its payload.
pub const allReservedVariables: [reserved_variable_count]reserved_variable_header_t = .{
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'X', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'Y', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'Z', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'T', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'A', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'B', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'C', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'D', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'L', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'I', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'J', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'K', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'M', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'N', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'P', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'Q', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'R', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'S', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'E', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'F', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'G', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'H', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'O', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'U', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'V', 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 0, regName(1, 'W', 0, 0, 0, 0, 0, 0)),
    // 26-30: c43's RESERVED_VARIABLE_SPARE1..5 -- removed variables kept as
    // placeholders so the named block below never moves. `notUsed = 1` and an
    // empty name are what make them unreachable by name lookup and unwritable.
    // registers.c names none of the five, so no name lookup lands on one.
    makeReserved(C47_NULL, 0, 0, 0, 1, regName(0, 0, 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 1, regName(0, 0, 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 1, regName(0, 0, 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 1, regName(0, 0, 0, 0, 0, 0, 0, 0)),
    makeReserved(C47_NULL, 0, 0, 0, 1, regName(0, 0, 0, 0, 0, 0, 0, 0)),
    makeReserved(0, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(3, 'A', 'C', 'C', 0, 0, 0, 0)),
    makeReserved(4, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(5, 161, 145, 'L', 'i', 'm', 0, 0)),
    makeReserved(8, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(5, 161, 147, 'L', 'i', 'm', 0, 0)),
    makeReserved(12, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(2, 'F', 'V', 0, 0, 0, 0, 0)),
    makeReserved(16, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(4, 'I', '%', '/', 'a', 0, 0, 0)),
    makeReserved(20, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(5, 'N', 'P', 'P', 'E', 'R', 0, 0)),
    makeReserved(24, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(6, 'P', 'P', 'E', 'R', '/', 'a', 0)),
    makeReserved(28, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(3, 'P', 'M', 'T', 0, 0, 0, 0)),
    makeReserved(32, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(2, 'P', 'V', 0, 0, 0, 0, 0)),
    makeReserved(36, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(2, 'i', '%', 0, 0, 0, 0, 0)),
    makeReserved(40, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(3, 161, 145, 'X', 0, 0, 0, 0)),
    makeReserved(44, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(3, 161, 147, 'X', 0, 0, 0, 0)),
    makeReserved(48, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(6, 'C', 'P', 'E', 'R', '/', 'a', 0)),
    makeReserved(52, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(5, 161, 145, 'E', 'S', 'T', 0, 0)),
    makeReserved(56, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(5, 161, 147, 'E', 'S', 'T', 0, 0)),
    makeReserved(60, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(3, 161, 145, 'Y', 0, 0, 0, 0)),
    makeReserved(64, @intCast(dtReal34), @intCast(stack_runtime.amNone), 0, 0, regName(3, 161, 147, 'Y', 0, 0, 0, 0)),
};

comptime {
    @export(&allReservedVariables, .{ .name = "allReservedVariables" });
}

// registerLetter[] (registers.c): the letter each lettered register X..W is
// named by, one entry per register from REGISTER_X to REGISTER_W in register
// order, as a two-byte C string (registerLetter_t is that string and nothing
// else, so the table is [26][2]u8). The softmenu owner reads it to mark the
// alpha register's key.
pub const registerLetter: [26][2]u8 = .{
    .{ 'X', 0 },
    .{ 'Y', 0 },
    .{ 'Z', 0 },
    .{ 'T', 0 },
    .{ 'A', 0 },
    .{ 'B', 0 },
    .{ 'C', 0 },
    .{ 'D', 0 },
    .{ 'L', 0 },
    .{ 'I', 0 },
    .{ 'J', 0 },
    .{ 'K', 0 },
    .{ 'M', 0 },
    .{ 'N', 0 },
    .{ 'P', 0 },
    .{ 'Q', 0 },
    .{ 'R', 0 },
    .{ 'S', 0 },
    .{ 'E', 0 },
    .{ 'F', 0 },
    .{ 'G', 0 },
    .{ 'H', 0 },
    .{ 'O', 0 },
    .{ 'U', 0 },
    .{ 'V', 0 },
    .{ 'W', 0 },
};

comptime {
    @export(&registerLetter, .{ .name = "registerLetter" });
}

pub export fn getRegParam(f: ?*bool, s: *u16, n: *u16, d: ?*u16) u8 {
    return reg_param_product.getRegParamProduct(f, s, n, d, stack_runtime.currentLocalRegisterCount());
}

/// Tests a numeric indirect-register parameter against the allocated public
/// ranges: the numbered and lettered registers, the allocated local registers,
/// the stat and spare registers, and the allocated named variables.
fn isValidIndirectRegisterParam(value: i16) bool {
    const local_count: i16 = @intCast(stack_runtime.currentLocalRegisterCount());
    const named_count: i16 = @intCast(register_runtime.numberOfNamedVariables);
    return (value >= FIRST_GLOBAL_REGISTER_IN_KS_CODE and value <= LAST_GLOBAL_REGISTER_IN_KS_CODE) or
        (value >= FIRST_LOCAL_REGISTER_IN_KS_CODE and value < FIRST_LOCAL_REGISTER_IN_KS_CODE + local_count) or
        (value >= FIRST_STAT_REGISTER_IN_KS_CODE and value <= LAST_SPARE_REGISTERS_IN_KS_CODE) or
        (value >= register_runtime.FIRST_NAMED_VARIABLE and value < register_runtime.FIRST_NAMED_VARIABLE + named_count);
}

pub export fn indirectAddressing(regist: stack_runtime.calcRegister_t, parameter_type: u16, min_value: i16, max_value_in: i16, try_allocate: bool) i16 {
    return indirectAddressingReal(regist, parameter_type, min_value, max_value_in, try_allocate);
}

fn indirectAddressingReal(regist: stack_runtime.calcRegister_t, parameter_type: u16, min_value: i16, max_value_in: i16, try_allocate: bool) i16 {
    const named_count: i16 = @intCast(register_runtime.numberOfNamedVariables);
    var max_value: i16 = max_value_in;
    switch (parameter_type) {
        INDPM_REGISTER => max_value = register_runtime.FIRST_NAMED_VARIABLE + named_count - 1,
        INDPM_FLAG => max_value = FLAG_W,
        INDPM_LABEL => max_value = LAST_LOCAL_LABEL,
        else => {},
    }

    var value: i16 = undefined;
    var is_valid_alpha = false;
    const data_type = stack_runtime.getRegisterDataType(regist);
    const local_count: i16 = @intCast(stack_runtime.currentLocalRegisterCount());

    if (regist >= stack_runtime.FIRST_LOCAL_REGISTER + local_count and
        (regist < register_runtime.FIRST_NAMED_VARIABLE or
            regist >= register_runtime.FIRST_NAMED_VARIABLE + named_count))
    {
        const code = indirectError(ERROR_OUT_OF_RANGE);
        if (comptime extra_info) {
            // registers.c subtracts in int, so a target below the local band is
            // named with a negative number.
            _ = sprintf(errorMessage, "local indirection register .%02d", @as(c_int, regist) - @as(c_int, stack_runtime.FIRST_LOCAL_REGISTER));
            moreInfoOnError("In function indirectAddressing:", errorMessage, "is not defined!", null);
        }
        return code;
    } else if (data_type == dtReal34 and parameter_type != INDPM_MENU) {
        if (real34IsSpecial(registerReal34Ptr(regist)) or !parseRealRegisterToNonNegativeInt(regist, max_value, &value)) {
            const code = indirectError(ERROR_OUT_OF_RANGE);
            if (comptime extra_info) {
                real34ToString(registerReal34Ptr(regist), errorMessage);
                indirectValueHint(regist);
            }
            return code;
        }
    } else if (data_type == dtLongInteger and parameter_type != INDPM_MENU) {
        var long_value: stack_runtime.longInteger_t = undefined;
        convertLongIntegerRegisterToLongInteger(regist, &long_value);
        if (__gmpz_cmp_si(&long_value, 0) < 0 or __gmpz_cmp_ui(&long_value, @intCast(max_value)) > 0) {
            const code = indirectError(ERROR_OUT_OF_RANGE);
            if (comptime extra_info) {
                longIntegerToAllocatedString(&long_value, errorMessage, ERROR_MESSAGE_LENGTH);
                indirectValueHint(regist);
            }
            __gmpz_clear(&long_value);
            return code;
        }
        value = @intCast(__gmpz_get_ui(&long_value));
        __gmpz_clear(&long_value);
    } else if (data_type == dtShortInteger and parameter_type != INDPM_MENU) {
        var raw_value: u64 = undefined;
        var sign: i16 = undefined;
        convertShortIntegerRegisterToUInt64(regist, &sign, &raw_value);
        if (sign == 1 or raw_value > 180) {
            const code = indirectError(ERROR_OUT_OF_RANGE);
            if (comptime extra_info) {
                shortIntegerToDisplayString(regist, errorMessage, false, noBaseOverride, SCREEN_WIDTH);
                indirectValueHint(regist);
            }
            return code;
        }
        value = @intCast(raw_value);
    } else if (data_type == dtString and parameter_type == INDPM_REGISTER) {
        value = if (try_allocate)
            register_metadata_variables.findOrAllocateNamedVariable(registerStringData(regist))
        else
            register_metadata_variables.findNamedVariable(registerStringData(regist));
        is_valid_alpha = true;
        if (value == register_runtime.INVALID_VARIABLE and lastErrorCode != ERROR_ENTER_NEW_NAME) {
            const code = indirectError(ERROR_UNDEF_SOURCE_VAR);
            if (comptime extra_info) {
                const allocate_text: [*:0]const u8 = if (try_allocate) "true" else "false";
                _ = sprintf(errorMessage, "string '%s' is not a named variable - tryAllocate is %s", registerStringData(regist), allocate_text);
                indirectMessageHint();
            }
            return code;
        }
    } else if (data_type == dtString and parameter_type == INDPM_LABEL) {
        value = findNamedLabel(registerStringData(regist), ALL_LABELS);
        is_valid_alpha = true;
        // [DL] remove error here to allow INVALID_VARIABLE to be passed to LBL?;
        // the INVALID_VARIABLE error is handled in LBL, GTO, XEQ ...
    } else if (data_type == dtString and parameter_type == INDPM_MENU) {
        value = findMenu(registerStringData(regist));
        is_valid_alpha = true;
        if (value == INVALID_MENU) {
            const code = indirectError(ERROR_UNDEF_MENU);
            if (comptime extra_info) {
                _ = sprintf(errorMessage, "string '%s' is not a menu name", registerStringData(regist));
                indirectMessageHint();
            }
            return code;
        }
    } else {
        const code = indirectError(ERROR_INVALID_DATA_TYPE_FOR_OP);
        if (comptime extra_info) {
            _ = sprintf(errorMessage, "register %d is %s:", @as(c_int, regist), getRegisterDataTypeName(regist, true, false));
            moreInfoOnError("In function indirectAddressing:", errorMessage, "not suited for indirect addressing!", null);
        }
        return code;
    }

    if (min_value <= value and (value <= max_value or is_valid_alpha) and (parameter_type != INDPM_REGISTER or is_valid_alpha or isValidIndirectRegisterParam(value))) {
        if (parameter_type == INDPM_REGISTER) {
            if (value <= LAST_SPARE_REGISTERS_IN_KS_CODE) {
                value = regKStoC(value);
            }
        } else if (parameter_type == INDPM_FLAG and value > LAST_LOCAL_FLAG and value < FLAG_M) {
            const code = indirectError(ERROR_OUT_OF_RANGE);
            if (comptime extra_info) {
                _ = sprintf(errorMessage, "local flag value = %d! Should be from %d to %d", @as(c_int, value), @as(c_int, FIRST_LOCAL_FLAG), @as(c_int, LAST_LOCAL_FLAG));
                indirectMessageHint();
            }
            return code;
        }
        return value;
    }

    const code = indirectError(ERROR_OUT_OF_RANGE);
    if (comptime extra_info) {
        _ = sprintf(errorMessage, "value = %d! Should be from %d to %d.", @as(c_int, value), @as(c_int, min_value), @as(c_int, max_value));
        indirectMessageHint();
    }
    return code;
}

// ---------------------------------------------------------------------------
// The register-dump console diagnostics (registers.c, guarded by !DMCP_BUILD).
//
// That guard is NOT the EXTRA_INFO_ON_CALC_ERROR one the hint text above uses,
// and the difference is the testSuite: defines.h undefines DMCP_BUILD for a
// testSuite build while forcing EXTRA_INFO_ON_CALC_ERROR to 0, so the hints go
// and these bodies stay. They have to stay -- checkRegisterType prints "R5 = "
// and then hands the value to printRegisterToConsole, so an empty body costs the
// oracle the one thing a failing differential needs. Only the firmware, which has
// no console to write to, drops them, and DMCP_BUILD is exactly the freestanding
// target.
const console_build = builtin.target.os.tag != .freestanding;

const dtComplex34 = stack_runtime.dtComplex34;
const dtTime = stack_runtime.dtTime;
const dtDate = stack_runtime.dtDate;
const dtReal34Matrix = stack_runtime.dtReal34Matrix;
const dtComplex34Matrix = stack_runtime.dtComplex34Matrix;
const dtConfig = register_runtime.dtConfig;
const amAngleMask: u32 = 15;

const displayBugScreen = abi.host.showBugScreen; // routed through the host-callback boundary
extern var errorMessage: [*c]u8;

fn real34IsNegative(value: *const real34_t) bool {
    return (value.bytes[15] & 0x80) == 0x80;
}

const real34IsSpecial = abi.real34IsSpecial;

const real_t = abi.Real;
const real34_t = abi.Real34;
const complex34_t = abi.Complex34;
const real34Matrix_t = abi.Real34Matrix;
const complex34Matrix_t = abi.Complex34Matrix;

const DECDPUN: i32 = 3;
const DECNAN: u8 = 0x20;
const DECSNAN: u8 = 0x10;
const DECINF: u8 = 0x40;
const STR_LG_INT_HEADER_SIZE_IN_BYTES: u32 = 4; // sizeof(strLgIntHeader_t)
const LIMB_SIZE: u64 = @sizeOf(usize);

extern var ctxtReal4: abi.RealContext;

extern fn printf(format: [*:0]const u8, ...) c_int;
extern fn sprintf(buffer: [*c]u8, format: [*:0]const u8, ...) c_int;
extern fn strstr(haystack: [*c]const u8, needle: [*c]const u8) ?[*:0]u8;
extern fn strcpy(dest: [*]u8, src: [*c]const u8) [*c]u8;
extern fn decQuadToString(source: *const real34_t, destination: [*]u8) [*c]u8;
extern fn decNumberToString(source: *const real_t, destination: [*]u8) [*c]u8;
extern fn decNumberPlus(result: *real_t, operand: *const real_t, real_context: *abi.RealContext) *real_t;
extern fn decimal128ToNumber(source: *const real34_t, destination: *real_t) *real_t;
extern fn getAngularModeName(angular_mode: c_int) [*c]const u8;
extern fn getDataTypeName(data_type: u16, with_article: bool, pad_with_blanks: bool) [*c]const u8;
extern fn getRegisterDataTypeName(regist: stack_runtime.calcRegister_t, with_article: bool, pad_with_blanks: bool) [*c]const u8;
extern fn stringToUtf8(str: [*:0]const u8, utf8: [*]u8) void;
extern fn stringToASCII(str: [*:0]const u8, ascii: [*]u8) void;
extern fn longIntegerToAllocatedString(lg_int: *const anyopaque, str: [*]u8, str_len: i32) void;
extern fn linkToRealMatrixRegister(regist: stack_runtime.calcRegister_t, linked_matrix: *real34Matrix_t) void;
extern fn linkToComplexMatrixRegister(regist: stack_runtime.calcRegister_t, linked_matrix: *complex34Matrix_t) void;

fn real34ToString(source: *const real34_t, destination: [*]u8) void {
    _ = decQuadToString(source, destination);
}

fn realToString(source: *const real_t, destination: [*]u8) void {
    _ = decNumberToString(source, destination);
}

fn real34ToReal(source: *const real34_t, destination: *real_t) void {
    _ = decimal128ToNumber(source, destination);
}

fn realIsInfinite(value: *const real_t) bool {
    return (value.bits & DECINF) != 0;
}

fn realIsNegative(value: *const real_t) bool {
    return (value.bits & 0x80) == 0x80;
}

fn realGetExponent(value: *const real_t) i32 {
    return value.digits + value.exponent - 1;
}

fn registerImag34Ptr(reg: stack_runtime.calcRegister_t) *real34_t {
    return abi.registerImag34(reg);
}

fn toBytes(blocks: u16) u32 {
    return @as(u32, blocks) * 4;
}

// realToString writes decNumber's "Infinity"; the console form is the glyph.
// Rewrites str in place, exactly as the C does with its two scratch buffers.
fn rewriteInfinityGlyph(str: [*c]u8, scratch: []u8) void {
    if (strstr(str, "Infinity") == null) {
        return;
    }
    _ = strcpy(scratch.ptr, str);
    var p: [*c]u8 = scratch.ptr;
    var q: [*]u8 = str;
    while (strstr(p, "Infinity")) |hit| {
        hit[0] = 0;
        q += @intCast(sprintf(q, "%s\u{221e}", scratch.ptr));
        p = hit + 8;
        _ = strcpy(scratch.ptr, p);
    }
    _ = strcpy(q, scratch.ptr);
}

pub export fn printStringToConsole(str: [*:0]const u8, before: [*:0]const u8, after: [*:0]const u8) void {
    if (comptime console_build) {
        var loop: u16 = 0;
        _ = printf("%s", before);
        var s2: [2000]u8 = undefined;

        stringToASCII(str, &s2);
        _ = printf("\"%s\"", &s2);

        var ii: i16 = 0;
        const ascii_len: i32 = @intCast(std.mem.sliceTo(&s2, 0).len);
        while (ii < ascii_len and ii < 40) : (ii += 1) {
            _ = printf(" ");
        }
        while (str[loop] != 0) {
            if (str[loop] & 0x80 != 0) {
                _ = printf(" %2x%2x", @as(c_int, str[loop]), @as(c_int, str[loop + 1]));
                loop += 1;
                loop += 1;
            } else {
                _ = printf("   %2x", @as(c_int, str[loop]));
                loop += 1;
            }
        }
        _ = printf("%s", after);
    }
}

// A single byte below 0x80 is one ASCII character. A byte of 0x80 or more is the
// first of a 2-byte character: mask off the high bit and the two bytes give the
// Unicode code point as a 16-bit value. Example: 0xA1 0x92 -> 0x21 0x92 -> U+2192.
pub export fn printC47ShortStringToConsole(s: [*:0]const u8, prefix: ?[*:0]const u8, suffix: ?[*:0]const u8) void {
    if (comptime console_build) {
        var p: [*]const u8 = s;
        var cp: c_int = 0;
        var text: [80]u8 = undefined;
        var hex: [256]u8 = undefined;
        var tx: usize = 0;
        var hx: usize = 0;

        // Readable representation: printable ASCII as-is, anything else as '.'
        text[tx] = '"';
        tx += 1;
        while (p[0] != 0 and cp < 30) {
            const b = p[0];
            var n: usize = if (b & 0x80 != 0) 2 else 1;
            if (n == 2 and p[1] == 0) {
                n = 1;
            }
            text[tx] = if (n == 1 and b >= 0x20 and b < 0x7F) b else '.';
            tx += 1;
            var j: usize = 0;
            while (j < n) : (j += 1) {
                hx += @intCast(sprintf(hex[hx..].ptr, "%02X", @as(c_int, p[j])));
            }
            hex[hx] = ' ';
            hx += 1;
            p += n;
            cp += 1;
        }
        text[tx] = '"';
        tx += 1;
        text[tx] = 0;
        hex[hx] = 0;

        if (prefix) |value| {
            _ = printf("%s", value);
        }
        _ = printf("%-20s  %-60s  (%2d cp, %2d bytes)", &text, &hex, cp, @as(c_int, @intCast(@intFromPtr(p) - @intFromPtr(s))));
        if (suffix) |value| {
            _ = printf("%s", value);
        }
    }
}

pub export fn printReal34ToConsole(value: *const real34_t, before: [*:0]const u8, after: [*:0]const u8) void {
    if (comptime console_build) {
        var str: [100]u8 = undefined;

        real34ToString(value, &str);
        _ = printf("%sreal34 %s%s", before, &str, after);
    }
}

pub export fn printRealToConsole(value: *const real_t, before: [*:0]const u8, after: [*:0]const u8) void {
    if (comptime console_build) {
        var str: [1000]u8 = undefined;

        realToString(value, &str);
        _ = printf("%s(%d) %s%s", before, value.digits, &str, after);
    }
}

pub export fn printRealInfoToConsole(value: *const real_t, name: [*:0]const u8) void {
    if (comptime console_build) {
        printRealToConsole(value, name, "\n");
        _ = printf("  \u{251c}\u{2500} digits           = %i\n", value.digits);
        _ = printf("  \u{251c}\u{2500} exponent         = %i\n", value.exponent);
        _ = printf("  \u{251c}\u{2500} digits per unit  = %i\n", DECDPUN);
        _ = printf("  \u{251c}\u{2500} sNaN             = %s\n", @as([*:0]const u8, if ((value.bits & DECSNAN) != 0) "yes" else "no"));
        _ = printf("  \u{251c}\u{2500} NaN              = %s\n", @as([*:0]const u8, if ((value.bits & DECNAN) != 0) "yes" else "no"));
        _ = printf("  \u{251c}\u{2500} infinite         = %s\n", @as([*:0]const u8, if (realIsInfinite(value)) "yes" else "no"));
        _ = printf("  \u{251c}\u{2500} sign             = %c\n", @as(c_int, if (realIsNegative(value)) '-' else '+'));
        _ = printf("  \u{2514}\u{2500} mantissa         =");

        if (value.digits > 0) {
            _ = printf(" %u", @as(c_uint, value.lsu[@intCast(@divTrunc(value.digits - 1, DECDPUN))]));
            var i: i32 = @divTrunc(value.digits - 1, DECDPUN) - 1;
            while (i >= 0) : (i -= 1) {
                _ = printf(" %03u", @as(c_uint, value.lsu[@intCast(i)]));
            }
            _ = printf("\n");
        }
    }
}

pub export fn printComplex34ToConsole(value: *const complex34_t, before: [*:0]const u8, after: [*:0]const u8) void {
    if (comptime console_build) {
        var str: [100]u8 = undefined;

        real34ToString(&value.real, &str);
        _ = printf("%scomplex34 %s + ", before, &str);
        real34ToString(&value.imag, &str);
        _ = printf("%si%s", &str, after);
    }
}

pub export fn printRegisterDescriptorToConsole(regist: stack_runtime.calcRegister_t) void {
    if (comptime console_build) {
        // `reg` follows upstream: the two variable branches turn the register id
        // into an index inside its own block, and every later use is that index
        // rather than the id the caller passed. When the block is empty the id is
        // left alone, so which of the two the dump reports depends on the branch.
        var reg = regist;
        var descriptor: register_descriptor_t = 0xFFFFFFFF;

        if (regist <= register_runtime.LAST_GLOBAL_REGISTER) {
            descriptor = stack_runtime.globalDescriptor(regist);
        } else if (regist <= register_runtime.LAST_NAMED_VARIABLE) {
            if (register_runtime.numberOfNamedVariables > 0) {
                reg -%= register_runtime.FIRST_NAMED_VARIABLE;
                _ = register_runtime.tryGetNamedDescriptor(regist, &descriptor);
            }
        } else if (regist <= register_runtime.LAST_LOCAL_REGISTER) {
            if (stack_runtime.currentLocalRegisterCount() > 0) {
                reg -%= register_runtime.FIRST_LOCAL_REGISTER;
                _ = register_runtime.tryGetLocalDescriptor(regist, &descriptor);
            }
        }

        const data_type: u16 = @intCast(codec.dataType(descriptor));
        const register_data_pointer = codec.pointer(descriptor);

        _ = printf("Header informations of register %d\n", @as(c_int, reg));
        _ = printf("    reg ptr   = %u\n", @as(c_uint, register_data_pointer));
        _ = printf("    data type = %u = %s\n", @as(c_uint, data_type), getDataTypeName(data_type, false, false));
        if (data_type == dtLongInteger or data_type == dtString) {
            _ = printf("    data ptr  = %u\n", @as(c_uint, register_data_pointer) + 1);
            // The size word comes from globalRegister indexed by `reg`, which in
            // the two variable branches is a block index and therefore names an
            // unrelated global register, not the one the header above describes.
            const data_size = register_runtime.toPcMemPtrAs(u16, codec.pointer(stack_runtime.globalDescriptor(reg))) orelse unreachable;
            _ = printf("    data size = %u\n", @as(c_uint, data_size.*));
        }
        _ = printf("    tag       = %u\n", @as(c_uint, codec.tag(descriptor)));
    }
}

pub export fn printLongIntegerToConsole(value: *const abi.Mpz, before: [*:0]const u8, after: [*:0]const u8) void {
    if (comptime console_build) {
        var str: [3000]u8 = undefined;

        longIntegerToAllocatedString(value, &str, str.len);
        const header_bytes: u64 = @sizeOf(c_int) + @sizeOf(*anyopaque) + @sizeOf(c_int);
        const size_in_bytes: u64 = @as(u64, @abs(value._mp_size)) * LIMB_SIZE;
        const reserved_bytes: u64 = @as(u64, @intCast(value._mp_alloc)) * LIMB_SIZE;
        _ = printf("%slong integer (%llu + %llu <%llu reserved> bytes) %s%s", before, header_bytes, size_in_bytes, reserved_bytes, &str, after);
    }
}

pub export fn printRegisterToConsole(regist: stack_runtime.calcRegister_t, before: [*:0]const u8, after: [*:0]const u8) void {
    if (comptime console_build) {
        var str: [3000]u8 = undefined;

        if (stack_runtime.getRegisterDataType(regist) == dtReal34) {
            real34ToString(registerReal34Ptr(regist), &str);
            _ = printf("%s", before);
            _ = printf("real34 %s %s", &str, getAngularModeName(@intCast(stack_runtime.getRegisterTag(regist) & amAngleMask)));
        } else if (stack_runtime.getRegisterDataType(regist) == dtComplex34) {
            real34ToString(registerReal34Ptr(regist), &str);
            _ = printf("%s", before);
            _ = printf("complex34 %s ", &str);

            real34ToString(registerImag34Ptr(regist), &str);
            if (real34IsNegative(registerImag34Ptr(regist))) {
                _ = printf("%s", before);
                _ = printf("- ix%s", @as([*]u8, &str) + 1);
            } else {
                _ = printf("%s", before);
                _ = printf("+ ix%s", &str);
            }
        } else if (stack_runtime.getRegisterDataType(regist) == dtString) {
            stringToUtf8(registerStringData(regist), &str);
            _ = printf("%s", before);
            _ = printf("string (%u + %u bytes) |%s|", STR_LG_INT_HEADER_SIZE_IN_BYTES, toBytes(payload_owned.getRegisterMaxDataLengthInBlocks(regist)), &str);
        } else if (stack_runtime.getRegisterDataType(regist) == dtShortInteger) {
            const value = abi.registerShortInteger(regist).*;
            _ = printf("%s", before);
            _ = printf("short integer %08x-%08x (base %u)", @as(c_uint, @truncate(value >> 32)), @as(c_uint, @truncate(value & 0xffffffff)), stack_runtime.getRegisterTag(regist));
        } else if (stack_runtime.getRegisterDataType(regist) == dtConfig) {
            _ = printf("%s", before);
            _ = printf("Configuration data");
        } else if (stack_runtime.getRegisterDataType(regist) == dtLongInteger) {
            var lg_int: stack_runtime.longInteger_t = undefined;

            convertLongIntegerRegisterToLongInteger(regist, &lg_int);
            longIntegerToAllocatedString(&lg_int, &str, str.len);
            __gmpz_clear(&lg_int);
            _ = printf("%s", before);
            _ = printf("long integer (%u + %u bytes) %s", STR_LG_INT_HEADER_SIZE_IN_BYTES, toBytes(payload_owned.getRegisterMaxDataLengthInBlocks(regist)), &str);
        } else if (stack_runtime.getRegisterDataType(regist) == dtTime) {
            real34ToString(registerReal34Ptr(regist), &str);
            _ = printf("%s", before);
            _ = printf("time %s", &str);
        } else if (stack_runtime.getRegisterDataType(regist) == dtDate) {
            real34ToString(registerReal34Ptr(regist), &str);
            _ = printf("%s", before);
            _ = printf("date %s", &str);
        } else if (stack_runtime.getRegisterDataType(regist) == dtReal34Matrix) {
            var mat: real34Matrix_t = undefined;
            linkToRealMatrixRegister(regist, &mat);
            var r: u16 = 0;
            while (r < mat.header.matrixRows) : (r += 1) {
                _ = printf("ReMa %s", before);
                _ = printf("Row %3i: ", @as(c_int, r));
                var c: u16 = 0;
                while (c < mat.header.matrixColumns) : (c += 1) {
                    real34ToString(&mat.matrixElements.?[@as(u32, r) * mat.header.matrixColumns + c], &str);
                    _ = printf("%s ", &str);
                }
                _ = printf("\n");
            }
        } else if (stack_runtime.getRegisterDataType(regist) == dtComplex34Matrix) {
            var mat: complex34Matrix_t = undefined;
            linkToComplexMatrixRegister(regist, &mat);
            var r: u16 = 0;
            while (r < mat.header.matrixRows) : (r += 1) {
                _ = printf("(compact CxMa): %s", before);
                _ = printf("Row %3i: ", @as(c_int, r));
                var c: u16 = 0;
                while (c < mat.header.matrixColumns) : (c += 1) {
                    var tmpr: real_t = undefined;
                    var element_str: [100]u8 = undefined;
                    var scratch: [256]u8 = undefined;
                    const element = &mat.matrixElements.?[@as(u32, r) * mat.header.matrixColumns + c];
                    real34ToReal(&element.real, &tmpr);
                    _ = decNumberPlus(&tmpr, &tmpr, &ctxtReal4); // Real part
                    if (realGetExponent(&tmpr) < -50) {
                        _ = printf("[\u{2248}0 ");
                    } else {
                        realToString(&tmpr, &element_str);
                        rewriteInfinityGlyph(&element_str, &scratch);
                        _ = printf("[%s", &element_str);
                    }
                    real34ToReal(&element.imag, &tmpr);
                    _ = decNumberPlus(&tmpr, &tmpr, &ctxtReal4); // Imag part
                    if (realGetExponent(&tmpr) < -50) {
                        _ = printf(" i\u{2248}0] ");
                    } else {
                        realToString(&tmpr, &element_str);
                        rewriteInfinityGlyph(&element_str, &scratch);
                        _ = printf(" i%s] ", &element_str);
                    }
                }
                _ = printf("\n");
            }
        } else {
            _ = printf("%s", before);
            _ = sprintf(errorMessage, "In printRegisterToConsole: data type %s not supported", getRegisterDataTypeName(regist, false, false));
            displayBugScreen(errorMessage);
        }

        _ = printf("%s", after);
    }
}
