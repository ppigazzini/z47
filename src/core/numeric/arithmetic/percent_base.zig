// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const abi = @import("abi");
const runtime = @import("../command_wrappers/runtime.zig");
const unit_hooks = @import("../units/unit_hooks.zig");

const no_register = @as(runtime.calcRegister_t, -1);

/// x y / 100; the division is a decimal shift of `x`.
fn percentReal(x: *runtime.real_t, y: *const runtime.real_t, result: *runtime.real_t) void {
    x.exponent -= 2;
    runtime.realMultiply(x, y, result, &runtime.ctxtReal34);
}

/// The two unit-value arms of fnPercent. True: the command is done.
fn percentOfUnitValue(type_x: u32, type_y: u32) bool {
    // The percentage is a plain number: 7 % of 25 m works, m % of anything does not.
    if (type_x == runtime.dtUnitReal34) {
        unit_hooks.badTypeError(runtime.REGISTER_X);
        return true;
    }
    if (type_y != runtime.dtUnitReal34) return false;

    // y times x/100 keeps Y's unit: 25 m 7 % is 1.75 m.
    var x: runtime.real_t = undefined;
    var y: runtime.real_t = undefined;
    var result: runtime.real_t = undefined;
    if (!runtime.getRegisterAsReal(runtime.REGISTER_X, &x) or !runtime.saveLastX()) return true;
    const blob = abi.registerUnitBlob(runtime.REGISTER_Y).*;
    runtime.real34ToReal(runtime.registerReal34Ptr(runtime.REGISTER_Y), &y);
    percentReal(&x, &y, &result);
    _ = runtime.reallocateRegister(runtime.REGISTER_X, runtime.dtReal34, 0, runtime.amNone);
    runtime.convertRealToReal34ResultRegister(&result, runtime.REGISTER_X);
    unit_hooks.rewrap(runtime.REGISTER_X, blob);
    runtime.adjustResult(runtime.REGISTER_X, false, true, runtime.REGISTER_X, no_register, no_register);
    return true;
}

pub fn percent(unused_but_mandatory_parameter: u16) void {
    _ = unused_but_mandatory_parameter;

    var register_x = std.mem.zeroes(runtime.real_t);
    var register_y = std.mem.zeroes(runtime.real_t);
    var result = std.mem.zeroes(runtime.real_t);
    var exact_result: runtime.real34_t = undefined;
    const type_x = runtime.getRegisterDataType(runtime.REGISTER_X);
    const type_y = runtime.getRegisterDataType(runtime.REGISTER_Y);
    // The product of a long integer and a finite value is exact where the
    // scaled coefficients fit a real34.
    const exact_product = (type_x == runtime.dtLongInteger or type_y == runtime.dtLongInteger) and
        runtime.multiplyRegisterValuesToReal34Scaled(runtime.REGISTER_X, runtime.REGISTER_Y, -2, &exact_result);

    if (comptime runtime.option_unit_algebra) {
        if (percentOfUnitValue(type_x, type_y)) return;
    }

    if (!exact_product and (!runtime.getRegisterAsReal(runtime.REGISTER_X, &register_x) or !runtime.getRegisterAsReal(runtime.REGISTER_Y, &register_y))) {
        return;
    }

    if (!runtime.saveLastX()) {
        return;
    }

    _ = runtime.reallocateRegister(runtime.REGISTER_X, runtime.dtReal34, 0, runtime.amNone);
    if (exact_product) {
        runtime.registerReal34Ptr(runtime.REGISTER_X).* = exact_result;
    } else {
        percentReal(&register_x, &register_y, &result);
        runtime.convertRealToReal34ResultRegister(&result, runtime.REGISTER_X);
    }
    runtime.adjustResult(runtime.REGISTER_X, false, true, runtime.REGISTER_X, no_register, no_register);
}
