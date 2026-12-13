// SPDX-License-Identifier: GPL-3.0-only
//
// C's `%0<N>d` for a signed integer, as a `{f}` argument. std-only, zero externs,
// so the format oracle (`build/tests/format/format_spec.zig`) proves this exact
// code byte-identical to libc and the shipping `abi` re-exports it.
//
// Why not std.fmt: `{d:0>N}` on a signed value prints a '+' before any value at
// or above zero and pads ahead of a '-', where C prints no sign on such a value
// and pads after the '-'. A value that cannot be negative is printed unsigned
// with `{d:0>N}`; this is for one that can.

const std = @import("std");

/// `value` as C's `%0<width>d` prints it.
pub fn cZeroPadded(value: i64, width: u8) CZeroPadded {
    return .{ .value = value, .width = width };
}

pub const CZeroPadded = struct {
    value: i64,
    width: u8,

    pub fn format(self: CZeroPadded, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        var digits_width: usize = self.width;
        if (self.value < 0) {
            try writer.writeByte('-');
            digits_width -|= 1;
        }
        try writer.printInt(@abs(self.value), 10, .lower, .{ .width = digits_width, .fill = '0' });
    }
};
