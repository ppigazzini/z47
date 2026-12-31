// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/unitAlgebra.c: the unit-expression engine behind
// dtUnitReal34 -- attach, convert, UBASE, UVAL, UFACT, the arithmetic
// dispatchers, rendering and serialization. unitTypeBlocksOp raises the type
// error wherever a unit value is not accepted. Covered by unitAlgebra.txt.
//
// The file is in a build only with OPTION_UNIT_ALGEBRA; unit_hooks.zig is what
// the other math owners call, and answers "no unit" without it.
//
// Dimension exponents come in three grids, and the code names which: a table row
// holds HALF-unit exponents (dim[]), a term's own exponent is in HALF units
// (exp2), and their products are QUARTER-unit exponents (dims4).

const std = @import("std");
const abi = @import("abi");
const units = abi.units;
const table = @import("unit_table.zig");
const runtime = @import("../command_wrappers/runtime.zig");

comptime {
    // unitTable.c and unitAlgebra.c are empty without OPTION_UNIT_ALGEBRA.
    if (!runtime.option_unit_algebra) @compileError("the unit engine is in a build without option_unit_algebra");
}

const calcRegister_t = runtime.calcRegister_t;
const angularMode_t = runtime.angularMode_t;
const real_t = runtime.real_t;
const real34_t = runtime.real34_t;
const font_t = runtime.font_t;
const UnitBlob = units.UnitBlob;
const UnitTerm = units.UnitTerm;
const UNIT_DIM_COUNT = units.UNIT_DIM_COUNT;
const UNIT_MAX_TERMS = units.UNIT_MAX_TERMS;
const UNIT_TERM_EMPTY = units.UNIT_TERM_EMPTY;
/// The dimensions of an expression, as QUARTER-unit exponents.
const Dims4 = [UNIT_DIM_COUNT]i16;

const REGISTER_X = runtime.REGISTER_X;
const REGISTER_Y = runtime.REGISTER_Y;
const ERR_REGISTER_LINE = runtime.ERR_REGISTER_LINE;
const amNone = runtime.amNone;
const dtLongInteger = runtime.dtLongInteger;
const dtReal34 = runtime.dtReal34;
const dtString = runtime.dtString;
const dtUnitReal34 = runtime.dtUnitReal34;
const ERROR_NONE = runtime.ERROR_NONE;
const ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN = runtime.ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN;
const ERROR_INVALID_DATA_TYPE_FOR_OP = runtime.ERROR_INVALID_DATA_TYPE_FOR_OP;
const ERROR_INVALID_UNIT: u8 = 77; // defines.h
const FLAG_ALPHA: i32 = 0x800e;
const FLAG_2TO10: i32 = 0x803d;
const FLAG_UCOMB: i32 = 0x807a;
const DF_SCI: u8 = 2;
const DF_ENG: u8 = 3;
const DF_UN: u8 = 5;
const CM_PEM: u8 = 3;
const PGM_RUNNING: u8 = 1;

const STD_A_RING = "\x80\xc5";
const STD_CROSS = "\x80\xd7";
const STD_DEGREE = "\x80\xb0";
const STD_DIVIDE = "\x80\xf7";
const STD_DOT = "\x80\xb7";
const STD_MICRO = "\x80\xb5";
const STD_OMEGA = "\x83\xa9";
const STD_RIGHT_ARROW = "\xa1\x92";
const STD_SPACE_3_PER_EM = "\xa0\x04";
const STD_SUB_0 = "\xa0\x80";
const STD_SUB_B = "\xa4\xd1";
const STD_SUB_E = "\xa4\xd4";
const STD_SUB_M = "\xa4\xdc";
const STD_SUB_S = "\xa4\xe2";
const STD_SUP_0 = "\xa1\x60";
const STD_SUP_1 = "\xa1\x61";
const STD_SUP_5 = "\xa1\x65";
const STD_SUP_9 = "\xa1\x69";
const STD_SUP_COMMA = "\xae\x34";
const STD_SUP_DOT = "\xae\x33";
const STD_SUP_MINUS = "\xa1\x6b";
const STD_UK = "\xa4\x2d";
const STD_US = "\xa4\x2e";
const STD_a_BREVE = "\x81\x03";
const STD_a_GRAVE = "\x80\xe0";
const STD_e_MACRON = "\x81\x13";
const STD_i_BREVE = "\x81\x2d";
const STD_i_MACRON = "\x81\x2b";
const STD_litre = "\xa1\x13";
const STD_mu = "\x83\xbc";
const STD_u_BREVE = "\x81\x6d";
const STD_u_GRAVE = "\x80\xf9";

const const_1 = abi.constants.const_1;
const const_1on2 = abi.constants.const_1on2;
const registerReal34 = abi.registerReal34;
const registerUnitBlob = abi.registerUnitBlob;
const getRegisterDataType = runtime.getRegisterDataType;
const getRegisterAngularMode = runtime.getRegisterAngularMode;
const getSystemFlag = runtime.getSystemFlag;
const convertRealToResultRegister = runtime.convertRealToResultRegister;
const displayCalcErrorMessage = runtime.displayCalcErrorMessage;
const saveLastX = runtime.saveLastX;
const real34ToReal = runtime.real34ToReal;
const realToReal34 = runtime.realToReal34;
const realMultiply = runtime.realMultiply;
const realDivide = runtime.realDivide;
const realIsZero = runtime.realIsZero;
const realIsNegative = runtime.realIsNegative;
const realCompareEqual = runtime.realCompareEqual;
const ctxt34 = &runtime.ctxtReal34;
const ctxt39 = &runtime.ctxtReal39;
const ctxt75 = &runtime.ctxtReal75;

extern fn undo() void;
extern fn reallyRunFunction(func: i16, param: u16) void;
extern fn insertNumericParamItemInProgram(func: i16, param: u16) void;
extern fn stringWidth(str: [*:0]const u8, font: *const font_t, with_leading_empty_rows: bool, with_ending_empty_rows: bool) i16;
extern fn getRadix34MarkChar() u8;
extern var calcMode: u8;
extern var displayFormat: u8;
extern var aimBuffer: ?[*:0]u8;
extern var tmpStringLabelOrVariableName: ?[*:0]u8;

fn realPlus(value: *real_t, context: *runtime.realContext_t) void {
    _ = runtime.decNumberPlus(value, value, context);
}

/// realGetExponent: the exponent of the leading digit.
fn realGetExponent(value: *const real_t) i32 {
    return value.digits + value.exponent - 1;
}

fn isUnitValue(reg: calcRegister_t) bool {
    return getRegisterDataType(reg) == dtUnitReal34;
}

/// A NUL-terminated text under construction. The callers hand over a buffer
/// without its size, as the C does; UNIT_ASCII_MAX and the display's own limits
/// bound what is written.
const Text = struct {
    end: [*]u8,

    fn init(out: [*]u8) Text {
        out[0] = 0;
        return .{ .end = out };
    }

    /// The text already in `out`, to append to.
    fn after(out: [*:0]u8) Text {
        return .{ .end = out + std.mem.len(out) };
    }

    fn append(text: *Text, bytes: []const u8) void {
        @memcpy(text.end[0..bytes.len], bytes);
        text.end += bytes.len;
        text.end[0] = 0;
    }

    fn print(text: *Text, comptime fmt: []const u8, args: anytype) void {
        var buffer: [8]u8 = undefined;
        text.append(std.mem.print(&buffer, fmt, args) catch unreachable);
    }
};

/// The one glyph at `text[0]`, one or two bytes.
fn leadingGlyph(text: []const u8) []const u8 {
    return text[0..@min(text.len, @as(usize, if (text[0] & 0x80 != 0) 2 else 1))];
}

// =============================================================== blob basics

pub export fn unitBlobClear(blob: *UnitBlob) callconv(.c) void {
    blob.* = .empty;
}

pub export fn unitBlobIsEmpty(blob: *const UnitBlob) callconv(.c) bool {
    for (blob.term) |term| {
        if (!term.isEmpty()) return false;
    }
    return true;
}

/// An exponent back in a term, null when it is off the grid. -128 is off it too:
/// the parser does not take it, so it would not survive a state file.
fn gridExponent(exp2: i32) ?i8 {
    return if (exp2 < -127 or exp2 > 127) null else @intCast(exp2);
}

/// m2^e onto m^2e: no powered spelling survives into a blob term.
fn unitDecomposeTerm(idx: *u8, exp2: *i8) bool {
    var power: u8 = undefined;
    const base = table.unitPowerSplit(idx.*, &power);
    if (power == 1) {
        return true;
    }
    exp2.* = gridExponent(@as(i32, exp2.*) * power) orelse return false;
    idx.* = base;
    return true;
}

/// Drops zero terms, decomposes a powered or compound row, merges a repeated
/// symbol. The order a value was built in is kept, so 1 N.m stays N.m and UFACT
/// prints the factored unit first.
fn unitBlobNormalize(blob: *UnitBlob) void {
    var out: UnitBlob = .empty;
    for (blob.term) |term| {
        if (term.isEmpty() or term.exp2 == 0) {
            continue;
        }
        if (!unitMergeTerm(&out, term.idx, term.pfx, term.exp2)) {
            // Off the grid or without room for a second part: the term stays whole
            // and apart.
            for (&out.term) |*free| {
                if (free.isEmpty()) {
                    free.* = term;
                    break;
                }
            }
        }
    }
    blob.* = .empty;
    var m: usize = 0;
    for (out.term) |term| {
        // kg x kg^-1 from a factoring cancels here, not on the display.
        if (!term.isEmpty() and term.exp2 != 0) {
            blob.term[m] = term;
            m += 1;
        }
    }
}

/// Normalized, then sorted ascending by row and prefix: the form two expressions
/// are compared in, never the form one is stored or printed in.
fn unitBlobStandardise(blob: *UnitBlob) void {
    unitBlobNormalize(blob);
    std.sort.insertion(UnitTerm, blob.term[0..unitTermCount(blob)], {}, struct {
        fn before(_: void, a: UnitTerm, b: UnitTerm) bool {
            return a.idx < b.idx or (a.idx == b.idx and a.pfx < b.pfx); // um before mm
        }
    }.before);
}

/// The terms of a normalized blob, which stand at its start.
fn unitTermCount(blob: *const UnitBlob) usize {
    for (blob.term, 0..) |term, n| {
        if (term.isEmpty()) return n;
    }
    return UNIT_MAX_TERMS;
}

/// Whether two expressions are the same unit, whatever order they were built in.
pub export fn unitBlobsEqual(a: *const UnitBlob, b: *const UnitBlob) callconv(.c) bool {
    var ca = a.*;
    var cb = b.*;
    unitBlobStandardise(&ca);
    unitBlobStandardise(&cb);
    for (ca.term, cb.term) |ta, tb| {
        if (ta.idx != tb.idx or (!ta.isEmpty() and (ta.exp2 != tb.exp2 or ta.pfx != tb.pfx))) {
            return false;
        }
    }
    return true;
}

/// The tag of an expression that is exactly one degree, radian or grad to the
/// first power, unprefixed: the value is that tagged angle, never a unit value.
fn unitBlobIsTagAngle(blob: *const UnitBlob) ?angularMode_t {
    var c = blob.*;
    unitBlobNormalize(&c);
    const lead = c.term[0];
    if (!c.term[1].isEmpty() or lead.isEmpty() or lead.pfx != 0 or lead.exp2 != 2) {
        return null;
    }
    return table.unitRowTag(lead.idx);
}

/// The one place a unit register is written: a pure degree, radian or grad lands as
/// the tagged angle it is, the same way a dimensionless result lands as a plain
/// real.
pub export fn unitMaterialize(reg: calcRegister_t, v34: *const real34_t, blob: *const UnitBlob) callconv(.c) void {
    // Both may point into the register being reallocated.
    const v = v34.*;
    const expression = blob.*;
    if (unitBlobIsTagAngle(&expression)) |am| {
        if (runtime.reallocateRegister(reg, dtReal34, 0, @intCast(am))) {
            registerReal34(reg).* = v;
        }
        return;
    }
    // No RAM, or a reserved variable, which takes a real only: its error is raised.
    if (!runtime.reallocateRegister(reg, dtUnitReal34, 0, @intCast(amNone))) {
        return;
    }
    registerReal34(reg).* = v;
    registerUnitBlob(reg).* = expression;
}

// ======================================================= dimensions and scale

/// Row half-exponents x term half-exponent.
fn unitBlobDims(blob: *const UnitBlob) Dims4 {
    var dims4: Dims4 = @splat(0);
    for (blob.term) |term| {
        if (term.isEmpty()) continue;
        for (&dims4, table.masterUnits[term.idx].dim) |*d, half| {
            d.* = @truncate(d.* + @as(i32, half) * term.exp2);
        }
    }
    return dims4;
}

fn unitDimsAllZero(dims4: *const Dims4) bool {
    return std.mem.allEqual(i16, dims4, 0);
}

fn unitSameDims(a: *const UnitBlob, b: *const UnitBlob) bool {
    return std.mem.eql(i16, &unitBlobDims(a), &unitBlobDims(b));
}

/// Two unit values of one dimension: they have an order.
pub export fn unitValuesConform(r1: calcRegister_t, r2: calcRegister_t) callconv(.c) bool {
    return isUnitValue(r1) and isUnitValue(r2) and unitSameDims(registerUnitBlob(r1), registerUnitBlob(r2));
}

/// (prefix x toSI x 10^exp10)^(exp2/2). The reciprocal takes 75 digits: 5/9 for
/// degR is followed by the subtraction of an offset, which cancels leading digits.
fn unitFactorOfTerm(term: UnitTerm, factor: *real_t) void {
    const row = &table.masterUnits[term.idx];
    var base: real_t = undefined;
    if (row.flagsGroup & units.UF_RECIP != 0) {
        realDivide(const_1(), table.unitScale(term.idx), &base, ctxt75); // the scale reuses a divide-direction constant
    } else {
        base = table.unitScale(term.idx).*;
    }
    base.exponent += @as(i32, row.exp10) + term.pfx; // the prefix binds to the symbol, inside the power: km^2 is 10^6 m^2
    if (term.exp2 == 2) {
        factor.* = base;
        return;
    }
    var power: real_t = undefined;
    runtime.int32ToReal(term.exp2, &power);
    realMultiply(&power, const_1on2(), &power, ctxt39);
    runtime.realPower(&base, &power, factor, ctxt39);
}

/// The product over the terms.
fn unitBlobToSIFactor(blob: *const UnitBlob, factor: *real_t) void {
    factor.* = const_1().*;
    for (blob.term) |term| {
        if (term.isEmpty()) continue;
        var f: real_t = undefined;
        unitFactorOfTerm(term, &f);
        realMultiply(factor, &f, factor, ctxt75);
    }
}

/// The row of a single affine term to the power 1, null for every other blob.
fn unitAffineRow(blob: *const UnitBlob) ?u8 {
    var row: ?u8 = null;
    for (blob.term) |term| {
        if (term.isEmpty()) continue;
        if (row != null or table.masterUnits[term.idx].flagsGroup & units.UF_AFFINE == 0 or term.exp2 != 2 or term.pfx != 0) {
            return null;
        }
        row = term.idx;
    }
    return row;
}

/// Affine only for the pure single-term case. Both offsets terminate in their own
/// unit, so the difference of two levels cancels no digit of the 34 at 75 digits.
fn unitValueToSI(v: *const real_t, blob: *const UnitBlob, out: *real_t) void {
    if (unitAffineRow(blob)) |affine| {
        runtime.realAdd(v, table.unitAffineOffsetOf(affine), out, ctxt75);
        realDivide(out, table.unitScale(affine), out, ctxt75); // degF divides by 9/5, degC by 1
        return;
    }
    var factor: real_t = undefined;
    unitBlobToSIFactor(blob, &factor);
    realMultiply(v, &factor, out, ctxt75);
}

fn unitValueFromSI(v: *const real_t, blob: *const UnitBlob, out: *real_t) void {
    if (unitAffineRow(blob)) |affine| {
        realMultiply(v, table.unitScale(affine), out, ctxt75);
        runtime.realSubtract(out, table.unitAffineOffsetOf(affine), out, ctxt75);
        return;
    }
    var factor: real_t = undefined;
    unitBlobToSIFactor(blob, &factor);
    realDivide(v, &factor, out, ctxt75);
}

// =================================================== rendering and serialization

/// Nothing for ^1; superscripts otherwise, a half as digits, radix mark, 5.
fn unitAppendExponent(out: *Text, exp2: i8, positivize: bool) void {
    const magnitude = @abs(exp2);
    if (magnitude == 2 and (exp2 > 0 or positivize)) {
        return;
    }
    if (exp2 < 0 and !positivize) {
        out.append(STD_SUP_MINUS);
    }
    const n = magnitude / 2;
    if (n >= 10) {
        out.append(&superscriptDigit(n / 10));
    }
    out.append(&superscriptDigit(n % 10));
    if (magnitude & 1 != 0) {
        // RADIX34_MARK_SUPSTRING: the superscript radix follows the display setting.
        out.append(if (getRadix34MarkChar() == ',') STD_SUP_COMMA else STD_SUP_DOT);
        out.append(STD_SUP_5);
    }
}

fn superscriptDigit(digit: u8) [2]u8 {
    return .{ STD_SUP_0[0], STD_SUP_0[1] + digit };
}

/// The table entry for a term's decimal exponent, null for none.
fn unitPrefixOf(pfx: i32) ?*const table.UnitPrefix {
    for (&table.unitPrefixes) |*prefix| {
        if (prefix.exp10 == pfx) return prefix;
    }
    return null;
}

/// Micro is the one prefix with a glyph of its own.
fn prefixGlyph(prefix: *const table.UnitPrefix) [:0]const u8 {
    return if (std.mem.eql(u8, prefix.ascii, "u")) STD_mu else prefix.ascii;
}

// The prefix menu cells: the six everyday prefixes first, then the unprefixed unit
// opening page two with the others grouped by reach. The item parameter's slot is 0
// for that cell and the prefix index plus one for the others, so the menu order and
// the parameter numbering stay independent.
pub export fn unitPrefixMenuCount() callconv(.c) u8 {
    return table.unitPrefixCells.len;
}

/// The renderer and the key decoder both take the menu order from here.
pub export fn unitPrefixSlotOfCell(cell: u8) callconv(.c) u8 {
    return if (cell < table.unitPrefixCells.len) table.unitPrefixCells[cell] else 0;
}

/// The label a prefix slot shows, "1" for the unit as it is written.
pub export fn unitPrefixLabelOfSlot(slot: u8) callconv(.c) [*:0]const u8 {
    if (slot == 0 or slot > table.unitPrefixes.len) {
        return "1";
    }
    return prefixGlyph(&table.unitPrefixes[slot - 1]);
}

/// The display symbol of a row, for the owners that label a softkey, a key or a
/// program step with it.
pub export fn unitSymbolOf(idx: u8) callconv(.c) [*:0]const u8 {
    return table.masterUnits[idx].symbol;
}

/// A row spelled as a quotient or product. The parts of every such row but eV/k_B
/// are rows of their own, so eV/k_B is the one a term still takes.
fn unitSymbolIsCompound(symbol: []const u8) bool {
    var rest = symbol;
    while (rest.len != 0) {
        const glyph = leadingGlyph(rest);
        if (glyph[0] == '/' or std.mem.eql(u8, glyph, STD_DOT)) {
            return true;
        }
        rest = rest[glyph.len..];
    }
    return false;
}

/// The prefix glyph, then the row's symbol. A compound symbol raised to a power,
/// divided by or joined to another term is printed inside parentheses.
fn unitAppendSymbol(out: *Text, term: UnitTerm, alone: bool) void {
    const symbol = table.masterUnits[term.idx].symbol;
    const paren = !alone and unitSymbolIsCompound(symbol);
    if (paren) {
        out.append("(");
    }
    if (unitPrefixOf(term.pfx)) |prefix| {
        out.append(prefixGlyph(prefix));
    }
    out.append(symbol);
    if (paren) {
        out.append(")");
    }
}

/// The number of a unit value beside its unit: real34ToDisplayString shrinks the FIX
/// digits to zero and then stops, so a 20-digit integer part plus the unit's width
/// still runs off the screen (2.7E19 in FIX 4 with mm attached). When the rendering
/// is wider than maxWidth the number gives way to SCI, the rule a FIX display follows
/// when the number does not fit, and the unit stays on the screen. The plain X line is
/// untouched. limitIrfrac is an irfracOption_t.
pub export fn unitRealToDisplayString(real34: *const real34_t, tag: u32, out: [*:0]u8, font: *const font_t, maxWidth: i16, digits: i16, limitExponent: bool, frontSpace: bool, limitIrfrac: c_int) callconv(.c) void {
    runtime.real34ToDisplayString(real34, tag, out, font, maxWidth, digits, limitExponent, frontSpace, limitIrfrac);
    if (stringWidth(out, font, true, true) > maxWidth and displayFormat != DF_SCI and displayFormat != DF_ENG) {
        const saved_format = displayFormat;
        displayFormat = DF_SCI;
        runtime.real34ToDisplayString(real34, tag, out, font, maxWidth, digits, limitExponent, frontSpace, limitIrfrac);
        displayFormat = saved_format;
    }
}

/// Positive terms dot-joined, one slash, negatives positivized.
pub export fn unitToDisplayString(blob: *const UnitBlob, out: [*:0]u8) callconv(.c) void {
    var c = blob.*;
    unitBlobNormalize(&c);
    const terms = c.term[0..unitTermCount(&c)];
    var text: Text = .init(out);
    var first = true;
    var have_negative = false;
    for (terms) |term| {
        if (term.exp2 < 0) {
            have_negative = true;
            continue;
        }
        if (!first) {
            text.append(STD_DOT);
        }
        unitAppendSymbol(&text, term, terms.len == 1 and term.exp2 == 2);
        unitAppendExponent(&text, term.exp2, false);
        first = false;
    }
    if (!have_negative) {
        return;
    }
    if (first) {
        text.append(STD_SUP_1); // pure negative expression, raised so 1.234 /mm cannot read as 1.2341 /mm
    }
    text.append("/");
    first = true;
    for (terms) |term| {
        if (term.exp2 > 0) continue;
        if (!first) {
            text.append(STD_DOT);
        }
        unitAppendSymbol(&text, term, false);
        unitAppendExponent(&text, term.exp2, true);
        first = false;
    }
}

/// A two-byte C47 glyph as it appears in unit symbols, and its serialization
/// spelling.
const GlyphAscii = struct { glyph: *const [2]u8, ascii: []const u8 };

const glyphAscii = [_]GlyphAscii{
    .{ .glyph = STD_DEGREE, .ascii = "deg" },
    .{ .glyph = STD_DOT, .ascii = "" }, // the dot vanishes: N.m -> Nm
    .{ .glyph = STD_SPACE_3_PER_EM, .ascii = "" },
    .{ .glyph = STD_mu, .ascii = "u" },
    .{ .glyph = STD_OMEGA, .ascii = "ohm" },
    .{ .glyph = STD_litre, .ascii = "L" },
    .{ .glyph = STD_US, .ascii = "US" }, // the marks and the subscripts spell as the glyph is drawn: hp_E is hpE, gal^US is galUS
    .{ .glyph = STD_UK, .ascii = "UK" },
    .{ .glyph = STD_SUB_B, .ascii = "B" },
    .{ .glyph = STD_SUB_E, .ascii = "E" },
    .{ .glyph = STD_SUB_M, .ascii = "M" },
    .{ .glyph = STD_SUB_S, .ascii = "s" },
    .{ .glyph = STD_SUB_0, .ascii = "0" },
    .{ .glyph = STD_a_GRAVE, .ascii = "a" },
    .{ .glyph = STD_a_BREVE, .ascii = "a" },
    .{ .glyph = STD_e_MACRON, .ascii = "e" },
    .{ .glyph = STD_i_BREVE, .ascii = "i" },
    .{ .glyph = STD_i_MACRON, .ascii = "i" },
    .{ .glyph = STD_u_GRAVE, .ascii = "u" },
    .{ .glyph = STD_u_BREVE, .ascii = "u" },
    .{ .glyph = STD_A_RING, .ascii = "angstrom" }, // A-ring alone would collide with the ampere
};

/// The serialization spelling of a two-byte glyph; null for one no unit name uses.
fn unitGlyphAscii(glyph: []const u8) ?[]const u8 {
    for (&glyphAscii) |*entry| {
        if (std.mem.eql(u8, glyph, entry.glyph)) return entry.ascii;
    }
    return null;
}

/// The digit a superscript glyph raises, null for any other glyph.
fn superscriptValue(glyph: []const u8) ?u8 {
    if (glyph.len != 2 or glyph[0] != STD_SUP_0[0] or glyph[1] < STD_SUP_0[1] or glyph[1] > STD_SUP_9[1]) {
        return null;
    }
    return '0' + (glyph[1] - STD_SUP_0[1]);
}

/// The longest name derived from a row, with its terminator, fits here.
const NameBuffer = [16]u8;

/// The name derived from a row's display symbol; 'p' (per) for the slash gives the
/// serialization name, '/' the printed symbol.
fn unitDeriveAsciiSep(idx: u8, buffer: *NameBuffer, slash: u8) []const u8 {
    var name: std.ArrayList(u8) = .initBuffer(buffer);
    var rest: []const u8 = table.masterUnits[idx].symbol;
    while (rest.len != 0) {
        const glyph = leadingGlyph(rest);
        rest = rest[glyph.len..];
        if (glyph.len == 1) { // ASCII passes through, spaces vanish: tr oz is troz
            if (glyph[0] == '/') {
                name.appendAssumeCapacity(slash);
            } else if (glyph[0] != ' ') {
                name.appendAssumeCapacity(glyph[0]);
            }
        } else if (superscriptValue(glyph)) |digit| {
            name.appendAssumeCapacity(digit);
        } else {
            name.appendSliceAssumeCapacity(unitGlyphAscii(glyph) orelse "_"); // every glyph the table uses is mapped
        }
    }
    return name.items;
}

/// The serialization name: N.m is Nm, m/s is mps.
fn unitDeriveAscii(idx: u8, buffer: *NameBuffer) []const u8 {
    return unitDeriveAsciiSep(idx, buffer, 'p');
}

/// Prefix, name and, when not ^1, the positivized exponent.
fn unitAppendAsciiTerm(out: *Text, term: UnitTerm) void {
    if (unitPrefixOf(term.pfx)) |prefix| {
        out.append(prefix.ascii);
    }
    var buffer: NameBuffer = undefined;
    out.append(unitDeriveAscii(term.idx, &buffer));
    const e = @abs(term.exp2);
    if (e != 2) {
        out.print("^{d}{s}", .{ e / 2, if (e & 1 == 0) "" else ".5" });
    }
}

/// name[^exp] ('*' ...)* ('/' ...)* over derived names, each negative term behind
/// its own slash.
pub export fn unitToAsciiString(blob: *const UnitBlob, out: [*]u8) callconv(.c) void {
    var c = blob.*;
    unitBlobNormalize(&c);
    const terms = c.term[0..unitTermCount(&c)];
    var text: Text = .init(out);
    var any = false;
    for (terms) |term| {
        if (term.exp2 < 0) continue;
        if (any) {
            text.append("*");
        }
        unitAppendAsciiTerm(&text, term);
        any = true;
    }
    if (!any) {
        text.append("1"); // pure negative expression: 1/s
    }
    for (terms) |term| {
        if (term.exp2 > 0) continue;
        text.append("/");
        unitAppendAsciiTerm(&text, term);
    }
}

/// A row of the table, else an SI prefix on a prefixable row.
fn unitLookupName(name: []const u8) ?UnitTerm {
    var buffer: NameBuffer = undefined;
    // A spelled-out row always wins: mm is the millimetre row, never milli on m.
    for (0..table.masterUnits.len) |i| {
        const idx: u8 = @intCast(i);
        if (std.mem.eql(u8, unitDeriveAscii(idx, &buffer), name)) {
            return .{ .idx = idx, .exp2 = 2, .pfx = 0 };
        }
    }
    // Longest prefix first: dam is deka on m, not deci on am.
    for ([_]usize{ 2, 1 }) |len| {
        for (&table.unitPrefixes) |*prefix| {
            if (prefix.ascii.len != len or !std.mem.startsWith(u8, name, prefix.ascii)) {
                continue;
            }
            for (0..table.masterUnits.len) |i| {
                const idx: u8 = @intCast(i);
                if (table.unitIsPrefixable(idx) and std.mem.eql(u8, unitDeriveAscii(idx, &buffer), name[len..])) {
                    return .{ .idx = idx, .exp2 = 2, .pfx = prefix.exp10 };
                }
            }
        }
    }
    return null;
}

/// (a/(b*c))^2 is the deepest unit expression accepted; the frames are small, the
/// DM42 stack is not.
const UNIT_PAREN_DEPTH = 3;

/// A serialized expression being read left to right.
const Reader = struct {
    text: []const u8,
    pos: usize = 0,

    fn rest(reader: *const Reader) []const u8 {
        return reader.text[reader.pos..];
    }

    fn atEnd(reader: *const Reader) bool {
        return reader.pos >= reader.text.len;
    }

    /// Steps past `byte` when it is next.
    fn take(reader: *Reader, byte: u8) bool {
        if (reader.atEnd() or reader.text[reader.pos] != byte) {
            return false;
        }
        reader.pos += 1;
        return true;
    }

    /// ^[-]n[.5] in half units, +2 when the term has none; null off the grid.
    fn exponent(reader: *Reader) ?i32 {
        if (!reader.take('^')) {
            return 2;
        }
        const negative = reader.take('-');
        var whole: i32 = 0;
        while (!reader.atEnd() and std.ascii.isDigit(reader.text[reader.pos])) : (reader.pos += 1) {
            whole = (whole * 10) + (reader.text[reader.pos] - '0');
            if (whole > 64) {
                return null;
            }
        }
        var exp2 = whole * 2;
        if (std.mem.startsWith(u8, reader.rest(), ".5")) {
            exp2 += 1;
            reader.pos += 2;
        }
        if (exp2 == 0 or exp2 > 127) {
            return null;
        }
        return if (negative) -exp2 else exp2;
    }

    /// The text of the group whose '(' was just taken, the reader left past its ')';
    /// null when it is unbalanced.
    fn group(reader: *Reader) ?[]const u8 {
        const open = reader.pos;
        var nest: usize = 1;
        while (!reader.atEnd()) : (reader.pos += 1) {
            switch (reader.text[reader.pos]) {
                '(' => nest += 1,
                ')' => {
                    nest -= 1;
                    if (nest == 0) {
                        const inside = reader.text[open..reader.pos];
                        reader.pos += 1;
                        return inside;
                    }
                },
                else => {},
            }
        }
        return null;
    }

    /// The name up to the next operator, at most 15 bytes.
    fn name(reader: *Reader) []const u8 {
        const from = reader.rest();
        const to = std.mem.findAny(u8, from, "*/^()") orelse from.len;
        const found = from[0..@min(to, @typeInfo(NameBuffer).array.len - 1)];
        reader.pos += found.len;
        return found;
    }
};

fn unitParseAsciiRange(text: []const u8, blob: *UnitBlob, depth: u8) bool {
    var reader: Reader = .{ .text = text };
    var term_count: usize = 0;
    var divides = false; // positives first
    blob.* = .empty;
    if (std.mem.startsWith(u8, text, "1/")) {
        reader.pos = 1; // pure negative form: 1/s
    }
    while (!reader.atEnd()) : (term_count += 1) {
        // Left to right, as the HP-48 takes it: m/s*kg is m*kg/s; the serializer
        // gives every denominator its own slash.
        if (reader.take('*')) {
            divides = false;
        } else if (reader.take('/')) {
            divides = true;
        }
        if (reader.take('(')) {
            // The operator before a group applies to every term inside, so
            // /(ft^2*h) divides by both.
            var group: UnitBlob = undefined;
            const inside = reader.group() orelse return false;
            if (depth >= UNIT_PAREN_DEPTH or !unitParseAsciiRange(inside, &group, depth + 1)) {
                return false;
            }
            const e2 = reader.exponent() orelse return false;
            for (group.term) |term| {
                if (term.isEmpty()) continue;
                const scaled = @as(i32, term.exp2) * e2;
                if (@rem(scaled, 2) != 0 or scaled == 0) {
                    return false; // (m^0.5)^0.5 is off the half-unit grid
                }
                const exp2 = gridExponent(@divTrunc(scaled, 2)) orelse return false;
                if (!unitMergeTerm(blob, term.idx, term.pfx, if (divides) -exp2 else exp2)) {
                    return false;
                }
            }
            continue;
        }
        const name = reader.name();
        if (name.len == 0) {
            return false;
        }
        const term = unitLookupName(name) orelse return false;
        const e2 = reader.exponent() orelse return false;
        // Merges a repeated name; false on a ninth unit or an off-grid exponent.
        if (!unitMergeTerm(blob, term.idx, term.pfx, @intCast(if (divides) -e2 else e2))) {
            return false;
        }
    }
    unitBlobNormalize(blob);
    return term_count > 0;
}

/// A symbol that shows its own slash names one row and is never a division: eV/k_B
/// is eVpkB serialized, but eV/kB is what the table prints and what a user types.
fn unitParseAsciiWholeRow(text: []const u8, blob: *UnitBlob) bool {
    var buffer: NameBuffer = undefined;
    for (0..table.masterUnits.len) |i| {
        const idx: u8 = @intCast(i);
        if (std.mem.eql(u8, unitDeriveAsciiSep(idx, &buffer, '/'), text)) {
            blob.* = .empty;
            if (!unitMergeTerm(blob, idx, 0, 2)) {
                return false;
            }
            unitBlobNormalize(blob); // the same shape the term path leaves, a powered spelling decomposed
            return true;
        }
    }
    return false;
}

/// The inverse of unitToAsciiString; false on any unknown name or grid violation.
pub export fn unitParseAscii(in: [*:0]const u8, blob: *UnitBlob) callconv(.c) bool {
    const text = std.mem.span(in);
    return unitParseAsciiRange(text, blob, 0) or unitParseAsciiWholeRow(text, blob);
}

// ================================================================ the algebra

/// A tagged angle is the unit angle its tag names: deg, rad, grad; MUL-pi as its
/// radian measure, D.MS as its degrees. False: not one.
fn unitTaggedAngle(reg: calcRegister_t, v: *real_t, blob: *UnitBlob) bool {
    if (getRegisterDataType(reg) != dtReal34) {
        return false;
    }
    const am = getRegisterAngularMode(reg);
    if (am == amNone) {
        return false;
    }
    real34ToReal(registerReal34(reg), v);
    if (am == runtime.amMultPi) {
        runtime.convertAngleFromTo(v, runtime.amMultPi, runtime.amRadian, ctxt39);
    }
    blob.* = .empty;
    blob.term[0] = .{ .idx = table.unitRowOfAngleTag(am), .exp2 = 2, .pfx = 0 };
    return true;
}

/// A pure angle row to the first power: deg, rad, grad, arcmin, arcs; not sr.
fn unitRowIsAngle(idx: u8) bool {
    const dim = &table.masterUnits[idx].dim;
    return std.mem.allEqual(i8, dim[0 .. UNIT_DIM_COUNT - 1], 0) and dim[UNIT_DIM_COUNT - 1] == 2;
}

/// A unit value, or a tagged angle as the unit angle it is; false for anything
/// else.
fn unitReadUnited(reg: calcRegister_t, v: *real_t, blob: *UnitBlob) bool {
    if (isUnitValue(reg)) {
        real34ToReal(registerReal34(reg), v);
        blob.* = registerUnitBlob(reg).*;
        return true;
    }
    return unitTaggedAngle(reg, v, blob);
}

/// False: refused with the type error.
fn unitGetOperand(reg: calcRegister_t, v: *real_t, blob: *UnitBlob) bool {
    if (unitReadUnited(reg, v, blob)) {
        return true;
    }
    if (getRegisterDataType(reg) == dtReal34 or getRegisterDataType(reg) == dtLongInteger) {
        blob.* = .empty;
        return runtime.getRegisterAsReal(reg, v);
    }
    unitError("the operation on a unit value takes reals, long integers or unit values");
    return false;
}

const Side = enum { times, per };

/// False when eight distinct units cannot contain the product.
fn unitMergeBlob(into: *UnitBlob, from: *const UnitBlob, side: Side) bool {
    for (from.term) |term| {
        if (!term.isEmpty() and !unitMergeTerm(into, term.idx, term.pfx, if (side == .per) -term.exp2 else term.exp2)) {
            return false;
        }
    }
    return true;
}

/// The SI-base term of one dimension, without a prefix; null for a quarter-grid
/// residue or an exponent beyond the grid.
fn unitBaseTerm(d: usize, dim4: i16) ?UnitTerm {
    if (dim4 & 1 != 0) {
        return null;
    }
    const exp2 = gridExponent(@divTrunc(dim4, 2)) orelse return null;
    return .{ .idx = table.unitBaseOfDim[d], .exp2 = exp2, .pfx = 0 };
}

/// The SI-base expression of the blob's dimensions.
fn unitBaseFormOf(blob: *const UnitBlob, base: *UnitBlob) bool {
    base.* = .empty;
    var n: usize = 0;
    for (unitBlobDims(blob), 0..) |dim4, d| {
        if (dim4 != 0) {
            base.term[n] = unitBaseTerm(d, dim4) orelse return false; // one term per dimension at most, so there is room
            n += 1;
        }
    }
    return true;
}

const no_room = "the unit expression has no room for the result";

/// Y op X into the X register, without stack bookkeeping; true: the operands
/// involved a unit value. Sums take X's units (the HP-48 rule) when
/// resultUnitsFromX, the accumulator's (Y's) otherwise. A sum passes its string arms.
pub fn unitDyadicCore(op: u8, resultUnitsFromX: bool, string_sums: ?*const units.StringSums) bool {
    if (!isUnitValue(REGISTER_X) and !isUnitValue(REGISTER_Y)) {
        return false;
    }
    if (string_sums) |sums| { // a string takes a unit value as it takes a number: the on-screen text
        if (getRegisterDataType(REGISTER_Y) == dtString) {
            sums.addStriUnit();
            return true;
        }
        if (getRegisterDataType(REGISTER_X) == dtString) {
            sums.addRegYStri();
            return true;
        }
    }
    var x: real_t = undefined;
    var y: real_t = undefined;
    var bx: UnitBlob = undefined;
    var by: UnitBlob = undefined;
    if (!unitGetOperand(REGISTER_Y, &y, &by) or !unitGetOperand(REGISTER_X, &x, &bx)) {
        return true;
    }
    switch (op) {
        units.UNIT_DYA_ADD, units.UNIT_DYA_SUB => unitAddSubtract(op, resultUnitsFromX, &y, &by, &x, &bx),
        units.UNIT_DYA_MUL, units.UNIT_DYA_DIV => unitMultiplyDivide(op, &y, &by, &x, &bx),
        else => unitError("the operation does not accept unit values; UVAL strips the unit"),
    }
    return true;
}

fn unitAddSubtract(op: u8, resultUnitsFromX: bool, y: *real_t, by: *UnitBlob, x: *real_t, bx: *UnitBlob) void {
    // A bare number adopts the other side's unit: 80 degC + 15 is 95 degC, 25 km + 5
    // is 30 km; a tagged angle is not bare.
    if (unitBlobIsEmpty(by)) {
        by.* = bx.*;
    } else if (unitBlobIsEmpty(bx)) {
        bx.* = by.*;
    }
    if (!unitSameDims(bx, by)) {
        unitError("inconsistent units");
        return;
    }
    // The same unit on both sides takes no scaling: a repeating factor (5/9 for
    // degF) would leave the round trip an ulp off, 31 degF - 31 degF gave -1E-37.
    const same = unitBlobsEqual(bx, by);
    const affine = resultUnitsFromX and !same and (unitAffineRow(bx) != null or unitAffineRow(by) != null);
    if (!same) {
        var fx: real_t = undefined;
        var fy: real_t = undefined;
        unitBlobToSIFactor(bx, &fx);
        unitBlobToSIFactor(by, &fy);
        // The interactive + and - take X's units, the HP-48 rule (4 ft - 39 in is
        // 9 in); STO+/RCL+ keep the accumulator's, in Y, and so does a temperature's
        // interval sum.
        if (resultUnitsFromX and !affine) {
            realMultiply(y, &fy, y, ctxt39);
            realDivide(y, &fx, y, ctxt39);
        } else {
            realMultiply(x, &fx, x, ctxt39);
            realDivide(x, &fy, x, ctxt39);
        }
    }
    if (op == units.UNIT_DYA_SUB) {
        runtime.realChangeSign(x);
    }
    var r: real_t = undefined;
    runtime.realAdd(y, x, &r, ctxt75);
    if (affine) {
        // The temperature rule (the 48GX and Plus42 line): the interval sum forms in
        // Y's unit and the RESULT converts to X's unit as a temperature: 80 degC +
        // 15 K is 368.15 K, 80 K + 15 degC is -178.15 degC, and 0 degC + 0 degC stays
        // an interval, 0 degC.
        unitValueToSI(&r, by, &r);
        unitValueFromSI(&r, bx, &r);
    }
    unitWriteXCombined(&r, if (resultUnitsFromX) bx else by);
}

fn unitMultiplyDivide(op: u8, y: *const real_t, by: *const UnitBlob, x: *const real_t, bx: *const UnitBlob) void {
    const side: Side = if (op == units.UNIT_DYA_MUL) .times else .per;
    var r: real_t = undefined;
    if (side == .times) {
        realMultiply(y, x, &r, ctxt75);
    } else if (realIsZero(x) and !getSystemFlag(runtime.FLAG_SPCRES)) { // the real path's refusals: 0/0 and n/0 are domain errors unless SPCRES
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        if (comptime runtime.extra_info_on_calc_error) {
            runtime.moreInfoOnError("Unit algebra:", if (realIsZero(y)) "cannot divide 0 by 0" else "cannot divide a unit value by 0", null, null);
        }
        return;
    } else {
        realDivide(y, x, &r, ctxt75); // under SPCRES a zero divisor gives NaN or the signed infinity, as divRealReal answers
    }
    var merged = by.*;
    if (!unitMergeBlob(&merged, bx, side)) { // overflow: renormalize both sides to SI base and retry
        var base_x: UnitBlob = undefined;
        if (!unitBaseFormOf(by, &merged) or !unitBaseFormOf(bx, &base_x)) {
            unitError(no_room);
            return;
        }
        var fx: real_t = undefined;
        var fy: real_t = undefined;
        unitBlobToSIFactor(by, &fy);
        unitBlobToSIFactor(bx, &fx);
        realMultiply(&r, &fy, &r, ctxt39); // both operands land on SI scales
        if (side == .times) {
            realMultiply(&r, &fx, &r, ctxt39);
        } else {
            realDivide(&r, &fx, &r, ctxt39);
        }
        if (!unitMergeBlob(&merged, &base_x, side)) {
            unitError(no_room);
            return;
        }
    }
    unitWriteXCombined(&r, &merged);
}

/// The keyboard + - x /: core plus drop-Y adjustResult, which rounds the result and
/// undoes a refusal, as the matrix functions do. True: handled.
pub fn unitDispatchDyadic(op: u8, string_sums: ?*const units.StringSums) bool {
    if (!unitDyadicCore(op, true, string_sums)) {
        return false;
    }
    runtime.adjustResult(REGISTER_X, true, false, REGISTER_X, REGISTER_Y, -1);
    return true;
}

/// The exponent grid arithmetic every power-like operation shares: each term's
/// half-unit exponent times num/den. The prefix rides with the symbol, so it is
/// copied unchanged: (um)^2 is (10^-6 m)^2, which the factor already accounts for.
/// Null: the result leaves the grid.
fn unitScaleExponents(in: *const UnitBlob, num: i32, den: i32) ?UnitBlob {
    var out: UnitBlob = .empty;
    for (in.term, &out.term) |term, *scaled| {
        if (term.isEmpty()) continue;
        const e = term.exp2 * num;
        if (@rem(e, den) != 0) {
            return null;
        }
        scaled.* = .{ .idx = term.idx, .exp2 = gridExponent(@divTrunc(e, den)) orelse return null, .pfx = term.pfx };
    }
    return out;
}

fn isNegativeNonzero(value: *const real_t) bool {
    return realIsNegative(value) and !realIsZero(value);
}

/// Y^X: Y a unit value, X a plain integer or half integer.
fn unitPowerCore() void {
    if (isUnitValue(REGISTER_X) or (getRegisterDataType(REGISTER_X) == dtReal34 and getRegisterAngularMode(REGISTER_X) != amNone)) {
        unitError("an exponent takes no unit; UVAL strips the unit");
        return;
    }
    var x: real_t = undefined;
    var y: real_t = undefined;
    var bx: UnitBlob = undefined;
    var by: UnitBlob = undefined;
    if (!unitGetOperand(REGISTER_X, &x, &bx) or !unitGetOperand(REGISTER_Y, &y, &by)) {
        return;
    }
    if (!saveLastX()) {
        return;
    }
    var two: real_t = undefined;
    var n2r: real_t = undefined; // the exponent on the half grid
    var back: real_t = undefined;
    runtime.int32ToReal(2, &two);
    realMultiply(&x, &two, &n2r, ctxt39);
    const n2 = runtime.realToInt32C47(&n2r, null);
    runtime.int32ToReal(n2, &back);
    if (!realCompareEqual(&n2r, &back)) {
        unitError("a unit value takes integer or half-integer powers only");
        return;
    }
    if (n2 < -255 or n2 > 255) { // any larger power leaves the grid for every nonzero term
        unitError("the power leaves the half-exponent grid");
        return;
    }
    if (n2 & 1 != 0 and isNegativeNonzero(&y)) { // a half-integer power of a negative value has no real result
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        return;
    }
    const scaled = unitScaleExponents(&by, n2, 2) orelse {
        unitError("the power leaves the half-exponent grid");
        return;
    };
    var r: real_t = undefined;
    runtime.realPower(&y, &x, &r, ctxt39);
    unitWriteXCombined(&r, &scaled);
}

/// Y^X, X a plain integer or half integer; true: handled.
pub fn unitDispatchPower() bool {
    if (!isUnitValue(REGISTER_X) and !isUnitValue(REGISTER_Y)) {
        return false;
    }
    unitPowerCore();
    runtime.adjustResult(REGISTER_X, true, false, REGISTER_X, REGISTER_Y, -1);
    return true;
}

fn unitSqrtCore() void {
    var x: real_t = undefined;
    var bx: UnitBlob = undefined;
    if (!unitGetOperand(REGISTER_X, &x, &bx)) {
        return;
    }
    if (isNegativeNonzero(&x)) { // unit values are real-only: no complex square root
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        return;
    }
    if (!saveLastX()) {
        return;
    }
    const halved = unitScaleExponents(&bx, 1, 2) orelse {
        unitError("the square root leaves the half-exponent grid");
        return;
    };
    var r: real_t = undefined;
    runtime.realSquareRoot(&x, &r, ctxt39);
    unitWriteXCombined(&r, &halved);
}

/// The square root of a unit value in X; true: handled.
pub fn unitDispatchSqrt() bool {
    if (!isUnitValue(REGISTER_X)) {
        return false;
    }
    unitSqrtCore();
    runtime.adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);
    return true;
}

/// The unit expression of an operand peeled to a plain real, and the one its result
/// takes.
pub const Peeled = struct { scaled: UnitBlob, operand: UnitBlob };

/// unitPeelXthRoot's UNIT_POW_NONE and UNIT_POW_REFUSED, with the two expressions
/// of UNIT_POW_PEELED in the case that has them.
pub const RootPeel = union(enum) { none, refused, peeled: Peeled };

/// Y^(1/X): Y takes the unit, X is the plain root order. Peeled, Y is a plain real
/// and unitRewrapPeeled gives the result its unit; refused, the error is raised.
pub fn unitPeelXthRoot() RootPeel {
    if (isUnitValue(REGISTER_X)) {
        unitError("a root order takes no unit; UVAL strips the unit");
        return .refused;
    }
    if (!isUnitValue(REGISTER_Y)) {
        return .none;
    }
    var n: real_t = undefined;
    var back: real_t = undefined;
    if (!runtime.getRegisterAsReal(REGISTER_X, &n)) {
        return .refused;
    }
    const order = runtime.realToInt32C47(&n, null);
    runtime.int32ToReal(order, &back);
    if (!realCompareEqual(&n, &back) or order == 0) {
        unitError("a unit value takes integer root orders only");
        return .refused;
    }
    var y: real_t = undefined;
    real34ToReal(registerReal34(REGISTER_Y), &y);
    if (order & 1 == 0 and isNegativeNonzero(&y)) {
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE); // unit values are real-only, as the square root refuses
        return .refused;
    }
    const scaled = unitScaleExponents(registerUnitBlob(REGISTER_Y), 1, order) orelse {
        unitError("the root leaves the half-exponent grid");
        return .refused;
    };
    return .{ .peeled = .{ .scaled = scaled, .operand = unitStripToReal(REGISTER_Y).? } };
}

/// The value path may have refused after the peel: an error leaves the operand as it
/// was rather than relabelling it with the scaled unit.
pub fn unitRewrapPeeled(reg: calcRegister_t, peeled: *const Peeled) void {
    unitRewrap(reg, if (runtime.lastErrorCode == ERROR_NONE) &peeled.scaled else &peeled.operand);
}

/// The round family: peel, operate, rewrap. The unit expression reg contained, with
/// its number left as a plain real; null when it had none.
pub fn unitStripToReal(reg: calcRegister_t) ?UnitBlob {
    if (!isUnitValue(reg)) {
        return null;
    }
    const saved = registerUnitBlob(reg).*;
    const v34 = registerReal34(reg).*;
    _ = runtime.reallocateRegister(reg, dtReal34, 0, @intCast(amNone));
    registerReal34(reg).* = v34;
    return saved;
}

/// The number in coherent SI base units, kg as the base: 5 km is 5000, 20 degC is
/// 293.15. False when reg has no unit.
pub export fn unitToSIReal(reg: calcRegister_t) callconv(.c) bool {
    if (!isUnitValue(reg)) {
        return false;
    }
    var v: real_t = undefined;
    var si: real_t = undefined;
    const blob = registerUnitBlob(reg).*;
    real34ToReal(registerReal34(reg), &v);
    unitValueToSI(&v, &blob, &si);
    convertRealToResultRegister(&si, reg, amNone);
    return true;
}

/// Gives a peeled value its unit expression. An operation that changed the type
/// keeps its result alone.
pub fn unitRewrap(reg: calcRegister_t, blob: *const UnitBlob) void {
    if (getRegisterDataType(reg) == dtReal34) {
        unitMaterialize(reg, registerReal34(reg), blob);
    }
}

/// A pure angle value (deg, rad, grad, arcmin, ...) as its radian measure, so the
/// trigonometric functions take 30 deg as the HP-48 does; false for anything else.
fn unitValueAsRadians(reg: calcRegister_t, rad: *real_t) bool {
    if (!isUnitValue(reg)) {
        return false;
    }
    const blob = registerUnitBlob(reg);
    const dims4 = unitBlobDims(blob);
    if (!unitDimsAreRadian(&dims4)) {
        return false;
    }
    var v: real_t = undefined;
    real34ToReal(registerReal34(reg), &v);
    unitValueToSI(&v, blob, rad);
    return true;
}

/// The radian to the first power, in quarter-unit exponents.
fn unitDimsAreRadian(dims4: *const Dims4) bool {
    return std.mem.allEqual(i16, dims4[0 .. UNIT_DIM_COUNT - 1], 0) and dims4[UNIT_DIM_COUNT - 1] == 4;
}

/// A pure angle unit value (arcmin, arcs, mrad, ...) as the number the tag names,
/// through the SI radian; a degree, radian or grad is never a unit value.
pub export fn unitAngleToTag(reg: calcRegister_t, am: angularMode_t, out: *real_t) callconv(.c) bool {
    var rad: real_t = undefined;
    if (!unitValueAsRadians(reg, &rad)) {
        return false;
    }
    var target: UnitBlob = .empty;
    target.term[0] = .{ .idx = table.unitRowOfAngleTag(am), .exp2 = 2, .pfx = 0 };
    unitValueFromSI(&rad, &target, out);
    if (am == runtime.amMultPi) {
        runtime.convertAngleFromTo(out, runtime.amRadian, runtime.amMultPi, ctxt39);
    }
    return true;
}

/// The value operates and every exponent scales by num/den: x^2, x^3, 1/x and the
/// cube root; 1/1 for IP FP SIGN CEIL FLOOR and |x|, which keep the unit expression.
/// False: X has no unit and the caller runs its normal path.
pub fn unitMonadicPowerOp(num: i32, den: i32, op: *const fn () callconv(.c) void) bool {
    if (!isUnitValue(REGISTER_X)) {
        return false;
    }
    const scaled = unitScaleExponents(registerUnitBlob(REGISTER_X), num, den) orelse {
        unitError("the result leaves the half-exponent grid");
        return true;
    };
    if (!saveLastX()) { // LASTx keeps the united value; the strip happens after
        return true;
    }
    const peeled: Peeled = .{ .scaled = scaled, .operand = unitStripToReal(REGISTER_X).? };
    op();
    unitRewrapPeeled(REGISTER_X, &peeled); // a result of another type (SIGN's long integer) stays plain
    runtime.adjustResult(REGISTER_X, false, true, REGISTER_X, -1, -1);
    return true;
}

/// Both sides as SI absolutes, affine for pure temperatures, so 12 degC > 52 degF
/// compares 285.15 K to 284.26 K, as the HP-48 does. One of UNIT_CMP_*.
pub export fn unitCompareSI(r1: calcRegister_t, r2: calcRegister_t, v1: *real_t, v2: *real_t) callconv(.c) u8 {
    if (!isUnitValue(r1) and !isUnitValue(r2)) {
        return units.UNIT_CMP_NONE;
    }
    var a: real_t = undefined;
    var b: real_t = undefined;
    var ba: UnitBlob = undefined;
    var bb: UnitBlob = undefined;
    // A tagged angle compares as the unit angle its tag names. With one bare side
    // there is no scale to compare on.
    if (!unitReadUnited(r1, &a, &ba) or !unitReadUnited(r2, &b, &bb) or !unitSameDims(&ba, &bb)) {
        return units.UNIT_CMP_REFUSED;
    }
    unitValueToSI(&a, &ba, v1);
    unitValueToSI(&b, &bb, v2);
    return units.UNIT_CMP_OK;
}

/// unitCompareSI for the comparisons: one unit on both sides compares its numbers,
/// two units compare their SI values at the 34 digits a conversion answers, so 3 chi
/// and 1 m are equal although 1/3 repeats.
pub export fn unitCompareOrder(r1: calcRegister_t, r2: calcRegister_t, v1: *real_t, v2: *real_t) callconv(.c) u8 {
    const uc = unitCompareSI(r1, r2, v1, v2);
    if (uc == units.UNIT_CMP_OK) {
        if (isUnitValue(r1) and isUnitValue(r2) and unitBlobsEqual(registerUnitBlob(r1), registerUnitBlob(r2))) {
            real34ToReal(registerReal34(r1), v1);
            real34ToReal(registerReal34(r2), v2);
        } else {
            realPlus(v1, ctxt34);
            realPlus(v2, ctxt34);
        }
    }
    return uc;
}

/// A pure angle value for SIN COS TAN: a row that divides by its toSI (arcmin, arcs)
/// as its degrees, so 5400 arcmin is the exact right angle; a radian measure as its
/// radians.
pub export fn unitValueAsAngle(reg: calcRegister_t, val: *real_t, am: *angularMode_t) callconv(.c) bool {
    if (!isUnitValue(reg)) {
        return false;
    }
    const lead = registerUnitBlob(reg).term[0];
    am.* = if (table.masterUnits[lead.idx].flagsGroup & units.UF_RECIP != 0) runtime.amDegree else runtime.amRadian;
    if (!unitAngleToTag(reg, am.*, val)) {
        return false;
    }
    if (am.* == runtime.amDegree) {
        realPlus(val, ctxt34);
    }
    return true;
}

// =============================================================== the type gate

/// Raises the type error when a unit value reaches an operation the algebra does not
/// implement; true: consumed, the caller returns. Every function that indexes a
/// dispatch matrix with getRegisterDataType guards first: the matrices are 10x10 and
/// dtUnitReal34 would index past them.
pub export fn unitTypeBlocksOp(r1: calcRegister_t, r2: calcRegister_t) callconv(.c) bool {
    if (!isUnitValue(r1) and !isUnitValue(r2)) {
        return false;
    }
    displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    if (comptime runtime.extra_info_on_calc_error) {
        runtime.moreInfoOnError("In function unitTypeBlocksOp:", "the operation does not accept unit values;", "UVAL strips the unit", null);
    }
    return true;
}

/// UNIT_BLOCKS_XY and UNIT_BLOCKS_X: unitTypeBlocksOp in an operation that already
/// saved LASTx, which the refusal undoes as a type error does.
pub fn unitBlocksAndUndoes(r1: calcRegister_t, r2: calcRegister_t) bool {
    if (!unitTypeBlocksOp(r1, r2)) {
        return false;
    }
    undo();
    return true;
}

/// The assignment's name for a captured UNITS cell ("km", ->"km", /"km"): exactly the
/// label the cell renders, so an assigned key is labelled like the menu it came from.
/// `out` takes up to 16 bytes.
pub export fn unitOpAssignName(param: u16, out: [*]u8) callconv(.c) void {
    const op = param >> 8;
    const idx: u8 = @truncate(param);
    var text: Text = .init(out);
    // An encode naming no operation or no table row is nothing, not a read past
    // either.
    if (op > units.UNIT_OP_DIVIDE or idx >= table.masterUnits.len) {
        return;
    }
    if (op == units.UNIT_OP_CONVERT) {
        text.append(STD_RIGHT_ARROW);
    } else if (op == units.UNIT_OP_DIVIDE) {
        text.append("/");
    }
    text.append(table.masterUnits[idx].symbol);
}

/// The inverse, at press time: symbols are unique and none starts with an arrow or a
/// slash, so the leading glyph is the operation. False when no unit bears the name.
pub export fn unitOpAssignDecode(name: [*:0]const u8, param: *u16) callconv(.c) bool {
    var op = units.UNIT_OP_ATTACH;
    var symbol: []const u8 = std.mem.span(name);
    if (std.mem.startsWith(u8, symbol, STD_RIGHT_ARROW)) {
        op = units.UNIT_OP_CONVERT;
        symbol = symbol[STD_RIGHT_ARROW.len..];
    } else if (std.mem.startsWith(u8, symbol, "/")) {
        op = units.UNIT_OP_DIVIDE;
        symbol = symbol[1..];
    }
    for (&table.masterUnits, 0..) |*row, i| {
        if (std.mem.eql(u8, symbol, row.symbol)) {
            param.* = units.opParam(op, @intCast(i));
            return true;
        }
    }
    return false;
}

/// An assigned UNITS cell, on a key or in a user menu: runs the cell of that name, or
/// inserts it in a program.
pub export fn unitOpRunAssigned(name: [*:0]const u8) callconv(.c) void {
    var param: u16 = undefined;
    if (!unitOpAssignDecode(name, &param)) { // no unit bears the name: a state file from another firmware
        displayCalcErrorMessage(ERROR_INVALID_UNIT, ERR_REGISTER_LINE);
        if (comptime runtime.extra_info_on_calc_error) {
            abi.fmtCStr(runtime.errorMessage, "string '{s}' names no unit", .{name});
            runtime.moreInfoOnError("In function unitOpRunAssigned:", runtime.errorMessage, null, null);
        }
    } else if (calcMode != CM_PEM) {
        reallyRunFunction(units.ITM_UNITOP, param);
    } else if (!getSystemFlag(FLAG_ALPHA)) { // a step inserted into an open alpha literal would be swallowed
        insertNumericParamItemInProgram(units.ITM_UNITOP, param);
    }
}

// ====================================================================== items

fn unitError(info: [*:0]const u8) void {
    displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    if (comptime runtime.extra_info_on_calc_error) {
        runtime.moreInfoOnError("Unit algebra:", info, null, null);
    }
}

// ================================================= combining onto a named unit

/// The term a prefix goes on: the first positive power, else the first term; null
/// when empty.
fn unitLeadTerm(blob: *UnitBlob) ?*UnitTerm {
    for (&blob.term) |*term| {
        if (!term.isEmpty() and term.exp2 > 0) return term;
    }
    for (&blob.term) |*term| {
        if (!term.isEmpty()) return term;
    }
    return null;
}

/// The prefix moved by decades at any power, m^2 + 3 is km^2: false for a unit that
/// takes no prefix, a prefix the table lacks, or a spelling of another row.
fn unitTermMovePrefix(term: *UnitTerm, decades: i32) bool {
    var had: i8 = undefined;
    const base = table.unitPrefixSplit(term.idx, term.pfx, &had);
    if (!table.unitIsPrefixable(base)) {
        return false;
    }
    const wanted = had + decades;
    if (wanted != 0) {
        const prefix = unitPrefixOf(wanted) orelse return false;
        if (table.unitPrefixForbids(base, prefix.exp10)) {
            return false;
        }
    }
    term.idx = table.unitPrefixApply(base, @intCast(wanted), &term.pfx);
    return true;
}

/// The term's prefix moved by decades, kg + 3 is Mg: false for a power, since km^2 is
/// 10^6 m^2, and where unitTermMovePrefix is.
fn unitTermSetPrefix(term: *UnitTerm, decades: i32) bool {
    return term.exp2 == 2 and unitTermMovePrefix(term, decades);
}

/// Display only: the stored value is untouched.
fn unitDisplayFoldPrefix(blob: *UnitBlob, decades: i8) bool {
    unitBlobNormalize(blob);
    return unitTermSetPrefix(unitLeadTerm(blob) orelse return false, decades);
}

/// <-ENG (+1) and ENG-> (-1) on a unit value: the leading unit's prefix steps to the
/// next multiple of three and the number takes the opposite power of ten, so the
/// quantity is unchanged. The key moves the radix as it does on a plain real: <-ENG
/// makes the number smaller, so 15 000 m becomes 15 km, and on a leading negative
/// power the prefix steps the other way, so 5000 /s becomes 5 /ms. cm steps to m on
/// <-ENG and to mm on ENG->. LASTx is untouched, as for a plain real. False leaves X
/// as it is and the caller scales the display as for a plain real: ft and degC take
/// no prefix, Q and q have no step beyond them, a half power has no step by a whole
/// power of ten, and the shifted number must fit a real34 exactly.
pub export fn unitEngStep(direction: i16) callconv(.c) bool {
    var v: real_t = undefined;
    var blob: UnitBlob = undefined;
    if (!isUnitValue(REGISTER_X) or !unitReadUnited(REGISTER_X, &v, &blob)) {
        return false;
    }
    unitBlobNormalize(&blob);
    const lead = unitLeadTerm(&blob) orelse return false;
    if (lead.exp2 & 1 != 0) {
        return false;
    }
    var had: i8 = undefined;
    _ = table.unitPrefixSplit(lead.idx, lead.pfx, &had);
    const up = if (lead.exp2 > 0) direction > 0 else direction < 0;
    const off = @mod(had, 3);
    const decades: i32 = if (up) 3 - off else if (off == 0) -3 else -off;
    if (!unitTermMovePrefix(lead, decades)) {
        return false;
    }
    v.exponent += @divTrunc(-decades * lead.exp2, 2);
    var v34: real34_t = undefined;
    var back: real_t = undefined;
    realToReal34(&v, &v34);
    real34ToReal(&v34, &back);
    if (!realCompareEqual(&back, &v)) {
        return false;
    }
    unitWriteX(&v, &blob);
    return true;
}

/// The unit value in X after an SI multiplier .k .M .m and the others: the leading
/// unit's prefix is the one PFX shows on a plain real, a multiple of three with the
/// number from 1 to below 1000, so 0.5 m with .k is 500 m and again 500 km. One prefix
/// step of a square is 10^6 and of a cube 10^9, so there the number is from 1 to below
/// 10^6 and 10^9. On a leading negative power the prefix steps the other way: 5 /s with
/// .k is 5 /ms. The quantity is unchanged. The prefix ends at Q and q, and the number
/// takes what is beyond. X stays as it is for a zero, a half power, a unit that takes no
/// prefix and a prefix that spells another unit.
pub export fn unitPfxForm() callconv(.c) void {
    if (!isUnitValue(REGISTER_X)) return;
    const x = registerReal34(REGISTER_X);
    var v: real_t = undefined;
    var blob: UnitBlob = undefined;
    if (abi.real34IsSpecial(x) or runtime.real34IsZero(x) or !unitReadUnited(REGISTER_X, &v, &blob)) return;
    unitBlobNormalize(&blob);
    const lead = unitLeadTerm(&blob) orelse return;
    if (lead.exp2 & 1 != 0) return;
    const power = @divExact(@as(i32, lead.exp2), 2);
    const step: i32 = @intCast(3 * @abs(power));
    var had: i8 = undefined;
    _ = table.unitPrefixSplit(lead.idx, lead.pfx, &had);
    const size = realGetExponent(&v) + had * power; // the power of ten of the number on the unit without a prefix
    const wanted = std.math.clamp(@divExact(size - @mod(size, step), power), -30, 30);
    if (!unitTermMovePrefix(lead, wanted - had)) return;
    v.exponent += (had - wanted) * power;
    unitWriteX(&v, &blob);
}

/// CLENG on a unit value in X: the leading unit without its prefix, the number
/// adjusted, so 5 km is 5000 m and 5 kN is 5000 N. A mass goes to kg, the SI base unit.
pub export fn unitEngClear() callconv(.c) void {
    var v: real_t = undefined;
    var blob: UnitBlob = undefined;
    if (!isUnitValue(REGISTER_X) or !unitReadUnited(REGISTER_X, &v, &blob)) return;
    unitBlobNormalize(&blob);
    var target = blob;
    const lead = unitLeadTerm(&target) orelse return;
    var had: i8 = undefined;
    const base = table.unitPrefixSplit(lead.idx, lead.pfx, &had);
    var pfx: i8 = undefined;
    const kilo = table.unitPrefixApply(base, 3, &pfx);
    const wanted: i8 = if (pfx == 0 and table.masterUnits[kilo].flagsGroup & units.UF_SIBASE != 0) 3 else 0;
    if (had == wanted or !unitTermMovePrefix(lead, wanted - had)) return;
    const halves = @as(i32, had - wanted) * lead.exp2;
    if (halves & 1 != 0) { // kilo on m^0.5 is 10^1.5
        unitWriteXAs(&v, &blob, &target);
    } else {
        v.exponent += @divExact(halves, 2);
        unitWriteX(&v, &target);
    }
    adjustX();
}

/// Cuts the space and the SI letter exponentToUnitDisplayString writes after the
/// digits, and answers the letter's decimal exponent; 0 and the text as it was when
/// there is none.
fn unitDisplayPrefixOf(number: [*:0]u8) i8 {
    const text = std.mem.span(number);
    var last_space: ?usize = null;
    var pos: usize = 0;
    while (pos < text.len) : (pos += leadingGlyph(text[pos..]).len) {
        if (text[pos] == ' ') {
            last_space = pos;
        }
    }
    const space = last_space orelse return 0;
    for (&table.unitPrefixes) |*prefix| {
        if (std.mem.eql(u8, prefixGlyph(prefix), text[space + 1 ..])) {
            number[space] = 0;
            return prefix.exp10;
        }
    }
    return 0;
}

/// The letter of a PFX number goes onto the unit: 25.0 k and m are 25.0 and km. False
/// when the unit takes none (ft, psi, a power) and the number is to be written in ENG.
pub export fn unitDisplayMovePrefix(number: [*:0]u8, blob: *UnitBlob) callconv(.c) bool {
    const decades = unitDisplayPrefixOf(number);
    return decades == 0 or unitDisplayFoldPrefix(blob, decades);
}

/// A unit value as one text, the one the stack shows: the number, an underscore and
/// the unit. 25.0_mm is a length, and 25.0 m under PFX is a plain number in milli.
/// maxWidth is for the number alone.
pub export fn unitValueToDisplayString(real34: *const real34_t, blob: *const UnitBlob, out: [*:0]u8, font: *const font_t, maxWidth: i16, digits: i16, limitExponent: bool, frontSpace: bool, limitIrfrac: c_int) callconv(.c) void {
    var shown = blob.*;
    const saved_format = displayFormat;
    if (displayFormat == DF_UN and getSystemFlag(FLAG_2TO10)) { // a binary prefix names no unit
        displayFormat = DF_ENG;
    }
    unitRealToDisplayString(real34, @intCast(amNone), out, font, maxWidth, digits, limitExponent, frontSpace, limitIrfrac);
    if (displayFormat == DF_UN and !unitDisplayMovePrefix(out, &shown)) {
        displayFormat = DF_ENG;
        unitRealToDisplayString(real34, @intCast(amNone), out, font, maxWidth, digits, limitExponent, frontSpace, limitIrfrac);
    }
    displayFormat = saved_format;
    var text: Text = .after(out);
    text.append("_");
    unitToDisplayString(&shown, text.end[0..0 :0].ptr);
}

/// The row's scale is a power of ten: coherent, or g, dyn, L, t and the prefixed
/// spellings.
fn unitScaleIsDecimal(idx: u8) bool {
    if (table.masterUnits[idx].flagsGroup & units.UF_AFFINE != 0) {
        return false;
    }
    var p = table.unitScale(idx).*;
    p.exponent -= realGetExponent(&p);
    return realCompareEqual(&p, const_1());
}

/// The one row of the dimension with scale exactly 1; null for none or two (J and
/// N.m).
fn unitCollapseTarget(dims4: *const Dims4) ?u8 {
    var found: ?u8 = null;
    for (&table.masterUnits, 0..) |*row, i| {
        const idx: u8 = @intCast(i);
        if (row.exp10 != 0 or row.flagsGroup & units.UF_AFFINE != 0 or !realCompareEqual(table.unitScale(idx), const_1())) {
            continue;
        }
        const same = for (dims4, row.dim) |dim4, half| {
            if (dim4 != 2 * @as(i16, half)) break false;
        } else true;
        if (same) {
            if (found != null) {
                return null;
            }
            found = idx;
        }
    }
    return found;
}

/// The value and expression combined onto the one coherent unit of their dimension;
/// false leaves them alone. `automatic` is UCOMB's rule on a fresh arithmetic result,
/// else UBASE-> on whatever X contains.
fn unitCollapse(v: *const real_t, blobIn: *const UnitBlob, automatic: bool, vOut: *real_t, blobOut: *UnitBlob) bool {
    var blob = blobIn.*;
    unitBlobNormalize(&blob);
    const terms = blob.term[0..unitTermCount(&blob)];
    if (automatic) {
        // An hour, a pound-force or an inch keeps the result symbolic: 10 A.h stays
        // 10 A.h. One unit is what was typed or asked for: 1000 mV, 5 dyn and mm^4
        // stay.
        for (terms) |term| {
            if (!unitScaleIsDecimal(term.idx)) return false;
        }
        if (terms.len == 1) return false;
    }
    if (terms.len == 0) {
        return false;
    }
    const target = unitCollapseTarget(&unitBlobDims(&blob)) orelse return false;
    if (terms.len == 1 and terms[0].idx == target and terms[0].pfx == 0 and terms[0].exp2 == 2) {
        return false;
    }
    blobOut.* = .empty;
    _ = unitMergeTerm(blobOut, target, 0, 2);
    unitValueToSI(v, &blob, vOut);
    // The prefixes cancelled (123 V / 10 A) or there is nothing to scale: the number
    // stays.
    if (realCompareEqual(vOut, v) or realIsZero(vOut) or runtime.realIsSpecial(vOut)) {
        return true;
    }
    // The engineering decade at or below the leading digit. 123 mV / 10 A is 12.3
    // mohm, 100 kN / 200 mm^2 is 500 MPa, 3 km / 2 s is 1.5 km/s; a power takes none.
    const leading = realGetExponent(vOut);
    const e = std.math.clamp(leading - @mod(leading, 3), -30, 30);
    if (e != 0 and unitTermSetPrefix(&blobOut.term[0], e)) {
        vOut.exponent -= e;
    }
    return true;
}

/// An arithmetic result: under UCOMB it combines onto the named unit of its
/// dimension.
fn unitWriteXCombined(v: *const real_t, blob: *const UnitBlob) void {
    var out: real_t = undefined;
    var combined: UnitBlob = undefined;
    if (getSystemFlag(FLAG_UCOMB) and unitCollapse(v, blob, true, &out, &combined)) {
        unitWriteX(&out, &combined);
        return;
    }
    unitWriteX(v, blob);
}

/// Demotes a dimensionless result eagerly; a pure degree, radian or grad lands
/// tagged.
fn unitWriteX(v: *const real_t, blobIn: *const UnitBlob) void {
    var blob = blobIn.*;
    unitBlobNormalize(&blob);
    if (unitBlobIsEmpty(&blob)) {
        convertRealToResultRegister(v, REGISTER_X, amNone);
        return;
    }
    if (unitDimsAllZero(&unitBlobDims(&blob))) {
        var factor: real_t = undefined;
        var out: real_t = undefined;
        unitBlobToSIFactor(&blob, &factor); // ft/m takes its residual scale into the plain real
        realMultiply(v, &factor, &out, ctxt39);
        convertRealToResultRegister(&out, REGISTER_X, amNone);
        return;
    }
    var v34: real34_t = undefined;
    realToReal34(v, &v34);
    unitMaterialize(REGISTER_X, &v34, &blob);
}

/// The quantity v from, written in to.
fn unitWriteXAs(v: *const real_t, from: *const UnitBlob, to: *const UnitBlob) void {
    var r: real_t = undefined;
    unitValueToSI(v, from, &r);
    unitValueFromSI(&r, to, &r);
    unitWriteX(&r, to);
}

/// One term as it is given: false when a ninth distinct unit or an exponent beyond
/// the grid would be needed.
fn unitMergeRaw(blob: *UnitBlob, idx: u8, pfx: i8, exp2Delta: i8) bool {
    for (&blob.term) |*term| {
        if (term.idx == idx and term.pfx == pfx) { // um and mm are two units, not one merged m
            term.exp2 = gridExponent(@as(i32, term.exp2) + exp2Delta) orelse return false;
            return true;
        }
    }
    for (&blob.term) |*term| {
        if (term.isEmpty() or term.exp2 == 0) { // a term that cancelled gives its place to the next unit
            term.* = .{ .idx = idx, .exp2 = exp2Delta, .pfx = pfx };
            return true;
        }
    }
    return false;
}

/// The funnel every term enters a blob through: a powered spelling lands on its base
/// and a compound spelling on its two parts, so neither reaches a term.
fn unitMergeTerm(blob: *UnitBlob, idxIn: u8, pfx: i8, exp2Delta: i8) bool {
    var idx = idxIn;
    var exp2 = exp2Delta;
    if (!unitDecomposeTerm(&idx, &exp2)) {
        return false;
    }
    const compound = table.unitCompoundOf(idx) orelse return unitMergeRaw(blob, idx, pfx, exp2);
    const lead = gridExponent(@as(i32, exp2) * compound.leadPower) orelse return false;
    const next = gridExponent(@as(i32, exp2) * compound.nextPower) orelse return false;
    var both = blob.*; // both parts land or neither does, so a refusal leaves the expression as it was
    if (!unitMergeRaw(&both, compound.lead, pfx, lead) or !unitMergeRaw(&both, compound.next, 0, next)) {
        return false;
    }
    blob.* = both;
    return true;
}

/// adjustResult for a command that replaces X alone; it undoes a refusal, LASTx
/// included.
fn adjustX() void {
    runtime.adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);
}

/// adjustResult for a command that takes X and Y and drops Y.
fn adjustXDropY() void {
    runtime.adjustResult(REGISTER_X, true, false, REGISTER_X, REGISTER_Y, -1);
}

/// The parameter is (op << 8) | row: attach x unit, convert to unit, divide by unit.
/// The SI prefix is UNIT.PFX's business, one step of its own.
pub export fn fnUnitOp(param: u16) callconv(.c) void {
    var op = param >> 8;
    const idx: u8 = @truncate(param);
    if (idx >= table.masterUnits.len) {
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        return;
    }
    // An angle key on a tagged angle: the tag already names its unit, so the key
    // converts; on a plain number the degree, radian and grad keys tag it, as =>DEG
    // does.
    if (op == units.UNIT_OP_ATTACH and unitRowIsAngle(idx) and getRegisterDataType(REGISTER_X) == dtReal34 and getRegisterAngularMode(REGISTER_X) != amNone) {
        op = units.UNIT_OP_CONVERT;
    }
    var v: real_t = undefined;
    var blob: UnitBlob = undefined;
    if (!unitGetOperand(REGISTER_X, &v, &blob)) {
        return;
    }
    if (!saveLastX()) {
        return;
    }
    switch (op) {
        units.UNIT_OP_ATTACH, units.UNIT_OP_DIVIDE => {
            if (unitMergeTerm(&blob, idx, 0, if (op == units.UNIT_OP_ATTACH) 2 else -2)) {
                unitWriteX(&v, &blob);
            } else {
                unitError(no_room);
            }
        },
        units.UNIT_OP_CONVERT => unitConvertXTo(&v, &blob, idx),
        else => displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE),
    }
    adjustX();
}

fn unitConvertXTo(v: *const real_t, blob: *const UnitBlob, idx: u8) void {
    var target: UnitBlob = .empty;
    _ = unitMergeTerm(&target, idx, 0, 2);
    // Converting a plain value attaches, the HP-48 convenience, and in the unit it
    // already has the number stays exactly as it is.
    if (unitBlobIsEmpty(blob) or unitBlobsEqual(blob, &target)) {
        unitWriteX(v, &target);
    } else if (!unitSameDims(blob, &target)) {
        unitError("inconsistent units");
    } else {
        unitWriteXAs(v, blob, &target);
    }
}

/// The SI prefix on the leading unit of X: set it, or re-express in it. The parameter
/// is (op << 8) | prefix slot.
pub export fn fnUnitPfx(param: u16) callconv(.c) void {
    const op = param >> 8;
    const slot: u8 = @truncate(param);
    if (op > units.UNIT_PFX_CONVERT or slot > table.unitPrefixes.len) {
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        return;
    }
    var v: real_t = undefined;
    var blob: UnitBlob = undefined;
    if (!unitReadUnited(REGISTER_X, &v, &blob)) { // a tagged radian takes a prefix like any radian
        unitError("an SI prefix needs a unit value; attach the unit first");
        return;
    }
    unitBlobNormalize(&blob);
    var target = blob;
    // The prefix goes where a reader expects it: on the leading symbol of km/s.
    const lead = unitLeadTerm(&target) orelse {
        unitError("an SI prefix needs a unit value; attach the unit first");
        return;
    };
    var had: i8 = undefined;
    const base = table.unitPrefixSplit(lead.idx, lead.pfx, &had);
    if (!table.unitIsPrefixable(base)) { // ft, psi and the compound symbols take no prefix: km.s is built from its parts
        unitError("this unit takes no SI prefix");
        return;
    }
    const wanted: i8 = if (slot == 0) 0 else table.unitPrefixes[slot - 1].exp10;
    if (table.unitPrefixForbids(base, wanted)) { // femto on the tonne prints ft, which is the foot, so the value is never made
        unitError("that prefix spells another unit");
        return;
    }
    lead.idx = table.unitPrefixApply(base, wanted, &lead.pfx); // kilo on m is the km row, not a prefixed m
    if (!saveLastX()) {
        return;
    }
    if (op == units.UNIT_PFX_SET) { // the number stays put: 5 m was meant to read 5 um
        unitWriteX(&v, &target);
    } else {
        unitWriteXAs(&v, &blob, &target); // the same quantity, spelled with the new prefix
    }
    adjustX();
}

/// X in SI base units.
pub export fn fnUBase(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var v: real_t = undefined;
    var blob: UnitBlob = undefined;
    if (!unitReadUnited(REGISTER_X, &v, &blob)) {
        unitError("UBASE takes a unit value");
        return;
    }
    if (!saveLastX()) {
        return;
    }
    var si: real_t = undefined;
    var base: UnitBlob = undefined;
    unitValueToSI(&v, &blob, &si);
    if (unitBaseFormOf(&blob, &base)) {
        unitWriteX(&si, &base);
    } else { // quarter-grid residue or an exponent beyond the grid
        unitError("the unit expression has no SI base form");
    }
    adjustX();
}

/// X onto the one coherent SI unit of its dimension: kg.m/s^2 is N, 10 A.h is 36 000
/// C; a dimension with two such rows (J and N.m) or none leaves X as it is.
pub export fn fnUBaseFrom(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var v: real_t = undefined;
    var blob: UnitBlob = undefined;
    if (!unitReadUnited(REGISTER_X, &v, &blob)) {
        unitError("UBASE-> takes a unit value");
        return;
    }
    if (!saveLastX()) {
        return;
    }
    var out: real_t = undefined;
    var combined: UnitBlob = undefined;
    if (unitCollapse(&v, &blob, false, &out, &combined)) {
        unitWriteX(&out, &combined);
    }
    adjustX();
}

/// X without its unit. A tag drops as a unit would; MUL-pi and D.MS keep their stored
/// number.
pub export fn fnUVal(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    const tagged = getRegisterDataType(REGISTER_X) == dtReal34 and getRegisterAngularMode(REGISTER_X) != amNone;
    if (!isUnitValue(REGISTER_X) and !tagged) {
        unitError("UVAL takes a unit value");
        return;
    }
    if (!saveLastX()) {
        return;
    }
    if (tagged) {
        var v: real_t = undefined;
        real34ToReal(registerReal34(REGISTER_X), &v);
        convertRealToResultRegister(&v, REGISTER_X, amNone);
    } else {
        _ = unitStripToReal(REGISTER_X);
    }
    adjustX();
}

/// Y expressed in X's units; X's number is ignored, and a tagged angle names its unit
/// on either side.
pub export fn fnUnitConvertYX(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var vx: real_t = undefined;
    var vy: real_t = undefined;
    var blob_x: UnitBlob = undefined;
    var blob_y: UnitBlob = undefined;
    if (!unitReadUnited(REGISTER_X, &vx, &blob_x) or !unitReadUnited(REGISTER_Y, &vy, &blob_y)) {
        unitError("CONVERT takes unit values or angles in X and Y");
        return;
    }
    if (!saveLastX()) {
        return;
    }
    if (unitSameDims(&blob_y, &blob_x)) {
        unitWriteXAs(&vy, &blob_y, &blob_x);
    } else {
        unitError("inconsistent units");
    }
    adjustXDropY();
}

/// Y takes X's unit expression verbatim; a tagged angle names its unit.
pub export fn fnToUnit(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var vx: real_t = undefined;
    var vy: real_t = undefined;
    var blob_x: UnitBlob = undefined;
    if (!unitReadUnited(REGISTER_X, &vx, &blob_x)) {
        unitError("toUNIT takes a unit value in X");
        return;
    }
    const plain = switch (getRegisterDataType(REGISTER_Y)) {
        dtLongInteger => true,
        dtReal34 => getRegisterAngularMode(REGISTER_Y) == amNone,
        else => false,
    };
    if (!plain) {
        unitError("toUNIT takes a plain value in Y");
        return;
    }
    if (!saveLastX()) {
        return;
    }
    if (!runtime.getRegisterAsReal(REGISTER_Y, &vy)) {
        undo();
        return;
    }
    unitWriteX(&vy, &blob_x);
    adjustXDropY();
}

/// The typed text and its ascii spelling, which the longest glyph spelling still fits
/// after the last byte the loop starts at.
const TypedBuffer = [128]u8;

/// The keys' glyphs onto the ascii spelling: x . -> *, the obelus -> /, degree, mu and
/// omega as the names spell them, superscript digits as ^n, comma as the radix.
/// Anything else passes through for the parser to judge. Null: the typed text did not
/// fit.
fn unitTypedToAscii(typed: []const u8, buffer: *TypedBuffer) ?[:0]const u8 {
    const limit = buffer.len - "angstrom".len - 1;
    var out: std.ArrayList(u8) = .initBuffer(buffer);
    var in_sup = false;
    var rest = typed;
    while (rest.len != 0 and out.items.len < limit) {
        const glyph = leadingGlyph(rest);
        rest = rest[glyph.len..];
        if (glyph[0] < 0x80) {
            if (glyph[0] != ' ') { // no ascii name has a space: tr oz is troz
                out.appendAssumeCapacity(if (glyph[0] == ',') '.' else glyph[0]);
            }
            in_sup = false;
        } else if (out.items.len == 0 and std.mem.eql(u8, glyph, STD_SUP_1) and std.mem.startsWith(u8, rest, "/")) {
            out.appendAssumeCapacity('1'); // the display's leading raised 1/ typed back is the plain 1/
        } else if (superscriptValue(glyph)) |digit| {
            if (!in_sup) {
                out.appendAssumeCapacity('^');
            }
            out.appendAssumeCapacity(digit);
            in_sup = true;
        } else if (std.mem.eql(u8, glyph, STD_SUP_MINUS)) {
            out.appendSliceAssumeCapacity("^-");
            in_sup = true;
        } else if (in_sup and (std.mem.eql(u8, glyph, STD_SUP_DOT) or std.mem.eql(u8, glyph, STD_SUP_COMMA))) {
            out.appendAssumeCapacity('.'); // the display's own half exponent typed back: m^0.5 under either radix
        } else {
            in_sup = false;
            if (std.mem.eql(u8, glyph, STD_CROSS) or std.mem.eql(u8, glyph, STD_DOT)) {
                out.appendAssumeCapacity('*');
            } else if (std.mem.eql(u8, glyph, STD_DIVIDE)) {
                out.appendAssumeCapacity('/');
            } else if (std.mem.eql(u8, glyph, STD_MICRO)) {
                out.appendAssumeCapacity('u'); // the micro sign of ALPHAMATH, beside the Greek letter the symbols use
            } else {
                out.appendSliceAssumeCapacity(unitGlyphAscii(glyph) orelse glyph); // an unmapped glyph stays as typed and fails the parser
            }
        }
    }
    buffer[out.items.len] = 0;
    return if (rest.len == 0) buffer[0..out.items.len :0] else null;
}

/// The keys' glyphs onto a blob; false on any unknown name. The UENTRY route.
pub export fn unitParseTyped(typed: [*:0]const u8, blob: *UnitBlob) callconv(.c) bool {
    var buffer: TypedBuffer = undefined;
    const ascii = unitTypedToAscii(std.mem.span(typed), &buffer) orelse return false;
    return unitParseAscii(ascii, blob) and !unitBlobIsEmpty(blob);
}

/// The typed expression onto a blob; ERROR_INVALID_UNIT names what failed.
fn unitTypedBlob(typed: [*:0]const u8, blob: *UnitBlob) bool {
    if (unitParseTyped(typed, blob)) {
        return true;
    }
    displayCalcErrorMessage(ERROR_INVALID_UNIT, ERR_REGISTER_LINE);
    if (comptime runtime.extra_info_on_calc_error) {
        abi.fmtCStr(runtime.errorMessage, "{s} is not a unit expression", .{typed});
        runtime.moreInfoOnError("In function UENTRY:", runtime.errorMessage, "names are as the AN0034 appendix spells them", null);
    }
    return false;
}

/// The typed expression parses; ERROR_INVALID_UNIT names what failed.
pub export fn unitTypedValid(typed: [*:0]const u8) callconv(.c) bool {
    var blob: UnitBlob = undefined;
    return unitTypedBlob(typed, &blob);
}

/// The typed unit expression, the HP-48 entry route: 5 UENTRY mV. X keeps its number;
/// the typed expression multiplies what X already has, as the softkey it is written
/// for would (1/s divides): 5 m UENTRY s is 5 m.s.
pub export fn fnUnitExpr(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    const typed = (if (runtime.programRunStop == PGM_RUNNING) tmpStringLabelOrVariableName else aimBuffer) orelse return;
    if (typed[0] == 0) { // an empty prompt is a no-op, not an error
        return;
    }
    var blob: UnitBlob = undefined;
    var had: UnitBlob = undefined;
    var v: real_t = undefined;
    if (!unitTypedBlob(typed, &blob)) {
        return;
    }
    if (!unitGetOperand(REGISTER_X, &v, &had)) {
        return;
    }
    if (!saveLastX()) {
        return;
    }
    if (unitMergeBlob(&had, &blob, .times)) {
        unitWriteX(&v, &had);
    } else {
        unitError(no_room);
    }
    adjustX();
}

/// The unit typed after a number in NIM, 123_mV: attached as UENTRY attaches it, but
/// entering a number is not an operation, so L stays and there is nothing to undo; an
/// expression that is not a unit leaves the plain number in X under its error.
pub export fn unitAttachTyped(typed: [*:0]const u8) callconv(.c) void {
    var blob: UnitBlob = undefined;
    var had: UnitBlob = undefined;
    var v: real_t = undefined;
    if (typed[0] == 0 or !unitTypedBlob(typed, &blob) or !unitGetOperand(REGISTER_X, &v, &had)) {
        return;
    }
    if (unitMergeBlob(&had, &blob, .times)) {
        unitWriteX(&v, &had);
    } else {
        unitError(no_room);
    }
}

/// Y expressed as X's unit times the SI-base form of what is left over. X names the
/// unit, its number is ignored as CONVERT ignores X's; a tagged angle names its unit
/// on either side.
pub export fn fnUFact(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var v: real_t = undefined;
    var vx: real_t = undefined;
    var factor: UnitBlob = undefined;
    var blob: UnitBlob = undefined;
    if (!unitReadUnited(REGISTER_X, &vx, &factor) or !unitReadUnited(REGISTER_Y, &v, &blob)) {
        unitError("UFACT takes the value in Y and the unit to factor out in X");
        return;
    }
    unitBlobNormalize(&factor);
    if (unitBlobIsEmpty(&factor)) {
        unitError("UFACT takes the unit to factor out in X");
        return;
    }
    if (!saveLastX()) {
        return;
    }
    const remainder = unitFactoredOut(&blob, &factor) orelse {
        unitError("the remainder has no SI base form");
        adjustXDropY();
        return;
    };
    unitWriteXAs(&v, &blob, &remainder); // affine-aware both ways, so UFACT agrees with UBASE on temperatures
    adjustXDropY();
}

/// The factored expression, whole, then the SI-base form of what is left of the
/// blob: 1 lbf.ft factors out as it is written. Null when that has no base form or no
/// room.
fn unitFactoredOut(blob: *const UnitBlob, factor: *const UnitBlob) ?UnitBlob {
    var remainder = factor.*;
    var n = unitTermCount(factor);
    for (unitBlobDims(blob), unitBlobDims(factor), 0..) |dim4, taken, d| {
        const left: i16 = @truncate(@as(i32, dim4) - taken);
        if (left != 0) {
            if (n >= UNIT_MAX_TERMS) {
                return null;
            }
            remainder.term[n] = unitBaseTerm(d, left) orelse return null;
            n += 1;
        }
    }
    return remainder;
}
