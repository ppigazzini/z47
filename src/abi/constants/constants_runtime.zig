// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const build_options = @import("constants_build_options");
const use_fake_harness_surface = build_options.use_fake_harness_surface;
pub const option_unit_algebra = build_options.option_unit_algebra;

fn bufPrintZ(buffer: []u8, comptime format: []const u8, args: anytype) ![:0]u8 {
    return std.mem.printSentinel(buffer, format, args, 0);
}

pub const calcRegister_t = i16;
pub const angularMode_t = c_int;

pub const REGISTER_X: calcRegister_t = 100;
pub const SOLVER_STATUS_READY_TO_EXECUTE: u16 = 0x0001;
pub const dtReal34: u32 = 1;
pub const amNone: angularMode_t = 5;
pub const NOUC: usize = 84;

pub const real_t = abi.Real;
const abi = @import("abi"); // shared ABI bindings
pub const real34_t = abi.Real34;

pub extern var currentSolverStatus: u16;
pub extern var errorMessage: [*c]u8;
pub extern var realtConstants: [NOUC]*const real_t;

const FLAG_UCNST: i32 = 0x8079;

/// The SI unit each constant takes under FLAG_UCNST, spelled as the state file
/// spells a unit; "" for the mathematical constants, the ratios, the geodetic
/// shape numbers, NaN and the infinities, which stay plain. The index is
/// realtConstants'.
const constant_units = [NOUC][:0]const u8{
    "d", "m", "m", "m", // 0: a a0 aMoon aEarth
    "m/s", "W*m^2", "m*K", "C", // 4: c c1 c2 e
    "", "C/mol", "", "", // 8: eE F Falpha Fdelta
    "m^3/kg/s^2", "S", "", "", // 12: G G0 GC ge
    "m^3/s^2", "m/s^2", "J*s", "J*s", // 16: GM gEarth Planck PlanckOn2pi
    "J/K", "Hz/V", "m", "kg", // 20: k KJ lPL me
    "kg", "kg", "", "kg", // 24: MMoon mn mnOnmp mp
    "kg", "", "kg", "J", // 28: mPL mpOnme mu muc2
    "kg", "kg", "kg", "1/mol", // 32: mmu mSun mEarth NA
    "", "Pa", "J/mol/K", "m", // 36: NaN p0 R re
    "ohm", "m", "1/m", "m", // 40: RK RMoon RInfinity RSun
    "m", "m", "m", "", // 44: REarth Sa Sb Se2
    "", "", "K", "K", // 48: Sep2 Sfm1 T0 TP
    "s", "m^3/mol", "ohm", "", // 52: tPL Vm Z0 alpha
    "", "", "Hz/T", "Hz", // 56: K0 gammaEM gammap DELTAvcs
    "F/m", "m", "m", "m", // 60: epsilon0 lambdaC lambdaCn lambdaCp
    "H/m", "J/T", "J/T", "", // 64: mu0 muB mue mueOnmuB
    "J/T", "J/T", "J/T", "J/T", // 68: mun mup muu mumu
    "W/m^2/K^4", "", "Wb", "rad/s", // 72: sigmaB PHI PHI0 omega
    "", "", "", "", // 76: minusInfinity plusInfinity 0 BB
    "", "", "", "", // 80: DeltaS movSofa 2pi pi
};

extern fn getSystemFlag(flag: i32) bool;
extern fn unitParseAscii(in: [*:0]const u8, blob: *abi.units.UnitBlob) bool;
extern fn unitMaterialize(reg: calcRegister_t, v34: *const real34_t, blob: *const abi.units.UnitBlob) void;
pub extern fn liftStack() void;
pub extern fn adjustResult(
    res: calcRegister_t,
    drop_y: bool,
    set_cpx_res: bool,
    op1: calcRegister_t,
    op2: calcRegister_t,
    op3: calcRegister_t,
) void;
pub extern fn setLastintegerBasetoZero() void;
pub extern fn getRegisterDataPointer(reg: calcRegister_t) ?[*]align(4) u8;
pub extern fn reallocateRegister(reg: calcRegister_t, data_type: u32, data_size_without_data_len_blocks: u16, tag: u32) bool;
pub extern fn realToReal34(source: *const real_t, destination: *real34_t) void;
pub extern fn convertRealToResultRegister(source: *const real_t, dest: calcRegister_t, angle: angularMode_t) void;
pub extern fn moreInfoOnError(msg1: [*:0]const u8, msg2: ?[*:0]const u8, msg3: ?[*:0]const u8, msg4: ?[*:0]const u8) void;
pub extern fn z47_constants_test_register_real34_data(reg: calcRegister_t) *real34_t;

pub fn registerReal34Ptr(reg: calcRegister_t) *real34_t {
    if (use_fake_harness_surface) {
        return z47_constants_test_register_real34_data(reg);
    }

    const ptr = getRegisterDataPointer(reg) orelse unreachable;
    return std.mem.bytesAsValue(real34_t, ptr[0..@sizeOf(real34_t)]);
}

/// The out-of-range refusal. Upstream puts the whole check -- not just its
/// message -- inside `#if (EXTRA_INFO_ON_CALC_ERROR == 1)`, so the firmware and
/// testSuite configurations have no check at all and read `realtConstants` past
/// its 84th entry. The port refuses on every build instead: reproducing the
/// unchecked read would panic on the safety-checked lanes and load a garbage
/// function pointer in `small` mode, so the two builds would disagree and
/// neither would match the C. Only the message text follows the macro.
pub fn validateConstant(constant: u16) bool {
    if (constant >= NOUC) {
        if (build_options.extra_info_on_calc_error) {
            const message = bufPrintZ(
                errorMessage[0..511],
                "parameter constant ({d}) is out of bounds, constant must be less or equal to {d}",
                .{ constant, NOUC - 1 },
            ) catch unreachable;
            moreInfoOnError("In function fnConstant:", message.ptr, null, null);
        }
        return false;
    }

    return true;
}

pub fn storeConstantInX(constant: u16) void {
    _ = reallocateRegister(REGISTER_X, dtReal34, 0, @as(u32, @intCast(amNone)));
    realToReal34(realtConstants[constant], registerReal34Ptr(REGISTER_X));
}

/// The constant takes its SI unit: g is 9.80665 m/s^2, k is J/K.
pub fn attachConstantUnitInX(constant: u16) void {
    if (!getSystemFlag(FLAG_UCNST) or constant_units[constant].len == 0) return;
    const value = registerReal34Ptr(REGISTER_X).*;
    var blob: abi.units.UnitBlob = undefined;
    if (unitParseAscii(constant_units[constant], &blob)) unitMaterialize(REGISTER_X, &value, &blob);
}

pub fn storePiInX() void {
    // fnPi names const39_pi, it does not index realtConstants: the generated
    // blob's order is not a contract, and inserting a constant ahead of pi would
    // silently repoint an index into it.
    convertRealToResultRegister(abi.constants.const39_pi(), REGISTER_X, amNone);
}

pub fn setLastIntegerBaseToZero() void {
    setLastintegerBasetoZero();
}
