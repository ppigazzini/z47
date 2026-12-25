// SPDX-License-Identifier: GPL-3.0-only
// Register value codec shared by the save/restore owners: the per-register
// value <-> text conversion that was registerToSaveString / restoreRegister /
// textTag (file-static in saveRestoreCalcState.c). The scalar type paths
// (longInteger, string, shortInteger, real34, complex34, time, date) are Zig and
// exercised by the enriched parity harness; the matrix vector-tag predicates
// isRegisterMatrixVector and getVectorRegisterPolarMode are registers.c's, reached
// as direct externs. The C statics remain for the DMCP retained path.

const std = @import("std");
const abi = @import("abi");
const build_options = @import("calc_state_build_options");
const vector_shape = @import("vector_shape.zig"); // std-only matrix vector-shape
const data_file_bytes = @import("data_file_bytes.zig"); // std-only data-file byte transforms
const text = @import("calc_state_text.zig");
const calc_state = @import("calc_state.zig"); // intra-object Zig-to-Zig

// data types (typeDefinitions.h)
const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtTime: u32 = 3;
const dtDate: u32 = 4;
const dtString: u32 = 5;
const dtReal34Matrix: u32 = 6;
const dtComplex34Matrix: u32 = 7;
const dtShortInteger: u32 = 8;
const dtConfig: u32 = 9;
const dtUnitReal34 = abi.units.dtUnitReal34;

// defines.h
// A string register's byte limit: 1019 bytes stored plus a terminator (defines.h MAX_STRING_BYTE_LENGTH).
const MAX_STRING_BYTE_LENGTH: usize = 1020;
// MAX_LONG_INTEGER_DIGITS: the decimal digits a long integer takes from a data file, 1001.
const MAX_LONG_INTEGER_DIGITS: usize = 1001;

// angular modes
const amRadian: u8 = 0;
const amGrad: u8 = 1;
const amDegree: u8 = 2;
const amDMS: u8 = 3;
const amMultPi: u8 = 4;
const amNone: u8 = 5;
const amAngleMask: u32 = 15;
const amPolar: u32 = 16;

// OPTION_XFN_1000 wraps BOTH halves of the 1000-digit register form in
// saveRestoreCalcState.c: the whole `if(isXFNRegister){...return;}` arm of
// registerToSaveString and the whole `else if("RXFN")` branch of restoreRegister.
// Each gate has to enclose its `return`/branch and nothing less, because the
// behaviour without the option is that an XFN register FALLS THROUGH to the
// standard getRegisterDataType() branch on save, and an "RXFN" type code falls
// through to the unknown-type arm on restore. Gating only the helper the save arm
// calls would leave the arm writing an empty type tag and an empty value over a
// register that has one.
const option_xfn_1000: bool = build_options.option_xfn_1000;

// The type tag of a unit register, "Real:U{kg*m/s^2}". A reader without the algebra
// matches no angle in it and loads the bare number.
const option_unit_algebra: bool = build_options.option_unit_algebra;
const unit_tag_open = "Real:U{";
extern fn unitToAsciiString(blob: *const abi.units.UnitBlob, out: [*]u8) void;
extern fn unitParseAscii(in: [*:0]const u8, blob: *abi.units.UnitBlob) bool;
extern fn unitBlobIsEmpty(blob: *const abi.units.UnitBlob) bool;
extern fn unitMaterialize(reg: i16, v34: *const abi.Real34, blob: *const abi.units.UnitBlob) void;

const START_REGISTER_VALUE: usize = 860;
const TMP_STR_LENGTH: i32 = 2560;
const STR_LG_INT_HEADER_SIZE: usize = 4; // sizeof(strLgIntHeader_t)
const REAL34_SIZE_IN_BYTES: usize = 16;
const COMPLEX34_SIZE_IN_BYTES: usize = 32;
const MATRIX_HEADER_SIZE: usize = 4; // sizeof(matrixHeader_t)
const CONFIG_DESCRIPTOR_SIZE: usize = 840; // sizeof(dtConfigDescriptor_t)

// 32-bit bitfield: rows:12, columns:12, mtag:6, notUsed:2.
const REAL34_SIZE_IN_BLOCKS: u32 = 4;
const COMPLEX34_SIZE_IN_BLOCKS: u32 = 8;

const matrixHeader_t = abi.MatrixHeader;
const MpzStruct = abi.Mpz;
comptime {
    std.debug.assert(@sizeOf(matrixHeader_t) == 4);
    // mpz_t = { int, int, mp_limb_t* }: 16 bytes on a 64-bit host, 12 on the
    // 32-bit ARM firmware target. Keep the assert target-adaptive.
    std.debug.assert(@sizeOf(MpzStruct) == 2 * @sizeOf(c_int) + @sizeOf(?*anyopaque));
}

extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strlen(s: [*c]const u8) usize;
extern fn sprintf(str: [*c]u8, format: [*c]const u8, ...) c_int;
extern fn stringToUtf8(str: [*c]const u8, utf8: [*c]u8) void;
extern fn ioFileWrite(buffer: ?*const anyopaque, size: u32) void;
// Single-byte read primitives used by the dataFileMode token readers below:
// saveRestoreCalcState.c's static restore(), which calc_state.zig holds with the
// line readers, and the HAL's ioEof().
const restore = calc_state.restore;
extern fn ioEof() c_int;

// Read the next whitespace-delimited token, skipping leading whitespace.
// Faithful port of saveRestoreCalcState.c readToken: any run of spaces/tabs/
// newlines/CRs separates elements, so a data-file matrix row may hold several
// elements. `tok` must point at a buffer large enough for the token.
fn readToken(tok: [*c]u8, maxLen: usize) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    var p = tok;
    const end = if (maxLen == 0) tok else tok + maxLen - 1; // last writable slot; reserve one byte for the terminator
    if (maxLen != 0 and ioEof() == 0) {
        _ = restore(p, 1);
        while ((p[0] == ' ' or p[0] == '\t' or p[0] == '\n' or p[0] == '\r') and ioEof() == 0) {
            _ = restore(p, 1);
        }
        while (@intFromPtr(p) < @intFromPtr(end) and p[0] != ' ' and p[0] != '\t' and p[0] != '\n' and p[0] != '\r' and ioEof() == 0) {
            p += 1;
            _ = restore(p, 1);
        }
        // Token longer than the buffer: drain to the separator so the next read
        // resyncs, as readLine() does. A read that returns nothing cannot make
        // progress, and ioEof() stays false on an I/O error.
        while (p[0] != ' ' and p[0] != '\t' and p[0] != '\n' and p[0] != '\r') {
            if (restore(p, 1) == 0) {
                break;
            }
        }
    }
    p[0] = 0;
}

// Read the next complex matrix element token, skipping leading whitespace. A
// complex element is either a parenthesised group "( ... )" (read up to and
// including the closing ')', may span newlines) or a bare whitespace-free 'i'
// form token. Faithful port of saveRestoreCalcState.c readComplexToken.
fn readComplexToken(tok: [*c]u8, maxLen: usize) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    var p = tok;
    const end = if (maxLen == 0) tok else tok + maxLen - 1; // last writable slot; reserve one byte for the terminator
    if (maxLen != 0 and ioEof() == 0) {
        _ = restore(p, 1);
        while ((p[0] == ' ' or p[0] == '\t' or p[0] == '\n' or p[0] == '\r') and ioEof() == 0) {
            _ = restore(p, 1);
        }
        if (p[0] == '(') {
            while (@intFromPtr(p) < @intFromPtr(end) and p[0] != ')' and ioEof() == 0) {
                p += 1;
                _ = restore(p, 1);
            }
            // Group longer than the buffer: drain to the closing parenthesis so the
            // next read resyncs. See readToken().
            while (p[0] != ')') {
                if (restore(p, 1) == 0) {
                    break;
                }
            }
            if (p[0] == ')' and @intFromPtr(p) < @intFromPtr(end)) {
                p += 1;
            }
        } else {
            while (@intFromPtr(p) < @intFromPtr(end) and p[0] != ' ' and p[0] != '\t' and p[0] != '\n' and p[0] != '\r' and ioEof() == 0) {
                p += 1;
                _ = restore(p, 1);
            }
            // Token longer than the buffer: drain to the separator. See readToken().
            while (p[0] != ' ' and p[0] != '\t' and p[0] != '\n' and p[0] != '\r') {
                if (restore(p, 1) == 0) {
                    break;
                }
            }
        }
    }
    p[0] = 0;
}

extern fn getRegisterDataType(regist: i16) u32;
extern fn getRegisterDataPointer(regist: i16) [*c]align(4) u8;
extern fn getRegisterTag(regist: i16) u32;
extern fn convertLongIntegerRegisterToLongInteger(regist: i16, li: *MpzStruct) void;
extern fn longIntegerToAllocatedString(li: *const MpzStruct, str: [*c]u8, str_len: i32) void;
extern fn __gmpz_clear(li: *MpzStruct) void;
extern fn convertShortIntegerRegisterToUInt64(regist: i16, sign: *i16, value: *u64) void;
extern fn decQuadToString(src: [*c]const u8, dst: [*c]u8) [*c]u8;

// matrix vector-tag predicates: registers.c's isRegisterMatrixVector and
// getVectorRegisterPolarMode, and the registers.h macro
// getVectorRegisterAngularMode.
const isRegisterMatrixVector = abi.registers.isRegisterMatrixVector;
const getVectorRegisterPolarMode = abi.registers.getVectorRegisterPolarMode;
fn getVectorRegisterAngularMode(regist: i16) u8 {
    if (getRegisterDataType(regist) != dtReal34Matrix) return amNone;
    return @intCast(getRegisterTag(regist) & amAngleMask);
}

// restore-side core helpers
extern fn reallocateRegister(regist: i16, data_type: u32, data_size: u16, tag: u32) bool;
extern fn decQuadFromString(dst: [*c]u8, src: [*c]const u8, ctx: *abi.RealContext) [*c]u8;
extern fn convertLongIntegerToLongIntegerRegister(li: *const MpzStruct, regist: i16) void;
extern fn convertUInt64ToShortIntegerRegister(sign: i16, value: u64, base: u32, regist: i16) void;
extern fn utf8ToStringWithLength(utf8: [*c]const u8, str: [*c]u8, maxBytes: usize) void;
extern fn xcopy(dst: ?*anyopaque, src: ?*const anyopaque, nbytes: u32) ?*anyopaque;
const displayBugScreen = abi.host.showBugScreen; // routed through the host-callback boundary
extern fn __gmpz_init(li: *MpzStruct) void;
extern fn __gmpz_set_str(li: *MpzStruct, str: [*c]const u8, base: c_int) c_int;
extern fn decNumberToString(src: *const abi.Real, dst: [*c]u8) [*c]u8;
extern fn decNumberFromString(dst: [*]u8, src: [*c]const u8, ctx: *abi.RealContext) [*c]u8;
extern var ctxtReal34: abi.RealContext;
// Typed, not opaque: the RXFN branch copies it and narrows `digits` to 1034, as
// c43's restoreRegister does. Every other use passes it straight to C, so it is
// cast back to the opaque form there.
extern var ctxtReal75: abi.RealContext;

// ---------------------------------------------------------------------------
// OPTION_XFN_1000 restore support.
// ---------------------------------------------------------------------------

const REGISTER_X: i16 = 100;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_INVALID_INTEGER_INPUT: u8 = 9;
const ERR_REGISTER_LINE: i16 = 102; // REGISTER_Z: the line displayCalcErrorMessage writes the message on
// EXTRA_INFO_ON_CALC_ERROR. defines.h forces it to 0 for DMCP_BUILD, which DMCP5
// defines as well as the DM42, and again for TESTSUITE_BUILD; only a hosted
// on-screen-keyboard simulator keeps it. The guarded block formats into the
// shared errorMessage buffer, so the test has to gate the write and not just the
// call.
const EXTRA_INFO_ON_CALC_ERROR: bool = build_options.extra_info_on_calc_error;

extern fn displayCalcErrorMessage(err: u8, errMessageRegisterLine: i16) void;
extern fn moreInfoOnError(m1: [*c]const u8, m2: [*c]const u8, m3: [*c]const u8, m4: [*c]const u8) void;

// xfn.h FT_EXTERNAL: the function type c43's restoreRegister passes so
// processResultantLongReal takes its Step-4 difference-term path.
const FT_EXTERNAL: c_int = 104;
extern fn processResultantLongReal(
    registerNo: u16,
    function: c_int,
    functionType: c_int,
    paramX: [*c]u8,
    paramY: [*c]u8,
    paramTemp: [*c]u8,
    angleMode: *c_int,
    tmpAngle: *c_int,
) void;

// c43's REAL_T_PTR(name, 1071): a decNumber wide enough for `digits`, on the
// stack. Same arithmetic as xfn.zig's, kept local because this owner has no
// other reason to depend on that one.
inline fn realMaxDigits(comptime digits: u32) u32 {
    return ((digits + 2) / 6) * 6 + 3;
}
fn BigReal(comptime digits: u32) type {
    return struct {
        buf: [10 + 2 * (realMaxDigits(digits) / 3)]u8 align(4) = undefined,
        fn bytes(self: *@This()) [*c]u8 {
            return &self.buf;
        }
    };
}
extern var statisticalSumsPointer: ?[*]abi.Real;
extern var errorMessage: [*c]u8;

extern var tmpString: [*c]u8;
extern var aimBuffer1: [calc_state.AIM_BUFFER_1_LENGTH]u8;

// The register value is serialized into the global tmpString at a fixed offset
// (the C `tmpRegisterString = tmpString + START_REGISTER_VALUE`).
pub fn regValueBuf() [*c]u8 {
    return tmpString + START_REGISTER_VALUE;
}

fn aim() [*c]u8 {
    return &aimBuffer1[0];
}

fn regReal34Data(regist: i16) [*c]u8 {
    return getRegisterDataPointer(regist);
}
fn regImag34Data(regist: i16) [*c]u8 {
    return getRegisterDataPointer(regist) + REAL34_SIZE_IN_BYTES;
}
fn regStringData(regist: i16) [*c]u8 {
    return getRegisterDataPointer(regist) + STR_LG_INT_HEADER_SIZE;
}

// strncat(str, marker, size - strlen(str) - 1): append as much of the marker as
// the buffer still holds, and keep the result NUL terminated.
fn appendMarker(str: [*c]u8, size: usize, marker: []const u8) void {
    const used = strlen(str);
    if (used + 1 >= size) {
        return;
    }
    const fits = @min(size - used - 1, marker.len);
    @memcpy(str[used..][0..fits], marker[0..fits]);
    str[used + fits] = 0;
}

// Append angle / polar markers to the type tag (textTag), bounded to size bytes
// including the NUL.
pub fn textTag(str: [*c]u8, size: usize, angle: u8, polmode: u8) void {
    if (angle != amNone) {
        switch (angle & @as(u8, @intCast(amAngleMask))) {
            amDegree => appendMarker(str, size, ":DEG"),
            amDMS => appendMarker(str, size, ":DMS"),
            amRadian => appendMarker(str, size, ":RAD"),
            amMultPi => appendMarker(str, size, ":MULTPI"),
            amGrad => appendMarker(str, size, ":GRAD"),
            amNone => {},
            else => _ = strcpy(str, ":???"),
        }
    }
    if ((polmode & @as(u8, @intCast(amPolar))) == @as(u8, @intCast(amPolar))) {
        appendMarker(str, size, "p");
    }
}

// When true, registerToSaveString / saveMatrixElements emit the compact,
// human-readable data-file forms (set by doSaveDataFile / doLoadDataFile).
// When false the legacy full-state ("re im") forms are produced, byte-identical
// to the pre-data-file behavior — that path stays covered by the state tests.
pub var dataFileMode: bool = false;

const TEMP_REGISTER_1: i16 = 135;
const FLAG_YMD: c_int = 0xc001;
const FLAG_MDY: c_int = 0xc003;

extern fn copySourceRegisterToDestRegister(rSource: i16, rDest: i16) void;
extern fn fnFrom_msRegister(regist: i16, ignoreTDisp: bool) void;
extern fn convertDateRegisterToReal34Register(source: i16, destination: i16) void;
extern fn getSystemFlag(sf: c_int) bool;
extern fn registerFMAOutputPlainString(regist: i16, prefix: [*c]const u8, displayString: [*c]u8) bool;
extern fn getAngleModeForRegister3r(registerNo: i16, angleMode: *c_int) bool;

pub fn registerToSaveString(regist: i16, isXFNRegister: bool) void {
    const trs = regValueBuf();

    // XFN 1000-digit registers: emit the full-precision plain value via the
    // FMA output helper. Without OPTION_XFN_1000 the arm is gone and every
    // register, XFN or not, takes the standard data-type branch below.
    if (option_xfn_1000 and isXFNRegister) {
        if (registerFMAOutputPlainString(regist, "", trs)) {
            _ = strcpy(aim(), "RXFN");
            var am: c_int = 0;
            if (getAngleModeForRegister3r(regist, &am)) {
                textTag(aim(), aimBuffer1.len, @intCast(am), 0);
            }
        } else {
            aim()[0] = 0;
            trs[0] = 0;
        }
        return;
    }

    switch (getRegisterDataType(regist)) {
        dtLongInteger => {
            var lg: MpzStruct = undefined;
            convertLongIntegerRegisterToLongInteger(regist, &lg);
            longIntegerToAllocatedString(&lg, trs, TMP_STR_LENGTH - @as(i32, START_REGISTER_VALUE) - 1);
            __gmpz_clear(&lg);
            _ = strcpy(aim(), "LonI");
        },
        dtString => {
            stringToUtf8(regStringData(regist), trs);
            _ = strcpy(aim(), "Stri");
        },
        dtShortInteger => {
            var sign: i16 = 0;
            var value: u64 = 0;
            convertShortIntegerRegisterToUInt64(regist, &sign, &value);
            const base = getRegisterTag(regist);
            var yy: [25]u8 = undefined;
            text.ui64ToString(value, &yy[0]);
            const sep: u8 = if (dataFileMode) '#' else ' '; // data-file packs base after '#'
            abi.fmtCStr(trs, "{c}{s}{c}{d}", .{ @as(u8, @intCast(@as(c_int, if (sign != 0) '-' else '+'))), std.mem.sliceTo(yy[0..], 0), @as(u8, @intCast(@as(c_int, sep))), @as(c_uint, base) });
            _ = strcpy(aim(), "ShoI");
        },
        dtReal34 => {
            _ = decQuadToString(regReal34Data(regist), trs);
            _ = strcpy(aim(), "Real");
            textTag(aim(), aimBuffer1.len, @intCast(getRegisterTag(regist) & amAngleMask), 0);
        },
        dtUnitReal34 => if (comptime option_unit_algebra) {
            _ = decQuadToString(regReal34Data(regist), trs);
            aimBuffer1[0..unit_tag_open.len].* = unit_tag_open.*;
            unitToAsciiString(abi.registerUnitBlob(regist), aimBuffer1[unit_tag_open.len..].ptr);
            _ = strcat(aim(), "}");
        } else saveUnknownType(trs),
        dtComplex34 => {
            if (dataFileMode) {
                // compact form: real 3, imag -4 -> "(3-i4)"
                var reStr: [100]u8 = undefined;
                var imStr: [100]u8 = undefined;
                _ = decQuadToString(regReal34Data(regist), &reStr[0]);
                _ = decQuadToString(regImag34Data(regist), &imStr[0]);
                var imValue: [*c]u8 = &imStr[0];
                var imSign: u8 = '+';
                if (imStr[0] == '-') { // sign sits between real part and 'i', strip it from the value
                    imSign = '-';
                    imValue += 1;
                } else if (imStr[0] == '+') {
                    imValue += 1;
                }
                abi.fmtCStr(trs, "({s}{c}i{s})", .{ std.mem.sliceTo(reStr[0..], 0), @as(u8, @intCast(@as(c_int, imSign))), @as([*:0]const u8, imValue) });
            } else {
                _ = decQuadToString(regReal34Data(regist), trs);
                _ = strcat(trs, " ");
                _ = decQuadToString(regImag34Data(regist), trs + strlen(trs));
            }
            _ = strcpy(aim(), "Cplx");
            const tag = getRegisterTag(regist);
            textTag(aim(), aimBuffer1.len, @intCast(tag & amAngleMask), @intCast(tag & amPolar));
        },
        dtTime => {
            if (dataFileMode) {
                // dtTime -> HHMMSS-coded real in a temp register, so the live one is untouched
                copySourceRegisterToDestRegister(regist, TEMP_REGISTER_1);
                fnFrom_msRegister(TEMP_REGISTER_1, true); // full precision, whatever TDISP is
                _ = decQuadToString(regReal34Data(TEMP_REGISTER_1), trs);
                _ = strcpy(aim(), "THMS");
            } else {
                _ = decQuadToString(regReal34Data(regist), trs);
                _ = strcpy(aim(), "Time");
            }
        },
        dtDate => {
            if (dataFileMode) {
                // dtDate -> real in the current date-format field order; record that order
                copySourceRegisterToDestRegister(regist, TEMP_REGISTER_1);
                convertDateRegisterToReal34Register(TEMP_REGISTER_1, TEMP_REGISTER_1);
                _ = decQuadToString(regReal34Data(TEMP_REGISTER_1), trs);
                if (getSystemFlag(FLAG_YMD)) {
                    _ = strcpy(aim(), "DYMD");
                } else if (getSystemFlag(FLAG_MDY)) {
                    _ = strcpy(aim(), "DMDY");
                } else {
                    _ = strcpy(aim(), "DDMY");
                }
            } else {
                _ = decQuadToString(regReal34Data(regist), trs);
                _ = strcpy(aim(), "Date");
            }
        },
        dtReal34Matrix => matrixToSaveString(regist, false),
        dtComplex34Matrix => matrixToSaveString(regist, true),
        dtConfig => configToSaveString(regist),
        else => saveUnknownType(trs),
    }
}

fn saveUnknownType(trs: [*c]u8) void {
    _ = strcpy(trs, "???");
    _ = strcpy(aim(), "????");
}

fn matrixToSaveString(regist: i16, is_complex: bool) void {
    const trs = regValueBuf();
    const hdr: *const matrixHeader_t = abi.registerMatrixHeaderAligned(regist);
    abi.fmtCStr(trs, "{d} {d}", .{ @as(c_uint, hdr.matrixRows), @as(c_uint, hdr.matrixColumns) });
    if (!is_complex) {
        _ = strcpy(aim(), "Rema");
        const is_vec = isRegisterMatrixVector(regist);
        const angle: u8 = if (is_vec) getVectorRegisterAngularMode(regist) else amNone;
        const pol: u8 = if (is_vec) @intCast(getVectorRegisterPolarMode(regist)) else 0;
        textTag(aim(), aimBuffer1.len, angle, pol);
    } else {
        _ = strcpy(aim(), "Cxma");
        const tag = getRegisterTag(regist);
        const angle: u8 = if ((tag & amPolar) == 0) amNone else @intCast(tag & amAngleMask);
        textTag(aim(), aimBuffer1.len, angle, @intCast(tag & amPolar));
    }
}

// Append each matrix element (one real34 per line for a real matrix; "re im"
// per line for a complex matrix) directly to the open save file.
pub fn saveMatrixElements(regist: i16) void {
    const dt = getRegisterDataType(regist);
    if (dt != dtReal34Matrix and dt != dtComplex34Matrix) return;
    const hdr: *const matrixHeader_t = abi.registerMatrixHeaderAligned(regist);
    const cols: u32 = hdr.matrixColumns;
    const count: u32 = @as(u32, hdr.matrixRows) * cols;
    const base = getRegisterDataPointer(regist) + MATRIX_HEADER_SIZE;
    var mbuf: [3000]u8 = undefined;
    const mb: [*c]u8 = &mbuf[0];
    var element: u32 = 0;
    while (element < count) : (element += 1) {
        if (dt == dtReal34Matrix) {
            _ = decQuadToString(base + element * REAL34_SIZE_IN_BYTES, mb);
            if (dataFileMode) {
                // one matrix row per line; tab-separate elements within a row
                _ = strcat(mb, if ((element % cols) == (cols - 1)) "\n" else "\t");
            } else {
                _ = strcat(mb, "\n");
            }
        } else {
            const elem = base + element * COMPLEX34_SIZE_IN_BYTES;
            if (dataFileMode) {
                var reStr: [100]u8 = undefined;
                var imStr: [100]u8 = undefined;
                _ = decQuadToString(elem, &reStr[0]);
                _ = decQuadToString(elem + REAL34_SIZE_IN_BYTES, &imStr[0]);
                // the imaginary sign is emitted between the real part and the
                // 'i', so strip it from the imaginary value
                var imSign: u8 = '+';
                var imValue: [*c]const u8 = &imStr[0];
                if (imStr[0] == '-') {
                    imSign = '-';
                    imValue += 1;
                } else if (imStr[0] == '+') {
                    imValue += 1;
                }
                // parenthesised so element boundaries are unambiguous under
                // free-form whitespace
                abi.fmtCStr(mb, "({s}{c}i{s})", .{ std.mem.sliceTo(reStr[0..], 0), @as(u8, @intCast(@as(c_int, imSign))), @as([*:0]const u8, imValue) });
                _ = strcat(mb, if ((element % cols) == (cols - 1)) "\n" else "\t");
            } else {
                _ = decQuadToString(elem, mb);
                _ = strcat(mb, " ");
                _ = decQuadToString(elem + REAL34_SIZE_IN_BYTES, mb + strlen(mb));
                _ = strcat(mb, "\n");
            }
        }
        ioFileWrite(mb, @intCast(strlen(mb)));
    }
}

fn configToSaveString(regist: i16) void {
    const trs = regValueBuf();
    const cfg: [*c]u8 = getRegisterDataPointer(regist);
    var i: usize = 0;
    while (i < CONFIG_DESCRIPTOR_SIZE) : (i += 1) {
        abi.fmtCStr(trs + i * 2, "{X:0>2}", .{@as(c_uint, cfg[i])});
    }
    _ = strcpy(aim(), "Conf");
}

// ===================== RESTORE side =====================

extern fn strcmp(a: [*c]const u8, b: [*c]const u8) c_int;
fn strcmpEq(a: [*c]const u8, b: [*c]const u8) bool {
    return strcmp(a, b) == 0;
}

fn hexVal(c: u8) u32 {
    return data_file_bytes.hexVal(c);
}

// TO_BLOCKS(sizeof(matrixHeader_t)): the one block every matrix register carries
// before its elements. One conversion, so no call site has to repeat it.
const MATRIX_HEADER_BLOCKS: u32 = abi.block_math.toBlocks(u32, MATRIX_HEADER_SIZE);

/// Refuse matrix dimensions a register cannot hold, as upstream
/// `saveRestoreCalcState.c` does. `rows`/`cols` arrive from the state or data
/// file, `reallocateRegister` takes a u16 block count, and an unrefused pair
/// truncates that count, under-allocates, and lets `restoreMatrixData` write
/// past the register. Every site that turns file dimensions into a register --
/// the two `restoreRegister` branches and `skipMatrixData` -- must go through
/// this, or the restore and skip sides disagree on the element count and the
/// file position desynchronises.
fn clampMatrixDims(rows: u16, cols: u16, element_blocks: u32) vector_shape.Dims {
    return vector_shape.clampToRegisterCapacity(
        .{ .rows = rows, .cols = cols },
        element_blocks,
        MATRIX_HEADER_BLOCKS,
    );
}

/// A matrix of the file with a dimension outside 1 to 4095: the load goes on, and
/// the error is displayed at its end.
fn refuseMatrix(regist: i16, rows: [*c]const u8, cols: [*c]const u8) void {
    calc_state.matrixRefused = true;
    if (comptime EXTRA_INFO_ON_CALC_ERROR) {
        abi.fmtBufZ(errorMessage[0..256], "matrix of {s} x {s} refused for register {d}, a dimension must be from 1 to 4095!", .{ prefix10(rows), prefix10(cols), @as(i32, regist) });
        abi.fmtBufZ(errorMessage[256..512], "line {d} of the file:", .{calc_state.restoredLine});
        moreInfoOnError("In function restoreRegister:", &errorMessage[256], &errorMessage[0], null);
    }
}

/// The first 10 bytes of a C string at most, as `%.10s` prints it.
fn prefix10(str: [*c]const u8) []const u8 {
    var len: usize = 0;
    while (len < 10 and str[len] != 0) len += 1;
    return str[0..len];
}

/// The element block count `reallocateRegister` is called with. Upstream passes
/// the elements only -- the header block appears in the capacity test, not in the
/// request. `@intCast` is in range by construction and not merely by inspection:
/// `dims` has been through `clampMatrixDims`, which rejects anything whose block
/// count including the header exceeds a u16, so the elements alone are at most
/// 65534.
fn matrixDataBlocks(dims: vector_shape.Dims, element_blocks: u32) u16 {
    return @intCast(vector_shape.registerBlocks(dims, element_blocks, 0));
}

// `@truncate`, not `@intCast`: upstream's fields are `unsigned matrixRows : 12`
// bitfields (typeDefinitions.h) and it assigns a uint16_t straight into them, so
// C narrows by truncation and that is defined. The capacity clamp bounds the
// PRODUCT at 16383 elements, not either dimension on its own -- 16383x1 passes it
// and still exceeds 12 bits -- so a value wider than the field is reachable, and
// `@intCast` would make it illegal behaviour here where upstream is defined: a
// panic on the host, silent UB in the `small` firmware.
//
// The residual is upstream's and is deliberately NOT diverged from: for such a
// shape the header ends up describing fewer elements than the allocation and the
// file supplies, so the element restore and the file position disagree. Report it
// upstream rather than fixing it here, where a local clamp would change behaviour
// on a file upstream accepts.
fn setMatrixDims(regist: i16, dims: vector_shape.Dims) void {
    const hdr: *matrixHeader_t = abi.registerMatrixHeaderAligned(regist);
    hdr.matrixRows = @truncate(dims.rows);
    hdr.matrixColumns = @truncate(dims.cols);
}

// Data-file restore helpers (inverse of the dataFileMode save forms).
extern fn strchr(s: [*c]const u8, c: c_int) [*c]u8;
extern fn hmmssInRegisterToSeconds(regist: i16) void;
extern fn convertReal34RegisterToDateRegister(source: i16, destination: i16, handleYY: bool) void;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
const FLAG_DMY: c_int = 0xc002;

// Data files may localize the decimal separator; normalize ',' -> '.' in place.
fn dataFileCommaToPeriod(str: [*c]u8) void {
    data_file_bytes.commaToPeriod(str);
}

// Normalize any accepted complex form -- "(3-i4)", "+3+i4", "i4", stock "3 -4" --
// into the stock "re im" form the parser below expects. The pure text transform
// lives in the shared std-only abi.complex_text module (dest is a 200-byte scratch).
fn standardiseComplex(src_in: [*c]const u8, dest: [*c]u8) void {
    abi.complex_text.standardiseComplex(src_in, dest[0..abi.complex_text.STANDARDISED_COMPLEX_LENGTH]);
}

/// Restores the "Real:U{...}" register whose braces open just before `spelling`.
/// False when the braces close on no unit expression, m/m included. A pure degree,
/// radian or grad written as a unit value is restored as a tagged real.
fn restoreUnitRegister(regist: i16, spelling: [*c]u8, value: [*c]u8) bool {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    const closing = strchr(spelling, '}');
    if (closing == null) return false;
    closing[0] = 0;
    var blob: abi.units.UnitBlob = undefined;
    if (!unitParseAscii(spelling, &blob) or unitBlobIsEmpty(&blob)) return false;

    var v34: abi.Real34 = undefined;
    if (dataFileMode) dataFileCommaToPeriod(value);
    _ = decQuadFromString(&v34.bytes, value, &ctxtReal34);
    unitMaterialize(regist, &v34, &blob);
    return true;
}

// Parse one register value (the inverse of registerToSaveString). `type_str`
// (the 4-char type tag, possibly with a ":TAG[p]" suffix) and `value` are
// mutated in place exactly as the C does. With the pool full reallocateRegister
// leaves the register as it is and nothing is written to it. True when the
// matrix elements after this entry are still to be read into the register; a
// matrix that did not fit has its elements skipped here.
pub fn restoreRegister(regist: i16, type_str: [*c]u8, value_in: [*c]u8, loaded_version: u32) bool {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    var tag: u32 = amNone;
    var value = value_in;

    if (option_unit_algebra and strncmp(type_str, unit_tag_open, unit_tag_open.len) == 0) {
        if (restoreUnitRegister(regist, type_str + unit_tag_open.len, value)) return false;
        type_str[4] = 0; // no unit expression in the braces: degrade to the bare Real
    } else if (type_str[4] == ':') {
        const c5 = type_str[5];
        if (c5 == 'R') {
            tag = amRadian;
        } else if (c5 == 'M') {
            tag = amMultPi;
        } else if (c5 == 'G') {
            tag = amGrad;
        } else if (c5 == 'D' and type_str[6] == 'E') {
            tag = amDegree;
        } else if (c5 == 'D' and type_str[6] == 'M') {
            tag = amDMS;
        } else {
            tag = amNone;
        }
        if (type_str[strlen(type_str) - 1] == 'p') tag |= amPolar;
        type_str[4] = 0;
    }

    if (strcmpEq(type_str, "Real")) {
        if (!reallocateRegister(regist, dtReal34, 0, tag)) {
            return false;
        }
        if (dataFileMode) dataFileCommaToPeriod(value);
        _ = decQuadFromString(regReal34Data(regist), value, &ctxtReal34);
    } else if (option_xfn_1000 and strcmpEq(type_str, "RXFN")) {
        // The 1000-digit long-real form registerToSaveString writes above. Only
        // REGISTER_X can hold it, so any other register number is a file the
        // calculator cannot honour. Without OPTION_XFN_1000 this branch is gone
        // and an "RXFN" type code falls through to the closing arm of the chain,
        // which raises the unknown-type bug screen.
        if (regist != REGISTER_X) {
            displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            if (EXTRA_INFO_ON_CALC_ERROR) {
                abi.fmtBufZ(errorMessage[0..512], "XFN import only to REGISTER_X (stack), got register {d}", .{@as(c_int, regist)});
                moreInfoOnError("In function restoreRegister:", &errorMessage[0], null, null);
            }
            return false;
        }

        var paramX_b = BigReal(1071){};
        var paramY_b = BigReal(1071){};
        var paramTemp_b = BigReal(1071){};
        var c: abi.RealContext = ctxtReal75;
        c.digits = 1034;
        var angleMode: c_int = @bitCast(tag);
        var tmpAngle: c_int = undefined;

        if (dataFileMode) dataFileCommaToPeriod(value);
        _ = decNumberFromString(paramX_b.bytes(), value, &c);

        processResultantLongReal(@bitCast(REGISTER_X), 0, FT_EXTERNAL, paramX_b.bytes(), paramY_b.bytes(), paramTemp_b.bytes(), &angleMode, &tmpAngle);
    } else if (strcmpEq(type_str, "Time")) {
        if (!reallocateRegister(regist, dtTime, 0, amNone)) {
            return false;
        }
        _ = decQuadFromString(regReal34Data(regist), value, &ctxtReal34);
    } else if (strcmpEq(type_str, "Date")) {
        if (!reallocateRegister(regist, dtDate, 0, amNone)) {
            return false;
        }
        _ = decQuadFromString(regReal34Data(regist), value, &ctxtReal34);
    } else if (strcmpEq(type_str, "THMS")) {
        // data-file time: HHMMSS-coded real -> seconds, in a temp register
        _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
        if (dataFileMode) dataFileCommaToPeriod(value);
        _ = decQuadFromString(regReal34Data(TEMP_REGISTER_1), value, &ctxtReal34);
        hmmssInRegisterToSeconds(TEMP_REGISTER_1);
        copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);
    } else if (strcmpEq(type_str, "DYMD") or strcmpEq(type_str, "DDMY") or strcmpEq(type_str, "DMDY")) {
        // data-file date: the type code gives the field order; force the matching
        // flag for the conversion, then restore the user's date flags.
        const savedYMD = getSystemFlag(FLAG_YMD);
        const savedMDY = getSystemFlag(FLAG_MDY);
        const savedDMY = getSystemFlag(FLAG_DMY);
        clearSystemFlag(@intCast(FLAG_YMD));
        clearSystemFlag(@intCast(FLAG_MDY));
        clearSystemFlag(@intCast(FLAG_DMY));
        if (strcmpEq(type_str, "DYMD")) {
            setSystemFlag(@intCast(FLAG_YMD));
        } else if (strcmpEq(type_str, "DMDY")) {
            setSystemFlag(@intCast(FLAG_MDY));
        } else {
            setSystemFlag(@intCast(FLAG_DMY));
        }
        _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
        if (dataFileMode) dataFileCommaToPeriod(value);
        _ = decQuadFromString(regReal34Data(TEMP_REGISTER_1), value, &ctxtReal34);
        convertReal34RegisterToDateRegister(TEMP_REGISTER_1, TEMP_REGISTER_1, false);
        copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);
        clearSystemFlag(@intCast(FLAG_YMD));
        clearSystemFlag(@intCast(FLAG_MDY));
        clearSystemFlag(@intCast(FLAG_DMY));
        if (savedYMD) setSystemFlag(@intCast(FLAG_YMD));
        if (savedMDY) setSystemFlag(@intCast(FLAG_MDY));
        if (savedDMY) setSystemFlag(@intCast(FLAG_DMY));
    } else if (strcmpEq(type_str, "LonI")) {
        const signLength: usize = if (value[0] == '-' or value[0] == '+') 1 else 0;
        if (std.mem.len(@as([*:0]const u8, value)) - signLength > MAX_LONG_INTEGER_DIGITS) {
            displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            if (comptime EXTRA_INFO_ON_CALC_ERROR) {
                abi.fmtBufZ(errorMessage[0..512], "long integer of more than {d} digits refused for register {d}", .{ @as(u32, MAX_LONG_INTEGER_DIGITS), @as(i32, regist) });
                moreInfoOnError("In function restoreRegister:", &errorMessage[0], null, null);
            }
            return false;
        }

        var li: MpzStruct = undefined;
        __gmpz_init(&li);
        // mpz_set_str() takes a - sign and refuses a + sign, so a + sign before a digit is skipped. A value it refuses leaves the register as it is.
        const plusLength: usize = if (value[0] == '+' and value[1] >= '0' and value[1] <= '9') 1 else 0;
        if (__gmpz_set_str(&li, value + plusLength, 10) != 0) { // stringToLongInteger
            __gmpz_clear(&li);
            displayCalcErrorMessage(ERROR_INVALID_INTEGER_INPUT, ERR_REGISTER_LINE);
            if (comptime EXTRA_INFO_ON_CALC_ERROR) {
                abi.fmtBufZ(errorMessage[0..512], "long integer of a character other than a sign or a digit refused for register {d}", .{@as(i32, regist)});
                moreInfoOnError("In function restoreRegister:", &errorMessage[0], null, null);
            }
            return false;
        }
        convertLongIntegerToLongIntegerRegister(&li, regist);
        __gmpz_clear(&li);
    } else if (strcmpEq(type_str, "Stri")) {
        // A file cannot decode past the longest legal string.
        utf8ToStringWithLength(value, errorMessage, MAX_STRING_BYTE_LENGTH);
        var len: usize = 0;
        while (errorMessage[len] != 0) {
            const step: usize = if (errorMessage[len] & 0x80 != 0) 2 else 1;
            if (len + step > MAX_STRING_BYTE_LENGTH - 1) {
                break;
            }
            len += step;
        }
        errorMessage[len] = 0; // more bytes than a register takes are cut on a glyph boundary
        len += 1;
        if (!reallocateRegister(regist, dtString, @intCast((len + 3) >> 2), amNone)) {
            return false;
        }
        _ = xcopy(regStringData(regist), errorMessage, @intCast(len));
    } else if (strcmpEq(type_str, "ShoI")) {
        const minus = value[0] == '-';
        const sign: i16 = @intFromBool(minus);
        const val = calc_state.stringToUint64(value + @intFromBool(minus)); // only a - sign is skipped, sign keeps it: strtoull takes a + sign or none
        const hash = strchr(value, '#'); // accept "+255#16" or the old "+255 16"
        value = if (hash != null) hash + 1 else text.nextWord(value);
        const base = text.toUint32(value);

        if (!abi.config_bounds.isShortIntegerBase(base)) {
            calc_state.shortIntegerRefused = true;
            if (comptime EXTRA_INFO_ON_CALC_ERROR) {
                abi.fmtBufZ(errorMessage[0..256], "base {d} refused for register {d}, the base of the integer must be from 2 to 16!", .{ base, @as(i32, regist) });
                abi.fmtBufZ(errorMessage[256..512], "line {d} of the file:", .{calc_state.restoredLine});
                moreInfoOnError("In function restoreRegister:", &errorMessage[256], &errorMessage[0], null);
            }
            return false;
        }
        convertUInt64ToShortIntegerRegister(sign, val, base, regist);
    } else if (strcmpEq(type_str, "Cplx")) {
        if (!reallocateRegister(regist, dtComplex34, 0, tag)) {
            return false;
        }
        var stdTmp: [abi.complex_text.STANDARDISED_COMPLEX_LENGTH]u8 = undefined;
        if (dataFileMode) {
            // accept (3-i4) / 3-i4 / +3+i4 / stock "re im"; emit the stock form
            standardiseComplex(value, &stdTmp[0]);
            dataFileCommaToPeriod(&stdTmp[0]);
            value = &stdTmp[0];
        }
        var imaginaryPart = text.skipWord(value);
        if (imaginaryPart[0] != 0) { // separator present: split into real | imaginary
            imaginaryPart[0] = 0;
            imaginaryPart += 1;
            _ = decQuadFromString(regImag34Data(regist), imaginaryPart, &ctxtReal34);
        } else { // no imaginary token: imaginary part is zero, never step past '\0'
            _ = decQuadFromString(regImag34Data(regist), "0", &ctxtReal34);
        }
        _ = decQuadFromString(regReal34Data(regist), value, &ctxtReal34);
    } else if (strcmpEq(type_str, "Rema")) {
        var numOfCols = text.skipWord(value);
        numOfCols[0] = 0;
        numOfCols += 1;
        const rows = text.toDimension(value);
        const cols = text.toDimension(numOfCols);
        const dims = clampMatrixDims(rows, cols, REAL34_SIZE_IN_BLOCKS);
        if (!vector_shape.dimensionsValid(dims)) {
            refuseMatrix(regist, value, numOfCols);
            skipMatrixElements(@as(u32, dims.rows) * dims.cols, false); // the count skipMatrixData skips: the next entry is read from its own line
            return false;
        }
        if (!reallocateRegister(regist, dtReal34Matrix, matrixDataBlocks(dims, REAL34_SIZE_IN_BLOCKS), tag)) {
            skipMatrixElements(@as(u32, dims.rows) * dims.cols, false); // value is gone: the error display writes tmpString
            return false;
        }
        setMatrixDims(regist, dims);
        return true;
    } else if (strcmpEq(type_str, "Cxma")) {
        var numOfCols = text.skipWord(value);
        numOfCols[0] = 0;
        numOfCols += 1;
        const rows = text.toDimension(value);
        const cols = text.toDimension(numOfCols);
        const dims = clampMatrixDims(rows, cols, COMPLEX34_SIZE_IN_BLOCKS);
        if (!vector_shape.dimensionsValid(dims)) {
            refuseMatrix(regist, value, numOfCols);
            skipMatrixElements(@as(u32, dims.rows) * dims.cols, true);
            return false;
        }
        if (!reallocateRegister(regist, dtComplex34Matrix, matrixDataBlocks(dims, COMPLEX34_SIZE_IN_BLOCKS), tag)) {
            skipMatrixElements(@as(u32, dims.rows) * dims.cols, true); // value is gone: the error display writes tmpString
            return false;
        }
        setMatrixDims(regist, dims);
        return true;
    } else if (strcmpEq(type_str, "Conf")) {
        // The config register is a raw byte image of dtConfigDescriptor_t, whose
        // field layout is only guaranteed from version 10000020. Upstream gates
        // this whole branch on that and bounds the decode to
        // sizeof(dtConfigDescriptor_t), with the reason written beside it: older
        // files hold earlier layouts (896, 928, 832, 856 or reordered 840 bytes)
        // whose bytes would recall into the wrong settings, and C43-era files parse
        // as version 0, so skipping the entry beats decoding a descriptor RCLCFG
        // cannot apply.
        //
        // The port had NEITHER the gate nor the bound. For a file claiming a
        // version below 10000008 it decoded 896 bytes and then copied 32 more,
        // into a register `reallocateRegister` sizes at exactly
        // CONFIG_DESCRIPTOR_SIZE -- 840 bytes. That is an 88-byte WRITE past the
        // end of the register, into the following pool block, driven entirely by a
        // version number the file supplies. Upstream's guard was already in the
        // pinned C when this owner was written; the resync never picked it up.
        //
        // Found by report-clamp-correspondence.py, which exists for exactly
        // this class: an upstream guard living inside a function the Zig already
        // has, where symbol-level correspondence sees nothing missing.
        if (loaded_version >= 10000020) {
            if (!reallocateRegister(regist, dtConfig, 0, amNone)) {
                return false;
            }
            var cfg: [*c]u8 = getRegisterDataPointer(regist);
            var t: usize = 0;
            while (t < CONFIG_DESCRIPTOR_SIZE) : (t += 1) {
                cfg[0] = @intCast((hexVal(value[0]) << 4) | hexVal(value[1]));
                value += 2;
                cfg += 1;
            }
        }
    } else {
        abi.fmtBufZ(errorMessage[0..512], "In function restoreRegister: Data: Reg {d}, type {s}, value {s} to be coded!", .{ @as(c_int, regist), @as([*:0]const u8, type_str), @as([*:0]const u8, value) });
        displayBugScreen(errorMessage);
    }
    return false;
}

pub fn restoreMatrixData(regist: i16) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    const dt = getRegisterDataType(regist);
    if (dt == dtReal34Matrix) {
        const hdr: *const matrixHeader_t = abi.registerMatrixHeaderAligned(regist);
        const count = @as(u32, hdr.matrixRows) * @as(u32, hdr.matrixColumns);
        const base = getRegisterDataPointer(regist) + MATRIX_HEADER_SIZE;
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            if (dataFileMode) {
                readToken(tmpString, @intCast(TMP_STR_LENGTH)); // any whitespace (spaces/newlines) separates elements
                dataFileCommaToPeriod(tmpString);
            } else {
                calc_state.readLine(tmpString, @intCast(TMP_STR_LENGTH));
            }
            _ = decQuadFromString(base + i * REAL34_SIZE_IN_BYTES, tmpString, &ctxtReal34);
        }
    } else if (dt == dtComplex34Matrix) {
        const hdr: *const matrixHeader_t = abi.registerMatrixHeaderAligned(regist);
        const count = @as(u32, hdr.matrixRows) * @as(u32, hdr.matrixColumns);
        const base = getRegisterDataPointer(regist) + MATRIX_HEADER_SIZE;
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            if (dataFileMode) {
                var stdTmp: [abi.complex_text.STANDARDISED_COMPLEX_LENGTH]u8 = undefined;
                // one parenthesised "(re-iIM)" group (or bare i form) per
                // element, free-form whitespace between elements
                readComplexToken(tmpString, @intCast(TMP_STR_LENGTH));
                standardiseComplex(tmpString, &stdTmp[0]);
                dataFileCommaToPeriod(&stdTmp[0]);
                _ = strcpy(tmpString, &stdTmp[0]);
            } else {
                calc_state.readLine(tmpString, @intCast(TMP_STR_LENGTH));
            }
            const elem = base + i * COMPLEX34_SIZE_IN_BYTES;
            var imaginaryPart = text.skipWord(tmpString);
            if (imaginaryPart[0] != 0) { // separator present: split into real | imaginary
                imaginaryPart[0] = 0;
                imaginaryPart += 1;
                _ = decQuadFromString(elem + REAL34_SIZE_IN_BYTES, imaginaryPart, &ctxtReal34);
            } else { // no imaginary token: imaginary part is zero, never step past '\0'
                _ = decQuadFromString(elem + REAL34_SIZE_IN_BYTES, "0", &ctxtReal34);
            }
            _ = decQuadFromString(elem, tmpString, &ctxtReal34);
        }
    }
}

pub fn skipMatrixData(type_str: [*c]u8, value_in: [*c]u8) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    if (strcmpEq(type_str, "Rema") or strcmpEq(type_str, "Cxma")) {
        const is_complex = strcmpEq(type_str, "Cxma");
        var numOfCols = text.skipWord(value_in);
        numOfCols[0] = 0;
        numOfCols += 1;
        // Apply the SAME clamp restoreRegister applies. A shape it refuses stores
        // no elements, so this must skip none either or the file position moves
        // by a different amount than the restore side consumed and every later
        // section is parsed from the wrong offset.
        const rows = text.toDimension(value_in);
        const cols = text.toDimension(numOfCols);
        const dims = clampMatrixDims(
            rows,
            cols,
            if (is_complex) COMPLEX34_SIZE_IN_BLOCKS else REAL34_SIZE_IN_BLOCKS,
        );
        skipMatrixElements(@as(u32, dims.rows) * @as(u32, dims.cols), is_complex);
    }
}

// Lines of a value for S.SEND and S.RCV: a register in the state file format,
// the type tag and the value on one line, and each matrix element on a line of
// its own after it.

extern var lastErrorCode: u8;
extern fn strncmp(a: [*c]const u8, b: [*c]const u8, n: usize) c_int;
const ERROR_NONE: u8 = 0;

/// The state file type tag of a register, such as Real, LonI or Rema with its
/// angle suffix, and in `value` its value as the state file writes it; for a
/// matrix, its rows and columns. Both stay valid until the next call or save.
pub export fn registerToTypedLine(regist: i16, value: *[*c]const u8) callconv(.c) [*c]const u8 {
    registerToSaveString(regist, false);
    value.* = regValueBuf();
    return aim();
}

/// One element of a real or complex matrix in the state file format: a real, or
/// the real and imaginary parts separated by a space. `element` runs row by row
/// from 0 to rows * columns - 1, and `line` holds at least 100 bytes.
pub export fn matrixElementToTypedLine(regist: i16, element: u32, line: [*c]u8) callconv(.c) void {
    const base = getRegisterDataPointer(regist) + MATRIX_HEADER_SIZE;
    if (getRegisterDataType(regist) == dtReal34Matrix) {
        _ = decQuadToString(base + element * REAL34_SIZE_IN_BYTES, line);
    } else {
        const elem = base + element * COMPLEX34_SIZE_IN_BYTES;
        _ = decQuadToString(elem, line);
        _ = strcat(line, " ");
        _ = decQuadToString(elem + REAL34_SIZE_IN_BYTES, line + strlen(line));
    }
}

/// Restores a register from a line with a type tag, a space and a value, through
/// restoreRegister. Only the types a stack register holds are taken: Real, Time,
/// Date, LonI, Stri, ShoI with a base from 2 to 16, Cplx, Rema and Cxma, with
/// their angle suffix. The line is changed. `elements` is the count of matrix
/// elements typedLineToMatrixElement still restores, 0 for a value that is not a
/// matrix. False for a type that is not taken, a matrix without elements, or a
/// value restoreRegister refused with an error.
pub export fn typedLineToRegister(regist: i16, line: [*c]u8, elements: *u32) callconv(.c) bool {
    const typeTags = "Real" ++ "Time" ++ "Date" ++ "LonI" ++ "Stri" ++ "ShoI" ++ "Cplx" ++ "Rema" ++ "Cxma";
    var value = line;
    var known = false;

    while (value[0] != ' ' and value[0] != 0) {
        value += 1;
    }
    const tagLength = @intFromPtr(value) - @intFromPtr(line);
    if (value[0] == 0 or tagLength < 4 or tagLength >= aimBuffer1.len or (tagLength > 4 and line[4] != ':')) {
        return false;
    }
    value[0] = 0;
    value += 1;
    var i: usize = 0;
    while (i < typeTags.len) : (i += 4) {
        if (strncmp(line, typeTags[i..].ptr, 4) == 0) {
            known = true;
        }
    }
    if (!known) {
        return false;
    }
    if (strncmp(line, "ShoI", 4) == 0) { // restoreRegister takes any base, so the base after '#' or the space is checked here: 2 to 16
        const hash = strchr(value, '#');
        const base = if (hash != null) hash + 1 else text.nextWord(value);
        if (text.toUint32(base) < 2 or text.toUint32(base) > 16) {
            return false;
        }
    }

    lastErrorCode = ERROR_NONE;
    const matrix = restoreRegister(regist, line, value, 0); // no Conf entry reaches it, the one the file version gates
    if (lastErrorCode != ERROR_NONE) {
        return false;
    }
    elements.* = 0;
    if (matrix) {
        const hdr: *const matrixHeader_t = abi.registerMatrixHeaderAligned(regist);
        elements.* = @as(u32, hdr.matrixRows) * hdr.matrixColumns;
        if (elements.* == 0) { // restoreRegister refused the dimensions, or the matrix is 0 by n
            return false;
        }
    }
    return true;
}

/// Restores one element of the matrix typedLineToRegister started, from a line
/// matrixElementToTypedLine wrote. The line is changed.
pub export fn typedLineToMatrixElement(regist: i16, element: u32, line: [*c]u8) callconv(.c) void {
    const base = getRegisterDataPointer(regist) + MATRIX_HEADER_SIZE;
    if (getRegisterDataType(regist) == dtReal34Matrix) {
        _ = decQuadFromString(base + element * REAL34_SIZE_IN_BYTES, line, &ctxtReal34);
    } else {
        const elem = base + element * COMPLEX34_SIZE_IN_BYTES;
        var imaginaryPart = text.skipWord(line);
        if (imaginaryPart[0] != 0) {
            imaginaryPart[0] = 0;
            imaginaryPart += 1;
            _ = decQuadFromString(elem + REAL34_SIZE_IN_BYTES, imaginaryPart, &ctxtReal34);
        } else {
            _ = decQuadFromString(elem + REAL34_SIZE_IN_BYTES, "0", &ctxtReal34);
        }
        _ = decQuadFromString(elem, line, &ctxtReal34);
    }
}

// Reads past `elements` matrix elements, exactly as restoreMatrixData reads them,
// or the file position desyncs.
fn skipMatrixElements(elements: u32, is_complex: bool) void {
    var i: u32 = 0;
    while (i < elements) : (i += 1) {
        if (dataFileMode) {
            if (is_complex) {
                readComplexToken(tmpString, @intCast(TMP_STR_LENGTH));
            } else {
                readToken(tmpString, @intCast(TMP_STR_LENGTH));
            }
        } else {
            calc_state.readLine(tmpString, @intCast(TMP_STR_LENGTH));
        }
    }
}

// ===================== statistical sums =====================
// Each statistical sum is a real_t (75-digit); statisticalSumsPointer is the
// array of them. (Unexercised by the host harness: no stats accumulated.)

pub fn statSumToString(i: u16) void {
    _ = decNumberToString(&statisticalSumsPointer.?[i], regValueBuf());
}

pub fn loadStatSum(str: [*c]const u8, i: u16) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    _ = decNumberFromString(std.mem.asBytes(&statisticalSumsPointer.?[i]), str, &ctxtReal75);
}
