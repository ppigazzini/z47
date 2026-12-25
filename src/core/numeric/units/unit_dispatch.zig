// SPDX-License-Identifier: GPL-3.0-only
//
// unitDyadicCoreFor of unitAlgebra.c. It knows the four arithmetic matrices, whose
// owners call the algebra, so it is a file of its own above both.

const abi = @import("abi");

const addition_cells = @import("../arithmetic/addition_cells.zig");
const subtraction_cells = @import("../arithmetic/subtraction_cells.zig");
const multiplication_cells = @import("../arithmetic/multiplication_cells.zig");
const division_cells = @import("../arithmetic/division_cells.zig");
const algebra = @import("unit_algebra.zig");
const runtime = @import("../command_wrappers/runtime.zig");

const units = abi.units;

/// An add, subtract, multiply or divide matrix, indexed by the types of X and Y.
const DispatchMatrix = @TypeOf(addition_cells.addition);

/// The STO+/RCL+ family names its matrix; Y contains the accumulator, which keeps
/// its own units. An unknown matrix with a unit operand blocks.
pub export fn unitDyadicCoreFor(op: *const DispatchMatrix) callconv(.c) bool {
    if (op == &addition_cells.addition) {
        return algebra.unitDyadicCore(units.UNIT_DYA_ADD, false, &addition_cells.unit_string_sums);
    }
    if (op == &subtraction_cells.subtraction) {
        return algebra.unitDyadicCore(units.UNIT_DYA_SUB, false, null);
    }
    if (op == &multiplication_cells.multiplication_table) {
        return algebra.unitDyadicCore(units.UNIT_DYA_MUL, false, null);
    }
    if (op == &division_cells.division_table) {
        return algebra.unitDyadicCore(units.UNIT_DYA_DIV, false, null);
    }
    return algebra.unitTypeBlocksOp(runtime.REGISTER_X, runtime.REGISTER_Y);
}
