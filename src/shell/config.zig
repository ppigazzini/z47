const std = @import("std");
const keys_management = @import("program/keys_management.zig");
const matrix_lifecycle = @import("matrix_editor/matrix_lifecycle.zig");
const frontend_settings = @import("frontend_settings.zig");
const display_format = @import("display/display_format.zig");
// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/config.c: calculator configuration, the RESET machinery
// (fnReset/doFnReset/fnClrMod), profile presets (HP35/JM/RJ/C47), the flat
// Settings[] preset table walked by Sett(), region/word-size/rounding setters,
// the confirmation system, and the DMCP battery/menu glue. doFnReset and fnClrMod
// run at every calculator reset, so this owner is test-reachable: zig build test
// exercises it through the reset path.
//
// Some functions that config.c defines are owned by OTHER owners
// (frontend_settings, clear_all and keys_management; frontier.zig exports most of
// the frontend_settings commands under their C names): fnSetGapChar,
// fnSettingsDispFormat{GrpL,Grp1Lo,Grp1L,GrpR}, fnMenuGap{L,RX,R}, fnIntegerMode,
// fnWho, fnVersion,
// fnSetRoundingMode, fnSetSignificantDigits, fnSetBaseNr, fnSetFractionDigits,
// fnAngularMode, fnFractionType, fnRange, fnHide, fnConfirmationYes,
// fnConfirmationNo, fnGetRange, fnGetHide, fnGetLastErr, fnClAll and
// fnKeysManagement. This owner reaches the ones it calls by importing them.
//
// Three keys helper functions and three small cross-owner helpers
// (z47_frontier_keys_to_user_case,
// z47_frontier_keys_from_user_case, z47_frontier_keys_user_layout_reset_case,
// z47_frontier_push_u32_to_x, z47_frontier_release_saved_statistical_sums,
// z47_frontier_is_r47_fam) are defined here as pub fn for the owners that
// import this one (keys_management, clear_all, frontend_settings).
//
// C ARRAYS are bound by address via @extern([*c]const T, ...) — never via a
// pointer-typed extern (which would load the first element as a pointer and SEGV):
// allReservedVariables, indexOfItems, configSettings (file-local but treated as a
// const table), Settings, confirmationTI, indexOfStrings, indexOfMsgs, msg2,
// kbd_usr, and the calcModel-dependent kbd_std_* layout tables.
//
// align(4): reserved-variable register data comes from the 4-byte block allocator
// (TO_PCMEMPTR / allocC47Blocks), so every view of it is align(4): on the 64-bit
// host a pool block promises no more than that.
//
// Firmware-only (DMCP_BUILD) code is gated on comptime dmcp_build; DMCP ROM
// functions are reached through the dmcp_rom function table. SET_ST(STAT_PGM_END)
// writes the fixed-address sdb.calc_state word. PC_BUILD-only code is
// host-only.
// Dead code (VERBOSE_LEVEL == -1 printf blocks, /* */-commented bodies,
// MONITOR_VOLTAGE_INTEGRATOR) is skipped. defines.h defines OPTION_HP35 and
// OPTION_DEVPROFILES for every z47 build -- host and DMCP alike, since every DMCP
// package is TWO_FILE_PGM and the block common to packages 1-4 defines both -- so
// the fnSetHP35 / fnSetJM / fnSetRJ bodies are compiled in full.

const builtin = @import("builtin");
const frontier_build_options = @import("frontier_build_options");
const dmcp_build: bool = frontier_build_options.dmcp_build;
const old_hw: bool = frontier_build_options.old_hw;
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const is_testsuite_build: bool = frontier_build_options.is_testsuite_build;
const ir_printing: bool = frontier_build_options.ir_printing;
const option_samplepgms: bool = frontier_build_options.option_samplepgms;
const option_lp_dp_timing: bool = frontier_build_options.option_lp_dp_timing;
const option_drg_cfg: bool = frontier_build_options.option_drg_cfg;
// The units DRG steps through after RESET: radian, grad and degree.
const DRG_CONFIG_DEFAULT: u8 = (1 << 0) | (1 << 1) | (1 << 2);
const option_atext_fonts: bool = frontier_build_options.option_atext_fonts;

const code_section = abi.codeSection(dmcp_build and old_hw);

const code_data_section = abi.codeDataSection(dmcp_build and old_hw);

// The fixed sdb.calc_state address.
const STAT_PGM_END: u32 = 1 << 9;

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const bool_t = bool;
const calcRegister_t = i16;
const angularMode_t = c_int;
const DECNUMUNITS = 25;

const real34_t = abi.Real34;
const abi = @import("abi"); // shared ABI bindings
const frontier_addons = @import("extensions/addons.zig");
const adm_encoding = @import("input/adm_encoding.zig"); // pure external-ADM angular encoding
const word_size_math = @import("word_size_math.zig"); // pure short-integer word-size resolution
const vbat_integrator = @import("vbat_integrator.zig"); // pure battery-voltage integrator
const frontier_assign = @import("input/assign.zig");
const frontier_bufferize = @import("display/bufferize.zig");
const frontier_calc_mode = @import("calc_mode.zig");
const frontier_char_string = @import("display/text/char_string.zig");
const frontier_date_time = @import("convert/date_time.zig");
const rom = @import("dmcp_rom");
const frontier_error = @import("error.zig");
const frontier_font_browser = @import("browsers/font_browser.zig");
const frontier_fractions = @import("convert/fractions.zig");
const frontier_graphs = @import("plot/graphs.zig");
const frontier_items = @import("display/items/items.zig");
const frontier_manage = @import("program/manage.zig");
const frontier_programmable_menu = @import("program/programmable_menu.zig");
const frontier_radio_button_catalog = @import("extensions/radio_button_catalog.zig");
const frontier_real_type = @import("real_type.zig");
const frontier_recall = @import("recall.zig");
const frontier_register_value_conversions = @import("register_value_conversions.zig");
const frontier_screen = @import("display/screen.zig");
const frontier_softmenus = @import("display/softmenus/softmenus.zig");
const frontier_stats = @import("stats.zig");
const frontier_status_bar = @import("display/statusbar/status_bar.zig");
const frontier_store = @import("store.zig");
const real_t = abi.Real;
const realContext_t = abi.RealContext;
const consts = abi.constants; // decNumber constant pool (const_1, ...)

const registerHeader_t = abi.RegisterHeader;
const reservedVariableHeader_t = abi.ReservedVariableHeader;
const freeMemoryRegion_t = abi.FreeMemoryRegion;
const matrixHeader_t = abi.MatrixHeader;
const subroutineLevelHeader_t = abi.SubroutineLevelHeader;
const subroutineLevels_t = abi.SubroutineLevels;
const calcKey_t = abi.CalcKey;
const normKey_t = abi.NormKey;
const glyph_t = abi.Glyph;
const confirmationTI_t = abi.ConfirmationTI;
const item_t = abi.Item;
const userMenuItem_t = abi.UserMenuItem;

// indexOfStrings / indexOfMsgs / msg2 are file-local const tables.
const numberstr = struct {
    itemType: u8,
    count: u16,
    itemName: [*c]const u8,
};
const nstr2 = struct {
    str2: [180]u8,
};

// ---------------------------------------------------------------------------
// Constants (probed)
// ---------------------------------------------------------------------------
const CFG_DFLT: u16 = 0;
const CFG_CHINA: u16 = 1;
const CFG_EUROPE: u16 = 2;
const CFG_INDIA: u16 = 3;
const CFG_JAPAN: u16 = 4;
const CFG_UK: u16 = 5;
const CFG_USA: u16 = 6;

const ITM_SETDFLT: u16 = 1596;
const ITM_SETCHN: u16 = 1591;
const ITM_SETEUR: u16 = 1593;
const ITM_SETIND: u16 = 1594;
const ITM_SETJPN: u16 = 1595;
const ITM_SETUK: u16 = 1598;
const ITM_SETUSA: u16 = 1599;

const FLAG_ASLIFT: c_uint = 0xc023;
const FLAG_SERCON: c_uint = 0x8077;
const FLAG_T47: c_uint = 0x8078;
const FLAG_TDM24: c_uint = 32768;
const FLAG_DMY: c_uint = 49154;
const FLAG_MDY: c_uint = 49155;
const FLAG_YMD: c_uint = 49153;
const FLAG_US: c_uint = 32853;
const FLAG_FRACT: c_uint = 32775;
const FLAG_IRFRAC: c_uint = 32839;
const FLAG_INTING: c_uint = 49189;
const FLAG_SOLVING: c_uint = 49190;
const FLAG_USER: c_uint = 32788;
const FLAG_AUTOFF: c_uint = 32798;
const FLAG_RUNTIM: c_int = 49168;
const FLAG_USB: c_uint = 49192;
const FLAG_USB_R: c_int = 49192;
const FLAG_LOWBAT: c_uint = 49173;
const FLAG_BASE_HOME: c_int = 32862;

const ITM_WOY_ISO: u16 = 2501;
const ITM_WOY_US: u16 = 2502;
const ITM_WOY_ME: u16 = 2503;
const ITM_SPACE_PUNCTUATION: u16 = 873;
const ITM_PERIOD: u16 = 820;
const ITM_COMMA: u16 = 818;
const ITM_NULL: u16 = 0;
const ITM_WDOT: u16 = 2143;
const ITM_WCOMMA: u16 = 2145;
const ITM_SPACE_4_PER_EM: u16 = 870;

const TI_DISP_JULIAN_WOY: u8 = 119;
const TI_NO_INFO: u8 = 0;
const TI_RESET: u8 = 8;
const TI_BYTES: u8 = 108;
const TI_ROUNDING_MODE: u8 = 148; // X prefixed
const TI_GRMOD: u8 = 150; // X prefixed
const TI_GRFNT: u8 = 151; // X prefixed
const TI_LPFCT: u8 = 152; // X prefixed
const TI_DPFCT: u8 = 153; // X prefixed
const TI_DISPLAY_ROUNDING_MODE: u8 = 160; // X prefixed
const TI_BITS: u8 = 109;
const TI_BATTV: u8 = 78;
const TI_ARE_YOU_SURE: u8 = 9;

const ID_DP: i32 = 2;
const ID_43S: i32 = 0;

const amDegree: i32 = 2;
const amRadian: i32 = 0;
const amNone: u32 = 5;

/// currentAngularMode rendered in the external ADM encoding (0 if out of range);
/// the encoding itself lives in the tested adm_encoding module.
pub fn admValue() u8 {
    return adm_encoding.admValue(@intCast(currentAngularMode));
}

const RM_HALF_EVEN: u8 = 0;
const RM_HALF_UP: u8 = 1;
const RM_FLOOR: u8 = 6;
const DRM_DFLT: u8 = RM_HALF_UP;

// STD_* macro byte sequences (fonts.h), for the rounding-mode abbreviations.
const STD_ONE_HALF = "\x80\xbd";
const STD_UP_ARROW = "\xa1\x91";
const STD_DOWN_ARROW = "\xa1\x93";
const STD_LEFT_ARROW = "\xa1\x90";
const STD_RIGHT_ARROW = "\xa1\x92";
const STD_MAT_TL = "\xa3\xa1";
const STD_MAT_TR = "\xa3\xa4";
const STD_MAT_BL = "\xa3\xa3";
const STD_MAT_BR = "\xa3\xa6";

// Row 7 is "In function %s: %s %hd is not defined! Must be from 0 to %hu".
const SIZE_OF_EACH_BUG_SCREEN_MESSAGE: usize = 100;
const bugMsgNotDefinedMustBe: usize = 7;
const commonBugScreenMessages = @extern([*c]const [SIZE_OF_EACH_BUG_SCREEN_MESSAGE]u8, .{ .name = "commonBugScreenMessages" });

// roundingModeTable[] -> enum rounding values.
const DEC_ROUND_HALF_EVEN: c_int = 3;
const DEC_ROUND_HALF_UP: c_int = 2;
const DEC_ROUND_HALF_DOWN: c_int = 4;
const DEC_ROUND_UP: c_int = 1;
const DEC_ROUND_DOWN: c_int = 5;
const DEC_ROUND_CEILING: c_int = 0;
const DEC_ROUND_FLOOR: c_int = 6;

const SETTING_SINT_WS: c_int = 130;

const SCRUPD_AUTO: u8 = 0;
const SCRUPD_MANUAL_STATUSBAR: u8 = 1;

const CM_NIM: u8 = 2;
const CM_ASSIGN: u8 = 4;
const CM_CONFIRMATION: u8 = 11;
const CM_MIM: u8 = 12;
const CM_TIMER: u8 = 14;

const SIM_2COMPL: u8 = 2;
const SIM_1COMPL: u8 = 1;
const SIM_UNSIGN: u8 = 0;
const SIM_SIGNMT: u8 = 3;

const NOT_CONFIRMED: u16 = 9878;
const CONFIRMED: u16 = 9877;
const NOPARAM: u16 = 9876;
const INVALID_VARIABLE: u16 = 2199;

const REGISTER_X: calcRegister_t = 100;
const FIRST_GLOBAL_REGISTER: calcRegister_t = 0;
const LAST_GLOBAL_REGISTER: calcRegister_t = 136;
const FIRST_NAMED_VARIABLE: calcRegister_t = 256;
const FIRST_RESERVED_VARIABLE: u16 = 2000;
const LAST_RESERVED_VARIABLE: u16 = 2047;

const VAR_NO_ACC: usize = 31;
const VAR_NO_LY: usize = 47;

// RAM_SIZE_IN_BLOCKS for the board, read from defines.h by the build. 65535 is
// never a count because it is the C47_NULL pointer value.
const RAM_SIZE_IN_BLOCKS: u32 = frontier_build_options.ram_size_in_blocks;
const NUMBER_OF_GLOBAL_REGISTERS: usize = 137;
// defines.h caps the free list at 50 on the DM42, which has ~64Kb of user RAM,
// and at 200 everywhere else. Only the second arm is live below -- the DM42 is
// the build where freeMemoryRegions is a static array and is not malloc'd -- but
// the constant carries both, so it cannot drift from c47.zig's copy.
const MAX_FREE_REGIONS: usize = if (dmcp_build and old_hw) 50 else 200;
const BYTES_PER_BLOCK: u32 = 4;
const BPB: u5 = 2;
const REAL34_SIZE_IN_BLOCKS: u32 = 4;
const NUMBER_OF_STATISTICAL_SUMS: usize = 28;
const C47_NULL: u16 = 65535;

const TMP_STR_LENGTH: usize = 2560;
const WRITE_BUFFER_LEN: usize = 4096;
const ERROR_MESSAGE_LENGTH: usize = 512;
const AIM_BUFFER_LENGTH: usize = 1024;
const NIM_BUFFER_LENGTH: usize = 200;
const TAM_BUFFER_LENGTH: usize = 80;

const dtReal34: u32 = 1;
const dtReal34Matrix: u32 = 6;

const ERROR_RAM_FULL: u8 = 11;
const DF_ALL: u8 = 0;
const DF_UN: u32 = 5;
const DSP_MAX: u32 = 19;
const MAX_DENMAX: u32 = 9999;

const DEC_INIT_DECQUAD: c_int = 128;
const DEC_INIT_DECSINGLE: c_int = 32;

const SIGMA_NONE: i8 = 0;
const CF_LINEAR_FITTING: u16 = 1;
const CF_NORMAL: u8 = 1;
const PLOT_NOTHING: u16 = 5;
const BCDu: u8 = 218;
const RBX_M1234: u8 = 226;
const RBX_F124: u8 = 222;

const ITM_SQUARE: i16 = 58;
const REGISTER_K: u16 = 111;
const ITM_DREAL: i16 = 1899;
const ITM_op_j_pol: i16 = 1795;
const ITM_op_j: i16 = 1830;
const ITM_RTNSTP: i16 = 2799;
const ITM_BOLD: i16 = 2051;
const ITM_END: u16 = 1458;
const ITM_EXIT1: u16 = 1737;
const ITM_RIBBON_C47: u16 = 2509;
const ITM_RIBBON_C47PL: u16 = 2510;
const ITM_RIBBON_R47: u16 = 2511;
const ITM_RIBBON_R47PL: u16 = 2512;
const ITM_RESET: i16 = 1568;
const ITM_DELALL: i16 = 1419;
const ITM_CLFALL: i16 = 1421;
const ITM_DELPALL: i16 = 1426;
const ITM_CLREGS: i16 = 1427;
const ITM_DELBKUP: i16 = 1780;
const ITM_CLMALL: i16 = 2239;
const ITM_CLVALL: i16 = 2240;
const ITM_DELMALL: i16 = 2241;
const ITM_DELVALL: i16 = 2242;

const MNU_EE: i16 = 3053;
const MNU_RIBBONS: i16 = 3115;
const MNU_DEV: i16 = 3050;
const MNU_YESNO: i16 = 3144;
const MNU_RMODE: i16 = 3152;
const MNU_DRM: i16 = 3156;
const MNU_HOME: i16 = 3070;
const MNU_MyMenu: i16 = 3090;

const USER_C47: u8 = 46;
const USER_DM42: u8 = 45;
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;
const USER_KRESET: u16 = 50;
const USER_HRESET: u16 = 58;
const USER_PRESET: u16 = 59;
const USER_MRESET: u16 = 49;
const USER_ARESET: u16 = 48;
const TO_USER: u16 = 29;
const FROM_USER: u16 = 30;

const PGM_RUNNING: u8 = 1;
const NP_EMPTY: u8 = 0;
const TI_VERSION: u8 = 10;
const PGM_STOPPED: u8 = 0;
const PGM_WAITING: u8 = 2;

const NUMBER_OF_CATALOGS: usize = 24;
const NUMBER_OF_RETAINED_PAGE_MENUS: usize = 2; // defines.h: TVM and UNITCONV reopen on their last page
const CATALOG_NONE: i16 = 0;
const SOFTMENU_STACK_SIZE: usize = 8;

const doNotLoadAutoSav: bool_t = false;
const loadAutoSav: bool_t = true;

const TIMER_APP_STOPPED: u32 = 0xffffffff;

// rounding-mode table (config.c roundingModeTable[7]). Exported: math owners
// (round/rdp/rsd/prime/addition/subtraction) reference it by name.
pub export const roundingModeTable linksection(code_data_section) = [7]c_int{
    DEC_ROUND_HALF_EVEN, DEC_ROUND_HALF_UP, DEC_ROUND_HALF_DOWN,
    DEC_ROUND_UP,        DEC_ROUND_DOWN,    DEC_ROUND_CEILING,
    DEC_ROUND_FLOOR,
};

// configSettings preset row (bit-fields collapsed into plain fields; only the
// values are read, not the storage layout, so a plain struct is faithful).
const ConfigSetting = struct {
    tdm24: u32,
    dmy: u32,
    mdy: u32,
    ymd: u32,
    gregorianDay: u32,
    gapl: u32,
    gprl: u32,
    gpr1x: u32,
    gpr1: u32,
    gprr: u32,
    gapr: u32,
    gaprx: u32,
    us: u32,
    woy: u32,
};

const _gapl: u32 = ITM_SPACE_PUNCTUATION;
const _gprl: u32 = 3;
const _gpr1x: u32 = 0;
const _gpr1: u32 = 0;
const _gprr: u32 = 3;
const _gapr: u32 = ITM_SPACE_PUNCTUATION;
const _gaprx: u32 = ITM_PERIOD;

// The hex and binary group widths are not part of a configSettings profile row:
// they take one default each, seeded into the Settings[] preset table and used
// again by grpGroupingHexBinDefault().
const _gprhex: u8 = 2;
const _gprbin: u8 = 4;

const configSettings = [7]ConfigSetting{
    .{ .tdm24 = 1, .dmy = 0, .mdy = 0, .ymd = 1, .gregorianDay = 2361222, .gapl = _gapl, .gprl = _gprl, .gpr1x = _gpr1x, .gpr1 = _gpr1, .gprr = _gprr, .gapr = _gapr, .gaprx = _gaprx, .us = 0, .woy = ITM_WOY_ISO },
    .{ .tdm24 = 1, .dmy = 0, .mdy = 0, .ymd = 1, .gregorianDay = 2433191, .gapl = ITM_COMMA, .gprl = 4, .gpr1x = 0, .gpr1 = 0, .gprr = 4, .gapr = ITM_COMMA, .gaprx = ITM_PERIOD, .us = 0, .woy = ITM_WOY_ISO },
    .{ .tdm24 = 1, .dmy = 1, .mdy = 0, .ymd = 0, .gregorianDay = 2299161, .gapl = ITM_SPACE_PUNCTUATION, .gprl = 3, .gpr1x = 0, .gpr1 = 0, .gprr = 3, .gapr = ITM_SPACE_PUNCTUATION, .gaprx = ITM_COMMA, .us = 0, .woy = ITM_WOY_ISO },
    .{ .tdm24 = 1, .dmy = 1, .mdy = 0, .ymd = 0, .gregorianDay = 2361222, .gapl = ITM_COMMA, .gprl = 2, .gpr1x = 0, .gpr1 = 3, .gprr = 2, .gapr = ITM_COMMA, .gaprx = ITM_PERIOD, .us = 0, .woy = ITM_WOY_US },
    .{ .tdm24 = 1, .dmy = 0, .mdy = 0, .ymd = 1, .gregorianDay = 2405160, .gapl = ITM_SPACE_PUNCTUATION, .gprl = 3, .gpr1x = 0, .gpr1 = 0, .gprr = 3, .gapr = ITM_SPACE_PUNCTUATION, .gaprx = ITM_PERIOD, .us = 0, .woy = ITM_WOY_US },
    .{ .tdm24 = 0, .dmy = 1, .mdy = 0, .ymd = 0, .gregorianDay = 2361222, .gapl = ITM_SPACE_PUNCTUATION, .gprl = 3, .gpr1x = 0, .gpr1 = 0, .gprr = 3, .gapr = ITM_SPACE_PUNCTUATION, .gaprx = ITM_PERIOD, .us = 0, .woy = ITM_WOY_ISO },
    .{ .tdm24 = 0, .dmy = 0, .mdy = 1, .ymd = 0, .gregorianDay = 2361222, .gapl = ITM_COMMA, .gprl = 3, .gpr1x = 9, .gpr1 = 0, .gprr = 3, .gapr = ITM_NULL, .gaprx = ITM_PERIOD, .us = 1, .woy = ITM_WOY_US },
};

// ---------------------------------------------------------------------------
// Settings[] flat preset table (config.c). Indexed [row*9 + col]; col 0 is the
// opcode, col 1 the flag set/clear value, cols 2..8 are the per-profile values.
// Generated faithfully from the C preprocessor; xxx == -10001.
// ---------------------------------------------------------------------------
const Settings = [_]i32{
    101,  -10001, -10001, 2,      0,      0,      0,      -10001, -10001,
    102,  -10001, -10001, 9,      3,      -10001, -10001, -10001, -10001,
    103,  -10001, -10001, -10001, -10001, -10001, 3,      -10001, -10001,
    104,  -10001, -10001, -10001, -10001, 3,      -10001, -10001, -10001,
    107,  -10001, 6145,   99,     6145,   6145,   6145,   -10001, -10001,
    108,  -10001, 0,      16,     0,      0,      34,     -10001, -10001,
    126,  -10001, 0,      0,      0,      0,      0,      -10001, -10001,
    123,  -10001, 0,      16,     31,     0,      34,     -10001, -10001,
    118,  -10001, 0,      0,      31,     30,     0,      -10001, -10001,
    109,  -10001, 4,      1,      4,      4,      4,      -10001, -10001,
    110,  -10001, 4,      1,      4,      4,      4,      -10001, -10001,
    111,  -10001, 2,      0,      2,      0,      2,      -10001, -10001,
    112,  -10001, 3,      3,      3,      3,      3,      -10001, -10001,
    113,  -10001, 3,      3,      3,      3,      3,      -10001, -10001,
    114,  -10001, 0,      0,      0,      0,      0,      -10001, -10001,
    115,  -10001, 0,      0,      0,      1,      0,      -10001, -10001,
    116,  -10001, 2,      2,      2,      2,      2,      -10001, -10001,
    117,  -10001, 4,      4,      4,      4,      4,      -10001, -10001,
    3,    0,      32839,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      -10001, -10001, 32839,  32839,  -10001, -10001, -10001,
    3,    0,      49224,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      -10001, -10001, 49224,  49224,  -10001, -10001, -10001,
    3,    0,      -10001, 32837,  -10001, -10001, -10001, -10001, -10001,
    3,    1,      32837,  -10001, 32837,  32837,  32837,  -10001, -10001,
    // FLAG_M_ALL (32882) set on every profile, FLAG_PL_2L (32883) and FLAG_TOPFX
    // (32884) cleared on every one.
    3,    1,      32882,  32882,  32882,  32882,  32882,  -10001, -10001,
    3,    0,      32883,  32883,  32883,  32883,  32883,  -10001, -10001,
    3,    0,      32884,  32884,  32884,  32884,  32884,  -10001, -10001,
    3,    0,      32836,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      32838,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      32841,  -10001, -10001, -10001, -10001, -10001, -10001,
    // FLAG_UCNST (32889) cleared and FLAG_UCOMB (32890) set on Reset.
    3,    0,      32889,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      32890,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      32842,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      -10001, -10001, 32842,  32842,  -10001, -10001, -10001,
    // FLAG_AUTOVALID (32880) set on Reset, JM, RJ and C47: VALID runs by itself on
    // leaving the program editor.
    3,    1,      32880,  -10001, 32880,  32880,  32880,  -10001, -10001,
    120,  -10001, 64,     -10001, 120,    999,    64,     -10001, -10001,
    121,  -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    122,  -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    2042, -10001, -10,    -10001, -10001, -10001, -10001, -10001, -10001,
    2041, -10001, 10,     -10001, -10001, -10001, -10001, -10001, -10001,
    2047, -10001, 0,      -10001, -10001, -10001, -10001, -10001, -10001,
    2046, -10001, 0,      -10001, -10001, -10001, -10001, -10001, -10001,
    2034, -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    2035, -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    2040, -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    2036, -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    2038, -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    2039, -10001, 0,      -10001, -10001, -10001, -10001, -10001, 0,
    2037, -10001, 12,     -10001, -10001, -10001, -10001, -10001, 12,
    2043, -10001, 12,     -10001, -10001, -10001, -10001, -10001, 12,
    3,    1,      49193,  -10001, -10001, -10001, -10001, -10001, 49193,
    124,  -10001, 1,      -10001, -10001, -10001, -10001, -10001, 1,
    125,  -10001, 12,     -10001, -10001, -10001, -10001, -10001, 12,
    // FLAG_SIGZEROS (32874) / FLAG_BOLD (32873): set/clear per profile.
    3,    1,      32874,  32874,  -10001, 32874,  32874,  -10001, -10001,
    3,    0,      -10001, -10001, 32874,  -10001, -10001, -10001, -10001,
    3,    0,      32873,  32873,  -10001, 32873,  32873,  -10001, -10001,
    3,    1,      -10001, -10001, 32873,  -10001, -10001, -10001, -10001,
    3,    1,      32832,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      32834,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      -10001, -10001, 32834,  32834,  -10001, -10001, -10001,
    3,    0,      32859,  -10001, 32859,  32859,  -10001, -10001, -10001,
    3,    1,      32830,  -10001, 32830,  32830,  -10001, -10001, -10001,
    3,    0,      -10001, -10001, 32788,  32788,  -10001, -10001, -10001,
    3,    1,      32812,  -10001, -10001, -10001, -10001, 32812,  -10001,
    3,    0,      32813,  -10001, 32813,  -10001, -10001, 32813,  -10001,
    3,    0,      32814,  -10001, -10001, -10001, -10001, 32814,  -10001,
    3,    1,      -10001, -10001, -10001, 32814,  -10001, -10001, -10001,
    3,    1,      32815,  -10001, -10001, -10001, -10001, 32815,  -10001,
    3,    0,      32816,  -10001, -10001, -10001, -10001, 32816,  -10001,
    3,    1,      32879,  -10001, -10001, -10001, -10001, 32879,  -10001,
    3,    1,      32817,  -10001, -10001, -10001, -10001, 32817,  -10001,
    3,    1,      32818,  -10001, -10001, -10001, -10001, 32818,  -10001,
    3,    0,      -10001, -10001, -10001, 32818,  -10001, -10001, -10001,
    3,    0,      32819,  -10001, -10001, -10001, -10001, 32819,  -10001,
    3,    1,      -10001, -10001, -10001, 32819,  -10001, -10001, -10001,
    3,    1,      32820,  -10001, -10001, -10001, -10001, 32820,  -10001,
    3,    1,      32821,  -10001, -10001, -10001, -10001, 32821,  -10001,
    3,    0,      32822,  -10001, -10001, -10001, -10001, 32822,  -10001,
    3,    1,      32823,  -10001, -10001, -10001, -10001, 32823,  -10001,
    3,    0,      -10001, -10001, -10001, 32823,  -10001, -10001, -10001,
    3,    1,      32824,  -10001, -10001, -10001, -10001, 32824,  -10001,
    3,    1,      32825,  -10001, -10001, -10001, -10001, 32825,  -10001,
    3,    0,      32826,  -10001, -10001, -10001, -10001, 32826,  -10001,
    3,    1,      -10001, -10001, 32826,  32826,  -10001, -10001, -10001,
    3,    0,      32827,  -10001, -10001, -10001, -10001, 32827,  -10001,
    3,    1,      32795,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      -10001, -10001, 32795,  -10001, -10001, -10001, -10001,
    3,    1,      32798,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      49193,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      32811,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      -10001, -10001, 32811,  32811,  -10001, -10001, -10001,
    3,    1,      32854,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      -10001, -10001, 32854,  32854,  -10001, -10001, -10001,
    3,    1,      32828,  -10001, 32828,  -10001, -10001, -10001, -10001,
    3,    0,      -10001, -10001, -10001, 32828,  -10001, -10001, -10001,
    3,    0,      32829,  -10001, 32829,  32829,  -10001, -10001, -10001,
    3,    0,      32785,  -10001, 32785,  32785,  -10001, -10001, -10001,
    3,    0,      -10001, -10001, 32774,  -10001, -10001, -10001, -10001,
    3,    0,      -10001, -10001, -10001, -10001, 32773,  -10001, -10001,
    3,    1,      -10001, -10001, 32773,  -10001, -10001, -10001, -10001,
    3,    1,      32772,  -10001, 32772,  32772,  32772,  -10001, -10001,
    3,    0,      -10001, 32772,  -10001, -10001, -10001, -10001, -10001,
    3,    1,      32791,  -10001, 32791,  32791,  32791,  -10001, -10001,
    3,    0,      -10001, 32791,  -10001, -10001, -10001, -10001, -10001,
    3,    1,      32792,  -10001, 32792,  32792,  32792,  -10001, -10001,
    3,    0,      -10001, 32792,  -10001, -10001, -10001, -10001, -10001,
    3,    0,      49187,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      -10001, -10001, 32796,  -10001, -10001, -10001, -10001,
    3,    1,      32856,  -10001, 32856,  32856,  32856,  -10001, -10001,
    3,    0,      32778,  -10001, 32778,  -10001, -10001, -10001, -10001,
    3,    0,      32775,  -10001, 32775,  -10001, -10001, -10001, -10001,
    3,    1,      32776,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      -10001, -10001, 32776,  32776,  -10001, -10001, -10001,
    3,    0,      32777,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      -10001, -10001, 32777,  32777,  -10001, -10001, -10001,
    3,    0,      32810,  -10001, 32810,  -10001, -10001, -10001, -10001,
    3,    0,      32833,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      32861,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      32864,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      32863,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    0,      32865,  -10001, -10001, -10001, -10001, -10001, -10001,
    3,    1,      32860,  -10001, 32860,  32860,  32860,  -10001, -10001,
    3,    0,      -10001, 32860,  -10001, -10001, -10001, -10001, -10001,
    3,    0,      32862,  32862,  32862,  32862,  32862,  -10001, -10001,
    3,    1,      32867,  -10001, 32867,  32867,  32867,  -10001, -10001,
    3,    0,      -10001, 32867,  -10001, -10001, -10001, -10001, -10001,
    3,    0,      -10001, 32866,  -10001, -10001, -10001, -10001, -10001,
    3,    0,      32868,  -10001, -10001, 32868,  32868,  -10001, -10001,
    3,    1,      -10001, -10001, 32868,  -10001, -10001, -10001, -10001,
    3,    0,      32869,  -10001, -10001, 32869,  32869,  -10001, -10001,
    3,    0,      32870,  -10001, -10001, 32870,  32870,  -10001, -10001,
    4,    -10001, 873,    0,      873,    870,    873,    -10001, -10001,
    4,    -10001, 33641,  32768,  33641,  33638,  33641,  -10001, -10001,
    4,    -10001, 49972,  51295,  51295,  51297,  49972,  -10001, -10001,
    0,    0,      0,      0,      0,      0,      0,      0,      0,
};

const _numberOfGrps: usize = 7;

// Settings[] opcodes
const op_InputDefaultDataType: i32 = 101;
const op_SigFigNumberOfDigits: i32 = 102;
const op_AllNumberOfDigits: i32 = 103;
const op_FixNumberOfDigits: i32 = 104;
const op_RNG: i32 = 107;
const op_SDIGS: i32 = 108;
const op_DSTACK: i32 = 109;
const op_CACHEDDSTACK: i32 = 110;
const op_ADM: i32 = 111;
const op_IPGRP: i32 = 112;
const op_FPGRP: i32 = 113;
const op_IPGRP1: i32 = 114;
const op_IPGRP1x: i32 = 115;
const op_HEXGRP: i32 = 116;
const op_BINGRP: i32 = 117;
const op_HIDE: i32 = 118;
const op_DenMaX: i32 = 120;
const op_TVMIKnown: i32 = 121;
const op_TVMIChanges: i32 = 122;
const op_FDIGS: i32 = 123;
const op_AMORTP1: i32 = 124;
const op_AMORTP2: i32 = 125;
const op_XSDIGS: i32 = 126;

const RESERVED_VARIABLE_LX: i32 = 2042;
const RESERVED_VARIABLE_UX: i32 = 2041;
const RESERVED_VARIABLE_LY: i32 = 2047;
const RESERVED_VARIABLE_UY: i32 = 2046;
const RESERVED_VARIABLE_FV: i32 = 2034;
const RESERVED_VARIABLE_IPONA: i32 = 2035;
const RESERVED_VARIABLE_IP: i32 = 2040;
const RESERVED_VARIABLE_NPPER: i32 = 2036;
const RESERVED_VARIABLE_PMT: i32 = 2038;
const RESERVED_VARIABLE_PV: i32 = 2039;
const RESERVED_VARIABLE_PPERONA: i32 = 2037;
const RESERVED_VARIABLE_CPERONA: i32 = 2043;

// Sett() profile selectors
const _Reset: i16 = 1;
const _HP35: i16 = 2;
const _JM: i16 = 3;
const _RJ: i16 = 4;
const _C47: i16 = 5;
const _DefltSB: i16 = 6;
const _TVM: i16 = 7;

// ---------------------------------------------------------------------------
// Globals: genuine C pointer/scalar variables -> extern var.
// ---------------------------------------------------------------------------
extern var ram: [*c]u32;
extern var loadTestData: bool_t; // c47.c global; default false, set only by the host test-data option
extern var tmpString: [*c]align(4) u8;
extern var errorMessage: [*c]u8;
extern var aimBuffer: [*c]u8;
extern var nimBufferDisplay: [*c]u8;
extern var tamBuffer: [*c]u8;
extern var tmpStringLabelOrVariableName: [*c]u8;
extern var beginOfProgramMemory: [*c]u8;
extern var currentStep: [*c]u8;
extern var firstFreeProgramByte: [*c]u8;
extern var firstDisplayedStep: [*c]u8;
extern var labelList: [*c]align(4) abi.LabelList;
extern var programList: [*c]align(4) abi.ProgramList;
extern var allNamedVariables: [*c]abi.NamedVariableHeader;
extern var currentSubroutineLevelData: [*c]subroutineLevelHeader_t;
extern var currentLocalFlags: [*c]abi.LocalFlags;
extern var currentLocalRegisters: [*c]abi.RegisterHeader;
extern var userKeyLabel: [*c]u8;
// assign.c's NULL-tolerant reader for userKeyLabel.
extern fn getUserKeyLabelString(n: i16) [*c]const u8;
extern var savedStatisticalSumsPointer: ?*anyopaque;
extern var statisticalSumsPointer: [*c]abi.Real;
extern var userMenus: [*c]abi.UserMenu;
extern var allFormulae: [*c]abi.FormulaHeader;

// globalRegister/freeMemoryRegions are STATIC ARRAYS only on DMCP+OLD_HW; on the
// host and new_hw firmware they are malloc'd POINTERS (c47.h:#if DMCP_BUILD &&
// OLD_HW). This must match free_list.zig's free_regions_is_array.
const globalRegister_is_array = dmcp_build and old_hw;
const globalRegister_array = if (globalRegister_is_array)
    @extern([*c]registerHeader_t, .{ .name = "globalRegister" })
else {};
const freeMemoryRegions_array = if (globalRegister_is_array)
    @extern([*c]freeMemoryRegion_t, .{ .name = "freeMemoryRegions" })
else {};
// Pointer form (host + new_hw firmware): freeMemoryRegions is a freeMemoryRegion_t*.
const globalRegister_ptr = if (!globalRegister_is_array)
    @extern(*?[*]registerHeader_t, .{ .name = "globalRegister" })
else {};
const freeMemoryRegions_ptr = if (!globalRegister_is_array)
    @extern(*?[*]freeMemoryRegion_t, .{ .name = "freeMemoryRegions" })
else {};

// C ARRAYS bound by address.
const allReservedVariables = @extern([*c]const reservedVariableHeader_t, .{ .name = "allReservedVariables" });
const indexOfItems = @extern([*c]const item_t, .{ .name = "indexOfItems" });
const kbd_usr = @extern([*c]calcKey_t, .{ .name = "kbd_usr" });

// The keys of a layout: kbd_usr[37], and kbd_std_C47[37], whose size the
// frontier_char_string.xcopy(kbd_usr, kbd_std, sizeof(kbd_std_C47)) calls take.
const NUMBER_OF_LAYOUT_KEYS = 37;
const SIZEOF_KBD_STD: u32 = NUMBER_OF_LAYOUT_KEYS * @sizeOf(calcKey_t);

extern var Norm_Key_00: normKey_t;
extern var glyphNotFound: glyph_t;
extern var softmenuStack: [SOFTMENU_STACK_SIZE]abi.SoftmenuStack;
extern var globalFlags: [8]u16;
extern var systemFlags0: u64;
extern var systemFlags1: u64;
extern var lastCatalogPosition: [NUMBER_OF_CATALOGS]i16;
extern var retainedPageFirstItem: [NUMBER_OF_RETAINED_PAGE_MENUS]i16;
extern var userMenuItems: [18]userMenuItem_t;
extern var userAlphaItems: [18]userMenuItem_t;
extern var lastStateFileOpened: [stateFileNameVarLength + 12]u8;
const stateFileNameVarLength: usize = 20;
extern var lastTemp: [16]u8;
extern var statMx: [8]u8;
extern var plotStatMx: [8]u8;
extern var ctxtReal34: realContext_t;
extern var ctxtReal4: realContext_t;
extern var ctxtReal39: realContext_t;
extern var ctxtReal51: realContext_t;
extern var ctxtReal75: realContext_t;
extern var allSubroutineLevels: subroutineLevels_t;

const ConfirmedFn = *const fn (u16) callconv(.c) void;
extern var confirmedFunction: ?ConfirmedFn;

// Scalars
extern var firstGregorianDay: u32;
extern var firstDayOfWeek: u8;
extern var firstWeekOfYearDay: u8;
extern var gapItemLeft: u16;
extern var gapItemRight: u16;
extern var gapItemRadix: u16;
extern var grpGroupingLeft: u8;
extern var grpGroupingGr1LeftOverflow: u8;
extern var grpGroupingGr1Left: u8;
extern var grpGroupingRight: u8;
extern var grpGroupingHex: u8;
extern var grpGroupingBin: u8;
extern var displayFormat: u8;
extern var displayFormatDigits: u8;
extern var timeDisplayFormatDigits: u8;
extern var shortIntegerMode: u8;
extern var shortIntegerWordSize: u8;
extern var shortIntegerMask: u64;
extern var shortIntegerSignBit: u64;
extern var roundingMode: u8;
extern var displayRoundingMode: u8;
extern var significantDigits: u8;
extern var xSignificantDigits: u16;
extern var fractionDigits: u8;
extern var dispBase: u8;
extern var denMax: u32;
extern var graMod: u8;
extern var graFont: u8;
extern var usbMode: u8;
const USBMOD_DEFAULT: u8 = 3; // serialConsole.h: the LCD and key streams
// The serial console owner, serial_console.zig: no-ops in a build without a
// console port.
extern fn serialConsoleApply() void;
extern fn serialConsoleCableIn() void;
extern fn serialConsoleReadDmcp() void;
extern var longPressFactor: i16;
extern var doublePressFactor: i16;
extern var currentAngularMode: c_int;
extern var displayStack: u8;
extern var cachedDisplayStack: u8;
extern var exponentLimit: i16;
extern var exponentHideLimit: i16;
extern var lastCenturyHighUsed: u16;
extern var lrSelection: u16;
extern var lrSelectionUndo: u16;
extern var lrChosen: u16;
extern var lrChosenUndo: u16;
extern var lrChosenHistobackup: u16;
extern var lrSelectionHistobackup: u16;
extern var IrFractionsCurrentStatus: u8;
extern var Input_Default: u8;
extern var displayStackSHOIDISP: u8;
extern var bcdDisplaySign: u8;
extern var DRG_Cycling: u8;
extern var drgConfig: u8;
extern var DM_Cycling: u8;
extern var LongPressM: u8;
extern var LongPressF: u8;
extern var lastIntegerBase: u32;
extern var decodedIntegerBase: u32;
extern var timeLastOp: u32;
extern var timeLastOp0: u32;
extern var timeLastOp1: u32;
extern var lastI: u16;
extern var lastFunc: i16;
extern var lastParam: i16;
extern var blockMonitoring: bool_t;
extern var cancelFilename: bool_t;
extern var firstDisplayedLocalStepNumber: u16;
extern var currentLocalStepNumber: u16;
extern var currentProgramNumber: u16;
extern var freeProgramBytes: u16;
extern var numberOfNamedVariables: u16;
extern fn invalidateNamedVariableCache() callconv(.c) void;
extern var numberOfFreeMemoryRegions: i32;
extern var matrixIndex: u16;
extern var statisticalSumsUpdate: bool_t;
extern var lastPlotMode: u16;
extern var plotSelection: u16;
extern var drawHistogram: u8;
extern var SAVED_SIGMA_LASTX: real_t;
extern var SAVED_SIGMA_LASTY: real_t;
extern var SAVED_SIGMA_lastAddRem: i8;
extern var regStatsXY: calcRegister_t;
extern var loBinR: real34_t;
extern var nBins: real34_t;
extern var hiBinR: real34_t;
extern var histElementXorY: i16;
// Graph range limits: real_t (decNumber) POINTERs (real_t *const in upstream).
// The symbol holds a pointer to a backing real_t; deref/pass the pointer directly.
extern var x_min: *real_t;
extern var x_max: *real_t;
extern var y_min: *real_t;
extern var y_max: *real_t;
extern var watchIconEnabled: bool_t;
extern var serialIOIconEnabled: bool_t;
extern var printerIconEnabled: bool_t;
extern var thereIsSomethingToUndo: bool_t;
extern var pemCursorIsZerothStep: bool_t;
extern var fnKeyInCatalog: bool_t;
extern var hourGlassIconEnabled: bool_t;
extern var shiftF: bool_t;
extern var shiftG: bool_t;
extern var lastshiftF: bool_t;
extern var lastshiftG: bool_t;
extern fn resetHalfSecTicks() callconv(.c) void;
extern var skippedStackLines: bool_t;
extern var iterations: bool_t;
extern var explicitTaylorIterVisibilitySelection: bool_t;
extern var updateOldConstants: bool_t;
extern var programRunStop: u8;
extern var nimNumberPart: u8;
extern var currentAsnScr: u8;
extern var currentFlgScr: u8;
extern var lastFlgScr: u8;
extern var currentRegisterBrowserScreen: i16;
extern var menuPageNumber: u16;
extern var lastErrorCode: u8;
extern var previousErrorCode: u8;
extern var catalog: i16;
extern var lastDenominator: u32;
extern var temporaryInformation: u8;
extern var currentInputVariable: u16;
extern var currentMvarLabel: u16;
extern var lastKeyCode: u8;
extern var entryStatus: u8;
extern var lastUserMode: bool_t;
extern var lastItem: i16;
extern var numberOfUserMenus: u16;
extern var currentUserMenu: u16;
extern var showRegis: u16;
extern var overrideShowBottomLine: u8;
extern var ListXYposition: i16;
extern var displayAIMbufferoffset: i16;
extern var T_cursorPos: i16;
extern var yMultiLineEdOffset: u8;
extern var xMultiLineEdOffset: u8;
extern var current_cursor_x: u16;
extern var current_cursor_y: u16;
extern var lastT_cursorPos: i16;
extern var numberOfFormulae: u16;
extern var currentFormula: u16;
extern var currentSolverStatus: u16;
extern var currentSolverProgram: u16;
extern var currentDerivProgram: u16;
extern var currentSolverVariable: u16;
extern var currentSolverNestingDepth: u16;
extern var engineNestingDepth: u16;
extern var plotEngineActive: u16;
extern var graphAccActive: bool_t;
extern var loadTestPrograms: bool_t;
extern var graphVariabl1: calcRegister_t;
extern var timerCraAndDeciseconds: u8;
extern var timerValue: u32;
extern var timerStartTime: u32;
extern var timerTotalTime: u32;
extern var calcMode: u8;
extern var screenUpdatingMode: u8;
extern var doRefreshSoftMenu: bool_t;
extern var cachedDynamicMenu: i16;
extern var calcModel: u8;
extern var itemToBeAssigned: i16;
extern var previousCalcMode: u8;
extern var cursorEnabled: bool_t;
extern var numberOfLabels: u16;
extern var numberOfPrograms: u16;

// ---------------------------------------------------------------------------
// libc / runtime function externs
// ---------------------------------------------------------------------------
extern fn memset(s: ?*anyopaque, c: c_int, n: usize) ?*anyopaque;
/// C's malloc, read as the bytes this owner asks it for: its result is aligned
/// for any object, which is at least 8 on every target z47 builds.
extern fn malloc(n: usize) ?[*]align(8) u8;
// malloc(n * sizeof(T)) assigned to a T *, as the C does.
fn mallocArray(comptime T: type, n: usize) ?[*]T {
    const bytes = malloc(n * @sizeOf(T)) orelse return null;
    return std.mem.bytesAsSlice(T, bytes[0 .. n * @sizeOf(T)]).ptr;
}
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn sprintf(buf: [*c]u8, fmt: [*c]const u8, ...) c_int;
extern fn printf(fmt: [*:0]const u8, ...) c_int;

// moreInfoOnError, reached through the EXTRA_INFO_ON_CALC_ERROR gate upstream puts
// around each of its call sites.
const c_moreInfoOnError = @extern(*const fn (m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) callconv(.c) void, .{ .name = "moreInfoOnError" });
fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8) void {
    if (comptime extra_info) c_moreInfoOnError(m1, m2, null, null);
}

// decNumber primitives behind int32ToReal / realToReal34 / real34SetZero / realSetZero.
extern fn decNumberFromInt32(result: *real_t, rhs: i32) *real_t;
// realCopy(src,dst) macro -> decNumberCopy(dst, src) (used by doFnReset range init).
extern fn decNumberCopy(res: *real_t, src: *const real_t) *real_t;
// realToReal34/decQuadFromNumber are macros over decimal128FromNumber.
extern fn decimal128FromNumber(dst: *real34_t, src: *const real_t, ctx: *realContext_t) *real34_t;
extern fn decQuadZero(dst: *real34_t) *real34_t;
extern fn decQuadFromInt32(dst: *real34_t, v: i32) *real34_t;

extern fn decContextDefault(ctx: *realContext_t, kind: c_int) *realContext_t;

// PRNG seed (pcg32_srandom(uint64_t, uint64_t)).
extern fn pcg32_srandom(initstate: u64, initseq: u64) void;

// flags
extern fn getSystemFlag(sf: i32) bool_t;
extern fn forceSystemFlag(sf: c_uint, set: c_int) void;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
extern fn fnSetFlag(flag: u16) void;
extern fn fnClearFlag(flag: u16) void;
extern fn setSystemFlagChanged(sf: i32) void;

// register / long-integer helpers

extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn getRegisterDataPointer(regist: calcRegister_t) *align(4) anyopaque;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn setRegisterDataType(regist: calcRegister_t, dataType: u16, tag: u32) void;
extern fn setRegisterDataPointer(regist: calcRegister_t, memPtr: *const anyopaque) void;
extern fn clearRegister(regist: calcRegister_t) void;
extern fn allocateNamedVariable(variableName: [*c]const u8, dataType: u32, fullDataSizeInBlocks: u16) void;
extern fn allocateLocalRegisters(numberOfRegistersToAllocate: u16) void;
extern fn allocC47Blocks(sizeInBlocks: usize) ?[*]align(4) u8;
extern fn freeC47Blocks(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) void;
extern fn resizeProgramMemory(newSizeInBlocks: u16) void;

// GMP mpz_struct (limb width == pointer width on every z47 target).
const mpz_struct = abi.Mpz;
extern fn __gmpz_init(p: *mpz_struct) void;
extern fn __gmpz_clear(p: *mpz_struct) void;
extern fn __gmpz_set_ui(p: *mpz_struct, v: c_ulong) void;
extern fn __gmpz_get_ui(p: *const mpz_struct) c_ulong;
extern fn __gmpz_get_si(p: *const mpz_struct) c_long;
const mpz_init = __gmpz_init;
const mpz_clear = __gmpz_clear;
const mpz_set_ui = __gmpz_set_ui;
const mpz_get_ui = __gmpz_get_ui;
const mpz_get_si = __gmpz_get_si;

// other engine functions

extern fn showShiftState() void;
extern fn refreshModeGui() void;

extern fn fnKeyExit(unusedButMandatoryParameter: u16) void;
extern fn fnKeyBackspace(unusedButMandatoryParameter: u16) void;
extern fn fnDisplayStack(numberOfStackLines: u16) void;
extern fn fnClearStack(unusedButMandatoryParameter: u16) void;
extern fn fnPi(unusedButMandatoryParameter: u16) void;
extern fn fnDrop(unusedButMandatoryParameter: u16) void;
extern fn fnSquare(unusedButMandatoryParameter: u16) void;

extern fn resetKeytimers() void;

extern var alphaRegister: u16;
extern var varMenu42: bool;
extern fn liftStack() void;
extern fn getFreeRamMemory() u32;

// Engine functions config.c calls (owned elsewhere, not by this file).

extern fn SetSetting(jmConfig: u16) void;

// ---------------------------------------------------------------------------
// Inline helpers mirroring c47.h macros.
// ---------------------------------------------------------------------------
fn toBlocks(n: u32) u32 {
    return abi.block_math.toBlocks(u32, n);
}
fn toBytes(n: u32) u32 {
    return abi.block_math.toBytes(u32, n);
}
// TO_PCMEMPTR(p): (p==C47_NULL)?NULL:ram+p  (p is a 16-bit block index)
// read as the T stored there; a pool block is 4-aligned.
inline fn toPcMemPtr(comptime T: type, p: u32) ?*align(4) T {
    if (p == C47_NULL) return null;
    const words: [*]u32 = ram;
    return std.mem.bytesAsValue(T, std.mem.sliceAsBytes(words[p..][0..@divExact(@sizeOf(T), 4)]));
}
// TO_C47MEMPTR(p): (p==NULL)?C47_NULL:(uint16_t)((uint32_t*)p - ram)
fn toC47MemPtr(p: ?*const anyopaque) u16 {
    if (p == null) return C47_NULL;
    return @intCast((@intFromPtr(p) - @intFromPtr(ram)) / @sizeOf(u32));
}
// int32ToReal(s,d) / realToReal34(s,d) / real34SetZero(d)
fn int32ToReal(source: i32, destination: *real_t) void {
    _ = decNumberFromInt32(destination, source);
}
fn realCopy(source: *const real_t, destination: *real_t) void {
    _ = decNumberCopy(destination, source);
}
fn realToReal34(source: *const real_t, destination: *real34_t) void {
    _ = decimal128FromNumber(destination, source, &ctxtReal34);
}
fn real34SetZero(destination: *real34_t) void {
    _ = decQuadZero(destination);
}
fn int32ToReal34(source: i32, destination: *real34_t) void {
    _ = decQuadFromInt32(destination, source);
}
// REGISTER_REAL34_DATA(a)
const reg34 = abi.registerReal34Aligned;
// reserved-variable register data pointer (4-byte block aligned).
fn reservedReal34(varNo: usize) *align(4) real34_t {
    const blk = allReservedVariables[varNo].header.descriptor & 0xFFFF;
    return toPcMemPtr(real34_t, blk).?;
}
// getStackTop(): FLAG_SSIZE8 ? REGISTER_D : REGISTER_T
const FLAG_SSIZE8: i32 = 32792;
const REGISTER_D: calcRegister_t = 107;
const REGISTER_T: calcRegister_t = 103;
fn getStackTop() calcRegister_t {
    return if (getSystemFlag(FLAG_SSIZE8)) REGISTER_D else REGISTER_T;
}
// shortIntegerModeValue()
fn shortIntegerModeValue() i32 {
    return if (shortIntegerMode == SIM_2COMPL) 2 else if (shortIntegerMode == SIM_1COMPL) 1 else if (shortIntegerMode == SIM_UNSIGN) 0 else -1;
}
// isR47FAM macro
fn isR47FAM() bool_t {
    return calcModel == USER_R47f_g or calcModel == USER_R47bk_fg or calcModel == USER_R47fg_bk or calcModel == USER_R47fg_g;
}
// checkHP macro, which screen.c defines as checkHPMode.
const checkHP = frontier_screen.checkHPMode;

// The kbd_std, Norm_Key_00_key and Norm_Key_00_item_in_layout macros, which
// assign.c defines.
const kbdStd = frontier_assign.kbdStd;
const normKey00Key = frontier_assign.getNormKey00Key;
const normKey00ItemInLayout = frontier_assign.getNormKey00ItemInLayout;

// SET_ST(STAT_PGM_END): set the bit in the fixed-address sdb.calc_state word.
fn setStatPgmEnd() void {
    rom.sdb().calc_state |= STAT_PGM_END;
}

// ===========================================================================
// Cross-owner helpers (other owners extern these).
// ===========================================================================
pub fn z47_frontier_push_u32_to_x(value: u32) void {
    var tmp: mpz_struct = undefined;
    liftStack();
    mpz_init(&tmp);
    mpz_set_ui(&tmp, value);
    frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&tmp, REGISTER_X);
    mpz_clear(&tmp);
}

pub fn z47_frontier_release_saved_statistical_sums() void {
    if (savedStatisticalSumsPointer != null) {
        freeC47Blocks(savedStatisticalSumsPointer, NUMBER_OF_STATISTICAL_SUMS * realSizeInBlocks75);
        // A non-null pointer is what every consumer reads as "saved sums exist",
        // so the block must not stay addressable after it goes back to the pool.
        savedStatisticalSumsPointer = null;
    }
}
// REAL_SIZE_IN_BLOCKS(75) == 15
const realSizeInBlocks75: usize = 15;

pub fn z47_frontier_is_r47_fam() bool_t {
    return isR47FAM();
}

pub fn z47_frontier_keys_to_user_case() void {
    if (normKey00Key() != -1) {
        const k: usize = @intCast(normKey00Key());
        kbd_usr[k].primary = Norm_Key_00.func;
        frontier_assign.setUserKeyArgument(@intCast(@as(i32, @intCast(k)) * 6), &Norm_Key_00.funcParam);
        frontier_radio_button_catalog.fnRefreshState();
        fnSetFlag(FLAG_USER_u16);
    } else {
        Norm_Key_00.used = false;
        frontier_error.displayCalcErrorMessage(ERROR_CANNOT_ASSIGN_HERE, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnKeysManagement: TO_USER", "the NRM key is not available.");
    }
}
const FLAG_USER_u16: u16 = 32788;
const ERROR_CANNOT_ASSIGN_HERE: u8 = 47;
const ERROR_NONE: u8 = 0;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERR_REGISTER_LINE: i16 = 102;
const NIM_REGISTER_LINE: i16 = 100;
const MNU_DYNAMIC: i16 = 3052;
const ITM_XEQ: i16 = 3;
const ITM_RCL: i16 = 51;

pub fn z47_frontier_keys_from_user_case() void {
    if (normKey00Key() != -1) {
        const k: usize = @intCast(normKey00Key());
        Norm_Key_00.func = kbd_usr[k].primary;
        Norm_Key_00.funcParam[0] = 0;
        Norm_Key_00.used = Norm_Key_00.func != kbdStd()[k].primary;
        const funcParam = getUserKeyLabelString(@intCast(@as(i32, @intCast(k)) * 6));
        if ((funcParam[0] != 0) and ((Norm_Key_00.func == -MNU_DYNAMIC) or (Norm_Key_00.func == ITM_XEQ) or (Norm_Key_00.func == ITM_RCL) or (Norm_Key_00.func == abi.units.ITM_UNITOP))) {
            _ = strcpy(&Norm_Key_00.funcParam, getUserKeyLabelString(@intCast(@as(i32, @intCast(k)) * 6)));
        }
        frontier_radio_button_catalog.fnRefreshState();
        fnClearFlag(FLAG_USER_u16);
    } else {
        Norm_Key_00.used = false;
        frontier_error.displayCalcErrorMessage(ERROR_CANNOT_ASSIGN_HERE, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnKeysManagement: FROM_USER", "the NRM key is not available.");
    }
}

pub fn z47_frontier_keys_user_layout_reset_case() void {
    _ = frontier_char_string.xcopy(kbd_usr, kbdStd(), SIZEOF_KBD_STD);
    Norm_Key_00.func = normKey00ItemInLayout();
    Norm_Key_00.funcParam[0] = 0;
    Norm_Key_00.used = false;
    frontier_radio_button_catalog.fnRefreshState();
    fnClearFlag(FLAG_USER_u16);
}

// ===========================================================================
// isConfigCommon (public)
// ===========================================================================
pub export fn isConfigCommon(id: u16) callconv(.c) bool_t {
    // The seven ITM_SET* presets are the only ids that name a configSettings row.
    // C seeds its index with 99 and compares against whatever lies that far past
    // the seven-row table for anything else, which never matches; an unrecognised
    // id is not a common configuration.
    const idx: usize = switch (id) {
        ITM_SETDFLT => CFG_DFLT,
        ITM_SETCHN => CFG_CHINA,
        ITM_SETEUR => CFG_EUROPE,
        ITM_SETIND => CFG_INDIA,
        ITM_SETJPN => CFG_JAPAN,
        ITM_SETUK => CFG_UK,
        ITM_SETUSA => CFG_USA,
        else => return false,
    };
    const cs = &configSettings[idx];
    const cmp1 = @as(i32, @intFromBool(getSystemFlag(FLAG_TDM24_i))) == @as(i32, @intCast(cs.tdm24));
    const cmp2 = @as(i32, @intFromBool(getSystemFlag(FLAG_DMY_i))) == @as(i32, @intCast(cs.dmy));
    const cmp3 = @as(i32, @intFromBool(getSystemFlag(FLAG_MDY_i))) == @as(i32, @intCast(cs.mdy));
    const cmp4 = @as(i32, @intFromBool(getSystemFlag(FLAG_YMD_i))) == @as(i32, @intCast(cs.ymd));
    const cmp5 = @as(i32, @intCast(firstGregorianDay)) == @as(i32, @intCast(cs.gregorianDay));
    const cmp6a = (@as(i32, @intCast(cs.woy)) == ITM_WOY_ISO and @as(i32, @intCast(firstDayOfWeek)) == 1 and @as(i32, @intCast(firstWeekOfYearDay)) == 4);
    const cmp6b = (@as(i32, @intCast(cs.woy)) == ITM_WOY_US and @as(i32, @intCast(firstDayOfWeek)) == 7 and @as(i32, @intCast(firstWeekOfYearDay)) == 6);
    const cmp6c = (@as(i32, @intCast(cs.woy)) == ITM_WOY_ME and @as(i32, @intCast(firstDayOfWeek)) == 6 and @as(i32, @intCast(firstWeekOfYearDay)) == 5);
    const cmp6 = (cmp6a or cmp6b or cmp6c);
    const cmp7 = (0x3FFF & @as(u32, gapItemLeft)) == (0x3FFF & @as(u32, @intCast(@as(i32, @intCast(cs.gapl)))));
    const cmp8 = @as(i32, @intCast(grpGroupingLeft)) == @as(i32, @intCast(cs.gprl));
    const cmp9 = @as(i32, @intCast(grpGroupingGr1LeftOverflow)) == @as(i32, @intCast(cs.gpr1x));
    const cmp10 = @as(i32, @intCast(grpGroupingGr1Left)) == @as(i32, @intCast(cs.gpr1));
    const cmp11 = @as(i32, @intCast(grpGroupingRight)) == @as(i32, @intCast(cs.gprr));
    const cmp12 = (0x3FFF & @as(u32, gapItemRight)) == (0x3FFF & cs.gapr);
    const cmp13 = (0x3FFF & @as(u32, gapItemRadix)) == (0x3FFF & cs.gaprx);
    const cmp14 = @as(i32, @intFromBool(getSystemFlag(FLAG_US_i))) == @as(i32, @intCast(cs.us));

    return cmp1 and (cmp2 or cmp3 or cmp4) and cmp5 and cmp6 and cmp7 and cmp8 and cmp9 and cmp10 and cmp11 and cmp12 and cmp13 and cmp14;
}
const FLAG_TDM24_i: i32 = 32768;
const FLAG_DMY_i: i32 = 49154;
const FLAG_MDY_i: i32 = 49155;
const FLAG_YMD_i: i32 = 49153;
const FLAG_US_i: i32 = 32853;

// ===========================================================================
// configCommon (public)
// ===========================================================================
pub export fn configCommon(idx: u16) callconv(.c) void {
    if (checkHP()) {
        fnSetC47(0);
    }

    const cs = &configSettings[idx];
    forceSystemFlag(FLAG_TDM24, @intCast(cs.tdm24));
    forceSystemFlag(FLAG_DMY, @intCast(cs.dmy));
    forceSystemFlag(FLAG_MDY, @intCast(cs.mdy));
    forceSystemFlag(FLAG_YMD, @intCast(cs.ymd));
    frontier_date_time.timeSetSystemDateFormat();
    firstGregorianDay = cs.gregorianDay;
    frontier_date_time.fnSetWeekOfYearRule(@intCast(cs.woy));
    temporaryInformation = TI_DISP_JULIAN_WOY;

    frontend_settings.fnSetGapChar(@intCast(0 + cs.gapl));
    grpGroupingLeft = @intCast(cs.gprl);
    grpGroupingGr1LeftOverflow = @intCast(cs.gpr1x);
    grpGroupingGr1Left = @intCast(cs.gpr1);
    grpGroupingRight = @intCast(cs.gprr);
    frontend_settings.fnSetGapChar(@intCast(32768 + cs.gapr));
    frontend_settings.fnSetGapChar(@intCast(49152 + cs.gaprx));
    forceSystemFlag(FLAG_US, @intCast(cs.us));
}

// A restored 0 -- an older file, or a Conf register written before the two fields
// existed -- takes the default rather than a group width of zero.
pub export fn grpGroupingHexBinDefault() callconv(.c) void {
    if (grpGroupingHex == 0) {
        grpGroupingHex = _gprhex;
    }
    if (grpGroupingBin == 0) {
        grpGroupingBin = _gprbin;
    }
}

extern var tvmIKnown: bool_t;
extern var tvmIChanges: bool_t;
extern var amortP1: u16;
extern var amortP2: u16;

// ===========================================================================
// Sett (file-local) — walk the flat Settings[] preset table for profile `grp`.
// ===========================================================================
fn Sett(grp: i16) void {
    const stride: usize = _numberOfGrps + 2;
    const grpU: usize = @intCast(grp);

    var ptr: i32 = -1;
    while (true) {
        ptr += 1;
        const base: usize = @as(usize, @intCast(ptr)) * stride;
        if (Settings[base + 0] == 0) break;

        if (Settings[base + 1 + grpU] != xxx) {
            const opcode = Settings[base + 0];
            const value = Settings[base + 1 + grpU];
            switch (opcode) {
                op_InputDefaultDataType => frontier_addons.fnInDefault(@intCast(value)),
                op_SigFigNumberOfDigits => display_format.fnDisplayFormatSigFig(@intCast(value)),
                op_AllNumberOfDigits => display_format.fnDisplayFormatAll(@intCast(value)),
                op_FixNumberOfDigits => display_format.fnDisplayFormatFix(@intCast(value)),
                op_RNG => exponentLimit = @intCast(value),
                op_SDIGS => significantDigits = @intCast(value),
                op_XSDIGS => xSignificantDigits = @intCast(value),
                op_FDIGS => fractionDigits = @intCast(value),
                op_HIDE => exponentHideLimit = @intCast(value),
                op_DSTACK => displayStack = @intCast(value),
                op_CACHEDDSTACK => cachedDisplayStack = @intCast(value),
                op_ADM => currentAngularMode = @intCast(value),
                op_IPGRP => grpGroupingLeft = @intCast(value),
                op_FPGRP => grpGroupingRight = @intCast(value),
                op_IPGRP1 => grpGroupingGr1Left = @intCast(value),
                op_IPGRP1x => grpGroupingGr1LeftOverflow = @intCast(value),
                op_HEXGRP => grpGroupingHex = @intCast(value),
                op_BINGRP => grpGroupingBin = @intCast(value),
                op_DenMaX => denMax = @intCast(value),
                op_TVMIKnown => tvmIKnown = (value == 1),
                op_TVMIChanges => tvmIChanges = (value == 1),
                op_AMORTP1 => amortP1 = @intCast(value),
                op_AMORTP2 => amortP2 = @intCast(value),

                RESERVED_VARIABLE_LX,
                RESERVED_VARIABLE_UX,
                RESERVED_VARIABLE_LY,
                RESERVED_VARIABLE_UY,
                RESERVED_VARIABLE_FV,
                RESERVED_VARIABLE_IPONA,
                RESERVED_VARIABLE_IP,
                RESERVED_VARIABLE_NPPER,
                RESERVED_VARIABLE_PMT,
                RESERVED_VARIABLE_PV,
                RESERVED_VARIABLE_PPERONA,
                RESERVED_VARIABLE_CPERONA,
                => {
                    _ = reallocateRegister(@intCast(opcode), dtReal34, 0, amNone);
                    int32ToReal34(value, reg34(@intCast(opcode)));
                },

                2 => SetSetting(@intCast(value)),
                3 => forceSystemFlag(@intCast(@as(u32, @bitCast(value))), Settings[base + 1]),
                4 => frontend_settings.fnSetGapChar(@intCast(@as(u32, @bitCast(value)) & 0xFFFF)),
                else => {},
            }
        }
    }
    // Terminates the per-setting console trace above. Unlike those, this newline
    // is not VERBOSE_LEVEL-gated, so it is emitted on every host call.
    if (comptime !dmcp_build) {
        _ = printf("\n");
    }
}
const xxx: i32 = -10001;

// ===========================================================================
// Profile presets. Upstream wraps fnSetHP35 in OPTION_HP35 && OPTION_DEVPROFILES
// and fnSetJM / fnSetRJ in OPTION_DEVPROFILES; both are defined for every z47
// build, so the bodies are full.
// ===========================================================================
pub export fn fnSetHP35(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_date_time.getDateString(&lastStateFileOpened);
    _ = strcat(&lastStateFileOpened, ": HP35 defaults");
    fnKeyExit(0);
    fnClrMod(0);
    frontier_store.fnStoreConfig(35);

    fnClearStack(0);
    fnPi(0);

    Sett(_HP35);

    temporaryInformation = TI_NO_INFO;
    frontier_radio_button_catalog.fnRefreshState();
    screenUpdatingMode = SCRUPD_AUTO;
    frontier_screen.refreshScreen(160);
}

pub export fn fnSetJM(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnDrop(NOPARAM);
    resetOtherConfigurationStuff(true);
    frontier_date_time.getDateString(&lastStateFileOpened);
    _ = strcat(&lastStateFileOpened, ": Jaco defaults");

    Sett(_JM);

    setRoundingMode(RM_HALF_UP);
    if (!isR47FAM()) {
        keys_management.fnKeysManagement(ITM_RIBBON_C47PL);
    } else {
        keys_management.fnKeysManagement(ITM_RIBBON_R47PL);
    }

    itemToBeAssigned = ITM_op_j;
    frontier_assign.assignToMyMenu(10);
    itemToBeAssigned = ITM_op_j_pol;
    frontier_assign.assignToMyMenu(11);
    itemToBeAssigned = -MNU_RIBBONS;
    frontier_assign.assignToMyMenu(9);
    itemToBeAssigned = ITM_BOLD;
    frontier_assign.assignToMyMenu(8);
    itemToBeAssigned = -MNU_DEV;
    frontier_assign.assignToMyMenu(7);
    itemToBeAssigned = -MNU_EE;
    frontier_assign.assignToMyMenu(6);
    if (frontier_softmenus.setCurrentUserMenu(-MNU_DYNAMIC, "P.FN") != 0) {
        itemToBeAssigned = ITM_RTNSTP;
        frontier_assign.assignToUserMenu(3);
    }

    cachedDynamicMenu = 0;

    temporaryInformation = TI_NO_INFO;
    frontier_radio_button_catalog.fnRefreshState();
    screenUpdatingMode = SCRUPD_AUTO;
    frontier_screen.refreshScreen(161);
}

pub export fn fnSetRJ(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    resetOtherConfigurationStuff(true);
    frontier_date_time.getDateString(&lastStateFileOpened);
    _ = strcat(&lastStateFileOpened, ": RJvM defaults");

    Sett(_RJ);

    fnKeyExit(0);
    fnDrop(NOPARAM);
    fnSquare(0);
    frontier_radio_button_catalog.fnRefreshState();
    screenUpdatingMode = SCRUPD_AUTO;
    frontier_screen.refreshScreen(165);
}

// _fnSetC47 (file-local)
fn _fnSetC47(unusedButMandatoryParameter: u16) void {
    _ = unusedButMandatoryParameter;
    fnKeyExit(0);
    frontier_bufferize.addItemToBuffer(ITM_EXIT1);
    frontier_date_time.getDateString(&lastStateFileOpened);
    _ = strcat(&lastStateFileOpened, ": C47 defaults");

    Sett(_C47);

    temporaryInformation = TI_NO_INFO;
    frontier_radio_button_catalog.fnRefreshState();

    fnDrop(NOPARAM);
    fnDrop(NOPARAM);
    frontier_items.runFunction(ITM_SQUARE);
    screenUpdatingMode = SCRUPD_AUTO;
    frontier_screen.refreshScreen(162);
}

pub export fn fnSetC47(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnKeyExit(0);
    frontier_bufferize.addItemToBuffer(ITM_EXIT1);
    fnClrMod(0);
    _fnSetC47(0);
    frontier_recall.fnRecallConfig(35);
    lastErrorCode = 0;
    frontier_radio_button_catalog.fnRefreshState();
    screenUpdatingMode = SCRUPD_AUTO;
    frontier_screen.refreshScreen(167);
}

// ===========================================================================
// fnClrMod (public) — clear input buffers / exit modes.
// ===========================================================================
pub export fn fnClrMod(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    resetKeytimers();
    clearSystemFlag(FLAG_FRACT);
    clearSystemFlag(FLAG_IRFRAC);
    clearSystemFlag(FLAG_INTING);
    clearSystemFlag(FLAG_SOLVING);
    if (programRunStop != PGM_RUNNING) { // as a program step this leaves the graph and carries on; from the keyboard it still stops a halted run
        programRunStop = PGM_STOPPED;
    }

    if (calcMode == CM_NIM) {
        _ = strcpy(aimBuffer, "+");
        fnKeyBackspace(0);
    }
    if (calcMode == CM_ASSIGN) {
        fnKeyExit(0);
    }
    fnKeyExit(0);
    fnKeyExit(0);
    frontier_softmenus.popSoftmenu();
    lastIntegerBase = 0;
    decodedIntegerBase = 0;
    editingLiteralType = 0;
    temporaryInformation = TI_NO_INFO;
    lastErrorCode = 0;
    currentInputVariable = INVALID_VARIABLE;
    dispBase = 0;
    frontier_softmenus.fnExitAllMenus(0);
    if (!checkHP()) {
        fnDisplayStack(4);
    } else {
        _fnSetC47(0);
        frontier_recall.fnRecallConfig(35);
        lastErrorCode = 0;
    }
    frontier_calc_mode.calcModeNormal();
    hourGlassIconEnabled = false;
    screenUpdatingMode = SCRUPD_AUTO;
    shiftF = false;
    shiftG = false;
    lastshiftF = false;
    lastshiftG = false;
    showShiftState();
    refreshModeGui();
    screenUpdatingMode &= ~SCRUPD_MANUAL_STATUSBAR;
    frontier_status_bar.refreshStatusBar();
    screenUpdatingMode = SCRUPD_AUTO;
    frontier_status_bar.forceSBupdate();
    frontier_screen.refreshScreen(166);
}
extern var editingLiteralType: u8;

// ===========================================================================
// Simple memory/word-size/rounding functions (this owner owns these).
// ===========================================================================
pub export fn fnFreeMemory(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    z47_frontier_push_u32_to_x(getFreeRamMemory());
    temporaryInformation = TI_BYTES;
}

// Rounding mode text, indexed by the RM_* values. The abbreviation is the glyph
// group the flag browser and the temporary information line display.
const RoundingModeName = struct { name: [*:0]const u8, abbreviation: [*:0]const u8 };
const roundingModeName = [7]RoundingModeName{
    .{ .name = "round half even", .abbreviation = STD_ONE_HALF ++ "E" }, // RM_HALF_EVEN
    .{ .name = "round half up", .abbreviation = STD_ONE_HALF ++ STD_UP_ARROW }, // RM_HALF_UP
    .{ .name = "round half down", .abbreviation = STD_ONE_HALF ++ STD_DOWN_ARROW }, // RM_HALF_DOWN
    .{ .name = "round away from zero", .abbreviation = STD_LEFT_ARROW ++ "0" ++ STD_RIGHT_ARROW }, // RM_UP
    .{ .name = "round towards zero", .abbreviation = STD_RIGHT_ARROW ++ "0" ++ STD_LEFT_ARROW }, // RM_DOWN
    .{ .name = "ceiling", .abbreviation = STD_MAT_TL ++ "x" ++ STD_MAT_TR }, // RM_CEIL
    .{ .name = "floor", .abbreviation = STD_MAT_BL ++ "x" ++ STD_MAT_BR }, // RM_FLOOR
};

/// The text of a rounding mode: the display glyphs when abbreviated, else the full name.
pub export fn getRoundModeName(RM: u16, abbreviated: bool_t) callconv(.c) [*:0]const u8 {
    if (RM >= roundingModeName.len) {
        _ = sprintf(errorMessage, &commonBugScreenMessages[bugMsgNotDefinedMustBe], "getRoundModeName", "rounding mode", @as(c_int, RM), @as(c_int, roundingModeName.len - 1));
        frontier_error.displayBugScreen(errorMessage);
        return "???";
    }
    const row = roundingModeName[RM];
    return if (abbreviated) row.abbreviation else row.name;
}

/// DRM: the RM keys set it while DRMODE is the current menu.
pub fn displayRoundActive() bool {
    return frontier_softmenus.currentMenu() == -MNU_DRM;
}

pub export fn fnGetDisplayRoundingMode(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(displayRoundingMode));
    temporaryInformation = TI_DISPLAY_ROUNDING_MODE;
}

pub export fn fnSetDisplayRoundingModeM(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_softmenus.showSoftmenu(-MNU_DRM);
}

pub export fn fnSetDisplayRoundingModeRegist(regist: u16) callconv(.c) void {
    var value: u32 = undefined;
    if (frontier_register_value_conversions.getRegisterAsUint32Param(regist, &value) and value <= RM_FLOOR) {
        displayRoundingMode = @intCast(value);
        temporaryInformation = TI_DISPLAY_ROUNDING_MODE;
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnGetRoundingMode(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(roundingMode));
    temporaryInformation = TI_ROUNDING_MODE;
}

/// RM and the Real34 context's rounding, set together.
pub export fn setRoundingMode(RM: u16) callconv(.c) void {
    roundingMode = @intCast(RM);
    ctxtReal34.round = roundingModeTable[RM];
}

pub export fn fnSetRoundingModeM(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_softmenus.showSoftmenu(-MNU_RMODE);
}

pub export fn fnSetRoundingModeRegist(regist: u16) callconv(.c) void {
    var value: u32 = undefined;
    // A value above the last mode is refused, not clamped, so no reading names the wrong mode.
    if (frontier_register_value_conversions.getRegisterAsUint32Param(regist, &value) and value < roundingModeName.len) {
        if (displayRoundActive()) {
            setRoundingMode(@intCast(value));
        } else {
            frontend_settings.run(.set_rounding_mode, @intCast(value));
        }
        temporaryInformation = TI_ROUNDING_MODE; // RM takes its value from X, so the mode is confirmed against that value
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

// Bound a week rule day arriving from a file. Both days index nameOfWday_en[] when the rule is displayed, and a weekday is 1 (Monday) to 7 (Sunday).
pub export fn boundWeekday(day: u8, defaultDay: u8) callconv(.c) u8 {
    return abi.config_bounds.boundWeekday(day, defaultDay);
}

// Bound a short integer word size arriving from a file. WSIZE's tamMinMax bounds the interactive path; the
// state file, backup.cfg and a config register supply it raw, and every consumer shifts by it or by one
// less. 0 already spells the widest word.
const MAX_SHORT_INTEGER_WORD_SIZE: u8 = 64;
pub export fn boundShortIntegerWordSize(word_size: u8) callconv(.c) u8 {
    if (word_size < 1 or word_size > MAX_SHORT_INTEGER_WORD_SIZE) {
        return MAX_SHORT_INTEGER_WORD_SIZE;
    }
    return word_size;
}

// EXTRA_FILE_CHECKS, which defines.h clears on hardware: boundItemNumber and
// boundItemNumbers exist only where it is set, as do their callers.
const extra_file_checks: bool = frontier_build_options.extra_file_checks;
comptime {
    if (extra_file_checks) {
        @export(&boundItemNumber, .{ .name = "boundItemNumber" });
        @export(&boundItemNumbers, .{ .name = "boundItemNumbers" });
    }
}

// Bound an item number arriving from a file. It indexes indexOfItems[], a menu link is the negative of its item, and ITM_NULL is an unassigned key.
pub fn boundItemNumber(item: i16) callconv(.c) i16 {
    const last_item: i16 = LAST_ITEM;
    return if (item > -last_item and item < last_item) item else ITM_NULL;
}

// Bound the item numbers a file or a config register supplies: the user keyboard, the key menus, the user menus, the Norm key and the grouping items.
pub fn boundItemNumbers() callconv(.c) void {
    for (kbd_usr[0..NUMBER_OF_LAYOUT_KEYS]) |*key| { // keyId is a key number, the other eight fields are items
        for ([_]*i16{ &key.primary, &key.fShifted, &key.gShifted, &key.keyLblAim, &key.primaryAim, &key.fShiftedAim, &key.gShiftedAim, &key.primaryTam }) |item| {
            item.* = boundItemNumber(item.*);
        }
    }
    for (&userMenuItems, &userAlphaItems) |*menu_item, *alpha_item| {
        menu_item.item = boundItemNumber(menu_item.item);
        alpha_item.item = boundItemNumber(alpha_item.item);
    }
    if (userMenus != null) {
        const menus_in_pool: u16 = @intCast((toBytes(RAM_SIZE_IN_BLOCKS) - toBytes(toC47MemPtr(userMenus))) / @sizeOf(abi.UserMenu));
        for (userMenus[0..@min(numberOfUserMenus, menus_in_pool)]) |*menu| {
            for (&menu.menuItem) |*menu_item| {
                menu_item.item = boundItemNumber(menu_item.item);
            }
        }
    }
    Norm_Key_00.func = boundItemNumber(Norm_Key_00.func);
    gapItemLeft = if (gapItemLeft < LAST_ITEM) gapItemLeft else ITM_NULL;
    gapItemRight = if (gapItemRight < LAST_ITEM) gapItemRight else ITM_NULL;
    gapItemRadix = if (gapItemRadix < LAST_ITEM) gapItemRadix else ITM_PERIOD;
}

// Derive shortIntegerMask and shortIntegerSignBit from the current shortIntegerWordSize. Callers that
// assign shortIntegerWordSize directly (state-file/backup restore, RCLCFG) must call this too, since
// neither mask is itself stored.
pub export fn updateShortIntegerMasks() callconv(.c) void {
    // The stored size is read as it stands: unlike fnSetWordSize, this does not
    // turn a 0 into 64, so a degenerate stored 0 yields mask 0.
    const masks = word_size_math.masksForWordSize(shortIntegerWordSize);
    shortIntegerMask = masks.mask;
    shortIntegerSignBit = masks.sign_bit;
}

// The base of a short integer is 2 to 16, as in fnChangeBase and closeNIM. The digit conversions divide by the base and index baseDigits[] with the remainder.
pub export fn isShortIntegerBase(base: u32) callconv(.c) bool_t {
    return abi.config_bounds.isShortIntegerBase(base);
}

// Bound the base the integer entry continues with. 0 is no base: any other base makes the next number a short integer.
pub export fn boundLastIntegerBase(base: u32) callconv(.c) u32 {
    return abi.config_bounds.boundLastIntegerBase(base);
}

pub export fn fnGetWordSize(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    z47_frontier_push_u32_to_x(@intCast(shortIntegerWordSize));
    temporaryInformation = TI_BITS;
}

pub export fn fnSetWordSize(WS_in: u16) callconv(.c) void {
    const resolved = word_size_math.resolveWordSize(WS_in, shortIntegerWordSize);

    if (resolved.changed) {
        setSystemFlagChanged(SETTING_SINT_WS);
        screenUpdatingMode &= ~SCRUPD_MANUAL_STATUSBAR;
    }

    shortIntegerWordSize = resolved.word_size;
    shortIntegerMask = resolved.mask;
    shortIntegerSignBit = resolved.sign_bit;

    if (resolved.reduce) {
        var regist: calcRegister_t = REGISTER_X;
        const top = getStackTop();
        while (regist <= top) : (regist += 1) {
            if (getRegisterDataType(regist) == dtShortInteger) {
                // Register data is only 4-byte (block) aligned on the 64-bit host.
                abi.registerShortInteger(regist).* &= shortIntegerMask;
            }
        }
        if (getRegisterDataType(REGISTER_L) == dtShortInteger) {
            abi.registerShortInteger(REGISTER_L).* &= shortIntegerMask;
        }
    }

    frontier_radio_button_catalog.fnRefreshState();
}
const dtShortInteger: u32 = 8;
const REGISTER_L: calcRegister_t = 108;

pub export fn fnFreeFlashMemory(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    z47_frontier_push_u32_to_x(getFreeFlash());
}

pub export fn fnBatteryVoltage(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var value: real_t = undefined;

    liftStack();

    if (comptime !dmcp_build) {
        int32ToReal(3100, &value);
    } else {
        const tmpVbat = rom.get_vbat();
        if (tmpVbat < vbatVIntegrated) {
            // BATT# read outside the sampling schedule pulls the integrator down;
            // every opportunity to keep it down counts, not just the schedule.
            vbatVIntegrated = tmpVbat;
        }
        int32ToReal(tmpVbat, &value);
    }

    value.exponent -= 3; // value = value / 1000
    // the actual reading, lifted to Y by the integrator push below
    frontier_register_value_conversions.convertRealToResultRegister(&value, REGISTER_X, amNone);
    setSystemFlag(FLAG_ASLIFT);
    liftStack();

    if (comptime !dmcp_build) {
        int32ToReal(3100, &value);
    } else {
        // after the pull-down above this is the previous min(reading, integrator)
        int32ToReal(vbatVIntegrated, &value);
    }

    temporaryInformation = TI_BATTV;
    value.exponent -= 3; // value = value / 1000
    frontier_register_value_conversions.convertRealToResultRegister(&value, REGISTER_X, amNone);
}

pub export fn getFreeFlash() callconv(.c) u32 {
    return 123456789;
}

pub export fn fnGetSignificantDigits(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(if (significantDigits == 0) @as(i32, 34) else @as(i32, @intCast(significantDigits))));
}

pub export fn fnGetXSignificantDigits(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(if (xSignificantDigits == 0) 1034 else xSignificantDigits);
}

pub export fn fnSetXSignificantDigits(S: u16) callconv(.c) void {
    xSignificantDigits = S;
    if (xSignificantDigits == 0) {
        xSignificantDigits = 1034;
    }
}

pub export fn fnGetFractionDigits(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(if (fractionDigits == 0) @as(i32, 34) else @as(i32, @intCast(fractionDigits))));
}

pub export fn fnRoundingMode(RM: u16) callconv(.c) void {
    if (RM < roundingModeTable.len) {
        setRoundingMode(RM);
    } else {
        abi.fmtBufZ(errorMessage[0..512], "In function {s}:{d} is an unexpected value for {s}!", .{ "fnRoundingMode", @as(c_int, RM), "RM" });
        _ = strcat(errorMessage, "Must be from 0 to 6");
        frontier_error.displayBugScreen(errorMessage);
    }
}

pub export fn fnGetADM(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(admValue()));
}

pub export fn fnSetADM(regist: u16) callconv(.c) void {
    var value: u32 = undefined;
    if (frontier_register_value_conversions.getRegisterAsUint32Param(regist, &value)) {
        if (adm_encoding.angularModeFromAdm(value)) |angularMode| {
            frontend_settings.fnAngularMode(angularMode);
        } else if (lastErrorCode == ERROR_NONE) {
            frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        }
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

fn getGraSetting(setting: u8, ti: u8) void {
    frontier_addons.fnIntInputLongint(setting);
    temporaryInformation = ti;
}

pub export fn fnGetGRAMOD(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    getGraSetting(graMod, TI_GRMOD);
}

/// GRMOD takes 0 to 4, GRFNT a code of the font table.
fn setGraSetting(regist: u16, setting: *u8, ti: u8) void {
    var value: u32 = undefined;
    var valid = frontier_register_value_conversions.getRegisterAsUint32Param(regist, &value);
    valid = valid and if (option_atext_fonts and ti == TI_GRFNT) frontier_screen.graFontValid(value) else value <= 4;
    if (valid) {
        setting.* = @intCast(value);
        temporaryInformation = ti;
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnSetGRAMOD(regist: u16) callconv(.c) void {
    setGraSetting(regist, &graMod, TI_GRMOD);
}

pub export fn fnGetGRFNT(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (comptime !option_atext_fonts) return;
    getGraSetting(graFont, TI_GRFNT);
}

pub export fn fnSetGRFNT(regist: u16) callconv(.c) void {
    if (comptime !option_atext_fonts) return;
    setGraSetting(regist, &graFont, TI_GRFNT);
}

// LP% and DP%: the long-press and double-press timeouts as a percentage of their
// nominal delay. The factor held in the global is that percentage minus 100, times
// 100, so 0 is the nominal delay and a file without the key restores it.
fn getPressFactor(factor: i16, ti: u8) void {
    var value: real_t = undefined;

    liftStack();
    int32ToReal(10000 + @as(i32, factor), &value);
    value.exponent -= 2; // value = value / 10000 * 100
    frontier_register_value_conversions.convertRealToResultRegister(&value, REGISTER_X, amNone);
    setSystemFlag(FLAG_ASLIFT);
    temporaryInformation = ti;
}

fn setPressFactor(regist: u16, factor: *i16, ti: u8) void {
    var value: real_t = undefined;
    if (frontier_register_value_conversions.getRegisterAsReal(@intCast(regist), &value)) {
        value.exponent += 2; // value = value * 10000 / 100
        const scaled = frontier_real_type.realToInt32C47(&value, null);
        if (scaled >= 4000 and scaled <= 15000) {
            factor.* = @intCast(scaled - 10000);
            temporaryInformation = ti;
        } else {
            frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        }
    }
}

pub export fn fnGetLPFCT(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (comptime !option_lp_dp_timing) return;
    getPressFactor(longPressFactor, TI_LPFCT);
}

pub export fn fnSetLPFCT(regist: u16) callconv(.c) void {
    if (comptime !option_lp_dp_timing) return;
    setPressFactor(regist, &longPressFactor, TI_LPFCT);
}

pub export fn fnGetDPFCT(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (comptime !option_lp_dp_timing) return;
    getPressFactor(doublePressFactor, TI_DPFCT);
}

pub export fn fnSetDPFCT(regist: u16) callconv(.c) void {
    if (comptime !option_lp_dp_timing) return;
    setPressFactor(regist, &doublePressFactor, TI_DPFCT);
}

pub export fn fnGetIntegerSignMode(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(shortIntegerModeValue());
}

pub export fn fnSetISM(regist: u16) callconv(.c) void {
    var value: i32 = undefined;
    if (frontier_register_value_conversions.getRegisterAsInt32Param(regist, &value)) {
        switch (value) {
            2 => shortIntegerMode = SIM_2COMPL,
            1 => shortIntegerMode = SIM_1COMPL,
            0 => shortIntegerMode = SIM_UNSIGN,
            -1 => shortIntegerMode = SIM_SIGNMT, // the four values shortIntegerModeValue() returns
            else => if (lastErrorCode == ERROR_NONE) {
                frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            },
        }
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnGetDMX(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(@as(i32, @bitCast(denMax))));
}

pub export fn fnSetDMX(regist: u16) callconv(.c) void {
    var value: u32 = undefined;
    if (frontier_register_value_conversions.getRegisterAsUint32Param(regist, &value)) {
        frontier_fractions.fnDenMax(@intCast(@min(value, MAX_DENMAX))); // fnDenMax takes a u16, so an unbounded value would wrap into range instead of clamping
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnGetREALDF(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(displayFormat));
}

pub export fn fnSetREALDF(regist: u16) callconv(.c) void {
    var value: u32 = undefined;
    if (frontier_register_value_conversions.getRegisterAsUint32Param(regist, &value) and value <= DF_UN) {
        displayFormat = @intCast(value);
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnGetNDEC(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    frontier_addons.fnIntInputLongint(@intCast(displayFormatDigits));
}

pub export fn fnSetNDEC(regist: u16) callconv(.c) void {
    var value: u32 = undefined;
    if (frontier_register_value_conversions.getRegisterAsUint32Param(regist, &value)) {
        display_format.fnDisplayFormatDsp(@intCast(@min(value, DSP_MAX))); // fnDisplayFormatDsp takes a u16, so an unbounded value would wrap into range instead of clamping
    } else if (lastErrorCode == ERROR_NONE) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

// ===========================================================================
// Confirmation messages table + helpers.
// ===========================================================================
// Exported: screen.c (the engine) reads confirmationTI[] for the confirmation
// message lookup.
pub export const confirmationTI linksection(code_data_section) = [11]confirmationTI_t{
    .{ .item = ITM_DELALL, .string = strBuf("Delete all?") },
    .{ .item = ITM_CLFALL, .string = strBuf("Clear all flags?") },
    .{ .item = ITM_DELPALL, .string = strBuf("Delete all programs?") },
    .{ .item = ITM_CLREGS, .string = strBuf("Clear registers?") },
    .{ .item = ITM_RESET, .string = strBuf("Reset?") },
    .{ .item = ITM_DELBKUP, .string = strBuf("Delete both backup files?") },
    .{ .item = ITM_CLMALL, .string = strBuf("Clear all user menus?") },
    .{ .item = ITM_CLVALL, .string = strBuf("Clear all user variables?") },
    .{ .item = ITM_DELMALL, .string = strBuf("Delete all user menus?") },
    .{ .item = ITM_DELVALL, .string = strBuf("Delete all user variables?") },
    .{ .item = 0, .string = strBuf("Are you sure?") },
};

fn strBuf(comptime s: []const u8) [30]u8 {
    var b: [30]u8 = @splat(0);
    @memcpy(b[0..s.len], s);
    return b;
}

const LAST_ITEM: u16 = 3616;

pub export fn getConfirmationTiId() callconv(.c) u16 {
    var id: u16 = 0;
    var item: u16 = 0;
    while (id < LAST_ITEM) : (id += 1) {
        if (indexOfItems[id].func == confirmedFunction) {
            item = id;
            break;
        }
    }
    id = 0;
    while (confirmationTI[id].item != 0) {
        if (confirmationTI[id].item == @as(i16, @bitCast(item))) {
            break;
        }
        id += 1;
    }
    return id;
}

pub export fn setConfirmationMode(func: ConfirmedFn) callconv(.c) void {
    previousCalcMode = calcMode;
    cursorEnabled = false;
    calcMode = CM_CONFIRMATION;
    clearSystemFlag(FLAG_ALPHA);
    confirmedFunction = func;
    temporaryInformation = TI_ARE_YOU_SURE;
    frontier_softmenus.showSoftmenu(-MNU_YESNO);
}
const FLAG_ALPHA: c_uint = 32782;

// ===========================================================================
// initSimEqMatABX (public)
// ===========================================================================
pub export fn initSimEqMatABX() callconv(.c) void {
    var matrixHeader: *matrixHeader_t = undefined;

    allocateNamedVariable("Mat_A", dtReal34Matrix, @intCast(REAL34_SIZE_IN_BLOCKS + toBlocks(@intCast(@sizeOf(matrixHeader_t)))));
    matrixHeader = abi.registerMatrixHeaderAligned(FIRST_NAMED_VARIABLE);
    setMatrixDims(matrixHeader, 1, 1);
    real34SetZero(matrixElementsAfterHeader(matrixHeader));

    allocateNamedVariable("Mat_B", dtReal34Matrix, @intCast(REAL34_SIZE_IN_BLOCKS + toBlocks(@intCast(@sizeOf(matrixHeader_t)))));
    matrixHeader = abi.registerMatrixHeaderAligned(FIRST_NAMED_VARIABLE + 1);
    setMatrixDims(matrixHeader, 1, 1);
    real34SetZero(matrixElementsAfterHeader(matrixHeader));

    allocateNamedVariable("Mat_X", dtReal34Matrix, @intCast(REAL34_SIZE_IN_BLOCKS + toBlocks(@intCast(@sizeOf(matrixHeader_t)))));
    matrixHeader = abi.registerMatrixHeaderAligned(FIRST_NAMED_VARIABLE + 2);
    setMatrixDims(matrixHeader, 1, 1);
    real34SetZero(matrixElementsAfterHeader(matrixHeader));
}
// matrixHeader bit-fields: matrixRows:12, matrixColumns:12, mtag:6, notUsed:2.
fn setMatrixDims(h: *matrixHeader_t, rows: u32, cols: u32) void {
    h.matrixRows = @truncate(rows);
    h.matrixColumns = @truncate(cols);
}
// REAL34_MATRIX_ELEMENTS_AFTER_MATRIX_HEADER(ptr): (real34_t*)((matrixHeader_t*)ptr + 1)
fn matrixElementsAfterHeader(h: *align(4) matrixHeader_t) *align(4) real34_t {
    const bytes: [*]align(4) u8 = std.mem.asBytes(h);
    return std.mem.bytesAsValue(real34_t, bytes[@sizeOf(matrixHeader_t)..][0..@sizeOf(real34_t)]);
}

// ===========================================================================
// Test data tables (file-local), used by doFnReset to populate registers and
// by searchMsg/fnShowVersion for KEYS version messages.
// ===========================================================================
const STD_CROSS = "\x80\xd7";
const STD_f = "\x66";
const STD_g = "\x67";
const STD_fg = "\xa9\xf1";
const STD_BOX = "\xa5\xa2";
const STD_alpha = "\x83\xb1";

const indexOfStrings = [_]numberstr{
    .{ .itemType = 0, .count = 10, .itemName = "Reg 11, 12 & 13 have: The 3 cubes = 3." },
    .{ .itemType = 1, .count = 11, .itemName = "569936821221962380720" },
    .{ .itemType = 1, .count = 12, .itemName = "-569936821113563493509" },
    .{ .itemType = 1, .count = 13, .itemName = "-472715493453327032" },
    .{ .itemType = 0, .count = 14, .itemName = "Reg 15, 16 & 17 have: The 3 cubes = 42." },
    .{ .itemType = 1, .count = 15, .itemName = "-80538738812075974" },
    .{ .itemType = 1, .count = 16, .itemName = "80435758145817515" },
    .{ .itemType = 1, .count = 17, .itemName = "12602123297335631" },
    .{ .itemType = 0, .count = 18, .itemName = "37 digits of pi, Reg19 / Reg20." },
    .{ .itemType = 1, .count = 19, .itemName = "2646693125139304345" },
    .{ .itemType = 1, .count = 20, .itemName = "842468587426513207" },
    .{ .itemType = 0, .count = 21, .itemName = "Primes: Carol" },
    .{ .itemType = 1, .count = 22, .itemName = "18014398241046527" },
    .{ .itemType = 0, .count = 23, .itemName = "Primes: Kynea" },
    .{ .itemType = 1, .count = 24, .itemName = "18446744082299486207" },
    .{ .itemType = 0, .count = 25, .itemName = "Primes: repunit" },
    .{ .itemType = 1, .count = 26, .itemName = "7369130657357778596659" },
    .{ .itemType = 0, .count = 27, .itemName = "Primes: Woodal" },
    .{ .itemType = 1, .count = 28, .itemName = "195845982777569926302400511" },
    .{ .itemType = 0, .count = 29, .itemName = "Primes: Woodal" },
    .{ .itemType = 1, .count = 30, .itemName = "4776913109852041418248056622882488319" },
    .{ .itemType = 0, .count = 31, .itemName = "Primes: Woodal" },
    .{ .itemType = 1, .count = 32, .itemName = "225251798594466661409915431774713195745814267044878909733007331390393510002687" },
    .{ .itemType = 0, .count = 33, .itemName = "pi.(10^100) (101 digits) longinteger" },
    .{ .itemType = 1, .count = 34, .itemName = "31415926535897932384626433832795028841971693993751058209749445923078164062862089986280348253421170680" },
    .{ .itemType = 0, .count = 36, .itemName = "100 primes' product 2x3x...x541" },
    .{ .itemType = 1, .count = 37, .itemName = "4711930799906184953162487834760260422020574773409675520188634839616415335845034221205289256705544681972439104097777157991804380284218315038719444943990492579030720635990538452312528339864352999310398481791730017201031090" },
    .{ .itemType = 0, .count = 38, .itemName = "Heart:16" ++ STD_CROSS ++ "(sin(t)^3)+i" ++ STD_CROSS ++ "(13" ++ STD_CROSS ++ "cos(t)-5" ++ STD_CROSS ++ "cos(2" ++ STD_CROSS ++ "t)-2" ++ STD_CROSS ++ "cos(3" ++ STD_CROSS ++ "t)-cos(4" ++ STD_CROSS ++ "t))" },
};

const USER_C47_msg: u16 = 46;
const USER_R47f_g_msg: u16 = 61;
const USER_R47bk_fg_msg: u16 = 62;
const USER_R47fg_bk_msg: u16 = 63;
const USER_R47fg_g_msg: u16 = 64;
const USER_DM42_msg: u16 = 45;
const USER_HRESET_msg: u16 = 58;
const USER_PRESET_msg: u16 = 59;
const USER_KRESET_msg: u16 = 50;
const USER_MRESET_msg: u16 = 49;
const USER_ARESET_msg: u16 = 48;
const ITM_RIBBON_ENG_msg: u16 = 2513;
const ITM_RIBBON_FIN_msg: u16 = 2507;
const ITM_RIBBON_FIN2_msg: u16 = 2514;
const ITM_RIBBON_CPX_msg: u16 = 2506;
const ITM_RIBBON_SAV_msg: u16 = 2508;
const ITM_RIBBON_SAV2_msg: u16 = 2515;
const ITM_RIBBON_C47_msg: u16 = 2509;
const ITM_RIBBON_C47PL_msg: u16 = 2510;
const ITM_RIBBON_R47_msg: u16 = 2511;
const ITM_RIBBON_R47PL_msg: u16 = 2512;

const indexOfMsgs = [_]numberstr{
    .{ .itemType = 0, .count = USER_C47_msg, .itemName = "C47: Classic single shift (DM42/DM42n base)" },
    .{ .itemType = 0, .count = USER_R47f_g_msg, .itemName = "R47v0 L.Shift is " ++ STD_f ++ ", R.Shift is " ++ STD_g },
    .{ .itemType = 0, .count = USER_R47bk_fg_msg, .itemName = "R47v3 L.Shift is " ++ STD_BOX ++ ", R.Shift is " ++ STD_fg },
    .{ .itemType = 0, .count = USER_R47fg_bk_msg, .itemName = "R47v1 L.Shift is " ++ STD_fg ++ ", R.Shift is " ++ STD_BOX },
    .{ .itemType = 0, .count = USER_R47fg_g_msg, .itemName = "R47v2 L.Shift is " ++ STD_fg ++ ", R.Shift is " ++ STD_g },
    .{ .itemType = 0, .count = USER_DM42_msg, .itemName = "DM42: Final Compatibility layout" },
    .{ .itemType = 0, .count = USER_HRESET_msg, .itemName = "HOME menu reset to default" },
    .{ .itemType = 0, .count = USER_PRESET_msg, .itemName = "P.FN menu reset to default" },
    .{ .itemType = 0, .count = USER_KRESET_msg, .itemName = "Key assignments cleaned" },
    .{ .itemType = 0, .count = USER_MRESET_msg, .itemName = "MyMenu menu cleaned" },
    .{ .itemType = 0, .count = USER_ARESET_msg, .itemName = "My" ++ STD_alpha ++ " menu cleaned" },
    .{ .itemType = 0, .count = ITM_RIBBON_ENG_msg, .itemName = "MyMenu primary F-key engineering ribbon" },
    .{ .itemType = 0, .count = ITM_RIBBON_FIN_msg, .itemName = "MyMenu primary F-key financial ribbon" },
    .{ .itemType = 0, .count = ITM_RIBBON_FIN2_msg, .itemName = "MyMenu primary F-key financial ribbon 2" },
    .{ .itemType = 0, .count = ITM_RIBBON_CPX_msg, .itemName = "MyMenu primary F-key complex ribbon" },
    .{ .itemType = 0, .count = ITM_RIBBON_SAV_msg, .itemName = "MyMenu primary F-key save/load ribbon" },
    .{ .itemType = 0, .count = ITM_RIBBON_SAV2_msg, .itemName = "MyMenu primary F-key save/load ribbon 2" },
    .{ .itemType = 0, .count = ITM_RIBBON_C47_msg, .itemName = "MyMenu primary C47 F-key ribbon" },
    .{ .itemType = 0, .count = ITM_RIBBON_C47PL_msg, .itemName = "MyMenu primary C47 Plus F-key ribbon" },
    .{ .itemType = 0, .count = ITM_RIBBON_R47_msg, .itemName = "MyMenu primary R47 F-key ribbon" },
    .{ .itemType = 0, .count = ITM_RIBBON_R47PL_msg, .itemName = "MyMenu primary R47 Plus F-key ribbon" },
    .{ .itemType = 0, .count = 100, .itemName = "Error List" },
};

pub export fn searchMsg(idStr: u16) callconv(.c) u16 {
    const n: usize = indexOfMsgs.len;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        if (indexOfMsgs[i].count == idStr) {
            break;
        }
    }
    return @intCast(i);
}

const TI_KEYS: u8 = 59;
const SCRUPD_MANUAL_STACK: u8 = 2;
const SCRUPD_SKIP_STACK_ONE_TIME: u8 = 32;

pub export fn fnShowVersion(option: u16) callconv(.c) void {
    _ = strcpy(errorMessage, indexOfMsgs[searchMsg(option)].itemName);
    temporaryInformation = TI_KEYS;
    screenUpdatingMode &= ~(SCRUPD_MANUAL_STACK | SCRUPD_SKIP_STACK_ONE_TIME);
}

pub export fn fnClearAllFin(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    Sett(_TVM);
    frontier_radio_button_catalog.fnRefreshState();
}

pub export fn defaultStatusBar() callconv(.c) void {
    Sett(_DefltSB);
}

pub export fn restoreStats() callconv(.c) void {
    if (lrChosen != 65535) {
        lrChosen = lrChosenHistobackup;
    }
    if (lrSelection != 65535) {
        lrSelection = lrSelectionHistobackup;
    }
    _ = strcpy(&statMx, "STATS");
    lrSelectionHistobackup = 65535;
    lrChosenHistobackup = 65535;
    frontier_stats.calcSigma(0);
}

// ===========================================================================
// resetOtherConfigurationStuff (public)
// ===========================================================================
const SIM_2COMPL_v: u8 = 2;
const ID_43S_u8: u8 = 0;
pub export fn resetOtherConfigurationStuff(allowUserKeys: bool_t) callconv(.c) void {
    cancelFilename = true;
    lastStateFileOpened[0] = 0;

    firstGregorianDay = 2361222;
    displayFormat = DF_ALL;
    displayFormatDigits = 3;
    timeDisplayFormatDigits = 0;
    displayRoundingMode = DRM_DFLT;

    shortIntegerMode = SIM_2COMPL_v;
    fnSetWordSize(64);
    setRoundingMode(RM_HALF_EVEN);
    pcg32_srandom(0x1963073019931121, 0x1995062319981019);
    exponentHideLimit = 0;
    lastCenturyHighUsed = 0;
    lrSelection = CF_LINEAR_FITTING;
    lrSelectionUndo = lrSelection;

    IrFractionsCurrentStatus = CF_NORMAL;
    if (allowUserKeys) {
        Norm_Key_00.func = normKey00ItemInLayout();
        Norm_Key_00.funcParam[0] = 0;
        Norm_Key_00.used = false;
    }
    Input_Default = ID_43S_u8;
    displayStackSHOIDISP = 2;
    bcdDisplaySign = BCDu;
    DRG_Cycling = 0;
    if (comptime option_drg_cfg) drgConfig = DRG_CONFIG_DEFAULT;
    DM_Cycling = 0;
    LongPressM = RBX_M1234;
    LongPressF = RBX_F124;
    lastIntegerBase = 0;
    decodedIntegerBase = 0;
    graMod = 0;
    if (comptime option_atext_fonts) {
        graFont = 20;
    }
    usbMode = USBMOD_DEFAULT;
    longPressFactor = 0;
    doublePressFactor = 0;
    timeLastOp = 0;
    timeLastOp0 = 0;
    timeLastOp1 = 0;
    dispBase = 0;

    lastI = 0;
    lastI = 0;
    lastFunc = 0;
    lastParam = 0;
    lastTemp[0] = 0;

    blockMonitoring = false;
}

// ===========================================================================
// setLongPressFg (public)
// ===========================================================================
pub export fn setLongPressFg(calcModel0: c_int, menuItem: i16) callconv(.c) void {
    var keyCode: i16 = 9999;
    switch (calcModel0) {
        USER_R47f_g => keyCode = 9999,
        USER_R47bk_fg => keyCode = 11,
        USER_R47fg_bk => keyCode = 10,
        USER_R47fg_g => keyCode = 10,
        USER_C47 => keyCode = 27,
        USER_DM42 => keyCode = 27,
        else => {},
    }
    if (keyCode != 9999) {
        const key_assign_test = &kbd_usr[@intCast(keyCode)];
        key_assign_test.fShifted = menuItem;
    }
}

// ===========================================================================
// msg2 / glyphNotFound bitmap (file-local).
// ===========================================================================
const msg2 = [_]nstr2{
    .{ .str2 = blk: {
        var b: [180]u8 = @splat(0);
        const lit = "\xff\xf8\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\x80\x08\xff\xf8";
        @memcpy(b[0..lit.len], lit);
        break :blk b;
    } },
};

// ===========================================================================
// addTestPrograms (file-local). Upstream's definition carries no build guard; the
// call site in doFnReset does -- TESTSUITE_BUILD always, else OPTION_SAMPLEPGMS
// with the loadTestPrograms flag. Both are build options here.
// ===========================================================================
// The "no test programs" state: an empty program area holding just the .END.
// marker. Upstream writes this inline on the file-open failure of each branch;
// it is factored out here because the size checks below need it as their
// refusal, and three hand-copied versions of the same four lines is how one of
// them ends up differing from the others.
fn markNoTestPrograms(capacity_in_bytes: u32) void {
    beginOfProgramMemory[0] = 255; // .END.
    beginOfProgramMemory[1] = 255; // .END.
    firstFreeProgramByte = beginOfProgramMemory;
    freeProgramBytes = @intCast(capacity_in_bytes - 2);
}

// Whether a size field read out of testPgms.bin can be honoured.
//
// Upstream checks this on the host branch only -- `numberOfBytesUsed >
// numberOfBytesForTheTestPrograms` there, and nothing at all on the DMCP branch,
// where the file comes off the user-writable SD card and the read goes straight
// into a region resizeProgramMemory just sized to `capacity`. The lower bound is
// upstream's omission on BOTH branches: a program area always carries the
// two-byte .END., and `numberOfBytesUsed - 2` underflows a u32 below it, putting
// firstFreeProgramByte ~4 GiB out of range.
fn testProgramsSizeIsUsable(size_in_bytes: u32, capacity_in_bytes: u32) bool {
    return size_in_bytes >= 2 and size_in_bytes <= capacity_in_bytes;
}

fn addTestPrograms() void {
    // NOTE: deliberately NO `@setRuntimeSafety(true)` here, though this reads a
    // file the calculator did not write and would otherwise qualify. The OLD_HW
    // package-3 layout has FOUR BYTES of .bss headroom -- baseline `_ebss` is
    // exactly the 0x10002000 limit -- and enabling safety anywhere in this object
    // pushes it over and fails the link outright. Installing the trap-panic
    // namespace on frontier.zig does not help; the growth survives it. The bounds
    // below are explicit tests rather than a backstop, so they hold without it.
    const numberOfBytesForTheTestPrograms: u32 = toBytes(toBlocks(24000));
    var numberOfBytesUsed: u32 = 0;

    resizeProgramMemory(@intCast(toBlocks(numberOfBytesForTheTestPrograms)));
    firstDisplayedStep = beginOfProgramMemory;
    currentStep = beginOfProgramMemory;
    currentLocalStepNumber = 1;
    firstDisplayedLocalStepNumber = 0;

    if (comptime dmcp_build) {
        const ppgm_fp = rom.sdb().ppgm_fp;
        if (rom.f_open(ppgm_fp, "testPgms.bin", FA_READ) != FR_OK) {
            markNoTestPrograms(numberOfBytesForTheTestPrograms);
        } else {
            var bytesRead: c_uint = 0;
            _ = rom.f_read(ppgm_fp, &numberOfBytesUsed, @sizeOf(@TypeOf(numberOfBytesUsed)), &bytesRead);
            const header_read = bytesRead == @sizeOf(@TypeOf(numberOfBytesUsed));
            if (!header_read or !testProgramsSizeIsUsable(numberOfBytesUsed, numberOfBytesForTheTestPrograms)) {
                // The size the file claims does not fit the region, or the file is
                // too short to even state one. Take the same path a missing file
                // takes rather than reading a length the region cannot hold.
                _ = rom.f_close(ppgm_fp);
                markNoTestPrograms(numberOfBytesForTheTestPrograms);
            } else {
                _ = rom.f_read(ppgm_fp, beginOfProgramMemory, numberOfBytesUsed, &bytesRead);
                _ = rom.f_close(ppgm_fp);

                if (bytesRead != numberOfBytesUsed) {
                    // A short read leaves the tail of the program area holding
                    // whatever was there before, and scanLabelsAndPrograms() walks
                    // it. Upstream discards this out-parameter; honouring it costs
                    // nothing and cannot change a complete read.
                    markNoTestPrograms(numberOfBytesForTheTestPrograms);
                } else {
                    firstFreeProgramByte = beginOfProgramMemory + (numberOfBytesUsed - 2);
                    freeProgramBytes = @intCast(numberOfBytesForTheTestPrograms - numberOfBytesUsed);
                }
            }
        }
        frontier_manage.scanLabelsAndPrograms();
    } else {
        const testPgmsOpt = fopen("res/testPgms/testPgms.bin", "rb");
        if (testPgmsOpt == null) {
            _ = printf("Cannot open file res/testPgms/testPgms.bin\n");
            markNoTestPrograms(numberOfBytesForTheTestPrograms);
        } else {
            const testPgms = testPgmsOpt.?;
            _ = fread(&numberOfBytesUsed, 1, @sizeOf(@TypeOf(numberOfBytesUsed)), testPgms);
            _ = printf("%u bytes\n", numberOfBytesUsed);
            if (numberOfBytesUsed > numberOfBytesForTheTestPrograms) {
                // Upstream's own check, kept verbatim including the exit: this is
                // the developer build reading a file from the source tree, and a
                // testPgms.bin that outgrew the region is a build mistake to fix
                // rather than an untrusted input to survive.
                _ = printf("Increase allocated memory for programs! File config.c 1st line of function addTestPrograms\n");
                _ = fclose(testPgms);
                exit(0);
            }
            if (!testProgramsSizeIsUsable(numberOfBytesUsed, numberOfBytesForTheTestPrograms)) {
                // Reachable where upstream's check is not: a file too short to
                // state a size leaves numberOfBytesUsed below 2, and the `- 2`
                // below underflows. Refuse as a missing file does.
                _ = fclose(testPgms);
                markNoTestPrograms(numberOfBytesForTheTestPrograms);
            } else {
                _ = fread(beginOfProgramMemory, 1, numberOfBytesUsed, testPgms);
                _ = fclose(testPgms);

                firstFreeProgramByte = beginOfProgramMemory + (numberOfBytesUsed - 2);
                freeProgramBytes = @intCast(numberOfBytesForTheTestPrograms - numberOfBytesUsed);
            }
        }

        _ = printf("freeProgramBytes = %u\n", @as(c_uint, freeProgramBytes));

        frontier_manage.scanLabelsAndPrograms();
        _ = leavePem(); // addTestPrograms discards the answer: it is not the user leaving the editor
        _ = printf("freeProgramBytes = %u\n", @as(c_uint, freeProgramBytes));
    }
}
const FA_READ: u8 = 0x01;
const FRESULT = rom.FRESULT;
const FR_OK: FRESULT = 0;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fread(ptr: *anyopaque, size: usize, nmemb: usize, stream: *anyopaque) usize;
extern fn fclose(stream: *anyopaque) c_int;
extern fn exit(code: c_int) noreturn;
extern fn leavePem() bool;

// ===========================================================================
// fnReset / doFnReset (public) — test-reachable reset machinery.
// ===========================================================================
pub export fn fnReset(confirmation: u16) callconv(.c) void {
    doFnReset(confirmation, doNotLoadAutoSav);
}

pub export fn doFnReset(confirmation: u16, autoSav: bool_t) callconv(.c) void {
    if (confirmation == NOT_CONFIRMED) {
        setConfirmationMode(&fnReset);
    } else {
        var memPtr: ?[*]align(4) u8 = undefined;
        // With both set, a PC drives the calculator: the reset keeps the link.
        const keepRemote = getSystemFlag(FLAG_SERCON) and getSystemFlag(FLAG_T47);

        if (ram == null) {
            ram = mallocArray(u32, RAM_SIZE_IN_BLOCKS);
        }
        // A reset can follow a session whose freed blocks memcheck holds as
        // no-access; the whole pool is ordinary memory again until it is re-formed.
        const pool = std.mem.sliceAsBytes(ram[0..RAM_SIZE_IN_BLOCKS]);
        std.valgrind.memcheck.makeMemUndefined(pool);
        _ = memset(ram, 0, toBytes(RAM_SIZE_IN_BLOCKS));

        // #if !defined(DMCP_BUILD) || !defined(OLD_HW): malloc the pointer-form
        // globalRegister/freeMemoryRegions (host + new_hw firmware).
        if (comptime !globalRegister_is_array) {
            if (globalRegister_ptr.* == null) {
                globalRegister_ptr.* = mallocArray(registerHeader_t, NUMBER_OF_GLOBAL_REGISTERS);
                freeMemoryRegions_ptr.* = mallocArray(freeMemoryRegion_t, MAX_FREE_REGIONS);
            }
        }

        const lastResIdx = LAST_RESERVED_VARIABLE - FIRST_RESERVED_VARIABLE;
        const lastResBlk = (allReservedVariables[lastResIdx].header.descriptor & 0xFFFF) + REAL34_SIZE_IN_BLOCKS;
        const region0Addr = toC47MemPtr(ram + lastResBlk);
        freeRegion0().blockAddress = region0Addr;
        freeRegion0().sizeInBlocks = @intCast(RAM_SIZE_IN_BLOCKS - region0Addr - 1);

        numberOfFreeMemoryRegions = 1;
        // The one free region is no-access to memcheck until the free list hands
        // a block of it out (free_list.zig).
        std.valgrind.memcheck.makeMemNoAccess(pool[toBytes(region0Addr)..][0..toBytes(freeRegion0().sizeInBlocks)]);

        if (comptime !dmcp_build) {
            numberOfAllocatedMemoryRegions = 0;
        }

        if (tmpString == null) {
            if (comptime dmcp_build) {
                tmpString = rom.aux_buf_ptr();
                errorMessage = rom.write_buf_ptr();
            } else {
                tmpString = malloc(TMP_STR_LENGTH);
                errorMessage = malloc(WRITE_BUFFER_LEN);
            }

            aimBuffer = errorMessage + ERROR_MESSAGE_LENGTH;
            nimBufferDisplay = aimBuffer + AIM_BUFFER_LENGTH;
            tamBuffer = nimBufferDisplay + NIM_BUFFER_LENGTH;
            tmpStringLabelOrVariableName = tmpString + 1000;
        }
        _ = memset(tmpString, 0, TMP_STR_LENGTH);
        _ = memset(errorMessage, 0, ERROR_MESSAGE_LENGTH);
        _ = memset(aimBuffer, 0, AIM_BUFFER_LENGTH);
        _ = memset(nimBufferDisplay, 0, NIM_BUFFER_LENGTH);
        _ = memset(tamBuffer, 0, TAM_BUFFER_LENGTH);

        beginOfProgramMemory = std.mem.asBytes(&ram[RAM_SIZE_IN_BLOCKS - 1]);
        currentStep = beginOfProgramMemory;
        firstFreeProgramByte = beginOfProgramMemory + 2;
        firstDisplayedStep = beginOfProgramMemory;
        firstDisplayedLocalStepNumber = 0;
        currentLocalStepNumber = 1;
        currentProgramNumber = 1;
        labelList = null;
        programList = null;
        beginOfProgramMemory[0] = @intCast((ITM_END >> 8) | 0x80);
        beginOfProgramMemory[1] = @intCast(ITM_END & 0xff);
        beginOfProgramMemory[2] = 255;
        beginOfProgramMemory[3] = 255;
        freeProgramBytes = 0;

        frontier_manage.scanLabelsAndPrograms();

        if (glyphNotFound.data == null) {
            glyphNotFound.data = malloc(38);
        }
        _ = frontier_char_string.xcopy(glyphNotFound.data, &msg2[0].str2, 38);

        // Initialization of user key assignments. `sizeof(kbd_std)` measures the
        // conditional expression the macro expands to, i.e. one `calcKey_t *`, so
        // only the first pointer's worth of the layout is copied here; the
        // USER_KRESET path below copies all 37 entries.
        _ = frontier_char_string.xcopy(kbd_usr, kbdStd(), @sizeOf([*c]const calcKey_t));

        // 17 real34 reserved variables: ACC, ULim, LLim, FV, I%/a, NPPER, PPER/a,
        // PMT, PV, i%, UX, LX, CPER/a, UEST, LEST, UY, LY
        {
            var i: usize = VAR_NO_ACC;
            while (i <= VAR_NO_LY) : (i += 1) {
                real34SetZero(reservedReal34(i));
            }
        }

        // Initialize the global registers, including reserved header bits.
        if (comptime globalRegister_is_array) {
            _ = memset(globalRegister_array, 0, @sizeOf(registerHeader_t) * NUMBER_OF_GLOBAL_REGISTERS);
        } else {
            _ = memset(globalRegister_ptr.*, 0, @sizeOf(registerHeader_t) * NUMBER_OF_GLOBAL_REGISTERS);
        }
        {
            var regist: calcRegister_t = FIRST_GLOBAL_REGISTER;
            while (regist <= LAST_GLOBAL_REGISTER) : (regist += 1) {
                setRegisterDataType(regist, dtReal34, amNone);
                memPtr = allocC47Blocks(REAL34_SIZE_IN_BLOCKS);
                setRegisterDataPointer(regist, memPtr.?);
                real34SetZero(std.mem.bytesAsValue(real34_t, memPtr.?[0..@sizeOf(real34_t)]));
            }
        }

        _ = memset(&globalFlags, 0, @sizeOf(@TypeOf(globalFlags)));

        allSubroutineLevels.numberOfSubroutineLevels = 1;
        currentSubroutineLevelData = abi.allocC47BlocksAs(subroutineLevelHeader_t, 3);
        allSubroutineLevels.ptrToSubroutineLevel0Header = toC47MemPtr(currentSubroutineLevelData);
        currentSubroutineLevelData.*.returnProgramNumber = 0;
        currentSubroutineLevelData.*.returnLocalStep = 0;
        currentSubroutineLevelData.*.numberOfLocalRegisters = 0;
        currentSubroutineLevelData.*.numberOfLocalFlags = 0;
        currentSubroutineLevelData.*.subroutineLevel = 0;
        currentSubroutineLevelData.*.ptrToNextLevel = C47_NULL;
        currentSubroutineLevelData.*.ptrToPreviousLevel = C47_NULL;
        currentLocalFlags = null;
        currentLocalRegisters = null;

        numberOfNamedVariables = 0;
        allNamedVariables = null;
        invalidateNamedVariableCache(); // the table is gone: nothing findNamedVariable() remembers describes it any more

        initSimEqMatABX();

        matrixIndex = INVALID_VARIABLE;

        _ = decContextDefault(&ctxtReal34, DEC_INIT_DECQUAD);

        _ = decContextDefault(&ctxtReal4, DEC_INIT_DECSINGLE);
        ctxtReal4.digits = 6;
        ctxtReal4.traps = 0;

        _ = decContextDefault(&ctxtReal39, DEC_INIT_DECQUAD);
        ctxtReal39.digits = 39;
        ctxtReal39.emax = 999999;
        ctxtReal39.emin = -999999;
        ctxtReal39.traps = 0;

        _ = decContextDefault(&ctxtReal51, DEC_INIT_DECQUAD);
        ctxtReal51.digits = 51;
        ctxtReal51.emax = 999999;
        ctxtReal51.emin = -999999;
        ctxtReal51.traps = 0;

        _ = decContextDefault(&ctxtReal75, DEC_INIT_DECQUAD);
        ctxtReal75.digits = 75;
        ctxtReal75.emax = 999999;
        ctxtReal75.emin = -999999;
        ctxtReal75.traps = 0;

        resetOtherConfigurationStuff(true);

        statisticalSumsPointer = null;
        savedStatisticalSumsPointer = null;
        statisticalSumsUpdate = true;
        lrChosen = 0;
        lrChosenUndo = 0;
        lastPlotMode = PLOT_NOTHING;
        plotSelection = 0;
        drawHistogram = 0;
        frontier_real_type.realSetZero(&SAVED_SIGMA_LASTX);
        frontier_real_type.realSetZero(&SAVED_SIGMA_LASTY);
        SAVED_SIGMA_lastAddRem = SIGMA_NONE;

        plotStatMx[0] = 0;
        regStatsXY = INVALID_VARIABLE;
        real34SetZero(&loBinR);
        real34SetZero(&nBins);
        real34SetZero(&hiBinR);
        histElementXorY = -1;

        // x_min/x_max/y_min/y_max are real_t *const; write through the pointers
        // exactly as config.c does (int32ToReal / realSetZero / realCopy(const_1)).
        int32ToReal(-10, x_min);
        int32ToReal(10, x_max);
        frontier_real_type.realSetZero(y_min);
        frontier_real_type.realSetOne(y_max);

        systemFlags0 = 0;
        systemFlags1 = 0;
        clearScreen(202);

        Sett(_Reset);

        configCommon(CFG_DFLT);

        hourGlassIconEnabled = false;
        watchIconEnabled = false;
        serialIOIconEnabled = false;
        printerIconEnabled = false;
        thereIsSomethingToUndo = false;
        pemCursorIsZerothStep = true;
        tam_alpha_set(false);
        fnKeyInCatalog = false;
        shiftF = false;
        shiftG = false;
        lastshiftF = false;
        lastshiftG = false;
        resetHalfSecTicks();
        skippedStackLines = false;
        iterations = false;
        explicitTaylorIterVisibilitySelection = false;
        updateOldConstants = false;
        programRunStop = PGM_STOPPED;

        ctxtReal34.round = DEC_ROUND_HALF_EVEN;

        frontier_font_browser.initFontBrowser();
        currentAsnScr = 1;
        currentFlgScr = NO_SCREEN;
        lastFlgScr = NO_SCREEN;
        currentRegisterBrowserScreen = 9999;

        _ = memset(&softmenuStack, 0, @sizeOf(@TypeOf(softmenuStack)));
        menuPageNumber = 1;

        aimBuffer[0] = 0;
        nimNumberPart = NP_EMPTY;
        lastErrorCode = 0;
        previousErrorCode = 0;

        frontier_bufferize.resetAlphaSelectionBuffer();

        if (calcMode == CM_MIM) {
            matrix_lifecycle.mimFinalize();
        }

        clearScreen(10);
        frontier_calc_mode.calcModeNormal();

        if (comptime !dmcp_build) {
            forceTamAlpha = false;
            deadKey = 0;
        }

        tam_mode_set(0);
        catalog = CATALOG_NONE;
        _ = memset(&lastCatalogPosition, 0, NUMBER_OF_CATALOGS * @sizeOf(i16));
        _ = memset(&retainedPageFirstItem, 0, NUMBER_OF_RETAINED_PAGE_MENUS * @sizeOf(i16));
        lastDenominator = 4;
        temporaryInformation = TI_RESET;

        currentInputVariable = INVALID_VARIABLE;
        currentMvarLabel = INVALID_VARIABLE;
        lastKeyCode = 0;
        entryStatus = 0;
        lastUserMode = false;
        lastItem = 0;

        _ = memset(&userMenuItems, 0, @sizeOf(userMenuItem_t) * 18);
        _ = memset(&userAlphaItems, 0, @sizeOf(userMenuItem_t) * 18);
        userMenus = null;
        numberOfUserMenus = 0;
        currentUserMenu = 0;

        frontier_assign.initUserKeyArgument();

        frontier_programmable_menu.fnClearMenu(NOPARAM);

        frontier_calc_mode.calcModeNormal();
        if (getSystemFlag(FLAG_BASE_HOME)) {
            frontier_softmenus.showSoftmenu(-MNU_HOME);
        }

        showRegis = 9999;
        overrideShowBottomLine = 0;

        frontier_graphs.graph_reset();

        ListXYposition = 0;

        fnClrMod(0);

        displayAIMbufferoffset = 0;
        T_cursorPos = 0;
        yMultiLineEdOffset = 0;
        xMultiLineEdOffset = 0;
        current_cursor_x = 0;
        current_cursor_y = 0;
        lastT_cursorPos = 0;

        keys_management.fnKeysManagement(USER_PRESET);
        keys_management.fnKeysManagement(USER_HRESET);
        keys_management.fnKeysManagement(USER_ARESET);
        keys_management.fnKeysManagement(USER_MRESET);

        if (isR47FAM()) {
            keys_management.fnKeysManagement(ITM_RIBBON_R47);
        } else {
            keys_management.fnKeysManagement(ITM_RIBBON_C47);
        }

        frontier_softmenus.showSoftmenu(-MNU_MyMenu);
        keys_management.fnKeysManagement(USER_KRESET);
        temporaryInformation = TI_NO_INFO;
        screenUpdatingMode = SCRUPD_AUTO;
        frontier_screen.refreshScreen(163);

        // The testSuite always wants the sample programs; elsewhere they load
        // only when the build carries them and the command line asked for them.
        if (comptime is_testsuite_build) {
            addTestPrograms();
        } else if (comptime option_samplepgms) {
            if (loadTestPrograms) {
                addTestPrograms();
            }
        }

        allFormulae = null;
        numberOfFormulae = 0;
        currentFormula = 0;

        currentSolverStatus = 0;
        currentSolverProgram = 0xffff;
        currentDerivProgram = 0xffff;
        currentSolverVariable = INVALID_VARIABLE;
        currentSolverNestingDepth = 0;
        engineNestingDepth = 0;
        plotEngineActive = 0;
        graphAccActive = false;

        graphVariabl1 = 0;

        timerCraAndDeciseconds = 0x80;
        timerValue = 0;
        timerStartTime = TIMER_APP_STOPPED;
        timerTotalTime = 0;

        if (comptime dmcp_build) {
            checkBatteryFw();
        }

        // Populate the registers with test data (cubes/pi digits/primes) only
        // when the host test-data option is on.
        if (loadTestData) {
            const n: usize = indexOfStrings.len;
            var i: usize = 0;
            while (i < n) : (i += 1) {
                if (indexOfStrings[i].itemType == 0) {
                    frontier_addons.fnStrtoX(indexOfStrings[i].itemName);
                } else if (indexOfStrings[i].itemType == 1) {
                    frontier_addons.fnStrInputLongint(indexOfStrings[i].itemName);
                }
                frontier_store.fnStore(indexOfStrings[i].count);
                fnDrop(NOPARAM);
            }
        }

        // Initialize Printer status
        if (comptime ir_printing) {
            printerState_print_on(false);
            printerState_print_blank_line(0);
            printerState_print_mode(PMODE_DEFAULT);
            printerState_printer_model(PRINTER_HP);
            printerState_delay(getLineDelay());
        }

        temporaryInformation = TI_VERSION;

        // Initialize default alpha register (C: alphaRegister = REGISTER_K; varMenu42 = false;)
        alphaRegister = REGISTER_K;
        varMenu42 = false;

        if (comptime dmcp_build) {
            if (autoSav == loadAutoSav) {
                fnLoadAuto();
            }
        }

        frontier_softmenus.showSoftmenuCurrentPart();
        doRefreshSoftMenu = true;
        screenUpdatingMode = SCRUPD_AUTO;
        frontier_screen.refreshScreen(164);

        fnClearFlag(FLAG_USER_u16);
        frontier_radio_button_catalog.fnRefreshState();
        if (keepRemote) {
            setSystemFlag(FLAG_SERCON);
            setSystemFlag(FLAG_T47);
        }
        serialConsoleApply();
    }
}

// ---------------------------------------------------------------------------
// doFnReset support: externs and helpers.
// ---------------------------------------------------------------------------
const NO_SCREEN: u8 = 0;
const PMODE_DEFAULT: c_int = 0;
const PRINTER_HP: c_int = 0;

extern var numberOfAllocatedMemoryRegions: i32;
extern var forceTamAlpha: bool_t;
extern var deadKey: u32;

const tamState_t = abi.TamState;
extern var tam: tamState_t;
fn tam_alpha_set(v: bool_t) void {
    tam.alpha = v;
}
fn tam_mode_set(v: u16) void {
    tam.mode = v;
}

const printerState_t = abi.PrinterState;
extern var printerState: printerState_t;
fn printerState_print_on(v: bool_t) void {
    printerState.print_on = v;
}
fn printerState_print_blank_line(v: u8) void {
    printerState.print_blank_line = v;
}
fn printerState_print_mode(v: abi.CEnum) void {
    printerState.print_mode = v;
}
fn printerState_printer_model(v: abi.CEnum) void {
    printerState.printer_model = v;
}
fn printerState_delay(v: u32) void {
    printerState.delay = @truncate(v);
}

// freeMemoryRegions[0] — array on host/new_hw, pointer-target on old_hw.
fn freeRegion0() *freeMemoryRegion_t {
    if (comptime globalRegister_is_array) {
        const p: [*]freeMemoryRegion_t = freeMemoryRegions_array;
        return &p[0];
    } else {
        return &freeMemoryRegions_ptr.*.?[0];
    }
}

// clearScreen(cnt): lcd_fill_rect(0,0,SCREEN_WIDTH,240,LCD_SET_VALUE); frontier_status_bar.forceSBupdate();
const SCREEN_WIDTH: u32 = 400;
const LCD_SET_VALUE: c_int = 0;
const LcdFillRectFn = *const fn (x: u32, y: u32, dx: u32, dy: u32, val: c_int) callconv(.c) void;
const c_lcd_fill_rect = if (!dmcp_build) @extern(LcdFillRectFn, .{ .name = "lcd_fill_rect" }) else {};
fn lcdFillRect(x: u32, y: u32, dx: u32, dy: u32, val: c_int) void {
    if (comptime dmcp_build) {
        rom.lcd_fill_rect(x, y, dx, dy, val);
    } else {
        c_lcd_fill_rect(x, y, dx, dy, val);
    }
}
fn clearScreen(cnt: u16) void {
    _ = cnt;
    lcdFillRect(0, 0, SCREEN_WIDTH, 240, LCD_SET_VALUE);
    frontier_status_bar.forceSBupdate();
}

// IR_PRINTING getLineDelay() — firmware HAL fn (host-side too, real symbol).
extern fn getLineDelay() u32;

// host: fnLoadAuto only referenced under dmcp_build. checkBattery firmware-only.
extern fn fnLoadAuto() void;

// vbatVIntegrated / nextTimerRefresh / backToDMCP (c47.c globals).
extern var vbatVIntegrated: c_int;
extern var nextTimerRefresh: u32;
extern var backToDMCP: bool_t;
extern fn emptyKeyBuffer() bool_t;
extern fn showHideUsbLowBattery() void;

const MONITOR_VOLTAGE_INTEGRATOR = false;

// ===========================================================================
// The auto-off and battery functions. The main loop runs on every build, so
// dmcpResetAutoOff and the vbat integrator do too, over the HAL's key buffer,
// auto-off and battery entries; checkBattery reads the USB power state, which
// only the calculator has.
// ===========================================================================
const FLAG_RUNTIM_i: i32 = 49168;
const FLAG_USB_i: i32 = 49192;
const FLAG_LOWBAT_c: c_uint = 49173;
const FLAG_USB_c: c_uint = 49192;
const PGM_RUNNING_v: u8 = 1;

comptime {
    @export(&dmcpResetAutoOff_impl, .{ .name = "dmcpResetAutoOff" });
    @export(&updateVbatIntegrated_impl, .{ .name = "updateVbatIntegrated" });
    if (dmcp_build) {
        @export(&checkBattery_impl, .{ .name = "checkBattery" });
    }
}

var loopVar: i16 = 0;
var loop2Var: i16 = 0;

fn dmcpResetAutoOff_impl() callconv(.c) void {
    if (rom.key_empty() == 0 or !emptyKeyBuffer() or ((calcMode == CM_TIMER) and timerStartTime != TIMER_APP_STOPPED) or !getSystemFlag(FLAG_AUTOFF_i) or getSystemFlag(FLAG_RUNTIM_i) or programRunStop == PGM_RUNNING_v or (nextTimerRefresh != 0)) {
        rom.reset_auto_off();
    }
}
const FLAG_AUTOFF_i: i32 = 32798;

extern fn getUptimeMs() u32;
const BAT_MINIMUM: c_int = 2100;

// Vbat sampling schedule: entry n gates sample n as the minimum ms since the previous get_vbat() ADC
// conversion, advancing per sample and saturating on the last entry. An expended battery has a high internal
// impedance, so the load of a starting run pulls the terminal voltage sharply down within seconds while a
// healthy battery barely moves, so the first samples go undelayed to catch that surge for the orderly low
// battery stop in items.c before an uncontrolled crash, then once the battery proves not to be in extreme
// flatness the spacing extends to a steady 2.5s cadence, keeping the per-dispatch ADC cost off healthy
// batteries. A top-level program run start (runProgram()) and the USB->battery changeover (checkBattery())
// restart the schedule.
const vbatSampleDelay = [_]u16{ 0, 0, 0, 50, 50, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 1000, 2500 };
var vbatScheduleIdx: u8 = 0;
var vbatSampledAt: u32 = 0; // 0 = never sampled
var vbatSample: c_int = 3100;

pub export fn resetVbatSampleSchedule() callconv(.c) void {
    vbatScheduleIdx = 0;
}

fn updateVbatIntegrated_impl(minutePulse: bool_t) callconv(.c) c_int {
    // The minute pulse always converts, keeping the integrator creep cadence; every other caller follows
    // vbatSampleDelay. Vbat is measured on USB power too, so BATT? and the integrator stay live while
    // plugged; checkBattery() and the items.c stop both skip USB power, so USB never trips LOWBAT.
    const now: u32 = getUptimeMs();
    if (!minutePulse and vbatSampledAt != 0 and (now -% vbatSampledAt) < vbatSampleDelay[vbatScheduleIdx]) {
        return vbatSample;
    }
    if (vbatScheduleIdx < vbatSampleDelay.len - 1) {
        vbatScheduleIdx += 1;
    }
    vbatSampledAt = now;

    const tmpVbat = rom.get_vbat();
    vbatSample = tmpVbat;
    const r = vbat_integrator.integrate(vbatVIntegrated, tmpVbat, minutePulse);
    vbatVIntegrated = r.integrated;
    if (r.reset_loop) {
        loopVar = 0;
    }
    return tmpVbat;
}

fn checkBattery_impl() callconv(.c) void {
    if (rom.usb_powered() == 1) {
        if (!getSystemFlag(FLAG_USB_i)) {
            setSystemFlag(FLAG_USB_c);
            clearSystemFlag(FLAG_LOWBAT_c);
            showHideUsbLowBattery();
            serialConsoleCableIn();
        }
    } else {
        if (getSystemFlag(FLAG_USB_i)) {
            clearSystemFlag(FLAG_USB_c);
            showHideUsbLowBattery();
            resetVbatSampleSchedule(); // the change over to battery is a fresh load step; resample undelayed
        }

        const tmpVbat = updateVbatIntegrated_impl(false);

        if (tmpVbat < BAT_MINIMUM or vbatVIntegrated < BAT_MINIMUM) {
            if (!getSystemFlag(FLAG_LOWBAT_i)) {
                setSystemFlag(FLAG_LOWBAT_c);
                showHideUsbLowBattery();
            }
            setStatPgmEnd();
        } else if (tmpVbat < 2500 or vbatVIntegrated < 2500) {
            if (!getSystemFlag(FLAG_LOWBAT_i)) {
                setSystemFlag(FLAG_LOWBAT_c);
                showHideUsbLowBattery();
            }
        } else {
            if (getSystemFlag(FLAG_LOWBAT_i)) {
                clearSystemFlag(FLAG_LOWBAT_c);
                showHideUsbLowBattery();
            }
        }
    }
}
const FLAG_LOWBAT_i: i32 = 49173;

// firmware-internal call from doFnReset.
fn checkBatteryFw() void {
    if (comptime dmcp_build) checkBattery_impl();
}

// ===========================================================================
// backToSystem / runDMCPmenu / activateUSBdisk (public)
// ===========================================================================
pub export fn backToSystem(confirmation: u16) callconv(.c) void {
    if (confirmation == NOT_CONFIRMED) {
        setConfirmationMode(&backToSystem);
    } else {
        cancelFilename = true;
        backToDMCP = true;
    }
}

pub export fn runDMCPmenu(confirmation: u16) callconv(.c) void {
    // Whole body is DMCP_BUILD-only; on host it is an empty function.
    if (comptime dmcp_build) {
        if (confirmation == NOT_CONFIRMED) {
            setConfirmationMode(&runDMCPmenu);
        } else {
            cancelFilename = true;
            _ = rom.run_menu_item_sys(MI_DMCP_MENU);

            // Sync TDM24 flag with DMCP clk24
            if (rom.is_flag_clk24()) {
                setSystemFlag(FLAG_TDM24);
            } else {
                clearSystemFlag(FLAG_TDM24);
            }

            // Sync DMY/YMD/MDY flag with DMCP dmy
            clearSystemFlag(FLAG_DMY);
            clearSystemFlag(FLAG_MDY);
            clearSystemFlag(FLAG_YMD);
            switch (rom.get_flag_dmy()) {
                SYS_MDY => setSystemFlag(FLAG_MDY),
                SYS_DMY => setSystemFlag(FLAG_DMY),
                SYS_YMD => setSystemFlag(FLAG_YMD),
                else => setSystemFlag(FLAG_YMD),
            }

            clearScreen(200);
            screenUpdatingMode = SCRUPD_AUTO;
            serialConsoleReadDmcp();
        }
    }
}
const MI_DMCP_MENU: u8 = 216;

// DMCP date format (defines.h)
const SYS_MDY: c_int = 0;
const SYS_DMY: c_int = 1;
const SYS_YMD: c_int = 2;

pub export fn activateUSBdisk(confirmation: u16) callconv(.c) void {
    if (comptime dmcp_build) {
        if (confirmation == NOT_CONFIRMED) {
            setConfirmationMode(&activateUSBdisk);
        } else {
            cancelFilename = true;
            _ = rom.run_menu_item_sys(MI_MSC);
            clearScreen(201);
            screenUpdatingMode = SCRUPD_AUTO;
        }
    }
}
const MI_MSC: u8 = 196;
