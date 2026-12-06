// SPDX-License-Identifier: GPL-3.0-only
//
// The bounds config.c applies to a setting that arrives from a file, a register
// or a program step rather than from its own command: the base of a short
// integer and the days of the week rule. Pure value helpers, reachable as
// `abi.config_bounds.*`; config.zig exports the C-ABI symbols upstream names.

/// The base of a short integer is 2 to 16, as in fnChangeBase and closeNIM. The
/// digit conversions divide by the base and index baseDigits[] with the remainder.
pub fn isShortIntegerBase(base: u32) bool {
    return base >= 2 and base <= 16;
}

/// Bound the base the integer entry continues with. 0 is no base: any other base
/// makes the next number a short integer.
pub fn boundLastIntegerBase(base: u32) u32 {
    return if (isShortIntegerBase(base)) base else 0;
}

/// Bound a week rule day arriving from a file. Both days index nameOfWday_en[]
/// when the rule is displayed, and a weekday is 1 (Monday) to 7 (Sunday).
pub fn boundWeekday(day: u8, defaultDay: u8) u8 {
    if (day < 1 or day > 7) {
        return defaultDay;
    }
    return day;
}
