// SPDX-License-Identifier: GPL-3.0-only
//
// Shared ABI types. Single source of truth for the C numeric layouts every owner
// uses (`real_t` and its siblings are defined once here, not per owner), with the
// layout pinned at comptime so a toolchain/pin change is caught here rather than
// silently corrupting decNumber during a live computation.
//
// These mirror src/c47 (decNumber.h `decNumber`, decQuad `real34_t`,
// decContext `realContext_t`). The layout is proven by the parity oracles that
// already pass against the pinned upstream C; the asserts below pin the Zig side
// of that contract. This file is hand-maintained and comptime-asserted against
// the pinned upstream headers.

const std = @import("std");
const builtin = @import("builtin");

const primitives = @import("primitives.zig");

/// defines.h C47_PATH_MAX: PATH_MAX where the target's libc headers define it,
/// MAX_PATH otherwise, and 1024 when neither does. The PC_BUILD folder strings,
/// the screen capture name and the HAL's _ioFileNameOverride are this wide, and
/// the C the testSuite and the parity lanes compile fills them to this width.
pub const C47_PATH_MAX: usize = switch (builtin.os.tag) {
    .linux => 4096, // glibc's <linux/limits.h>
    .windows => 260, // mingw's <limits.h>
    else => 1024, // <sys/syslimits.h> on macOS, and the 1024 fallback
};

// Re-exported: 178 files reach these as `abi.types.X`, and moving a declaration
// between files inside `abi/` is not a reason to touch any of them.
pub const DECNUMUNITS = primitives.DECNUMUNITS;
pub const Real = primitives.Real;
pub const Real34 = primitives.Real34;
pub const RealContext = primitives.RealContext;
pub const Complex = primitives.Complex;
pub const Complex34 = primitives.Complex34;
pub const CalcKey = primitives.CalcKey;
pub const MatrixHeader = primitives.MatrixHeader;
pub const DtConfigDescriptor = primitives.DtConfigDescriptor;
pub const StrLgIntHeader = primitives.StrLgIntHeader;
pub const NormKey = primitives.NormKey;
pub const Pcg32Random = primitives.Pcg32Random;

/// Byte-compatible opaque view of `Real` for owners that only pass it to C as a
/// handle (zero-init + &x) and never read fields. Same size/align as `Real`, so
/// it is a drop-in for the `{ bytes: [60]u8 align(4) }` owners the migration
/// task converts.
pub const RealBlob = extern struct { bytes: [60]u8 align(4) };

/// A real with room for 159 digits: upstream's anonymous union of a `real_t` and
/// `REAL_SIZE_IN_BYTES(159)` bytes of storage (cplx159_t, typeDefinitions.h). The
/// decNumber routines take the `real_t` and write as many units past its lsu as
/// the context's digits need, which the storage holds.
pub const Real159 = extern union {
    real: Real,
    storage: [116 / 4]u32,

    pub fn ptr(self: *Real159) *Real {
        return &self.real;
    }
    pub fn constPtr(self: *const Real159) *const Real {
        return &self.real;
    }
};

/// cplx159_t: two back-to-back `Real159`, the 159-digit complex the SLVC, SLVQ
/// and EIGEN 159-digit paths work in. Each part is viewed as a `real_t` through
/// `Real159.ptr`, as upstream's anonymous union of `real_t` and its storage does.
pub const Complex159 = extern struct {
    Real: Real159,
    Imag: Real159,
};

/// A complex pair with lower-case r/i fields (cmplxPair), distinct from Complex's
/// {Real, Imag} spelling used by the solver/addons owners.
pub const CmplxPair = extern struct { r: Real, i: Real };

/// toPolar.h `rectToPolarCache_t`: the caller-owned single slot behind
/// `realRectangularToPolarCached`. The display owner creates one per rendering
/// pass and the transform owner reads and writes it, so the layout crosses the
/// C ABI and lives here rather than in either owner.
pub const RectToPolarCache = extern struct {
    valid: bool,
    digits: i32,
    round: i32,
    real: Real,
    imag: Real,
    mag: Real,
    theta: Real,
};

/// Subroutine-level header (run-time stack frame).
pub const SubroutineLevelHeader = extern struct {
    returnProgramNumber: i16,
    returnLocalStep: u16,
    numberOfLocalFlags: u8,
    numberOfLocalRegisters: u8,
    subroutineLevel: u16,
    ptrToNextLevel: u16,
    ptrToPreviousLevel: u16,
};

/// Soft-menu descriptor (softmenu_t): item indices + pointer to the key list.
pub const Softmenu = extern struct {
    menuItem: i16,
    numItems: i16,
    softkeyItem: [*c]const i16,
};

/// Catalog item descriptor (item.h item_t).
pub const Item = extern struct {
    func: ?*const fn (u16) callconv(.c) void,
    param: u16,
    itemCatalogName: [16]u8,
    itemSoftmenuName: [16]u8,
    tamMinMax: u16,
    status: u16,
};

/// Register-header bitfield (registerHeader_t named struct, typeDefinitions.h):
/// the 32-bit descriptor decoded into its C fields.
pub const RegisterHeaderBits = packed struct(u32) {
    pointerToRegisterData: u16,
    dataType: u4,
    tag: u9,
    readOnly: u1,
    notUsed: u2,
};

/// Register header (registerHeader_t, typeDefinitions.h): a C union of the raw
/// 32-bit `descriptor` and the decoded `bits`. Opaque owners read `.descriptor`;
/// owners that need the fields read `.bits.pointerToRegisterData` etc.
pub const RegisterHeader = extern union {
    descriptor: u32,
    bits: RegisterHeaderBits,
};

/// Named-variable header (namedVariableHeader_t).
pub const NamedVariableHeader = extern struct {
    header: RegisterHeader,
    variableName: [16]u8,
};

/// Reserved-variable header (reservedVariableHeader_t).
pub const ReservedVariableHeader = extern struct {
    header: RegisterHeader,
    reservedVariableName: [8]u8,
};

/// Soft-menu stack entry (softmenuStack_t, typeDefinitions.h): 8 bytes, align 2.
/// The C ground truth is {softmenuId, firstItem, userMenuId, calcMode}; an
/// earlier stale fork ({softmenuJumpToItem, softmenuUserSize, softmenuScrollDelta})
/// only ever zero-inited the storage, so this reconciles to the pinned-C names.
pub const SoftmenuStack = extern struct {
    softmenuId: i16,
    firstItem: i16,
    userMenuId: i16,
    calcMode: u8,
};

/// User-menu item (userMenuItem_t).
pub const UserMenuItem = extern struct {
    item: i16,
    unused: i16,
    argumentName: [16]u8,
};

/// User menu (userMenu_t): name + 18 items.
pub const UserMenu = extern struct {
    menuName: [16]u8,
    menuItem: [18]UserMenuItem,
};

/// TAM-mode state (tamState_t, typeDefinitions.h): 28 bytes, align 2. The C
/// bool_t members are `bool` (1 byte); the owners that had forked these to `u8`
/// (int-style `!= 0` / `= 1`) are converted to bool idiom at their access sites.
pub const TamState = extern struct {
    mode: u16,
    function: i16,
    alpha: bool,
    currentOperation: i16,
    dot: bool,
    colon: bool,
    indirect: bool,
    digitsSoFar: i16,
    value0: i16,
    value: i16,
    min: i16,
    max: i16,
    key: i16,
    keyAlpha: bool,
    keyDot: bool,
    keyIndirect: bool,
    keyInputFinished: bool,
};

/// Real34 matrix (real34Matrix_t, typeDefinitions.h): {matrixHeader_t header;
/// real34_t *matrixElements}. The element pointer is a nullable multi-item
/// pointer (owners index it and null-check it); this is the idiomatic spelling of
/// the C `real34_t *` and lets the [*c] forks drop their C-pointer.
pub const Real34Matrix = extern struct {
    header: MatrixHeader,
    matrixElements: ?[*]Real34,
};

/// Complex34 matrix (complex34Matrix_t): {matrixHeader_t header;
/// complex34_t *matrixElements}.
pub const Complex34Matrix = extern struct {
    header: MatrixHeader,
    matrixElements: ?[*]Complex34,
};

/// Any-matrix union (any34Matrix_t, typeDefinitions.h): overlays the shared
/// header with the real and complex matrix views.
pub const Any34Matrix = extern union {
    header: MatrixHeader,
    realMatrix: Real34Matrix,
    complexMatrix: Complex34Matrix,
};

/// Width GCC gives a small C enum on this target. The ARM EABI mandates
/// -fshort-enums, so `enum { ... }` with few values is one byte on the DM42 and
/// DMCP5 firmware, while the host toolchain gives it int. An extern struct with
/// enum-typed fields therefore has a different size on the two sides, and
/// hard-coding either one is wrong for the other: c_int makes printerState_t 16
/// bytes on firmware where C makes it 8, and u8 would corrupt the layout the
/// host parity oracles compare against real C.
pub const CEnum = primitives.CEnum;

/// Printer state (printerState_t, typeDefinitions.h). The C
/// print_modes_t/printerModel_t are enums, so this is 16 bytes align 4 on the
/// host and 8 bytes align 2 on ARM -- see CEnum. The owners had forked the enum
/// fields between c_int/u32/enum-alias and the bool fields between bool/u8 --
/// all byte-identical, reconciled to the C-faithful shape.
pub const PrinterState = extern struct {
    print_on: bool,
    trace_done: bool,
    print_blank_line: u8,
    print_mode: CEnum,
    printer_model: CEnum,
    delay: u16,
};

/// Dynamic soft-menu descriptor (dynamicSoftmenu_t): item counts + content ptr.
pub const DynamicSoftmenu = extern struct {
    menuItem: i16,
    numItems: i16,
    menuContent: [*c]u8,
};

/// Formula header (formulaHeader_t): data pointer + block size.
pub const FormulaHeader = extern struct {
    pointerToFormulaData: u16,
    sizeInBlocks: u8,
    unused: u8,
};

/// Font glyph (glyph_t, typeDefinitions.h): 24 bytes, align 8. The `_pad:[8]u8`
/// owner is an opaque view over the rank1/rank2 (+trailing pad) bytes.
pub const Glyph = extern struct {
    charCode: u16,
    colsBeforeGlyph: u8,
    colsGlyph: u8,
    colsAfterGlyph: u8,
    rowsAboveGlyph: u8,
    rowsGlyph: u8,
    rowsBelowGlyph: u8,
    rank1: i16,
    rank2: i16,
    data: [*c]u8,
};

/// Font description (font_t, typeDefinitions.h): id + count + flexible glyph
/// array (the `id:u16` owner is a misspelling of the C `int8_t id`).
pub const Font = extern struct {
    id: i8,
    numberOfGlyphs: u16,
    glyphs: [0]Glyph,
    /// glyphs[] begins at offset 8 (the [0]Glyph align-8 field). Single-source
    /// accessor so every owner's font_t == abi.Font.
    pub fn glyphsPtr(self: *const Font) [*]const Glyph {
        return &self.glyphs;
    }
};

/// Programmable-menu descriptor (programmableMenu_t): 332 bytes, align 2.
pub const ProgrammableMenu = extern struct {
    itemName: [18][16]u8,
    itemParam: [21]u16,
    unused: u16,
};

/// Subroutine-levels header (subroutineLevels_t, typeDefinitions.h): 4 bytes.
pub const SubroutineLevels = extern struct {
    numberOfSubroutineLevels: u16,
    ptrToSubroutineLevel0Header: u16,
};

/// Free-memory region (freeMemoryRegion_t): block address + size, 4 bytes.
pub const FreeMemoryRegion = extern struct {
    blockAddress: u16,
    sizeInBlocks: u16,
};

/// Broken-down calendar time: libc's `struct tm`. A pointer to one of these is
/// handed to libc `strftime`, which is free to read any member its own ABI
/// declares -- `%z`, `%Z`, `%c` and `%s` read the two members after the nine
/// ints -- so the storage has to be the full struct and not just the nine.
///
/// `tm_gmtoff` / `tm_zone` are what glibc, musl and the BSDs (macOS included)
/// declare there, and this layout reproduces theirs exactly on both LP64 and
/// ILP32. The Windows CRT stops after `isdst`; there the two trailing members
/// are simply never read, and an object larger than the callee's declaration is
/// safe in a way that a smaller one is not. `c_long` is the correct width here
/// precisely because this is a real libc ABI boundary.
pub const Tm = extern struct {
    sec: c_int,
    min: c_int,
    hour: c_int,
    mday: c_int,
    mon: c_int,
    year: c_int,
    wday: c_int,
    yday: c_int,
    isdst: c_int,
    gmtoff: c_long = 0,
    zone: ?[*:0]const u8 = null,
};

/// Confirmation temporary-info entry (confirmationTI_t).
pub const ConfirmationTI = extern struct {
    item: i16,
    string: [30]u8,
};

/// Function-in-MIM descriptor (fInMim_t).
pub const FInMim = extern struct {
    itemNr: u16,
};

/// Martel-printer glyph (glyphMartelPrinter_t): char + 48-byte bitmap.
pub const GlyphMartelPrinter = extern struct {
    charCode: u16,
    data: [48]u8,
};

/// Printer glyph (glyphPrinter_t): char + 5-byte bitmap.
pub const GlyphPrinter = extern struct {
    charCode: u16,
    data: [5]u8,
};

/// Short date (dt_t): year/month/day.
pub const DateShort = extern struct {
    year: u16,
    month: u8,
    day: u8,
};

/// Short time (tm_t): hour/min/sec/csec + day-of-week.
pub const TimeShort = extern struct {
    hour: u8,
    min: u8,
    sec: u8,
    csec: u8,
    dow: u8,
};

/// Program-label entry (labelList_t, typeDefinitions.h): id/step + two C byte
/// pointers into program memory (indexed and pointer-arithmetic'd, so [*c]).
pub const LabelList = extern struct {
    program: i16,
    step: i32,
    labelPointer: [*c]u8,
    instructionPointer: [*c]u8,
};

/// One running FOR structure (forLoop_t, typeDefinitions.h). The loop's end value
/// and increment are not here: they live in the two local registers
/// localRegisterBase names, so they carry any type a counter may be. A
/// localStepNumber of 0, which no program step has, marks the row free. Four
/// uint16 and two uint8 pack to 10 bytes on every target, which is the layout
/// backup.cfg's forLoopTable block is written with.
pub const ForLoop = extern struct {
    counterRegister: u16,
    localStepNumber: u16,
    localRegisterBase: u16,
    programNumber: u16,
    stepDescends: u8,
    subroutineLevel: u8,
};

/// Program entry (programList_t, typeDefinitions.h): begin step + instruction ptr.
pub const ProgramList = extern struct {
    step: i32,
    instructionPointer: [*c]u8,
};

/// GMP limb: pointer-width on every z47 target (usize, NOT c_ulong which is
/// 32-bit on Win64 -- see core/numeric/command_wrappers/runtime.zig).
pub const MpLimb = usize;

/// GMP mpz_t element (mpz_struct, gmp.h __mpz_struct): {_mp_alloc, _mp_size,
/// _mp_d}. Field names carry the GMP underscore prefix and _mp_d is the limb
/// pointer owners index directly; [*c] is the faithful GMP ABI spelling.
pub const Mpz = extern struct {
    _mp_alloc: c_int,
    _mp_size: c_int,
    _mp_d: [*c]MpLimb,
};

/// Register snapshot (snap_t, registerValueConversions.h): the value, type and
/// tag of one register, for code that has to put it back the way it found it.
/// The four types whose value fits the fields below are held there; a string, a
/// date, a matrix of either kind and a configuration are held in `mem` as a copy
/// of the register's own blocks, `blocks` wide.
///
/// The two real34 slots carry the alignment the ABI binding cannot: real34_t is
/// decQuad, a union of byte, short and word arrays. decQuad.h adds `uint64_t
/// longs[2]` only under DECUSE64, which decNumber's own sources define and the
/// c47 sources that declare snap_t do not, so there it aligns to 4. Real34 is a
/// byte array with alignment 1, which would pack r@1. The abi-layout oracle
/// compares every field offset with snap_t's.
pub const RegisterSnapshot = extern struct {
    t: u8 = 0,
    r: Real34 align(4) = undefined,
    i: Real34 align(4) = undefined,
    li: Mpz = undefined,
    siVal: u64 = 0,
    siBase: u32 = 0,
    tag: u32 = 0,
    mem: ?*anyopaque = null, // the block copy, null when the value is held in the fields above
    blocks: u16 = 0, // its size, 0 when there is none
};

/// Item-name alias (nameAlias_t): item id + display name.
pub const NameAlias = extern struct {
    item: u16,
    name: [16]u8,
};

/// Summation-register name (summationRegisterName_t): 16-byte name.
pub const SummationRegisterName = extern struct {
    name: [16]u8,
};

/// Reserved-variable descriptor string (reservedVariableDescStr_t): 28 bytes.
pub const ReservedVariableDescStr = extern struct {
    Desc: [28]u8,
};

/// Lettered-flag display entry (letteredFlagDisplay_t): 4-char text + position.
pub const LetteredFlagDisplay = extern struct {
    txt: [4]u8,
    position: u32,
};

/// Upper/lower case pair (upperLower_t): two 3-byte UTF-8 glyphs.
pub const UpperLower = extern struct {
    upper: [3]u8,
    lower: [3]u8,
};

/// GTK keyboard geometry (calcKeyboard_t): key rectangles + widget handles. The
/// C `keyImage` members are `GtkWidget *`; modelled as opaque pointers so this
/// shared ABI layer stays GTK-free while keeping the exact pointer layout.
pub const CalcKeyboard = extern struct {
    x: c_int,
    y: c_int,
    width: [4]c_int,
    height: [4]c_int,
    keyImage: [4]?*anyopaque,
};

/// Local-flags word (localFlags_t): the C typedef is a bare `uint32_t`.
pub const LocalFlags = u32;

/// Typed constant-blob accessors (L1), reached as `abi.constants.const1on2()`.
pub const constants = @import("constants.zig");

/// The unit algebra's layouts, parameters and items.
pub const units = @import("units.zig");

/// Typed C-runtime wrappers (L1), reached as `abi.runtime.add(&a, &b, &r)`.
pub const runtime = @import("runtime.zig");

/// The host-callback boundary (`core/host` port): the headless core signals the
/// interactive shell through this installable hook table, reached as
/// `abi.host.exitKeyWaiting()`, with no engine->shell link dependency.
pub const host = @import("host.zig");

// decNumber bit flags (realType.h), shared by the owners that inspect `Real.bits`.
pub const DECNEG: u8 = 0x80;
pub const DECINF: u8 = 0x40;
pub const DECNAN: u8 = 0x20;
pub const DECSNAN: u8 = 0x10;
pub const DECSPECIAL: u8 = DECINF | DECNAN | DECSNAN;

// realType.c's value helpers. Upstream defines each once rather than expanding a
// macro at every use, and every owner aliases these rather than keeping a copy.

/// realIsZero: a finite zero of either sign.
pub fn realIsZero(r: *const Real) bool {
    return r.lsu[0] == 0 and r.digits == 1 and (r.bits & DECSPECIAL) == 0;
}

/// realParity_t (typeDefinitions.h): what realGetParity reports. An infinity is an
/// integer to realIsAnInteger, and neither odd nor even.
pub const RealParity = enum(CEnum) {
    none = 0, // NaN or a value that is not an integer
    odd = 1,
    even = 2,
    infinite = 3, // infinity of either sign
};

/// realGetParity (comparisonReals.c). The coefficient keeps three digits a unit,
/// the lowest unit first, and the units digit is at position -exponent; the
/// digits below it are zero for an integer. The coefficient is read through a
/// pointer because a working real holds more units than `Real` declares.
pub fn realGetParity(x: *const Real) RealParity {
    const digits_per_unit = 3; // DECDPUN

    if ((x.bits & (DECNAN | DECSNAN)) != 0) return .none;
    if ((x.bits & DECINF) != 0) return .infinite;
    if (x.exponent > 0) return .even;

    const lsu: [*]const u16 = &x.lsu;
    const below: u32 = @abs(x.exponent);
    if (below >= @abs(x.digits)) {
        return if (realIsZero(x)) .even else .none;
    }
    for (lsu[0 .. below / digits_per_unit]) |unit| {
        if (unit != 0) return .none;
    }
    var unit = lsu[below / digits_per_unit];
    for (0..below % digits_per_unit) |_| {
        if (unit % 10 != 0) return .none;
        unit /= 10;
    }
    return if ((unit & 1) != 0) .odd else .even;
}

/// realIsAnInteger (comparisonReals.h): true for an infinity as well.
pub fn realIsAnInteger(x: *const Real) bool {
    return realGetParity(x) != .none;
}

/// real34IsSpecial: `!decQuadIsFinite`, which is decNumber's DFISSPECIAL test of
/// the combination field, true for an infinity and for either NaN.
pub fn real34IsSpecial(r: *const Real34) bool {
    return (r.bytes[15] & 0x78) == 0x78;
}

/// real34SetNegativeSign: decQuadCopyAbs then decQuadCopyNegate, which leaves the
/// sign bit set and every other bit as it was.
pub fn real34SetNegativeSign(r: *Real34) void {
    r.bytes[15] |= 0x80;
}

/// complex34Copy (copyComplex34): the real part, then the imaginary part.
pub fn complex34Copy(source: *const Complex34, destination: *Complex34) void {
    destination.* = source.*;
}

comptime {
    // Pin the Zig layout of the C-shared types. A mismatch here is a build error,
    // not a silent runtime reinterpretation.
    std.debug.assert(@offsetOf(Real, "digits") == 0);
    std.debug.assert(@offsetOf(Real, "exponent") == 4);
    std.debug.assert(@offsetOf(Real, "bits") == 8);
    std.debug.assert(@offsetOf(Real, "lsu") == 10);
    std.debug.assert(@sizeOf(Real) == 60);
    std.debug.assert(@sizeOf(Real159) == 116);
    std.debug.assert(@sizeOf(Real34) == 16);
    std.debug.assert(@sizeOf(Complex) == 2 * @sizeOf(Real));
    std.debug.assert(@sizeOf(Complex159) == 2 * @sizeOf(Real159));
    std.debug.assert(@offsetOf(Complex159, "Imag") == @sizeOf(Real159));
    std.debug.assert(@sizeOf(Complex34) == 32);
    std.debug.assert(@sizeOf(SubroutineLevelHeader) == 12);
    std.debug.assert(@sizeOf(CalcKey) == 18);
    std.debug.assert(@offsetOf(Softmenu, "numItems") == 2);
    std.debug.assert(@sizeOf(SoftmenuStack) == 8);
    std.debug.assert(@alignOf(SoftmenuStack) == 2);
    std.debug.assert(@offsetOf(SoftmenuStack, "firstItem") == 2);
    std.debug.assert(@offsetOf(SoftmenuStack, "userMenuId") == 4);
    std.debug.assert(@offsetOf(SoftmenuStack, "calcMode") == 6);
    std.debug.assert(@sizeOf(TamState) == 28);
    std.debug.assert(@alignOf(TamState) == 2);
    std.debug.assert(@offsetOf(TamState, "alpha") == 4);
    std.debug.assert(@offsetOf(TamState, "digitsSoFar") == 12);
    std.debug.assert(@offsetOf(TamState, "keyInputFinished") == 27);
    std.debug.assert(@sizeOf(Pcg32Random) == 16);
    std.debug.assert(@offsetOf(Pcg32Random, "inc") == 8);
    std.debug.assert(@sizeOf(RegisterHeader) == 4);
    std.debug.assert(@alignOf(RegisterHeader) == 4);
    std.debug.assert(@bitOffsetOf(RegisterHeaderBits, "dataType") == 16);
    std.debug.assert(@bitOffsetOf(RegisterHeaderBits, "tag") == 20);
    std.debug.assert(@bitOffsetOf(RegisterHeaderBits, "readOnly") == 29);
    // printerState_t's two enum fields follow the target's C enum width, so the
    // whole struct has two shapes. Assert both exactly rather than relaxing to
    // the loosest one -- this block is the seam that catches a forked layout.
    if (CEnum == u8) {
        // ARM EABI (-fshort-enums): 1+1+1+1+1, pad to the uint16's alignment.
        std.debug.assert(@sizeOf(PrinterState) == 8);
        std.debug.assert(@alignOf(PrinterState) == 2);
        std.debug.assert(@offsetOf(PrinterState, "print_mode") == 3);
        std.debug.assert(@offsetOf(PrinterState, "printer_model") == 4);
        std.debug.assert(@offsetOf(PrinterState, "delay") == 6);
    } else {
        std.debug.assert(@sizeOf(PrinterState) == 16);
        std.debug.assert(@alignOf(PrinterState) == 4);
        std.debug.assert(@offsetOf(PrinterState, "print_mode") == 4);
        std.debug.assert(@offsetOf(PrinterState, "printer_model") == 8);
        std.debug.assert(@offsetOf(PrinterState, "delay") == 12);
    }
    std.debug.assert(@sizeOf(ForLoop) == 10);
    std.debug.assert(@alignOf(ForLoop) == 2);
    std.debug.assert(@offsetOf(ForLoop, "stepDescends") == 8);
    std.debug.assert(@sizeOf(MatrixHeader) == 4);
    std.debug.assert(@bitOffsetOf(MatrixHeader, "matrixColumns") == 12);
    std.debug.assert(@bitOffsetOf(MatrixHeader, "mtag") == 24);
}

// Colocated hermetic tests -- run by `zig build idiom-test`.
// These assert the ABI contract the C parity oracle cannot express directly.
const testing = std.testing;

test "Real matches the C decNumber ABI (size/offsets)" {
    try testing.expectEqual(@as(usize, 60), @sizeOf(Real));
    try testing.expectEqual(@as(usize, 4), @alignOf(Real));
    try testing.expectEqual(@as(usize, 0), @offsetOf(Real, "digits"));
    try testing.expectEqual(@as(usize, 10), @offsetOf(Real, "lsu"));
}

test "Complex is two back-to-back Reals" {
    try testing.expectEqual(@sizeOf(Real), @offsetOf(Complex, "Imag"));
    try testing.expectEqual(2 * @sizeOf(Real), @sizeOf(Complex));
}

test "RealBlob is a drop-in for Real (same size and align)" {
    try testing.expectEqual(@sizeOf(Real), @sizeOf(RealBlob));
    try testing.expectEqual(@alignOf(Real), @alignOf(RealBlob));
}

/// A finite real of `coefficient` 10^`exponent`, for the parity tests.
fn testReal(coefficient: u32, exponent: i32) Real {
    var r: Real = .{ .digits = 1, .exponent = exponent, .bits = 0, .lsu = @splat(0) };
    var rest = coefficient;
    var index: usize = 0;
    while (rest != 0) : (index += 1) {
        r.lsu[index] = @intCast(rest % 1000);
        rest /= 1000;
    }
    var digits: i32 = 0;
    rest = coefficient;
    while (rest != 0) : (rest /= 10) digits += 1;
    if (digits != 0) r.digits = digits;
    return r;
}

test "realGetParity reads the units digit and the digits below it" {
    try testing.expectEqual(RealParity.even, realGetParity(&testReal(0, 0)));
    try testing.expectEqual(RealParity.even, realGetParity(&testReal(0, -5)));
    try testing.expectEqual(RealParity.odd, realGetParity(&testReal(7, 0)));
    try testing.expectEqual(RealParity.even, realGetParity(&testReal(7, 1)));
    try testing.expectEqual(RealParity.none, realGetParity(&testReal(7, -1)));
    try testing.expectEqual(RealParity.odd, realGetParity(&testReal(1230000, -4)));
    try testing.expectEqual(RealParity.even, realGetParity(&testReal(1240000, -4)));
    try testing.expectEqual(RealParity.none, realGetParity(&testReal(1230010, -4)));
    try testing.expectEqual(RealParity.none, realGetParity(&testReal(1231000, -4)));
}

test "realGetParity keeps the special values apart" {
    var r = testReal(0, 0);
    r.bits = DECINF | DECNEG;
    try testing.expectEqual(RealParity.infinite, realGetParity(&r));
    try testing.expect(realIsAnInteger(&r));
    r.bits = DECNAN;
    try testing.expectEqual(RealParity.none, realGetParity(&r));
    try testing.expect(!realIsAnInteger(&r));
}

test "decNumber special-flag mask is INF|NAN|SNAN" {
    try testing.expectEqual(@as(u8, DECINF | DECNAN | DECSNAN), DECSPECIAL);
}

// ===========================================================================
// Typed register-data accessors: the extern binding of
// getRegisterDataPointer lives in the approved boundary file abi/registers.zig
// so this pure-layout file stays extern-free (check-zig-c-boundaries); the
// accessors are re-exported here so owners reach them as abi.registerReal34(...).
pub const registers = @import("registers.zig");
pub const registerReal34 = registers.registerReal34;
pub const registerImag34 = registers.registerImag34;
pub const registerComplex34 = registers.registerComplex34;
pub const registerShortInteger = registers.registerShortInteger;
pub const registerUnitBlob = registers.registerUnitBlob;
pub const registerString = registers.registerString;
pub const registerBytes = registers.registerBytes;
pub const registerConfig = registers.registerConfig;
pub const registerMatrixHeader = registers.registerMatrixHeader;
pub const registerReal34Aligned = registers.registerReal34Aligned;
pub const registerImag34Aligned = registers.registerImag34Aligned;
pub const registerComplex34Aligned = registers.registerComplex34Aligned;
pub const registerMatrixHeaderAligned = registers.registerMatrixHeaderAligned;
pub const registerShortIntegerAligned = registers.registerShortIntegerAligned;
pub const registerReal34MatrixElements = registers.registerReal34MatrixElements;
pub const registerComplex34MatrixElements = registers.registerComplex34MatrixElements;
pub const registerMatrixElements = registers.registerMatrixElements;
pub const allocC47BlocksAs = registers.allocC47BlocksAs;
pub const allocC47BlocksFor = registers.allocC47BlocksFor;
pub const allocWorkBlock = registers.allocWorkBlock;
pub const freeWorkBlock = registers.freeWorkBlock;
pub const matrixRealElems = registers.matrixRealElems;
pub const matrixConstRealElems = registers.matrixConstRealElems;
pub const matrixComplexElems = registers.matrixComplexElems;
pub const matrixConstComplexElems = registers.matrixConstComplexElems;
pub const matrixHasElements = registers.matrixHasElements;

/// Format `args` into `buf` with a trailing NUL, like C `sprintf`/`snprintf`.
/// `buf` must fit the output (proven per call site by the format-equivalence
/// oracle over a bounded scratch buffer), matching the C sprintf "caller
/// guarantees the size" contract.
pub fn fmtBufZ(buf: []u8, comptime fmt: []const u8, args: anytype) void {
    _ = std.mem.printSentinel(buf, fmt, args, 0) catch unreachable;
}

/// Like fmtBufZ but for a raw C `[*c]u8` destination whose backing size is not
/// known at the call site (a caller-provided display/scratch buffer, or a moving
/// write pointer like the save-file writer). Formats into a local staging buffer
/// and copies exactly content+NUL to `dst` -- byte-identical to what
/// `sprintf(dst, fmt, args)` would write, so it honours the same "caller
/// guarantees the buffer is big enough" contract as the C it replaces. The 512B
/// stage covers every display/label/save-line these sites produce (asserted).
pub fn fmtCStr(dst: [*c]u8, comptime fmt: []const u8, args: anytype) void {
    var stage: [512]u8 = undefined;
    const s = std.mem.print(&stage, fmt, args) catch unreachable;
    @memcpy(dst[0..s.len], s);
    dst[s.len] = 0;
}

/// Like fmtCStr but returns the number of bytes written (excluding the NUL),
/// matching C `sprintf`'s return value -- for a moving write pointer that the
/// caller advances by the length (e.g. the clipboard/CSV stream writers).
pub fn fmtCStrN(dst: [*c]u8, comptime fmt: []const u8, args: anytype) usize {
    var stage: [512]u8 = undefined;
    const s = std.mem.print(&stage, fmt, args) catch unreachable;
    @memcpy(dst[0..s.len], s);
    dst[s.len] = 0;
    return s.len;
}

// ---------------------------------------------------------------------------
// Byte-exact C `%.<precision>e` float formatter. Lives in a
// std-only, extern-free sibling so the format oracle can import and prove the
// EXACT shipping code byte-identical to libc `%.Pe`. See abi/float_format.zig.
const float_format = @import("float_format.zig");
pub const fmtExpBuf = float_format.fmtExpBuf;
pub const fmtFixedBuf = float_format.fmtFixedBuf;
pub const fmtGBuf = float_format.fmtGBuf;

// C `%0<N>d` for a signed value, proven against libc by the format oracle. See
// abi/c_int_format.zig.
const c_int_format = @import("c_int_format.zig");
pub const cZeroPadded = c_int_format.cZeroPadded;

// Shared std-only pure integer primitives (gcd, isqrt, mod-exp, ...). Reachable
// as `abi.int_math.*` from any owner; unit-tested under `zig build test:unit`.
pub const int_math = @import("int_math.zig");

// The bounds config.c applies to a short-integer base or a week rule day that a
// file, a register or a program step supplies. Reachable as `abi.config_bounds.*`.
pub const config_bounds = @import("config_bounds.zig");

// Shared std-only byte<->allocation-block arithmetic (round bytes up to whole
// 4-byte blocks / multiply back). Reachable as `abi.block_math.*`; state memory
// owners and frontier PC-memory owners delegate here.
pub const block_math = @import("block_math.zig");

// The panic namespace the load-path object ROOTS install, so that raising
// runtime safety over an untrusted parse is affordable on the firmware. Install
// as `pub const panic = abi.trap_panic.namespace;` and only in a root source
// file -- `std.lang` reads `root.panic` and ignores it anywhere else.
pub const trap_panic = @import("trap_panic.zig");

/// TO_QSPI (defines.h) for code: where an owner places its functions and its
/// constants that hold no pointers. A DM42 image executes them from QSPI.
pub fn codeSection(comptime qspi: bool) []const u8 {
    if (qspi) return ".qspi_data";
    return if (@import("builtin").target.ofmt == .macho) "__TEXT,__text" else ".text";
}

/// TO_QSPI for constant tables that hold pointers. LLVM emits such a table as
/// data with relocations, in a writable section: named `.text` or `.rodata` on
/// a hosted target, it made that whole output section writable, and `.text`
/// writable and executable. Hosted targets get the section each object format makes
/// read-only once relocations are applied; firmware links `.rodata` into flash.
pub fn codeDataSection(comptime qspi: bool) []const u8 {
    if (qspi) return ".qspi_data";
    return switch (@import("builtin").target.ofmt) {
        .macho => "__DATA_CONST,__const",
        .coff => ".rdata",
        else => if (@import("builtin").target.os.tag == .freestanding) ".rodata" else ".data.rel.ro",
    };
}

// Shared std-only header-line match / integer parse, used by BOTH file families
// (`core/persist` and `core/program`). Reachable as `abi.line_parse.*`. One
// implementation on purpose: the per-family copies it replaced drifted apart.
pub const line_parse = @import("line_parse.zig");

// Shared std-only WP34S short-integer *mode* arithmetic (value/overflow decisions
// under unsigned / 1's- / 2's-complement / sign-magnitude). Reachable as
// `abi.shortint_arith.*`; frontier_integers delegates its WP34S_int* cores here.
pub const shortint_arith = @import("shortint_arith.zig");

// Shared std-only WP34S/C47 double->string display formatting (the calculator's
// fixed-15-digit sci form + sign/separator normalization). Reachable as
// `abi.sci_format.*`; the register-value converters delegate their buffer work here.
pub const sci_format = @import("sci_format.zig");

// Shared std-only glyph char-code helpers (1-or-2-byte decode, super/subscript/
// struck folding for CMP_NAME ordering, compareChar lead difference). Reachable as
// `abi.glyph_code.*`; frontier_sort delegates its compareChar/compareString cores.
pub const glyph_code = @import("glyph_code.zig");

// Shared std-only complex-number text normalization ("(3-i4)"/"+3+i4"/"i4"/stock
// "re im" -> stock "re im"). Reachable as `abi.complex_text.*`; the state restore
// codec delegates standardiseComplex here.
pub const complex_text = @import("complex_text.zig");

// Shared std-only PCG32 generator kernels (state advance, output permutation,
// bounded rejection sampling). Reachable as `abi.pcg32.*`; the math random owner
// threads its global rng state through these and keeps the real_t producer.
pub const pcg32 = @import("pcg32.zig");

// Shared std-only C47 glyph-string navigation + UTF-8 codec (glyph count/next/prev/
// last, numeric-template validation, code-point<->UTF-8). Reachable as
// `abi.c47_string.*`; frontier_char_string delegates its stringFuncs primitives here.
pub const c47_string = @import("c47_string.zig");

// Shared std-only register tag arithmetic: the angle, Polar and expFixed fields
// of registerHeader_t.tag and the registers.h macros over them. Reachable as
// `abi.register_tag.*`; every owner that expands one of those macros reads and
// writes the tag through these.
pub const register_tag = @import("register_tag.zig");

/// Byte-exact C `%.<precision>e` written to a raw C pointer + trailing NUL, like
/// `sprintf(dst, "%.Pe", value)`. The [*c] dest wrappers live here (beside
/// fmtCStr) so float_format.zig stays extern- and [*c]-free for the oracle.
pub fn fmtExpC(dst: [*c]u8, precision: usize, value: f64) void {
    var stage: [512]u8 = undefined;
    const s = float_format.fmtExpBuf(&stage, precision, value);
    @memcpy(dst[0..s.len], s);
    dst[s.len] = 0;
}

/// Byte-exact C `%<width>.<P>g/G` written to a raw C pointer + trailing NUL.
pub fn fmtGC(dst: [*c]u8, width: usize, precision: usize, upper: bool, value: f64) void {
    var stage: [512]u8 = undefined;
    const s = float_format.fmtGBuf(&stage, width, precision, upper, value);
    @memcpy(dst[0..s.len], s);
    dst[s.len] = 0;
}
