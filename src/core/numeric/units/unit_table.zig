// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/unitTable.c: the master unit table, every unit of the
// algebra with its dimension vector and its scale onto the strict SI base, and the
// tables of prefixes, powered spellings, compound spellings and menu cells around
// it.
//
// Departure: a row's scale is the byte offset of its real_t in the generated
// constants blob, as in the owner's other constant tables, and unitScale reads it.
// Upstream's row holds the pointer. No C reads masterUnits here.

const std = @import("std");
const abi = @import("abi");
const units = abi.units;
const runtime = @import("../command_wrappers/runtime.zig");

comptime {
    // unitTable.c and unitAlgebra.c are empty without OPTION_UNIT_ALGEBRA.
    if (!runtime.option_unit_algebra) @compileError("the unit engine is in a build without option_unit_algebra");
}

const real_t = abi.Real;
const angularMode_t = runtime.angularMode_t;
const code_data_section = runtime.code_data_section;

const UF_AFFINE = units.UF_AFFINE;
const UF_SIBASE = units.UF_SIBASE;
const UF_RECIP = units.UF_RECIP;

const STD_A_RING = "\x80\xc5";
const STD_DEGREE = "\x80\xb0";
const STD_DOT = "\x80\xb7";
const STD_OMEGA = "\x83\xa9";
const STD_SPACE_3_PER_EM = "\xa0\x04";
const STD_SUB_B = "\xa4\xd1";
const STD_SUB_E = "\xa4\xd4";
const STD_SUB_M = "\xa4\xdc";
const STD_SUP_2 = "\xa1\x62";
const STD_SUP_3 = "\xa1\x63";
const STD_SUP_4 = "\xa1\x64";
const STD_SUP_6 = "\xa1\x66";
const STD_UK = "\xa4\x2d";
const STD_US = "\xa4\x2e";
const STD_a_BREVE = "\x81\x03";
const STD_a_GRAVE = "\x80\xe0";
const STD_e_MACRON = "\x81\x13";
const STD_i_BREVE = "\x81\x2d";
const STD_i_MACRON = "\x81\x2b";
const STD_litre = "\xa1\x13";
const STD_u_BREVE = "\x81\x6d";
const STD_u_GRAVE = "\x80\xf9";

fn group(unit_type: units.UnitType) u8 {
    return @backingInt(unit_type);
}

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

/// The dimension columns are HALF-unit exponents over m, kg, s, A, K, mol, cd, rad.
pub const masterUnits: [199]units.MasterUnit linksection(code_data_section) = .{
    .{ .symbol = "m", .toSI = 12512, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.distance) }, // m const_1
    .{ .symbol = "mm", .toSI = 12512, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.distance) }, // mm const_1
    .{ .symbol = "cm", .toSI = 12512, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -2, .flagsGroup = group(.distance) }, // cm const_1
    .{ .symbol = "km", .toSI = 12512, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 3, .flagsGroup = group(.distance) }, // km const_1
    .{ .symbol = "in", .toSI = 4264, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // in const_InchToM
    .{ .symbol = "ft", .toSI = 1932, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // ft const_FtToM
    .{ .symbol = "ft" ++ STD_US, .toSI = 1980, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // sft const39_SfeetToM
    .{ .symbol = "yd", .toSI = 2016, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // yd const_YardToM
    .{ .symbol = "mi", .toSI = 2312, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // mi const_MiToM
    .{ .symbol = "nmi", .toSI = 2328, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // nmi const_NmiToM
    .{ .symbol = "fathom", .toSI = 2032, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // fathom const_FathomToM
    .{ .symbol = "fur", .toSI = 3488, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // fur const_furToM
    .{ .symbol = "point", .toSI = 1884, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.distance) }, // point const39_PointToMm
    .{ .symbol = "au", .toSI = 2152, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // au const_AuToM
    .{ .symbol = "ly", .toSI = 2172, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // ly const_LyToM
    .{ .symbol = "pc", .toSI = 2192, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // pc const39_PcToM
    .{ .symbol = "l" ++ STD_i_BREVE, .toSI = 2228, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // li const_LiToM
    .{ .symbol = "ch" ++ STD_i_BREVE, .toSI = 5484, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // chi const39_1on3
    .{ .symbol = "y" ++ STD_i_BREVE ++ "n", .toSI = 5484, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 2, .flagsGroup = group(.distance) }, // yin const39_1on3
    .{ .symbol = "c" ++ STD_u_GRAVE ++ "n", .toSI = 5484, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -1, .flagsGroup = group(.distance) }, // cun const39_1on3
    .{ .symbol = "zh" ++ STD_a_GRAVE ++ "ng", .toSI = 5484, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 1, .flagsGroup = group(.distance) }, // zhang const39_1on3
    .{ .symbol = "f" ++ STD_e_MACRON ++ "n", .toSI = 5484, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -2, .flagsGroup = group(.distance) }, // fen const39_1on3
    .{ .symbol = "brds", .toSI = 3556, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // brds const_brdsTom
    .{ .symbol = "Banana", .toSI = 4136, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.distance) }, // banana const_bananamm
    .{ .symbol = "m" ++ STD_SUP_2, .toSI = 12512, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.area) }, // m2 const_1
    .{ .symbol = "mm" ++ STD_SUP_2, .toSI = 12512, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.area) }, // mm2 const_1
    .{ .symbol = "km" ++ STD_SUP_2, .toSI = 12512, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 6, .flagsGroup = group(.area) }, // km2 const_1
    .{ .symbol = "ha", .toSI = 13256, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.area) }, // ha const_10000
    .{ .symbol = "acre", .toSI = 2444, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 4, .flagsGroup = group(.area) }, // acre const_AccreToHa
    .{ .symbol = "acre" ++ STD_US, .toSI = 2464, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 4, .flagsGroup = group(.area) }, // acreus const39_AccreusToHa
    .{ .symbol = "m" ++ STD_u_BREVE, .toSI = 2500, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.area) }, // mu const_MuToM2
    .{ .symbol = "ft" ++ STD_SUP_2, .toSI = 1964, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.area) }, // ft2 const_Ft2ToM2
    .{ .symbol = "in" ++ STD_SUP_2, .toSI = 4572, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.area) }, // in2 const_In2ToMm2
    .{ .symbol = "mi" ++ STD_SUP_2, .toSI = 2064, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 6, .flagsGroup = group(.area) }, // mi2 const_MiSqToKmSq
    .{ .symbol = "nmi" ++ STD_SUP_2, .toSI = 2136, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 6, .flagsGroup = group(.area) }, // nmi2 const_NmiSqToKmSq
    .{ .symbol = "m" ++ STD_SUP_3, .toSI = 12512, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.volume) }, // m3 const_1
    .{ .symbol = STD_litre, .toSI = 12512, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.volume) }, // L const_1
    .{ .symbol = "m" ++ STD_litre, .toSI = 12512, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // mL const_1
    .{ .symbol = "mm" ++ STD_SUP_3, .toSI = 12512, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -9, .flagsGroup = group(.volume) }, // mm3 const_1
    .{ .symbol = "in" ++ STD_SUP_3, .toSI = 4004, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // in3 const_In3Ml
    .{ .symbol = "ft" ++ STD_SUP_3, .toSI = 4056, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.volume) }, // ft3 const_Ft3L
    .{ .symbol = "gal" ++ STD_UK, .toSI = 2656, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.volume) }, // galuk const_GalukToL
    .{ .symbol = "gal" ++ STD_US, .toSI = 2636, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.volume) }, // galus const_GalusToL
    .{ .symbol = "floz" ++ STD_UK, .toSI = 2512, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // flozuk const_FlozukToMl
    .{ .symbol = "floz" ++ STD_US, .toSI = 2528, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // flozus const_FlozusToMl
    .{ .symbol = "qt" ++ STD_UK, .toSI = 2672, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.volume) }, // qtuk const_QuartToL
    .{ .symbol = "qt" ++ STD_US, .toSI = 3892, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // qtus const_QtusMl
    .{ .symbol = "pint" ++ STD_UK, .toSI = 3860, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // pintuk const_PintukMl
    .{ .symbol = "pint" ++ STD_US, .toSI = 3844, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // pintus const_PintlqMl
    .{ .symbol = "cup" ++ STD_UK, .toSI = 3780, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // cupuk const_CupukMl
    .{ .symbol = "cup" ++ STD_US, .toSI = 3748, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // cupus const_CupcMl
    .{ .symbol = "tbsp" ++ STD_UK, .toSI = 3928, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // tbspuk const_TbspukMl
    .{ .symbol = "Tbsp" ++ STD_US, .toSI = 3908, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // tbspus const_TbspcMl
    .{ .symbol = "tsp" ++ STD_UK, .toSI = 3968, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // tspuk const39_TspukMl
    .{ .symbol = "tsp" ++ STD_US, .toSI = 3948, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -6, .flagsGroup = group(.volume) }, // tspus const_TspcMl
    .{ .symbol = "barrel", .toSI = 2688, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.volume) }, // barrel const_BarrelToM3
    .{ .symbol = "kg", .toSI = 12512, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.mass) }, // kg const_1
    .{ .symbol = "g", .toSI = 12512, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.mass) }, // g const_1
    .{ .symbol = "t", .toSI = 13124, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // t const_1000
    .{ .symbol = "lbs", .toSI = 2756, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // lbs const_LbToKg
    .{ .symbol = "oz", .toSI = 2720, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.mass) }, // oz const_OzToG
    .{ .symbol = "stone", .toSI = 2772, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // stone const_StoneToKg
    .{ .symbol = "cwt", .toSI = 2804, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // cwt const_CwtToKg
    .{ .symbol = "s.cwt", .toSI = 2788, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // shortcwt const_ShortcwtToKg
    .{ .symbol = "s.ton", .toSI = 2824, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // shortton const_ShorttonToKg
    .{ .symbol = "l.ton", .toSI = 2840, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // longton const_LongtonToKg
    .{ .symbol = "tr" ++ STD_SPACE_3_PER_EM ++ "oz", .toSI = 2740, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.mass) }, // troz const_TrozToG
    .{ .symbol = "carat", .toSI = 2708, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.mass) }, // carat const_CaratToG
    .{ .symbol = "j" ++ STD_i_MACRON ++ "n", .toSI = 5564, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // jin const_1on2
    .{ .symbol = "li" ++ STD_a_BREVE ++ "ng", .toSI = 5564, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = -1, .flagsGroup = group(.mass) }, // liang const_1on2
    .{ .symbol = "fir", .toSI = 3568, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // fir const_firToKg
    .{ .symbol = "slug", .toSI = 2968, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // slug const39_SlugToKg
    .{ .symbol = "slinch", .toSI = 3004, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // slinch const39_SlinchToKg
    .{ .symbol = "blob", .toSI = 3004, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // blob const39_SlinchToKg
    .{ .symbol = "s", .toSI = 12512, .dim = .{ 0, 0, 2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.time) }, // s const_1
    .{ .symbol = "year", .toSI = 3448, .dim = .{ 0, 0, 2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.time) }, // year const_YearToS
    .{ .symbol = "ftn", .toSI = 3504, .dim = .{ 0, 0, 2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.time) }, // ftn const_ftnToS
    .{ .symbol = "K", .toSI = 12512, .dim = .{ 0, 0, 0, 0, 2, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.temperature) }, // K const_1
    .{ .symbol = STD_DEGREE ++ "C", .toSI = 12512, .dim = .{ 0, 0, 0, 0, 2, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_AFFINE | group(.temperature) }, // degC const_1
    .{ .symbol = STD_DEGREE ++ "F", .toSI = 12572, .dim = .{ 0, 0, 0, 0, 2, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_RECIP | UF_AFFINE | group(.temperature) }, // degF const_9on5
    .{ .symbol = STD_DEGREE ++ "R", .toSI = 12572, .dim = .{ 0, 0, 0, 0, 2, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.temperature) }, // degR const_9on5
    .{ .symbol = "eV/k" ++ STD_SUB_B, .toSI = 4228, .dim = .{ 0, 0, 0, 0, 2, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.temperature) }, // eVkB const39_kBeVK
    .{ .symbol = "Pa", .toSI = 12512, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.pressure) }, // Pa const_1
    .{ .symbol = "kPa", .toSI = 3372, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // kPa const_KpaToPa
    .{ .symbol = "MPa", .toSI = 12512, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 6, .flagsGroup = group(.pressure) }, // MPa const_1
    .{ .symbol = "bar", .toSI = 3344, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // bar const_BarToPa
    .{ .symbol = "atm", .toSI = 3356, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // atm const_AtmToPa
    .{ .symbol = "psi", .toSI = 3308, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // psi const39_PsiToPa
    .{ .symbol = "ksi", .toSI = 4376, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 6, .flagsGroup = group(.pressure) }, // ksi const39_KsiToMpa
    .{ .symbol = "torr", .toSI = 3240, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // torr const39_TorrToPa
    .{ .symbol = "mmHg", .toSI = 3276, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // mmHg const_MmhgToPa
    .{ .symbol = "inHg", .toSI = 3292, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // inHg const_InhgToPa
    .{ .symbol = "lbf/ft" ++ STD_SUP_2, .toSI = 4340, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // lbfft2 const39_Lbsft2ToPa
    .{ .symbol = "J", .toSI = 12512, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.energy) }, // J const_1
    .{ .symbol = "Wh", .toSI = 3184, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.energy) }, // Wh const_WhToJ
    .{ .symbol = "kWh", .toSI = 3384, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.energy) }, // kWh const_KwhToJ
    .{ .symbol = "cal", .toSI = 3148, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.energy) }, // cal const_CalToJ
    .{ .symbol = "Btu", .toSI = 3164, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.energy) }, // Btu const_BtuToJ
    .{ .symbol = "eV", .toSI = 156, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.energy) }, // eV const_e
    .{ .symbol = "erg", .toSI = 12512, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = -7, .flagsGroup = group(.energy) }, // erg const_1
    .{ .symbol = "foe", .toSI = 12512, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 44, .flagsGroup = group(.energy) }, // foe const_1
    .{ .symbol = "W", .toSI = 12512, .dim = .{ 4, 2, -6, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.power) }, // W const_1
    .{ .symbol = "hp" ++ STD_SUB_E, .toSI = 3436, .dim = .{ 4, 2, -6, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.power) }, // hpE const_HpeToW
    .{ .symbol = "hp" ++ STD_SUB_M, .toSI = 3396, .dim = .{ 4, 2, -6, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.power) }, // hpM const_HpmToW
    .{ .symbol = "hp" ++ STD_UK, .toSI = 3412, .dim = .{ 4, 2, -6, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.power) }, // hpUK const_HpukToW
    .{ .symbol = "N", .toSI = 12512, .dim = .{ 2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.force) }, // N const_1
    .{ .symbol = "lbf", .toSI = 3220, .dim = .{ 2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.force) }, // lbf const_LbfToN
    .{ .symbol = "kgf", .toSI = 436, .dim = .{ 2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.force) }, // kgf const_gEarth
    .{ .symbol = "N" ++ STD_DOT ++ "m", .toSI = 12512, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.torque) }, // Nm const_1
    .{ .symbol = "ft" ++ STD_DOT ++ "lbf", .toSI = 3464, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.torque) }, // ftlbf const_LbfftToNm
    .{ .symbol = "in" ++ STD_DOT ++ "lbf", .toSI = 4316, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.torque) }, // inlbf const_InlbsToNm
    .{ .symbol = "m/s", .toSI = 12512, .dim = .{ 2, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.speed) }, // mps const_1
    .{ .symbol = "km/h", .toSI = 2344, .dim = .{ 2, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.speed) }, // kmh const39_Kmphmps
    .{ .symbol = "mph", .toSI = 2392, .dim = .{ 2, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.speed) }, // mph const_Mphmps
    .{ .symbol = "knot", .toSI = 2860, .dim = .{ 2, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.speed) }, // knot const39_KnotToMps
    .{ .symbol = "ft/s", .toSI = 3720, .dim = .{ 2, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.speed) }, // fps const_fpsToMps
    .{ .symbol = "fur/ftn", .toSI = 3520, .dim = .{ 2, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.speed) }, // furftn const39_fpfToMps
    .{ .symbol = "rad", .toSI = 12512, .dim = .{ 0, 0, 0, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.angle) }, // rad const_1
    .{ .symbol = "rad/s", .toSI = 12512, .dim = .{ 0, 0, -2, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.angular_speed) }, // radps const_1
    .{ .symbol = "RPM", .toSI = 2408, .dim = .{ 0, 0, -2, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = group(.angular_speed) }, // rpm const39_RpmRadps
    .{ .symbol = STD_DEGREE ++ "/s", .toSI = 13004, .dim = .{ 0, 0, -2, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.angular_speed) }, // degps const39_180onPi
    .{ .symbol = "m/s" ++ STD_SUP_2, .toSI = 12512, .dim = .{ 2, 0, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.acceleration) }, // mps2 const_1
    .{ .symbol = "ft/s" ++ STD_SUP_2, .toSI = 1932, .dim = .{ 2, 0, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.acceleration) }, // fps2 const_FtToM
    .{ .symbol = "in/s" ++ STD_SUP_2, .toSI = 4264, .dim = .{ 2, 0, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.acceleration) }, // ins2 const_InchToM
    .{ .symbol = "kg/m" ++ STD_SUP_3, .toSI = 12512, .dim = .{ -6, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.density) }, // kgm3 const_1
    .{ .symbol = "lbs/in" ++ STD_SUP_3, .toSI = 4448, .dim = .{ -6, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.density) }, // lbsin3 const39_Lbsin3ToKgm3
    .{ .symbol = "t/mm" ++ STD_SUP_3, .toSI = 12512, .dim = .{ -6, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 12, .flagsGroup = group(.density) }, // tmm3 const_1
    .{ .symbol = "blob/in" ++ STD_SUP_3, .toSI = 4484, .dim = .{ -6, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.density) }, // blobin3 const39_Kgm3ToBlobin3
    .{ .symbol = "N/m", .toSI = 12512, .dim = .{ 0, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.linear_force_density) }, // Npm const_1
    .{ .symbol = "lbf/ft", .toSI = 2968, .dim = .{ 0, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.linear_force_density) }, // lbfpft const39_SlugToKg
    .{ .symbol = "kgf/m", .toSI = 436, .dim = .{ 0, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.linear_force_density) }, // kgfpm const_gEarth
    .{ .symbol = "kg/m", .toSI = 12512, .dim = .{ -2, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.linear_mass_density) }, // kgpm const_1
    .{ .symbol = "lbs/ft", .toSI = 4520, .dim = .{ -2, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.linear_mass_density) }, // lbspft const39_LbsftToKgm
    .{ .symbol = "m" ++ STD_SUP_4, .toSI = 12512, .dim = .{ 8, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.second_moment_of_area) }, // m4 const_1
    .{ .symbol = "mm" ++ STD_SUP_4, .toSI = 12512, .dim = .{ 8, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -12, .flagsGroup = group(.second_moment_of_area) }, // mm4 const_1
    .{ .symbol = "in" ++ STD_SUP_4, .toSI = 4588, .dim = .{ 8, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -12, .flagsGroup = group(.second_moment_of_area) }, // in4 const_In4ToMm4
    .{ .symbol = "m" ++ STD_SUP_6, .toSI = 12512, .dim = .{ 12, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.warping_constant) }, // m6 const_1
    .{ .symbol = "mm" ++ STD_SUP_6, .toSI = 12512, .dim = .{ 12, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -18, .flagsGroup = group(.warping_constant) }, // mm6 const_1
    .{ .symbol = "in" ++ STD_SUP_6, .toSI = 4608, .dim = .{ 12, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -18, .flagsGroup = group(.warping_constant) }, // in6 const_In6ToMm6
    .{ .symbol = "A", .toSI = 12512, .dim = .{ 0, 0, 0, 2, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // A const_1
    .{ .symbol = "mol", .toSI = 12512, .dim = .{ 0, 0, 0, 0, 0, 2, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // mol const_1
    .{ .symbol = "cd", .toSI = 12512, .dim = .{ 0, 0, 0, 0, 0, 0, 2, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // cd const_1
    .{ .symbol = "V", .toSI = 12512, .dim = .{ 4, 2, -6, -2, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // V const_1
    .{ .symbol = STD_OMEGA, .toSI = 12512, .dim = .{ 4, 2, -6, -4, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // ohm const_1
    .{ .symbol = "C", .toSI = 12512, .dim = .{ 0, 0, 2, 2, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // C const_1
    .{ .symbol = "F", .toSI = 12512, .dim = .{ -4, -2, 8, 4, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // F const_1
    .{ .symbol = "H", .toSI = 12512, .dim = .{ 4, 2, -4, -4, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // H const_1
    .{ .symbol = "S", .toSI = 12512, .dim = .{ -4, -2, 6, 4, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // S const_1
    .{ .symbol = "Wb", .toSI = 12512, .dim = .{ 4, 2, -4, -2, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // Wb const_1
    .{ .symbol = "T", .toSI = 12512, .dim = .{ 0, 2, -4, -2, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // T const_1
    .{ .symbol = "Hz", .toSI = 12512, .dim = .{ 0, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.not_configurable) }, // Hz const_1
    .{ .symbol = "Ah", .toSI = 13192, .dim = .{ 0, 0, 2, 2, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.not_configurable) }, // Ah const_3600
    .{ .symbol = "min", .toSI = 13040, .dim = .{ 0, 0, 2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.time) }, // min const_60
    .{ .symbol = "h", .toSI = 13192, .dim = .{ 0, 0, 2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.time) }, // h const_3600
    .{ .symbol = "d", .toSI = 13280, .dim = .{ 0, 0, 2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.time) }, // d const_86400
    .{ .symbol = "mil", .toSI = 4264, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.distance) }, // mil const_InchToM
    .{ .symbol = "chain", .toSI = 4704, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // chain const39_ChainToM
    .{ .symbol = "rd", .toSI = 4740, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.distance) }, // rd const39_RodToM
    .{ .symbol = "fermi", .toSI = 12512, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -15, .flagsGroup = group(.distance) }, // fermi const_1
    .{ .symbol = "a", .toSI = 12512, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 2, .flagsGroup = group(.area) }, // a const_1
    .{ .symbol = "b", .toSI = 12512, .dim = .{ 4, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -28, .flagsGroup = group(.area) }, // b const_1
    .{ .symbol = "bu", .toSI = 4776, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.volume) }, // bu const_BushelToM3
    .{ .symbol = "pk", .toSI = 4796, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.volume) }, // pk const_PeckToM3
    .{ .symbol = "fbm", .toSI = 4816, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.volume) }, // fbm const_FbmToM3
    .{ .symbol = "st", .toSI = 12512, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.volume) }, // st const_1
    .{ .symbol = "galC", .toSI = 2656, .dim = .{ 6, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.volume) }, // galC const_GalukToL
    .{ .symbol = "grain", .toSI = 4836, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.mass) }, // grain const_GrainToG
    .{ .symbol = "lbt", .toSI = 4852, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = -3, .flagsGroup = group(.mass) }, // lbt const_LbtToG
    .{ .symbol = "Da", .toSI = 4872, .dim = .{ 0, 2, 0, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.mass) }, // Da const15_AmuToKg
    .{ .symbol = "dyn", .toSI = 12512, .dim = .{ 2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = -5, .flagsGroup = group(.force) }, // dyn const_1
    .{ .symbol = "pdl", .toSI = 4892, .dim = .{ 2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.force) }, // pdl const_PdlToN
    .{ .symbol = "kip", .toSI = 3220, .dim = .{ 2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 3, .flagsGroup = group(.force) }, // kip const_LbfToN
    .{ .symbol = "therm", .toSI = 4912, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.energy) }, // therm const_ThermToJ
    .{ .symbol = "inH2O", .toSI = 4928, .dim = .{ -2, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.pressure) }, // inH2O const_Inh2oToPa
    .{ .symbol = STD_DEGREE, .toSI = 13004, .dim = .{ 0, 0, 0, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.angle) }, // deg const39_180onPi
    .{ .symbol = "grad", .toSI = 13052, .dim = .{ 0, 0, 0, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.angle) }, // grad const39_200onPi
    .{ .symbol = "arcmin", .toSI = 4944, .dim = .{ 0, 0, 0, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.angle) }, // arcmin const39_10800onPi
    .{ .symbol = "as", .toSI = 4980, .dim = .{ 0, 0, 0, 0, 0, 0, 0, 2 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.angle) }, // as const39_648000onPi
    .{ .symbol = "sr", .toSI = 12512, .dim = .{ 0, 0, 0, 0, 0, 0, 0, 4 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.angle) }, // sr const_1
    .{ .symbol = "lm", .toSI = 12512, .dim = .{ 0, 0, 0, 0, 0, 0, 2, 4 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.luminous) }, // lm const_1
    .{ .symbol = "lx", .toSI = 12512, .dim = .{ -4, 0, 0, 0, 0, 0, 2, 4 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.luminous) }, // lx const_1
    .{ .symbol = "fc", .toSI = 1964, .dim = .{ -4, 0, 0, 0, 0, 0, 2, 4 }, .exp10 = 0, .flagsGroup = UF_RECIP | group(.luminous) }, // fc const_Ft2ToM2
    .{ .symbol = "ph", .toSI = 12512, .dim = .{ -4, 0, 0, 0, 0, 0, 2, 4 }, .exp10 = 4, .flagsGroup = group(.luminous) }, // ph const_1
    .{ .symbol = "sb", .toSI = 12512, .dim = .{ -4, 0, 0, 0, 0, 0, 2, 0 }, .exp10 = 4, .flagsGroup = group(.luminous) }, // sb const_1
    .{ .symbol = "lam", .toSI = 13648, .dim = .{ -4, 0, 0, 0, 0, 0, 2, 0 }, .exp10 = 4, .flagsGroup = group(.luminous) }, // lam const39_1onpi
    .{ .symbol = "flam", .toSI = 5040, .dim = .{ -4, 0, 0, 0, 0, 0, 2, 0 }, .exp10 = 0, .flagsGroup = group(.luminous) }, // flam const39_FlamToCdm2
    .{ .symbol = "Gy", .toSI = 12512, .dim = .{ 4, 0, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = UF_SIBASE | group(.radiation) }, // Gy const_1
    .{ .symbol = "Sv", .toSI = 12512, .dim = .{ 4, 0, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.radiation) }, // Sv const_1
    .{ .symbol = "Bq", .toSI = 12512, .dim = .{ 0, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.radiation) }, // Bq const_1
    .{ .symbol = "Ci", .toSI = 5016, .dim = .{ 0, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.radiation) }, // Ci const_CiToBq
    .{ .symbol = "R", .toSI = 5028, .dim = .{ 0, -2, 2, 2, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.radiation) }, // R const_RToCkg
    .{ .symbol = "P", .toSI = 12512, .dim = .{ -2, 2, -2, 0, 0, 0, 0, 0 }, .exp10 = -1, .flagsGroup = group(.viscosity) }, // P const_1
    .{ .symbol = "St", .toSI = 12512, .dim = .{ 4, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = -4, .flagsGroup = group(.viscosity) }, // St const_1
    .{ .symbol = "c", .toSI = 68, .dim = .{ 2, 0, -2, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.speed) }, // c const_c
    .{ .symbol = "ga", .toSI = 436, .dim = .{ 2, 0, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.acceleration) }, // ga const_gEarth
    .{ .symbol = STD_A_RING, .toSI = 12512, .dim = .{ 2, 0, 0, 0, 0, 0, 0, 0 }, .exp10 = -10, .flagsGroup = group(.distance) }, // angstrom const_1
    .{ .symbol = "var", .toSI = 12512, .dim = .{ 4, 2, -6, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.not_configurable) }, // var const_1
    .{ .symbol = "varh", .toSI = 13192, .dim = .{ 4, 2, -4, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.not_configurable) }, // varh const_3600
    .{ .symbol = "V" ++ STD_DOT ++ "A", .toSI = 12512, .dim = .{ 4, 2, -6, 0, 0, 0, 0, 0 }, .exp10 = 0, .flagsGroup = group(.not_configurable) }, // VA const_1
};

/// The masterUnits index of each dimension's base unit.
pub const unitBaseOfDim: [units.UNIT_DIM_COUNT]u8 linksection(code_data_section) = .{ row.m, row.kg, row.s, row.A, row.K, row.mol, row.cd, row.rad };

/// One SI prefix. The spelling is the serialization form and, through the same
/// glyph mapping the unit symbols use, the display form: micro is the one prefix
/// whose printed symbol is not its ascii, and it renders as STD_mu.
pub const UnitPrefix = struct { exp10: i8, ascii: [:0]const u8 };

pub const unitPrefixes: [24]UnitPrefix linksection(code_data_section) = .{
    .{ .exp10 = -30, .ascii = "q" },
    .{ .exp10 = -27, .ascii = "r" },
    .{ .exp10 = -24, .ascii = "y" },
    .{ .exp10 = -21, .ascii = "z" },
    .{ .exp10 = -18, .ascii = "a" },
    .{ .exp10 = -15, .ascii = "f" },
    .{ .exp10 = -12, .ascii = "p" },
    .{ .exp10 = -9, .ascii = "n" },
    .{ .exp10 = -6, .ascii = "u" },
    .{ .exp10 = -3, .ascii = "m" },
    .{ .exp10 = -2, .ascii = "c" },
    .{ .exp10 = -1, .ascii = "d" },
    .{ .exp10 = 1, .ascii = "da" },
    .{ .exp10 = 2, .ascii = "h" },
    .{ .exp10 = 3, .ascii = "k" },
    .{ .exp10 = 6, .ascii = "M" },
    .{ .exp10 = 9, .ascii = "G" },
    .{ .exp10 = 12, .ascii = "T" },
    .{ .exp10 = 15, .ascii = "P" },
    .{ .exp10 = 18, .ascii = "E" },
    .{ .exp10 = 21, .ascii = "Z" },
    .{ .exp10 = 24, .ascii = "Y" },
    .{ .exp10 = 27, .ascii = "R" },
    .{ .exp10 = 30, .ascii = "Q" },
};

/// The rows an SI prefix may attach to: the coherent power-1 symbols, plus the
/// accepted non-SI units the prefixes are printed on in practice (litre, watt hour,
/// electronvolt, bar, tonne, arcsecond). kg is the SI base of mass, but the prefixes
/// build on the gram. A compound symbol is absent unless the printed convention fixes
/// which part the prefix binds to: kN.m does not state it, so the expression is built
/// from its parts, kN times m; kVA is kV.A, the prefix on the lead part, which is
/// where the entry puts it.
const unitsPrefixable: [34]u8 linksection(code_data_section) = .{
    row.m,    row.L,   row.g,  row.s,   row.K,   row.Pa, row.bar, row.J,
    row.Wh,   row.eV,  row.W,  row.N,   row.rad, row.A,  row.mol, row.cd,
    row.V,    row.ohm, row.C,  row.F,   row.H,   row.S,  row.Wb,  row.T,
    row.Hz,   row.Ah,  row.pc, row.cal, row.t,   row.Da, row.as,  row.@"var",
    row.varh, row.VA,
};

/// A (prefixable unit, prefix) pair and a row: the pair spells that row.
const UnitPrefixRow = struct { idx: u8, pfx: i8, row: u8 };

/// The pairs the table already spells as rows of their own: k with m is the km row,
/// not a prefixed m, so the serialization names stay unique.
const unitPrefixRows: [8]UnitPrefixRow linksection(code_data_section) = .{
    .{ .idx = row.m, .pfx = -3, .row = row.mm },
    .{ .idx = row.m, .pfx = -2, .row = row.cm },
    .{ .idx = row.m, .pfx = 3, .row = row.km },
    .{ .idx = row.L, .pfx = -3, .row = row.mL },
    .{ .idx = row.g, .pfx = 3, .row = row.kg },
    .{ .idx = row.Pa, .pfx = 3, .row = row.kPa },
    .{ .idx = row.Pa, .pfx = 6, .row = row.MPa },
    .{ .idx = row.Wh, .pfx = 3, .row = row.kWh },
};

/// The pairs whose spelling is a row of ANOTHER dimension, or another prefix on
/// another row, so the prefixed reading must not be formed: a femto tonne would print
/// ft and be read back as the foot, an atto second as and be read back as the
/// arcsecond, a deci arcsecond das and be read back as ten seconds.
const unitPrefixForbidden: [3]UnitPrefixRow linksection(code_data_section) = .{
    .{ .idx = row.t, .pfx = -15, .row = row.ft },
    .{ .idx = row.s, .pfx = -18, .row = row.as },
    .{ .idx = row.as, .pfx = -1, .row = row.s },
};

/// Rows that are another row raised to an integer power: the m2 row is m to the 2. No
/// blob keeps one: entry decomposes it onto its base, so m2 and m.m meet as one term,
/// the square root of an area lands back on the length, and the prefix and power
/// machinery take only power-1 symbols.
const unitPowerRows: [17]struct { row: u8, base: u8, power: u8 } linksection(code_data_section) = .{
    .{ .row = row.m2, .base = row.m, .power = 2 },
    .{ .row = row.mm2, .base = row.mm, .power = 2 },
    .{ .row = row.km2, .base = row.km, .power = 2 },
    .{ .row = row.ft2, .base = row.ft, .power = 2 },
    .{ .row = row.in2, .base = row.in, .power = 2 },
    .{ .row = row.mi2, .base = row.mi, .power = 2 },
    .{ .row = row.nmi2, .base = row.nmi, .power = 2 },
    .{ .row = row.m3, .base = row.m, .power = 3 },
    .{ .row = row.mm3, .base = row.mm, .power = 3 },
    .{ .row = row.in3, .base = row.in, .power = 3 },
    .{ .row = row.ft3, .base = row.ft, .power = 3 },
    .{ .row = row.m4, .base = row.m, .power = 4 },
    .{ .row = row.mm4, .base = row.mm, .power = 4 },
    .{ .row = row.in4, .base = row.in, .power = 4 },
    .{ .row = row.m6, .base = row.m, .power = 6 },
    .{ .row = row.mm6, .base = row.mm, .power = 6 },
    .{ .row = row.in6, .base = row.in, .power = 6 },
};

/// Rows whose symbol is written as an expression of other rows: the m/s row is m per s
/// and the N.m row is N times m. No blob keeps one: entry decomposes it onto its parts,
/// so the menu cell and the typed expression are one value, a power reaches the parts
/// and a component cancels against them. A row spelled as one name, mph or Wh, is a unit
/// and not an expression and stays one term. The eV/k_B row is the one expression that
/// cannot decompose: k_B is a constant and not a row.
const unitCompoundRows: [23]units.UnitCompoundRow linksection(code_data_section) = .{
    .{ .row = row.lbfft2, .lead = row.lbf, .leadPower = 1, .next = row.ft, .nextPower = -2 },
    .{ .row = row.Nm, .lead = row.N, .leadPower = 1, .next = row.m, .nextPower = 1 },
    .{ .row = row.ftlbf, .lead = row.ft, .leadPower = 1, .next = row.lbf, .nextPower = 1 },
    .{ .row = row.inlbf, .lead = row.in, .leadPower = 1, .next = row.lbf, .nextPower = 1 },
    .{ .row = row.mps, .lead = row.m, .leadPower = 1, .next = row.s, .nextPower = -1 },
    .{ .row = row.kmh, .lead = row.km, .leadPower = 1, .next = row.h, .nextPower = -1 },
    .{ .row = row.fps, .lead = row.ft, .leadPower = 1, .next = row.s, .nextPower = -1 },
    .{ .row = row.furftn, .lead = row.fur, .leadPower = 1, .next = row.ftn, .nextPower = -1 },
    .{ .row = row.radps, .lead = row.rad, .leadPower = 1, .next = row.s, .nextPower = -1 },
    .{ .row = row.degps, .lead = row.deg, .leadPower = 1, .next = row.s, .nextPower = -1 },
    .{ .row = row.mps2, .lead = row.m, .leadPower = 1, .next = row.s, .nextPower = -2 },
    .{ .row = row.fps2, .lead = row.ft, .leadPower = 1, .next = row.s, .nextPower = -2 },
    .{ .row = row.ins2, .lead = row.in, .leadPower = 1, .next = row.s, .nextPower = -2 },
    .{ .row = row.kgm3, .lead = row.kg, .leadPower = 1, .next = row.m, .nextPower = -3 },
    .{ .row = row.lbsin3, .lead = row.lbs, .leadPower = 1, .next = row.in, .nextPower = -3 },
    .{ .row = row.tmm3, .lead = row.t, .leadPower = 1, .next = row.mm, .nextPower = -3 },
    .{ .row = row.blobin3, .lead = row.blob, .leadPower = 1, .next = row.in, .nextPower = -3 },
    .{ .row = row.Npm, .lead = row.N, .leadPower = 1, .next = row.m, .nextPower = -1 },
    .{ .row = row.lbfpft, .lead = row.lbf, .leadPower = 1, .next = row.ft, .nextPower = -1 },
    .{ .row = row.kgfpm, .lead = row.kgf, .leadPower = 1, .next = row.m, .nextPower = -1 },
    .{ .row = row.kgpm, .lead = row.kg, .leadPower = 1, .next = row.m, .nextPower = -1 },
    .{ .row = row.lbspft, .lead = row.lbs, .leadPower = 1, .next = row.ft, .nextPower = -1 },
    .{ .row = row.VA, .lead = row.V, .leadPower = 1, .next = row.A, .nextPower = 1 },
};

/// The order the prefix menu shows the multipliers in, as prefix slots (0 = none, else
/// the unitPrefixes index plus one): the six everyday prefixes first, then the
/// unprefixed cell opening page two.
pub const unitPrefixCells: [25]u8 linksection(code_data_section) = .{
    8,  9,  10, 15, 16, 17,
    0,  7,  11, 12, 13, 14,
    1,  2,  3,  4,  5,  6,
    18, 19, 20, 21, 22, 23,
    24,
};

/// The row a tagged angle enters the algebra as: MUL-pi in radians, D.MS in degrees.
pub fn unitRowOfAngleTag(am: angularMode_t) u8 {
    return switch (am) {
        runtime.amRadian, runtime.amMultPi => row.rad,
        runtime.amGrad => row.grad,
        else => row.deg,
    };
}

/// The tag a pure row is (deg, rad, grad); null for every other row.
pub fn unitRowTag(idx: u8) ?angularMode_t {
    return switch (idx) {
        row.deg => runtime.amDegree,
        row.rad => runtime.amRadian,
        row.grad => runtime.amGrad,
        else => null,
    };
}

pub export fn numMasterUnits() callconv(.c) u8 {
    return masterUnits.len;
}

/// masterUnits[idx].toSI: the row's scale onto the strict SI base product of its
/// dimensions.
pub fn unitScale(idx: u8) *const real_t {
    return abi.constants.cstR(masterUnits[idx].toSI);
}

/// The additive offset in kelvin of an affine row.
pub fn unitAffineOffsetOf(idx: u8) *const real_t {
    std.debug.assert(idx == row.degC or idx == row.degF);
    return if (idx == row.degC) abi.constants.const_273p15() else abi.constants.const_459p67();
}

pub export fn numUnitPrefixes() callconv(.c) u8 {
    return unitPrefixes.len;
}

/// The decimal exponent of a prefix, 0 for an index naming none.
pub export fn unitPrefixExpOf(prefixIndex: u8) callconv(.c) i8 {
    return if (prefixIndex < unitPrefixes.len) unitPrefixes[prefixIndex].exp10 else 0;
}

pub export fn unitIsPrefixable(idx: u8) callconv(.c) bool {
    return std.mem.findScalar(u8, &unitsPrefixable, idx) != null;
}

/// The prefixed spelling is a row of another dimension, so the pick is refused.
pub export fn unitPrefixForbids(idx: u8, pfx: i8) callconv(.c) bool {
    for (&unitPrefixForbidden) |*pair| {
        if (pair.idx == idx and pair.pfx == pfx) return true;
    }
    return false;
}

/// The inverse of unitPrefixApply: the prefixable row a term is built on, m with a
/// kilo on it for the km row.
pub fn unitPrefixSplit(idx: u8, pfx: i8, pfxOut: *i8) u8 {
    pfxOut.* = pfx;
    if (pfx == 0) {
        for (&unitPrefixRows) |*pair| {
            if (pair.row == idx) {
                pfxOut.* = pair.pfx;
                return pair.idx;
            }
        }
    }
    return idx;
}

/// The row and residual prefix a (unit, prefix) pick means.
pub export fn unitPrefixApply(idx: u8, pfx: i8, pfxOut: *i8) callconv(.c) u8 {
    pfxOut.* = 0;
    if (pfx == 0 or !unitIsPrefixable(idx)) {
        return idx;
    }
    for (&unitPrefixRows) |*pair| {
        if (pair.idx == idx and pair.pfx == pfx) {
            return pair.row; // the table already has this one spelled out
        }
    }
    pfxOut.* = pfx;
    return idx;
}

/// The base a powered spelling is built on; power 1 when idx is its own base.
pub export fn unitPowerSplit(idx: u8, power: *u8) callconv(.c) u8 {
    power.* = 1;
    for (&unitPowerRows) |*powered| {
        if (powered.row == idx) {
            power.* = powered.power;
            return powered.base;
        }
    }
    return idx;
}

/// The two parts a compound spelling decomposes onto; null when the row is not one.
pub export fn unitCompoundOf(idx: u8) callconv(.c) ?*const units.UnitCompoundRow {
    for (&unitCompoundRows) |*compound| {
        if (compound.row == idx) return compound;
    }
    return null;
}

// The UNITS menu tree: per menu the units it shows, six per page; the softkey row
// selects the operation (unshifted attaches, f converts to, g divides by). The
// softmenu owner renders the labels from the symbols and the keyboard owner maps the
// pressed cell onto fnUnitOp. Every row is reachable from exactly one of them.
const unitsOf_LENGTH: [29]u8 linksection(code_data_section) = .{
    row.m,     row.mm,    row.cm,    row.km,    row.in,       row.ft,
    row.sft,   row.yd,    row.mi,    row.nmi,   row.fathom,   row.fur,
    row.point, row.au,    row.ly,    row.pc,    row.li,       row.chi,
    row.yin,   row.cun,   row.zhang, row.fen,   row.brds,     row.banana,
    row.mil,   row.chain, row.rd,    row.fermi, row.angstrom,
};
const unitsOf_AREA: [13]u8 linksection(code_data_section) = .{
    row.m2, row.mm2, row.km2, row.ha,  row.acre, row.acreus,
    row.mu, row.ft2, row.in2, row.mi2, row.nmi2, row.a,
    row.b,
};
const unitsOf_VOLUME: [26]u8 linksection(code_data_section) = .{
    row.m3,    row.L,      row.mL,     row.mm3,    row.in3,   row.ft3,
    row.galuk, row.flozuk, row.qtuk,   row.pintuk, row.cupuk, row.tbspuk,
    row.galus, row.flozus, row.qtus,   row.pintus, row.cupus, row.tbspus,
    row.tspuk, row.tspus,  row.barrel, row.bu,     row.pk,    row.fbm,
    row.st,    row.galC,
};
const unitsOf_MASS: [22]u8 linksection(code_data_section) = .{
    row.kg,    row.g,        row.t,        row.lbs,     row.oz,     row.stone,
    row.cwt,   row.shortcwt, row.shortton, row.longton, row.troz,   row.carat,
    row.jin,   row.liang,    row.fir,      row.slug,    row.slinch, row.blob,
    row.grain, row.lbt,      row.Da,       row.mol,
};
const unitsOf_TIME: [7]u8 linksection(code_data_section) = .{
    row.year, row.d, row.h, row.min, row.s, row.Hz,
    row.ftn,
};
const unitsOf_TEMPERATURE: [5]u8 linksection(code_data_section) = .{
    row.K, row.degC, row.degF, row.degR, row.eVkB,
};
const unitsOf_PRESSURE: [12]u8 linksection(code_data_section) = .{
    row.Pa,  row.kPa,  row.MPa,  row.bar,  row.atm,   row.psi,
    row.ksi, row.torr, row.mmHg, row.inHg, row.inH2O, row.lbfft2,
};
const unitsOf_FORCE: [6]u8 linksection(code_data_section) = .{
    row.N, row.lbf, row.kgf, row.dyn, row.pdl, row.kip,
};
const unitsOf_ENERGY: [10]u8 linksection(code_data_section) = .{
    row.J,   row.Wh,  row.kWh,   row.cal,  row.Btu, row.eV,
    row.erg, row.foe, row.therm, row.varh,
};
const unitsOf_POWER: [6]u8 linksection(code_data_section) = .{
    row.W, row.hpE, row.hpM, row.hpUK, row.@"var", row.VA,
};
const unitsOf_SPEED: [11]u8 linksection(code_data_section) = .{
    row.mps, row.kmh,  row.fps,  row.mph,  row.knot, row.furftn,
    row.c,   row.mps2, row.fps2, row.ins2, row.ga,
};
const unitsOf_ANGLE: [9]u8 linksection(code_data_section) = .{
    row.deg,   row.rad,   row.grad, row.arcmin, row.as, row.sr,
    row.degps, row.radps, row.rpm,
};
const unitsOf_ELEC: [10]u8 linksection(code_data_section) = .{
    row.A, row.V,  row.ohm, row.C,  row.F, row.H,
    row.S, row.Wb, row.T,   row.Ah,
};
const unitsOf_STRUCT: [18]u8 linksection(code_data_section) = .{
    row.Nm,      row.ftlbf, row.inlbf,  row.kgm3,  row.lbsin3, row.tmm3,
    row.blobin3, row.Npm,   row.lbfpft, row.kgfpm, row.kgpm,   row.lbspft,
    row.m4,      row.mm4,   row.in4,    row.m6,    row.mm6,    row.in6,
};
const unitsOf_LIGHT: [8]u8 linksection(code_data_section) = .{
    row.cd,  row.lm,   row.lx, row.fc, row.ph, row.sb,
    row.lam, row.flam,
};
const unitsOf_RADIATION: [5]u8 linksection(code_data_section) = .{
    row.Gy, row.Sv, row.Bq, row.Ci, row.R,
};
const unitsOf_VISCOSITY: [2]u8 linksection(code_data_section) = .{
    row.P, row.St,
};

const unitsMenus: [17]units.UnitsMenu linksection(code_data_section) = .{
    .{ .menuItem = units.MNU_U_LENGTH, .count = unitsOf_LENGTH.len, .units = &unitsOf_LENGTH },
    .{ .menuItem = units.MNU_U_AREA, .count = unitsOf_AREA.len, .units = &unitsOf_AREA },
    .{ .menuItem = units.MNU_U_VOLUME, .count = unitsOf_VOLUME.len, .units = &unitsOf_VOLUME },
    .{ .menuItem = units.MNU_U_MASS, .count = unitsOf_MASS.len, .units = &unitsOf_MASS },
    .{ .menuItem = units.MNU_U_TIME, .count = unitsOf_TIME.len, .units = &unitsOf_TIME },
    .{ .menuItem = units.MNU_U_TEMPERATURE, .count = unitsOf_TEMPERATURE.len, .units = &unitsOf_TEMPERATURE },
    .{ .menuItem = units.MNU_U_PRESSURE, .count = unitsOf_PRESSURE.len, .units = &unitsOf_PRESSURE },
    .{ .menuItem = units.MNU_U_FORCE, .count = unitsOf_FORCE.len, .units = &unitsOf_FORCE },
    .{ .menuItem = units.MNU_U_ENERGY, .count = unitsOf_ENERGY.len, .units = &unitsOf_ENERGY },
    .{ .menuItem = units.MNU_U_POWER, .count = unitsOf_POWER.len, .units = &unitsOf_POWER },
    .{ .menuItem = units.MNU_U_SPEED, .count = unitsOf_SPEED.len, .units = &unitsOf_SPEED },
    .{ .menuItem = units.MNU_U_ANGLE, .count = unitsOf_ANGLE.len, .units = &unitsOf_ANGLE },
    .{ .menuItem = units.MNU_U_ELEC, .count = unitsOf_ELEC.len, .units = &unitsOf_ELEC },
    .{ .menuItem = units.MNU_U_STRUCT, .count = unitsOf_STRUCT.len, .units = &unitsOf_STRUCT },
    .{ .menuItem = units.MNU_U_LIGHT, .count = unitsOf_LIGHT.len, .units = &unitsOf_LIGHT },
    .{ .menuItem = units.MNU_U_RADIATION, .count = unitsOf_RADIATION.len, .units = &unitsOf_RADIATION },
    .{ .menuItem = units.MNU_U_VISCOSITY, .count = unitsOf_VISCOSITY.len, .units = &unitsOf_VISCOSITY },
};

pub export fn unitsMenuOf(menuItem: i16) callconv(.c) ?*const units.UnitsMenu {
    for (&unitsMenus) |*menu| {
        if (menu.menuItem == menuItem) return menu;
    }
    return null;
}
