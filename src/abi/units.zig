// SPDX-License-Identifier: GPL-3.0-only
//
// The layouts and numbers of the unit algebra that more than one owner reads:
// typeDefinitions.h unitTerm_t and unitBlob_t, the unitAlgebra.h rows, and the
// items the UNITS menus dispatch on. The tables and the algebra live in
// core/numeric/units/.

const std = @import("std");

/// dataType_t of a real34 followed by a UnitBlob. No register contains one in a build
/// without OPTION_UNIT_ALGEBRA, so an owner that only measures or copies a payload
/// names it on every target.
pub const dtUnitReal34: u32 = 10;
/// UNIT_REAL34_SIZE_IN_BLOCKS: the real34 and its unit expression.
pub const UNIT_REAL34_SIZE_IN_BLOCKS: u16 = (16 + @sizeOf(UnitBlob)) / 4;

/// Dimension exponents over m, kg, s, A, K, mol, cd, rad.
pub const UNIT_DIM_COUNT = 8;
/// One term per dimension, so every expression has an SI base form.
pub const UNIT_MAX_TERMS = 8;
/// UnitTerm.idx of an unused term.
pub const UNIT_TERM_EMPTY: u8 = 0xff;

/// unitTerm_t: a masterUnits row, its exponent in HALF units (+2 is ^1, +1 is
/// ^0.5) and its SI prefix as a decimal exponent (k = 3, u = -6, 0 = none). The
/// prefix binds to the symbol and the exponent covers both, the printed
/// convention: km^2 is (km)^2 = 10^6 m^2.
pub const UnitTerm = extern struct {
    idx: u8,
    exp2: i8,
    pfx: i8,

    pub const empty: UnitTerm = .{ .idx = UNIT_TERM_EMPTY, .exp2 = 0, .pfx = 0 };

    pub fn isEmpty(term: UnitTerm) bool {
        return term.idx == UNIT_TERM_EMPTY;
    }
};

/// unitBlob_t: a unit expression. It follows the real34 in a dtUnitReal34
/// register's data.
pub const UnitBlob = extern struct {
    term: [UNIT_MAX_TERMS]UnitTerm,

    pub const empty: UnitBlob = .{ .term = @splat(.empty) };
};

/// conversionUnits.h unitType_t: the group of a unit or of a conversion pair.
pub const UnitType = enum(u8) {
    not_configurable,
    distance,
    area,
    volume,
    mass,
    time,
    temperature,
    pressure,
    energy,
    power,
    force,
    torque,
    speed,
    angle,
    angular_speed,
    fuelecon,
    evecon,
    acceleration,
    density,
    linear_force_density,
    linear_mass_density,
    second_moment_of_area,
    warping_constant,
    luminous,
    radiation,
    viscosity,
};

/// The offset applies when the whole expression is this unit to the power 1.
pub const UF_AFFINE: u8 = 0x80;
/// A coherent SI unit.
pub const UF_SIBASE: u8 = 0x40;
/// The scale DIVIDES by toSI: the row reuses a divide-direction constant.
pub const UF_RECIP: u8 = 0x20;

/// masterUnit_t: value_in_SI = value_in_unit x toSI x 10^exp10, plus the affine
/// offset for a single-term degC or degF expression. `toSI` is the byte offset of
/// the scale in the constants blob.
pub const MasterUnit = struct {
    /// The display form in the C47 character set; the serialization name derives
    /// from it.
    symbol: [:0]const u8,
    toSI: u32,
    dim: [UNIT_DIM_COUNT]i8,
    exp10: i8,
    /// The UnitType in the low five bits, UF_* above.
    flagsGroup: u8,
};

/// unitCompoundRow_t: a row whose symbol is an expression of two others.
pub const UnitCompoundRow = extern struct {
    row: u8,
    lead: u8,
    leadPower: i8,
    next: u8,
    nextPower: i8,
};

/// unitsMenu_t: the units one MNU_U_* menu shows, six per page.
pub const UnitsMenu = extern struct {
    menuItem: i16,
    count: u8,
    units: [*]const u8,

    pub fn cells(menu: *const UnitsMenu) []const u8 {
        return menu.units[0..menu.count];
    }
};

/// The longest text unitToAsciiString writes: UNIT_MAX_TERMS terms of the longest
/// names in the table, each with a prefix and "^-63.5", and the "1" of a pure
/// quotient.
pub const UNIT_ASCII_MAX = 111;

/// fnUnitOp's parameter is (op << 8) | row.
pub const UNIT_OP_ATTACH: u16 = 0;
pub const UNIT_OP_CONVERT: u16 = 1;
pub const UNIT_OP_DIVIDE: u16 = 2;

/// fnUnitPfx's parameter is (op << 8) | prefix slot: slot 0 is no prefix, else the
/// unitPrefixes index plus one.
pub const UNIT_PFX_SET: u16 = 0;
pub const UNIT_PFX_CONVERT: u16 = 1;

/// UNIT_PFX_PARAM, and the parameter of a UNITOP cell: the operation above the row
/// or slot.
pub fn opParam(op: u16, index: u8) u16 {
    return (op << 8) | index;
}

/// unitDyadicCore's operation.
pub const UNIT_DYA_ADD: u8 = 0;
pub const UNIT_DYA_SUB: u8 = 1;
pub const UNIT_DYA_MUL: u8 = 2;
pub const UNIT_DYA_DIV: u8 = 3;

/// The arms of UNIT_DYA_ADD with a string operand, which addition.c owns: a string
/// in Y plus a unit value, and any value in Y plus a string.
pub const StringSums = struct {
    addStriUnit: *const fn () void,
    addRegYStri: *const fn () callconv(.c) void,
};

/// unitCompareSI and unitCompareOrder: neither side has a unit, both sides are of
/// one dimension, or the comparison is a type error.
pub const UNIT_CMP_NONE: u8 = 0;
pub const UNIT_CMP_OK: u8 = 1;
pub const UNIT_CMP_REFUSED: u8 = 2;

/// defines.h: an assignment parameter of a UNITS cell, below ASSIGN_LABELS.
pub const ASSIGN_UNITS: i16 = 20000;
/// defines.h: the longest unit UENTRY takes.
pub const UNIT_ENTRY_MAX_GLYPHS = 32;

pub const ITM_UCOMB: i16 = 3181;
pub const ITM_UNITOP: i16 = 3183;
pub const ITM_UNITPFX: i16 = 3189;
pub const ITM_UENTRY: i16 = 3190;
pub const MNU_UNITS: i16 = 3191;
pub const MNU_U_LENGTH: i16 = 3192;
pub const MNU_U_AREA: i16 = 3193;
pub const MNU_U_VOLUME: i16 = 3194;
pub const MNU_U_MASS: i16 = 3195;
pub const MNU_U_TIME: i16 = 3196;
pub const MNU_U_TEMPERATURE: i16 = 3197;
pub const MNU_U_PRESSURE: i16 = 3198;
pub const MNU_U_FORCE: i16 = 3199;
pub const MNU_U_ENERGY: i16 = 3200;
pub const MNU_U_POWER: i16 = 3201;
pub const MNU_U_SPEED: i16 = 3202;
pub const MNU_U_ANGLE: i16 = 3203;
pub const MNU_U_ELEC: i16 = 3204;
pub const MNU_U_STRUCT: i16 = 3205;
pub const MNU_U_LIGHT: i16 = 3206;
pub const MNU_U_RADIATION: i16 = 3207;
pub const MNU_U_VISCOSITY: i16 = 3208;
pub const MNU_U_PREFIX: i16 = 3209;
pub const MNU_NIM_UNITS: i16 = 3211;
pub const ITM_UCNST: i16 = 3212;

comptime {
    std.debug.assert(@sizeOf(UnitTerm) == 3);
    std.debug.assert(@sizeOf(UnitBlob) == 24);
    std.debug.assert(@alignOf(UnitBlob) == 1);
}
