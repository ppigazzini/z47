// SPDX-License-Identifier: GPL-3.0-only
const abi = @import("abi");
const build_options = @import("stack_state_build_options");
const command_control_owned = @import("stack_runtime_command_control.zig");
const convert_owned = @import("stack_runtime_convert.zig");
const descriptor_storage = @import("register_descriptor_storage.zig");
const long_integer_owned = @import("stack_runtime_long_integer.zig");
const reg_param_product_owned = @import("stack_runtime_reg_param_product.zig");
const product_real_owned = @import("stack_runtime_product_real.zig");
const reg_params_owned = @import("stack_runtime_reg_params.zig");
const store_owned = @import("stack_runtime_store.zig");
const swap_descriptor_owned = @import("stack_runtime_swap_descriptor.zig");

const use_fake_stack_state_harness_surface =
    build_options.use_fake_stack_state_harness_surface;
const extra_info: bool = build_options.extra_info_on_calc_error;

pub const calcRegister_t = i16;
pub const register_descriptor_t = u32;

pub const REGISTER_X: calcRegister_t = 100;
pub const REGISTER_Y: calcRegister_t = 101;
pub const REGISTER_Z: calcRegister_t = 102;
pub const REGISTER_T: calcRegister_t = 103;
pub const REGISTER_A: calcRegister_t = 104;
pub const REGISTER_D: calcRegister_t = 107;
pub const REGISTER_I: calcRegister_t = 109;
pub const REGISTER_L: calcRegister_t = 108;
pub const REGISTER_W: calcRegister_t = 125;

pub const SAVED_REGISTER_X: calcRegister_t = 126;
pub const SAVED_REGISTER_L: calcRegister_t = 134;
pub const TEMP_REGISTER_2_SAVED_STATS: calcRegister_t = 136;
pub const LAST_GLOBAL_REGISTER: calcRegister_t = 136;
/// The saved X, Y, Z, T, A, B, C, D and L, SAVED_REGISTER_X to SAVED_REGISTER_L.
pub const NUMBER_OF_SAVED_STACK_REGISTERS = 9;

pub const FIRST_LOCAL_REGISTER: calcRegister_t = 7000;
pub const LAST_LOCAL_REGISTER: calcRegister_t = 7098;

pub const INVALID_VARIABLE: u16 = 2199;

pub const FLAG_SSIZE8: i32 = 0x8018;
pub const FLAG_ASLIFT: i32 = 0xc023;
pub const FLAG_INTING: i32 = 0xc025;
pub const FLAG_SOLVING: i32 = 0xc026;
pub const FLAG_SPCRES: i32 = 0x8017;

pub const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;
pub const NIM_REGISTER_LINE: calcRegister_t = REGISTER_X;

pub const ERROR_NONE: u8 = 0;
pub const ERROR_OUT_OF_RANGE: u8 = 8;
pub const ERROR_RAM_FULL: u8 = 11;
pub const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;

pub const PGM_RUNNING: u8 = 1;
pub const NOT_CONFIRMED: u16 = 9878;
pub const ID_43S: u8 = 0;
pub const ID_DP: u8 = 2;
pub const ID_CPXDP: u8 = 4;
pub const ID_LI: u8 = 7;

pub const SIGMA_NONE: i8 = 0;
pub const SIGMA_PLUS: u16 = 1;
pub const SIGMA_MINUS: u16 = 2;

pub const dtLongInteger: u32 = 0;
pub const dtReal34: u32 = 1;
pub const dtComplex34: u32 = 2;
pub const dtTime: u32 = 3;
pub const dtDate: u32 = 4;
pub const dtString: u32 = 5;
pub const dtReal34Matrix: u32 = 6;
pub const dtComplex34Matrix: u32 = 7;
pub const dtShortInteger: u32 = 8;
pub const dtUnitReal34 = abi.units.dtUnitReal34;
pub const amNone: u32 = 5;
pub const amPolar: u32 = 16;
pub const FLAG_POLAR: i32 = 0x8006;
pub const LM_REGISTERS_PARTIAL: u16 = 6;
pub const manualLoad: u16 = 1;

// REAL34_SIZE_IN_BLOCKS = TO_BLOCKS(sizeof(real34_t)=16) = (16 + 3) >> 2.
pub const REAL34_SIZE_IN_BLOCKS: u16 = 4;
// NUMBER_OF_STATISTICAL_SUMS=28; REAL_SIZE_IN_BYTES(75)=60; REAL_SIZE_IN_BLOCKS(75)=15.
pub const STATISTICAL_SUMS_BLOCKS: u16 = 28 * 15;
pub const STATISTICAL_SUMS_BYTES: u32 = 28 * 60;
const product_rounding_t = product_real_owned.product_rounding_t;
const ProductReal = product_real_owned.ProductReal;
const ProductRealContext = product_real_owned.ProductRealContext;

pub const real_t = if (use_fake_stack_state_harness_surface)
    extern struct {
        bytes: [8]u8,
    }
else
    extern struct {
        digits: i32,
        exponent: i32,
        bits: u8,
        lsu: [25]u16,
    };

pub const CM_AIM: u8 = 1;
pub const CM_NIM: u8 = 2;
pub const CM_MIM: u8 = 12;

const longIntegerValue_t = long_integer_owned.longIntegerValueType(use_fake_stack_state_harness_surface);

extern fn realToIntegralValue(source: *const ProductReal, destination: *ProductReal, mode: product_rounding_t, real_context: *ProductRealContext) void;
extern fn realCompareAbsLessThan(number1: *const ProductReal, number2: *const ProductReal) bool;
extern fn realToInt32C47(source: *const ProductReal, err: ?*bool) i32;
extern fn z47_stack_runtime_get_stack_top() calcRegister_t;
extern fn z47_stack_runtime_real34_size_in_blocks() u16;
extern fn z47_stack_runtime_statistical_sums_blocks() u16;
extern fn z47_stack_runtime_statistical_sums_bytes() u32;

pub const longInteger_t = [1]longIntegerValue_t;

pub extern fn displayCalcErrorMessage(error_code: u8, err_message_register_line: calcRegister_t) void;
// The shared error-hint buffer and the console hint printer, both reached only
// from the EXTRA_INFO_ON_CALC_ERROR arms below.
extern var errorMessage: [*c]u8;
extern fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void;
extern fn convertRealToResultRegister(value: *const real_t, dest: calcRegister_t, angle: i32) void;
extern fn convertLongIntegerToLongIntegerRegister(long_integer: *const longIntegerValue_t, regist: calcRegister_t) void;
extern fn convertLongIntegerToShortIntegerRegister(long_integer: *const longIntegerValue_t, base: u32, regist: calcRegister_t) void;

// The value comparison behind REGSORT (mathematics/compare.c registerCmp): res>0
// when regist1 must sort after regist2, res<0 before, 0 equal; returns false when
// the pair cannot be compared. Linked from the numeric compare owner.
pub extern fn registerCmp(regist1: calcRegister_t, regist2: calcRegister_t, res: *i8) bool;
pub extern fn clearRegister(reg: calcRegister_t) void;
pub extern fn getSystemFlag(sf: i32) bool;
pub extern fn setSystemFlag(sf: u32) void;
pub extern fn flipSystemFlag(sf: u32) void;
pub extern fn restoreSystemFlags(sf0: u64, sf1: u64) void;
pub extern fn isMemoryBlockAvailable(size_in_blocks: usize, num_blocks: u16, extra_fraction: f32) bool;
pub extern fn allocC47Blocks(size_in_blocks: usize) ?[*]align(4) u8;
pub extern fn freeC47Blocks(ptr: ?*anyopaque, size_in_blocks: usize) void;
pub extern fn getRegisterFullSizeInBlocks(reg: calcRegister_t) u16;
pub extern fn getRegisterDataPointer(reg: calcRegister_t) ?[*]align(4) u8;
pub extern fn setRegisterDataPointer(reg: calcRegister_t, mem_ptr: ?*const anyopaque) void;
pub extern fn getRegisterDataType(reg: calcRegister_t) u32;
pub extern fn getRegisterTag(reg: calcRegister_t) u32;
pub extern fn setRegisterDataType(reg: calcRegister_t, data_type: u16, tag: u32) void;
pub extern fn xcopy(dest: ?*anyopaque, source: ?*const anyopaque, n: u32) ?*anyopaque;
pub const snap_t = abi.RegisterSnapshot;
pub extern fn saveRegisterSnapshot(reg: calcRegister_t, s: *snap_t) void;
pub extern fn restoreRegisterSnapshot(reg: calcRegister_t, s: *snap_t) void;
pub extern fn copySourceRegisterToDestRegister(source_register: calcRegister_t, dest_register: calcRegister_t) void;
pub extern fn fnRecall(reg: u16) void;
pub extern fn recallStatsMatrix() bool;
pub extern fn fnSigmaAddRem(selection: u16) void;
pub extern fn reallocateRegister(reg: calcRegister_t, data_type: u32, data_size_without_data_len_blocks: u16, tag: u32) bool;
pub extern fn calcModeNormal() void;

pub extern var currentInputVariable: u16;
pub extern var displayStack: u8;
pub extern var calcMode: u8;
pub extern var thereIsSomethingToUndo: bool;
pub extern var engineNestingDepth: u16;
pub extern var lastErrorCode: u8;
pub extern var entryStatus: u8;
pub extern var programRunStop: u8;
pub extern var currentAngularMode: u32;
pub extern var lastIntegerBase: u32;
pub extern var Input_Default: u8;

pub extern var lrSelection: u16;
pub extern var lrSelectionUndo: u16;
pub extern var lrChosen: u16;
pub extern var lrChosenUndo: u16;

pub extern var systemFlags0: u64;
pub extern var systemFlags1: u64;
pub extern var savedSystemFlags0: u64;
pub extern var savedSystemFlags1: u64;

pub extern var SAVED_SIGMA_lastAddRem: i8;

pub extern var statisticalSumsPointer: ?*anyopaque;
pub extern var savedStatisticalSumsPointer: ?*anyopaque;
pub extern var SAVED_SIGMA_LASTX: real_t;
pub extern var SAVED_SIGMA_LASTY: real_t;

fn getRegParamProduct(load_into_memory: ?*bool, start: *u16, count: *u16, destination: ?*u16) u8 {
    return reg_param_product_owned.getRegParamProduct(load_into_memory, start, count, destination, currentLocalRegisterCount());
}

pub fn getStackTop() calcRegister_t {
    if (use_fake_stack_state_harness_surface) {
        return z47_stack_runtime_get_stack_top();
    }
    return if (getSystemFlag(FLAG_SSIZE8)) REGISTER_D else REGISTER_T;
}

pub fn real34SizeInBlocks() u16 {
    if (use_fake_stack_state_harness_surface) {
        return z47_stack_runtime_real34_size_in_blocks();
    }
    return REAL34_SIZE_IN_BLOCKS;
}

pub fn tryFnToRealComplexZero() bool {
    return convert_owned.tryFnToRealComplexZero();
}

pub fn tryFnToRealReal34() bool {
    return convert_owned.tryFnToRealReal34();
}

pub fn tryFnToRealLongInteger() bool {
    return convert_owned.tryFnToRealLongInteger();
}

pub fn tryFnToRealShortInteger() bool {
    return convert_owned.tryFnToRealShortInteger();
}

pub fn tryFnToRealTime() bool {
    return convert_owned.tryFnToRealTime();
}

pub fn tryFnToRealDate() bool {
    return convert_owned.tryFnToRealDate();
}

pub fn adjustResultSetCpxRes() void {
    convert_owned.adjustResultSetCpxRes();
}

pub fn adjustResultScalarCore(res: calcRegister_t) bool {
    return convert_owned.adjustResultScalarCore(res);
}

pub fn adjustResultRealMatrixCore(res: calcRegister_t) bool {
    return convert_owned.adjustResultRealMatrixCore(res);
}

pub fn adjustResultComplexMatrixCore(res: calcRegister_t) bool {
    return convert_owned.adjustResultComplexMatrixCore(res);
}

pub fn globalDescriptor(reg: calcRegister_t) register_descriptor_t {
    return descriptor_storage.globalDescriptor(reg);
}

pub fn setGlobalDescriptor(reg: calcRegister_t, descriptor: register_descriptor_t) void {
    descriptor_storage.setGlobalDescriptor(reg, descriptor);
}

pub fn tryGetSwapTargetDescriptor(reg: u16, descriptor: *register_descriptor_t) bool {
    return swap_descriptor_owned.tryGetSwapTargetDescriptor(reg, descriptor);
}

pub fn trySetSwapTargetDescriptor(reg: u16, descriptor: register_descriptor_t) bool {
    return swap_descriptor_owned.trySetSwapTargetDescriptor(reg, descriptor);
}

// The whole report sits inside EXTRA_INFO_ON_CALC_ERROR upstream, so on firmware
// and in the testSuite an out-of-range swap target does nothing at all. Which of
// the two sentences _swapRegs prints depends on the target: a local id past the
// frame is named as an undefined local register, anything else as an unsupported
// register number.
pub fn reportInvalidSwapTarget(reg: u16) void {
    if (comptime !extra_info) return;
    displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    if (@as(i32, reg) <= LAST_LOCAL_REGISTER) {
        // stack.c subtracts in int, so a target below the local band prints negative.
        abi.fmtCStr(errorMessage, "local register .{f}", .{abi.cZeroPadded(@as(i32, reg) - FIRST_LOCAL_REGISTER, 2)});
        moreInfoOnError("In function _swapRegs:", errorMessage, "is not defined!", null);
    } else {
        abi.fmtCStr(errorMessage, "register {d}", .{reg});
        moreInfoOnError("In function _swapRegs:", errorMessage, "is unsupported!", null);
    }
}

pub fn statisticalSumsBlocks() u16 {
    if (use_fake_stack_state_harness_surface) {
        return z47_stack_runtime_statistical_sums_blocks();
    }
    return STATISTICAL_SUMS_BLOCKS;
}

pub fn statisticalSumsBytes() u32 {
    if (use_fake_stack_state_harness_surface) {
        return z47_stack_runtime_statistical_sums_bytes();
    }
    return STATISTICAL_SUMS_BYTES;
}

pub fn storeStackSizeInX(size: u32) void {
    store_owned.storeStackSizeInX(size);
}

pub fn storeLocalRegisterCountInX() void {
    store_owned.storeLocalRegisterCountInX();
}

pub fn currentLocalRegisterCount() u8 {
    return descriptor_storage.currentLocalRegisterCount();
}

pub fn inputDefault() u8 {
    return Input_Default;
}

pub fn storeZeroLongInteger(reg: calcRegister_t) void {
    store_owned.storeZeroLongInteger(reg);
}

pub fn storeZeroShortInteger(reg: calcRegister_t, base: u32) void {
    store_owned.storeZeroShortInteger(reg, base);
}

pub fn requestClearRegistersConfirmation() void {
    command_control_owned.requestClearRegistersConfirmation();
}

pub fn doPartialRegisterLoad(s: u16, n: u16, d: u16) void {
    command_control_owned.doPartialRegisterLoad(s, n, d);
}

pub fn sortRegisterRange(range_start: u16, range_end: u16) void {
    command_control_owned.sortRegisterRange(range_start, range_end);
}

pub fn reportRegisterCommandError(error_code: u8) void {
    command_control_owned.reportRegisterCommandError(error_code);
}

pub fn restoreSavedSigmaLastXYAndAdd() void {
    convertRealToResultRegister(&SAVED_SIGMA_LASTX, REGISTER_X, amNone);
    convertRealToResultRegister(&SAVED_SIGMA_LASTY, REGISTER_Y, amNone);
    fnSigmaAddRem(SIGMA_PLUS);
}

pub fn getRegClrRange(s: *u16, n: *u16) u8 {
    return reg_params_owned.getRegClrRange(use_fake_stack_state_harness_surface, s, n, getRegParamProduct);
}

pub fn getRegSwapRange(s: *u16, n: *u16, d: *u16) u8 {
    return reg_params_owned.getRegSwapRange(use_fake_stack_state_harness_surface, s, n, d, getRegParamProduct);
}

pub fn getRegCopyParams(f: *bool, s: *u16, n: *u16, d: *u16) u8 {
    return reg_params_owned.getRegCopyParams(use_fake_stack_state_harness_surface, f, s, n, d, getRegParamProduct);
}
