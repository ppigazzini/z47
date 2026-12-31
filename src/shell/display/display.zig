const std = @import("std");
// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/display.c: the number/value -> display-string formatter
// and the SHOW renderer. Faithful, line-by-line port of every public function
// except the fnDisplayFormat* setters (see the note beside their omission below):
// exponent/sup/sub number formatting,
// real34/complex34/angle34 -> display string (FIX/SCI/ENG/ALL/SIG/UN modes with
// IRFRAC fraction substitution and digit grouping), fraction / short-integer /
// long-integer / date / time / matrix / vector -> display string, the
// _numerator/_denominator/strPrepend helpers, mimShowElement, fnC47Show
// (the multi-font SHOW page builder), and _view/fnView/fnAview/fnPrompt.
//
// Notes on the build matrix (defines.h):
//   * OPTION_SHOW is defined for every z47 build target (sim, DMCP packages 1-4,
//     DMCP5); the only #undef sits in the legacy single-file no-QSPI old_hw block
//     z47 never builds. So the `#if defined(OPTION_SHOW)` block (RegName,
//     SHOW_reset, printXSHOW, dispM and the full fnC47Show body) is LIVE on every
//     target and is ported unconditionally; the `#else` fallback
//     `fnView(REGISTER_X)` is dead and omitted.
//   * OPTION_IR_PRINTING gates printViewAview / printInputPrompt (print.c). It is
//     ON for host (sim/test) and DMCP5, and set per DM42 package. The frontier
//     object is built once per (target, options); ir_printing is a build option
//     wired per package, and the calls are guarded `if (comptime ir_printing)`.
//     When off those symbols do not exist, so they must not be referenced.
//   * OPTION_VECTOR gates the 2D/3D-vector special-case in
//     real34MatrixToDisplayString. ON for host and DMCP5, OFF for DMCP pkg 1/2/4.
//     Gated `if (comptime option_vector)`; the vector helpers/STD glyphs are only
//     referenced under that guard.
//   * EXTRA_INFO_ON_CALC_ERROR: the moreInfoOnError console hints are 1 on host,
//     0 on DMCP/testSuite; gated on the extra_info build option like the siblings.
//   * PC_BUILD_TELLTALE undef, VERBOSE_SCREEN/MONITOR_*
//     undef, DEBUGUNDO undef, SIG_VARIABLE_JUMP undef: those branches are dead and
//     omitted (the #else / non-defined arm is ported).
//
// Decimal infrastructure mirrors the sibling bufferize owner exactly: const_* /
// const34_* / const39_* are NOT symbols -- they are constantPointers.h macros over
// the shared `constants` blob, bound by byte offset; real34*/real* operations are
// decQuad*/decNumber*/byte-sign inline wrappers; longInteger_t is mpz via __gmpz_*.
// The grouping / SEPARATOR_* / RADIX34_MARK_STRING / Rx / COMPLEX_UNIT /
// PRODUCT_SIGN runtime macros are reproduced inline.
//
// font tables (standardFont/numericFont/tinyFont) are real extern const structs,
// taken by &name. No DMCP ROM screen calls live in display.c (the lcd_*/showString
// drawing is delegated to screen.c externs), so there are no ROM trampolines or
// limb-size (OS32/OS64) splits in this file. display.c is reached by the testSuite
// (number formatting), so byte-exactness is verified by `zig build test`.

const frontier_build_options = @import("frontier_build_options");
const dmcp_build: bool = frontier_build_options.dmcp_build;
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const ir_printing: bool = frontier_build_options.ir_printing;
const option_vector: bool = frontier_build_options.option_vector;
const option_mx_show: bool = frontier_build_options.option_mx_show;
const option_drg_cfg: bool = frontier_build_options.option_drg_cfg;
const option_unit_algebra: bool = frontier_build_options.option_unit_algebra;

// ---------------------------------------------------------------------------
// Types (matching the C build's layout, mirrored from sibling owners)
// ---------------------------------------------------------------------------
const bool_t = u8;
const calcRegister_t = i16;
const angularMode_t = c_int;

const DECNUMUNITS = 25;
const abi = @import("abi"); // shared ABI bindings
const frontier_addons = @import("../extensions/addons.zig");
const frontier_bufferize = @import("bufferize.zig");
const register_tag = abi.register_tag;
const frontier_char_string = @import("text/char_string.zig");
const numeral_grouping = @import("../../core/text/numeral_grouping.zig"); // std-only digit-group separator math
const fraction_encode = @import("../convert/fraction_encode.zig"); // std-only fraction glyph encoder
const word_break = @import("../../core/text/word_break.zig"); // std-only display word-break trim
const gap_char_codec = @import("../../core/text/gap_char_codec.zig"); // std-only gap-char normalization
const integer_separators = @import("../../core/text/integer_separators.zig"); // std-only integer separator splice
const frontier_conversion_angles = @import("../convert/conversion_angles.zig");
const frontier_date_time = @import("../convert/date_time.zig");
const frontier_debug = @import("../debug.zig");
const frontier_error = @import("../error.zig");
const frontier_fractions = @import("../convert/fractions.zig");
const frontier_input = @import("input.zig");
const frontier_lbl_gto_xeq = @import("../program/lbl_gto_xeq.zig");
const frontier_matrix_editor = @import("../matrix_editor/matrix_editor.zig");
const frontier_radio_button_catalog = @import("../extensions/radio_button_catalog.zig");
const frontier_real_type = @import("../real_type.zig");
const frontier_register_value_conversions = @import("../register_value_conversions.zig");
const frontier_screen = @import("screen.zig");
const frontier_softmenus = @import("softmenus/softmenus.zig");
const frontier_store = @import("../store.zig");
const real_t = abi.Real;
const real34_t = abi.Real34;
const complex34_t = abi.Complex34;
const realContext_t = abi.RealContext;

const font_t = abi.Font;

const item_t = abi.Item;

// matrixHeader_t is a bitfield struct {rows:12; cols:12; mtag:6; notUsed:2}.
// Access via the two 12-bit fields packed into a u32; reproduce with explicit
// shifts so the layout is unambiguous.
const matrixHeader_t = abi.MatrixHeader;
const real34Matrix_t = abi.Real34Matrix;
const complex34Matrix_t = abi.Complex34Matrix;

// mpz / longInteger
const mp_limb_t = usize;
const mpz_struct = abi.Mpz;
const longInteger_t = [1]mpz_struct;

// ---------------------------------------------------------------------------
// Numeric constants (defines.h / typeDefinitions.h / *.h)
// ---------------------------------------------------------------------------
const DSP_MAX: u16 = 19;

const DF_ALL: u8 = 0;
const DF_FIX: u8 = 1;
const DF_SCI: u8 = 2;
const DF_ENG: u8 = 3;
const DF_SF: u8 = 4;
const DF_UN: u8 = 5;

const CM_PEM: u8 = 3;
const CM_NIM: u8 = 2;

const CF_OFF: u8 = 0;
const CF_NORMAL: u8 = 1;

const amRadian: angularMode_t = 0;
const amGrad: angularMode_t = 1;
const amDegree: angularMode_t = 2;
const amDMS: angularMode_t = 3;
const amMultPi: angularMode_t = 4;
const amNone: angularMode_t = 5;
const amSecond: angularMode_t = 6;
const amAngleMask: u32 = 15;
const amPolar: u32 = 16;
const amPolarCYL: u32 = 64;
const amPolarSPH: u32 = 128;

const NOIRFRAC: c_int = 0;
const LIMITIRFRAC: c_int = 1;
const LIGHTIRFRAC: c_int = 2;
const FULLIRFRAC: c_int = 3;
const irfracOption_t = c_int;

const LIMITEXP: bool_t = 1;
const FRONTSPACE: bool_t = 1;

const NUMBER_OF_DISPLAY_DIGITS: c_int = 20;
// rect->polar compute precision for the (non-SHOW) polar stack display: 17 significant display figures + 2 Taylor guard
// digits. hypot/atan2 are well conditioned, so this fixed width reproduces the display exactly for every operand
// magnitude; polar_display_cov gates any narrowing of it.
const POLAR_DISPLAY_COMPUTE_DIGITS: c_int = 17 + 2;
// A polar value computed at 39 digits is rounded to this: the 34 digit rounding of the
// stored parts is an error below half a unit of digit 32.
const POLAR_DISPLAY_KEPT_DIGITS: c_int = 32;
/// ALL displays an error in the last computed digit, and from 14 digits on a second
/// computation is frequent: there a polar value is computed at 39 digits at once.
pub fn polarDisplayAt39() bool {
    return displayFormat == DF_ALL or displayFormatDigits >= 14;
}

const TMP_STR_LENGTH: usize = 2560;
const WRITE_BUFFER_LEN: i32 = 4096;
const ERROR_MESSAGE_LENGTH: usize = 512;
const DISPLAY_VALUE_LEN: usize = 80;
const SCREEN_WIDTH: i16 = 400;
const SHOWLineSize: i16 = 120;
const SHOWLineMax: u8 = @intCast(TMP_STR_LENGTH / @as(usize, @intCast(SHOWLineSize))); // 21

const REGISTER_X: calcRegister_t = 100;
const REGISTER_T: calcRegister_t = 103;
const REGISTER_D: calcRegister_t = 107;
const REGISTER_Z: calcRegister_t = 102;
const FIRST_GLOBAL_REGISTER: calcRegister_t = 0;
const LAST_SPARE_REGISTER: calcRegister_t = 125;
const FIRST_NAMED_VARIABLE: calcRegister_t = 256;

const Y_POSITION_OF_REGISTER_T_LINE: i16 = 24;
const Y_POSITION_OF_ERR_LINE: i16 = 60; // Y_POSITION_OF_REGISTER_Z_LINE
const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;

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

const NOPARAM: u16 = 9876;
const ITM_VIEW: u16 = 101;
const ITM_NOP: u16 = 1542;
const ITM_RS: u16 = 1725;
const ITM_UP1: u16 = 1733;
const ITM_DOWN1: u16 = 1735;
const ITM_AVIEW: u16 = 2018;
const ITM_PROMPT: u16 = 2020;
const MNU_SHOW: i16 = 3119;
const MNU_XXFCNS: i16 = 3143;

const clrStatusBar: bool_t = 1;
const clrRegisterLines: bool_t = 1;
const clrSoftkeys: bool_t = 1;
const stdnumEnlarge: c_int = 2;
const nocompress: c_int = 0;
const regXp: bool_t = 1;

const TI_NO_INFO: u8 = 0;
const TI_SHOW_REGISTER: u8 = 14;
const TI_VIEW_REGISTER: u8 = 15;
const TI_INACCURATE: u8 = 48;
const TI_SHOW_REGISTER_BIG: u8 = 75;
const TI_SHOW_REGISTER_SMALL: u8 = 76;
const TI_SHOW_REGISTER_TINY: u8 = 77;
const TI_SHOWNOTHING: u8 = 93;

const PGM_RUNNING: u8 = 1;
const SCRUPD_MANUAL_STATUSBAR: u8 = 0x01;
const SCRUPD_MANUAL_STACK: u8 = 0x02;
const SCRUPD_MANUAL_MENU: u8 = 0x04;
const SCRUPD_SKIP_STATUSBAR_ONE_TIME: u8 = 0x10;

const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;
const bugMsgValueFor: usize = 0;

const SIM_UNSIGN: u8 = 0;
const SIM_1COMPL: u8 = 1;
const SIM_2COMPL: u8 = 2;
const SIM_SIGNMT: u8 = 3;

const BCD9c: u8 = 219;
const BCD10c: u8 = 220;

const noBaseOverride: u8 = 0;

// DEC rounding modes (decContext.h enum: CEILING=0, UP=1, HALF_UP=2,
// HALF_EVEN=3, HALF_DOWN=4, DOWN=5, FLOOR=6).
const DEC_ROUND_HALF_UP: c_int = 2;
const DEC_ROUND_DOWN: c_int = 5;
const DEC_ROUND_05UP: c_int = 7;

// C47 rounding modes (defines.h RM_*), the values of roundingMode and displayRoundingMode.
const RM_HALF_EVEN: u8 = 0;
const RM_HALF_UP: u8 = 1;
const RM_HALF_DOWN: u8 = 2;
const RM_UP: u8 = 3;
const RM_DOWN: u8 = 4;
const RM_CEIL: u8 = 5;
const RM_FLOOR: u8 = 6;

// System flags (defines.h hex codes).
const FLAG_SIGZEROS: c_int = 0x806a;
const FLAG_SSIZE8: c_int = 0x8018;
const FLAG_TDM24: c_int = 0x8000;
const FLAG_DMY: c_int = 0xc002;
const FLAG_MDY: c_int = 0xc003;
const FLAG_CPXj: c_int = 0x8005;
const FLAG_FRACT: c_int = 0x8007;
const FLAG_PROPFR: c_int = 0x8008;
const FLAG_LEAD0: c_int = 0x800d;
const FLAG_MULTx: c_int = 0x801b;
const FLAG_ENGOVR: c_int = 0x801c;
const FLAG_FRCSRN: c_int = 0x802a;
const FLAG_2TO10: c_int = 0x803D;
const FLAG_CPXMULT: c_int = 0x8044;
const FLAG_LARGELI: c_int = 0x8046;
const FLAG_IRFRAC: c_int = 0x8047;
const FLAG_PFX_ALL: c_int = 0x8049;
const FLAG_USB: c_int = 0xc028;

// ---------------------------------------------------------------------------
// STD_* byte sequences (fonts.h)
// ---------------------------------------------------------------------------
const PRODUCT_SIGN_unused = {}; // PRODUCT_SIGN is a runtime macro (see productSign)
const STD_SUB_10 = "\xa4\x7d";
const STD_SUP_0 = "\xa1\x60";
const STD_SUP_MINUS = "\xa1\x6b";
const STD_SUP_1 = "\xa1\x61";
const STD_SUP_2 = "\xa1\x62";
const STD_SPACE_HAIR = "\xa0\x0a";
const STD_SUB_0 = "\xa0\x80";
const STD_SUB_MINUS = "\xa0\x8b";
const STD_LEFT_SINGLE_QUOTE = "\xa0\x18";
const STD_RIGHT_SINGLE_QUOTE = "\xa0\x19";
const STD_INFINITY = "\xa2\x1e";
const STD_ALMOST_EQUAL = "\xa2\x48";
const STD_SPACE_4_PER_EM = "\xa0\x05";
const STD_SPACE_PUNCTUATION = "\xa0\x08";
const STD_SPACE_FIGURE = "\xa0\x07";
const STD_SPACE_6_PER_EM = "\xa0\x06";
const STD_SPACE_3_PER_EM = "\xa0\x04";
const STD_MEASURED_ANGLE = "\xa2\x21";
const STD_SUP_pir = "\xac\x66";
const STD_SUP_BOLD_r = "\x82\xb3";
const STD_SUP_BOLD_g = "\x9d\x4d";
const STD_DEGREE = "\x80\xb0";
const STD_RIGHT_DOUBLE_QUOTE = "\xa0\x1d";
const STD_SQUARE_ROOT = "\xa2\x1a";
const STD_SUB_2 = "\xa0\x82";
const STD_SUB_3 = "\xa0\x83";
const STD_SUB_5 = "\xa0\x85";
const STD_SUB_7 = "\xa0\x87";
const STD_pi = "\x83\xc0";
const STD_EulerE = "\xa1\x47";
const STD_phi_m = "\x83\xd5";
const STD_NOCHAR: u8 = 1;
const STD_SUB_b = "\xa4\x9d";
const STD_SUB_c = "\xa4\x9e";
const STD_SUB_d = "\xa4\x9f";
const STD_SUB_o = "\xa4\xaa";
const STD_SUB_f = "\xa4\xa1";
const STD_BASE_2 = "\xa4\x61";
const STD_BASE_1 = "\xa4\x60";
const STD_BASE_9 = "\xa4\x68";
const STD_SUB_A = "\xa4\xd0";
const STD_INTEGER_Z_SMALL = "\xa1\x25";
const STD_ELLIPSIS = "\xa0\x26";
const STD_BINARY_ZERO = "\xa2\x0e";
const STD_BINARY_ONE = "\xa0\x27";
const NUM_0_b = "\xa4\x73";
const STD_CROSS = "\x80\xd7";
const STD_DOT = "\x80\xb7";
const STD_op_i = "\xa1\x48";
const STD_op_j = "\xa1\x49";
const STD_SUP_p = "\xa4\x91";
const STD_SUP_s = "\xa4\x94";
const STD_SUP_c = "\xa4\x84";

// Composite IRFRAC labels (from real34ToDisplayString2; OPT1 variants).
const oneOverPi = "(" ++ STD_pi ++ STD_SUP_MINUS ++ STD_SUP_1 ++ STD_SPACE_HAIR ++ ")";
const oneOverE = "(" ++ STD_EulerE ++ STD_SUP_MINUS ++ STD_SUP_1 ++ STD_SPACE_HAIR ++ ")";

// ---------------------------------------------------------------------------
// const_* / const34_* / const39_* : constantPointers.h macros over `constants`.
// ---------------------------------------------------------------------------
const constR = abi.constants.cstRAligned;
const constR34 = abi.constants.cst34;
const const_1 = constR(12512);
const const_1000 = constR(13124);
const const_1024 = constR(13136);
const const_60 = constR(13040);
const const_3600 = constR(13192);
const const_360000 = constR(13292);
const const_86400 = constR(13280);
const const_100 = constR(15772);
const const_24 = constR(12824);
const const_12 = constR(12800);
const const39_ln2 = constR(5612);
const const39_root2 = constR(5840);
const const39_pi = constR(1848);
const const39_eE = constR(176);
const const39_PHI = constR(1596);
const const39_rt3 = constR(13480);
const const39_rt5 = constR(13516);
const const39_rt7 = constR(13552);
const const39_rtpi = constR(13612);
const const39_1onpi = constR(13648);
const const39_1oneE = constR(5112);
const const39_pisq = constR(13684);
const const39_eEsq = constR(13720);
const const39_1onpisq = constR(13756);
const const39_1oneEsq = constR(13792);
const const_plusInfinity = constR(1696);
const const_minusInfinity = constR(1684);
const const_1e_24 = constR(5208);
const const34_1e_24 = constR34(33488);
const const34_2p32 = constR34(34128);

// ---------------------------------------------------------------------------
// font tables: real extern const structs (taken by &name).
// ---------------------------------------------------------------------------
extern const standardFont: font_t;
extern const numericFont: font_t;
extern const tinyFont: font_t;

// indexOfItems is a C array -> bind by address.
const indexOfItems = @extern([*c]const item_t, .{ .name = "indexOfItems" });
extern fn sprintf(buf: [*c]u8, fmt: [*c]const u8, ...) c_int;
// commonBugScreenMessages[N][SIZE]; bind by address (each row is a char[100]).
const commonBugScreenMessages = @extern([*c]const [100]u8, .{ .name = "commonBugScreenMessages" });

// ---------------------------------------------------------------------------
// Extern globals (defined in the c47 globals hub / other owners).
// ---------------------------------------------------------------------------
extern var displayFormat: u8;
extern var displayFormatDigits: u8;
extern var timeDisplayFormatDigits: u8;
extern var displayValueX: [DISPLAY_VALUE_LEN]u8;
extern var updateDisplayValueX: bool_t;
extern var calcMode: u8;
extern var IrFractionsCurrentStatus: u8;
extern var exponentLimit: i16;
extern var exponentHideLimit: i16;
extern var tmpString: [*c]u8;
extern var errorMessage: [*c]u8;
extern var dispBase: u8;
const baseDigits = @extern([*c]const u8, .{ .name = "baseDigits" });
extern var fontForShortInteger: ?*const font_t;
extern var shortIntegerMode: u8;
extern var shortIntegerWordSize: u8;
extern var shortIntegerMask: u64;
extern var shortIntegerSignBit: u64;
extern var bcdDisplaySign: u8;
extern var ctxtReal34: realContext_t;
extern var ctxtReal39: realContext_t;
extern var ctxtReal75: realContext_t;
extern var currentAngularMode: angularMode_t;
extern var temporaryInformation: u8;
extern var showRegis: u16;
extern var showMatrixUserDisplayFormat: u8;
extern var showMatrixUserDisplayFormatDigits: u8;
extern var overrideShowBottomLine: u8;
extern var currentViewRegister: u16;
extern var programRunStop: u8;
extern var screenUpdatingMode: u8;
extern var hourGlassIconEnabled: bool;
extern fn showHideHourGlass() void;
extern var systemFlags0: u64;
extern var systemFlags1: u64;
extern var numberOfNamedVariables: u16;
extern var roundingMode: u8;
extern var displayRoundingMode: u8;
extern var DM_Cycling: u8;
extern var lastErrorCode: u8;
extern var matrixIndex: u16;
extern var errorMessageRegisterLine: calcRegister_t;
// openMatrixMIMPointer is an any34Matrix_t union; we only touch header + element
// pointer of real34Matrix_t / complex34Matrix_t views. Bind to the bigger of the
// two layouts via a union-like extern.
const any34Matrix_t = abi.Any34Matrix;
extern var openMatrixMIMPointer: any34Matrix_t;
// grouping globals
extern var grpGroupingLeft: u8;
extern var grpGroupingGr1Left: u8;
extern var grpGroupingGr1LeftOverflow: u8;
extern var grpGroupingRight: u8;
extern var grpGroupingHex: u8;
extern var grpGroupingBin: u8;
extern var gapItemLeft: u16;
extern var gapItemRight: u16;
extern var gapItemRadix: u16;

// ---------------------------------------------------------------------------
// Function externs (cross-owner / runtime / libc / decNumber / GMP).
// ---------------------------------------------------------------------------
extern fn getSystemFlag(sf: c_int) bool_t;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) [*c]align(4) u8;
extern fn getRegisterTag(regist: calcRegister_t) u32;
extern fn setRegisterTag(regist: calcRegister_t, tag: u32) void;
extern fn registerFMAOutputString(regist: calcRegister_t, prefix: [*c]const u8, displayString: [*c]u8) bool_t;
extern fn linkToRealMatrixRegister(regist: calcRegister_t, matrix: *real34Matrix_t) void;
extern fn linkToComplexMatrixRegister(regist: calcRegister_t, matrix: *complex34Matrix_t) void;
extern fn moreInfoOnError(m1: [*c]const u8, m2: [*c]const u8, m3: [*c]const u8, m4: [*c]const u8) void;
extern fn fnCln(unusedButMandatoryParameter: u16) void;
extern fn realRectangularToPolar(z: *const abi.Complex, magnitude: *real_t, theta: *real_t, ctx: *realContext_t) void;

// IR_PRINTING-only print helpers (only referenced when ir_printing is on).
const printViewAview = if (ir_printing) @extern(*const fn (func: u16, regist: u16) callconv(.c) void, .{ .name = "printViewAview" }) else {};
const printInputPrompt = if (ir_printing) @extern(*const fn (func: u16, regist: u16) callconv(.c) void, .{ .name = "printInputPrompt" }) else {};

// string / glyph helpers

// libc
extern fn strlen(s: [*c]const u8) usize;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strchr(s: [*c]const u8, c: c_int) [*c]u8;
extern fn strstr(h: [*c]const u8, n: [*c]const u8) [*c]u8;
extern fn strncmp(a: [*c]const u8, b: [*c]const u8, n: usize) c_int;
extern fn strcmp(a: [*c]const u8, b: [*c]const u8) c_int;
extern fn memset(s: ?*anyopaque, c: c_int, n: usize) ?*anyopaque;
extern fn memmove(d: ?*anyopaque, s: ?*const anyopaque, n: usize) ?*anyopaque;

// real34 / real arithmetic = decQuad/decNumber (libdecnumber).
extern fn decimal128ToNumber(d: *const real34_t, dn: *real_t) *real_t;
extern fn decimal128FromNumber(d: *real34_t, dn: *const real_t, set: *realContext_t) *real34_t;
extern fn decQuadCopy(r: *real34_t, a: *const real34_t) *real34_t;
extern fn decQuadDigits(d: *const real34_t) u32;
extern fn decQuadGetExponent(d: *const real34_t) i32;
extern fn decQuadGetCoefficient(d: *const real34_t, bcd: [*c]u8) i32;
extern fn decQuadZero(r: *real34_t) *real34_t;
extern fn decQuadReduce(r: *real34_t, a: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadIsZero(d: *const real34_t) u32;
extern fn decQuadIsInfinite(d: *const real34_t) u32;
extern fn decQuadIsNaN(d: *const real34_t) u32;
extern fn decQuadToString(d: *const real34_t, str: [*c]u8) [*c]u8;
extern fn decQuadFromString(r: *real34_t, str: [*c]const u8, ctx: *realContext_t) *real34_t;
extern fn decQuadRemainder(r: *real34_t, a: *const real34_t, b: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadDivide(r: *real34_t, a: *const real34_t, b: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadToIntegralValue(r: *real34_t, a: *const real34_t, ctx: *realContext_t, round: c_int) *real34_t;
extern fn decQuadToUInt32(d: *const real34_t, ctx: *realContext_t, round: c_int) u32;

// real (decNumber) helpers used by display.c
extern fn real34IsAnInteger(x: *const real34_t) bool_t;
extern fn real34CompareAbsLessThan(a: *const real34_t, b: *const real34_t) bool_t;
extern fn real34CompareEqual(a: *const real34_t, b: *const real34_t) bool_t;
extern fn realCompareAbsLessThan(a: *const real_t, b: *const real_t) bool_t;
extern fn realCompareEqual(a: *const real_t, b: *const real_t) bool;
extern fn realCompareLessThan(a: *const real_t, b: *const real_t) bool_t;
extern fn realCompareGreaterEqual(a: *const real_t, b: *const real_t) bool_t;
extern fn realCompareLessEqual(a: *const real_t, b: *const real_t) bool_t;
extern fn roundToSignificantDigits(a: *const real_t, res: *real_t, digits: u16, ctx: *realContext_t) void;
extern fn WP34S_Ln(x: *const real_t, res: *real_t, ctx: *realContext_t) void;
// real* operations are decNumber* macros (note the arg-order swap: result first).
extern fn decNumberFromString(r: *real_t, str: [*c]const u8, ctx: *realContext_t) *real_t;
extern fn decNumberToString(r: *const real_t, str: [*c]u8) [*c]u8;
extern fn decNumberCopy(dst: *real_t, src: *const real_t) *real_t;
extern fn decNumberDivide(res: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberMultiply(res: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn realPower(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void;
extern fn decNumberAdd(res: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberSubtract(res: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberPlus(res: *real_t, a: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberRemainder(res: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberFromInt32(r: *real_t, v: i32) *real_t;
extern fn decNumberGetBCD(dn: *const real_t, bcd: [*c]u8) [*c]u8;
// real symbols (true functions, not macros).
// The unit engine; reached only under option_unit_algebra.
extern fn unitEngStep(direction: i16) bool;
extern fn unitEngClear() void;
extern fn unitToDisplayString(blob: *const abi.units.UnitBlob, out: [*:0]u8) void;
extern fn realRectangularToPolarCached(z: *const abi.Complex, magnitude: *real_t, theta: *real_t, ctx: *realContext_t, cache: *abi.RectToPolarCache) void;
// inline wrappers matching the realType.h macro call shapes.
fn stringToReal(str: [*c]const u8, r: *real_t, ctx: *realContext_t) void {
    _ = decNumberFromString(r, str, ctx);
}
fn realToString(r: *const real_t, str: [*c]u8) void {
    _ = decNumberToString(r, str);
}
fn realDivide(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberDivide(res, a, b, ctx);
}
fn realMultiply(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberMultiply(res, a, b, ctx);
}
fn realAdd(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberAdd(res, a, b, ctx);
}
fn realSubtract(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberSubtract(res, a, b, ctx);
}
fn realPlus(a: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberPlus(res, a, ctx);
}
fn realDivideRemainder(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberRemainder(res, a, b, ctx);
}
fn int32ToReal(v: i32, r: *real_t) void {
    _ = decNumberFromInt32(r, v);
}

// GMP (real symbols are __gmpz_*).
extern fn __gmpz_init(op: [*c]mpz_struct) void;
extern fn __gmpz_init2(op: [*c]mpz_struct, n: c_ulong) void;
extern fn __gmpz_clear(op: [*c]mpz_struct) void;
extern fn __gmpz_add_ui(rop: [*c]mpz_struct, op1: [*c]const mpz_struct, op2: c_ulong) void;
extern fn __gmpz_tdiv_q_ui(q: [*c]mpz_struct, n: [*c]const mpz_struct, d: c_ulong) c_ulong;
extern fn __gmpz_tdiv_ui(n: [*c]const mpz_struct, d: c_ulong) c_ulong;
extern fn __gmpz_fdiv_ui(n: [*c]const mpz_struct, d: c_ulong) c_ulong;
extern fn __gmpz_sizeinbase(op: [*c]const mpz_struct, base: c_int) usize;
// longIntegerToDisplayString / longIntegerToAllocatedString are DEFINED below
// (pub export); they are public functions of display.c.

// ---------------------------------------------------------------------------
// Owned file-static globals (display.c defines these; other C units reference
// `startingLine`/`source` via the FBR / show machinery).
// ---------------------------------------------------------------------------
pub export var startingLine: i16 = 0;
pub export var IntShowMode: i16 = 0;
pub export var source: i16 = 0;
// The SHOW paging of the page now on screen, kept by storeShowStatus() on every
// fnC47Show() paint so recallShowStatus() repaints that same page.
var savedShowRegis: u16 = 0;
var savedSource: i16 = 0;
var savedStartingLine: i16 = 0;
var savedIntShowMode: i16 = 0;

const SHOWAUTO: i16 = 0;
const SHOWSML: i16 = 1;
const SHOWTNY: i16 = 2;

// ---------------------------------------------------------------------------
// min / max / modulo (C macros).
// ---------------------------------------------------------------------------
fn minI(a: i32, b: i32) i32 {
    return if (a < b) a else b;
}
fn maxI(a: i32, b: i32) i32 {
    return if (a > b) a else b;
}
// modulo(n,d) for d>0 : ((n%d)<0 ? n%d+d : n%d)
fn modulo(n: i32, d: i32) i32 {
    const r = @rem(n, d);
    return if (r < 0) r + d else r;
}
fn absI(a: i32) i32 {
    return if (a < 0) -a else a;
}

// ---------------------------------------------------------------------------
// runtime macros over globals
// ---------------------------------------------------------------------------
const checkHP = frontier_screen.checkHPMode;
fn runningOnSimOrUSB() bool {
    if (comptime dmcp_build) {
        return getSystemFlag(FLAG_USB) != 0;
    } else {
        return true;
    }
}
const showmode = frontier_screen.showModeActive;
// NUMBER_OF_DISPLAY_REAL_CONTEXT_DIGITS
fn nbrDispRealCtxDigits() c_int {
    return if (displayFormat == DF_ALL or getSystemFlag(FLAG_2TO10) != 0) NUMBER_OF_DISPLAY_DIGITS + 1 else @as(c_int, displayFormatDigits) + 2;
}

fn productSign() [*c]const u8 {
    return if (getSystemFlag(FLAG_MULTx) != 0) STD_CROSS else STD_DOT;
}
fn complexUnit() [*c]const u8 {
    return if (getSystemFlag(FLAG_CPXj) != 0) STD_op_j else STD_op_i;
}

// ---------------------------------------------------------------------------
// SEPARATOR_* / RADIX34_MARK_STRING / Rx runtime macros.
//
// Lt/Rt/Rx are a char* into indexOfItems[item].itemSoftmenuName, Lt and Rt being
// STD_NOCHAR_NOCHAR when no gap item is set. getGapChar1Left/Right/Radix map a
// lone punctuation byte to the separator followed by the STD_NOCHAR skip byte.
// display.c uses the result both as a two-byte field (sep[0], sep[1]) and as a
// char* passed to strcpy / xcopy / stringWidth, so the pointer is reproduced.
// The other owners call these exports rather than keeping a copy.
// ---------------------------------------------------------------------------
const STD_NOCHAR_NOCHAR = "\x01\x01";
const STD_WCOMMA = "\xa7\x88";

fn gapItemStr(gapItem: u16) [*c]const u8 {
    if (gapItem == 0) {
        return STD_NOCHAR_NOCHAR;
    }
    return &indexOfItems[gapItem].itemSoftmenuName;
}
// Lt: the default gap takes two bytes, so the codec tests the length first.
pub export fn getGapChar1Left() [*c]const u8 {
    return gap_char_codec.gapChar1LR(gapItemStr(gapItemLeft));
}
// Rt: a gap of two bytes also satisfies the length test, so the codec tests
// the character first.
pub export fn getGapChar1Right() [*c]const u8 {
    return gap_char_codec.gapChar1RightFull(gapItemStr(gapItemRight));
}
// Rx: the default radix mark is a period.
pub export fn getGapChar1Radix() [*c]const u8 {
    return gap_char_codec.gapChar1Radix(Rx());
}
// RADIX34_MARK_CHAR: a comma and a wide comma map to ',', and a period, a dot,
// a wide dot and a wide period to '.'.
pub export fn getRadix34MarkChar() u8 {
    return gap_char_codec.radix34MarkChar(getGapChar1Radix(), STD_WCOMMA);
}
fn SEPARATOR_LEFT() [*c]const u8 {
    return getGapChar1Left();
}
fn SEPARATOR_RIGHT() [*c]const u8 {
    return getGapChar1Right();
}
// SEPARATOR_FRAC = gapItemFrac==0 ? STD_NOCHAR_NOCHAR : indexOfItems[gapItemFrac].itemSoftmenuName
// gapItemFrac = gapItemLeft==0 ? 0 : ITM_SPACE_4_PER_EM
const ITM_SPACE_4_PER_EM: u16 = 870;
fn gapItemFrac() u16 {
    return if (gapItemLeft == 0) 0 else ITM_SPACE_4_PER_EM;
}
fn SEPARATOR_FRAC() [*c]const u8 {
    return gapItemStr(gapItemFrac());
}
// Rx = indexOfItems[gapItemRadix].itemSoftmenuName (raw, no gapChar1 mapping)
fn Rx() [*c]const u8 {
    return &indexOfItems[gapItemRadix].itemSoftmenuName;
}
// RADIX34_MARK_STRING = gapChar1Radix
fn RADIX34_MARK_STRING() [*c]const u8 {
    return getGapChar1Radix();
}

// SEPARATOR_(digitCount) / GROUPWIDTH_(digitCount)
fn SEPARATOR_(digitCount: i32) [*c]const u8 {
    return if (digitCount >= 0) SEPARATOR_LEFT() else SEPARATOR_RIGHT();
}
fn GROUPWIDTH_LEFT() i32 {
    return grpGroupingLeft;
}
fn GROUPWIDTH_RIGHT() i32 {
    return grpGroupingRight;
}
// The four grouping-width settings, read into the pure numeral_grouping core.
fn currentGrouping() numeral_grouping.Grouping {
    return .{
        .left = grpGroupingLeft,
        .right = grpGroupingRight,
        .gr1_left = grpGroupingGr1Left,
        .gr1_overflow = grpGroupingGr1LeftOverflow,
    };
}
fn GROUPWIDTH_LEFT1() u16 {
    return numeral_grouping.groupWidthLeft1(currentGrouping());
}
fn GROUPWIDTH_LEFT1X() i32 {
    return grpGroupingGr1LeftOverflow;
}
fn GROUPWIDTH_(digitCount: i32) i32 {
    return if (digitCount >= 0) GROUPWIDTH_LEFT() else GROUPWIDTH_RIGHT();
}
fn GROUP1_OVFL(digitCount: i32, exp: i32) i32 {
    return numeral_grouping.group1Overflow(currentGrouping(), digitCount, exp);
}
fn IS_SEPARATOR_(digitCount: i32) bool {
    return numeral_grouping.isSeparator(currentGrouping(), digitCount);
}
fn GROUPLEFT_DISABLED() bool {
    return GROUPWIDTH_LEFT() == 0 or gapItemLeft == 0;
}
fn GROUPRIGHT_DISABLED() bool {
    return GROUPWIDTH_RIGHT() == 0 or gapItemRight == 0;
}

// ---------------------------------------------------------------------------
// register data accessors (REGISTER_*_DATA / VARIABLE_*_DATA macros).
// ---------------------------------------------------------------------------
const reg34 = abi.registerReal34;
const regComplex34 = abi.registerComplex34;
const regShortInteger = abi.registerShortInteger;
const regMatrixHeader = abi.registerMatrixHeader;
const SIZEOF_STR_LG_INT_HEADER: usize = 4; // sizeof(strLgIntHeader_t)
const regString = abi.registerString;
// VARIABLE_REAL34_DATA(a)=((real34_t*)(a)); VARIABLE_IMAG34_DATA(a)=((real34_t*)(a)+1)
fn varReal34(c: *const complex34_t) *const real34_t {
    return &c.real;
}
fn varImag34(c: *const complex34_t) *const real34_t {
    return &c.imag;
}
fn getRegisterAngularMode(reg: calcRegister_t) angularMode_t {
    return @intCast(getRegisterTag(reg) & amAngleMask);
}
fn getComplexRegisterAngularMode(reg: calcRegister_t) angularMode_t {
    return @intCast(getRegisterTag(reg) & amAngleMask);
}
fn getComplexRegisterPolarMode(reg: calcRegister_t) u32 {
    return getRegisterTag(reg) & amPolar;
}

// stringByteLength(str)=(int32_t)strlen(str)
fn stringByteLength(str: [*c]const u8) i32 {
    return @intCast(strlen(str));
}

// ---------------------------------------------------------------------------
// real34 / real arithmetic wrappers (the realType.h macros).
// ---------------------------------------------------------------------------
fn real34ToReal(source_: *const real34_t, destination: *real_t) void {
    _ = decimal128ToNumber(source_, destination);
}
fn realToReal34(source_: *const real_t, destination: *real34_t) void {
    _ = decimal128FromNumber(destination, source_, &ctxtReal34);
}
fn real34Copy(source_: *const real34_t, destination: *real34_t) void {
    _ = decQuadCopy(destination, source_);
}
// C narrows the uint32_t/int32_t decQuad results to int16_t (truncation). The
// special-value sentinel exponents (e.g. for Inf/NaN) overflow i16, which is fine
// in C; reproduce with a low-16-bit truncation rather than a checked @intCast.
fn real34Digits(source_: *const real34_t) i16 {
    return @bitCast(@as(u16, @truncate(decQuadDigits(source_))));
}
fn real34GetExponent(source_: *const real34_t) i16 {
    return @bitCast(@as(u16, @truncate(@as(u32, @bitCast(decQuadGetExponent(source_))))));
}
fn real34GetCoefficient(source_: *const real34_t, bcd: [*c]u8) i32 {
    return decQuadGetCoefficient(source_, bcd);
}
fn real34IsNegative(source_: *const real34_t) bool {
    return (source_.bytes[15] & 0x80) == 0x80;
}
fn real34IsPositive(source_: *const real34_t) bool {
    return (source_.bytes[15] & 0x80) == 0;
}
const real34SetNegativeSign = abi.real34SetNegativeSign;
fn real34SetPositiveSign(operand: *real34_t) void {
    operand.bytes[15] &= 0x7F;
}
fn real34IsZero(source_: *const real34_t) bool {
    return decQuadIsZero(source_) != 0;
}
fn real34IsInfinite(source_: *const real34_t) bool {
    return decQuadIsInfinite(source_) != 0;
}
fn real34IsNaN(source_: *const real34_t) bool {
    return decQuadIsNaN(source_) != 0;
}
fn real34Reduce(operand: *const real34_t, res: *real34_t) void {
    _ = decQuadReduce(res, operand, &ctxtReal34);
}
fn real34ToString(source_: *const real34_t, destination: [*c]u8) void {
    _ = decQuadToString(source_, destination);
}
fn real34SetZero(destination: *real34_t) void {
    _ = decQuadZero(destination);
}
fn real34CopyAbs(source_: *const real34_t, destination: *real34_t) void {
    real34Copy(source_, destination);
    real34SetPositiveSign(destination);
}
fn real34Divide(a: *const real34_t, b: *const real34_t, res: *real34_t) void {
    _ = decQuadDivide(res, a, b, &ctxtReal34);
}
fn real34DivideRemainder(a: *const real34_t, b: *const real34_t, res: *real34_t) void {
    _ = decQuadRemainder(res, a, b, &ctxtReal34);
}
fn real34ToIntegralValue(a: *const real34_t, res: *real34_t, round: c_int) void {
    _ = decQuadToIntegralValue(res, a, &ctxtReal34, round);
}
fn real34ToUInt32(a: *const real34_t) u32 {
    return decQuadToUInt32(a, &ctxtReal34, DEC_ROUND_DOWN);
}
fn realCopy(source_: *const real_t, destination: *real_t) void {
    destination.* = source_.*;
}
fn realCopyAbs(source_: *const real_t, destination: *real_t) void {
    destination.* = source_.*;
    destination.bits &= 0x7F;
}
fn realIsNegative(r: *const real_t) bool {
    return (r.bits & 0x80) != 0;
}
const realIsZero = abi.realIsZero;
fn realSetPositiveSign(operand: *real_t) void {
    operand.bits &= 0x7F;
}
fn realSetNegativeSign(operand: *real_t) void {
    operand.bits |= 0x80;
}
fn realGetExponent(r: *const real_t) i32 {
    return r.digits + r.exponent - 1;
}

// longInteger wrappers (longIntegerType.h static inlines).
fn longIntegerInit(op: *longInteger_t) void {
    __gmpz_init(&op[0]);
}
fn longIntegerFree(op: *longInteger_t) void {
    __gmpz_clear(&op[0]);
}
fn longIntegerIsZero(op: *const longInteger_t) bool {
    return op[0]._mp_size == 0;
}
fn longIntegerIsNegative(op: *const longInteger_t) bool {
    return op[0]._mp_size < 0;
}
fn longIntegerBits(op: *const longInteger_t) u32 {
    return @intCast(__gmpz_sizeinbase(&op[0], 2));
}
fn longIntegerModuloUInt(op: *const longInteger_t, d: u32) u32 {
    return @intCast(__gmpz_fdiv_ui(&op[0], d));
}
/// op/d => q*d + remainder == op; returns |remainder|, which is below d.
fn longIntegerDivideUInt(op: *const longInteger_t, d: u32, q: *longInteger_t) u32 {
    return @intCast(__gmpz_tdiv_q_ui(&q[0], &op[0], d));
}

// extra-info hint (host only, gated like siblings).
fn moreInfoOnErr(where: [*c]const u8, hint: [*c]const u8, displayString: [*c]const u8) void {
    if (comptime extra_info) {
        if (comptime !dmcp_build) {
            moreInfoOnError(where, hint, displayString, null);
        }
    }
}

// NOTE: the eight fnDisplayFormat* setters and fnDisplayFormatReset are NOT
// ported here. display_format.zig owns the shared setter body (fnDisplayFormatReset
// folded into it) and exports the seven non-time setters; frontier.zig exports
// fnDisplayFormatTime over that same body. Re-exporting the display.c copies here
// would collide with those exports, so they are intentionally omitted.

// ===========================================================================
// exponentToDisplayString / supNumberToDisplayString / subNumberToDisplayString
// ===========================================================================
pub export fn exponentToDisplayString(exponent: i32, displayString_in: [*c]u8, displayValueString_in: [*c]u8, nimMode: bool_t) callconv(.c) void {
    var displayString = displayString_in;
    _ = strcpy(displayString, productSign());
    displayString += 2;
    _ = strcpy(displayString, STD_SUB_10);
    displayString += 2;
    displayString[0] = 0;

    var displayValueString = displayValueString_in;
    if (displayValueString != null) {
        displayValueString[0] = 'e';
        displayValueString += 1;
        displayValueString[0] = 0;
    }

    if (nimMode != 0) {
        if (exponent != 0) {
            supNumberToDisplayString(exponent, displayString, displayValueString, 0);
        }
    } else {
        supNumberToDisplayString(exponent, displayString, displayValueString, 0);
    }
}

pub export fn supNumberToDisplayString(supNumber_in: i32, displayString_in: [*c]u8, displayValueString: [*c]u8, insertGap: bool_t) callconv(.c) void {
    var supNumber = supNumber_in;
    var displayString = displayString_in;
    if (displayValueString != null) {
        abi.fmtCStr(displayValueString, "{d}", .{supNumber});
    }

    if (supNumber == 0) {
        _ = strcat(displayString, STD_SUP_0);
    } else {
        var digitCount: i16 = 0;
        var greaterThan9999: bool = false;

        if (supNumber < 0) {
            supNumber = -supNumber;
            _ = strcat(displayString, STD_SUP_MINUS);
            displayString += 2;
        }

        greaterThan9999 = (supNumber > 9999);
        while (supNumber > 0) {
            const digit: i16 = @intCast(@rem(supNumber, 10));
            supNumber = @divTrunc(supNumber, 10);

            _ = frontier_char_string.xcopy(displayString + 2, displayString, @intCast(stringByteLength(displayString) + 1));

            displayString[0] = STD_SUP_0[0];
            displayString[1] = STD_SUP_0[1];
            displayString[1] +%= @intCast(digit);

            if (insertGap != 0 and greaterThan9999 and supNumber > 0 and !GROUPLEFT_DISABLED()) {
                digitCount += 1;
                if (@rem(digitCount, GROUPWIDTH_LEFT()) == 0) {
                    const sl = SEPARATOR_LEFT();
                    if (sl[1] != 1) {
                        _ = frontier_char_string.xcopy(displayString + 2, displayString, @intCast(stringByteLength(displayString) + 1));
                        displayString[0] = sl[0];
                        displayString[1] = sl[1];
                    } else if (sl[0] != 1) {
                        _ = frontier_char_string.xcopy(displayString + 1, displayString, @intCast(stringByteLength(displayString) + 1));
                        displayString[0] = sl[0];
                    }
                }
            }
        }
    }

    _ = strcat(displayString, STD_SPACE_HAIR);
}

pub export fn subNumberToDisplayString(subNumber_in: i32, displayString_in: [*c]u8, displayValueString: [*c]u8) callconv(.c) void {
    var subNumber = subNumber_in;
    var displayString = displayString_in;
    if (displayValueString != null) {
        abi.fmtCStr(displayValueString, "{d}", .{subNumber});
    }

    if (subNumber < 0) {
        subNumber = -subNumber;
        _ = strcat(displayString, STD_SUB_MINUS);
        displayString += 2;
    }

    if (subNumber == 0) {
        _ = strcat(displayString, STD_SUB_0);
    } else {
        while (subNumber > 0) {
            const digit: i16 = @intCast(@rem(subNumber, 10));
            subNumber = @divTrunc(subNumber, 10);

            _ = frontier_char_string.xcopy(displayString + 2, displayString, @intCast(stringByteLength(displayString) + 1));

            displayString[0] = STD_SUB_0[0];
            displayString[1] = STD_SUB_0[1];
            displayString[1] +%= @intCast(digit);
        }
    }
}

// ===========================================================================
// real34ToDisplayString (public wrapper: shrink digits until it fits maxWidth)
// ===========================================================================
// Set while a register with the fixed-exponent nibble is rendered, so the ENG
// display is forced, and the shown exponent it is forced to: three times the
// signed step the tag holds.
var engFixedActive: bool = false;
var engFixedExp: i32 = 0;

// The last real34ToDisplayString2 call wrote an IRFRAC form.
var irfracFound: bool = false;

// The last value the IRFRAC search found no multiple for. The search depends on
// the value alone and not on the digits shown, so a repeated value without a match
// is formatted as a decimal directly.
const IrfracMiss = struct {
    value: ?real34_t = null,

    fn limitAfter(miss: *const IrfracMiss, value: *const real34_t, limitIrfrac: irfracOption_t) irfracOption_t {
        const missed = if (miss.value) |last| std.mem.eql(u8, &last.bytes, &value.bytes) else false;
        return if (missed) NOIRFRAC else limitIrfrac;
    }

    fn note(miss: *IrfracMiss, value: *const real34_t, limitIrfrac: irfracOption_t) void {
        miss.value = if (limitIrfrac != NOIRFRAC and !irfracFound) value.* else null;
    }
};

// True when a part of a rectangular complex, shown at the fixed exponent of step,
// has its leading digit more than 34 digits from the radix mark. The line shows
// fewer, and the formatter indexes a part with a byte.
fn expStepOffTheLine(part: *const real34_t, step: i16) bool {
    return !abi.real34IsSpecial(part) and !real34IsZero(part) and
        @abs(@as(i32, real34GetExponent(part)) + real34Digits(part) - 3 * @as(i32, step)) > 34;
}

// Under a 1024 prefix the value shown is the mantissa times 1024^(exponent/3).
// 34 digits: a complex writes two parts into the 80 bytes of displayValueX.
fn binaryPrefixToDisplayValue(shownValue: [*c]u8, exponent: i32) void {
    var shown: real_t = undefined;
    stringToReal(shownValue, &shown, &ctxtReal75);
    var k = @divTrunc(exponent, 3);
    while (k > 0) : (k -= 1) {
        realMultiply(&shown, const_1024, &shown, &ctxtReal75);
    }
    realPlus(&shown, &shown, &ctxtReal34);
    realToString(&shown, shownValue);
}

// Steps X's fixed display exponent by three, keeping the stored value. The first
// press seeds the step at the natural ENG exponent and sets the tag; when X
// already sits on a multiple of three the first press also steps one in the key's
// direction. Later presses step the signed tag step. direction +1 raises the shown
// exponent (<-ENG), -1 lowers it (ENG->). A long or short integer X is converted
// to a real first, and refused with an error when that would lose digits.
fn engExpShift(direction: i16) void {
    if (calcMode == CM_NIM) {
        frontier_bufferize.closeNim(); // finish the entry first, then act on X as in normal mode
    }
    const isCplx = getRegisterDataType(REGISTER_X) == dtComplex34;

    if (getRegisterDataType(REGISTER_X) == dtLongInteger or getRegisterDataType(REGISTER_X) == dtShortInteger) {
        if (frontier_addons.convertIntRegisterToRealOrError(REGISTER_X) == 0) {
            return; // X is out of range for the conversion: the error is shown and X is unchanged
        }
    }

    // A unit value takes the fixed exponent where its prefix has no step.
    const isUnit = option_unit_algebra and getRegisterDataType(REGISTER_X) == abi.units.dtUnitReal34;

    if (getRegisterDataType(REGISTER_X) != dtReal34 and !isCplx and !isUnit) {
        return; // only a real scalar or a complex takes the fixed exponent
    }
    if (!isCplx and (abi.real34IsSpecial(reg34(REGISTER_X)) or real34IsZero(reg34(REGISTER_X)))) {
        return; // a special or zero real has no exponent to fix
    }
    // The keys write only this per-register tag, never the global display format.
    const bitSet = register_tag.expFixed(getRegisterTag(REGISTER_X));
    // The prefix steps and the number with it. PFX already shows the prefix on the
    // unit, so there the keys scale the display, and once the display is scaled they
    // go on scaling it.
    if (option_unit_algebra and isUnit and !bitSet and displayFormat != DF_UN and unitEngStep(direction)) {
        frontier_radio_button_catalog.fnRefreshState();
        return;
    }
    var step: i16 = undefined;
    const oldTag = getRegisterTag(REGISTER_X);
    const savedUpd = updateDisplayValueX;
    // The fixed-exponent register shows the TE prefix on the left, so a step is
    // measured against the line less that width.
    var teWidth: i16 = @intCast(@as(i32, frontier_char_string.stringWidth("TE", &standardFont, true, true)) + frontier_screen.noShiftOffset);
    if (option_unit_algebra and isUnit) {
        // The stack line shows the unit beside the digits, so its width comes off the line too.
        var unitSuffix: [160:0]u8 = undefined;
        unitSuffix[0] = '_';
        unitToDisplayString(abi.registerUnitBlob(REGISTER_X), unitSuffix[1..]);
        teWidth += frontier_char_string.stringWidth(&unitSuffix, &numericFont, false, true);
    }
    if (bitSet) {
        step = register_tag.expStep(getRegisterTag(REGISTER_X)) + direction; // already on the ladder: step the signed tag step
    } else {
        var x: real_t = undefined;
        if (isCplx and getComplexRegisterPolarMode(REGISTER_X) == amPolar) {
            // A polar complex shows its magnitude, so the arrows seed from the
            // magnitude, not the rectangular real part.
            var z: abi.Complex = undefined;
            var arg: real_t = undefined;
            real34ToReal(varReal34(regComplex34(REGISTER_X)), &z.Real);
            real34ToReal(varImag34(regComplex34(REGISTER_X)), &z.Imag);
            realRectangularToPolar(&z, &x, &arg, &ctxtReal39);
        } else {
            real34ToReal(reg34(REGISTER_X), &x);
        }
        const e = realGetExponent(&x); // the adjusted base-ten exponent of the leading digit
        step = @intCast(@divTrunc(e - modulo(e, 3), 3)); // the first press seeds the scaler to the natural ENG exponent
        if (modulo(e, 3) == 0) {
            step += direction; // already on a triplen exponent: step on to the next boundary in the key's direction
        }
    }
    if (isCplx and getComplexRegisterPolarMode(REGISTER_X) != amPolar and
        (expStepOffTheLine(varReal34(regComplex34(REGISTER_X)), step) or expStepOffTheLine(varImag34(regComplex34(REGISTER_X)), step)))
    {
        step = register_tag.EXP_STEP_OFF; // too wide for the line: the tag stays as it is
    }
    // The usable step range is -7..+7; -8 (nibble 0) is the off sentinel and is
    // never set by stepping.
    if (step >= -7 and step <= 7) {
        // Set the nibble, then render and measure the real width of the fixed display.
        setRegisterTag(REGISTER_X, register_tag.withExpStep(getRegisterTag(REGISTER_X), step));
        updateDisplayValueX = 0;
        if (isCplx) {
            complex34ToDisplayString(regComplex34(REGISTER_X), tmpString, &numericFont, SCREEN_WIDTH - teWidth, NUMBER_OF_DISPLAY_DIGITS, LIMITEXP, FRONTSPACE, NOIRFRAC, @intCast(getComplexRegisterAngularMode(REGISTER_X)), @intFromBool(getComplexRegisterPolarMode(REGISTER_X) == amPolar), step);
        } else {
            real34ToDisplayString(reg34(REGISTER_X), getRegisterTag(REGISTER_X), tmpString, &numericFont, SCREEN_WIDTH - teWidth, NUMBER_OF_DISPLAY_DIGITS, LIMITEXP, FRONTSPACE, NOIRFRAC);
        }
        updateDisplayValueX = savedUpd;
        if (frontier_char_string.stringWidth(tmpString, &numericFont, false, true) > SCREEN_WIDTH - teWidth) {
            setRegisterTag(REGISTER_X, oldTag); // too wide for the line beside the TE prefix: refuse the step, the tag as it was
        }
    }
    frontier_radio_button_catalog.fnRefreshState(); // the integer conversion, and the step when it was kept
}

// CLENG: clears the fixed display exponent of every stack register, keeping their
// angle and Polar bits.
pub export fn fnEngExpClear(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (calcMode == CM_NIM) {
        fnCln(0);
    }
    const top: calcRegister_t = if (getSystemFlag(FLAG_SSIZE8) != 0) REGISTER_D else REGISTER_T;
    var regist: calcRegister_t = REGISTER_X;
    while (regist <= top) : (regist += 1) {
        setRegisterTag(regist, register_tag.withoutExpFixed(getRegisterTag(regist)));
    }
    if (option_unit_algebra) unitEngClear(); // the prefix the ENG keys stepped on a unit value
}

// <-ENG: steps X's shown exponent up by three, moving the radix left; the stored
// value is unchanged.
pub export fn fnEngExpLeft(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    engExpShift(1);
}

// ENG->: steps X's shown exponent down by three, moving the radix right; the
// stored value is unchanged.
pub export fn fnEngExpRight(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    engExpShift(-1);
}

pub export fn real34ToDisplayString(real34: *const real34_t, tag_in: u32, displayString: [*c]u8, font: *const font_t, maxWidth: i16, displayHasNDigits_in: i16, limitExponent: bool_t, frontSpace: bool_t, limitIrfrac_in: irfracOption_t) callconv(.c) void {
    var displayHasNDigits = displayHasNDigits_in;
    var limitIrfrac = limitIrfrac_in;
    var tag = tag_in;
    const savedDisplayFormatDigits = displayFormatDigits;
    const savedDisplayFormat = displayFormat;
    const ovrENG: bool = getSystemFlag(FLAG_ENGOVR) != 0;

    if (calcMode == CM_PEM) {
        displayFormat = DF_ALL;
        clearSystemFlag(@intCast(FLAG_ENGOVR));
    }

    const expFixedFlag = register_tag.expFixed(tag);
    engFixedActive = expFixedFlag and !abi.real34IsSpecial(real34) and !real34IsZero(real34);
    if (expFixedFlag) {
        engFixedExp = @as(i32, register_tag.expStep(tag)) * 3;
        tag = amNone; // a fixed real has no angle: the dispatch and the scalar path read it as amNone
    }
    tag = register_tag.withoutExpFixed(tag); // the angle dispatch below reads the angle bits alone

    // The fixed view ignores the global format: ENG, or UNIT when the global is
    // UNIT, at max(n, 12) digits, 19 under ALL.
    if (engFixedActive and calcMode != CM_PEM) {
        displayFormatDigits = if (displayFormat == DF_ALL) 19 else @max(displayFormatDigits, 12);
        displayFormat = if (displayFormat == DF_UN) DF_UN else DF_ENG;
    }

    if (displayFormat == DF_SF and checkHP()) {
        displayHasNDigits = 10;
    }

    while (true) {
        if (updateDisplayValueX != 0) {
            displayValueX[0] = 0;
        }
        if (tag == amNone) {
            real34ToDisplayString2(real34, displayString, displayHasNDigits, limitExponent, 0, frontSpace, isReal, limitIrfrac);
        } else {
            angle34ToDisplayString2(real34, @intCast(tag), displayString, displayHasNDigits, limitExponent, frontSpace, limitIrfrac);
        }
        if (!irfracFound) {
            limitIrfrac = NOIRFRAC; // the value stays the same when the digits are reduced, so the search is not repeated
        }

        if (displayFormat == DF_ALL or displayFormat == DF_SF) {
            if (displayHasNDigits == 2) {
                break;
            }
            displayHasNDigits -= 1;
        } else {
            if (displayFormatDigits == 0) {
                break;
            }
            displayFormatDigits -= 1;
        }
        if (!(frontier_char_string.stringWidth(displayString, font, true, true) > maxWidth)) break;
    }

    displayFormat = savedDisplayFormat;
    displayFormatDigits = savedDisplayFormatDigits;
    if (ovrENG) {
        setSystemFlag(@intCast(FLAG_ENGOVR));
    }
    engFixedActive = false;
}

// Formats the D.MS angle in regist for one screen line. Where it does not fit
// maxWidth in the standard font, the degrees are written with a ten exponent and
// fewer digits, without the digits of the minutes and seconds. The text of any
// other value stays as the caller wrote it. Returns standardFont for a D.MS angle
// wider than the line in numericFont, otherwise numericFont.
pub export fn dmsToScreenLine(regist: calcRegister_t, displayString: [*c]u8, maxWidth: i16) callconv(.c) *const font_t {
    if (getRegisterDataType(regist) != dtReal34 or getRegisterAngularMode(regist) != amDMS) {
        return &numericFont;
    }

    var digits: i16 = 34;
    while (true) {
        real34ToDisplayString(reg34(regist), amDMS, displayString, &standardFont, maxWidth, digits, LIMITEXP, FRONTSPACE, FULLIRFRAC);
        digits -= 1;
        if (digits < 2 or frontier_char_string.stringWidth(displayString, &standardFont, true, true) <= maxWidth) break;
    }
    return if (frontier_char_string.stringWidth(displayString, &numericFont, true, true) > maxWidth) &standardFont else &numericFont;
}

const isComplex: bool_t = 1;
const isReal: bool_t = 0;

// ===========================================================================
// angle34ToDisplayString2
// ===========================================================================
pub export fn angle34ToDisplayString2(angle34: *const real34_t, modeIn: u8, displayString: [*c]u8, displayHasNDigits: i16, limitExponent: bool_t, frontSpace: bool_t, limitIrfrac: irfracOption_t) callconv(.c) void {
    const mode: u8 = modeIn & @as(u8, @intCast(amAngleMask));
    if (mode == amDMS) {
        var degStr: [100]u8 = undefined;
        var m: u32 = undefined;
        var s: u32 = undefined;
        var fs: u32 = undefined;
        var sign: i16 = undefined;
        var angleDms: real_t = undefined;
        var degrees: real_t = undefined;
        var minutes: real_t = undefined;
        var seconds: real_t = undefined;

        if (real34IsInfinite(angle34) or real34IsNaN(angle34)) {
            real34ToDisplayString2(angle34, displayString, displayHasNDigits, limitExponent, 0, frontSpace, 1, limitIrfrac);
            _ = strcat(displayString, STD_DEGREE);
            return;
        }

        real34ToReal(angle34, &angleDms);

        sign = @intFromBool(realIsNegative(&angleDms));
        realSetPositiveSign(&angleDms);

        // Get the degrees
        const degreesOnly = realGetExponent(&angleDms) >= displayHasNDigits; // written with a ten exponent: the fraction stays in the degrees, no minutes and seconds
        if (degreesOnly) {
            realCopy(&angleDms, &degrees);
        } else {
            frontier_register_value_conversions.realToIntegralValue(&angleDms, &degrees, DEC_ROUND_DOWN, &ctxtReal39);
        }

        // Get the minutes
        realSubtract(&angleDms, &degrees, &angleDms, &ctxtReal39);
        realMultiply(&angleDms, const_60, &angleDms, &ctxtReal39);
        frontier_register_value_conversions.realToIntegralValue(&angleDms, &minutes, DEC_ROUND_DOWN, &ctxtReal39);

        // Get the seconds
        realSubtract(&angleDms, &minutes, &angleDms, &ctxtReal39);
        realMultiply(&angleDms, const_60, &angleDms, &ctxtReal39);
        frontier_register_value_conversions.realToIntegralValue(&angleDms, &seconds, DEC_ROUND_DOWN, &ctxtReal39);

        // Get the fractional seconds
        realSubtract(&angleDms, &seconds, &angleDms, &ctxtReal39);
        angleDms.exponent += 2; // angleDms = angleDms * 100

        frontier_register_value_conversions.realToIntegralValue(&angleDms, &angleDms, DEC_ROUND_HALF_UP, &ctxtReal39);
        fs = frontier_real_type.realToUint32C47(&angleDms, null);
        s = frontier_real_type.realToUint32C47(&seconds, null);
        m = frontier_real_type.realToUint32C47(&minutes, null);

        if (fs >= 100) {
            fs -= 100;
            s += 1;
        }
        if (s >= 60) {
            s -= 60;
            m += 1;
        }
        if (m >= 60) {
            m -= 60;
            realAdd(&degrees, const_1, &degrees, &ctxtReal39);
        }

        var tmp: real34_t = undefined;
        realToReal34(&degrees, &tmp);
        const savedDisplayFormatDigits = displayFormatDigits;
        const savedDisplayFormat = displayFormat;
        displayFormatDigits = 0;
        displayFormat = DF_ALL;
        const dmsValueStart: usize = if (updateDisplayValueX != 0) strlen(&displayValueX) else 0;
        real34ToDisplayString2(&tmp, &degStr, displayHasNDigits, limitExponent, 0, frontSpace, 1, limitIrfrac);
        if (updateDisplayValueX != 0) { // displayValueX takes the angle the line shows: (d x 360000 + m x 6000 + s x 100 + fs) / 360000
            var shown: real_t = undefined;
            var part: real_t = undefined;
            realMultiply(&degrees, const_360000, &shown, &ctxtReal75);
            int32ToReal(@intCast(m * 6000 + s * 100 + fs), &part);
            realAdd(&shown, &part, &shown, &ctxtReal75);
            if (sign != 0) {
                realSetNegativeSign(&shown);
            }
            realDivide(&shown, const_360000, &shown, &ctxtReal34);
            realToString(&shown, @as([*c]u8, &displayValueX) + dmsValueStart);
        }
        if (degStr[0] == ' ' and degStr[1] != 0) {
            _ = memmove(&degStr, @as([*c]u8, &degStr) + 1, strlen(&degStr));
        }
        displayFormatDigits = savedDisplayFormatDigits;
        displayFormat = savedDisplayFormat;

        // remove the '.' radix indicating it is a real
        frontier_char_string.stripTrailingRadix(&degStr);

        var tt: [4]u8 = undefined;
        radixMarkToString(&tt);

        const degreesLength = abi.fmtCStrN(displayString, "{s}{s}" ++ STD_DEGREE, .{ if (sign != 0) "-" else " ", std.mem.sliceTo(&degStr, 0) });
        const marks = displayString + degreesLength;
        if (degreesOnly) {
            abi.fmtCStr(marks, STD_RIGHT_SINGLE_QUOTE ++ STD_RIGHT_DOUBLE_QUOTE, .{});
        } else {
            abi.fmtCStr(marks, "{d: >2}" ++ STD_RIGHT_SINGLE_QUOTE ++ "{d: >2}{s}{d:0>2}" ++ STD_RIGHT_DOUBLE_QUOTE, .{ m, s, std.mem.sliceTo(&tt, 0), fs });
        }
    } else if (mode == amMultPi) {
        real34ToDisplayString2(angle34, displayString, displayHasNDigits, limitExponent, @intFromBool(mode == amSecond), frontSpace, isReal, limitIrfrac);
        _ = strcat(displayString, STD_SUP_pir);
    } else {
        real34ToDisplayString2(angle34, displayString, displayHasNDigits, limitExponent, @intFromBool(mode == amSecond), frontSpace, isReal, limitIrfrac);

        if (mode == amRadian or mode == amGrad or mode == amDegree or mode == amSecond) {
            _ = strcat(displayString, angularUnitGlyph(mode));
        } else {
            _ = strcat(displayString, "?");
            _ = sprintf(errorMessage, &commonBugScreenMessages[bugMsgValueFor], "angle34ToDisplayString2", @as(c_int, mode), "mode");
            frontier_error.displayBugScreen(errorMessage);
        }
    }
}

// ===========================================================================
// real34ToDisplayString2 (the core FIX/SCI/ENG/ALL/SIG/UN formatter)
// ===========================================================================
const MAX_DIGITS: i16 = 37;

const IrfracReplacement = struct {
    cnst: *const real_t,
    name: [*c]const u8,
    option: irfracOption_t,
};

fn irfracReplacements() [15]IrfracReplacement {
    return .{
        .{ .cnst = const_1, .name = "", .option = NOIRFRAC },
        .{ .cnst = const39_rt3, .name = STD_SQUARE_ROOT ++ STD_SUB_3, .option = LIMITIRFRAC },
        .{ .cnst = const39_root2, .name = STD_SQUARE_ROOT ++ STD_SUB_2, .option = LIMITIRFRAC },
        .{ .cnst = const39_pi, .name = STD_pi, .option = LIMITIRFRAC },
        .{ .cnst = const39_eE, .name = STD_EulerE, .option = LIGHTIRFRAC },
        .{ .cnst = const39_PHI, .name = STD_phi_m, .option = LIGHTIRFRAC },
        .{ .cnst = const39_rt5, .name = STD_SQUARE_ROOT ++ STD_SUB_5, .option = LIGHTIRFRAC },
        .{ .cnst = const39_rt7, .name = STD_SQUARE_ROOT ++ STD_SUB_7, .option = LIGHTIRFRAC },
        .{ .cnst = const39_rtpi, .name = STD_SQUARE_ROOT ++ STD_pi, .option = LIGHTIRFRAC },
        .{ .cnst = const39_1onpi, .name = oneOverPi, .option = LIGHTIRFRAC },
        .{ .cnst = const39_1oneE, .name = oneOverE, .option = LIGHTIRFRAC },
        .{ .cnst = const39_pisq, .name = "(" ++ STD_pi ++ STD_SUP_2 ++ STD_SPACE_HAIR ++ STD_SPACE_HAIR ++ ")", .option = FULLIRFRAC },
        .{ .cnst = const39_eEsq, .name = "(" ++ STD_EulerE ++ STD_SUP_2 ++ STD_SPACE_HAIR ++ STD_SPACE_HAIR ++ ")", .option = FULLIRFRAC },
        .{ .cnst = const39_1onpisq, .name = "(" ++ STD_pi ++ STD_SUP_MINUS ++ STD_SUP_2 ++ STD_SPACE_HAIR ++ STD_SPACE_HAIR ++ ")", .option = FULLIRFRAC },
        .{ .cnst = const39_1oneEsq, .name = "(" ++ STD_EulerE ++ STD_SUP_MINUS ++ STD_SUP_2 ++ STD_SPACE_HAIR ++ STD_SPACE_HAIR ++ ")", .option = FULLIRFRAC },
    };
}

// RADIX34_MARK_STRING is 2 bytes or 1; copies it into a NUL-terminated buffer the
// callers splice.
fn radixMarkToString(tt: *[4]u8) void {
    const radix = RADIX34_MARK_STRING();
    if (radix[1] != 1) {
        var i: usize = 0;
        while (radix[i] != 0) : (i += 1) {
            tt[i] = radix[i];
        }
        tt[i] = 0;
    } else {
        tt[0] = radix[0];
        tt[1] = 0;
    }
}

// Every render that writes a point borrows this. The C returns int32_t, which
// real34ToDisplayString2 narrows back into its uint8_t charIndex.
fn appendRadixMark(displayString: [*c]u8, charIndex: i32) i32 {
    var tt: [4]u8 = undefined;
    displayString[@intCast(charIndex)] = 0;
    radixMarkToString(&tt);
    _ = strcat(displayString, &tt);
    return charIndex + @as(i32, @intCast(strlen(&tt)));
}

/// The ALL-mode digit bounds once roundBcdAt has rounded at lastDigit and its carry reached roundedAt.
fn allRoundedAt(roundedAt: i16, firstDigit: *i16, lastDigit: *i16, numDigits: *i16, exponent: *i16) void {
    if (getSystemFlag(FLAG_SIGZEROS) != 0) { // TRL0 set: the zeros a round up leaves are shown digits
        if (roundedAt < firstDigit.*) { // 9.9999 rounds to 10.000: one digit more on the left, one less on the right
            firstDigit.* -= 1;
            lastDigit.* -= 1;
            exponent.* += 1;
        }
    } else {
        numDigits.* -= lastDigit.* - roundedAt;
        lastDigit.* = roundedAt;
        // Case when 9.9999 rounds to 10.0000
        if (lastDigit.* < firstDigit.*) {
            firstDigit.* -= 1;
            lastDigit.* = firstDigit.*;
            numDigits.* = 1;
            exponent.* += 1;
        }
    }
}

// SEPARATOR_RIGHT is 2 bytes, 1 byte or absent. charIndex is real34ToDisplayString2's
// uint8_t, which the C narrows the int32_t result back into.
fn appendSeparatorRight(displayString: [*c]u8, charIndex: u8) u8 {
    const sepRight = SEPARATOR_RIGHT();
    const sepLen: u8 = if (sepRight[0] != STD_NOCHAR) (if (sepRight[1] != STD_NOCHAR) 2 else 1) else 0;
    _ = frontier_char_string.xcopy(displayString + charIndex, sepRight, sepLen);
    return charIndex +% sepLen;
}

// SEPARATOR_LEFT is 2 bytes, 1 byte or absent; the fixed ENG view borrows it to
// group the integer part. Narrowed into charIndex exactly as appendSeparatorRight.
fn appendSeparatorLeft(displayString: [*c]u8, charIndex: u8) u8 {
    const sepLeft = SEPARATOR_LEFT();
    const sepLen: u8 = if (sepLeft[0] != STD_NOCHAR) (if (sepLeft[1] != STD_NOCHAR) 2 else 1) else 0;
    _ = frontier_char_string.xcopy(displayString + charIndex, sepLeft, sepLen);
    return charIndex +% sepLen;
}

// The ENG branch of real34ToDisplayString2 for a register with a fixed exponent:
// the rounded digits bcd[firstDigit..lastDigit] of a value whose leading digit sits
// at `exponent` are written at engFixedExp, the integer part grouped with
// SEPARATOR_LEFT and the fraction (leading zeros first, below one) with
// SEPARATOR_RIGHT, then the power of ten, or the SI prefix under UNIT. The key
// handler already refused a step too wide for the line. charIndex and valueIndex
// are the caller's, past the sign; valueStart is where this value's text starts in
// displayValueX, sign included.
fn renderEngFixed(bcd: [*c]const u8, firstDigit: i16, lastDigit: i16, exponent: i16, flag2To10: bool, displayString: [*c]u8, charIndex_in: u8, valueStart: u8, valueIndex_in: u8) void {
    var charIndex = charIndex_in;
    var valueIndex = valueIndex_in;
    const shownExp: i32 = engFixedExp;
    const intDigits: i32 = @as(i32, exponent) - engFixedExp + 1; // digits left of the radix in the value over ten to engFixedExp
    var pos: i32 = firstDigit;
    if (intDigits >= 1) {
        var d: i32 = 0;
        while (d < intDigits) : ({
            d += 1;
            pos += 1;
        }) {
            if (d != 0 and !GROUPLEFT_DISABLED() and GROUPWIDTH_LEFT() != 0 and @rem(intDigits - d, GROUPWIDTH_LEFT()) == 0) {
                charIndex = appendSeparatorLeft(displayString, charIndex);
            }
            const ch: u8 = if (pos <= lastDigit) '0' + bcd[@intCast(pos)] else '0';
            displayString[charIndex] = ch;
            charIndex +%= 1;
            if (updateDisplayValueX != 0) {
                displayValueX[valueIndex] = ch;
                valueIndex +%= 1;
            }
        }
    } else {
        displayString[charIndex] = '0';
        charIndex +%= 1;
        if (updateDisplayValueX != 0) {
            displayValueX[valueIndex] = '0';
            valueIndex +%= 1;
        }
    }
    charIndex = @truncate(@as(u32, @bitCast(appendRadixMark(displayString, charIndex))));
    if (updateDisplayValueX != 0) {
        displayValueX[valueIndex] = '.';
        valueIndex +%= 1;
    }
    // Leading zeros when the value is below one, grouped with the fraction.
    var f: i32 = 0;
    while (f < -intDigits) : (f += 1) {
        if (f != 0 and !GROUPRIGHT_DISABLED() and GROUPWIDTH_RIGHT() != 0 and @rem(f, GROUPWIDTH_RIGHT()) == 0) {
            charIndex = appendSeparatorRight(displayString, charIndex);
        }
        displayString[charIndex] = '0';
        charIndex +%= 1;
        if (updateDisplayValueX != 0) {
            displayValueX[valueIndex] = '0';
            valueIndex +%= 1;
        }
    }
    // The significant digits as the fraction, the grouping continuing from the leading zeros.
    while (pos <= lastDigit) : ({
        pos += 1;
        f += 1;
    }) {
        if (f != 0 and !GROUPRIGHT_DISABLED() and GROUPWIDTH_RIGHT() != 0 and @rem(f, GROUPWIDTH_RIGHT()) == 0) {
            charIndex = appendSeparatorRight(displayString, charIndex);
        }
        const ch: u8 = '0' + bcd[@intCast(pos)];
        displayString[charIndex] = ch;
        charIndex +%= 1;
        if (updateDisplayValueX != 0) {
            displayValueX[valueIndex] = ch;
            valueIndex +%= 1;
        }
    }
    displayString[charIndex] = 0;
    if (updateDisplayValueX != 0) {
        displayValueX[valueIndex] = 0;
    }
    if (shownExp != 0) {
        const valueTail: [*c]u8 = if (updateDisplayValueX != 0) @as([*c]u8, &displayValueX) + valueIndex else null;
        if (displayFormat == DF_UN) {
            frontier_addons.exponentToUnitDisplayString(shownExp, @intFromBool(flag2To10), displayString + charIndex, valueTail, 0); // UNIT shows the SI prefix
            if (updateDisplayValueX != 0 and flag2To10) {
                binaryPrefixToDisplayValue(@as([*c]u8, &displayValueX) + valueStart, shownExp);
            }
        } else {
            exponentToDisplayString(shownExp, displayString + charIndex, valueTail, 0); // ENG shows the power of ten
        }
    }
}

fn real34ToDisplayString2(real34_in: *const real34_t, displayString: [*c]u8, displayHasNDigits: i16, limitExponent: bool_t, noFix: bool_t, frontSpace: bool_t, complex: bool_t, limitIrfrac: irfracOption_t) void {
    var real34 = real34_in; // the 2TO10/UN path points it at the rescaled copy
    const exponentUNlimit1024max: i32 = if (getSystemFlag(FLAG_PFX_ALL) != 0) 7 else 5;
    // TRL0: when set, DF_SF and DF_ALL keep trailing significant zeros (and DF_SF
    // rounds at the sig boundary); when clear, no trailing zeros are emitted.
    // (defines.h FLAG_SIGZEROS)
    const forceSigZeroes: bool = getSystemFlag(FLAG_SIGZEROS) != 0;

    var charIndex: u8 = undefined;
    var valueIndex: u8 = undefined;
    var digitToRound: i16 = 0;
    var digitsToDisplay: i16 = 0;
    var numDigits: i16 = undefined;
    var digitPointer: i16 = undefined;
    var firstDigit: i16 = undefined;
    var lastDigit: i16 = undefined;
    var i: i16 = undefined;
    var digitCount: i16 = undefined;
    var digitsToTruncate: i16 = 0;
    var exponent: i16 = undefined;
    var roundedAt: i16 = undefined;
    var sign: i32 = undefined;
    var ovrSCI: bool = false;
    var ovrENG: bool = false;
    var firstDigitAfterPeriod: bool = true;
    var value34: real34_t = undefined;

    hp35Round10 = checkHP();

    var exponentUNlimit: i32 = 0;
    var flag2To10: bool = getSystemFlag(FLAG_2TO10) != 0;
    var flag2To10_baseunit_integer: bool = false;
    var tmpIp: real_t = undefined;
    var scaled34: real34_t = undefined;
    if (flag2To10 and displayFormat == DF_UN) {
        blk2to10: {
            var x: real_t = undefined;
            var xx: real_t = undefined;
            real34ToReal(real34, &x);

            if (if (engFixedActive) engFixedExp > 0 else realCompareAbsLessThan(&x, const_1024) == 0) {
                const neg: bool = realIsNegative(&x);
                if (neg) {
                    realSetPositiveSign(&x);
                }
                realCopy(&x, &xx);

                var c: realContext_t = ctxtReal39;
                var maxExponent: c_int = x.exponent + x.digits;
                c.digits = if (showmode()) 39 else minI(75, maxI(0, maxExponent) + nbrDispRealCtxDigits());
                WP34S_Ln(&x, &x, &c);
                maxExponent = x.exponent + x.digits;
                c.digits = if (showmode()) 39 else minI(75, maxI(0, maxExponent) + nbrDispRealCtxDigits());
                realDivide(&x, const39_ln2, &x, &c);
                x.exponent -= 1;

                frontier_register_value_conversions.realToIntegralValue(&x, &tmpIp, DEC_ROUND_DOWN, &c);
                var tmpx: i32 = frontier_real_type.realToInt32C47(&tmpIp, null);
                if (engFixedActive) {
                    tmpx = @divTrunc(engFixedExp, 3); // the fixed exponent names the prefix, whatever the size of the value
                }
                if (tmpx > exponentUNlimit1024max) {
                    // overRange
                    flag2To10 = false;
                    break :blk2to10;
                }
                exponentUNlimit = tmpx;
                int32ToReal(exponentUNlimit, &tmpIp);

                realDivide(const_1000, const_1024, &x, &ctxtReal39);
                realPower(&x, &tmpIp, &x, &ctxtReal39);
                realMultiply(&xx, &x, &x, &ctxtReal39);

                if (neg) {
                    realSetNegativeSign(&x);
                }
                c.digits = 34;
                c.round = DEC_ROUND_05UP;
                realPlus(&x, &x, &c); // 05UP at 34 digits, so realToReal34 takes the value exactly and the display rounds it once
                realToReal34(&x, &scaled34);
                real34 = &scaled34;
            } else {
                flag2To10_baseunit_integer = !engFixedActive;
                flag2To10 = false;
            }
        }
    }

    var value: real_t = undefined;

    irfracFound = false;
    if (limitIrfrac != NOIRFRAC) {
        if (getSystemFlag(FLAG_IRFRAC) != 0 and IrFractionsCurrentStatus != CF_OFF and !(real34CompareAbsLessThan(real34_in, const34_1e_24) != 0) and !(real34IsAnInteger(real34_in) != 0)) {
            const toleranceIrrational: *const real_t = const_1e_24;
            var valueReal: real_t = undefined;
            var valueRealAbs: real_t = undefined;
            const replacements = irfracReplacements();

            real34ToReal(real34_in, &valueReal);
            realCopyAbs(&valueReal, &valueRealAbs);
            for (0..replacements.len) |ridx| {
                const rep = replacements[ridx];
                if ((limitIrfrac >= rep.option and runningOnSimOrUSB()) or limitIrfrac == FULLIRFRAC) {
                    if (frontier_addons.checkForAndChange(displayString, &valueReal, &valueRealAbs, rep.cnst, toleranceIrrational, rep.name, frontSpace, complex) != 0) {
                        if (updateDisplayValueX != 0) {
                            // The fraction shown is the value: an integer and a ten
                            // exponent, so that two parts of 34 digits fit displayValueX.
                            const tenExponent = valueReal.exponent;
                            valueReal.exponent = 0;
                            realToString(&valueReal, @as([*c]u8, &displayValueX) + strlen(&displayValueX));
                            abi.fmtBufZ(displayValueX[strlen(&displayValueX)..], "E{d}", .{tenExponent});
                        }
                        IrFractionsCurrentStatus = CF_NORMAL;
                        irfracFound = true;
                        return;
                    }
                }
            }
        }
    }
    IrFractionsCurrentStatus = CF_NORMAL;

    // sigfig
    if (displayFormat == DF_SF) {
        exponent = @intCast(@as(i32, real34GetExponent(real34)) + @as(i32, real34Digits(real34)) - 1);
        if (absI(exponent) <= displayHasNDigits) {
            // C uses char[100] here; the SF reduce/skip walk can index a few
            // bytes past the real34ToString terminator (harmless stack reads in
            // C). Zero-initialize and oversize so those reads stay in-bounds and
            // see a terminator, keeping the algorithm's outcome identical.
            var tmpString100: [256]u8 = @splat(0);
            var reduced: real34_t = undefined;
            var tmp1: real_t = undefined;

            real34ToReal(real34, &tmp1);
            var c: realContext_t = ctxtReal39;
            c.digits = if (showmode()) 39 else nbrDispRealCtxDigits();
            if (forceSigZeroes and !(checkHP() and displayFormatDigits >= 9)) {
                const savedRoundingMode = roundingMode;
                if (polarTieDigits != 0 and !realIsZero(&tmp1)) {
                    var above: real_t = undefined;
                    var below: real_t = undefined;
                    var units: real_t = undefined;
                    realCopy(const_1, &units);
                    units.exponent = tmp1.exponent + tmp1.digits - polarTieDigits + 2; // 100 units of the last computed digit
                    realAdd(&tmp1, &units, &above, &ctxtReal39);
                    realSubtract(&tmp1, &units, &below, &ctxtReal39);
                    roundingMode = if (displayRoundingMode >= RM_UP) RM_DOWN else RM_HALF_UP;
                    roundToSignificantDigits(&above, &above, @as(u16, displayFormatDigits) + 1, &c);
                    roundToSignificantDigits(&below, &below, @as(u16, displayFormatDigits) + 1, &c);
                    if (!realCompareEqual(&above, &below)) { // a rounding boundary is between the two
                        polarNearTie = true;
                    }
                }
                roundingMode = displayRoundingMode;
                roundToSignificantDigits(&tmp1, &tmp1, @as(u16, displayFormatDigits) + 1, &c);
                roundingMode = savedRoundingMode;
            }
            realToReal34(&tmp1, &reduced);
            real34Reduce(&reduced, &reduced);
            real34ToString(&reduced, &tmpString100);
            var ii: i8 = 0;
            while (tmpString100[@intCast(ii)] != 0) {
                while (tmpString100[@intCast(ii)] == '0') {
                    ii += 1;
                }
                // Stop at the terminator: the zero-skip above lands on it when the
                // digits run out, and every scan below indexes from ii.
                if (tmpString100[@intCast(ii)] == 0) break;
                if (tmpString100[@intCast(ii)] == '.') {
                    ii += 1;
                    while (tmpString100[@intCast(ii)] == '0') {
                        ii += 1;
                    }
                    // TRL0 clear keeps full precision for the FIX stage to round; only TRL0 set truncates here.
                    if (tmpString100[@intCast(ii)] != 0 and forceSigZeroes) {
                        // Hold the sum wide and clamp it to the terminator:
                        // displayFormatDigits is not bounded by the digits present,
                        // and an i8 sum of the two wraps negative.
                        const string_length: i32 = @intCast(std.mem.sliceTo(&tmpString100, 0).len);
                        const digits_end: i32 = @as(i32, ii) + @as(i32, displayFormatDigits) + 1;
                        ii = @intCast(@min(digits_end, string_length));
                        var jj: i8 = ii;
                        while (tmpString100[@intCast(jj)] != 0 and tmpString100[@intCast(jj)] != 'E') {
                            jj += 1;
                        }
                        if (tmpString100[@intCast(jj)] == 'E') {
                            while (tmpString100[@intCast(jj)] != 0) {
                                tmpString100[@intCast(ii)] = tmpString100[@intCast(jj)];
                                jj += 1;
                                ii += 1;
                            }
                            tmpString100[@intCast(ii)] = 0;
                        }
                    }
                    break;
                } else {
                    ii += 1;
                }
            }
            stringToReal(&tmpString100, &value, &ctxtReal39);
        } else {
            real34ToReal(real34, &value);
        }
    } else {
        real34ToReal(real34, &value);
    }

    if (checkHP() and (if (displayFormat == DF_ALL) displayHasNDigits >= 10 else displayFormat == DF_SF and displayFormatDigits >= 9)) {
        // HP35 profile, 10 digits or more shown in ALL or SIG: the value to 10 digits, a tie rounded away from zero; roundBcdAt takes this step in the other formats
        var c: realContext_t = ctxtReal39;
        c.digits = 10;
        c.round = DEC_ROUND_HALF_UP;
        realPlus(&value, &value, &c);
    }

    realToReal34(&value, &value34);
    if (displayFormat == DF_SF) {
        real34Reduce(&value34, &value34);
    }
    if (real34IsNegative(real34)) {
        real34SetNegativeSign(&value34);
    }

    var tmpString100b: [100]u8 = undefined;
    const bcd: [*c]u8 = &tmpString100b;
    _ = memset(bcd, 0, @intCast(MAX_DIGITS));

    sign = real34GetCoefficient(&value34, bcd + 1);
    exponent = @intCast(real34GetExponent(&value34));

    digitPointer = 1;
    while (digitPointer <= MAX_DIGITS - 3) : (digitPointer += 1) {
        if (bcd[@intCast(digitPointer)] != 0) break;
    }

    if (digitPointer >= MAX_DIGITS - 2) {
        firstDigit = 0;
        lastDigit = 0;
        numDigits = 1;
        exponent = 0;
    } else {
        firstDigit = digitPointer;
        digitPointer = MAX_DIGITS - 3;
        while (digitPointer >= 1) : (digitPointer -= 1) {
            if (bcd[@intCast(digitPointer)] == 0) {
                exponent += 1;
            } else break;
        }
        lastDigit = digitPointer;
        numDigits = lastDigit - firstDigit;
        exponent += numDigits;
        numDigits += 1;
    }

    if (limitExponent != 0) {
        if (exponent > exponentLimit) {
            if (real34IsPositive(&value34)) {
                if (frontSpace != 0) {
                    _ = strcpy(displayString, " " ++ STD_LEFT_SINGLE_QUOTE ++ STD_INFINITY ++ STD_RIGHT_SINGLE_QUOTE);
                } else {
                    _ = strcpy(displayString, STD_LEFT_SINGLE_QUOTE ++ STD_INFINITY ++ STD_RIGHT_SINGLE_QUOTE);
                }
                if (updateDisplayValueX != 0) {
                    _ = strcpy(@as([*c]u8, &displayValueX) + strlen(&displayValueX), "9e9999");
                }
            } else if (real34IsNegative(&value34)) {
                _ = strcpy(displayString, "-" ++ STD_LEFT_SINGLE_QUOTE ++ STD_INFINITY ++ STD_RIGHT_SINGLE_QUOTE);
                if (updateDisplayValueX != 0) {
                    _ = strcpy(@as([*c]u8, &displayValueX) + strlen(&displayValueX), "-9e9999");
                }
            }
            return;
        } else if (exponent < -exponentLimit or (exponentHideLimit != 0 and exponent < -exponentHideLimit and frontier_softmenus.currentMenu() != -MNU_XXFCNS)) {
            if (real34IsPositive(&value34)) {
                _ = strcpy(displayString, STD_ALMOST_EQUAL ++ "0");
                if (updateDisplayValueX != 0) {
                    _ = strcpy(@as([*c]u8, &displayValueX) + strlen(&displayValueX), "0");
                }
            } else if (real34IsNegative(&value34)) {
                _ = strcpy(displayString, STD_ALMOST_EQUAL ++ "-0");
                if (updateDisplayValueX != 0) {
                    _ = strcpy(@as([*c]u8, &displayValueX) + strlen(&displayValueX), "-0");
                }
            }
            return;
        }
    }

    if (real34IsInfinite(&value34)) {
        if (real34IsNegative(&value34)) {
            _ = strcpy(displayString, "-" ++ STD_INFINITY);
            if (updateDisplayValueX != 0) {
                _ = strcpy(@as([*c]u8, &displayValueX) + strlen(&displayValueX), "-9e9999");
            }
        } else {
            _ = strcpy(displayString, " " ++ STD_INFINITY);
            if (updateDisplayValueX != 0) {
                _ = strcpy(@as([*c]u8, &displayValueX) + strlen(&displayValueX), "9e9999");
            }
        }
        return;
    }

    if (real34IsNaN(&value34)) {
        real34ToString(&value34, displayString);
        if (updateDisplayValueX != 0) {
            real34ToString(&value34, @as([*c]u8, &displayValueX) + strlen(&displayValueX));
        }
        return;
    }

    charIndex = 0;
    valueIndex = if (updateDisplayValueX != 0) @intCast(strlen(&displayValueX)) else 0;
    const valueStart = valueIndex;

    // ALL mode
    if (displayFormat == DF_ALL) {
        digitsToTruncate = @intCast(maxI(numDigits - displayHasNDigits, 0));
        numDigits -= digitsToTruncate;
        lastDigit -= digitsToTruncate;

        if (bcd[@intCast(lastDigit + 1)] == 9) {
            roundedAt = roundBcdAt(bcd, lastDigit, lastDigit + digitsToTruncate, sign != 0);
            // The dropped digits are cleared so the "Round the displayed number" step below does not bump the same digit a second time.
            _ = memset(bcd + @as(usize, @intCast(lastDigit + 1)), 0, @intCast(digitsToTruncate));
            allRoundedAt(roundedAt, &firstDigit, &lastDigit, &numDigits, &exponent);
        }

        if (noFix != 0 or exponent >= displayHasNDigits or
            exponent <= -displayHasNDigits or
            (displayFormatDigits != 0 and exponent < -@as(i32, displayFormatDigits)) or
            (displayFormatDigits == 0 and exponent < numDigits - displayHasNDigits))
        {
            digitsToDisplay = @intCast(minI(displayHasNDigits, numDigits - 1));
            digitToRound = @intCast(minI(firstDigit + digitsToDisplay, lastDigit));
            ovrSCI = getSystemFlag(FLAG_ENGOVR) == 0;
            ovrENG = getSystemFlag(FLAG_ENGOVR) != 0;
        } else {
            roundedAt = roundBcdAt(bcd, lastDigit, lastDigit + digitsToTruncate, sign != 0);
            allRoundedAt(roundedAt, &firstDigit, &lastDigit, &numDigits, &exponent);
            while (!forceSigZeroes and numDigits > 1 and bcd[@intCast(lastDigit)] == 0) {
                lastDigit -= 1;
                numDigits -= 1;
            }

            if (sign != 0) {
                displayString[charIndex] = '-';
                charIndex += 1;
                if (updateDisplayValueX != 0) {
                    displayValueX[valueIndex] = '-';
                    valueIndex += 1;
                }
            } else {
                if (frontSpace != 0) {
                    displayString[charIndex] = ' ';
                    charIndex += 1;
                }
            }

            if (exponent < 0) {
                displayString[charIndex] = '0';
                charIndex += 1;
                if (updateDisplayValueX != 0) {
                    displayValueX[valueIndex] = '0';
                    valueIndex += 1;
                }
                charIndex = @truncate(@as(u32, @bitCast(appendRadixMark(displayString, charIndex))));
                if (updateDisplayValueX != 0) {
                    displayValueX[valueIndex] = '.';
                    valueIndex += 1;
                }

                digitCount = 0;
                i = exponent + 1;
                while (i < 0) : ({
                    i += 1;
                    digitCount -= 1;
                }) {
                    if (digitCount != 0 and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == 0) {
                        charIndex = appendSeparatorRight(displayString, charIndex);
                    }
                    displayString[charIndex] = '0';
                    charIndex += 1;
                    if (updateDisplayValueX != 0) {
                        displayValueX[valueIndex] = '0';
                        valueIndex += 1;
                    }
                }

                digitPointer = firstDigit;
                while (digitPointer < firstDigit + @as(i16, @intCast(minI(@as(i32, displayHasNDigits) - 1 - exponent, numDigits)))) : ({
                    digitPointer += 1;
                    digitCount -= 1;
                }) {
                    if (digitCount != 0 and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == 0) {
                        charIndex = appendSeparatorRight(displayString, charIndex);
                    }
                    displayString[charIndex] = '0' + bcd[@intCast(digitPointer)];
                    charIndex += 1;
                    if (updateDisplayValueX != 0) {
                        displayValueX[valueIndex] = '0' + bcd[@intCast(digitPointer)];
                        valueIndex += 1;
                    }
                }
            } else {
                digitCount = exponent;
                digitPointer = firstDigit;
                while (digitPointer <= lastDigit + @as(i16, @intCast(maxI(exponent - numDigits + 1, 0)))) : ({
                    digitPointer += 1;
                    digitCount -= 1;
                }) {
                    if (digitCount != -1 and digitCount != exponent and GROUPWIDTH_(digitCount) != 0 and IS_SEPARATOR_(digitCount) and (GROUP1_OVFL(digitCount, exponent) == 0 or bcd[@intCast(digitPointer - 1)] >= GROUP1_OVFL(digitCount, exponent) + 1)) {
                        _ = frontier_char_string.xcopy(displayString + charIndex, SEPARATOR_(digitCount), 2);
                        charIndex +%= 2;
                    }
                    if (digitPointer <= lastDigit) {
                        displayString[charIndex] = '0' + bcd[@intCast(digitPointer)];
                        charIndex += 1;
                        if (updateDisplayValueX != 0) {
                            displayValueX[valueIndex] = '0' + bcd[@intCast(digitPointer)];
                            valueIndex += 1;
                        }
                    } else {
                        displayString[charIndex] = '0';
                        charIndex += 1;
                        if (updateDisplayValueX != 0) {
                            displayValueX[valueIndex] = '0';
                            valueIndex += 1;
                        }
                    }
                    if (digitCount == 0) {
                        charIndex = @truncate(@as(u32, @bitCast(appendRadixMark(displayString, charIndex))));
                        if (updateDisplayValueX != 0) {
                            displayValueX[valueIndex] = '.';
                            valueIndex += 1;
                        }
                    }
                }
            }

            displayString[charIndex] = 0;
            if (updateDisplayValueX != 0) {
                displayValueX[valueIndex] = 0;
            }
            return;
        }
    }

    // FIX / SIG / 2to10-baseunit-integer mode
    if (displayFormat == DF_FIX or displayFormat == DF_SF or flag2To10_baseunit_integer) {
        if (noFix != 0 or exponent >= (if (checkHP()) @as(i16, 11) else displayHasNDigits) or
            ((displayFormat == DF_SF) and (exponent < (if (getSystemFlag(FLAG_ENGOVR) != 0) @as(i16, -2) else -3))) or
            ((displayFormat != DF_SF) and (exponent < -@as(i32, displayFormatDigits))) or
            (displayFormat == DF_SF and exponent - @as(i32, displayFormatDigits) < -(if (checkHP()) @as(i32, 11) else displayHasNDigits)) or
            (displayFormat == DF_SF and !checkHP() and exponent - @as(i32, displayFormatDigits) > @as(i32, GROUPWIDTH_LEFT1())))
        {
            digitsToDisplay = @intCast(minI(displayFormatDigits, (if (checkHP()) @as(i16, 11) else displayHasNDigits) - 1));
            digitToRound = @intCast(minI(firstDigit + digitsToDisplay, lastDigit));
            ovrSCI = getSystemFlag(FLAG_ENGOVR) == 0;
            ovrENG = getSystemFlag(FLAG_ENGOVR) != 0;
        } else fix: {
            var displayFormatDigits_Active: u8 = undefined;
            if (displayFormat == DF_SF) {
                displayFormatDigits_Active = @intCast(minI(maxI((@as(i32, displayFormatDigits) + 1) - exponent - 1, 0), 255));
            } else {
                displayFormatDigits_Active = displayFormatDigits;
            }
            digitsToTruncate = @intCast(maxI(numDigits - @as(i32, displayFormatDigits_Active) - exponent - 1, 0));
            numDigits -= digitsToTruncate;
            lastDigit -= digitsToTruncate;

            if (displayFormat == DF_SF and firstDigit + @as(i16, displayFormatDigits) <= 34 and forceSigZeroes) {
                digitToRound = firstDigit + @as(i16, displayFormatDigits);
            } else {
                digitToRound = lastDigit;
            }

            roundedAt = roundBcdAt(bcd, digitToRound, lastDigit + digitsToTruncate, sign != 0);
            if (displayFormat == DF_SF) {
                numDigits -= digitToRound - roundedAt;
            }
            digitToRound = roundedAt;
            if (displayFormat == DF_SF and forceSigZeroes) {
                lastDigit = digitToRound;
            }
            if (digitToRound < firstDigit) {
                firstDigit -= 1;
                lastDigit = firstDigit;
                numDigits = 1;
                if (displayFormat == DF_SF) {
                    displayFormatDigits_Active -%= 1;
                }
                exponent += 1;
                if (displayFormat == DF_FIX and !checkHP() and exponent >= displayHasNDigits) { // the rounding took the integer part past its limit: the exponent form, as for any larger number
                    digitsToTruncate = 0; // the value is rounded already, and the dropped digits are not read again
                    digitsToDisplay = @intCast(minI(displayFormatDigits, displayHasNDigits - 1));
                    digitToRound = @intCast(minI(firstDigit + digitsToDisplay, lastDigit));
                    ovrSCI = getSystemFlag(FLAG_ENGOVR) == 0;
                    ovrENG = getSystemFlag(FLAG_ENGOVR) != 0;
                    break :fix;
                }
            }

            if (displayFormat == DF_SF and !forceSigZeroes) { // no-zero: a kept decimal the rounding leaves as 0 is a trailing zero as well
                while (lastDigit > firstDigit and lastDigit > firstDigit + exponent and bcd[@intCast(lastDigit)] == 0) {
                    lastDigit -= 1;
                }
            }

            if (displayFormat == DF_SF and forceSigZeroes) {
                if ((@as(i32, displayFormatDigits) + 1) - exponent - 1 < 0) {
                    digitCount = firstDigit + @as(i16, displayFormatDigits) + 1;
                    while (digitCount <= 34) : (digitCount += 1) {
                        bcd[@intCast(digitCount)] = 0;
                    }
                }
            }

            if (sign != 0) {
                displayString[charIndex] = '-';
                charIndex += 1;
                if (updateDisplayValueX != 0) {
                    displayValueX[valueIndex] = '-';
                    valueIndex += 1;
                }
            } else {
                if (frontSpace != 0) {
                    displayString[charIndex] = ' ';
                    charIndex += 1;
                }
            }

            if (exponent < 0) {
                displayString[charIndex] = '0';
                charIndex += 1;
                if (updateDisplayValueX != 0) {
                    displayValueX[valueIndex] = '0';
                    valueIndex += 1;
                }
                charIndex = @truncate(@as(u32, @bitCast(appendRadixMark(displayString, charIndex))));
                if (updateDisplayValueX != 0) {
                    displayValueX[valueIndex] = '.';
                    valueIndex += 1;
                }

                digitCount = 0;
                i = exponent + 1;
                while (i < 0) : ({
                    i += 1;
                    digitCount -= 1;
                }) {
                    if (digitCount != 0 and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == 0) {
                        charIndex = appendSeparatorRight(displayString, charIndex);
                    }
                    displayString[charIndex] = '0';
                    charIndex += 1;
                    if (updateDisplayValueX != 0) {
                        displayValueX[valueIndex] = '0';
                        valueIndex += 1;
                    }
                }

                digitPointer = firstDigit;
                while (digitPointer <= lastDigit) : ({
                    digitPointer += 1;
                    digitCount -= 1;
                }) {
                    if (digitCount != 0 and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == 0) {
                        charIndex = appendSeparatorRight(displayString, charIndex);
                    }
                    displayString[charIndex] = '0' + bcd[@intCast(digitPointer)];
                    charIndex += 1;
                    if (updateDisplayValueX != 0) {
                        displayValueX[valueIndex] = '0' + bcd[@intCast(digitPointer)];
                        valueIndex += 1;
                    }
                }

                var zerosAfter: i32 = @as(i32, displayFormatDigits_Active) + exponent + 1 - numDigits;
                if (displayFormat == DF_SF and !forceSigZeroes) {
                    zerosAfter = 0; // no-zero: emit no trailing fractional zeros
                }
                i = 1;
                while (i <= zerosAfter) : ({
                    i += 1;
                    digitCount -= 1;
                }) {
                    if (!GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == 0) {
                        charIndex = appendSeparatorRight(displayString, charIndex);
                    }
                    displayString[charIndex] = '0';
                    charIndex += 1;
                    if (updateDisplayValueX != 0) {
                        displayValueX[valueIndex] = '0';
                        valueIndex += 1;
                    }
                }
            } else {
                digitCount = exponent;
                digitPointer = firstDigit;
                var fixLoopEnd: i16 = firstDigit + exponent + @as(i16, displayFormatDigits_Active);
                if (displayFormat == DF_SF and !forceSigZeroes) {
                    // no-zero: stop at the last significant digit, never before the integer part
                    fixLoopEnd = @intCast(minI(fixLoopEnd, maxI(lastDigit, firstDigit + exponent)));
                }
                while (digitPointer <= fixLoopEnd) : ({
                    digitPointer += 1;
                    digitCount -= 1;
                }) {
                    if (digitCount != -1 and digitCount != exponent and GROUPWIDTH_(digitCount) != 0 and IS_SEPARATOR_(digitCount) and (GROUP1_OVFL(digitCount, exponent) == 0 or bcd[@intCast(digitPointer - 1)] >= GROUP1_OVFL(digitCount, exponent) + 1)) {
                        _ = frontier_char_string.xcopy(displayString + charIndex, SEPARATOR_(digitCount), 2);
                        charIndex +%= 2;
                    }
                    if (digitPointer <= lastDigit) {
                        displayString[charIndex] = '0' + bcd[@intCast(digitPointer)];
                        charIndex += 1;
                        if (updateDisplayValueX != 0) {
                            displayValueX[valueIndex] = '0' + bcd[@intCast(digitPointer)];
                            valueIndex += 1;
                        }
                    } else {
                        displayString[charIndex] = '0';
                        charIndex += 1;
                        if (updateDisplayValueX != 0) {
                            displayValueX[valueIndex] = '0';
                            valueIndex += 1;
                        }
                    }
                    if (digitCount == 0) {
                        charIndex = @truncate(@as(u32, @bitCast(appendRadixMark(displayString, charIndex))));
                        if (updateDisplayValueX != 0) {
                            displayValueX[valueIndex] = '.';
                            valueIndex += 1;
                        }
                    }
                }
            }

            displayString[charIndex] = 0;
            if (updateDisplayValueX != 0) {
                displayValueX[valueIndex] = 0;
            }
            return;
        }
    }

    // SCI mode
    if (ovrSCI or displayFormat == DF_SCI) {
        if (!ovrSCI) {
            digitsToDisplay = displayFormatDigits;
            digitToRound = @intCast(minI(firstDigit + @as(i16, displayFormatDigits), lastDigit));
        }
        emitSciDigits(bcd, firstDigit, lastDigit + digitsToTruncate, numDigits, exponent, @intFromBool(sign != 0), digitToRound, digitsToDisplay, frontSpace, if ((displayFormat == DF_SF or displayFormat == DF_ALL) and !forceSigZeroes) STRIP_TRAILING_ZEROS else KEEP_TRAILING_ZEROS, displayString);
        return;
    }

    // ENG / UN mode
    if (ovrENG or displayFormat == DF_ENG or displayFormat == DF_UN) {
        if (!ovrENG) {
            digitsToDisplay = displayFormatDigits;
            digitToRound = @intCast(minI(firstDigit + digitsToDisplay, lastDigit));
        }
        // The fixed view keeps the integer digits at the forced exponent and rounds
        // the fraction to displayFormatDigits+1 significant figures, keeping more only
        // where the forced exponent's integer part needs them, so no leading digit is
        // fabricated.
        if (engFixedActive) {
            const fixedIntDigits: i32 = @as(i32, exponent) - engFixedExp + 1;
            const keep: i32 = maxI(fixedIntDigits, @as(i32, displayFormatDigits) + 1);
            digitsToDisplay = @truncate(keep);
            digitToRound = @truncate(minI(firstDigit + keep - 1, lastDigit));
        }

        roundedAt = roundBcdAt(bcd, digitToRound, lastDigit + digitsToTruncate, sign != 0);

        // Ensure rounding before the radix mark for DSP 0 & DSP 1
        bcd[@intCast(digitToRound + 1)] = 0;
        bcd[@intCast(digitToRound + 2)] = 0;

        numDigits -= digitToRound - roundedAt;
        digitToRound = roundedAt;

        if (engFixedActive) {
            lastDigit = digitToRound; // rounded to the display digits, so the digits stop at the rounded one and the fixed view fits
        }

        // Case when 9.9999 rounds to 10.0000
        if (digitToRound < firstDigit) {
            firstDigit -= 1;
            numDigits = 1;
            exponent += 1;
        }

        // SIG and ALL without TRL0: clamp to the significant digits (ignore noise
        // past numDigits), then drop trailing zeros left by the value or by rounding.
        if ((displayFormat == DF_SF or displayFormat == DF_ALL) and !forceSigZeroes) {
            if (digitsToDisplay > numDigits - 1) {
                digitsToDisplay = numDigits - 1;
            }
            while (digitsToDisplay > 0 and bcd[@intCast(firstDigit + digitsToDisplay)] == 0) {
                digitsToDisplay -= 1;
            }
        }

        if (sign != 0) {
            displayString[charIndex] = '-';
            charIndex += 1;
            if (updateDisplayValueX != 0) {
                displayValueX[valueIndex] = '-';
                valueIndex += 1;
            }
        } else {
            if (frontSpace != 0) {
                displayString[charIndex] = ' ';
                charIndex += 1;
            }
        }

        if (engFixedActive) {
            renderEngFixed(bcd, firstDigit, lastDigit, exponent, flag2To10, displayString, charIndex, valueStart, valueIndex);
            return;
        }
        displayString[charIndex] = '0' + bcd[@intCast(firstDigit)];
        charIndex += 1;
        if (updateDisplayValueX != 0) {
            displayValueX[valueIndex] = '0' + bcd[@intCast(firstDigit)];
            valueIndex += 1;
        }
        firstDigit += 1;
        numDigits -= 1;
        digitsToDisplay -= 1;
        while (modulo(exponent, 3) != 0) {
            exponent -= 1;
            displayString[charIndex] = '0' + bcd[@intCast(firstDigit)];
            charIndex += 1;
            if (updateDisplayValueX != 0) {
                displayValueX[valueIndex] = '0' + bcd[@intCast(firstDigit)];
                valueIndex += 1;
            }
            firstDigit += 1;
            numDigits -= 1;
            digitsToDisplay -= 1;
        }

        if (flag2To10 and displayFormat == DF_UN) {
            while (exponent != exponentUNlimit * 3) {
                if (exponent > exponentUNlimit * 3) {
                    exponent -= 1;
                } else if (exponent < exponentUNlimit * 3) {
                    exponent += 1;
                }
                displayString[charIndex] = '0' + bcd[@intCast(firstDigit)];
                charIndex += 1;
                if (updateDisplayValueX != 0) {
                    displayValueX[valueIndex] = '0' + bcd[@intCast(firstDigit)];
                    valueIndex += 1;
                }
                firstDigit += 1;
                numDigits -= 1;
                digitsToDisplay -= 1;
            }
        }

        charIndex = @truncate(@as(u32, @bitCast(appendRadixMark(displayString, charIndex))));
        if (updateDisplayValueX != 0) {
            displayValueX[valueIndex] = '.';
            valueIndex += 1;
        }

        digitCount = -1;
        digitPointer = firstDigit;
        while (digitPointer < firstDigit + @as(i16, @intCast(minI(numDigits, digitsToDisplay + 1)))) : ({
            digitPointer += 1;
            digitCount -= 1;
        }) {
            if (!firstDigitAfterPeriod and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT())))))) - 1) {
                charIndex = appendSeparatorRight(displayString, charIndex);
            } else {
                firstDigitAfterPeriod = false;
            }
            displayString[charIndex] = '0' + bcd[@intCast(digitPointer)];
            charIndex += 1;
            if (updateDisplayValueX != 0) {
                displayValueX[valueIndex] = '0' + bcd[@intCast(digitPointer)];
                valueIndex += 1;
            }
        }

        digitPointer = 0;
        while (digitPointer <= digitsToDisplay - @as(i16, @intCast(maxI(0, numDigits)))) : ({
            digitPointer += 1;
            digitCount -= 1;
        }) {
            if (!firstDigitAfterPeriod and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT())))))) - 1) {
                charIndex = appendSeparatorRight(displayString, charIndex);
            } else {
                firstDigitAfterPeriod = false;
            }
            displayString[charIndex] = '0';
            charIndex += 1;
            if (updateDisplayValueX != 0) {
                displayValueX[valueIndex] = '0';
                valueIndex += 1;
            }
        }

        displayString[charIndex] = 0;
        if (updateDisplayValueX != 0) {
            displayValueX[valueIndex] = 0;
        }

        if (exponent != 0) {
            if (displayFormat != DF_UN) {
                if (updateDisplayValueX != 0) {
                    exponentToDisplayString(exponent, displayString + charIndex, @as([*c]u8, &displayValueX) + valueIndex, 0);
                } else {
                    exponentToDisplayString(exponent, displayString + charIndex, null, 0);
                }
            } else {
                frontier_addons.exponentToUnitDisplayString(exponent, @intFromBool(flag2To10), displayString + charIndex, if (updateDisplayValueX != 0) @as([*c]u8, &displayValueX) + valueIndex else null, 0);
                if (updateDisplayValueX != 0 and flag2To10) {
                    binaryPrefixToDisplayValue(@as([*c]u8, &displayValueX) + valueStart, exponent);
                }
            }
        }
    }
}

// ===========================================================================
// complex34ToDisplayString / complex34ToDisplayString2 / strPrepend
// ===========================================================================
pub export fn complex34ToDisplayString(complex34: *const complex34_t, displayString: [*c]u8, font: *const font_t, maxWidth: i16, displayHasNDigits_in: i16, limitExponent: bool_t, frontSpace: bool_t, limitIrfrac: irfracOption_t, tagAngle: u16, tagPolar: bool_t, expStep: i16) callconv(.c) void {
    var displayHasNDigits = displayHasNDigits_in;
    const savedDisplayFormatDigits = displayFormatDigits;
    const saveddisplayFormat = displayFormat;

    // The fixed view ignores the global format: ENG, or UNIT when the global is
    // UNIT, at max(n, 4) digits, 6 under ALL.
    if (expStep != register_tag.EXP_STEP_OFF) {
        displayFormatDigits = if (displayFormat == DF_ALL) 6 else @max(displayFormatDigits, 4);
        displayFormat = if (displayFormat == DF_UN) DF_UN else DF_ENG;
    }

    const digitWidth: i16 = frontier_char_string.stringWidth("0", font, false, false);

    if (updateDisplayValueX != 0) {
        displayValueX[0] = 0;
    }

    // One cache for the whole rendering pass: the overflow retry below re-renders the same complex value, and the polar
    // form it asks for a second time is exactly the one already computed.
    var cache: abi.RectToPolarCache = .{ .valid = false, .digits = 0, .round = 0, .real = undefined, .imag = undefined, .mag = undefined, .theta = undefined };

    var miss: [2]IrfracMiss = @splat(.{}); // the real part or magnitude, and the imaginary part or angle

    complex34ToDisplayString2(complex34, displayString, displayHasNDigits, limitExponent, frontSpace, tagAngle, tagPolar, expStep, limitIrfrac, &cache, &miss);
    var noFix: bool = false;
    var overflow: i16 = frontier_char_string.stringWidth(displayString, font, true, true) - maxWidth;
    while (overflow > 0) {
        const overflowDigits: i16 = @intCast(maxI(@divTrunc(@divTrunc(@as(i32, overflow), digitWidth), 4), 1));

        if (displayHasNDigits == 2) {
            break;
        }

        if (displayFormat == DF_ALL) {
            displayHasNDigits = @intCast(maxI(displayHasNDigits - overflowDigits, 2));
        } else {
            if (displayFormat == DF_FIX) {
                if (displayFormatDigits == 0 or noFix) {
                    noFix = true;
                    displayHasNDigits = @intCast(maxI(displayHasNDigits - overflowDigits, 2));
                    displayFormatDigits = @intCast(minI(displayHasNDigits - 1, savedDisplayFormatDigits));
                } else {
                    displayFormatDigits = @intCast(maxI(@as(i32, displayFormatDigits) - overflowDigits, 0));
                }
            } else if (expStep != register_tag.EXP_STEP_OFF) {
                // The fixed view shrinks toward zero digits to fit, never dropping to
                // ALL; a step too wide even at zero was refused by the key handler.
                displayFormatDigits = @intCast(maxI(@as(i32, displayFormatDigits) - overflowDigits, 0));
                if (displayFormatDigits == 0) {
                    break;
                }
            } else {
                displayFormatDigits = @intCast(maxI(@as(i32, displayFormatDigits) - overflowDigits, 3));
                if (displayFormatDigits == 3) {
                    displayFormat = DF_ALL;
                }
            }
        }

        if (updateDisplayValueX != 0) {
            displayValueX[0] = 0;
        }

        complex34ToDisplayString2(complex34, displayString, displayHasNDigits, limitExponent, frontSpace, tagAngle, tagPolar, expStep, limitIrfrac, &cache, &miss);
        overflow = frontier_char_string.stringWidth(displayString, font, true, true) - maxWidth;
    }

    displayFormatDigits = savedDisplayFormatDigits;
    displayFormat = saveddisplayFormat;
}

fn strPrepend_strlen16(p: [*c]const u8) i16 {
    var n: i16 = 0;
    while (p[@intCast(n)] != 0) : (n += 1) {}
    return n;
}

pub export fn strPrepend(dest: [*c]u8, prefix: [*c]const u8) callconv(.c) void {
    const plen: i16 = strPrepend_strlen16(prefix);
    if (plen == 0 or plen > 20) {
        return;
    }
    var dlen: i16 = strPrepend_strlen16(dest);
    var k: i16 = 0;
    while (k < plen) : (k += 1) {
        dest[@intCast(dlen)] = ' ';
        dlen += 1;
    }
    dest[@intCast(dlen)] = 0;

    var jj: i16 = dlen - 1;
    while (jj - plen >= 0) : (jj -= 1) {
        dest[@intCast(jj)] = dest[@intCast(jj - plen)];
    }
    var ii: i16 = plen - 1;
    while (ii >= 0) : (ii -= 1) {
        dest[@intCast(ii)] = prefix[@intCast(ii)];
    }
}

/// Rounds a polar magnitude or angle computed at 39 digits to POLAR_DISPLAY_KEPT_DIGITS,
/// by RM.
pub export fn polarRound(value: *real_t) callconv(.c) void {
    if (realIsZero(value)) return; // realPlus clears the sign of -0
    var c: realContext_t = ctxtReal39;
    c.digits = POLAR_DISPLAY_KEPT_DIGITS;
    c.round = ctxtReal34.round; // RM, the mode of a result written into a register
    realPlus(value, value, &c);
}

fn complex34ToDisplayString2(complex34: *const complex34_t, displayString: [*c]u8, displayHasNDigits: i16, limitExponent: bool_t, frontSpace: bool_t, tagAngle: u16, tagPolar: bool_t, expStep: i16, limitIrfrac: irfracOption_t, cache: *abi.RectToPolarCache, miss: *[2]IrfracMiss) void {
    const imagOffset: i16 = 100;
    var real34_: real34_t = undefined;
    var imag34: real34_t = undefined;
    var absimag34: real34_t = undefined;
    var z: abi.Complex = undefined;
    // The width reduction lowers displayFormatDigits; a value computed at 39 digits is
    // not computed again at fewer.
    var polarAt39 = polarDisplayAt39() or (cache.valid and cache.digits == 39);
    const valueXLength = strlen(&displayValueX);

    polarFormat: while (true) {
        if (tagPolar != 0) {
            real34ToReal(varReal34(complex34), &z.Real);
            real34ToReal(varImag34(complex34), &z.Imag);

            var c: realContext_t = ctxtReal39;
            // Compute the polar form at a fixed display precision and not at one scaled by the operands' exponent: hypot and
            // atan2 are well conditioned, so this reproduces the display exactly at every magnitude while the repeated-input
            // calls hit the cache. SHOW keeps its full 39 digits. polar_display_cov gates any narrowing of the constant.
            c.digits = minI(@as(i32, displayHasNDigits) + 2, if (showmode()) 39 else POLAR_DISPLAY_COMPUTE_DIGITS);
            if (polarAt39) {
                c.digits = 39;
            }
            polarTieStart(@intCast(c.digits)); // a value near a rounding boundary is computed again at 39 digits
            realRectangularToPolarCached(&z, z.mag(), z.arg(), &c, cache); // the argument in radian
            // convertAngleFromTo runs at the same c.digits; radian->grad (x 200/pi) is its worst case and stays inside it.
            frontier_conversion_angles.convertAngleFromTo(z.arg(), amRadian, if (tagAngle == amNone) currentAngularMode else @intCast(tagAngle), &c);

            if (c.digits == 39 and !showmode()) {
                polarRound(z.mag());
                polarRound(z.arg());
            }
            realToReal34(z.mag(), &real34_);
            realToReal34(z.arg(), &imag34);
        } else {
            real34Copy(varReal34(complex34), &real34_);
            real34Copy(varImag34(complex34), &imag34);
        }

        // A fixed exponent on a complex shows the real and imaginary parts
        // (rectangular), or the magnitude (polar), at that one exponent; the polar
        // angle is never scaled.
        const cplxExpOn = expStep != register_tag.EXP_STEP_OFF;
        if (cplxExpOn) {
            engFixedExp = @as(i32, expStep) * 3;
        }
        engFixedActive = cplxExpOn and !abi.real34IsSpecial(&real34_) and !real34IsZero(&real34_);
        real34ToDisplayString2(&real34_, displayString, displayHasNDigits, limitExponent, 0, frontSpace, isComplex, miss[0].limitAfter(&real34_, limitIrfrac));
        miss[0].note(&real34_, limitIrfrac);
        engFixedActive = false;
        if (updateDisplayValueX != 0) {
            if (tagPolar != 0) {
                _ = strcat(&displayValueX, "j");
            } else {
                _ = strcat(&displayValueX, "i");
            }
        }

        const savedUpdateDisplayValueX = updateDisplayValueX;
        updateDisplayValueX = @intFromBool(updateDisplayValueX != 0 and tagPolar == 0); // the polar angle is written into displayValueX by angle34ToDisplayString2 below
        engFixedActive = cplxExpOn and tagPolar == 0 and !abi.real34IsSpecial(&imag34) and !real34IsZero(&imag34);
        real34ToDisplayString2(&imag34, displayString + @as(usize, @intCast(imagOffset)), displayHasNDigits, limitExponent, 0, @intFromBool(FRONTSPACE == 0), isComplex, miss[1].limitAfter(&imag34, limitIrfrac));
        miss[1].note(&imag34, limitIrfrac);
        engFixedActive = false;
        updateDisplayValueX = savedUpdateDisplayValueX;

        if (!real34IsZero(&real34_) and strncmp(displayString + @as(usize, @intCast(imagOffset)), STD_ALMOST_EQUAL, 2) == 0) {
            displayString[@intCast(imagOffset)] = STD_NOCHAR;
            displayString[@intCast(imagOffset + 1)] = STD_NOCHAR;
            if (strncmp(displayString, STD_ALMOST_EQUAL, 2) != 0) {
                strPrepend(displayString, STD_ALMOST_EQUAL);
            }
        }

        if (tagPolar != 0) {
            _ = strcat(displayString, STD_SPACE_4_PER_EM ++ STD_MEASURED_ANGLE ++ STD_SPACE_4_PER_EM);
            const kk: u16 = @intCast(stringByteLength(displayString));
            angle34ToDisplayString2(&imag34, @intCast(if (tagAngle == amNone) @as(angularMode_t, currentAngularMode) else @as(angularMode_t, @intCast(tagAngle))), displayString + kk, displayHasNDigits, limitExponent, 0, miss[1].limitAfter(&imag34, limitIrfrac));
            if (strncmp(displayString + kk, STD_ALMOST_EQUAL, 2) == 0) {
                displayString[kk] = STD_NOCHAR;
                displayString[kk + 1] = STD_NOCHAR;
            }
            if (polarTieEnd()) {
                polarAt39 = true;
                displayValueX[valueXLength] = 0; // the first formatting appended to displayValueX
                continue :polarFormat;
            }
        } else {
            if (strncmp(displayString + @as(usize, @intCast(stringByteLength(displayString) - 2)), STD_SPACE_HAIR, 2) != 0) {
                _ = strcat(displayString, STD_SPACE_HAIR);
            }

            if (real34IsZero(&real34_) and !real34IsNegative(&real34_) and !real34IsZero(&imag34)) {
                displayString[0] = 0;
            } else {
                var iidx: i16 = imagOffset;
                var imagNegative: bool = false;
                while (iidx < imagOffset + @as(i16, @intCast(minI(4, stringByteLength(displayString + @as(usize, @intCast(imagOffset))))))) {
                    if (displayString[@intCast(iidx)] >= '0' and displayString[@intCast(iidx)] <= '9') {
                        break;
                    }
                    if (displayString[@intCast(iidx)] == '-') {
                        displayString[@intCast(iidx)] = STD_NOCHAR;
                        _ = strcat(displayString, "-");
                        imagNegative = true;
                        break;
                    }
                    iidx = imagOffset + frontier_char_string.stringNextGlyph(displayString + @as(usize, @intCast(imagOffset)), iidx - imagOffset);
                }

                if (!imagNegative) {
                    _ = strcat(displayString, "+");
                }
            }

            if (getSystemFlag(FLAG_CPXMULT) != 0) {
                _ = strcat(displayString, complexUnit());
                real34CopyAbs(&imag34, &absimag34);
                _ = strcat(displayString, productSign());
                _ = frontier_char_string.xcopy(strchr(displayString, 0), displayString + @as(usize, @intCast(imagOffset)), @intCast(strlen(displayString + @as(usize, @intCast(imagOffset))) + 1));
            }

            if (getSystemFlag(FLAG_CPXMULT) == 0) {
                real34CopyAbs(&imag34, &absimag34);
                _ = frontier_char_string.xcopy(strchr(displayString, 0), displayString + @as(usize, @intCast(imagOffset)), @intCast(strlen(displayString + @as(usize, @intCast(imagOffset))) + 1));
                _ = strcat(displayString, STD_SPACE_HAIR);
                _ = strcat(displayString, STD_SPACE_HAIR);
                _ = strcat(displayString, complexUnit());
            }
        }
        break;
    }
}

// ===========================================================================
// _numerator / _denominator / fractionToDisplayString
// ===========================================================================
pub export fn _numerator(numer_in: u64, displayString: [*c]u8, endingZero: *i16) callconv(.c) void {
    fraction_encode.encodeFractionPart(numer_in, displayString, endingZero, @intCast(GROUPWIDTH_LEFT()), SEPARATOR_FRAC(), STD_SUP_0);
}

pub export fn _denominator(denom_in: u64, displayString: [*c]u8, endingZero: *i16) callconv(.c) void {
    fraction_encode.encodeFractionPart(denom_in, displayString, endingZero, @intCast(GROUPWIDTH_LEFT()), SEPARATOR_FRAC(), STD_SUB_0);
}

pub export fn fractionToDisplayString(regist: calcRegister_t, displayString: [*c]u8) callconv(.c) void {
    var sign: i16 = undefined;
    var lessEqualGreater: i16 = undefined;
    var intPart: u64 = undefined;
    var numer: u64 = undefined;
    var denom: u64 = undefined;
    var u: i16 = undefined;
    var insertAt: i16 = undefined;
    var endingZero: i16 = undefined;
    var gap: i16 = undefined;

    const prependFraction: bool = frontier_fractions.fraction(regist, &sign, &intPart, &numer, &denom, &lessEqualGreater);

    if (getSystemFlag(FLAG_FRCSRN) != 0) {
        const xyzt = "xyzt";
        if (lessEqualGreater == -1) {
            abi.fmtCStr(displayString, "{c}" ++ STD_SPACE_PUNCTUATION ++ ">" ++ STD_SPACE_PUNCTUATION, .{@as(u8, @intCast(@as(c_int, xyzt[@intCast(regist - REGISTER_X)])))});
        } else if (lessEqualGreater == 0) {
            abi.fmtCStr(displayString, "{c}" ++ STD_SPACE_PUNCTUATION ++ "=" ++ STD_SPACE_PUNCTUATION, .{@as(u8, @intCast(@as(c_int, xyzt[@intCast(regist - REGISTER_X)])))});
        } else if (lessEqualGreater == 1) {
            abi.fmtCStr(displayString, "{c}" ++ STD_SPACE_PUNCTUATION ++ "<" ++ STD_SPACE_PUNCTUATION, .{@as(u8, @intCast(@as(c_int, xyzt[@intCast(regist - REGISTER_X)])))});
        } else {
            _ = strcpy(displayString, "?" ++ STD_SPACE_PUNCTUATION);
            _ = sprintf(errorMessage, &commonBugScreenMessages[bugMsgValueFor], "fractionToDisplayString", @as(c_int, lessEqualGreater), "lessEqualGreater");
            frontier_error.displayBugScreen(errorMessage);
        }
    } else if (prependFraction) {
        if (lessEqualGreater == -1) {
            abi.fmtCStr(displayString, ">" ++ STD_SPACE_PUNCTUATION, .{});
        } else if (lessEqualGreater == 0) {
            displayString[0] = 0;
        } else if (lessEqualGreater == 1) {
            abi.fmtCStr(displayString, "<" ++ STD_SPACE_PUNCTUATION, .{});
        } else {
            _ = strcpy(displayString, "?" ++ STD_SPACE_PUNCTUATION);
            _ = sprintf(errorMessage, &commonBugScreenMessages[bugMsgValueFor], "fractionToDisplayString", @as(c_int, lessEqualGreater), "lessEqualGreater");
            frontier_error.displayBugScreen(errorMessage);
        }
    } else {
        displayString[0] = 0;
    }

    endingZero = @intCast(strlen(displayString));

    if (getSystemFlag(FLAG_PROPFR) != 0 and intPart != 0) {
        if (updateDisplayValueX != 0) {
            abi.fmtBufZ(&displayValueX, "{s}{d} {d}/{d}", .{ std.mem.span(@as([*:0]const u8, if (sign == -1) "-" else "")), @as(u32, @intCast(intPart)), @as(u32, @intCast(numer)), @as(u32, @intCast(denom)) });
        }

        if (sign == -1) {
            _ = strcat(displayString, "-");
            endingZero += 1;
        }

        insertAt = endingZero;
        gap = -1;
        while (true) {
            gap += 1;
            if (gap == GROUPWIDTH_LEFT()) {
                gap = 0;
                endingZero += 1;
                _ = frontier_char_string.xcopy(displayString + @as(usize, @intCast(insertAt + 2)), displayString + @as(usize, @intCast(insertAt)), @intCast(endingZero - insertAt));
                endingZero += 1;
                const sl = SEPARATOR_LEFT();
                displayString[@intCast(insertAt)] = sl[0];
                displayString[@intCast(insertAt + 1)] = sl[1];
            }

            u = @intCast(intPart % 10);
            intPart /= 10;
            endingZero += 1;
            _ = frontier_char_string.xcopy(displayString + @as(usize, @intCast(insertAt + 1)), displayString + @as(usize, @intCast(insertAt)), @intCast(endingZero - insertAt));
            displayString[@intCast(insertAt)] = '0' + @as(u8, @intCast(u));
            if (intPart == 0) break;
        }

        _ = strcat(displayString, STD_SPACE_PUNCTUATION);
        endingZero += 2;
    } else {
        if (updateDisplayValueX != 0) {
            abi.fmtBufZ(&displayValueX, "{s}{d}/{d}", .{ std.mem.span(@as([*:0]const u8, if (sign == -1) "-" else "")), @as(u32, @intCast(numer)), @as(u32, @intCast(denom)) });
        }

        if (sign == -1) {
            _ = strcat(displayString, STD_SUP_MINUS);
            endingZero += 2;
        }
    }

    _numerator(numer, displayString, &endingZero);

    _ = strcat(displayString, "/");
    endingZero += 1;

    _denominator(denom, displayString, &endingZero);
    if (comptime option_drg_cfg) {
        _ = strcat(displayString, angularUnitGlyph(@intCast(getRegisterAngularMode(regist)))); // a tagged angle shows its unit after the fraction, as the decimal display does
    }
}

// The mark after a number in that angular unit; nothing for no unit, and for D.MS,
// whose marks are among the digits.
pub export fn angularUnitGlyph(mode: u8) callconv(.c) [*:0]const u8 {
    return switch (mode) {
        amRadian => STD_SUP_BOLD_r,
        amGrad => STD_SUP_BOLD_g,
        amDegree => STD_DEGREE,
        amMultPi => STD_SUP_pir,
        amSecond => "s",
        else => "",
    };
}

// ===========================================================================
// addBaseNumber / longIntegerToHexDisplayString / shortIntegerToDisplayString
// ===========================================================================
fn addBaseNumber_appendGlyphLastIndex(dest: [*c]u8, glyph: [*c]const u8) usize {
    var len: usize = 0;
    while (dest[len] != 0) : (len += 1) {}
    var i: usize = 0;
    while (glyph[i] != 0) : (i += 1) {
        dest[len + i] = glyph[i];
    }
    dest[len + i] = 0;
    return len + i - 1;
}

pub export fn addBaseNumber(displayString: [*c]u8, base: i16) callconv(.c) void {
    if (base <= 16) {
        const last = addBaseNumber_appendGlyphLastIndex(displayString, STD_BASE_2);
        displayString[last] +%= @intCast(base - 2);
    } else {
        var last = addBaseNumber_appendGlyphLastIndex(displayString, STD_SUB_0);
        displayString[last] +%= @intCast(@divTrunc(base, 10));
        last = addBaseNumber_appendGlyphLastIndex(displayString, STD_SUB_0);
        displayString[last] +%= @intCast(@rem(base, 10));
    }
}

pub export fn longIntegerToHexDisplayString(regist: calcRegister_t, displayString: [*c]u8, determineFont: bool_t, baseOverride: u8, width: i32) callconv(.c) void {
    _ = determineFont;
    _ = baseOverride;
    var i: u16 = @intCast(TMP_STR_LENGTH / 2);
    displayString[0] = 0;
    if (dispBase < 2) {
        return;
    }

    var lgInt: longInteger_t = undefined;
    var sign: bool = undefined;
    var digit: i32 = undefined;

    frontier_register_value_conversions.convertLongIntegerRegisterToLongInteger(regist, &lgInt[0]);

    if (longIntegerIsZero(&lgInt)) {
        displayString[0] = '0';
        displayString[1] = 0;
        addBaseNumber(displayString, @intCast(dispBase));
        longIntegerFree(&lgInt);
        fontForShortInteger = &numericFont;
        return;
    }

    sign = lgInt[0]._mp_size < 0;

    while (!longIntegerIsZero(&lgInt)) {
        digit = @intCast(longIntegerModuloUInt(&lgInt, @intCast(dispBase)));
        _ = longIntegerDivideUInt(&lgInt, @intCast(dispBase), &lgInt);
        displayString[i] = baseDigits[@intCast(digit)];
        i += 1;
    }

    longIntegerFree(&lgInt);

    if (sign) {
        displayString[i] = '-';
        i += 1;
    }

    {
        var k: u16 = i - 1;
        var j: u16 = 0;
        while (k >= TMP_STR_LENGTH / 2) : ({
            k -%= 1;
            j += 1;
        }) {
            displayString[j] = displayString[k];
            displayString[j + 1] = 0;
        }
    }

    const lastTinyCharIfTooLong: usize = 256;
    if (frontier_char_string.stringWidth(displayString, &numericFont, false, true) +
        frontier_char_string.stringWidth(STD_SUB_0 ++ STD_SUB_0, &numericFont, false, true) +
        frontier_char_string.stringWidth("  X:" ++ STD_INTEGER_Z_SMALL ++ ": ", &standardFont, false, true) <= width)
    {
        fontForShortInteger = &numericFont;
        addBaseNumber(displayString, @intCast(dispBase));
    } else if (frontier_char_string.stringWidth(displayString, &standardFont, false, true) + frontier_char_string.stringWidth(STD_SUB_0 ++ STD_SUB_0, &standardFont, false, true) + frontier_char_string.stringWidth("  X:" ++ STD_INTEGER_Z_SMALL ++ ": ", &standardFont, false, true) <= width) {
        fontForShortInteger = &standardFont;
        addBaseNumber(displayString, @intCast(dispBase));
    } else {
        fontForShortInteger = &tinyFont;
        if (frontier_char_string.stringWidth(displayString, &tinyFont, true, true) +
            frontier_char_string.stringWidth(STD_SUB_0 ++ STD_SUB_0, &tinyFont, true, true) >= width * 4)
        {
            displayString[lastTinyCharIfTooLong + 0] = STD_ELLIPSIS[0];
            displayString[lastTinyCharIfTooLong + 1] = STD_ELLIPSIS[1];
            displayString[lastTinyCharIfTooLong + 2] = 0;
        }
        addBaseNumber(displayString, @intCast(dispBase));
    }
}

// maxWidth is the room the caller has, so a temporary information prefix is not painted over.
pub export fn shortIntegerToDisplayString(regist: calcRegister_t, displayString: [*c]u8, determineFont: bool_t, baseOverride: u8, maxWidth: i16) callconv(.c) void {
    var i: i16 = undefined;
    var j: i16 = undefined;
    var k: i16 = undefined;
    var unit: i16 = undefined;
    var gap: i16 = undefined;
    var digit: i16 = undefined;
    var bitsPerDigit: i16 = undefined;
    var maxDigits: i16 = undefined;
    var base: i16 = undefined;
    var number: u64 = undefined;
    var sign: u64 = undefined;

    number = regShortInteger(regist).*;
    const orgnumber: u64 = number;

    var bcdFlag: bool = false;
    if (baseOverride == 1) {
        base = 10;
        bcdFlag = true;
    } else if (baseOverride == 0) {
        base = @intCast(getRegisterTag(regist));
        if (base <= 1 or base >= 17) {
            _ = sprintf(errorMessage, &commonBugScreenMessages[bugMsgValueFor], "shortIntegerToDisplayString", @as(c_int, base), "base");
            frontier_error.displayBugScreen(errorMessage);
            base = 10;
        }
    } else {
        base = baseOverride;
    }

    if (shortIntegerMode == SIM_UNSIGN or base == 2 or base == 4 or base == 8 or base == 16) {
        sign = 0;
    } else {
        sign = number & shortIntegerSignBit;
    }

    if (sign != 0) {
        if (shortIntegerMode == SIM_2COMPL) {
            number |= ~shortIntegerMask;
            number = ~number +% 1;
        } else if (shortIntegerMode == SIM_1COMPL) {
            number = ~number;
        } else if (shortIntegerMode == SIM_SIGNMT) {
            number &= ~shortIntegerSignBit;
        } else {
            _ = sprintf(errorMessage, &commonBugScreenMessages[bugMsgValueFor], "shortIntegerToDisplayString", @as(c_int, shortIntegerMode), "shortIntegerMode");
            frontier_error.displayBugScreen(errorMessage);
        }
        number &= shortIntegerMask;
    }

    i = ERROR_MESSAGE_LENGTH / 2;

    if (number == 0) {
        if (base == 10 and bcdFlag) {
            var ss: [5]u8 = undefined;
            if (bcdDisplaySign == BCD9c) {
                _ = strcpy(displayString + @as(usize, @intCast(i)), "1001");
                _ = strcpy(&ss, STD_BASE_9);
            } else if (bcdDisplaySign == BCD10c) {
                _ = strcpy(displayString + @as(usize, @intCast(i)), "0000");
                _ = strcpy(&ss, STD_SUB_o);
            } else {
                _ = strcpy(displayString + @as(usize, @intCast(i)), "0000");
                _ = strcpy(&ss, STD_SUB_o);
            }
            i += 4;
            digit = 1;
            displayString[@intCast(i)] = ss[1];
            i += 1;
            displayString[@intCast(i)] = ss[0];
            i += 1;
        } else {
            displayString[@intCast(i)] = '0';
            i += 1;
            digit = 1;
        }
    } else {
        digit = 0;
    }

    if (GROUPLEFT_DISABLED()) {
        gap = 0;
    } else {
        if (base == 2) {
            gap = grpGroupingBin;
        } else if (base == 16) {
            gap = grpGroupingHex;
        } else if (base == 4) {
            gap = 2;
        } else if (base == 8) {
            gap = 3;
        } else if (base == 10 and bcdFlag) {
            gap = 1;
        } else if (base <= 16) {
            gap = 3;
        } else {
            gap = 4;
        }
    }

    var firstNonZero: u8 = 0;
    while (number != 0) {
        if (gap != 0 and digit != 0 and @rem(digit, gap) == 0) {
            displayString[@intCast(i)] = ' ';
            i += 1;
        }
        digit += 1;

        unit = @intCast(number % @as(u64, @intCast(base)));
        number /= @intCast(base);
        if (unit != 0) {
            firstNonZero += 1;
        }

        if (bcdFlag and base == 10) {
            if (bcdDisplaySign == BCD9c) {
                unit = 9 - unit;
            } else if (bcdDisplaySign == BCD10c) {
                if (firstNonZero == 0) {
                    unit = 0;
                } else if (firstNonZero == 1) {
                    unit = 9 - unit + 1;
                    firstNonZero += 1;
                } else {
                    unit = 9 - unit;
                    firstNonZero += 1;
                }
            }

            displayString[@intCast(i)] = '0' + @as(u8, @intCast(unit & 0x0001));
            i += 1;
            displayString[@intCast(i)] = '0' + @as(u8, @intCast((unit & 0x0002) >> 1));
            i += 1;
            displayString[@intCast(i)] = '0' + @as(u8, @intCast((unit & 0x0004) >> 2));
            i += 1;
            displayString[@intCast(i)] = '0' + @as(u8, @intCast((unit & 0x0008) >> 3));
            i += 1;

            if ((orgnumber & 0x0FFFFFFFFFFFFFFF) <= 99999999999) {
                var ss: [5]u8 = undefined;
                if (unit == 0) {
                    _ = strcpy(&ss, STD_SUB_o);
                    displayString[@intCast(i)] = ss[1];
                    i += 1;
                    displayString[@intCast(i)] = ss[0];
                    i += 1;
                } else {
                    _ = strcpy(&ss, STD_BASE_1);
                    displayString[@intCast(i)] = ss[1] +% @as(u8, @intCast(unit)) -% 1;
                    i += 1;
                    displayString[@intCast(i)] = ss[0];
                    i += 1;
                }
            }
        } else {
            displayString[@intCast(i)] = baseDigits[@intCast(unit)];
            i += 1;
        }
    }

    if (getSystemFlag(FLAG_LEAD0) != 0) {
        if (base == 2) {
            bitsPerDigit = 1;
        } else if (base == 4) {
            bitsPerDigit = 2;
        } else if (base == 8) {
            bitsPerDigit = 3;
        } else if (base == 16) {
            bitsPerDigit = 4;
        } else {
            bitsPerDigit = 0;
        }

        if (bitsPerDigit != 0) {
            maxDigits = @divTrunc(@as(i16, shortIntegerWordSize), bitsPerDigit);
            if (@rem(@as(i16, shortIntegerWordSize), bitsPerDigit) != 0) {
                maxDigits += 1;
            }
            while (digit < maxDigits) {
                if (gap != 0 and @rem(digit, gap) == 0) {
                    displayString[@intCast(i)] = ' ';
                    i += 1;
                }
                digit += 1;
                displayString[@intCast(i)] = '0';
                i += 1;
            }
        }
    }

    if (sign != 0) {
        displayString[@intCast(i)] = '-';
        i += 1;
    }

    const SUB_bcd = STD_SUB_b ++ STD_SUB_c ++ STD_SUB_d;

    if (determineFont != 0) {
        // 1st try numeric font 30..39
        fontForShortInteger = &numericFont;
        k = i - 1;
        j = 0;
        while (k >= ERROR_MESSAGE_LENGTH / 2) : ({
            k -= 1;
            j += 1;
        }) {
            if (displayString[@intCast(k)] == ' ') {
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[0];
                j += 1;
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[1];
            } else {
                displayString[@intCast(j)] = displayString[@intCast(k)];
            }
        }
        displayString[@intCast(j)] = 0;
        if (bcdFlag and base == 10) {
            _ = strcat(displayString, SUB_bcd);
        } else {
            addBaseNumber(displayString, base);
        }
        if (frontier_char_string.stringWidth(displayString, fontForShortInteger.?, false, false) < maxWidth) {
            return;
        }

        // 2nd try numeric font NUM_0_b range
        k = i - 1;
        j = 0;
        while (k >= ERROR_MESSAGE_LENGTH / 2) : ({
            k -= 1;
            j += 1;
        }) {
            if (displayString[@intCast(k)] == ' ') {
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[0];
                j += 1;
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[1];
            } else if (0x30 <= displayString[@intCast(k)] and displayString[@intCast(k)] <= 0x39) {
                displayString[@intCast(j)] = NUM_0_b[0];
                j += 1;
                displayString[@intCast(j)] = NUM_0_b[1] -% '0' +% displayString[@intCast(k)];
            } else {
                displayString[@intCast(j)] = displayString[@intCast(k)];
            }
        }
        displayString[@intCast(j)] = 0;
        if (bcdFlag and base == 10) {
            _ = strcat(displayString, SUB_bcd);
        } else {
            addBaseNumber(displayString, base);
        }
        if (frontier_char_string.stringWidth(displayString, fontForShortInteger.?, false, false) < maxWidth) {
            return;
        }

        // 3rd try standard font 30..39
        fontForShortInteger = &standardFont;
        k = i - 1;
        j = 0;
        while (k >= ERROR_MESSAGE_LENGTH / 2) : ({
            k -= 1;
            j += 1;
        }) {
            if (displayString[@intCast(k)] == ' ') {
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[0];
                j += 1;
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[1];
            } else {
                displayString[@intCast(j)] = displayString[@intCast(k)];
            }
        }
        displayString[@intCast(j)] = 0;
        if (bcdFlag and base == 10) {
            _ = strcat(displayString, SUB_bcd);
        } else {
            addBaseNumber(displayString, base);
        }
        if (frontier_char_string.stringWidth(displayString, fontForShortInteger.?, false, false) < maxWidth) {
            return;
        }

        // 4th try standard font binary glyphs
        k = i - 1;
        j = 0;
        while (k >= ERROR_MESSAGE_LENGTH / 2) : ({
            k -= 1;
            j += 1;
        }) {
            if (displayString[@intCast(k)] == ' ') {
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[0];
                j += 1;
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[1];
            } else if (displayString[@intCast(k)] == '0') {
                displayString[@intCast(j)] = STD_BINARY_ZERO[0];
                j += 1;
                displayString[@intCast(j)] = STD_BINARY_ZERO[1];
            } else if (displayString[@intCast(k)] == '1') {
                displayString[@intCast(j)] = STD_BINARY_ONE[0];
                j += 1;
                displayString[@intCast(j)] = STD_BINARY_ONE[1];
            } else {
                displayString[@intCast(j)] = displayString[@intCast(k)];
            }
        }
        displayString[@intCast(j)] = 0;
        if (bcdFlag and base == 10) {
            _ = strcat(displayString, SUB_bcd);
        } else {
            addBaseNumber(displayString, base);
        }
        if (frontier_char_string.stringWidth(displayString, fontForShortInteger.?, false, false) < maxWidth) {
            return;
        }

        if (maxWidth < SCREEN_WIDTH) { // no font fits beside the caller's prefix, so take the whole line rather than report
            shortIntegerToDisplayString(regist, displayString, determineFont, baseOverride, SCREEN_WIDTH);
            return;
        }

        moreInfoOnErr("In function shortIntegerToDisplayString: the integer data representation is too wide (1)!", displayString, null);
        _ = strcpy(displayString, "Integer data representation too wide!");
    } else {
        fontForShortInteger = &standardFont;

        k = i - 1;
        j = 0;
        while (k >= ERROR_MESSAGE_LENGTH / 2) : ({
            k -= 1;
            j += 1;
        }) {
            if (displayString[@intCast(k)] == ' ') {
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[0];
                j += 1;
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[1];
            } else {
                displayString[@intCast(j)] = displayString[@intCast(k)];
            }
        }
        displayString[@intCast(j)] = 0;
        if (bcdFlag and base == 10) {
            _ = strcat(displayString, SUB_bcd);
        } else {
            addBaseNumber(displayString, base);
        }
        if (frontier_char_string.stringWidth(displayString, fontForShortInteger.?, false, false) < maxWidth) {
            return;
        }

        k = i - 1;
        j = 0;
        while (k >= ERROR_MESSAGE_LENGTH / 2) : ({
            k -= 1;
            j += 1;
        }) {
            if (displayString[@intCast(k)] == ' ') {
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[0];
                j += 1;
                displayString[@intCast(j)] = STD_SPACE_PUNCTUATION[1];
            } else if (displayString[@intCast(k)] == '0') {
                displayString[@intCast(j)] = STD_BINARY_ZERO[0];
                j += 1;
                displayString[@intCast(j)] = STD_BINARY_ZERO[1];
            } else if (displayString[@intCast(k)] == '1') {
                displayString[@intCast(j)] = STD_BINARY_ONE[0];
                j += 1;
                displayString[@intCast(j)] = STD_BINARY_ONE[1];
            } else {
                displayString[@intCast(j)] = displayString[@intCast(k)];
            }
        }
        displayString[@intCast(j)] = 0;
        if (bcdFlag and base == 10) {
            _ = strcat(displayString, SUB_bcd);
        } else {
            addBaseNumber(displayString, base);
        }
        if (frontier_char_string.stringWidth(displayString, fontForShortInteger.?, false, false) < maxWidth) {
            return;
        }

        if (maxWidth < SCREEN_WIDTH) { // no font fits beside the caller's prefix, so take the whole line rather than report
            shortIntegerToDisplayString(regist, displayString, determineFont, baseOverride, SCREEN_WIDTH);
            return;
        }

        moreInfoOnErr("In function shortIntegerToDisplayString: the integer data representation is too wide (2)!", displayString, null);
        _ = strcpy(displayString, "Integer data representation to wide!");
    }
}

// ===========================================================================
// long-integer register helpers + insertSepsIntoIntegerText + display strings
// ===========================================================================
pub export fn longIntegerRegisterToDisplayString(regist: calcRegister_t, displayString: [*c]u8, strLg: i32, max_Width: i16, maxExp: i16, allowLARGELI: bool_t) callconv(.c) void {
    var lgInt: longInteger_t = undefined;
    frontier_register_value_conversions.convertLongIntegerRegisterToLongInteger(regist, &lgInt[0]);
    longIntegerToDisplayString(&lgInt[0], displayString, strLg, max_Width, maxExp, allowLARGELI);
    longIntegerFree(&lgInt);
}

// Mantissa trailing-zero handling for emitSciDigits: pad to the full digit
// count, or trim zeros to the digits actually carried. (display.c)
const trailingZeros_t = u8;
const KEEP_TRAILING_ZEROS: trailingZeros_t = 0;
const STRIP_TRAILING_ZEROS: trailingZeros_t = 1;

// HP35 profile on the real34 route: roundBcdAt rounds a value kept with 10 digits or more to 10 digits.
var hp35Round10: bool = false;
// The digits a polar value is computed to while it is being formatted; 0 for 39 digits and for any other value.
var polarTieDigits: u8 = 0;
// Set under polarTieDigits: within 100 units of the last computed digit from a rounding boundary; the exact value may round either way.
var polarNearTie: bool = false;

/// Starts the test for a polar value near a rounding boundary, before the value is
/// formatted. digits is what the value is computed to; 39 digits need no test.
pub export fn polarTieStart(digits: u8) callconv(.c) void {
    polarTieDigits = if (digits < 39) digits else 0;
    polarNearTie = false;
}

/// Ends the test polarTieStart began. True when the value is to be computed again at 39
/// digits and formatted again.
pub export fn polarTieEnd() callconv(.c) bool {
    const near_tie = polarNearTie;
    polarTieDigits = 0;
    polarNearTie = false;
    return near_tie;
}

/// True when the kept digit d[kept] goes up by one under DRM, d[kept+1] to d[last] being dropped.
/// d holds one digit per byte, MSD first, and a byte that is not a digit is skipped; zero is 0 for
/// bcd[] and '0' for text; sticky is set when a dropped digit after d[last] is not zero.
fn roundUpDrm(d: [*c]const u8, kept: i16, last: i16, sign: bool, zero: u8, sticky: bool) bool {
    var next: u8 = 10;
    var tail: u8 = @intFromBool(sticky);
    const m = displayRoundingMode;
    var i: i32 = @as(i32, kept) + 1;
    while (i <= last) : (i += 1) {
        const v = d[@intCast(i)] -% zero;
        if (v > 9) {
            continue;
        }
        if (next == 10) {
            next = v;
        } else {
            tail |= v;
        }
    }
    if (next == 10) {
        next = 0;
    }
    if (polarTieDigits != 0) {
        var first: i16 = 0;
        while (first < last and d[@intCast(first)] == zero) {
            first += 1;
        }
        const end = first + polarTieDigits - 3; // the last two computed digits are not tested
        const run: u8 = if (next == 5 or next == 0) 0 else 9;
        var nearTie = if (m >= RM_UP) (next == 0 or next == 9) else (next == 4 or next == 5);
        var j = kept + 2;
        while (nearTie and j <= end) : (j += 1) {
            nearTie = (if (j <= last) d[@intCast(j)] -% zero else 0) == run;
        }
        if (nearTie or kept >= end) {
            polarNearTie = true;
        }
    }
    if (m >= RM_UP) { // UP, DOWN, CEIL and FLOOR test only for a non-zero dropped digit: UP goes up, CEIL for a positive and FLOOR for a negative value, DOWN never
        return (next | tail) != 0 and (m == RM_UP or (m == RM_CEIL and !sign) or (m == RM_FLOOR and sign));
    }
    return next > 5 or (next == 5 and (m == RM_HALF_UP or tail != 0 or (m == RM_HALF_EVEN and ((d[@intCast(kept)] -% zero) & 1) != 0)));
}

/// Rounds bcd[] at d under DRM; a digit that reaches 10 becomes 0 and adds one on its left.
/// last is the index of the last dropped digit. Returns the index of the leftmost digit changed,
/// d when no digit reaches 10.
fn roundBcdAt(bcd: [*c]u8, d_in: i16, last: i16, sign: bool) i16 {
    var d = d_in;
    var first: i16 = 0;
    while (hp35Round10 and first < d and bcd[@intCast(first)] == 0) {
        first += 1;
    }
    if (hp35Round10 and d - first >= 9) { // HP35 profile, 10 digits or more kept: the value to 10 digits, a tie rounded away from zero, and the digits after it cleared
        d = first + 9;
        if (bcd[@intCast(d + 1)] >= 5) {
            bcd[@intCast(d)] += 1;
        }
        if (last > d) {
            @memset(bcd[@intCast(d + 1)..@intCast(last + 1)], 0);
        }
    } else if (roundUpDrm(bcd, d, last, sign, 0, false)) {
        bcd[@intCast(d)] += 1;
    }
    while (bcd[@intCast(d)] == 10) {
        bcd[@intCast(d)] = 0;
        d -= 1;
        bcd[@intCast(d)] += 1;
    }
    return d;
}

// emitSciDigits: the DF_SCI body lifted out, fed from a digit-per-byte bcd[]
// (MSD first) so a long real can supply up to digitsToDisplay digits.
// lastDigit is the last digit the rounding may drop. (display.c emitSciDigits)
fn emitSciDigits(bcd: [*c]u8, firstDigit_in: i16, lastDigit: i16, numDigits_in: i16, exponent_in: i32, sign: bool_t, digitToRound_in: i16, digitsToDisplay_in: i16, frontSpace: bool_t, stripTrailingZeros: trailingZeros_t, displayString: [*c]u8) void {
    var charIndex: i32 = 0;
    var valueIndex: i32 = if (updateDisplayValueX != 0) @intCast(strlen(&displayValueX)) else 0; // displayValueX appends to any existing prefix
    var digitCount: i16 = undefined;
    var digitPointer: i16 = undefined;
    var firstDigitAfterPeriod: bool = true;

    var firstDigit = firstDigit_in;
    var numDigits = numDigits_in;
    var exponent = exponent_in;
    var digitToRound = digitToRound_in;
    var digitsToDisplay = digitsToDisplay_in;

    // Separator byte-length, computed once. SEPARATOR_RIGHT is 2 bytes, 1 byte or absent.
    const sepRight = SEPARATOR_RIGHT();
    const sepLen: u32 = if (sepRight[0] != STD_NOCHAR) (if (sepRight[1] != STD_NOCHAR) 2 else 1) else 0;

    // Round the displayed number
    const roundedAt = roundBcdAt(bcd, digitToRound, lastDigit, sign != 0);
    numDigits -= digitToRound - roundedAt;
    digitToRound = roundedAt;
    // Case when 9.9999 rounds to 10.0000
    if (digitToRound < firstDigit) {
        firstDigit -= 1;
        numDigits = 1;
        exponent += 1;
    }
    // SIG no-zero: clamp to the significant digits (ignore noise past numDigits),
    // then drop trailing zeros left by the value or by rounding.
    if (stripTrailingZeros == STRIP_TRAILING_ZEROS) {
        if (digitsToDisplay > numDigits - 1) {
            digitsToDisplay = numDigits - 1;
        }
        while (digitsToDisplay > 0 and bcd[@intCast(firstDigit + digitsToDisplay)] == 0) {
            digitsToDisplay -= 1;
        }
    }
    // Sign
    if (sign != 0) {
        displayString[@intCast(charIndex)] = '-';
        charIndex += 1;
        if (updateDisplayValueX != 0) {
            displayValueX[@intCast(valueIndex)] = '-';
            valueIndex += 1;
        }
    } else {
        if (frontSpace != 0) {
            displayString[@intCast(charIndex)] = ' ';
            charIndex += 1;
        }
    }
    // First digit
    displayString[@intCast(charIndex)] = '0' + bcd[@intCast(firstDigit)];
    charIndex += 1;
    if (updateDisplayValueX != 0) {
        displayValueX[@intCast(valueIndex)] = '0' + bcd[@intCast(firstDigit)];
        valueIndex += 1;
    }
    // Radix mark
    charIndex = appendRadixMark(displayString, charIndex);
    if (updateDisplayValueX != 0) {
        displayValueX[@intCast(valueIndex)] = '.';
        valueIndex += 1;
    }
    // Significant digits
    digitCount = -1;
    digitPointer = firstDigit + 1;
    while (digitPointer < firstDigit + @as(i16, @intCast(minI(numDigits, digitsToDisplay + 1)))) : ({
        digitPointer += 1;
        digitCount -= 1;
    }) {
        if (!firstDigitAfterPeriod and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT())))))) - 1) {
            _ = frontier_char_string.xcopy(displayString + @as(usize, @intCast(charIndex)), sepRight, sepLen);
            charIndex +%= @intCast(sepLen);
        } else {
            firstDigitAfterPeriod = false;
        }
        displayString[@intCast(charIndex)] = '0' + bcd[@intCast(digitPointer)];
        charIndex += 1;
        if (updateDisplayValueX != 0) {
            displayValueX[@intCast(valueIndex)] = '0' + bcd[@intCast(digitPointer)];
            valueIndex += 1;
        }
    }
    // The ending zeros
    digitPointer = 0;
    while (digitPointer <= digitsToDisplay - numDigits) : ({
        digitPointer += 1;
        digitCount -= 1;
    }) {
        if (!firstDigitAfterPeriod and !GROUPRIGHT_DISABLED() and modulo(digitCount, @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT()))))))) == @as(i32, @intCast(@as(u16, @bitCast(@as(i16, @intCast(GROUPWIDTH_RIGHT())))))) - 1) {
            _ = frontier_char_string.xcopy(displayString + @as(usize, @intCast(charIndex)), sepRight, sepLen);
            charIndex +%= @intCast(sepLen);
        } else {
            firstDigitAfterPeriod = false;
        }
        displayString[@intCast(charIndex)] = '0';
        charIndex += 1;
        if (updateDisplayValueX != 0) {
            displayValueX[@intCast(valueIndex)] = '0';
            valueIndex += 1;
        }
    }
    displayString[@intCast(charIndex)] = 0;
    if (updateDisplayValueX != 0) {
        displayValueX[@intCast(valueIndex)] = 0;
    }
    // Append the ten exponent
    if (exponent != 0) {
        if (updateDisplayValueX != 0) {
            exponentToDisplayString(exponent, displayString + @as(usize, @intCast(charIndex)), @as([*c]u8, &displayValueX) + @as(usize, @intCast(valueIndex)), 0);
        } else {
            exponentToDisplayString(exponent, displayString + @as(usize, @intCast(charIndex)), null, 0);
        }
    }
}

// realSCIToDisplayString renders work in SCI form into displayString via
// emitSciDigits, showing digitsToDisplay digits after the radix.
// bcd points to caller-supplied scratch (>= maxDigits bytes). (display.c)
pub export fn realSCIToDisplayString(work: *const real_t, displayString: [*c]u8, digitsToDisplay_in: i16, frontSpace: bool_t, bcd: [*c]u8, maxDigits: i16) callconv(.c) void {
    var numDigits: i16 = undefined;
    var digitPointer: i16 = undefined;
    var firstDigit: i16 = undefined;
    var lastDigit: i16 = undefined;
    var digitToRound: i16 = undefined;
    var exponent: i16 = undefined;
    var sign: i32 = undefined;
    var digitsToDisplay = digitsToDisplay_in;

    hp35Round10 = false;
    _ = memset(bcd, 0, @intCast(maxDigits));

    sign = @intFromBool(realIsNegative(work));
    exponent = @intCast(work.exponent);
    _ = decNumberGetBCD(work, bcd + 1);

    digitPointer = 1;
    while (digitPointer <= @as(i16, @intCast(work.digits))) : (digitPointer += 1) {
        if (bcd[@intCast(digitPointer)] != 0) {
            break;
        }
    }

    if (digitPointer > @as(i16, @intCast(work.digits))) { // value is 0.0
        firstDigit = 0;
        lastDigit = 0;
        numDigits = 1;
        exponent = 0;
    } else {
        firstDigit = digitPointer;
        // Fold trailing zeros into the exponent.
        digitPointer = @intCast(work.digits);
        while (digitPointer >= 1) : (digitPointer -= 1) {
            if (bcd[@intCast(digitPointer)] == 0) {
                exponent += 1;
            } else {
                break;
            }
        }
        lastDigit = digitPointer;
        numDigits = lastDigit - firstDigit;
        exponent += numDigits;
        numDigits += 1; // exponent is now the power of the MSD, numDigits the inclusive count
    }

    digitsToDisplay = @intCast(minI(digitsToDisplay, numDigits - 1)); // no trailing zeros

    digitToRound = @intCast(minI(firstDigit + digitsToDisplay, lastDigit));

    emitSciDigits(bcd, firstDigit, lastDigit, numDigits, exponent, @intCast(sign), digitToRound, digitsToDisplay, frontSpace, KEEP_TRAILING_ZEROS, displayString);
}

pub export fn longIntegerRegisterToRealDisplayString(regist: calcRegister_t, displayString: [*c]u8, strLg: i32, maxWidth: i16, minimum: i32, removeTrailingRadix: bool_t) callconv(.c) void {
    var lgInt: longInteger_t = undefined;
    frontier_register_value_conversions.convertLongIntegerRegisterToLongInteger(regist, &lgInt[0]);
    longIntegerToAllocatedString(&lgInt[0], displayString, strLg);
    longIntegerFree(&lgInt);
    var tmp4: real_t = undefined;
    var tmpReal: real_t = undefined;
    var c: realContext_t = ctxtReal75;
    c.round = DEC_ROUND_05UP; // a dropped digit that is not zero leaves the last kept digit neither 0 nor 5, so a later rounding to fewer digits gives that of the exact integer
    stringToReal(displayString, &tmpReal, &c);
    int32ToReal(minimum, &tmp4);
    if (minimum == 0 or !(realCompareAbsLessThan(&tmpReal, &tmp4) != 0)) {
        const font = if (getSystemFlag(FLAG_LARGELI) != 0) &numericFont else &standardFont;
        // The long path is only for the wide-LI caller, which selects DF_ALL and
        // sets displayFormatDigits above DSP_MAX. Every other caller (capped at
        // DSP_MAX) and every other format uses the old real34 delegation.
        if (displayFormat == DF_ALL and displayFormatDigits > DSP_MAX) {
            const regDispMaxDigits: i16 = 48; // buffer ceiling for shown digits
            var bcdScratch: [100]u8 = undefined;
            c.digits = regDispMaxDigits;
            realPlus(&tmpReal, &tmpReal, &c);
            var digitsToDisplay: i16 = regDispMaxDigits - 1; // fill the width
            while (true) {
                realSCIToDisplayString(&tmpReal, displayString, digitsToDisplay, @intFromBool(FRONTSPACE == 0), @as([*c]u8, &bcdScratch), @intCast(bcdScratch.len));
                if (digitsToDisplay == 0) {
                    break;
                }
                digitsToDisplay -= 1;
                if (!(frontier_char_string.stringWidth(displayString, font, true, true) > maxWidth)) break;
            }
        } else {
            var tmpReal34: real34_t = undefined;
            c.digits = 34;
            realPlus(&tmpReal, &tmpReal, &c); // 05UP at 34 digits as well, so realToReal34 takes the value exactly and the display rounds it once
            realToReal34(&tmpReal, &tmpReal34);
            real34ToDisplayString(&tmpReal34, amNone, displayString, font, maxWidth, 34, LIMITEXP, @intFromBool(FRONTSPACE == 0), NOIRFRAC);
        }

        if (removeTrailingRadix != 0) {
            const lastGlyphPosition = frontier_char_string.stringLastGlyph(displayString);
            const radix = RADIX34_MARK_STRING();
            if (displayString[@intCast(lastGlyphPosition)] == radix[0] and (displayString[@intCast(lastGlyphPosition + 1)] == radix[1] or radix[1] == 1)) {
                displayString[@intCast(lastGlyphPosition)] = 0;
            }
        }
    }
}

fn insertSepsIntoIntegerText(displayString: [*c]u8) void {
    if (!GROUPLEFT_DISABLED() and GROUPWIDTH_LEFT1() > 0) {
        const sepLeft = SEPARATOR_LEFT();
        integer_separators.insertSeps(displayString, @intCast(GROUPWIDTH_LEFT()), @intCast(GROUPWIDTH_LEFT1()), GROUPWIDTH_LEFT1X(), sepLeft[0], sepLeft[1], checkHP());
    }
}

pub export fn longIntegerToDisplayString(lgInt: [*c]mpz_struct, displayString: [*c]u8, strLg: i32, max_Width: i16, maxExp: i16, allowLARGELI: bool_t) callconv(.c) void {
    var exponentStep: i16 = undefined;
    var exponentStep1: i16 = undefined;
    var exponentShift: u32 = undefined;
    var exponentShiftLimit: u32 = undefined;
    var shiftRemainder: u32 = 0;
    var maxWidth: i16 = undefined;

    const lg: *longInteger_t = lgInt[0..1];
    if (longIntegerIsNegative(lg)) {
        maxWidth = max_Width;
    } else {
        maxWidth = max_Width - 8;
    }

    const sepLeft = SEPARATOR_LEFT();
    exponentShift = @trunc(@as(f64, @floatFromInt(longIntegerBits(lg) - 1)) * 0.3010299956639811952137);
    exponentStep = if (GROUPWIDTH_LEFT() == 0 or (sepLeft[0] == STD_NOCHAR and sepLeft[1] == STD_NOCHAR)) 1 else @intCast(GROUPWIDTH_LEFT());
    exponentStep1 = if (sepLeft[0] == STD_NOCHAR and sepLeft[1] == STD_NOCHAR) 1 else @intCast(GROUPWIDTH_LEFT1());

    exponentShift = (exponentShift / @as(u32, @intCast(exponentStep)) + 1) * @as(u32, @intCast(exponentStep));
    // C evaluates the whole expression in int -- a negative (maxExp - exponentStep1)
    // truncates toward zero -- and converts to uint32_t only at the assignment.
    exponentShiftLimit = @bitCast((@divTrunc(@as(i32, maxExp) - @as(i32, exponentStep1), @as(i32, exponentStep)) + 1) * @as(i32, exponentStep));
    if (exponentShift > exponentShiftLimit) {
        exponentShift -= exponentShiftLimit;
        var ix: i32 = @intCast(exponentShift);
        while (ix >= 1) : (ix -= 1) {
            if (ix >= 9) {
                shiftRemainder |= longIntegerDivideUInt(lg, 1000000000, lg);
                ix -= 8;
            } else if (ix >= 4) {
                shiftRemainder |= longIntegerDivideUInt(lg, 10000, lg);
                ix -= 3;
            } else {
                shiftRemainder |= longIntegerDivideUInt(lg, 10, lg);
            }
        }
    } else {
        exponentShift = 0;
    }

    longIntegerToAllocatedString(lgInt, displayString, strLg);

    if (updateDisplayValueX != 0) {
        _ = strcpy(&displayValueX, displayString);
    }

    insertSepsIntoIntegerText(displayString);

    if (frontier_char_string.stringWidth(displayString, if (allowLARGELI != 0 and getSystemFlag(FLAG_LARGELI) != 0) &numericFont else &standardFont, false, false) > maxWidth) {
        var exponentString: [24]u8 = undefined; // ×, ₁₀, the sign, five digits and a gap at 2 bytes each, and the terminator: any i16 exponent
        var lastChar: i16 = undefined;
        var stringStep: i16 = undefined;
        var tenExponent: i16 = undefined;
        const lastIndex: i16 = @as(i16, @intCast(strlen(displayString))) - 1;

        stringStep = if (GROUPLEFT_DISABLED()) 1 else @as(i16, @intCast(GROUPWIDTH_LEFT())) + (if (sepLeft[1] == STD_NOCHAR) @as(i16, 1) else 2);
        tenExponent = exponentStep + @as(i16, @intCast(exponentShift));
        lastChar = @as(i16, @intCast(strlen(displayString))) - stringStep;
        var cutChar: u8 = displayString[@intCast(lastChar)];
        displayString[@intCast(lastChar)] = 0;
        if (updateDisplayValueX != 0) {
            displayValueX[@intCast(@as(i32, @intCast(strlen(&displayValueX))) - maxI(GROUPWIDTH_LEFT(), 1))] = 0;
        }
        exponentString[0] = 0;
        exponentToDisplayString(tenExponent, &exponentString, null, 0);
        // The cut stops at the first digit group when no width is left for it.
        while (lastChar > stringStep and frontier_char_string.stringWidth(displayString, if (allowLARGELI != 0 and getSystemFlag(FLAG_LARGELI) != 0) &numericFont else &standardFont, false, true) + frontier_char_string.stringWidth(&exponentString, if (allowLARGELI != 0 and getSystemFlag(FLAG_LARGELI) != 0) &numericFont else &standardFont, true, false) > maxWidth) {
            displayString[@intCast(lastChar)] = cutChar; // the byte under the previous cut is written back: with the separator NONE it is a dropped digit, which roundUpDrm takes into the rounding
            lastChar -= stringStep;
            tenExponent += exponentStep;
            cutChar = displayString[@intCast(lastChar)];
            displayString[@intCast(lastChar)] = 0;
            if (updateDisplayValueX != 0) {
                displayValueX[@intCast(@as(i32, @intCast(strlen(&displayValueX))) - maxI(GROUPWIDTH_LEFT(), 1))] = 0;
            }
            exponentString[0] = 0;
            exponentToDisplayString(tenExponent, &exponentString, null, 0);
        }

        displayString[@intCast(lastChar)] = cutChar; // the first dropped byte is written back for roundUpDrm and cut again after it
        const roundUp = roundUpDrm(displayString, lastChar - 1, lastIndex, displayString[0] == '-', '0', shiftRemainder != 0);
        displayString[@intCast(lastChar)] = 0;
        if (roundUp) {
            lastChar = @intCast(strlen(displayString) - 1);
            displayString[@intCast(lastChar)] += 1;
            while (displayString[@intCast(lastChar)] > '9') {
                displayString[@intCast(lastChar)] = '0';
                lastChar -= 1;
                while (lastChar >= 0 and (displayString[@intCast(lastChar)] < '0' or displayString[@intCast(lastChar)] > '9')) {
                    lastChar -= 1;
                }
                if (lastChar >= 0) {
                    displayString[@intCast(lastChar)] += 1;
                } else {
                    lastChar = if (displayString[0] == '-') 1 else 0;
                    _ = frontier_char_string.xcopy(displayString + @as(usize, @intCast(lastChar + 1)), displayString + @as(usize, @intCast(lastChar)), @intCast(strlen(displayString) + 1));
                    displayString[@intCast(lastChar)] = '1';
                    if (sepLeft[1] != STD_NOCHAR) {
                        if (!GROUPLEFT_DISABLED() and displayString[@intCast(lastChar + @as(i16, @intCast(GROUPWIDTH_LEFT())) + 2)] == sepLeft[1]) {
                            _ = frontier_char_string.xcopy(displayString + @as(usize, @intCast(lastChar + 3)), displayString + @as(usize, @intCast(lastChar + 1)), @intCast(strlen(displayString)));
                            displayString[@intCast(lastChar + 1)] = sepLeft[0];
                            displayString[@intCast(lastChar + 2)] = sepLeft[1];
                        }
                    } else if (sepLeft[0] != STD_NOCHAR) {
                        if (!GROUPLEFT_DISABLED() and displayString[@intCast(lastChar + @as(i16, @intCast(GROUPWIDTH_LEFT())) + 1)] == sepLeft[0]) {
                            _ = frontier_char_string.xcopy(displayString + @as(usize, @intCast(lastChar + 2)), displayString + @as(usize, @intCast(lastChar + 1)), @intCast(strlen(displayString)));
                            displayString[@intCast(lastChar + 1)] = sepLeft[0];
                        }
                    }

                    if (frontier_char_string.stringWidth(displayString, if (allowLARGELI != 0 and getSystemFlag(FLAG_LARGELI) != 0) &numericFont else &standardFont, false, true) + frontier_char_string.stringWidth(&exponentString, if (allowLARGELI != 0 and getSystemFlag(FLAG_LARGELI) != 0) &numericFont else &standardFont, true, false) > maxWidth) {
                        lastChar = @as(i16, @intCast(strlen(displayString))) - stringStep;
                        tenExponent += exponentStep;
                        displayString[@intCast(lastChar)] = 0;
                        if (updateDisplayValueX != 0) {
                            displayValueX[@intCast(@as(i32, @intCast(strlen(&displayValueX))) - maxI(GROUPWIDTH_LEFT(), 1))] = 0;
                        }
                        exponentString[0] = 0;
                        exponentToDisplayString(tenExponent, &exponentString, null, 0);
                    }
                }
            }

            if (updateDisplayValueX != 0) {
                lastChar = @intCast(strlen(&displayValueX) - 1);
                displayValueX[@intCast(lastChar)] += 1;
                while (lastChar > 0 and '0' <= displayValueX[@intCast(lastChar - 1)] and displayValueX[@intCast(lastChar - 1)] <= '9' and displayValueX[@intCast(lastChar)] > '9') {
                    displayValueX[@intCast(lastChar)] = '0';
                    lastChar -= 1;
                    displayValueX[@intCast(lastChar)] += 1;
                }
                if (displayValueX[@intCast(lastChar)] > '9') {
                    _ = frontier_char_string.xcopy(@as([*c]u8, &displayValueX) + 1, &displayValueX, @intCast(strlen(&displayValueX) + 1));
                    displayValueX[@intCast(lastChar)] = '1';
                    lastChar += 1;
                    displayValueX[@intCast(lastChar)] = '0';
                }
            }
        }

        _ = strcat(displayString, &exponentString);

        if (updateDisplayValueX != 0) {
            abi.fmtCStr(@as([*c]u8, &displayValueX) + strlen(&displayValueX), "e{d}", .{@as(c_int, tenExponent)});
        }
    }
}

// Exported by src/core/state/value/register_conversions.zig.
pub extern fn longIntegerToAllocatedString(lgInt: [*c]const mpz_struct, str: [*c]u8, strLen: i32) callconv(.c) void;

// ===========================================================================
// dateToDisplayString / timeToDisplayString
// ===========================================================================
const FLAG_TDM24_v: c_int = FLAG_TDM24;
const FLAG_DMY_v: c_int = FLAG_DMY;
const FLAG_MDY_v: c_int = FLAG_MDY;

pub export fn dateToDisplayString(regist: calcRegister_t, displayString: [*c]u8) callconv(.c) void {
    var j: real34_t = undefined;
    var y: real34_t = undefined;
    var yy: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var yearval64: u64 = undefined;
    var sign: [2]u8 = .{ 0, 0 };

    frontier_date_time.internalDateToJulianDay(reg34(regist), &j);
    frontier_date_time.decomposeJulianDay(&j, &y, &m, &d);
    if (real34IsNegative(&y)) {
        sign[0] = '-';
    }
    real34CopyAbs(&y, &y);
    real34CopyAbs(&y, &yy);
    real34DivideRemainder(&y, const34_2p32, &y);
    real34Divide(&yy, const34_2p32, &yy);
    real34ToIntegralValue(&yy, &yy, DEC_ROUND_DOWN);
    yearval64 = (@as(u64, real34ToUInt32(&yy)) << 32) | @as(u64, real34ToUInt32(&y));

    if (getSystemFlag(FLAG_DMY_v) != 0) {
        abi.fmtCStr(displayString, "{d:0>2}.{d:0>2}.{s}{d:0>4}", .{ real34ToUInt32(&d), real34ToUInt32(&m), @as([*:0]const u8, @as([*c]const u8, &sign)), @as(u32, @truncate(yearval64)) });
    } else if (getSystemFlag(FLAG_MDY_v) != 0) {
        abi.fmtCStr(displayString, "{d:0>2}/{d:0>2}/{s}{d:0>4}", .{ real34ToUInt32(&m), real34ToUInt32(&d), @as([*:0]const u8, @as([*c]const u8, &sign)), @as(u32, @truncate(yearval64)) });
    } else {
        abi.fmtCStr(displayString, "{s}{d:0>4}-{d:0>2}-{d:0>2}", .{ @as([*:0]const u8, @as([*c]const u8, &sign)), @as(u32, @truncate(yearval64)), real34ToUInt32(&m), real34ToUInt32(&d) });
    }
}

pub export fn timeToDisplayString(regist: calcRegister_t, displayString: [*c]u8, ignoreTDisp: bool_t) callconv(.c) void {
    var real: real_t = undefined;
    var value: real_t = undefined;
    var tmp: real_t = undefined;
    var h: real_t = undefined;
    var m: real_t = undefined;
    var s: real_t = undefined;
    var hli: longInteger_t = undefined;
    var sign: i32 = undefined;
    var i: i32 = undefined;
    var digits: u32 = undefined;
    var tDigits: u32 = 0;
    var bDigits: u32 = undefined;
    var m32: u32 = undefined;
    var s32: u32 = undefined;
    var digitBuf: [16]u8 = undefined;
    var digitBuf2: [48]u8 = undefined;
    var bufPtr: [*c]u8 = undefined;
    var isValid12hTime: bool = false;
    var isAfternoon: bool = false;
    const savedDisplayFormat = displayFormat;
    const savedDisplayFormatDigits = displayFormatDigits;

    // A special value has no HMS decomposition.
    if (real34IsNaN(reg34(regist)) or real34IsInfinite(reg34(regist))) {
        real34ToString(reg34(regist), displayString);
        return;
    }

    real34ToReal(reg34(regist), &real);
    sign = @intFromBool(realIsNegative(&real));

    if (timeDisplayFormatDigits == 0) {
        realDivide(const_1, const_1000, &value, &ctxtReal39);
    } else if ((timeDisplayFormatDigits == 1) or (timeDisplayFormatDigits == 2)) {
        realCopy(const_60, &value);
    } else {
        frontier_real_type.realSetOne(&value);
        i = 3;
        while (i < timeDisplayFormatDigits) : (i += 1) {
            value.exponent -= 1;
            if (i == 5) break;
        }
    }
    if (realCompareAbsLessThan(&real, const_1) != 0) {
        frontier_real_type.realSetOne(&tmp);
        tmp.exponent -= 33;
        realDivideRemainder(&real, &tmp, &tmp, &ctxtReal39);
    } else {
        frontier_real_type.realSetZero(&tmp);
    }
    if (realCompareAbsLessThan(&real, &value) != 0 or (ignoreTDisp != 0 and !realIsZero(&tmp))) {
        if (ignoreTDisp != 0 or (timeDisplayFormatDigits == 0)) {
            displayFormat = DF_ALL;
            displayFormatDigits = 0;
        } else {
            displayFormat = if (getSystemFlag(FLAG_ENGOVR) != 0) DF_ENG else DF_SCI;
            displayFormatDigits = 3;
        }
        real34ToDisplayString(reg34(regist), amSecond, displayString, &standardFont, 2000, if (ignoreTDisp != 0) 34 else 16, @intFromBool(LIMITEXP == 0), @intFromBool(FRONTSPACE == 0), NOIRFRAC);
        displayFormatDigits = savedDisplayFormatDigits;
        displayFormat = savedDisplayFormat;
        return;
    }
    displayFormatDigits = savedDisplayFormatDigits;
    displayFormat = savedDisplayFormat;

    realDivide(&real, const_3600, &h, &ctxtReal39);
    realSetPositiveSign(&h);
    frontier_register_value_conversions.realToIntegralValue(&h, &h, DEC_ROUND_DOWN, &ctxtReal39);

    if (ignoreTDisp == 0) {
        switch (timeDisplayFormatDigits) {
            0 => {
                blk0: {
                    isValid12hTime = (sign == 0) and (getSystemFlag(FLAG_TDM24_v) == 0) and (realCompareLessThan(&real, const_86400) != 0);
                    if (realCompareAbsLessThan(&h, const_100) != 0) {
                        bDigits = 0;
                    } else {
                        bDigits = @intCast(16 - 2 * @as(i32, @intFromBool(isValid12hTime)));
                    }
                    tDigits = @intCast(15 - 2 * @as(i32, @intFromBool(isValid12hTime)));
                    isValid12hTime = false;
                    // do_rounding
                    digits = bDigits;
                    while (digits < tDigits) : (digits += 1) {
                        real.exponent += 1;
                    }
                    frontier_register_value_conversions.realToIntegralValue(&real, &real, if (timeDisplayFormatDigits == 0) DEC_ROUND_HALF_UP else DEC_ROUND_DOWN, &ctxtReal39);
                    digits = bDigits;
                    while (digits < tDigits) : (digits += 1) {
                        real.exponent -= 1;
                    }
                    tDigits = 0;
                    break :blk0;
                }
            },
            1, 2 => {
                realDivide(&real, const_60, &real, &ctxtReal39);
                frontier_register_value_conversions.realToIntegralValue(&real, &real, DEC_ROUND_DOWN, &ctxtReal39);
                realMultiply(&real, const_60, &real, &ctxtReal39);
            },
            else => {
                tDigits = @as(u32, timeDisplayFormatDigits) + 1;
                bDigits = 4;
                // do_rounding
                digits = bDigits;
                while (digits < tDigits) : (digits += 1) {
                    real.exponent += 1;
                }
                frontier_register_value_conversions.realToIntegralValue(&real, &real, if (timeDisplayFormatDigits == 0) DEC_ROUND_HALF_UP else DEC_ROUND_DOWN, &ctxtReal39);
                digits = bDigits;
                while (digits < tDigits) : (digits += 1) {
                    real.exponent -= 1;
                }
                tDigits = 0;
            },
        }
    }
    if (ignoreTDisp == 0 and timeDisplayFormatDigits == 0) {
        realDivide(&real, const_3600, &h, &ctxtReal39);
        realSetPositiveSign(&h);
        frontier_register_value_conversions.realToIntegralValue(&h, &h, DEC_ROUND_DOWN, &ctxtReal39);
    }
    realSetPositiveSign(&real);

    frontier_register_value_conversions.realToIntegralValue(&real, &s, DEC_ROUND_DOWN, &ctxtReal39);
    realSubtract(&real, &s, &real, &ctxtReal39);
    realDivide(&s, const_60, &m, &ctxtReal39);
    frontier_register_value_conversions.realToIntegralValue(&m, &m, DEC_ROUND_DOWN, &ctxtReal39);
    realDivideRemainder(&s, const_60, &s, &ctxtReal39);
    realDivideRemainder(&m, const_60, &m, &ctxtReal39);

    if ((getSystemFlag(FLAG_TDM24_v) == 0) and (sign == 0)) {
        if (realCompareLessThan(&h, const_24) != 0) {
            isValid12hTime = true;
            if (realCompareGreaterEqual(&h, const_12) != 0) {
                isAfternoon = true;
                if (!(realCompareLessEqual(&h, const_12) != 0)) {
                    realSubtract(&h, const_12, &h, &ctxtReal39);
                }
            } else if (realIsZero(&h)) {
                realAdd(&h, const_12, &h, &ctxtReal39);
            }
        }
    }

    _ = strcpy(displayString, if (sign != 0) "-" else " ");
    longIntegerInit(&hli);
    frontier_register_value_conversions.convertRealToLongInteger(&h, &hli[0], DEC_ROUND_DOWN);
    longIntegerToAllocatedString(&hli[0], &digitBuf2, @intCast(@sizeOf(@TypeOf(digitBuf2))));
    longIntegerFree(&hli);

    bufPtr = &digitBuf2;
    digitBuf[1] = 0;
    digits = @intCast(strlen(&digitBuf2));
    while (digits > 0) : (digits -= 1) {
        digitBuf[0] = bufPtr[0];
        bufPtr += 1;
        _ = strcat(displayString, &digitBuf);
        if ((@rem(digits, @as(u32, @intCast(GROUPWIDTH_LEFT()))) == 1) and (digits > 1)) {
            var tt: [4]u8 = undefined;
            tt[0] = 0;
            const sl = SEPARATOR_LEFT();
            if (sl[1] != 1) {
                _ = strcpy(&tt, sl);
            } else if (sl[0] != 1) {
                tt[0] = sl[0];
                tt[1] = 0;
            }
            _ = strcat(displayString, &tt);
        }
        tDigits += 1;
    }

    // C's `(++tDigits)` sits behind two short-circuits: the increment fires only
    // when ignoreTDisp is clear and the digit count is neither 1 nor 2.
    if ((ignoreTDisp == 0) and (timeDisplayFormatDigits == 1 or timeDisplayFormatDigits == 2 or blk: {
        tDigits += 1;
        break :blk tDigits > (if (isValid12hTime) @as(u32, 16) else 18);
    })) {
        m32 = frontier_real_type.realToUint32C47(&m, null);
        abi.fmtBufZ(&digitBuf, ":{d:0>2}", .{m32});
        _ = strcat(displayString, &digitBuf);
    } else {
        m32 = frontier_real_type.realToUint32C47(&m, null);
        s32 = frontier_real_type.realToUint32C47(&s, null);
        abi.fmtBufZ(&digitBuf, ":{d:0>2}:{d:0>2}", .{ m32, s32 });
        _ = strcat(displayString, &digitBuf);

        digits = 0;
        frontier_real_type.realSetZero(&value);
        while (true) {
            realSubtract(&real, &value, &real, &ctxtReal39);
            if (ignoreTDisp != 0 or (timeDisplayFormatDigits == 0)) {
                if (realIsZero(&real)) break;
            } else {
                if (digits + 4 > timeDisplayFormatDigits) break;
            }
            if ((ignoreTDisp == 0)) {
                tDigits += 1;
                if (tDigits > (if (isValid12hTime) @as(u32, 16) else 18)) break;
            }
            real.exponent += 1;
            frontier_register_value_conversions.realToIntegralValue(&real, &value, DEC_ROUND_DOWN, &ctxtReal39);

            if (digits == 0) {
                var tt: [4]u8 = undefined;
                radixMarkToString(&tt);
                _ = strcat(displayString, &tt);
            } else if (@rem(digits, @as(u32, @intCast(GROUPWIDTH_RIGHT()))) == 0) {
                var tt: [4]u8 = undefined;
                tt[0] = 0;
                const sr = SEPARATOR_RIGHT();
                if (sr[1] != 1) {
                    _ = strcpy(&tt, sr);
                } else if (sr[0] != 1) {
                    tt[0] = sr[0];
                    tt[1] = 0;
                }
                _ = strcat(displayString, &tt);
            }

            s32 = frontier_real_type.realToUint32C47(&value, null);
            abi.fmtBufZ(&digitBuf, "{d}", .{s32});
            _ = strcat(displayString, &digitBuf);
            digits += 1;
        }
    }

    if (isAfternoon) {
        _ = strcat(displayString, "p.m.");
    } else if (isValid12hTime) {
        _ = strcat(displayString, "a.m.");
    }
}

// ===========================================================================
// matrix / vector display strings + mimShowElement
// ===========================================================================
const STD_COMPLEX_C = "\xa1\x02";

// OPTION_VECTOR register-vector helpers (only referenced under option_vector).
const isRegisterMatrix2dVector = abi.registers.isRegisterMatrix2dVector;
const isRegisterMatrix3dVector = abi.registers.isRegisterMatrix3dVector;
const getVectorRegisterPolarMode = abi.registers.getVectorRegisterPolarMode;

pub export fn real34MatrixToDisplayString(regist: calcRegister_t, displayString: [*c]u8) callconv(.c) void {
    if (comptime option_vector) {
        if (isRegisterMatrix2dVector(regist)) {
            abi.fmtCStr(displayString, "[2D Vector]{s}", .{@as([*:0]const u8, @as([*c]const u8, if (getVectorRegisterPolarMode(regist) == amPolar) STD_SPACE_HAIR ++ STD_SUP_p else ""))});
            return;
        } else if (isRegisterMatrix3dVector(regist)) {
            abi.fmtCStr(displayString, "[3D Vector]{s}", .{@as([*:0]const u8, @as([*c]const u8, if (getVectorRegisterPolarMode(regist) == amPolarSPH) STD_SPACE_HAIR ++ STD_SUP_s else if (getVectorRegisterPolarMode(regist) == amPolarCYL) STD_SPACE_HAIR ++ STD_SUP_c else ""))});
            return;
        }
    }
    const matrixHeader = regMatrixHeader(regist);
    abi.fmtCStr(displayString, "[{d}" ++ STD_CROSS ++ "{d} Matrix]", .{ @as(c_uint, matrixHeader.matrixRows), @as(c_uint, matrixHeader.matrixColumns) });
}

pub export fn complex34MatrixToDisplayString(regist: calcRegister_t, displayString: [*c]u8) callconv(.c) void {
    const matrixHeader = regMatrixHeader(regist);
    abi.fmtCStr(displayString, "[{d}" ++ STD_CROSS ++ "{d} " ++ STD_COMPLEX_C ++ " Matrix]", .{ @as(c_uint, matrixHeader.matrixRows), @as(c_uint, matrixHeader.matrixColumns) });
}

pub export fn vectorToDisplayString(regist: calcRegister_t, displayString: [*c]u8) callconv(.c) bool_t {
    if (getRegisterDataType(regist) == dtReal34Matrix) {
        const matrixHeader = regMatrixHeader(regist);
        const r = matrixHeader.matrixRows;
        const c = matrixHeader.matrixColumns;
        if ((r == 1 and c == 3) or (r == 3 and c == 1) or (r == 1 and c == 2) or (r == 2 and c == 1)) {
            var matrix: real34Matrix_t = undefined;
            linkToRealMatrixRegister(regist, &matrix);
            frontier_matrix_editor.showRealMatrix(&matrix, 0, regXp != 0, displayString);
            // An empty result means showRealMatrix refused; the caller then shows [n<*>n Matrix].
            return @intFromBool(displayString[0] != 0);
        }
    }
    return 0;
}

fn _complex34ToShowTmpString(r: *const real34_t, im: *const real34_t) void {
    var last: i16 = undefined;
    var real34_: real34_t = undefined;

    real34ToDisplayString(r, amNone, tmpString, &standardFont, 2000, 34, @intFromBool(LIMITEXP == 0), @intFromBool(FRONTSPACE == 0), NOIRFRAC);

    real34Copy(im, &real34_);
    last = SHOWLineSize;
    while (tmpString[@intCast(last)] != 0) {
        last += 1;
    }
    _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(last)), if (real34IsNegative(&real34_)) @as([*c]const u8, "-") else "+", 1);
    last += 1;
    _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(last)), complexUnit(), 2);
    last += 1;
    _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(last)), productSign(), 3);

    real34SetPositiveSign(&real34_);
    real34ToDisplayString(&real34_, amNone, tmpString + @as(usize, @intCast(2 * SHOWLineSize)), &standardFont, 2000, 34, @intFromBool(LIMITEXP == 0), @intFromBool(FRONTSPACE == 0), NOIRFRAC);

    if (frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(SHOWLineSize)), &standardFont, true, true) + frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(2 * SHOWLineSize)), &standardFont, true, true) <= SCREEN_WIDTH) {
        last = SHOWLineSize;
        while (tmpString[@intCast(last)] != 0) {
            last += 1;
        }
        _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(last)), tmpString + @as(usize, @intCast(2 * SHOWLineSize)), @intCast(strlen(tmpString + @as(usize, @intCast(2 * SHOWLineSize))) + 1));
        tmpString[@intCast(2 * SHOWLineSize)] = 0;
    }

    if (frontier_char_string.stringWidth(tmpString, &standardFont, true, true) + frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(SHOWLineSize)), &standardFont, true, true) <= SCREEN_WIDTH) {
        last = 0;
        while (tmpString[@intCast(last)] != 0) {
            last += 1;
        }
        _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(last)), tmpString + @as(usize, @intCast(SHOWLineSize)), @intCast(strlen(tmpString + @as(usize, @intCast(SHOWLineSize))) + 1));
        _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(SHOWLineSize)), tmpString + @as(usize, @intCast(2 * SHOWLineSize)), @intCast(strlen(tmpString + @as(usize, @intCast(2 * SHOWLineSize))) + 1));
        tmpString[@intCast(2 * SHOWLineSize)] = 0;
    }
}

pub export fn mimShowElement() callconv(.c) void {
    const savedDisplayFormat = displayFormat;
    const savedDisplayFormatDigits = displayFormatDigits;

    const i: i16 = frontier_matrix_editor.getIRegisterAsInt(true);
    const j: i16 = frontier_matrix_editor.getJRegisterAsInt(true);

    displayFormat = DF_ALL;
    displayFormatDigits = 0;

    var ix: u8 = 0;
    while (ix <= SHOWLineMax) : (ix += 1) {
        tmpString[@as(usize, ix) * @as(usize, @intCast(SHOWLineSize))] = 0;
    }

    temporaryInformation = TI_SHOW_REGISTER;

    const cols = openMatrixMIMPointer.realMatrix.header.matrixColumns;
    const elemIdx: usize = @intCast(@as(i32, i) * @as(i32, cols) + @as(i32, j));
    if (getRegisterDataType(@intCast(matrixIndex)) == dtReal34Matrix) {
        const elems = abi.matrixRealElems(&openMatrixMIMPointer.realMatrix);
        real34ToDisplayString(&elems[elemIdx], amNone, tmpString, &standardFont, 2000, 34, @intFromBool(LIMITEXP == 0), @intFromBool(FRONTSPACE == 0), NOIRFRAC);
    } else {
        const celems = abi.matrixComplexElems(&openMatrixMIMPointer.complexMatrix);
        _complex34ToShowTmpString(varReal34(&celems[elemIdx]), varImag34(&celems[elemIdx]));
    }

    displayFormat = savedDisplayFormat;
    displayFormatDigits = savedDisplayFormatDigits;
}

// ===========================================================================
// SHOW machinery (#if defined(OPTION_SHOW) is LIVE on every z47 target)
// ===========================================================================

const isXFNregisterValid3r = abi.registers.isXFNregisterValid3r;
fn isXFNShowing(r: calcRegister_t) bool {
    return frontier_softmenus.menu(0) == -MNU_SHOW and frontier_softmenus.menu(1) == -MNU_XXFCNS and isXFNregisterValid3r(r);
}

fn RegName() void {
    frontier_screen.viewRegName2(tmpString + 2100);
}

fn SHOW_reset() void {
    var ix: u8 = 0;
    while (ix <= SHOWLineMax) : (ix += 1) {
        tmpString[@as(usize, ix) * @as(usize, @intCast(SHOWLineSize))] = 0;
    }
    temporaryInformation = TI_SHOW_REGISTER_SMALL;
    RegName();
}

fn checkAndEat(source_p: *i16, last: i16, dest: *i16) void {
    word_break.checkAndEat(tmpString, source_p, last, dest, GROUPLEFT_DISABLED(), STD_SPACE_PUNCTUATION);
}

fn printXSHOW(am: i16, d: i16, df: i16, dfd: i16, dt: i16, tagPolar: bool_t) void {
    displayFormat = @intCast(df);
    displayFormatDigits = @intCast(dfd);
    var last: i16 = undefined;
    var src: i16 = undefined;
    var dest: i16 = undefined;
    var ww: i16 = undefined;
    const sreg: calcRegister_t = @intCast(showRegis);
    RegName();
    ww = frontier_char_string.stringWidth(tmpString + 2100, &numericFont, true, true);

    if (dt == dtReal34) {
        var real34_: real34_t = undefined;
        real34Copy(reg34(sreg), &real34_);
        frontier_conversion_angles.convertAngle34FromTo(&real34_, getRegisterAngularMode(sreg), @intCast(am));
        real34ToDisplayString(&real34_, @intCast(am), tmpString + 2100 + @as(usize, @intCast(stringByteLength(tmpString + 2100))), &numericFont, SCREEN_WIDTH - ww - 8 * 2, 34, @intFromBool(LIMITEXP == 0), @intFromBool(FRONTSPACE == 0), NOIRFRAC);
    } else if (dt == dtComplex34) {
        complex34ToDisplayString(regComplex34(sreg), tmpString + 2100 + @as(usize, @intCast(stringByteLength(tmpString + 2100))), &numericFont, SCREEN_WIDTH - ww - 8 * 2, 34, @intFromBool(LIMITEXP == 0), @intFromBool(FRONTSPACE == 0), NOIRFRAC, @intCast(getComplexRegisterAngularMode(sreg)), tagPolar, register_tag.expStep(getRegisterTag(sreg)));
    }

    if (frontier_char_string.stringWidth(tmpString + 2100, &numericFont, true, true) > SCREEN_WIDTH) {
        tmpString[2100] = 0;
    }

    last = 2100 + @as(i16, @intCast(stringByteLength(tmpString + 2100)));
    src = 2100;
    dest = d;
    while (src < last and frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), &numericFont, true, true) <= SCREEN_WIDTH - 8 * 2) {
        tmpString[@intCast(dest)] = tmpString[@intCast(src)];
        if ((tmpString[@intCast(dest)] & 0x80) != 0) {
            dest += 1;
            src += 1;
            tmpString[@intCast(dest)] = tmpString[@intCast(src)];
        }
        src += 1;
        dest += 1;
        tmpString[@intCast(dest)] = 0;
    }
}

fn dispM(regist: u16, prefix: [*c]u8) void {
    var prefixWidth: u32 = 0;
    const baseY: i16 = 20;
    const prefixPre: bool_t = 0;
    const prefixPost: bool_t = 0;
    prefixWidth = @intCast(frontier_char_string.stringWidth(prefix, &standardFont, true, true));
    temporaryInformation = TI_SHOWNOTHING;
    if (getRegisterDataType(@intCast(regist)) == dtReal34Matrix) {
        var matrix: real34Matrix_t = undefined;
        linkToRealMatrixRegister(@intCast(regist), &matrix);
        frontier_matrix_editor.showRealMatrix(&matrix, @intCast(prefixWidth), (regXp == 0), null);
        if (lastErrorCode != 0) {
            frontier_screen.refreshRegisterLine(errorMessageRegisterLine);
        }
        if (prefixWidth > 0) {
            _ = frontier_screen.showString(prefix, &standardFont, 1, baseY, 0, prefixPre, prefixPost);
        }
        if (temporaryInformation == TI_INACCURATE and regist == REGISTER_X) {
            _ = frontier_screen.showString("This result may be inaccurate", &standardFont, 1, @intCast(Y_POSITION_OF_ERR_LINE), 0, 1, 1);
        }
    } else if (getRegisterDataType(@intCast(regist)) == dtComplex34Matrix) {
        var matrix: complex34Matrix_t = undefined;
        linkToComplexMatrixRegister(@intCast(regist), &matrix);
        frontier_matrix_editor.showComplexMatrix(&matrix, @intCast(prefixWidth), getComplexRegisterAngularMode(@intCast(regist)), (getComplexRegisterPolarMode(@intCast(regist)) == amPolar), (regXp == 0));
        if (lastErrorCode != 0) {
            frontier_screen.refreshRegisterLine(errorMessageRegisterLine);
        }
        if (prefixWidth > 0) {
            _ = frontier_screen.showString(prefix, &standardFont, 1, baseY, 0, prefixPre, prefixPost);
        }
        if (temporaryInformation == TI_INACCURATE and regist == REGISTER_X) {
            _ = frontier_screen.showString("This result may be inaccurate", &standardFont, 1, @intCast(Y_POSITION_OF_ERR_LINE), 0, 1, 1);
        }
    }
}

// `src` is errorMessage for a number and the register's own data for a string. A
// string is not grouped: it takes no separator allowance, no eat-back, and its
// terminator prints as the closing quote.
fn prepIntoLines(src: [*c]const u8, grouped: bool, last: i16, source_p: *i16, fontToUse: *const font_t, maxWidth: i16, numberOfLines: i16, startingLine_arg: i16) void {
    // checktmpStringSep(SEP, a): previous 2 bytes != double-byte sep, prev byte
    // != single-byte sep, prev 2 bytes != STD_SPACE_FIGURE
    var SEP: [*c]const u8 = SEPARATOR_LEFT();
    var GRPWID: i8 = @intCast(GROUPWIDTH_LEFT());
    var GRP_DISABLED: bool = GROUPLEFT_DISABLED();

    if (strchr(src, '.') != null or strstr(src, RADIX34_MARK_STRING()) != null) {
        SEP = SEPARATOR_RIGHT();
        GRPWID = @intCast(GROUPWIDTH_RIGHT());
        GRP_DISABLED = GROUPRIGHT_DISABLED();
    }
    const Width_0: i16 = if (grouped) frontier_char_string.stringWidth(SEP, fontToUse, true, true) else 0;

    var d: i16 = undefined;
    var dest: i16 = 0;
    var sourceReturn: i16 = 0;
    d = 0;
    while (d <= numberOfLines * SHOWLineSize) : (d += SHOWLineSize) {
        tmpString[@intCast(d)] = 0;
    }
    d = startingLine_arg * SHOWLineSize;
    while (d <= (startingLine_arg + (numberOfLines - 1 + 1)) * SHOWLineSize) : (d += SHOWLineSize) {
        const dCounter: i16 = d - startingLine_arg * SHOWLineSize;
        dest = dCounter;
        if (!grouped and dCounter == 0 and source_p.* == 0) {
            // A string leads its first page with the register name and the opening quote.
            _ = frontier_char_string.xcopy(tmpString, tmpString + 2100, @intCast(stringByteLength(tmpString + 2100) + 1));
            dest += @intCast(stringByteLength(tmpString));
            tmpString[@intCast(dest)] = '\'';
            dest += 1;
            tmpString[@intCast(dest)] = 0;
        }

        // The slot bounds the line as well as the width.
        while ((source_p.* < last) and (dest < @as(i16, @intCast(TMP_STR_LENGTH)) - 6) and (dest - dCounter < SHOWLineSize - 2)) {
            const byte = src[@intCast(source_p.*)];
            tmpString[@intCast(dest)] = if (byte != 0) byte else '\'';
            var bytesToAdd: i16 = 1;

            if ((tmpString[@intCast(dest)] & 0x80) != 0) {
                dest += 1;
                source_p.* += 1;
                tmpString[@intCast(dest)] = src[@intCast(source_p.*)];
                bytesToAdd = 2;
            }
            dest += 1;
            tmpString[@intCast(dest)] = 0;
            source_p.* += 1;

            const currentWidth: i16 = frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(dCounter)), fontToUse, true, true);
            const allowedWidth: i16 = maxWidth - (if (dCounter == 0) @as(i16, 0) else Width_0);

            if (currentWidth >= allowedWidth) {
                dest -= bytesToAdd;
                source_p.* -= bytesToAdd;
                tmpString[@intCast(dest)] = 0;
                break;
            }
        }

        var cnt: u8 = @as(u8, @bitCast(GRPWID)) +% 1;
        while (true) {
            const c2 = cnt;
            cnt -%= 1;
            if (!(c2 != 0 and source_p.* < last and grouped and !GRP_DISABLED)) break;
            // checktmpStringSep(SEP, dest)
            const a = dest;
            const isSep =
                (SEP[1] != 1 and tmpString[@intCast(a - 2)] == SEP[0] and tmpString[@intCast(a - 1)] == SEP[1]) or
                (SEP[1] == 1 and tmpString[@intCast(a - 1)] == SEP[0]) or
                (tmpString[@intCast(a - 2)] == STD_SPACE_FIGURE[0] and tmpString[@intCast(a - 1)] == STD_SPACE_FIGURE[1]);
            if (!isSep) {
                dest -= 1;
                source_p.* -= 1;
            } else {
                dest -= 1;
                source_p.* -= 1;
                if ((SEP[0] & 0x80) != 0 and SEP[1] != 1) {
                    dest -= 1;
                    source_p.* -= 1;
                }
                break;
            }
        }

        tmpString[@intCast(dest)] = 0;
        if (d == (startingLine_arg + (numberOfLines - 1)) * SHOWLineSize) {
            sourceReturn = source_p.*;
        }
    }

    source_p.* = sourceReturn;
}

fn showShortIntegerLine(showRegis_p: calcRegister_t, tag: i16, startOffset: i16, numLines: i16, showName: bool) void {
    var src: i16 = undefined;
    var last: i16 = undefined;
    var d: i16 = undefined;
    var dest: i16 = undefined;
    const lastSlot: i16 = startOffset + (numLines - 1) * SHOWLineSize;
    const scratch: i16 = 12 * SHOWLineSize; // the digits are built from scratch + ERROR_MESSAGE_LENGTH / 2 on, and they end below 2100
    setRegisterTag(showRegis_p, @intCast(tag));
    if (showName) {
        frontier_screen.viewRegName2(tmpString + @as(usize, @intCast(scratch))); // name at scratch, where the digits are put after it
    } else {
        tmpString[@intCast(scratch)] = 0;
    }
    shortIntegerToDisplayString(showRegis_p, tmpString + @as(usize, @intCast(scratch)) + @as(usize, @intCast(stringByteLength(tmpString + @as(usize, @intCast(scratch))))), 1, noBaseOverride, SCREEN_WIDTH);
    last = scratch + @as(i16, @intCast(stringByteLength(tmpString + @as(usize, @intCast(scratch)))));
    src = scratch;
    tmpString[@intCast(startOffset)] = 0;
    d = startOffset;
    while (d <= lastSlot) : (d += SHOWLineSize) {
        dest = d;
        tmpString[@intCast(d)] = 0;
        if (dest != startOffset) {
            _ = strcat(tmpString + @as(usize, @intCast(dest)), "  ");
            dest += 2;
        }
        while (src < last and (dest - d) < SHOWLineSize - 2) {
            tmpString[@intCast(dest)] = tmpString[@intCast(src)];
            if ((tmpString[@intCast(dest)] & 0x80) != 0) {
                dest += 1;
                src += 1;
                tmpString[@intCast(dest)] = tmpString[@intCast(src)];
            }
            src += 1;
            dest += 1;
            tmpString[@intCast(dest)] = 0;
        }
        checkAndEat(&src, last, &dest);
    }
}

// ===========================================================================
// fnC47Show (OPTION_SHOW is defined -> this full body is live everywhere)
// ===========================================================================
const dtXFN: i32 = 100;

pub export fn fnC47Show(fnShow_param: u16) callconv(.c) void {
    const savedDisplayFormat = displayFormat;
    const savedDisplayFormatDigits = displayFormatDigits;
    const ssf0: u64 = systemFlags0;
    const ssf1: u64 = systemFlags1;
    var dest: i16 = 0;
    var last: i16 = 0;
    var d: i16 = undefined;
    var i: i16 = undefined;
    var aa: i16 = undefined;
    var bb: i16 = undefined;
    var cc: i16 = undefined;
    var dd: i16 = undefined;
    var numberOfLines: i16 = 0;

    displayFormat = DF_ALL;
    displayFormatDigits = 0;
    if (comptime option_mx_show) {
        // Stash the user format, so the matrix pages can draw in it
        showMatrixUserDisplayFormat = savedDisplayFormat;
        showMatrixUserDisplayFormatDigits = savedDisplayFormatDigits;
    }

    switch (fnShow_param) {
        NOPARAM => {
            frontier_softmenus.showSoftmenu(-MNU_SHOW);
            source = 0;
            showRegis = REGISTER_X;
            startingLine = 0;
            IntShowMode = SHOWAUTO;
        },
        ITM_RS => {
            if (getRegisterDataType(@intCast(showRegis)) == dtLongInteger or isXFNShowing(@intCast(showRegis))) {
                if (IntShowMode == SHOWTNY) {
                    startingLine = 0;
                    source = 0;
                    IntShowMode = SHOWAUTO;
                } else if (IntShowMode != SHOWSML) {
                    startingLine = 0;
                    source = 0;
                    IntShowMode = SHOWSML;
                } else {
                    startingLine += 10;
                    if (startingLine >= 30 or source == last) {
                        startingLine = 0;
                        source = 0;
                        IntShowMode = SHOWTNY;
                    }
                }
            } else if (getRegisterDataType(@intCast(showRegis)) == dtString) {
                // A string pages on source alone, one screen at a time: big, then
                // standard, then tiny.
                if (IntShowMode == SHOWTNY) {
                    source = 0;
                    IntShowMode = SHOWAUTO;
                } else if (IntShowMode != SHOWSML) {
                    source = 0;
                    IntShowMode = SHOWSML;
                } else if (source > @as(i16, @intCast(stringByteLength(regString(@intCast(showRegis)))))) {
                    // source passes the length only once the closing quote is printed
                    source = 0;
                    IntShowMode = SHOWTNY;
                }
            }
        },
        ITM_UP1 => {
            source = 0;
            startingLine = 0;
            IntShowMode = SHOWAUTO;
            if (showRegis == 9999) {
                showRegis = @intCast(REGISTER_X);
            } else {
                if (showRegis >= @as(u16, @intCast(FIRST_NAMED_VARIABLE)) + numberOfNamedVariables - 1) {
                    showRegis = @intCast(FIRST_GLOBAL_REGISTER);
                } else if (showRegis == @as(u16, @intCast(LAST_SPARE_REGISTER))) {
                    showRegis = @intCast(FIRST_NAMED_VARIABLE);
                } else {
                    showRegis += 1;
                }
                while (!frontier_store.regInRange(showRegis) and showRegis < @as(u16, @intCast(FIRST_NAMED_VARIABLE)) + numberOfNamedVariables) {
                    showRegis += 1;
                }
            }
        },
        ITM_DOWN1 => {
            source = 0;
            startingLine = 0;
            IntShowMode = SHOWAUTO;
            if (showRegis == 9999) {
                showRegis = @intCast(REGISTER_X);
            } else {
                if (showRegis == @as(u16, @intCast(FIRST_GLOBAL_REGISTER))) {
                    showRegis = @intCast(@as(i32, FIRST_NAMED_VARIABLE) + numberOfNamedVariables - 1);
                } else if (showRegis == @as(u16, @intCast(FIRST_NAMED_VARIABLE))) {
                    showRegis = @intCast(LAST_SPARE_REGISTER);
                } else {
                    showRegis -= 1;
                }
                while (!frontier_store.regInRange(showRegis) and showRegis != @as(u16, @intCast(FIRST_GLOBAL_REGISTER))) {
                    showRegis -= 1;
                }
            }
        },
        ITM_NOP => {},
        else => {},
    }

    storeShowStatus(); // the switch above has chosen the page; keep its start so a later recallShowStatus() repaints this same page, not the next one

    SHOW_reset();
    // The real34 page sets it again below; every other page keeps the standard line at two registers.
    overrideShowBottomLine = 0;

    var selection: i32 = @intCast(getRegisterDataType(@intCast(showRegis)));

    if (isXFNShowing(@intCast(showRegis))) {
        switch (showRegis) {
            90, 93, 96, @as(u16, @intCast(REGISTER_X)), @as(u16, @intCast(REGISTER_T)) => {
                selection = dtXFN;
            },
            else => {},
        }
    }

    blk_switch: {
        if (selection == dtXFN) {
            _ = strcpy(errorMessage, tmpString + 2100);
            if (registerFMAOutputString(@intCast(showRegis), if (showRegis == @as(u16, @intCast(REGISTER_X))) "XY+Z = " else if (showRegis == @as(u16, @intCast(REGISTER_T))) "TA+B = " else "FMA: ", errorMessage + @as(usize, @intCast(stringByteLength(errorMessage)))) != 0) {
                // goto XFNentryPoint -> falls into the dtLongInteger body after the strcpy
                fnC47Show_longIntBody(&last, &dest, &numberOfLines);
            }
            break :blk_switch;
        } else if (selection == dtLongInteger) {
            _ = strcpy(errorMessage, tmpString + 2100);
            longIntegerRegisterToDisplayString(@intCast(showRegis), errorMessage + @as(usize, @intCast(stringByteLength(tmpString + 2100))), WRITE_BUFFER_LEN, 25 * SCREEN_WIDTH, 1010, 0);
            fnC47Show_longIntBody(&last, &dest, &numberOfLines);
            break :blk_switch;
        } else if (selection == dtReal34 or (option_unit_algebra and selection == abi.units.dtUnitReal34)) { // a unit value: the digits show like a real, the unit takes its own line
            temporaryInformation = TI_SHOW_REGISTER_BIG;
            var angleM: i16 = @intCast(getRegisterAngularMode(@intCast(showRegis)));
            if (angleM == amDMS) {
                angleM = amDegree;
            }
            real34ToDisplayString(reg34(@intCast(showRegis)), @intCast(angleM), tmpString + 2100 + @as(usize, @intCast(stringByteLength(tmpString + 2100))), &numericFont, SCREEN_WIDTH * 2, 34, @intFromBool(LIMITEXP == 0), @intFromBool(FRONTSPACE == 0), NOIRFRAC);
            last = 2100 + @as(i16, @intCast(stringByteLength(tmpString + 2100)));
            source = 2100;
            d = 0;
            while (d <= 3 * SHOWLineSize) : (d += SHOWLineSize) {
                dest = d;
                tmpString[@intCast(d)] = 0;
                while (source < last and frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), &numericFont, true, true) <= SCREEN_WIDTH - 8 * 2 - 5) {
                    const sl = SEPARATOR_LEFT();
                    const sr = SEPARATOR_RIGHT();
                    if ((tmpString[@intCast(source)] == sl[0] and (if (sl[1] == 1) true else tmpString[@intCast(source + 1)] == sl[1])) or
                        (tmpString[@intCast(source)] == sr[0] and (if (sr[1] == 1) true else tmpString[@intCast(source + 1)] == sr[1])))
                    {
                        aa = source;
                        if ((tmpString[@intCast(aa)] & 0x80) != 0) aa += 2;
                        if ((tmpString[@intCast(aa)] & 0x80) != 0) aa += 2;
                        if ((tmpString[@intCast(aa)] & 0x80) != 0) aa += 2;
                        if ((tmpString[@intCast(aa)] & 0x80) != 0) aa += 2;
                        var tmpString20: [20]u8 = undefined;
                        tmpString20[0] = 0;
                        _ = frontier_char_string.xcopy(&tmpString20, tmpString + @as(usize, @intCast(source)), @intCast(aa - source));
                        tmpString20[@intCast(aa - source)] = 0;
                        if (frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), &numericFont, true, true) + frontier_char_string.stringWidth(&tmpString20, &numericFont, true, true) > SCREEN_WIDTH - 8 * 2 - 5) {
                            break;
                        }
                    }

                    tmpString[@intCast(dest)] = tmpString[@intCast(source)];
                    if ((tmpString[@intCast(dest)] & 0x80) != 0) {
                        dest += 1;
                        source += 1;
                        tmpString[@intCast(dest)] = tmpString[@intCast(source)];
                    }
                    source += 1;
                    dest += 1;
                    tmpString[@intCast(dest)] = 0;
                }
            }

            if (option_unit_algebra and selection == abi.units.dtUnitReal34) {
                tmpString[@intCast(4 * SHOWLineSize)] = '_'; // the underscore the stack shows between the digits and the unit
                unitToDisplayString(abi.registerUnitBlob(@intCast(showRegis)), tmpString[@intCast(4 * SHOWLineSize + 1)..]);
                break :blk_switch;
            }
            if (getRegisterAngularMode(@intCast(showRegis)) != amNone) {
                aa = 0;
                bb = 0;
                cc = 0;
                dd = 0;
                switch (getRegisterAngularMode(@intCast(showRegis))) {
                    amDegree => {
                        aa = amDMS;
                        bb = amRadian;
                        cc = amMultPi;
                        dd = amGrad;
                    },
                    amRadian => {
                        aa = amMultPi;
                        bb = amDegree;
                        cc = amDMS;
                        dd = amGrad;
                    },
                    amGrad => {
                        aa = amDegree;
                        bb = amDMS;
                        cc = amRadian;
                        dd = amMultPi;
                    },
                    amMultPi => {
                        aa = amRadian;
                        bb = amDegree;
                        cc = amDMS;
                        dd = amGrad;
                    },
                    amDMS => {
                        aa = amDMS;
                        bb = amRadian;
                        cc = amMultPi;
                        dd = amGrad;
                    },
                    else => {},
                }

                overrideShowBottomLine = 40;
                printXSHOW(aa, 2 * SHOWLineSize, displayFormat, displayFormatDigits, dtReal34, 0);
                printXSHOW(bb, 3 * SHOWLineSize, displayFormat, displayFormatDigits, dtReal34, 0);
                printXSHOW(cc, 4 * SHOWLineSize, displayFormat, displayFormatDigits, dtReal34, 0);
                printXSHOW(dd, 5 * SHOWLineSize, displayFormat, displayFormatDigits, dtReal34, 0);
            } else {
                overrideShowBottomLine = 30;
                setSystemFlag(@intCast(FLAG_ENGOVR));
                printXSHOW(amNone, 3 * SHOWLineSize, DF_SF, 6, dtReal34, 0);
                printXSHOW(amNone, 4 * SHOWLineSize, DF_UN, 3, dtReal34, 0);
                printXSHOW(amNone, 5 * SHOWLineSize, DF_SCI, 3, dtReal34, 0);
            }
            break :blk_switch;
        } else if (selection == dtComplex34) {
            temporaryInformation = TI_SHOW_REGISTER_BIG;

            complex34ToDisplayString(regComplex34(@intCast(showRegis)), tmpString, &numericFont, 2000, 34, LIMITEXP, FRONTSPACE, NOIRFRAC, @intCast(getComplexRegisterAngularMode(@intCast(showRegis))), @intFromBool(getComplexRegisterPolarMode(@intCast(showRegis)) != 0), register_tag.expStep(getRegisterTag(@intCast(showRegis))));
            i = @as(i16, @intCast(stringByteLength(tmpString))) - 1;
            while (i > 0) : (i -= 1) {
                if (tmpString[@intCast(i)] == 0x08) {
                    tmpString[@intCast(i)] = 0x05;
                }
            }

            last = 2100;
            while (tmpString[@intCast(last)] != 0) {
                last += 1;
            }
            _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(last)), tmpString + 0, @intCast(strlen(tmpString + 0) + 1));
            tmpString[0] = 0;

            const strWid: i32 = frontier_char_string.stringWidth(tmpString + 2100, &numericFont, true, true);
            d = 2100;
            var hadFirstRealDigit: i16 = 0;
            while (d < 2100 + @as(i16, @intCast(stringByteLength(tmpString + 2100)))) {
                if (hadFirstRealDigit == 0 and tmpString[@intCast(d)] >= '0' and tmpString[@intCast(d)] <= '9') {
                    hadFirstRealDigit = d - 2100;
                }
                if (hadFirstRealDigit > 0 and (tmpString[@intCast(d)] == '+' or tmpString[@intCast(d)] == '-')) {
                    break;
                }
                d = 2100 + frontier_char_string.stringNextGlyph(tmpString + 2100, d - 2100);
            }
            const tmpp: i8 = @bitCast(tmpString[@intCast(d)]);
            tmpString[@intCast(d)] = 0;
            const strWidReal: i32 = frontier_char_string.stringWidth(tmpString + 2100, &numericFont, true, true);
            tmpString[@intCast(d)] = @bitCast(tmpp);
            const strWidImag: i32 = frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), &numericFont, true, true);
            var strWidCur: i32 = 0;
            var changedOverToImag: bool = false;

            last = 2100 + @as(i16, @intCast(stringByteLength(tmpString + 2100)));
            source = 2100;
            d = 0;
            while (d <= 3 * SHOWLineSize) : (d += SHOWLineSize) {
                dest = d;
                tmpString[@intCast(d)] = 0;
                while (source < last and frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), &numericFont, true, true) <= SCREEN_WIDTH - 8 * 2 - 5) {
                    tmpString[@intCast(dest)] = tmpString[@intCast(source)];
                    if ((tmpString[@intCast(dest)] & 0x80) != 0) {
                        dest += 1;
                        source += 1;
                        tmpString[@intCast(dest)] = tmpString[@intCast(source)];
                    }
                    source += 1;
                    dest += 1;
                    tmpString[@intCast(dest)] = 0;

                    const strWidLim: i32 = @divTrunc(55 * (if (changedOverToImag) strWidImag else strWidReal), 100);
                    strWidCur = frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), &numericFont, true, true);

                    if ((strWidCur >= SCREEN_WIDTH - 60 and strWidCur > strWidLim) and tmpString[@intCast(source - 2)] == 160 and tmpString[@intCast(source - 1)] == 5) {
                        break;
                    }
                    if (d == 0 and source - 2100 > hadFirstRealDigit and strWid > SCREEN_WIDTH and (!(getComplexRegisterPolarMode(@intCast(showRegis)) == amPolar) and (tmpString[@intCast(source)] == '+' or tmpString[@intCast(source)] == '-'))) {
                        break;
                    }
                    if (source - 2100 > hadFirstRealDigit and (tmpString[@intCast(source)] == '+' or tmpString[@intCast(source + 1)] == '-')) {
                        changedOverToImag = true;
                    }
                    const radix = RADIX34_MARK_STRING();
                    const cu = complexUnit();
                    if (d > 0 and
                        ((!(getComplexRegisterPolarMode(@intCast(showRegis)) == amPolar) and (tmpString[@intCast(source)] == '+' or tmpString[@intCast(source)] == '-')) or
                            (frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), &numericFont, true, true) >= @divTrunc(@as(i32, SCREEN_WIDTH) * 4, 5) and tmpString[@intCast(source)] == radix[0] and tmpString[@intCast(source + 1)] == radix[1]) or
                            (getSystemFlag(FLAG_CPXMULT) != 0 and tmpString[@intCast(source)] == cu[0] and tmpString[@intCast(source + 1)] == cu[1])))
                    {
                        break;
                    }
                }
            }

            overrideShowBottomLine = 20;
            setSystemFlag(@intCast(FLAG_ENGOVR));
            printXSHOW(amNone, 4 * SHOWLineSize, DF_SF, 4, dtComplex34, 1);
            printXSHOW(amNone, 5 * SHOWLineSize, DF_SF, 4, dtComplex34, 0);
            break :blk_switch;
        } else if (selection == dtShortInteger) {
            temporaryInformation = TI_SHOW_REGISTER_BIG;

            var aa2: i16 = 0;
            var aa3: i16 = 0;
            var aa4: i16 = 0;
            var aa5: i16 = 0;
            aa = @intCast(getRegisterTag(@intCast(showRegis)));
            switch (aa) {
                2 => {
                    aa2 = 8;
                    aa3 = 10;
                    aa4 = 16;
                    aa5 = aa;
                },
                4 => {
                    aa2 = 2;
                    aa3 = 8;
                    aa4 = 16;
                    aa5 = aa;
                },
                8 => {
                    aa2 = 2;
                    aa3 = 10;
                    aa4 = 16;
                    aa5 = aa;
                },
                10 => {
                    aa2 = 2;
                    aa3 = 8;
                    aa4 = 16;
                    aa5 = aa;
                },
                16 => {
                    aa2 = 2;
                    aa3 = 8;
                    aa4 = 10;
                    aa5 = aa;
                },
                3, 5, 6, 7, 9, 11, 12, 13, 14, 15 => {
                    aa2 = 2;
                    aa3 = 10;
                    aa4 = 16;
                    aa5 = aa;
                },
                else => {},
            }
            showShortIntegerLine(@intCast(showRegis), aa2, 0, 2, true);
            showShortIntegerLine(@intCast(showRegis), aa3, 2 * SHOWLineSize, 1, false);
            showShortIntegerLine(@intCast(showRegis), aa4, 3 * SHOWLineSize, 1, false);
            showShortIntegerLine(@intCast(showRegis), aa5, 4 * SHOWLineSize, 2, false);

            setRegisterTag(@intCast(showRegis), @intCast(aa));
            break :blk_switch;
        } else if (selection == dtTime) {
            _ = strcpy(tmpString, tmpString + 2100);
            temporaryInformation = TI_SHOW_REGISTER_BIG;
            timeToDisplayString(@intCast(showRegis), tmpString + @as(usize, @intCast(stringByteLength(tmpString + 2100))), 1);
            break :blk_switch;
        } else if (selection == dtDate) {
            _ = strcpy(tmpString, tmpString + 2100);
            temporaryInformation = TI_SHOW_REGISTER_BIG;
            dateToDisplayString(@intCast(showRegis), tmpString + @as(usize, @intCast(stringByteLength(tmpString + 2100))));
            break :blk_switch;
        } else if (selection == dtString) {
            const strData = regString(@intCast(showRegis));
            last = @intCast(stringByteLength(strData) + 1); // one past the string, where the terminator prints as the closing quote

            if (IntShowMode == SHOWAUTO) { // the big font keeps the string up to four lines
                temporaryInformation = TI_SHOW_REGISTER_BIG;
                numberOfLines = 4;
                prepIntoLines(strData, false, last, &source, &numericFont, SCREEN_WIDTH, numberOfLines, 0);
                if (tmpString[@intCast(numberOfLines * SHOWLineSize)] == 0) {
                    break :blk_switch;
                }
                source = 0;
                IntShowMode = SHOWSML;
            }

            if (IntShowMode == SHOWSML) {
                temporaryInformation = TI_SHOW_REGISTER_SMALL;
                numberOfLines = 10;
                prepIntoLines(strData, false, last, &source, &standardFont, SCREEN_WIDTH, numberOfLines, 0);
            } else {
                temporaryInformation = TI_SHOW_REGISTER_TINY;
                numberOfLines = 20; // 21 are drawn, but a 21st run-over slot sits past tmpString; 20 lines take 1180 glyphs
                prepIntoLines(strData, false, last, &source, &tinyFont, SCREEN_WIDTH, numberOfLines, 0);
            }

            if (tmpString[@intCast(numberOfLines * SHOWLineSize)] != 0) {
                // More to come: the last visible line ends in an ellipsis and R/S brings the next page.
                const pageFont = if (temporaryInformation == TI_SHOW_REGISTER_SMALL) &standardFont else &tinyFont;
                d = (numberOfLines - 1) * SHOWLineSize;
                i = @intCast(stringByteLength(tmpString + @as(usize, @intCast(d))));
                while (i > 0 and (i > SHOWLineSize - 7 or
                    frontier_char_string.stringWidth(tmpString + @as(usize, @intCast(d)), pageFont, true, true) +
                        frontier_char_string.stringWidth(STD_ELLIPSIS, pageFont, true, true) >= SCREEN_WIDTH))
                {
                    i = frontier_char_string.stringPrevGlyph(tmpString + @as(usize, @intCast(d)), i);
                    tmpString[@intCast(d + i)] = 0;
                    // A glyph the ellipsis displaces is printed again on the next page.
                    source = frontier_char_string.stringPrevGlyph(strData, source);
                }
                _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(d + i)), STD_ELLIPSIS, 2);
                tmpString[@intCast(d + i + 2)] = 0;
            }
            break :blk_switch;
        } else if (selection == dtConfig) {
            temporaryInformation = TI_SHOW_REGISTER_BIG;
            _ = frontier_char_string.xcopy(tmpString, "Configuration data", 19);
            break :blk_switch;
        } else if (selection == dtReal34Matrix or selection == dtComplex34Matrix) {
            frontier_screen.clearScreenOld(@intFromBool(clrStatusBar == 0), clrRegisterLines, clrSoftkeys);
            dispM(showRegis, tmpString + 2100);
            frontier_screen.drawSinglePixelFullWidthLine(Y_POSITION_OF_REGISTER_T_LINE - 4);
            hourGlassIconEnabled = false; // the refresh below is skipped, so clear the hourglass here
            showHideHourGlass();
            // the matrix is drawn here; leave the stack and the menu to the refresh
            screenUpdatingMode |= (SCRUPD_MANUAL_MENU | SCRUPD_MANUAL_STACK);
            temporaryInformation = TI_SHOWNOTHING;
            if (programRunStop == PGM_RUNNING) {
                frontier_screen.refreshScreen(150);
                frontier_input.fnPause(10);
                temporaryInformation = TI_NO_INFO;
            }
            break :blk_switch;
        } else {
            temporaryInformation = TI_NO_INFO;
            frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                if (comptime !dmcp_build) {
                    abi.fmtBufZ(errorMessage[0..512], "cannot SHOW {s}{s}", .{ @as([*:0]const u8, tmpString + 2100), @as([*:0]const u8, frontier_debug.getRegisterDataTypeName(@intCast(showRegis), true, false)) });
                    moreInfoOnError("In function fnC47Show:", errorMessage, null, null);
                }
            }
            return;
        }
    }

    displayFormat = savedDisplayFormat;
    displayFormatDigits = savedDisplayFormatDigits;
    systemFlags0 = ssf0;
    systemFlags1 = ssf1;

    // Painted once the page is built: a refresh taken before it left a preview's partial clear standing on the screen.
    frontier_screen.refreshScreen(153);
}

// The dtLongInteger / XFN shared body (XFNentryPoint .. end of case dtLongInteger).
fn fnC47Show_longIntBody(last: *i16, dest: *i16, numberOfLines: *i16) void {
    last.* = @intCast(stringByteLength(errorMessage));
    const glyphNumber: i16 = @intCast(frontier_char_string.stringGlyphLength(errorMessage));

    blk_li: {
        if (IntShowMode == SHOWAUTO) {
            if (glyphNumber < 170) {
                temporaryInformation = TI_SHOW_REGISTER_BIG;
                numberOfLines.* = 6;
                startingLine = 0;
                const sourcemem: i16 = source;
                prepIntoLines(errorMessage, true, last.*, &source, &numericFont, SCREEN_WIDTH, numberOfLines.*, startingLine);
                if (tmpString[@intCast(numberOfLines.* * SHOWLineSize)] == 0) {
                    break :blk_li;
                }
                source = sourcemem;
                IntShowMode = SHOWSML;
            } else {
                IntShowMode = SHOWSML;
            }
        }

        if (IntShowMode == SHOWSML) {
            SHOW_reset();
            temporaryInformation = TI_SHOW_REGISTER_SMALL;
            numberOfLines.* = 10;
            prepIntoLines(errorMessage, true, last.*, &source, &standardFont, SCREEN_WIDTH, numberOfLines.*, startingLine);
            if (tmpString[0] != 0) {
                // goto goBreak1
                fnC47Show_goBreak1(numberOfLines.*);
                break :blk_li;
            } else {
                startingLine = 0;
                source = 0;
                dest.* = 0;
                IntShowMode = SHOWTNY;
            }
        }

        if (IntShowMode == SHOWTNY) {
            SHOW_reset();
            temporaryInformation = TI_SHOW_REGISTER_TINY;
            numberOfLines.* = @intCast(minI(21, SHOWLineMax));
            startingLine = 0;
            prepIntoLines(errorMessage, true, last.*, &source, &tinyFont, SCREEN_WIDTH, numberOfLines.*, startingLine);
            fnC47Show_goBreak1(numberOfLines.*);
        }
    }
}

fn fnC47Show_goBreak1(numberOfLines: i16) void {
    if (tmpString[@intCast(numberOfLines * SHOWLineSize)] != 0) {
        var ii: i16 = frontier_char_string.stringLastGlyph(tmpString + @as(usize, @intCast((numberOfLines - 1) * SHOWLineSize)));
        source = frontier_char_string.stringPrevNumberGlyph(errorMessage, source);

        if (IntShowMode == SHOWSML) {
            while (ii > 10 and (frontier_char_string.stringWidth(tmpString + @as(usize, @intCast((numberOfLines - 1) * SHOWLineSize)), &standardFont, true, true) + frontier_char_string.stringWidth(STD_ELLIPSIS, &standardFont, true, true) + frontier_char_string.stringWidth(STD_SPACE_6_PER_EM, &standardFont, true, true)) >= SCREEN_WIDTH) {
                source = frontier_char_string.stringPrevNumberGlyph(errorMessage, source);
                tmpString[@intCast((numberOfLines - 1) * SHOWLineSize + ii)] = 0;
                ii = frontier_char_string.stringPrevNumberGlyph(tmpString + @as(usize, @intCast((numberOfLines - 1) * SHOWLineSize)), ii);
            }
        }

        _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast((numberOfLines - 1) * SHOWLineSize + ii)), STD_ELLIPSIS, 2);
        ii += 2;
        _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast((numberOfLines - 1) * SHOWLineSize + ii)), STD_SPACE_6_PER_EM, 2);
        ii += 2;
        tmpString[@intCast((numberOfLines - 1) * SHOWLineSize + ii)] = 0;
    }
}

// ===========================================================================
// _view / fnView / fnAview / fnPrompt
// ===========================================================================
// Keeps the SHOW paging of the page now on screen, so recallShowStatus() can repaint
// that same page after a capture or a preview label overwrote it.
fn storeShowStatus() void {
    savedShowRegis = showRegis;
    savedSource = source;
    savedStartingLine = startingLine;
    savedIntShowMode = IntShowMode;
}

// Puts back the paging storeShowStatus() kept; fnC47Show(ITM_NOP) then re-renders
// the page that was on screen, from its own start.
pub export fn recallShowStatus() callconv(.c) void {
    showRegis = savedShowRegis;
    source = savedSource;
    startingLine = savedStartingLine;
    IntShowMode = savedIntShowMode;
}

fn _view(regist: u16) void {
    if (frontier_store.regInRange(regist)) {
        currentViewRegister = regist;
        temporaryInformation = TI_VIEW_REGISTER;
        if (programRunStop == PGM_RUNNING) {
            screenUpdatingMode &= ~(SCRUPD_MANUAL_STATUSBAR | SCRUPD_SKIP_STATUSBAR_ONE_TIME);
            frontier_screen.refreshScreen(151);
        }
    }
}

pub export fn fnView(regist: u16) callconv(.c) void {
    _view(regist);
    if (comptime ir_printing) {
        printViewAview(ITM_VIEW, regist);
    }
}

pub export fn fnAview(regist: u16) callconv(.c) void {
    _view(regist);
    if (comptime ir_printing) {
        printViewAview(ITM_AVIEW, regist);
    }
}

pub export fn fnPrompt(regist: u16) callconv(.c) void {
    _view(regist);
    if (comptime ir_printing) {
        printInputPrompt(ITM_PROMPT, regist);
    }
    frontier_lbl_gto_xeq.fnStopProgram(NOPARAM);
}
