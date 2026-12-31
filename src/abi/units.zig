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

/// The masterUnits index of each unit, by its serialization name.
pub const row = struct {
    pub const m: u8 = 0;
    pub const mm: u8 = 1;
    pub const cm: u8 = 2;
    pub const km: u8 = 3;
    pub const in: u8 = 4;
    pub const ft: u8 = 5;
    pub const sft: u8 = 6;
    pub const yd: u8 = 7;
    pub const mi: u8 = 8;
    pub const nmi: u8 = 9;
    pub const fathom: u8 = 10;
    pub const fur: u8 = 11;
    pub const point: u8 = 12;
    pub const au: u8 = 13;
    pub const ly: u8 = 14;
    pub const pc: u8 = 15;
    pub const li: u8 = 16;
    pub const chi: u8 = 17;
    pub const yin: u8 = 18;
    pub const cun: u8 = 19;
    pub const zhang: u8 = 20;
    pub const fen: u8 = 21;
    pub const brds: u8 = 22;
    pub const banana: u8 = 23;
    pub const m2: u8 = 24;
    pub const mm2: u8 = 25;
    pub const km2: u8 = 26;
    pub const ha: u8 = 27;
    pub const acre: u8 = 28;
    pub const acreus: u8 = 29;
    pub const mu: u8 = 30;
    pub const ft2: u8 = 31;
    pub const in2: u8 = 32;
    pub const mi2: u8 = 33;
    pub const nmi2: u8 = 34;
    pub const m3: u8 = 35;
    pub const L: u8 = 36;
    pub const mL: u8 = 37;
    pub const mm3: u8 = 38;
    pub const in3: u8 = 39;
    pub const ft3: u8 = 40;
    pub const galuk: u8 = 41;
    pub const galus: u8 = 42;
    pub const flozuk: u8 = 43;
    pub const flozus: u8 = 44;
    pub const qtuk: u8 = 45;
    pub const qtus: u8 = 46;
    pub const pintuk: u8 = 47;
    pub const pintus: u8 = 48;
    pub const cupuk: u8 = 49;
    pub const cupus: u8 = 50;
    pub const tbspuk: u8 = 51;
    pub const tbspus: u8 = 52;
    pub const tspuk: u8 = 53;
    pub const tspus: u8 = 54;
    pub const barrel: u8 = 55;
    pub const kg: u8 = 56;
    pub const g: u8 = 57;
    pub const t: u8 = 58;
    pub const lbs: u8 = 59;
    pub const oz: u8 = 60;
    pub const stone: u8 = 61;
    pub const cwt: u8 = 62;
    pub const shortcwt: u8 = 63;
    pub const shortton: u8 = 64;
    pub const longton: u8 = 65;
    pub const troz: u8 = 66;
    pub const carat: u8 = 67;
    pub const jin: u8 = 68;
    pub const liang: u8 = 69;
    pub const fir: u8 = 70;
    pub const slug: u8 = 71;
    pub const slinch: u8 = 72;
    pub const blob: u8 = 73;
    pub const s: u8 = 74;
    pub const year: u8 = 75;
    pub const ftn: u8 = 76;
    pub const K: u8 = 77;
    pub const degC: u8 = 78;
    pub const degF: u8 = 79;
    pub const degR: u8 = 80;
    pub const eVkB: u8 = 81;
    pub const Pa: u8 = 82;
    pub const kPa: u8 = 83;
    pub const MPa: u8 = 84;
    pub const bar: u8 = 85;
    pub const atm: u8 = 86;
    pub const psi: u8 = 87;
    pub const ksi: u8 = 88;
    pub const torr: u8 = 89;
    pub const mmHg: u8 = 90;
    pub const inHg: u8 = 91;
    pub const lbfft2: u8 = 92;
    pub const J: u8 = 93;
    pub const Wh: u8 = 94;
    pub const kWh: u8 = 95;
    pub const cal: u8 = 96;
    pub const Btu: u8 = 97;
    pub const eV: u8 = 98;
    pub const erg: u8 = 99;
    pub const foe: u8 = 100;
    pub const W: u8 = 101;
    pub const hpE: u8 = 102;
    pub const hpM: u8 = 103;
    pub const hpUK: u8 = 104;
    pub const N: u8 = 105;
    pub const lbf: u8 = 106;
    pub const kgf: u8 = 107;
    pub const Nm: u8 = 108;
    pub const ftlbf: u8 = 109;
    pub const inlbf: u8 = 110;
    pub const mps: u8 = 111;
    pub const kmh: u8 = 112;
    pub const mph: u8 = 113;
    pub const knot: u8 = 114;
    pub const fps: u8 = 115;
    pub const furftn: u8 = 116;
    pub const rad: u8 = 117;
    pub const radps: u8 = 118;
    pub const rpm: u8 = 119;
    pub const degps: u8 = 120;
    pub const mps2: u8 = 121;
    pub const fps2: u8 = 122;
    pub const ins2: u8 = 123;
    pub const kgm3: u8 = 124;
    pub const lbsin3: u8 = 125;
    pub const tmm3: u8 = 126;
    pub const blobin3: u8 = 127;
    pub const Npm: u8 = 128;
    pub const lbfpft: u8 = 129;
    pub const kgfpm: u8 = 130;
    pub const kgpm: u8 = 131;
    pub const lbspft: u8 = 132;
    pub const m4: u8 = 133;
    pub const mm4: u8 = 134;
    pub const in4: u8 = 135;
    pub const m6: u8 = 136;
    pub const mm6: u8 = 137;
    pub const in6: u8 = 138;
    pub const A: u8 = 139;
    pub const mol: u8 = 140;
    pub const cd: u8 = 141;
    pub const V: u8 = 142;
    pub const ohm: u8 = 143;
    pub const C: u8 = 144;
    pub const F: u8 = 145;
    pub const H: u8 = 146;
    pub const S: u8 = 147;
    pub const Wb: u8 = 148;
    pub const T: u8 = 149;
    pub const Hz: u8 = 150;
    pub const Ah: u8 = 151;
    pub const min: u8 = 152;
    pub const h: u8 = 153;
    pub const d: u8 = 154;
    pub const mil: u8 = 155;
    pub const chain: u8 = 156;
    pub const rd: u8 = 157;
    pub const fermi: u8 = 158;
    pub const a: u8 = 159;
    pub const b: u8 = 160;
    pub const bu: u8 = 161;
    pub const pk: u8 = 162;
    pub const fbm: u8 = 163;
    pub const st: u8 = 164;
    pub const galC: u8 = 165;
    pub const grain: u8 = 166;
    pub const lbt: u8 = 167;
    pub const Da: u8 = 168;
    pub const dyn: u8 = 169;
    pub const pdl: u8 = 170;
    pub const kip: u8 = 171;
    pub const therm: u8 = 172;
    pub const inH2O: u8 = 173;
    pub const deg: u8 = 174;
    pub const grad: u8 = 175;
    pub const arcmin: u8 = 176;
    pub const as: u8 = 177;
    pub const sr: u8 = 178;
    pub const lm: u8 = 179;
    pub const lx: u8 = 180;
    pub const fc: u8 = 181;
    pub const ph: u8 = 182;
    pub const sb: u8 = 183;
    pub const lam: u8 = 184;
    pub const flam: u8 = 185;
    pub const Gy: u8 = 186;
    pub const Sv: u8 = 187;
    pub const Bq: u8 = 188;
    pub const Ci: u8 = 189;
    pub const R: u8 = 190;
    pub const P: u8 = 191;
    pub const St: u8 = 192;
    pub const c: u8 = 193;
    pub const ga: u8 = 194;
    pub const angstrom: u8 = 195;
    pub const @"var": u8 = 196;
    pub const varh: u8 = 197;
    pub const VA: u8 = 198;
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
