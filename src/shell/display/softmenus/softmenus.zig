// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/softmenus.c: the master softmenu table (softmenu[],
// row-for-row with the C), the mutable dynamicSoftmenu[], the per-menu
// int16 softkey arrays (menu_X[]), and the softmenu rendering / stack / dynamic
// menu machinery (showSoftmenuCurrentPart, showKey, changeSoftKey, pushSoftmenu,
// popSoftmenu, showSoftmenu, fnOpenMenu, findMenu, initVariableSoftmenu, ...).
//
// THE softmenu[] TABLE holds pointers (softkeyItem -> menu_X[]); it is therefore
// emitted into code_data_section (__DATA_CONST on macOS) so dyld can rebase it
// without faulting in read-only __TEXT. The pure-integer menu_X[] arrays go in
// code_section. dynamicSoftmenu[] is mutable (the renderer fills .menuContent /
// .numItems at runtime) so it is a `pub export var`.
//
// PER-TARGET TABLE GATES: softmenus.c gates several menu_X[] entries on compile
// macros. They map to frontier build options:
//   CALCMODEL == USER_R47   <=> built_for_r47 (menu_HOME/EE/ASN_N/KEYS/DRG/XXFCNS/VECT)
//   OPTION_VECTOR           <=> option_vector (menu_VECT's VF5 slot)
//   OPTION_DRG_CFG          <=> option_drg_cfg (menu_DRG's softmenu[] row, menu_KEYS' DRC_M slot)
//   OPTION_XFN_1000         <=> option_xfn_1000 (menu_XFN, menu_KEYSETS' softmenu[] row)
//   PC_BUILD                <=> !dmcp_build   (menu_PRINT's PAT slot)
//   !OPTION_DISTRIBUTIONS   <=> strip_15      (menu_PROB's DDMENU; DMCP pkg 4)
//   !OPTION_HP35            <=> strip_21_hp35 (menu_Dev slot 0, ITM_SetHP35)
// OPTION_DEVPROFILES is defined for every target z47 builds, so menu_Dev always
// takes the profile-shortcut arm and only its OPTION_HP35 slot varies.
// OPTION_SERCON is defined for every target z47 builds too, so menu_USB, its
// softmenu[] row and menu_IO's USB_M slot take the option's arm alone.
// INLINE_TEST is #undef'd unconditionally upstream, so its table/render branches
// take the !INLINE_TEST path.
//
// fnDynamicMenu itself is owned by src/frontier.zig. This module provides two
// cross-owner helpers (z47_frontier_dynamic_menu_softmenu_id / _item) that read its inputs,
// softmenuStack[0].softmenuId and dynamicMenuItem.
//
// lcd_fill_rect and bitblt24 (behind setBlackPixel/setWhitePixel) are DMCP ROM
// function-table entries on firmware and real host symbols otherwise. Mirrors the
// status-bar owner.
//
// Dead code skipped: VERBOSE_LEVEL == -1 diag blocks, PC_BUILD printf/jm_show_*
// telltale (host-only, kept under !dmcp_build where they have observable effect
// like fnDumpMenus/fnMenuDump), /* */-commented bodies. EXTRA_INFO_ON_CALC_ERROR
// hints use the extra_info build option.

const std = @import("std");
const softmenu_math = @import("softmenu_math.zig"); // std-only small integer-math helpers
const builtin = @import("builtin");
const frontier_display = @import("../display.zig");
const frontier_build_options = @import("frontier_build_options");
const dmcp_build: bool = frontier_build_options.dmcp_build;
// CALCMODEL: the model the image is built for, which every target passes; the
// board does not imply it (the C47 firmware is a DMCP build, the R47 sim is not).
const built_for_r47: bool = frontier_build_options.calcmodel == USER_R47;
const old_hw: bool = frontier_build_options.old_hw;
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const ir_printing: bool = frontier_build_options.ir_printing;
const option_vector: bool = frontier_build_options.option_vector;
const option_elec: bool = frontier_build_options.option_elec;
// OPTION_DRG_CFG: the DRG menu, and its key on menu_KEYS.
const option_drg_cfg: bool = frontier_build_options.option_drg_cfg;
const strip_15: bool = frontier_build_options.strip_15;
const strip_21_hp35: bool = frontier_build_options.strip_21_hp35;
const strip_16: bool = frontier_build_options.strip_16;
const strip_17: bool = frontier_build_options.strip_17;
const strip_17b: bool = frontier_build_options.strip_17b;
const strip_17c: bool = frontier_build_options.strip_17c;
// The per-distribution gates savedspace strikes out by: one OPTION_DIST_* per
// distribution file, defined by the group option that carries it.
const option_dist_norml: bool = frontier_build_options.option_dist_norml;
const option_dist_t: bool = frontier_build_options.option_dist_t;
const option_dist_logis: bool = frontier_build_options.option_dist_logis;
const option_dist_cauch: bool = frontier_build_options.option_dist_cauch;
const option_dist_weibl: bool = frontier_build_options.option_dist_weibl;
const option_dist_expon: bool = frontier_build_options.option_dist_expon;
const option_dist_chi2: bool = frontier_build_options.option_dist_chi2;
const option_dist_binom: bool = frontier_build_options.option_dist_binom;
const option_dist_prto: bool = frontier_build_options.option_dist_prto;
const option_dist_gev: bool = frontier_build_options.option_dist_gev;
const option_dist_unfm: bool = frontier_build_options.option_dist_unfm;
const strip_ortho: bool = frontier_build_options.strip_ortho;
const strip_bessel: bool = frontier_build_options.strip_bessel;
const strip_elliptic: bool = frontier_build_options.strip_elliptic;
// OPTION_XFN_1000 is #undef'd for the flash-limited DMCP TWO_FILE packages;
// host and DMCP5 keep it. OPTION_TVM_AMORT and OPTION_SLVP_POLY (SLVP polynomial
// roots) are set per DM42 package; DMCP5 and host keep both. defines.h's
// `#if !defined(OPTION_EIGEN) #undef OPTION_SLVP_POLY` adds nothing on top,
// because every package block that drops EIGEN drops SLVP as well.
const option_xfn_1000: bool = frontier_build_options.option_xfn_1000;
const option_tvm_amort: bool = frontier_build_options.option_tvm_amort;
const option_slvp_poly: bool = frontier_build_options.option_slvp_poly;
// OPTION_ALGDEP blanks x->POLY and V->SUM=0 on the packages without the option, so
// POLY renders with those keys empty; the menu itself stays, it carries SLVQ SLVC.
// savedspace() strikes the two items out on the same builds. #undef'd in the
// block common to DM42 packages 1-4; DMCP5 and host keep it.
const option_algdep: bool = frontier_build_options.option_algdep;
const option_unit_algebra: bool = frontier_build_options.option_unit_algebra;
// OPTION_EIGEN blanks EIGVEC, EIGVAL, M.QR and MSQRT; LU stays. It is set per
// DM42 package.
const option_eigen: bool = frontier_build_options.option_eigen;

const code_section = abi.codeSection(dmcp_build and old_hw);

const code_data_section = abi.codeDataSection(dmcp_build and old_hw);

const rom = @import("dmcp_rom");

// ---------------------------------------------------------------------------
// Types (C-ABI layouts aliased from abi; local-only helpers are plain structs).
// ---------------------------------------------------------------------------
const bool_t = u8;
const calcRegister_t = i16;
const dataType_t = u32;
const videoMode_t = c_int;
const font_t = abi.Font;

const softmenu_t = abi.Softmenu;
const dynamicSoftmenu_t = abi.DynamicSoftmenu;
const softmenuStack_t = abi.SoftmenuStack;

const item_t = abi.Item;

const userMenuItem_t = abi.UserMenuItem;
const userMenu_t = abi.UserMenu;

// labelList entries: only fields softmenus.c reads (step, instructionPointer,
// labelPointer). Layout mirrors src/c47 label.h labelList_t.
const labelList_t = abi.LabelList;

// registerHeader_t: 32-bit union; notUsed is bits 30..31 (after
// pointerToRegisterData:16, dataType:4, tag:9, readOnly:1).
const registerHeader_t = abi.RegisterHeader;

// real_t for placeSubscript / changeSoftKey local math.
const DECNUMUNITS = 25;
const abi = @import("abi"); // shared ABI bindings
const label_truncate = @import("../../../core/text/label_truncate.zig"); // std-only label arrow truncation
const str_concat = @import("../../../core/text/str_concat.zig"); // std-only scratch string concat
const frontier_addons = @import("../../extensions/addons.zig");
const frontier_assign = @import("../../input/assign.zig");
const frontier_calc_mode = @import("../../calc_mode.zig");
const frontier_char_string = @import("../text/char_string.zig");
const frontier_conversion_units = @import("../../convert/conversion_units.zig");
const frontier_conversion_pairs = @import("../../convert/conversion_pairs.zig");
const frontier_date_time = @import("../../convert/date_time.zig");
const frontier_debug = @import("../../debug.zig");
const frontier_error = @import("../../error.zig");
const frontier_items = @import("../items/items.zig");
const frontier_manage = @import("../../program/manage.zig");
const frontier_next_step = @import("../../program/next_step.zig");
const frontier_plotstat = @import("../../plot/plotstat.zig");
const frontier_radio_button_catalog = @import("../../extensions/radio_button_catalog.zig");
const frontier_real_type = @import("../../real_type.zig");
const frontier_register_value_conversions = @import("../../register_value_conversions.zig");
const frontier_screen = @import("../screen.zig");
const frontier_sort = @import("../sort.zig");
const real_t = abi.Real;
const real34_t = abi.Real34;

// ---------------------------------------------------------------------------
// Numeric constants (probe-resolved from c47.h; identical sim/dmcp).
// ---------------------------------------------------------------------------
const NUMBER_OF_DYNAMIC_SOFTMENUS: i16 = 22;
const SOFTMENU_STACK_SIZE: usize = 8;
const SOFTMENU_HEIGHT: i16 = 23;
const SCREEN_WIDTH: i16 = 400;
const SCREEN_HEIGHT: i16 = 240;
const TMP_STR_LENGTH: usize = 2560;
// Names a dynamic menu can stage in tmpString, which lays each one out in a fixed 15-byte slot.
const MAX_DYNMENU_SLOTS: usize = TMP_STR_LENGTH / 15;
const AIM_BUFFER_LENGTH: usize = 1024;
const LCD_SET_VALUE: c_int = 0;
const LCD_EMPTY_VALUE: c_int = 255;

// Probe-resolved enum/macro constants from c47.h (identical across sim/dmcp).
const AC_LOWER = 1;
const AC_UPPER = 0;
const AIM_REGISTER_LINE = 100;
const CATALOG_AINT = 5;
const CATALOG_NONE = 0;
const NUMBER_OF_RETAINED_PAGE_MENUS = 2; // defines.h
const CAT_CNST = 48;
const CAT_MENU = 32;
const CAT_MNUH = 176;
const CAT_STATUS = 240;
const CB_FALSE = 2;
const CB_TRUE = 3;
const CMP_BINARY = 0;
const CMP_CLEANED_STRING_ONLY = 1;
const CMP_EXTENSIVE = 2;
const CMP_NAME = 3;
const CM_AIM = 1;
const CM_ASN_BROWSER = 17;
const CM_ASSIGN = 4;
const CM_BUG_ON_SCREEN = 10;
const CM_EIM = 13;
const CM_FLAG_BROWSER = 6;
const CM_FONT_BROWSER = 7;
const CM_NIM = 2;
const CM_NORMAL = 0;
const CM_PEM = 3;
const CM_PLOT_STAT = 8;
const CM_GRAPH = 15;
const CM_REGISTER_BROWSER = 5;
const DF_UN = 5;
const EQUATION_AIM_BUFFER = 65535;
const EQUATION_NO_CURSOR = 65535;
const EQUATION_PARSER_MVAR = 0;
const ERROR_EQUATION_TOO_COMPLEX = 46;
const ERROR_NONE = 0;
const ERROR_OUT_OF_RANGE = 8;
const ERROR_RAM_FULL = 11;
const ERROR_UNDEF_MENU = 59;
const ERROR_VARIABLE_NOT_SELECTED = 57;
const ERR_REGISTER_LINE = 102;
const FIRST_LABEL = 2200;
// defines.h: RESERVED_VARIABLE_ACC. Was 2026, which is
// where the five RESERVED_VARIABLE_SPARE placeholders start.
const FIRST_NAMED_RESERVED_VARIABLE = 2031;
const FIRST_LETTERED_REGISTER = 100;
const FIRST_NAMED_VARIABLE = 256;
const FIRST_RESERVED_VARIABLE = 2000;
const FLAG_2TO10 = 32829;
const FLAG_ALPHA = 32782;
const FLAG_ASLIFT = 49187;
const FLAG_BASE_HOME = 32862;
const FLAG_BASE_MYM = 32860;
const FLAG_G_DOUBLETAP = 32861;
const FLAG_HPCONV = 32834;
const FLAG_IGN1ER = 32804;
const FLAG_US = 32853;
const FLAG_VMDISP = 49191;
const INVALID_MENU = 3616; // items.h: LAST_ITEM
const INVALID_VARIABLE = 2199;
const ITM_10X_XFN = 2570;
const ITM_1ONX_XFN = 2562;
const ITM_AMORT_P1 = 2716;
const ITM_AMORT_P2 = 2717;
const ITM_ASSIGN = 1411;
const ITM_BINOM = 1209;
const ITM_BINOMM1 = 1211;
const ITM_BINOMP = 1208;
const ITM_BINOMU = 1210;
const ITM_CAUCH = 1214;
const ITM_CAUCHM1 = 1216;
const ITM_CAUCHP = 1213;
const ITM_CAUCHU = 1215;
const ITM_CFG = 1941;
const ITM_CHS_XFN = 2580;
const ITM_CROSS = 855;
const ITM_DELITM = 1455;
const ITM_DENMAX2 = 2551;
const ITM_DISUNIFORMI = 2609;
const ITM_DISUNIFORML = 2607;
const ITM_DISUNIFORMP = 2606;
const ITM_DISUNIFORMU = 2608;
const ITM_DOT = 849;
const ITM_DRAW = 2372;
const ITM_DRAW_LU = 2373;
const ITM_DREAL = 1899;
const ITM_DSP = 1573;
const ITM_DSPCYCLE = 1864;
const ITM_EE_A2S = 1814;
const ITM_EE_D2Y = 1812;
const ITM_EE_EXP_TH = 1816;
const ITM_EE_RCL_I = 1822;
const ITM_EE_RCL_V = 1820;
const ITM_EE_RCL_Z = 1818;
const ITM_EE_S2A = 1815;
const ITM_EE_STO_I = 1821;
const ITM_EE_STO_IR = 1824;
const ITM_EE_STO_V = 1819;
const ITM_EE_STO_V_I = 1823;
const ITM_EE_STO_V_Z = 1825;
const ITM_EE_STO_Z = 1817;
const ITM_EE_X2BAL = 1826;
const ITM_EE_Y2D = 1813;
const ITM_ELLIPSE = 2395;
const ITM_EQ_NEW = 1465;
const ITM_EULPHI = 2386;
const ITM_EXPON = 1219;
const ITM_EXPONM1 = 1221;
const ITM_EXPONP = 1218;
const ITM_EXPONU = 1220;
const ITM_EXP_XFN = 2569;
const ITM_FACTORS = 1477;
const ITM_FM1P = 1226;
const ITM_FPX = 1223;
const ITM_FUX = 1225;
const ITM_FX = 1224;
const ITM_GAP_L = 2159;
const ITM_GAP_R = 2161;
const ITM_GAP_RX = 2160;
const ITM_GEOM = 1229;
const ITM_GEOMM1 = 1231;
const ITM_GEOMP = 1228;
const ITM_GEOMU = 1230;
const ITM_GEV = 1283;
const ITM_GEVM1 = 1285;
const ITM_GEVP = 1282;
const ITM_GEVU = 1284;
const ITM_GRP1_L = 2157;
const ITM_GRP1_L_OF = 2156;
const ITM_GRP_L = 2155;
const ITM_GRP_HEX = 2152;
const ITM_GRP_BIN = 2153;
const ITM_RM_HALF_EVEN = 1317;
const ITM_ROUNDMM = 1324;
const ITM_DRM = 1335;
const ITM_SET_42ALPHA = 1332;
const ITM_SET_42ALPHAX = 1327;
const ITM_GRP_R = 2158;
const ITM_HN = 1483;
const ITM_HNP = 1484;
const ITM_HPLOT = 1792;
const ITM_HYPER = 1234;
const ITM_HYPERM1 = 1236;
const ITM_HYPERP = 1233;
const ITM_HYPERU = 1235;
const ITM_IMINUS = 1491;
const ITM_IPLUS = 1490;
const ITM_JMINUS = 1494;
const ITM_JPLUS = 1493;
const ITM_JYX = 1492;
const ITM_LGNRM = 1239;
const ITM_LGNRMM1 = 1241;
const ITM_LGNRMP = 1238;
const ITM_LGNRMU = 1240;
const ITM_LN_XFN = 2567;
const ITM_LOGIS = 1244;
const ITM_LOGISM1 = 1246;
const ITM_LOGISP = 1243;
const ITM_LOGISU = 1245;
const ITM_LOG_XFN = 2568;
const ITM_MENU = 1520;
const ITM_MODANG_XFN = 2578;
const ITM_MOD_XFN = 2577;
const ITM_MVAR = 1524;
const ITM_REM = 1554;
const ITM_MZOOMY = 2034;
const ITM_M_EDI = 1529;
const ITM_M_EDIN = 1530;
const ITM_NBIN = 1249;
const ITM_NBINM1 = 1251;
const ITM_NBINP = 1248;
const ITM_NBINU = 1250;
const ITM_NEXTP = 107;
const ITM_NOP = 1542;
const ITM_NORML = 1254;
const ITM_NORMLM1 = 1256;
const ITM_NORMLP = 1253;
const ITM_NORMLU = 1255;
const ITM_NULL = 0;
const ITM_PARETO2L = 1292;
const ITM_PARETO2M1 = 1294;
const ITM_PARETO2P = 1291;
const ITM_PARETO2U = 1293;
const ITM_PARETOL = 1288;
const ITM_PARETOM1 = 1290;
const ITM_PARETOP = 1287;
const ITM_PARETOU = 1289;
const ITM_PFACTORSMULT = 2385;
const ITM_PLOT_ASSESS = 1759;
const ITM_PLOT_CENTRL = 1756;
const ITM_PLOT_SCATR = 1549;
const ITM_PLOT_STAT = 2040;
const ITM_POISS = 1259;
const ITM_POISSM1 = 1261;
const ITM_POISSP = 1258;
const ITM_POISSU = 1260;
const ITM_POWER_XFN = 2571;
const ITM_PRIME = 33;
const ITM_PRINTERHP = 2683;
const ITM_PRINTERMARTEL = 2684;
const ITM_PRINTEROTHER = 2685;
const ITM_PZOOMY = 2035;
const ITM_RCLCFG = 1561;
const ITM_RDP_XFN = 2556;
const ITM_RSD_XFN = 2557;
const ITM_SCR = 2191;
const ITM_SETSIG2 = 2197;
const ITM_SIGMA0 = 2409;
const ITM_SIGMA1 = 2410;
const ITM_SIM_EQ = 1602;
const ITM_SQRT_XFN = 2572;
const ITM_SQR_XFN = 2583;
const ITM_STDNORML = 1279;
const ITM_STDNORMLM1 = 1281;
const ITM_STDNORMLP = 1278;
const ITM_STDNORMLU = 1280;
const ITM_STO = 44;
const ITM_STOCFG = 1611;
const ITM_STOP = 70;
const ITM_STORCL_FV = 2643;
const ITM_STORCL_NPPER = 2640;
const ITM_STORCL_PMT = 2644;
const ITM_STORCL_PV = 2642;
const ITM_TIMER = 1622;
const ITM_TIMER_RESET = 1778;
const ITM_TIMER_R_L = 1785;
const ITM_TIMER_R_S = 1786;
const ITM_TIMER_R_T = 1784;
const ITM_TIMER_SIGMA_L = 1783;
const ITM_TIMER_SIGMA_T = 1782;
const ITM_TM1P = 1266;
const ITM_TO_XFN = 2579;
const ITM_TPX = 1263;
const ITM_TUX = 1265;
const ITM_TX = 1264;
const ITM_UNIFORMI = 2604;
const ITM_UNIFORML = 2602;
const ITM_UNIFORMP = 2601;
const ITM_UNIFORMU = 2603;
const ITM_UNIT = 1867;
const ITM_V001 = 2481;
const ITM_V01 = 2491;
const ITM_V010 = 2480;
const ITM_V10 = 2490;
const ITM_V100 = 2479;
const ITM_WEIBL = 1269;
const ITM_WEIBLM1 = 1271;
const ITM_WEIBLP = 1268;
const ITM_WEIBLU = 1270;
const ITM_XTHROOT_XFN = 2584;
const ITM_YYX = 1665;
const ITM_YY_DFLT = 2550;
const LAST_ITEM = 3616;
const MB_FALSE = 4;
const MB_TRUE = 5;
const MNU_1STDERIV = 2997;
const MNU_2NDDERIV = 2998;
const MNU_ADV = 3000;
const MNU_ALLVARS = 3002;
const MNU_ALPHA = 3003;
const MNU_ALPHAINTL = 3007;
const MNU_ALPHAMATH = 3009;
const MNU_ALPHAMISC = 3010;
const MNU_ALPHA_OMEGA = 3004;
const MNU_AMORT = 3011;
const MNU_ANGLES = 3013;
const MNU_ASN_N = 3014;
const MNU_BINOM = 2974;
const MNU_CATALOG = 3022;
const MNU_CAUCH = 2975;
const MNU_CHARS = 3023;
const MNU_CHI2 = 2976;
const MNU_CONFIGS = 3026;
const MNU_CONST = 3027;
const MNU_CONVA = 3033;
const MNU_CONVANG = 3034;
const MNU_CONVCHEF = 3035;
const MNU_CONVE = 3036;
const MNU_CONVFP = 3037;
const MNU_CONVHUM = 3038;
const MNU_CONVM = 3039;
const MNU_CONVP = 3040;
const MNU_CONVS = 3041;
const MNU_CONVTEMP = 3042;
const MNU_CONVV = 3043;
const MNU_EEXPFX = 3153;
const MNU_CONVX = 3044;
const MNU_CONVYMMV = 3045;
const MNU_CPXS = 3047;
const MNU_DATES = 3048;
const MNU_DISP = 3051;
const MNU_DISTR = 2977;
const MNU_DISUNIFORM = 2978;
const MNU_DYNAMIC = 3052;
const MNU_EIMCATALOG = 3054;
const MNU_ELLIPT = 3055;
const MNU_EQN = 3057;
const MNU_EQ_EDIT = 3056;
const MNU_EXPON = 2979;
const MNU_F = 2980;
const MNU_FCNS = 3059;
const MNU_FCNS_EIM = 3060;
const MNU_GEOM = 2981;
const MNU_GEV = 2982;
const MNU_GRAPHS = 3068;
const MNU_HOME = 3070;
const MNU_HPLOT = 3071;
const MNU_HYPER = 2983;
const MNU_INL_TST = 3073;
const MNU_IO = 3075;
const MNU_LINTS = 3077;
const MNU_LOGIS = 2984;
const MNU_MATRS = 3080;
const MNU_MENU = 3082;
const MNU_MENUS = 3083;
const MNU_USRMENU = 3146;
const MNU_USRMENUS = 3147;
const MNU_MISC = 3084;
const MNU_MODE = 3085;
const MNU_MVAR = 3088;
const MNU_NORML = 2985;
const MNU_NUMBRS = 3091;
const MNU_ORTHOG = 3093;
const MNU_PARETO = 2986;
const MNU_PFN = 3095;
const MNU_PLOT_FUNC = 3100;
const MNU_PLOT_STAT = 3102;
const MNU_POISS = 2987;
const MNU_PREF = 3104;
const MNU_PRINTER = 3107;
const MNU_PROG = 3109;
const MNU_PROGS = 3110;
const MNU_REALS = 3111;
const MNU_SHOW = 3119;
const MNU_SINTS = 3121;
const MNU_STDNORML = 2988;
const MNU_STRINGS = 3126;
const MNU_SYSFL = 3128;
const MNU_T = 2989;
const MNU_TAMFLAG = 2948;
const MNU_TIMERF = 3130;
const MNU_TIMES = 3131;
const MNU_TVM = 3136;
const MNU_UNIFORM = 2990;
const MNU_UNITCONV = 3137;
const MNU_VAR = 3138;
const MNU_WEIBL = 2991;
const MNU_XXFCNS = 3143;
const NC_NORMAL = 0;
const NC_SUBSCRIPT = 1;
const NC_SUPERSCRIPT = 2;
const NIM_REGISTER_LINE = 100;
const NOPARAM = 9876;
const LAST_NAMED_VARIABLE = 1999;
const NOVAL = -126;
const NUMBER_OF_RESERVED_VARIABLES = 48;
const PRINTER_HP = 0;
const PRINTER_MARTEL = 1;
const PRINTER_OTHER = 2;
const RB_FALSE = 0;
const RB_TRUE = 1;
const REGISTER_I = 109;
const REGISTER_J = 110;
const REGISTER_W = 125;
const REGISTER_X = 100;
const SCRUPD_AUTO = 0;
const SCRUPD_MANUAL_MENU = 4;
const SCRUPD_SKIP_MENU_ONE_TIME = 64;
const SCRUPD_SKIP_STATUSBAR_ONE_TIME = 16;
const SFL_DREAL = 2261;
const SOLVER_STATUS_EQUATION_1ST_DERIVATIVE = 8;
const SOLVER_STATUS_EQUATION_2ND_DERIVATIVE = 12;
const SOLVER_STATUS_EQUATION_GRAPHER = 8192;
const SOLVER_STATUS_EQUATION_INTEGRATE = 4;
const SOLVER_STATUS_EQUATION_MODE = 8204;
const SOLVER_STATUS_EQUATION_SOLVER = 0;
const SOLVER_STATUS_INTERACTIVE = 2;
const SOLVER_STATUS_USES_FORMULA = 256;
const STRING_LABEL_VARIABLE = 253;
const TM_KEY = 10012;
const VAR_ACC = 1192;
const VAR_FV = 1195;
const VAR_LEST = 2546;
const VAR_LLIM = 1194;
const VAR_LX = 1206;
const VAR_LY = 2548;
const VAR_NPPER = 1197;
const VAR_PMT = 1199;
const VAR_PV = 1200;
const VAR_UEST = 2545;
const VAR_ULIM = 1193;
const VAR_UX = 1205;
const VAR_UY = 2547;
const YY_MASK_OFF = 32768;
const YY_MASK_TRACKING = 16384;
const amNone = 5;
const dtComplex34 = 2;
const dtComplex34Matrix = 7;
const dtConfig = 9;
const dtDate = 4;
const dtLongInteger = 0;
const dtNumbers = 15;
const dtReal34 = 1;
const dtReal34Matrix = 6;
const dtShortInteger = 8;
const dtString = 5;
const dtTime = 3;
const stdNoEnlarge = 0;
const vmNormal = 0;
const vmReverse = 1;

// String-literal macros (byte-faithful).
const NOTEXT: [*:0]const u8 = "";

// Supplemental constants (lowercase-bearing names + a few items/STD bytes).
const ITM_RESERVE2 = 1947;
const ITM_op_a = 1828;
const ITM_op_a2 = 1829;
const ITM_op_j = 1830;
const ITM_op_j_SIGN = 2165;
const ITM_op_j_pol = 1795;
const MNU_ALPHAintl = 3008;
const MNU_Grapher = 3067;
const MNU_MyAlpha = 3089;
const MNU_Sf = 3116;
const MNU_Sf_TOOL = 3117;
const MNU_Sfdx = 3118;
const MNU_Solver = 3122;
const MNU_Solver_TOOL = 3123;
const MNU_alpha_omega = 3005;

// STD_* glyph byte strings (fonts.h), byte-faithful (probe-resolved).
const STD_0: [*:0]const u8 = "\x30";
const STD_9: [*:0]const u8 = "\x39";
const STD_BOX: [*:0]const u8 = "\xa5\xa2";
const STD_CR: [*:0]const u8 = "\xa1\xb5";
const STD_GAUSS_WHITE_L: [*:0]const u8 = "\xa4\x32";
const STD_GAUSS_WHITE_R: [*:0]const u8 = "\xa4\x31";
const STD_LEFT_ARROW: [*:0]const u8 = "\xa1\x90";
const STD_RIGHT_ARROW: [*:0]const u8 = "\xa1\x92";
const STD_RIGHT_SHORT_ARROW: [*:0]const u8 = "\xa1\xc0";
const STD_SIGMA: [*:0]const u8 = "\x83\xa3";
const STD_SPACE_3_PER_EM: [*:0]const u8 = "\xa0\x04";

extern var roundingMode: u8;
extern var displayRoundingMode: u8;
const STD_SPACE_4_PER_EM: [*:0]const u8 = "\xa0\x05";
const STD_SPACE_6_PER_EM: [*:0]const u8 = "\xa0\x06";
const STD_SUB_0: [*:0]const u8 = "\xa0\x80";
const STD_SUB_B: [*:0]const u8 = "\xa4\xd1";
const STD_SUB_S: [*:0]const u8 = "\xa4\xe2";
const STD_SUB_U: [*:0]const u8 = "\xa4\xe4";
const STD_SUB_X: [*:0]const u8 = "\xa4\xe7";
const STD_SUB_a: [*:0]const u8 = "\xa4\x9c";
const STD_SUB_b: [*:0]const u8 = "\xa4\x9d";
const STD_SUB_f: [*:0]const u8 = "\xa4\xa1";
const STD_SUB_i: [*:0]const u8 = "\xa4\xa4";
const STD_SUB_m: [*:0]const u8 = "\xa4\xa8";
const STD_SUB_o: [*:0]const u8 = "\xa4\xaa";
const STD_SUB_s: [*:0]const u8 = "\xa4\xae";
const STD_SUB_t: [*:0]const u8 = "\xa4\xaf";
const STD_SUB_u: [*:0]const u8 = "\xa4\xb0";
const STD_SUB_v: [*:0]const u8 = "\xa4\xb1";
const STD_SUB_x: [*:0]const u8 = "\xa4\xb3";
const STD_SUP_P: [*:0]const u8 = "\xa4\xc5";
const STD_SUP_S: [*:0]const u8 = "\xa4\xc8";
const STD_SUP_U: [*:0]const u8 = "\xa4\xca";
const STD_SUP_i: [*:0]const u8 = "\xa4\x8a";
const STD_SUP_p: [*:0]const u8 = "\xa4\x91";
const STD_SUP_s: [*:0]const u8 = "\xa4\x94";
const STD_SUP_u: [*:0]const u8 = "\xa4\x96";
const STD_alpha: [*:0]const u8 = "\x83\xb1";
const STD_op_i: [*:0]const u8 = "\xa1\x48";
const RADIX34_MARK_CHAR_DOT: u8 = '.';

// ---------------------------------------------------------------------------
// lcd_fill_rect and bitblt24: DMCP ROM function-table entries on firmware, real
// symbols (GTK / screen layer) on host. Mirrors the status-bar owner verbatim.
// ---------------------------------------------------------------------------
const LcdFillRectFn = *const fn (x: u32, y: u32, dx: u32, dy: u32, val: c_int) callconv(.c) void;
const c_lcd_fill_rect = @extern(LcdFillRectFn, .{ .name = "lcd_fill_rect" });
fn lcd_fill_rect(x: u32, y: u32, dx: u32, dy: u32, val: c_int) void {
    if (comptime dmcp_build) {
        rom.lcd_fill_rect(x, y, dx, dy, val);
    } else {
        c_lcd_fill_rect(x, y, dx, dy, val);
    }
}

const Bitblt24Fn = *const fn (x: u32, dx: u32, y: u32, val: u32, blt_op: c_int, fill: c_int) callconv(.c) void;
const c_bitblt24 = @extern(Bitblt24Fn, .{ .name = "bitblt24" });
fn bitblt24(x: u32, dx: u32, y: u32, val: u32, blt_op: c_int, fill: c_int) void {
    if (comptime dmcp_build) {
        rom.bitblt24(x, dx, y, val, blt_op, fill);
    } else {
        c_bitblt24(x, dx, y, val, blt_op, fill);
    }
}
const BLT_OR: c_int = 0;
const BLT_ANDN: c_int = 1;
const BLT_NONE: c_int = 0;
const BLT_SET: c_int = 1;
// hal/lcd.h: on the DMCP firmware the pixel routines are written once, in screen.c.
fn setBlackPixel(x: u32, y: u32) void {
    if (comptime dmcp_build) frontier_screen.setBlackPixel(x, y) else bitblt24(x, 1, y, 1, BLT_OR, BLT_NONE);
}
fn setWhitePixel(x: u32, y: u32) void {
    if (comptime dmcp_build) frontier_screen.setWhitePixel(x, y) else bitblt24(x, 1, y, 1, BLT_ANDN, BLT_NONE);
}

// ---------------------------------------------------------------------------
// Cross-owner / runtime extern globals.
// ---------------------------------------------------------------------------
extern const standardFont: font_t;
// registers.c: the letter of each lettered register, X through W, as a two-byte C47 glyph.
extern const registerLetter: [26][2]u8; // registers.c: one two-byte C string per lettered register X..W
const indexOfItems = @extern([*c]const item_t, .{ .name = "indexOfItems" });
const softmenuStack = @extern([*c]softmenuStack_t, .{ .name = "softmenuStack" });
// allNamedVariables is a POINTER (namedVariableHeader_t *); allReservedVariables
// is an ARRAY (const reservedVariableHeader_t[]).
extern var allNamedVariables: [*c]const namedVariableHeader_t;
const allReservedVariables = @extern([*c]const reservedVariableHeader_t, .{ .name = "allReservedVariables" });
// userMenus and labelList are POINTERS in C (userMenu_t* / labelList_t*); bind
// them as extern var pointer values, not address-of-array.
extern var userMenus: [*c]userMenu_t;
const userMenuItems = @extern([*c]userMenuItem_t, .{ .name = "userMenuItems" });
const userAlphaItems = @extern([*c]userMenuItem_t, .{ .name = "userAlphaItems" });
extern var labelList: [*c]align(4) labelList_t;
const lastCatalogPosition = @extern([*c]i16, .{ .name = "lastCatalogPosition" });
const retainedPageFirstItem = @extern([*c]i16, .{ .name = "retainedPageFirstItem" });
// KEY_X is const int[7] (C int = c_int), not int16_t.
const KEY_X = @extern([*c]const c_int, .{ .name = "KEY_X" });

// namedVariableHeader_t / reservedVariableHeader_t: a 32-bit registerHeader_t
// union followed by a length-prefixed name array (Pascal-style: [0] = length).
const namedVariableHeader_t = abi.NamedVariableHeader;
const reservedVariableHeader_t = abi.ReservedVariableHeader;

const programmableMenu_t = abi.ProgrammableMenu;
extern var programmableMenu: programmableMenu_t;

extern var calcMode: u8;
extern var graphToRemainOnScreen: bool_t;
extern var plotStatMx: [8]u8;
extern var menuPageNumber: u16;
extern var catalog: i16;
extern var dynamicMenuItem: i16;
extern var cachedDynamicMenu: i16;
extern var numberOfUserMenus: u16;
extern var numberOfNamedVariables: u16;
extern var numberOfLabels: u16;
extern var currentUserMenu: u16;
extern var currentSolverVariable: u16;
extern var currentSolverProgram: u16;
extern var currentMvarLabel: u16;
extern var currentSolverStatus: u16;
extern var lastErrorCode: u8;
extern var screenUpdatingMode: u8;
extern var doRefreshSoftMenu: bool_t;
extern var alphaRegister: u16;
extern var numberOfTamMenusToPop: i16;
extern var numberOfFormulae: u16;
extern var currentFormula: u16;
extern var solverEstimatesUsed: bool_t;
extern var compressString: u8;
extern var itemToBeAssigned: i16;
extern var alphaCase: u8;
extern var calcModel: u8;
extern var amortP1: u16;
extern var amortP2: u16;
extern var denMax: u32;
extern var lastCenturyHighUsed: u16;
extern var gapItemLeft: u16;
extern var gapItemRight: u16;
extern var gapItemRadix: u16;
extern var grpGroupingLeft: u8;
extern var grpGroupingGr1Left: u8;
extern var grpGroupingGr1LeftOverflow: u8;
extern var grpGroupingRight: u8;
extern var grpGroupingHex: u8;
extern var grpGroupingBin: u8;
// PLOT_ZMY: extern int8_t (graphs.h). zoomOverride is a #define (18). isR47FAM is
// a macro over calcModel; reproduced inline.
extern var PLOT_ZMY: i8;
const zoomOverride: i8 = 18;
const USER_C47: u8 = 46;
const USER_R47: u8 = 66;
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;
fn isR47FAM() bool {
    return calcModel == USER_R47f_g or calcModel == USER_R47bk_fg or calcModel == USER_R47fg_bk or calcModel == USER_R47fg_g;
}
extern var yCursor: u32;
extern var xCursor: u32;
extern var displayFormat: u8;
// tmpString, aimBuffer, errorMessage are char* POINTERS in C (not arrays).
extern var tmpString: [*c]u8;
extern var aimBuffer: [*c]u8;
extern var errorMessage: [*c]u8;
// printerState_t: {print_on:u8, trace_done:u8, print_blank_line:u8, print_mode:c_int,
// printer_model:c_int, delay:u16}. Enums are int-sized; print_mode is naturally
// aligned to offset 4. Only printer_model is read here.
const printerState_t = abi.PrinterState;
extern var printerState: printerState_t;

// tamState_t: only mode / alpha / keyInputFinished are read here.
const tamState_t = abi.TamState;
extern var tam: tamState_t;
extern var currentProgramNumber: u16;
const LOCAL_LABEL_VARIABLE: u8 = 249;

// fnGetSystemFlag: compared by address against indexOfItems[].func.
extern fn fnGetSystemFlag(systemFlag: u16) void;

// File-local bug-screen message (TO_QSPI const char[] in C).
const bugScreenIdMustNotBe0: [*:0]const u8 = "In function showSoftmenu: id must not be 0!";

// ---------------------------------------------------------------------------
// Runtime extern functions.
// ---------------------------------------------------------------------------
extern fn getSystemFlag(sf: c_int) bool_t;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
// isSystemFlagWriteProtected(sf) = (sf & 0x4000) != 0 (macro).
fn isSystemFlagWriteProtected(sf: c_int) bool_t {
    return @intFromBool((sf & 0x4000) != 0);
}
// stringByteLength(str) = (int32_t)strlen(str) (macro).
fn stringByteLength(str: [*c]const u8) i32 {
    return @intCast(strlen(str));
}
extern fn getRegisterTag(regist: calcRegister_t) u32;
// getRegisterAngularMode(reg) = getRegisterTag(reg) & amAngleMask (macro).
const amAngleMask: u32 = 15;
// The unit engine; reached only under option_unit_algebra.
extern fn unitsMenuOf(menuItem: i16) ?*const abi.units.UnitsMenu;
extern fn unitSymbolOf(idx: u8) [*:0]const u8;
extern fn unitPrefixMenuCount() u8;
extern fn unitPrefixSlotOfCell(cell: u8) u8;
extern fn unitPrefixLabelOfSlot(slot: u8) [*:0]const u8;

// stringCopy is a macro for stpcpy (returns pointer to terminating NUL of dst).
fn stringCopy(dst: [*c]u8, src: [*c]const u8) [*c]u8 {
    return frontier_char_string.stringCopy(dst, src);
}
extern fn moreInfoOnError(m1: [*c]const u8, m2: [*c]const u8, m3: [*c]const u8, m4: [*c]const u8) void;
extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn getRegisterDataPointer(regist: calcRegister_t) [*c]align(4) u8;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
fn getRegisterAngularMode(reg: calcRegister_t) c_int {
    return @intCast(getRegisterTag(reg) & amAngleMask);
}
extern fn fnUndo(p: u16) void;
extern fn liftStack() void;
extern fn findOrAllocateNamedVariable(name: [*c]const u8) i16;
extern fn parseEquation(equation: u16, parseMode: u16, buffer: [*c]u8, dest: [*c]u8) void;
extern fn saveForUndo() void;
extern fn fn1stDerivEq(p: u16) void;
extern fn fn2ndDerivEq(p: u16) void;
extern fn showEquation(equationId: u16, startAt: u16, cursorAt: u16, dryRun: bool_t, cursorShown: ?*bool_t, rightEllipsis: ?*bool_t) void;
extern fn isMatrixIndexed() bool_t;
// real34ToReal(s,d) = decQuadToNumber = decimal128ToNumber (macro).
extern fn decimal128ToNumber(d: *const real34_t, dn: *real_t) *real_t;
fn real34ToReal(x: *const real34_t, r: *real_t) void {
    _ = decimal128ToNumber(x, r);
}
const realIsZero = abi.realIsZero;
extern fn showShiftState() void;

// fnDynamicMenu is owned by src/frontier.zig.

// libc.
extern fn malloc(n: usize) [*c]u8;
extern fn free(p: ?*anyopaque) void;
extern fn memset(s: ?*anyopaque, c: c_int, n: usize) ?*anyopaque;
extern fn qsort(base: ?*anyopaque, n: usize, size: usize, cmp: *const fn ([*c]const u8, [*c]const u8) callconv(.c) c_int) void;
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strchr(s: [*c]const u8, c: c_int) [*c]u8;

// ===========================================================================
// Menu tables (probe-generated, byte-faithful; per-target gates applied).
// ===========================================================================
// menu_HOME and menu_MyPFN are referenced by name from functions (createHOME/createPFN)
pub export const menu_HOME linksection(code_data_section) = [_]i16{ (if (built_for_r47) @as(i16, 1830) else 1873), (if (built_for_r47) @as(i16, 1795) else 60), (if (built_for_r47) @as(i16, 108) else 58), (if (built_for_r47) @as(i16, 63) else 67), (if (built_for_r47) @as(i16, 67) else 65), (if (built_for_r47) @as(i16, 65) else 1795), 1868, 122, (if (built_for_r47) @as(i16, 1405) else 108), 1703, (if (built_for_r47) @as(i16, 2083) else 1816), (if (built_for_r47) @as(i16, 1816) else 2083), 94, 93, (if (built_for_r47) @as(i16, 1622) else -3105), -3053, 1949, 1946 };
const menu_MyPFN linksection(code_data_section) = [_]i16{ 1, 2, 3, 4, 1458, -3096, 0, 0, 0, -2923, -3078, -3129, 2404, 0, 0, 0, -3098, -3097 };

const menu_1stDeriv linksection(code_data_section) = [_]i16{ 0, 0, 0, 0, -3068, 2377 };
const menu_2ndDeriv linksection(code_data_section) = [_]i16{ 0, 0, 0, 0, -3068, 2378 };
const menu_42 linksection(code_data_section) = [_]i16{ 2775, 2776, 2777, 2778, 2789, 2790, 2787, 2791, 2779, 2780, 2798, 2786, 2795, 2796, 2797, 2792, 2788, 2793, 3536, 3537, 3538, 3539, 3540, 0, 1527, 0, 0, 2799, 1332, 1333 };
// Rows: {SIGMAn PIn FQX PLTf -Sfdx SOLVE} {iSIGMAn iPIn FDQX PGMPLT PGMINT
// PGMSLV} {SIGMAnINF ADV_SLVQ ADV_SLVC -MNU_POLY NULL NULL}. Sum leads product on
// both of the first two rows, and the third row opens with the infinity sum, which
// pushed SLVQ/SLVC along by one. SLVP itself moved into menu_POLY, whose key takes
// its slot. ADV_SLVQ and ADV_SLVC are unconditional here, since OPTION_SLVQ_SLVC is
// off only in the no-QSPI old-hardware configuration that z47 does not build.
const menu_ADV linksection(code_data_section) = [_]i16{ 1672, 1671, 2734, -3118, 1608, 2883, 1755, 1754, 2732, 1546, 1547, 2882, 2755, 1604, 1555, -3145, 2733, 2884 };
// The polynomial menu that SLVP's old slot now opens: the three polynomial solvers,
// the coefficient vector rendered as equation text, and the stack<->vector traffic
// the coefficients arrive by. ADV_SLVP is ITM_SLVP or ITM_NULL, as in menu_ADV.
// x->POLY and V->SUM=0, the identification pair, take the f row; fF3 stays reserved for the EQ->V inverse.
const menu_POLY linksection(code_data_section) = [_]i16{ 1604, 1555, (if (option_slvp_poly) @as(i16, 1965) else 0), 1969, 2496, 1968, (if (option_algdep) @as(i16, 1971) else 0), (if (option_algdep) @as(i16, 1972) else 0), 0, 0, 0, 0, 2702, 2703, 1966, 1967, 1970, 2498 };
const menu_AIMCATALOG linksection(code_data_section) = [_]i16{ -3089, -3004, -3009, -3010, -3007, 1958 };
const menu_ALPHA linksection(code_data_section) = [_]i16{ -3004, -3009, -3010, -3007, 1952, 1953, -3089, 2420, 2419, 1411, 1954, 1955, 1858, 2029, 2191, 1729, 1926, 1928 };
const menu_ALPHA_OMEGA linksection(code_data_section) = [_]i16{ 602, 603, 604, 605, 606, 1810, 607, 608, 609, 610, 612, 613, 614, 615, 616, 617, 618, 1809, 619, 620, 620, 621, 622, 624, 625, 626, 627, 1811, 0, 0, 0, 0, 0, 0, 0, 0, 611, 0, 0, 623, 0, 0 };
// softmenus.c:113 declares menu_AMORT unconditionally: OPTION_TVM_AMORT reaches
// only savedspace()'s strike-out cluster, never the table itself, so every target
// gets all 18 entries and softmenu[150].numItems is always 18.
const menu_AMORT linksection(code_data_section) = [_]i16{ 2716, 2717, 2718, 2719, 2720, 2721, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2052 };
const menu_ASN_N linksection(code_data_section) = [_]i16{ 1906, 1904, 1898, (if (built_for_r47) @as(i16, 1978) else 1918), (if (built_for_r47) @as(i16, 1979) else 1900), 1894, (if (built_for_r47) @as(i16, 1915) else 1975), (if (built_for_r47) @as(i16, 0) else 1977), (if (built_for_r47) @as(i16, 0) else 1976), (if (built_for_r47) @as(i16, 0) else 1974), 0, 1914 };
const menu_AUDIO linksection(code_data_section) = [_]i16{ 1414, 1624, 2202, 2203, 2200, 2201, 0, 0, 0, 0, 0, 2198 };
// The USB menu of the serial console: S.CON, the sends and receives, S.MOD# and S.MOD,
// and the check boxes of the four streams.
const menu_USB linksection(code_data_section) = [_]i16{ 1380, 1338, 1339, 1383, 1384, 1382, 1389, 0, 0, 0, 0, 0, 1381, 1390, 1388, 1387, 1386, 1385 };
const menu_AngleConv_43S linksection(code_data_section) = [_]i16{ 115, 119, 117, 116, 118, -3135, 0, 0, 0, 0, 1741, 1910, 1445, 1557, 1480, 0, 0, 0 };
const menu_BASE linksection(code_data_section) = [_]i16{ 1834, 1833, 1832, 1831, 1872, 120, 124, 125, 126, 123, 0, 2553, 1838, 1837, 1836, 1835, 112, -3019, 550, 551, 552, 553, 554, 555, 1993, 1992, 1991, 1990, 2004, 2003, 1998, 1997, 1996, 1995, 112, -3019 };
const menu_BITS linksection(code_data_section) = [_]i16{ 124, 125, 126, 123, 419, 420, 402, 403, 404, 422, 425, 426, 408, 405, 406, 407, 112, 409, 1999, 2000, 2001, 2002, 1956, 1957, 414, 415, 410, 412, 411, 413, 421, 416, 417, 418, 112, -3019 };
const menu_BITSET linksection(code_data_section) = [_]i16{ 550, 551, 552, 553, 554, 555, 1404, 1406, 1629, 1601, 0, 1638, 1986, 1987, 1988, 1985, 112, 1895 };
const menu_BLUE_C47 linksection(code_data_section) = [_]i16{ 105, -3046, -3125, -3132, -3058, 1723, 1706, 1666, 63, 1830, 1850, 1849, 1422, 1872, 1909, 1741, 1, 4, 1871, 101, 1729, 0, 0, 0, 1405, 1622, -3072, -3129, -3027, 0, 0, 0, 0, 0, 0, 0, 0, -3076, -3006, -3078, -3075, 0, 1935, -3018, -3024, -3094, -3074, 0, 1560, -3070, -3061, -3142, -3103, 0 };
const menu_Base2 linksection(code_data_section) = [_]i16{ 550, 551, 552, 553, 554, 555, 124, 125, 126, 123, 100, 102, -3016, 414, 415, 1831, 1833, 1834, 550, 551, 552, 553, 554, 555, 1857, 1852, 1851, 0, 0, 2553, -3016, 422, 408, 407, 405, -3019 };
const menu_Binom linksection(code_data_section) = [_]i16{ 1208, 0, 1209, 1210, 0, 1211, 1248, 0, 1249, 1250, 0, 1251, 2316, 2317, 0, 0, 0, 0 };
const menu_CASHFL linksection(code_data_section) = [_]i16{};
const menu_CATALOG linksection(code_data_section) = [_]i16{ -3059, -3027, -3023, -3110, -3139, -3083, 0, 3212, 0, 0, 1958, -3147 };
const menu_CHARS linksection(code_data_section) = [_]i16{ -3089, -3004, -3009, -3010, -3007, 0 };
const menu_CLK linksection(code_data_section) = [_]i16{ 1438, 1454, 1621, 1862, 1863, 1622, 1439, 1911, 1843, 1910, 1741, 1504, 1681, 1644, 1842, 1688, 1686, 2550, 1942, 1943, 1619, 1453, 1528, 1649, 1592, 1597, 1633, 1440, 1521, 1647, 1438, 1621, 2505, 1841, 1840, 1839, 1471, 1495, 2147, 2148, 2149, 2150, 2504, 0, 0, 2501, 2502, 2503 };
const menu_CLR linksection(code_data_section) = [_]i16{ 1429, 1424, 1420, 2773, 41, 1428, 1421, 2239, 2240, 2771, 2772, 1427, 1568, 2005, 1452, 2033, 2937, -3049 };
const menu_CONV_FLoad linksection(code_data_section) = [_]i16{ 2804, 2805, 320, 321, 1804, 1805, 2834, 2835, 2837, 2836, 2810, 2811, -3127, -3028, 2806, 2807, 2808, 2809 };
const menu_CONV_MLoad linksection(code_data_section) = [_]i16{ 252, 254, 2802, 2803, 1804, 1805, 0, 0, 0, 0, 0, 0, -3127, -3029, 1473, 1587, 1460, 1867 };
const menu_CONV_PLoad linksection(code_data_section) = [_]i16{ 2800, 2801, 342, 343, 1804, 1805, 0, 0, 0, 0, 0, 0, -3127, -3031, 1473, 1587, 1460, 1867 };
pub export const menu_CONST linksection(code_data_section) = [_]i16{ 128, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 184, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 129, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 181, 182, 183, 185, 186, 209, 187, 188, 189, 190, 191, 192, 193, 194, 195, 210, 196, 197, 198, 199, 208, 212, 200, 211, 201, 202, 203, 204, 205 };
const menu_CPX linksection(code_data_section) = [_]i16{ 1566, 1485, 1431, 1570, 1830, 1795, 1848, 1628, 105, 1706, 1449, 1436, 1850, 1849, 1437, 1569, 1949, 1946 };
const menu_Cauch linksection(code_data_section) = [_]i16{ 1213, 0, 1214, 1215, 0, 1216, 0, 0, 0, 0, 0, 0, 2318, 2319, 0, 0, 0, 0 };
const menu_ConvA linksection(code_data_section) = [_]i16{ 234, 236, 370, 371, 388, 389, 238, 240, 372, 373, 390, 391, 223, 224, 226, 227, 229, 230 };
const menu_ConvAng linksection(code_data_section) = [_]i16{ 2096, 2097, 2098, 2099, 2100, 2101, 2874, 2875, 2872, 2873, 2870, 2871, 2088, 2089, 2094, 2095, 2745, 2746 };
const menu_ConvChef linksection(code_data_section) = [_]i16{ 347, 395, 338, 385, 315, 299, 305, 394, 303, 383, 301, 297, 266, 268, 354, 319, 359, 325, 345, 393, 335, 369, 312, 287, 309, 392, 308, 365, 306, 285, 270, 272, 351, 317, 362, 327 };
const menu_ConvE linksection(code_data_section) = [_]i16{ 290, 291, 250, 251, 248, 249, 2464, 2465, 2658, 2659, 2660, 2661, 2878, 2879, 0, 0, 0, 0 };
const menu_ConvFP linksection(code_data_section) = [_]i16{ 324, 326, 284, 286, 320, 321, 243, 242, 342, 343, 2876, 2877, 246, 247, 346, 344, 0, 0 };
const menu_ConvHum linksection(code_data_section) = [_]i16{ 2169, 2170, 2171, 2172, 2173, 2174, 2468, 2469, 2177, 2178, 2179, 2180, 2466, 2467, 2183, 2184, 2185, 2186, 2175, 2176, 2181, 2182, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_ConvM linksection(code_data_section) = [_]i16{ 293, 292, 256, 257, 295, 294, 302, 300, 298, 296, 318, 316, 2747, 2748, 2749, 2750, 2751, 2752, 313, 310, 307, 304, 2753, 2754, 350, 353, 352, 355, 314, 311, 2838, 2839, 2840, 2841, 2840, 2841 };
const menu_ConvMaterial linksection(code_data_section) = [_]i16{ 342, 343, 2818, 2819, 1804, 1805, 2812, 2813, 2816, 2817, 2822, 2823, -3127, -3030, 2814, 2815, 2820, 2821 };
const menu_ConvP linksection(code_data_section) = [_]i16{ 278, 279, 282, 283, 280, 281, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_ConvSection linksection(code_data_section) = [_]i16{ 2824, 2825, 288, 289, 1804, 1805, 0, 0, 2828, 2829, 2830, 2831, -3127, -3032, 2826, 2827, 2832, 2833 };
const menu_ConvS linksection(code_data_section) = [_]i16{ 2087, 2086, 2091, 2090, 2092, 2093, 2187, 2188, 2863, 2862, 2189, 2190, 2084, 2085, 2861, 2860, 2743, 2744 };
const menu_ConvStruct linksection(code_data_section) = [_]i16{ -3032, -3030, -3028, -3029, -3031, -3039, 0, 0, 0, 0, 0, 0, 1473, 1587, 1460, 1867, 1866, 1410 };
const menu_ConvTemp linksection(code_data_section) = [_]i16{ 220, 221, 2665, 2666, 2673, 2674, 2669, 2670, 2667, 2668, 2671, 2672, 0, 0, 0, 0, 0, 0 };
const menu_ConvV linksection(code_data_section) = [_]i16{ 237, 235, 265, 264, 255, 253, 266, 268, 241, 239, 274, 275, 233, 232, 364, 366, 356, 357, 237, 235, 269, 267, 255, 253, 270, 272, 273, 271, 276, 277, 1903, 1902, 364, 366, 262, 261 };
const menu_ConvX linksection(code_data_section) = [_]i16{ 328, 329, 341, 340, 333, 332, 331, 330, 258, 259, 322, 323, 2167, 2168, 288, 289, 244, 245, 374, 375, 378, 379, 0, 0, 0, 0, 382, 384, 380, 381, 0, 0, 376, 377, 386, 387, 336, 339, 260, 263, 337, 334, 360, 363, 358, 361, 0, 0, 0, 0, 2163, 2164, 0, 0 };
const menu_ConvYmmv linksection(code_data_section) = [_]i16{ 2204, 2205, 2210, 2211, 2216, 2217, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2868, 2869, 2221, 2220, 2209, 2208, 2864, 2865, 2212, 2213, 2206, 2207, 2866, 2867, 2218, 2219, 2215, 2214 };
const menu_DELETE linksection(code_data_section) = [_]i16{ 1419, 2241, 2242, 1426, 1425, 1780, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1455 };
const menu_DELITM linksection(code_data_section) = [_]i16{ 0, 0, 0, -3110, -3139, -3147 };
const menu_DISP linksection(code_data_section) = [_]i16{ 1473, 1587, 1460, 1867, 1866, 1410, 1744, 2056, 1888, 2551, 1876, 1877, 1925, 1927, 1913, 2154, 1896, 2050, 1865, 1899, 1450, 2006, 1689, 2500, 1936, 1937, 0, 1798, 1944, 1945, 1950, 1951, 0, 1619, 2549, 2195, 1591, 1593, 1594, 1595, 1598, 1599, 0, 0, 0, 0, 0, 1596, 2159, 2160, 2161, 0, 0, 0 };
const menu_DISTR linksection(code_data_section) = [_]i16{ -2985, -2976, -2989, -2980, -2979, -2991, -2988, -2990, -2975, -2986, -2984, -2982, 0, -2978, -2981, -2983, -2987, -2974 };
const menu_Dev linksection(code_data_section) = [_]i16{ (if (strip_21_hp35) @as(i16, 0) else 2626), 2627, 2628, 2629, 0, 0 };
const menu_DisUniform linksection(code_data_section) = [_]i16{ 2606, 0, 2607, 2608, 0, 2609, 0, 0, 0, 0, 0, 0, 2333, 2334, 0, 0, 0, 0 };
const menu_EE linksection(code_data_section) = [_]i16{ 1830, 1795, (if (built_for_r47) @as(i16, 1848) else 58), 1705, 1703, 1428, 115, 119, 1828, 1829, 1827, 2623, 1445, 1557, 1931, 2041, 1949, 1946, 1824, 1825, 1823, 1826, 2586, 2587, 1820, 1822, 1818, 1813, 1812, -3087, 1819, 1821, 1817, 1814, 1815, 2624 };
const menu_EIMCATALOG linksection(code_data_section) = [_]i16{ -3060, -3027, -3023, 0, 0, 1958 };
const menu_EQN linksection(code_data_section) = [_]i16{ 1465, 1464, -2998, -2997, -3116, -3122, 1463, 0, 0, 0, 1901, -3067 };
const menu_EXP linksection(code_data_section) = [_]i16{ 59, 60, 1794, 68, 1614, 72, 62, 63, 61, 64, 1575, 65, 78, 75, 80, 84, 82, 86 };
const menu_Eim linksection(code_data_section) = [_]i16{ 999, 2383, 832, 1000, 995, 996, 1858, 2029, 2191, 822, 814, 815, 0, 0, 0, 0, 0, 0, 76, 74, 79, 644, 995, 996, 83, 81, 85, 2165, 998, 1706, 0, 0, 0, 0, 0, 0, 807, 2166, 2420, 2419, 995, 996, 825, 0, 0, 0, 0, 0 };
const menu_Ellipt linksection(code_data_section) = [_]i16{ 1682, 1683, 1684, 1726, 1727, 1728, 2104, 2105, 1584, 1763, 1764, 1765, 2599, 2598, 2395, 115, 116, 119 };
const menu_Expon linksection(code_data_section) = [_]i16{ 1218, 0, 1219, 1220, 0, 1221, 0, 0, 0, 0, 0, 0, 2321, 0, 0, 0, 0, 0 };
const menu_F linksection(code_data_section) = [_]i16{ 1223, 0, 1224, 1225, 0, 1226, 0, 0, 0, 0, 0, 0, 2322, 2323, 0, 0, 0, 0 };
pub export const menu_FCNS linksection(code_data_section) = [_]i16{ 2053, 1987, 67, 1836, 1404, 73, 1406, 2594, 2593, 64, 1837, 2587, 2585, 2589, 1822, 1820, 1818, 2624, 2588, 1821, 1819, 1817, 2586, 62, 2786, 2787, 2777, 2779, 2780, 2778, 2788, 2789, 2790, 3538, 3539, 1527, 3540, 3536, 3537, 2795, 2796, 2791, 2792, 2798, 2776, 2797, 2793, 2775, 2595, 1838, 2683, 1835, 1986, 2044, 2764, 2763, 1408, 1409, 1410, 1308, 1584, 124, 2396, 81, 82, 83, 85, 84, 86, 416, 1411, 1775, 1340, 1814, 2932, 2018, 2395, 1357, 1351, 1354, 1353, 1355, 1352, 1412, 2720, 1895, 1413, 1985, 1988, 406, 1414, 1415, 1310, 1435, 1831, 1208, 1209, 1210, 1211, 1416, 2153, 2051, 1734, 405, 2202, 1417, 2004, 1767, 2377, 2378, 1851, 1418, 1304, 1213, 1214, 1215, 1216, 407, 1730, 87, 1756, 110, 97, 1420, 2771, 1913, 1421, 1452, 2033, 1942, 1943, 2772, 1423, 2239, 1424, 1427, 2005, 1402, 1428, 2937, 2240, 41, 2773, 1429, 2525, 2706, 207, 1683, 49, 1848, 2526, 1431, 3186, 56, 1433, 74, 75, 1434, 1936, 1937, 1798, 1856, 2371, 2370, 1436, 2733, 2710, 26, 2493, 1437, 2492, 1438, 1440, 1689, 1441, 1442, 1443, 1833, 1444, 91, 1445, 1419, 1780, 1455, 2241, 1425, 1426, 2242, 1876, 1877, 2767, 2766, 1474, 2606, 2607, 2608, 2609, 1865, 2043, 2551, 2110, 2770, 1558, 1453, 1684, 2924, 1449, 1331, 1330, 2373, 2372, 1873, 1336, 1337, 37, 1544, 8, 2006, 9, 1573, 1450, 10, 1862, 1899, 1451, 2397, 1454, 1911, 1439, 2404, 1776, 1456, 1457, 1816, 2921, 2597, 1458, 2926, 2922, 1459, 1460, 1951, 1927, 1461, 35, 57, 1463, 1464, 1465, 1466, 1467, 1853, 1468, 22, 65, 1469, 1298, 2844, 2845, 2758, 2760, 1218, 1219, 1220, 1221, 2761, 2846, 2759, 1470, 2757, 1575, 1727, 1764, 1731, 1477, 409, 1722, 2128, 20, 396, 398, 397, 2154, 1481, 2124, 112, 2059, 1897, 2058, 1472, 42, 1912, 1473, 1935, 88, 2136, 2133, 2927, 2938, 2933, 94, 2126, 2158, 1223, 24, 1744, 1896, 1864, 2132, 21, 399, 401, 400, 2131, 2135, 2129, 2125, 2127, 2134, 2130, 1763, 1224, 1225, 1226, 1893, 2883, 2884, 1732, 1303, 89, 1478, 1479, 1228, 1229, 1230, 1231, 1282, 1283, 1284, 1285, 1480, 1342, 1341, 1901, 2742, 2741, 2, 1797, 1834, 2195, 1766, 1790, 1791, 1483, 1793, 1484, 1859, 1854, 1839, 2052, 1792, 2152, 1233, 1234, 1235, 1236, 1306, 1688, 1686, 1889, 1891, 1890, 1887, 2115, 100, 1632, 2111, 2920, 1485, 2762, 2528, 2530, 92, 1486, 2123, 43, 2120, 25, 93, 2113, 2155, 2157, 2156, 2056, 5, 6, 2765, 1606, 2119, 7, 2118, 2122, 2116, 2112, 2114, 2121, 2117, 1487, 1488, 1489, 1754, 1755, 1490, 1491, 1781, 1825, 2147, 2148, 2149, 2150, 1492, 1493, 1494, 1495, 1471, 1863, 2008, 1498, 1958, 1499, 2039, 77, 1501, 1726, 2104, 1677, 1502, 68, 1, 1503, 90, 1857, 1504, 1238, 1239, 1240, 1241, 1299, 2083, 120, 2398, 417, 1505, 1506, 69, 1507, 1508, 1614, 1509, 1510, 1511, 1512, 2388, 1552, 1513, 1514, 1515, 71, 1300, 1243, 1244, 1245, 1246, 72, 1329, 1328, 2662, 2663, 2664, 1905, 1516, 2689, 1517, 2684, 419, 420, 27, 1518, 103, 1528, 1519, 1520, 2408, 104, 1840, 421, 1924, 102, 1521, 1496, 1944, 1945, 1523, 1524, 1796, 1861, 2730, 2509, 2510, 2713, 2714, 2478, 2739, 2367, 2506, 2712, 2365, 1525, 1526, 1739, 2737, 1529, 1530, 2513, 2385, 2507, 2715, 2514, 1531, 1532, 1533, 2726, 2364, 1534, 1535, 1536, 1537, 1538, 1646, 2511, 2512, 2366, 1539, 2508, 2515, 2727, 113, 1541, 2105, 2041, 2598, 402, 28, 1248, 1249, 1250, 1251, 2769, 2768, 2622, 2620, 106, 2928, 107, 1356, 2705, 1542, 403, 2690, 1253, 1254, 1255, 1256, 123, 2621, 2399, 2721, 435, 1832, 23, 1543, 2405, 1827, 1828, 1829, 2623, 1830, 1795, 125, 1301, 1852, 2716, 2717, 1305, 38, 50, 1867, 2882, 1546, 2732, 1547, 1548, 2203, 2852, 2040, 2734, 2042, 1448, 1550, 1551, 1258, 1259, 1260, 1261, 1946, 1553, 1302, 33, 1948, 2020, 1888, 1291, 1292, 1293, 1294, 1287, 1288, 1289, 1290, 1556, 1557, 1675, 1559, 51, 1561, 1562, 1563, 1564, 2249, 2728, 2482, 2483, 2484, 52, 53, 54, 2224, 55, 1432, 1462, 2141, 2137, 1565, 1566, 1567, 2369, 2368, 1949, 1560, 1554, 2935, 1568, 1309, 1570, 2527, 2529, 418, 2001, 1956, 411, 410, 1325, 2524, 122, 2019, 2549, 1678, 2497, 1574, 1307, 1868, 1869, 2139, 1917, 2002, 1957, 413, 412, 1577, 1403, 1578, 4, 2799, 1579, 2142, 2138, 2140, 1970, 1580, 1581, 1582, 1583, 29, 1569, 39, 40, 1585, 1586, 2389, 2387, 408, 1549, 1587, 1950, 2197, 1588, 423, 424, 1841, 1589, 1592, 1597, 111, 1742, 1855, 1866, 1600, 1601, 1602, 76, 1500, 1540, 78, 66, 2400, 1603, 1999, 414, 1555, 1965, 1604, 1605, 1758, 1607, 1405, 1682, 1608, 1940, 30, 2000, 2038, 415, 1938, 1939, 1609, 1736, 1446, 1610, 44, 1611, 1612, 1613, 70, 1622, 1615, 2250, 2729, 2485, 2486, 2487, 45, 46, 47, 48, 1430, 1545, 2692, 31, 1617, 1618, 1815, 1447, 1591, 1380, 1596, 1593, 1594, 1595, 1381, 1389, 1339, 1384, 1338, 1382, 1383, 1598, 1599, 1390, 79, 80, 1619, 1620, 1621, 1623, 1624, 34, 1263, 2691, 2050, 2402, 1966, 1968, 1264, 1265, 1266, 2401, 1843, 1625, 3182, 3212, 3181, 3190, 3188, 1626, 1627, 1723, 2601, 2602, 2603, 2604, 1628, 3183, 3189, 1629, 2936, 426, 3185, 2477, 2491, 2490, 2494, 2703, 2476, 2489, 2481, 2480, 2479, 1967, 2931, 1630, 2531, 2532, 1631, 101, 2198, 2200, 2201, 2199, 1969, 2498, 1972, 1824, 1633, 1268, 1269, 1270, 1271, 2925, 1634, 1635, 2505, 2501, 2503, 2502, 2504, 1636, 1590, 1933, 1638, 1639, 1637, 2003, 1643, 1640, 1826, 1743, 2570, 2562, 58, 59, 2581, 2565, 2573, 2564, 2566, 2563, 2580, 2559, 2576, 2582, 3, 2223, 2569, 1641, 1746, 2078, 2567, 2568, 2077, 1653, 2074, 1654, 2577, 2578, 2575, 404, 126, 1576, 2571, 2075, 2076, 2079, 2556, 1747, 2557, 2611, 2610, 2552, 2558, 2583, 2572, 2574, 1616, 2560, 1642, 2584, 63, 2561, 2596, 2420, 2419, 108, 1644, 2554, 1971, 2555, 2579, 2785, 127, 36, 16, 17, 11, 15, 12, 18, 19, 13, 2851, 2850, 14, 2082, 1648, 1812, 1647, 1649, 60, 2475, 2495, 2550, 1919, 2237, 1665, 1650, 425, 1762, 2702, 2474, 2488, 1681, 1931, 1842, 2496, 1651, 1823, 2774, 2541, 1652, 2543, 2540, 1932, 1655, 1332, 1327, 1333, 2539, 2542, 1656, 1657, 1658, 1659, 2538, 2544, 1660, 1661, 1663, 1662, 1664, 1813, 1666, 1693, 1667, 1668, 1669, 1670, 1765, 2599, 1671, 1728, 1673, 2409, 2410, 2412, 2718, 2411, 2413, 444, 447, 443, 442, 446, 1672, 2719, 1674, 436, 438, 439, 451, 449, 457, 458, 441, 454, 452, 450, 453, 448, 437, 440, 455, 456, 445, 433, 434, 2386, 1278, 1279, 1280, 1281, 1273, 1274, 1275, 1276, 1679, 1704, 1705, 95, 32, 96, 98, 1680, 1701, 1909, 1910, 99, 2470, 115, 116, 117, 1871, 1872, 1388, 1386, 1385, 118, 1860, 1849, 1983, 1981, 1387, 119, 1691, 1850, 1984, 1982, 2471, 3184, 3187, 1925, 1789, 1788, 1694, 1703, 1702, 105, 2704, 2472, 1695, 1400, 1398, 1399, 1696, 1697, 1698, 1692, 1699, 61, 1794, 2755, 1700, 1690, 1706, 1745, 1708, 1799, 2695, 1710, 1711, 2693, 1712, 2688, 2687, 1713, 1714, 1715, 1716, 2696, 1718, 1719, 1676, 2694, 1707, 2682, 1720, 2697, 422 };
const menu_FCNS_EIM linksection(code_data_section) = [_]i16{ 62, 81, 82, 83, 85, 84, 86, 1775, 1416, 1417, 87, 49, 1431, 74, 75, 2597, 1466, 1467, 65, 1472, 88, 1478, 1479, 1483, 1484, 100, 1485, 68, 1505, 1506, 69, 1508, 71, 72, 103, 104, 102, 50, 1550, 1566, 122, 76, 1500, 1540, 78, 79, 80, 1623, 1627, 1635, 1636, 1637, 63, 108, 1664, 1670, 105, 61, 1706 };
const menu_FIN linksection(code_data_section) = [_]i16{ 433, 1697, 1695, 1666, 1399, 1699, 434, 436, 435, 1743, 1398, 1400, 1429, 1698, 1692, 1693, 1696, -3136 };
const menu_FLAGS linksection(code_data_section) = [_]i16{ 111, 21, 112, 1610, 20, 110, 400, 399, 401, 398, 397, 396, 0, 0, 0, 0, 0, 1421 };
const menu_Flg linksection(code_data_section) = [_]i16{ 2336, 2337, 2338, 2339, 2340, 2341, 538, 535, 531, 532, 533, 534, 536, 537, 527, 528, 529, 530, 2342, 2343, 2344, 2345, 2346, 2347, 2348, 2349, 0, 0, 0, 0 };
const menu_GAP_L linksection(code_data_section) = [_]i16{ 2113, 2115, 2111, 2118, 2123, 2119, 2114, 2116, 2112, 2117, 2122, 2121, 2155, 2157, 2156, 2152, 2153, 2120 };
const menu_GAP_R linksection(code_data_section) = [_]i16{ 2126, 2128, 2124, 2131, 2132, 2136, 2127, 2129, 2125, 2130, 2134, 2135, 2158, 0, 0, 0, 2133, 0 };
const menu_GAP_RX linksection(code_data_section) = [_]i16{ 2139, 2141, 2137, 2140, 2142, 2138 };
const menu_GEV linksection(code_data_section) = [_]i16{ 1282, 0, 1283, 1284, 0, 1285, 0, 0, 0, 0, 0, 0, 2326, 2327, 2330, 0, 0, 0 };
const menu_GRAPHS linksection(code_data_section) = [_]i16{ 1206, 1205, 2548, 2547, 2373, 2372, 0, 0, 0, 0, 1901, 0 };
const menu_Geom linksection(code_data_section) = [_]i16{ 1228, 0, 1229, 1230, 0, 1231, 0, 0, 0, 0, 0, 0, 2316, 0, 0, 0, 0, 0 };
const menu_Grapher linksection(code_data_section) = [_]i16{ 0, 0, 0, 0, 0, 0 };
const menu_HIST linksection(code_data_section) = [_]i16{ 1790, 1791, 1788, 1787, 1789, 1792, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_HPLOT linksection(code_data_section) = [_]i16{ 1793, 2034, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_Hyper linksection(code_data_section) = [_]i16{ 1233, 0, 1234, 1235, 0, 1236, 0, 0, 0, 0, 0, 0, 2324, 2317, 2325, 0, 0, 0 };
const menu_INFO linksection(code_data_section) = [_]i16{ 1631, 1905, 1677, 1620, 2686, 1519, 1634, 1413, 1474, 2199, 1515, 1446, 0, 0, 0, 0, 1501, 2408, 2402, 2737, 106, 1626, 1609, 1639, 1678, 1766, 1588, 1481, 1435, 0, 1471, 2504, 0, 0, 0, 0, 2763, 1606, 2766, 2768, 1558, 1333, 2764, 2765, 2767, 2769, 2770, 1327, 0, 0, 0, 0, 0, 0, 1328, 1330, 2741, 1341, 1337, 2019, 1329, 1331, 2742, 1342, 1336, 1325 };
const menu_RMODE linksection(code_data_section) = [_]i16{ 1317, 1318, 1319, 1320, 1321, 1323, 0, 0, 0, 0, 0, 1322 };
const menu_DRM linksection(code_data_section) = [_]i16{ 1317, 1318, 1319, 1320, 1321, 1323, 0, 0, 0, 0, 0, 1322 };
const menu_RNDMODES linksection(code_data_section) = [_]i16{ 1335, 1324, 0, 0, 0, 0 };
const menu_INTS linksection(code_data_section) = [_]i16{ 550, 551, 552, 553, 554, 555, 100, 122, 102, 1680, 120, 90, 1443, 1441, 1442, 1701, 66, 89 };
const menu_IO linksection(code_data_section) = [_]i16{ 1590, 2387, 1586, 1510, 1511, 1552, 1567, 2388, 1509, 1513, 1512, -3168, 1576, 1933, 2389, 1405, -3015, -3106, 2761, 2759, 2758, 2760, 2757, 2762, 2844, 2845, 2846, 0, 0, 0 };
const menu_Inl_Tst linksection(code_data_section) = [_]i16{ 1884, 0, 0, 1882, 1885, 1886 };
const menu_KEYS linksection(code_data_section) = [_]i16{ -3014, -3115, -3114, 1411, 1729, 1958, (if (built_for_r47) @as(i16, 2391) else 1959), (if (built_for_r47) @as(i16, 2393) else 1916), (if (built_for_r47) @as(i16, 2394) else 0), (if (built_for_r47) @as(i16, 2392) else 0), -3155, (if (option_drg_cfg) @as(i16, -3154) else 0) };
const menu_LOOP linksection(code_data_section) = [_]i16{ 8, 10, 9, 5, 7, 6, 91, 0, 0, 0, 0, 92 };

const menu_STRUCTPGM linksection(code_data_section) = [_]i16{ 2920, 2921, 2922, 2924, 2925, 2926, 2927, 2933, 2938, 2928, 2935, 2936, 2937, -3078, -3129, 0, 2932, 2931 };
const menu_Logis linksection(code_data_section) = [_]i16{ 1243, 0, 1244, 1245, 0, 1246, 0, 0, 0, 0, 0, 0, 2326, 2328, 0, 0, 0, 0 };
const menu_MATX linksection(code_data_section) = [_]i16{ 1536, 1704, 1529, 1530, 1602, -3141, 2726, 1526, 1739, 2737, 2478, 2739, 2497, 2498, 2729, 2728, 1970, 2730, 1705, (if (option_eigen) @as(i16, 2727) else 0), 1578, 2710, 1702, -3141, 2704, 1628, 1704, 1745, 1449, 1436, 0, 0, (if (option_eigen) @as(i16, 1457) else 0), (if (option_eigen) @as(i16, 1456) else 0), 1535, (if (option_eigen) @as(i16, 1646) else 0), 1490, 1491, 1613, 1563, 1494, 1493, 2714, 2713, 1539, 2712, 2715, 1486, 1538, 1531, 1612, 1562, 2250, 2249 };
pub export const menu_MENUS linksection(code_data_section) = [_]i16{ -2999, -3000, -3002, -3003, -3011, -3203, -3013, -3034, -3193, -3033, -3015, -3016, -3017, -2974, -3018, -3019, -3020, -3021, -3022, -3054, -3001, -2975, -3023, -3035, -3024, -3025, -3027, -3026, -3137, -3046, -3047, -3048, -3049, -3051, -2977, -2978, -3154, -3156, -3153, -3053, -3204, -3055, -3200, -3036, -3057, -3058, -2979, -3067, -3122, -3059, -3060, -3038, -3061, -3062, -3028, -3199, -3159, -3065, -2980, -2997, -2998, -3037, -2981, -2982, -3068, -3069, -3071, -2983, -3072, -3074, -3064, -3075, -3076, -3155, -3192, -3044, -3206, -2984, -3078, -3077, -3195, -3039, -3030, -3080, -3081, -3083, -3084, -3029, -3085, -3086, -3087, -3090, -3089, -3079, -3120, -2985, -3091, -3092, -3093, -2986, -3031, -3103, -2987, -3145, -3201, -3040, -3104, -3105, -3198, -3160, -3106, -3108, -3110, -3096, -3097, -3098, -3207, -3066, -3094, -3111, -3113, -3114, -3115, -3152, -3157, -3032, -3209, -3202, -3041, -3124, -3125, -3126, -2923, -3205, -3127, -3128, -3121, -3197, -3042, -3129, -3196, -3131, -3158, -3123, -3117, -3132, -3133, -3134, -3136, -2989, -3147, -2990, -3191, -3168, -3210, -3139, -3141, -3208, -3194, -3043, -3140, -2991, -3143, -3142, -3045, -3007, -3008, -3009, -3010, -3006, -3004, -3005, -2988, -2976, -3116, -3118, -3107, -3014 };
const menu_MODE linksection(code_data_section) = [_]i16{ 1445, 1557, 1480, 2197, 1949, 1946, 2043, 2044, 0, 1853, 1917, 1941, 0, 0, 0, 0, 0, 0, 1938, 1939, 1856, 1940, 1949, 1946, 1890, 1887, 1889, 1891, -3157, 1941, 0, 0, 0, 0, 0, 0, 2038, 1797, 1855, 1897, 2058, 2059, 2064, 2060, 2062, 1924, 1796, 1859, 2063, 2065, 2061, 2039, 1861, 1854 };
const menu_MODEL linksection(code_data_section) = [_]i16{ 1299, 1298, 1300, 1302, 1516, 1759, 1307, 1306, 1305, 1304, 1303, 0, 1309, 1308, 1310, 1435, 0, 1301 };
const menu_MULTSTK linksection(code_data_section) = [_]i16{ 2588, 2589, 2587, 2585, 2586, 2595, 2593, 2594, 2622, 2620, 2621, 0 };
const menu_M_EDIT linksection(code_data_section) = [_]i16{ 2366, 2367, 1830, 1532, 892, 894, 1534, 2364, 1795, 1537, 893, 895, 1525, 2365, 0, 0, 1541, 1533 };
const menu_M_SIM_Q linksection(code_data_section) = [_]i16{ 1202, 1203, 0, 0, 0, 1518 };
const menu_Misc linksection(code_data_section) = [_]i16{ 254, 252, 2887, 2888, 231, 225, 0, 0, 2885, 2886, 228, 222, 0, 0, 2880, 2881, 0, 0 };
const menu_ConvTime linksection(code_data_section) = [_]i16{ 349, 348, 0, 0, 367, 368, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_ConvForce linksection(code_data_section) = [_]i16{ 320, 321, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_ConvPress linksection(code_data_section) = [_]i16{ 324, 326, 284, 286, 2876, 2877, 243, 242, 342, 343, 0, 0, 246, 247, 346, 344, 0, 0 };
const menu_NUMTHEORY linksection(code_data_section) = [_]i16{ 1477, 2409, 2410, 2411, 2412, 2413, 2385, 2386, 0, 0, 0, 0 };
const menu_Norml linksection(code_data_section) = [_]i16{ 1253, 0, 1254, 1255, 0, 1256, 1238, 0, 1239, 1240, 0, 1241, 2326, 2327, 0, 0, 0, 0 };
const menu_Orthog linksection(code_data_section) = [_]i16{ 1483, 1505, 1506, 1550, 1623, 1627, 1484, 0, 0, 0, 0, 0 };
const menu_PARTS linksection(code_data_section) = [_]i16{ 93, 94, 1517, 1470, 1600, 1444, 423, 424, 1868, 1869, 1565, 1577, 88, 87, 105, 1706, 1566, 1485 };
const menu_PFN_1 linksection(code_data_section) = [_]i16{ 43, 2020, 77, 1501, 1556, -3097, 38, 1496, 1468, 1912, 2042, 2852, 2018, 1340, 1409, 1548, 1551, 1762 };
const menu_PFN_2 linksection(code_data_section) = [_]i16{ 1498, 1499, 1520, 1524, 1630, -3098, 1514, 1553, 1424, 2405, 1469, -2999, 1581, 1582, 1583, 1580, 2852, 0 };
const menu_PFN_3 linksection(code_data_section) = [_]i16{ 1, 2, 3, 4, 1458, -3095, 1554, 1418, 2223, 1579, -3078, -3129, 2404, 1412, 1603, 2224, -2923, 2055 };
const menu_PLOTFUNC linksection(code_data_section) = [_]i16{ 1206, 1205, 0, 0, 0, 0, 2007, 2042, 0, 0, 0, 0, 2034, 2035, 0, 0, 0, 0, 2015, 2014, 0, 0, 0, 0, 2384, 2735, 0, 0, 0, 0, -3068, 1405, 0, 0, 0, 0, 2010, 2162, 0, 0, 0, 0, 2009, 2011, 0, 0, 0, 0, 1980, 1880, 0, 0, 0, 0, 2025, 2024, 0, 0, 0, 0, 2026, 2027, 0, 0, 0, 0, 2013, 2012, 0, 0, 0, 0 };
const menu_PLOTTING linksection(code_data_section) = [_]i16{ 433, 436, 438, 437, 440, 441, 434, 452, 453, 455, 456, 454, 435, 457, 458, 2040, -3069, -3113, 433, 443, 444, 446, 447, 439, 434, 445, 442, 448, 449, 451, 435, 0, 0, 450, 0, 1429 };
const menu_PLOT_LR linksection(code_data_section) = [_]i16{ 1760, 2034, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_PLOT_SCATR linksection(code_data_section) = [_]i16{ 1756, 1758, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_PLOT_STAT linksection(code_data_section) = [_]i16{ 2014, 2015, 0, 0, 0, 0, 2007, 2042, 0, 0, 0, 0, 2034, 2035, 0, 0, 0, 0, 2010, 2162, 0, 0, 0, 0, 2009, 2011, 0, 0, 0, 0, 1980, 1405, 0, 0, 0, 0, 2025, 2024, 0, 0, 0, 0, 2026, 2027, 0, 0, 0, 0, 2013, 2012, 0, 0, 0, 0, 2731, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_PREF linksection(code_data_section) = [_]i16{ 2043, 2044, 2197, 1853, 1917, 1941, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1938, 1939, 1856, 1940, -3157, 1941, 1890, 1887, 1889, 1891, 0, 0, 0, 0, 0, 0, 0, 0, 2038, 1797, 1855, 1897, 2058, 2059, 2064, 2060, 2062, 1924, 1796, 1859, 2063, 2065, 2061, 2039, 1861, 1854 };
const menu_PREFIX linksection(code_data_section) = [_]i16{ 1805, 1806, 1807, 1808, 1892, 1860, 2533, 2534, 2535, 2536, 2537, 2053, 1804, 1803, 1802, 1801, 1864, 1573 };
// The EEX SI prefix menu: a long press of EEX in number entry opens it.
const menu_EEXPFX linksection(code_data_section) = [_]i16{ 1805, 1806, 1807, 1808, 1892, -3105, 2533, 2534, 2535, 2536, 1922, 1923, 1804, 1803, 1802, 1801, 1921, 1920 };
// The DRG menu: the angular units DRG steps through, NIMDRG and A.AUTO. The R47
// keeps DRG on its own key, so its menu leaves that slot empty.
const menu_DRG linksection(code_data_section) = [_]i16{ 1351, 1352, 1353, 1354, 1355, (if (built_for_r47) @as(i16, 0) else 1873), 0, 0, 0, 0, 0, 0, 1356, 1357, 0, 0, 0, 0 };
const menu_PRINT linksection(code_data_section) = [_]i16{ 1708, 1716, 1676, 1714, 2682, 1713, 2687, 2688, 2697, 0, 2695, 2693, -3107, 0, 2689, 2690, 2691, 2692, 1708, 1720, 1707, 1715, 2696, 1718, 2687, 2688, 2694, 1799, 1719, 1711, -3107, (if (dmcp_build) @as(i16, 0) else 2699), 2689, 2690, 2691, 2692 };
const menu_PROB linksection(code_data_section) = [_]i16{ 1559, 1675, 49, 50, 108, (if (strip_15) @as(i16, 0) else -2977), 1589, 0, 0, 0, 0, 0 };
const menu_Pareto linksection(code_data_section) = [_]i16{ 1287, 0, 1288, 1289, 0, 1290, 1291, 0, 1292, 1293, 0, 1294, 2326, 2327, 2329, 0, 0, 0 };
const menu_Poiss linksection(code_data_section) = [_]i16{ 1258, 0, 1259, 1260, 0, 1261, 0, 0, 0, 0, 0, 0, 2321, 0, 0, 0, 0, 0 };
const menu_Printer linksection(code_data_section) = [_]i16{ 2683, 2684, 0, 0, 1712, 1710 };
const menu_REGR linksection(code_data_section) = [_]i16{ 1516, 1433, 1618, 1434, 1643, 1648, 1447, 0, 0, 0, 0, 0, 2662, 2663, 2664, -3086, 1759, 1549 };
const menu_RESETS linksection(code_data_section) = [_]i16{ 2021, 2022, 2054, 2055, 0, 2023, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_RIBBONS linksection(code_data_section) = [_]i16{ 2506, 2513, 2507, 2508, 2509, 2511, 0, 0, 2514, 2515, 2510, 2512, 0, 0, 0, 0, 0, 0 };
const menu_Reg linksection(code_data_section) = [_]i16{ 2336, 2337, 2338, 2339, 2340, 2341, 538, 535, 531, 532, 533, 534, 536, 537, 527, 528, 529, 530, 2342, 2343, 2344, 2345, 2346, 2347, 2348, 2349, 0, 0, 0, 0 };
const menu_SHOW linksection(code_data_section) = [_]i16{};
// The KEYSETS menu exists under OPTION_XFN_1000 or OPTION_FIN12C; no build defines
// OPTION_FIN12C, so its softmenu[] row follows option_xfn_1000.
const menu_KEYSETS linksection(code_data_section) = [_]i16{ (if (built_for_r47) @as(i16, 2048) else 2046), 0, 0, 0, 0, 2023 };
const menu_STAT linksection(code_data_section) = [_]i16{ 433, 1640, 1585, 1673, 1605, 1747, 434, 1642, 1617, 1674, 1607, 1746, 435, 1641, 1667, 1669, 1668, -3113, 1654, 2075, 2074, 2076, 1653, 1616, 0, 2082, 2077, 2078, 0, 2079, 0, 0, 0, 0, 0, 1429 };
const menu_STK linksection(code_data_section) = [_]i16{ 37, 40, 39, 1502, 42, 1428, 1544, 127, 1650, 1651, 1625, 1694, 2595, 0, 0, 0, 0, -3087 };
pub export const menu_SYSFL linksection(code_data_section) = [_]i16{ 524, 2288, 2289, 477, 497, 498, 493, 494, 2299, 523, 2276, 2292, 474, 2253, 2272, 468, 2255, 467, 472, 473, 2257, 465, 2261, 504, 491, 2256, 2286, 2287, 2285, 470, 505, 2252, 2305, 492, 2280, 2281, 2283, 480, 499, 500, 2259, 2258, 2275, 525, 476, 2304, 484, 466, 2273, 2251, 490, 2279, 2282, 2301, 2254, 496, 475, 2260, 2302, 2265, 2266, 2277, 2262, 2296, 481, 2295, 2268, 2271, 2267, 2294, 2297, 2270, 2269, 2263, 2264, 469, 471, 488, 506, 479, 2298, 511, 521, 510, 509, 507, 512, 513, 514, 516, 520, 519, 522, 517, 518, 508, 515, 2274, 2284, 485, 501, 486, 487, 2306, 2307, 463, 2293, 2300, 2308, 2309, 503, 483, 502, 526, 489, 464, 478, 2303, 2278, 495, 2290, 2291, 482 };
const menu_Sf linksection(code_data_section) = [_]i16{ 0, 0, 0, 0, 0, 0 };
const menu_Sf_TOOL linksection(code_data_section) = [_]i16{ 1192, 1690, 1700, 1194, 1193, -3068, 0, 204, 205, 0, 0, 0 };
const menu_Sfdx linksection(code_data_section) = [_]i16{ 1192, 1690, 1700, 1194, 1193, 0, 0, 204, 205, 0, 0, 0 };
const menu_Solver linksection(code_data_section) = [_]i16{ 0, 0, 0, 0, 0, 0 };
const menu_Solver_TOOL linksection(code_data_section) = [_]i16{ 2197, 2370, 2371, 2546, 2545, -3068, 0, 2368, 2369, 0, 0, 0 };
const menu_StdNorml linksection(code_data_section) = [_]i16{ 1278, 0, 1279, 1280, 0, 1281, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_TEST linksection(code_data_section) = [_]i16{ 16, 17, 11, 12, 18, 19, 14, 13, 15, 33, 2850, 2851, 57, 77, 1503, 34, 1504, 56, 2400, 2398, 29, 26, 2397, 2401, 0, 0, 0, 0, 0, 0, 31, 0, 2524, 2525, 0, 2526, 24, 25, 2527, 2528, 27, 113, 22, 23, 2529, 2530, 2531, 2532, 2399, 2396, 28, 32, 30 };
const menu_TRG linksection(code_data_section) = [_]i16{ 1445, 1557, 1480, 1451, 1523, 1775, 115, 119, 117, 116, 118, 0, 1850, 1849, 1909, 1910, 1500, 1540 };
const menu_TRG_C47 linksection(code_data_section) = [_]i16{ 115, 119, 117, 116, 118, 1873, 1500, 1540, 1909, 1910, 1850, 1849, 1445, 1557, 1480, 1451, 1523, 1775 };
const menu_TRG_C47_MORE linksection(code_data_section) = [_]i16{ 115, 119, 117, 76, 74, 79, 1500, 1540, 1775, 83, 81, 85, 78, 75, 80, 84, 82, 86 };
const menu_TRI linksection(code_data_section) = [_]i16{ 115, 119, 117, 76, 74, 79, 1500, 1540, 1775, 83, 81, 85, 78, 75, 80, 84, 82, 86 };
const menu_TVM linksection(code_data_section) = [_]i16{ 1197, 1196, 1200, 1199, 1195, 1402, 2197, 1401, 1448, 1198, 2379, 1403, 1776, 1781, 0, 0, 0, -3011 };
const menu_Tam linksection(code_data_section) = [_]i16{ 539, -3138, 527, 528, 529, 530, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -3112 };
const menu_TamAlpha linksection(code_data_section) = [_]i16{ -3004, -3009, -3010, -3007, 1952, 1953, -3089, 0, 0, 0, 0, 0, 1858, 2029, 2191, 1729, 0, 0 };
const menu_TamCmp linksection(code_data_section) = [_]i16{ 539, -3138, 527, 528, 529, 530, 988, 989, 0, 0, 0, 0, 0, 0, 0, 0, 0, -3112 };
const menu_TamFlag linksection(code_data_section) = [_]i16{ 539, -3128, 527, 528, 529, 530, 0, 0, 0, 0, 0, 0, 2276, 2275, 476, 475, 474, -3063 };
const menu_TamIndirect linksection(code_data_section) = [_]i16{ 0, -3138, 527, 528, 529, 530, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -3112 };
const menu_TamLabel linksection(code_data_section) = [_]i16{ 539, -3109, 822, 534, 2342, 2343, 576, 577, 578, 579, 580, 581, 582, 583, 584, 585, 586, 587 };
const menu_TamLocalLabel linksection(code_data_section) = [_]i16{ 0, -3109, 628, 0, 0, 0 }; // { ITM_NULL, -MNU_PROG, ITM_alpha, ITM_NULL x3 }
const menu_TamLabelOnly linksection(code_data_section) = [_]i16{ 539, -3109, 822, 0, 0, 0 };
const menu_TamMenu linksection(code_data_section) = [_]i16{ 539, -3082, 2415, 2416, 2417, 2418, 0, -3146, 0, 0, 0, 0 };
const menu_TamNonReg linksection(code_data_section) = [_]i16{ 539, 0, 2415, 2416, 2417, 2418 };
const menu_TamNonRegMax linksection(code_data_section) = [_]i16{ 539, 2110, 2415, 2416, 2417, 2418 };
const menu_TamNonRegTrk linksection(code_data_section) = [_]i16{ 539, 2237, 2415, 2416, 2417, 2418, 0, 1919, 0, 0, 0, 0 };
const menu_TamNorm linksection(code_data_section) = [_]i16{ 539, 924, 2415, 2416, 2417, 2418, 0, 2705, 1574, 2706, 1461, 0 };
const menu_TamRcl linksection(code_data_section) = [_]i16{ 539, -3138, 527, 528, 529, 530, 2656, 2657, 2650, 0, 2655, 2654, 2652, 2653, 2647, 2648, 2649, -3112 };
const menu_TamRclTVM linksection(code_data_section) = [_]i16{ 2640, 2641, 2642, 2644, 2643, 0, 0, 2639, 0, 1198, 2379, 0, 539, -3138, 2655, 2654, 0, -3112 };
const menu_TamShuffle linksection(code_data_section) = [_]i16{ 0, 0, 527, 528, 529, 530 };
const menu_TamSto linksection(code_data_section) = [_]i16{ 539, -3138, 527, 528, 529, 530, 2656, 2657, 2650, 2651, 2655, 2654, 2652, 2653, 2647, 2648, 2649, -3112 };
const menu_TamStoTVM linksection(code_data_section) = [_]i16{ 2640, 2641, 2642, 2644, 2643, 0, 0, 2639, 0, 1198, 2379, 0, 539, -3138, 2655, 2654, 0, -3112 };
const menu_TamVarOnly linksection(code_data_section) = [_]i16{ 539, -3138, 0, 0, 0, 0 };
const menu_Timer linksection(code_data_section) = [_]i16{ 1782, 1783, 1784, 1785, 1786, 1778, 2040, 1560, 1779, 1844, 1777, 1429 };
const menu_Uniform linksection(code_data_section) = [_]i16{ 2601, 0, 2602, 2603, 0, 2604, 0, 0, 0, 0, 0, 0, 2333, 2334, 0, 0, 0, 0 };
// The UNITS menu tree. The cells are uniform placeholders: the keyboard maps the
// pressed cell onto the unit and operation, showSoftmenuCurrentPart renders the
// labels from the unit table, and the arrays only set the page count. menu_UNITS is
// the second page of menu_UnitConv cell for cell, and menu_U_FCNS its third page.
const menu_UNITS linksection(code_data_section) = [_]i16{ -3196, -3195, -3197, -3192, -3193, -3194, -3200, -3205, -3203, -3202, -3199, -3198, -3201, -3204, -3207, 0, -3206, -3208 };
const menu_U_LENGTH: [90]i16 linksection(code_data_section) = @splat(3183);
const menu_U_AREA: [54]i16 linksection(code_data_section) = @splat(3183);
const menu_U_VOLUME: [90]i16 linksection(code_data_section) = @splat(3183);
const menu_U_MASS: [72]i16 linksection(code_data_section) = @splat(3183);
const menu_U_TIME: [36]i16 linksection(code_data_section) = @splat(3183);
const menu_U_TEMPERATURE: [18]i16 linksection(code_data_section) = @splat(3183);
const menu_U_PRESSURE: [36]i16 linksection(code_data_section) = @splat(3183);
const menu_U_FORCE: [18]i16 linksection(code_data_section) = @splat(3183);
const menu_U_ENERGY: [36]i16 linksection(code_data_section) = @splat(3183);
const menu_U_POWER: [18]i16 linksection(code_data_section) = @splat(3183);
const menu_U_SPEED: [36]i16 linksection(code_data_section) = @splat(3183);
const menu_U_ANGLE: [36]i16 linksection(code_data_section) = @splat(3183);
const menu_U_ELEC: [36]i16 linksection(code_data_section) = @splat(3183);
const menu_U_STRUCT: [54]i16 linksection(code_data_section) = @splat(3183);
const menu_U_LIGHT: [36]i16 linksection(code_data_section) = @splat(3183);
const menu_U_RADIATION: [18]i16 linksection(code_data_section) = @splat(3183);
const menu_U_VISCOSITY: [18]i16 linksection(code_data_section) = @splat(3183);
const menu_U_PREFIX: [90]i16 linksection(code_data_section) = @splat(3189);
const menu_U_FCNS linksection(code_data_section) = [_]i16{ 3186, 3187, 3184, 3182, 3185, 3188, 3190, -3209, 0, 0, 3212, 3181 };
const menu_UnitConv linksection(code_data_section) = [_]i16{ -3158, -3039, -3042, -3044, -3033, -3043, -3036, -3127, -3034, -3041, -3159, -3160, -3040, -3045, -3084, 0, -3038, -3035, -3196, -3195, -3197, -3192, -3193, -3194, -3200, -3205, -3203, -3202, -3199, -3198, -3201, -3204, -3207, 0, -3206, -3208, 3186, 3187, 3184, 3182, 3185, 3188, 3190, -3209, 0, 0, 3212, 3181 };
const menu_VARS linksection(code_data_section) = [_]i16{ -3091, -3047, -3111, -3013, -3077, -3002, -3026, -3080, -3048, -3131, -3121, -3126 };
// Re-arranged upstream when the 1x4 form arrived: the three STK<->V pairs across
// the top row, their exchange commands under them, and VECtoREG/REGtoVEC moved
// down to make room.
const menu_VECCONV linksection(code_data_section) = [_]i16{ 2475, 2477, 2702, 2703, 1966, 1967, 2495, 0, 2496, 0, 1968, 0, 2493, 2494, 2498, 2497, 2700, 2701 };
const menu_VECT linksection(code_data_section) = [_]i16{ 1850, 2471, 2470, 2496, (if (option_vector) @as(i16, -3140) else 0), (if (built_for_r47) @as(i16, 1428) else 1873), 2704, 1628, 2472, 1745, 1449, 1436, 115, 119, 118, 2479, 2480, 2481, 1850, 1849, 2492, 2495, (if (option_vector) @as(i16, -3140) else 0), (if (built_for_r47) @as(i16, 1428) else 1873), 2704, 1628, 2472, 1745, 1449, 1436, 115, 119, 118, 0, 2490, 2491 };
const menu_Weibl linksection(code_data_section) = [_]i16{ 1268, 0, 1269, 1270, 0, 1271, 0, 0, 0, 0, 0, 0, 2331, 2332, 0, 0, 0, 0 };
const menu_XFN linksection(code_data_section) = [_]i16{ 107, 33, 1477, 1472, 1408, 2083, 1670, 1703, 2385, 1816, 1679, 2597, 1478, 1479, -3092, (if (option_xfn_1000) @as(i16, -3143) else 0), 1416, 1417, 1662, 1663, 1488, 1489, 1664, 1508, 1635, 1636, 1637, 1487, 1661, 1507, -3055, -3093, 1492, 1665, 1466, 1467, 104, 103, 108, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
const menu_XXFCNS linksection(code_data_section) = [_]i16{ 2554, 2555, 2573, 2574, 2575, 2576, 1445, 1557, 2561, 2558, 2559, 2560, 2579, 2582, 2563, 2564, 2565, 2566, (if (built_for_r47) @as(i16, 2583) else 2577), (if (built_for_r47) @as(i16, 2572) else 2562), (if (built_for_r47) @as(i16, 2562) else 2572), (if (built_for_r47) @as(i16, 2571) else 2568), (if (built_for_r47) @as(i16, 2568) else 2567), (if (built_for_r47) @as(i16, 2567) else 2556), (if (built_for_r47) @as(i16, 2580) else 2578), (if (built_for_r47) @as(i16, 2577) else 2571), (if (built_for_r47) @as(i16, 2578) else 2583), (if (built_for_r47) @as(i16, 2584) else 2570), (if (built_for_r47) @as(i16, 2570) else 2569), (if (built_for_r47) @as(i16, 2569) else 2557), 2579, (if (built_for_r47) @as(i16, 0) else 2584), 2581, 2596, (if (built_for_r47) @as(i16, 2556) else 0), (if (built_for_r47) @as(i16, 2557) else 2580), 2588, 2589, 2587, 2586, 2585, 2611, 0, 0, 0, 0, 0, 2610, 1865, 1899, 2552, 0, 0, (if (built_for_r47) @as(i16, 2048) else 2046) };
const menu_YESNO linksection(code_data_section) = [_]i16{ 0, 2245, 0, 0, 2246, 0 };
const menu_NimUnits linksection(code_data_section) = [_]i16{ 589, 640, 588, 586, 562, 556, -3004, -3009, -3010, -3089, 671, 627, 1858, 2029, 2191, 1729, 814, 815 };
const menu_alphaFN linksection(code_data_section) = [_]i16{ 1722, 1660, 2785, 1652, 1655, 1932, 1658, 1659, 1656, 1657, 2543, 2544, 2538, 2539, 2774, 2540, 2541, 2542 };
const menu_alphaMATH linksection(code_data_section) = [_]i16{ 824, 949, 825, 947, 950, 826, 834, 829, 814, 815, 831, 836, 830, 821, 857, 855, 819, 817, 832, 920, 921, 922, 867, 866, 845, 932, 933, 956, 957, 958, 837, 943, 942, 948, 944, 847, 1161, 925, 1149, 927, 2429, 812, 835, 846, 876, 880, 1165, 955, 930, 919, 918, 1155, 644, 1159, 1160, 888, 2032, 1168, 916, 848, 936, 938, 937, 939, 2430, 2431, 627, 905, 909, 910, 2447, 2444, 906, 907, 911, 912, 913, 914, 908, 935, 934, 1167, 1158, 904, 886, 926, 889, 890, 891, 1156, 964, 967, 852, 851, 923, 924, 963, 966, 2421, 1076, 1075, 1077, 962, 965, 903, 1004, 1003, 1006, 2437, 2438, 2439, 797, 799, 2440, 2443, 2441, 796, 798, 800, 2442, 0, 0, 0, 761, 2445, 2446 };
const menu_alphaMisc linksection(code_data_section) = [_]i16{ 1172, 809, 828, 812, 811, 813, 808, 810, 839, 885, 840, 841, 838, 853, 820, 818, 823, 822, 807, 827, 893, 895, 892, 894, 897, 1164, 2433, 2435, 2432, 2434, 898, 1171, 1169, 1154, 1157, 1163, 981, 896, 2427, 2428, 844, 850, 1174, 1173, 842, 941, 919, 816, 1007, 837, 960, 959, 1001, 980, 977, 975, 961, 901, 899, 900, 1152, 1170, 1073, 1074, 979, 978, 991, 879, 880, 1153, 1148, 2436, 1144, 1145, 1146, 1147, 1151, 1162, 982, 983, 0, 0, 0, 0, 3541, 3542, 3543, 3544, 3545, 3546, 3547, 3548, 3559, 3560, 3561, 3562, 3563, 3564, 3565, 3566, 3567, 3568, 3609, 3615, 3569, 3570, 3571, 3572, 3573, 3574, 3575, 3576, 3577, 3578, 3579, 3580, 3614, 3551, 3552, 3553, 3554, 3555, 3556, 3557, 3558, 3549, 3550, 0, 0, 0, 0, 0, 3581, 3582, 3583, 3584, 3585, 3586, 3587, 3588, 3589, 3590, 3591, 3592, 3595, 3600, 3597, 3594, 3610, 3611, 3596, 3599, 3598, 3593, 3612, 3613, 3601, 3602, 3603, 3604, 3605, 3606, 3607, 0, 0, 0, 0, 0, 3608, 0, 0, 0, 0, 0 };
pub export const menu_alpha_INTL linksection(code_data_section) = [_]i16{ 667, 665, 670, 669, 668, 671, 672, 664, 666, 673, 676, 674, 675, 678, 677, 682, 680, 684, 683, 679, 681, 858, 685, 860, 686, 690, 688, 692, 691, 687, 689, 693, 694, 697, 698, 696, 701, 699, 700, 705, 703, 708, 707, 706, 709, 702, 704, 710, 862, 863, 712, 714, 713, 711, 716, 715, 720, 718, 723, 721, 722, 717, 719, 724, 864, 725, 727, 726, 728, 729, 731, 730 };
pub export const menu_alpha_intl linksection(code_data_section) = [_]i16{ 735, 733, 738, 737, 736, 739, 740, 732, 734, 741, 744, 742, 743, 746, 745, 750, 748, 752, 751, 747, 749, 859, 753, 861, 754, 759, 757, 761, 760, 756, 758, 762, 764, 766, 767, 765, 770, 768, 769, 774, 772, 777, 776, 775, 778, 771, 773, 779, 781, 780, 783, 785, 784, 782, 787, 786, 791, 789, 794, 792, 793, 788, 790, 795, 865, 796, 801, 800, 802, 803, 805, 804 };
const menu_alpha_omega linksection(code_data_section) = [_]i16{ 628, 629, 630, 631, 632, 1846, 633, 634, 635, 636, 638, 639, 640, 641, 642, 643, 644, 1845, 645, 646, 660, 647, 648, 650, 651, 652, 653, 1847, 0, 0, 654, 655, 656, 657, 658, 0, 637, 659, 661, 649, 662, 663 };
const menu_chi2 linksection(code_data_section) = [_]i16{ 1273, 0, 1274, 1275, 0, 1276, 0, 0, 0, 0, 0, 0, 2320, 0, 0, 0, 0, 0 };
const menu_t linksection(code_data_section) = [_]i16{ 1263, 0, 1264, 1265, 0, 1266, 0, 0, 0, 0, 0, 0, 2320, 0, 0, 0, 0, 0 };
pub export const softmenu linksection(code_data_section) = [_]softmenu_t{
    .{ .menuItem = -3090, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3089, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3110, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3138, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3109, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3080, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3126, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3048, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3131, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3013, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3121, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3077, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3111, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3047, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3091, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3026, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3002, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3088, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3147, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3052, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -1520, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -3146, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -2948, .numItems = @as(i16, @intCast(menu_TamFlag.len)), .softkeyItem = &menu_TamFlag },
    .{ .menuItem = -3128, .numItems = @as(i16, @intCast(menu_SYSFL.len)), .softkeyItem = &menu_SYSFL },
    .{ .menuItem = -3007, .numItems = @as(i16, @intCast(menu_alpha_INTL.len)), .softkeyItem = &menu_alpha_INTL },
    .{ .menuItem = -3008, .numItems = @as(i16, @intCast(menu_alpha_intl.len)), .softkeyItem = &menu_alpha_intl },
    .{ .menuItem = -3000, .numItems = @as(i16, @intCast(menu_ADV.len)), .softkeyItem = &menu_ADV },
    .{ .menuItem = -3118, .numItems = @as(i16, @intCast(menu_Sfdx.len)), .softkeyItem = &menu_Sfdx },
    .{ .menuItem = -3018, .numItems = @as(i16, @intCast(menu_BITS.len)), .softkeyItem = &menu_BITS },
    .{ .menuItem = -3024, .numItems = @as(i16, @intCast(menu_CLK.len)), .softkeyItem = &menu_CLK },
    .{ .menuItem = -3025, .numItems = @as(i16, @intCast(menu_CLR.len)), .softkeyItem = &menu_CLR },
    .{ .menuItem = -3046, .numItems = @as(i16, @intCast(menu_CPX.len)), .softkeyItem = &menu_CPX },
    .{ .menuItem = -3051, .numItems = @as(i16, @intCast(menu_DISP.len)), .softkeyItem = &menu_DISP },
    .{ .menuItem = -3057, .numItems = @as(i16, @intCast(menu_EQN.len)), .softkeyItem = &menu_EQN },
    .{ .menuItem = -2997, .numItems = @as(i16, @intCast(menu_1stDeriv.len)), .softkeyItem = &menu_1stDeriv },
    .{ .menuItem = -2998, .numItems = @as(i16, @intCast(menu_2ndDeriv.len)), .softkeyItem = &menu_2ndDeriv },
    .{ .menuItem = -3116, .numItems = @as(i16, @intCast(menu_Sf.len)), .softkeyItem = &menu_Sf },
    .{ .menuItem = -3122, .numItems = @as(i16, @intCast(menu_Solver.len)), .softkeyItem = &menu_Solver },
    .{ .menuItem = -3058, .numItems = @as(i16, @intCast(menu_EXP.len)), .softkeyItem = &menu_EXP },
    .{ .menuItem = -3135, .numItems = @as(i16, @intCast(menu_TRI.len)), .softkeyItem = &menu_TRI },
    .{ .menuItem = -3061, .numItems = @as(i16, @intCast(menu_FIN.len)), .softkeyItem = &menu_FIN },
    .{ .menuItem = -3136, .numItems = @as(i16, @intCast(menu_TVM.len)), .softkeyItem = &menu_TVM },
    .{ .menuItem = -3062, .numItems = @as(i16, @intCast(menu_FLAGS.len)), .softkeyItem = &menu_FLAGS },
    .{ .menuItem = -3072, .numItems = @as(i16, @intCast(menu_INFO.len)), .softkeyItem = &menu_INFO },
    .{ .menuItem = -3074, .numItems = @as(i16, @intCast(menu_INTS.len)), .softkeyItem = &menu_INTS },
    .{ .menuItem = -3078, .numItems = @as(i16, @intCast(menu_LOOP.len)), .softkeyItem = &menu_LOOP },
    .{ .menuItem = -3081, .numItems = @as(i16, @intCast(menu_MATX.len)), .softkeyItem = &menu_MATX },
    .{ .menuItem = -3120, .numItems = @as(i16, @intCast(menu_M_SIM_Q.len)), .softkeyItem = &menu_M_SIM_Q },
    .{ .menuItem = -3079, .numItems = @as(i16, @intCast(menu_M_EDIT.len)), .softkeyItem = &menu_M_EDIT },
    .{ .menuItem = -3085, .numItems = @as(i16, @intCast(menu_MODE.len)), .softkeyItem = &menu_MODE },
    .{ .menuItem = -3094, .numItems = @as(i16, @intCast(menu_PARTS.len)), .softkeyItem = &menu_PARTS },
    .{ .menuItem = -3108, .numItems = @as(i16, @intCast(menu_PROB.len)), .softkeyItem = &menu_PROB },
    .{ .menuItem = -2989, .numItems = @as(i16, @intCast(menu_t.len)), .softkeyItem = &menu_t },
    .{ .menuItem = -2980, .numItems = @as(i16, @intCast(menu_F.len)), .softkeyItem = &menu_F },
    .{ .menuItem = -2976, .numItems = @as(i16, @intCast(menu_chi2.len)), .softkeyItem = &menu_chi2 },
    .{ .menuItem = -2985, .numItems = @as(i16, @intCast(menu_Norml.len)), .softkeyItem = &menu_Norml },
    .{ .menuItem = -1520, .numItems = 0, .softkeyItem = null },
    .{ .menuItem = -2975, .numItems = @as(i16, @intCast(menu_Cauch.len)), .softkeyItem = &menu_Cauch },
    .{ .menuItem = -2979, .numItems = @as(i16, @intCast(menu_Expon.len)), .softkeyItem = &menu_Expon },
    .{ .menuItem = -2984, .numItems = @as(i16, @intCast(menu_Logis.len)), .softkeyItem = &menu_Logis },
    .{ .menuItem = -2991, .numItems = @as(i16, @intCast(menu_Weibl.len)), .softkeyItem = &menu_Weibl },
    .{ .menuItem = -2974, .numItems = @as(i16, @intCast(menu_Binom.len)), .softkeyItem = &menu_Binom },
    .{ .menuItem = -2981, .numItems = @as(i16, @intCast(menu_Geom.len)), .softkeyItem = &menu_Geom },
    .{ .menuItem = -2983, .numItems = @as(i16, @intCast(menu_Hyper.len)), .softkeyItem = &menu_Hyper },
    .{ .menuItem = -2982, .numItems = @as(i16, @intCast(menu_GEV.len)), .softkeyItem = &menu_GEV },
    .{ .menuItem = -2987, .numItems = @as(i16, @intCast(menu_Poiss.len)), .softkeyItem = &menu_Poiss },
    .{ .menuItem = -3096, .numItems = @as(i16, @intCast(menu_PFN_1.len)), .softkeyItem = &menu_PFN_1 },
    .{ .menuItem = -3097, .numItems = @as(i16, @intCast(menu_PFN_2.len)), .softkeyItem = &menu_PFN_2 },
    .{ .menuItem = -3124, .numItems = @as(i16, @intCast(menu_STAT.len)), .softkeyItem = &menu_STAT },
    .{ .menuItem = -3103, .numItems = @as(i16, @intCast(menu_PLOTTING.len)), .softkeyItem = &menu_PLOTTING },
    .{ .menuItem = -3068, .numItems = @as(i16, @intCast(menu_GRAPHS.len)), .softkeyItem = &menu_GRAPHS },
    .{ .menuItem = -3101, .numItems = @as(i16, @intCast(menu_PLOT_SCATR.len)), .softkeyItem = &menu_PLOT_SCATR },
    .{ .menuItem = -3099, .numItems = @as(i16, @intCast(menu_PLOT_LR.len)), .softkeyItem = &menu_PLOT_LR },
    .{ .menuItem = -3071, .numItems = @as(i16, @intCast(menu_HPLOT.len)), .softkeyItem = &menu_HPLOT },
    .{ .menuItem = -3069, .numItems = @as(i16, @intCast(menu_HIST.len)), .softkeyItem = &menu_HIST },
    .{ .menuItem = -3125, .numItems = @as(i16, @intCast(menu_STK.len)), .softkeyItem = &menu_STK },
    .{ .menuItem = -3129, .numItems = @as(i16, @intCast(menu_TEST.len)), .softkeyItem = &menu_TEST },
    .{ .menuItem = -3142, .numItems = @as(i16, @intCast(menu_XFN.len)), .softkeyItem = &menu_XFN },
    .{ .menuItem = -3093, .numItems = @as(i16, @intCast(menu_Orthog.len)), .softkeyItem = &menu_Orthog },
    .{ .menuItem = -3055, .numItems = @as(i16, @intCast(menu_Ellipt.len)), .softkeyItem = &menu_Ellipt },
    .{ .menuItem = -3022, .numItems = @as(i16, @intCast(menu_CATALOG.len)), .softkeyItem = &menu_CATALOG },
    .{ .menuItem = -3023, .numItems = @as(i16, @intCast(menu_CHARS.len)), .softkeyItem = &menu_CHARS },
    .{ .menuItem = -3139, .numItems = @as(i16, @intCast(menu_VARS.len)), .softkeyItem = &menu_VARS },
    .{ .menuItem = -3004, .numItems = @as(i16, @intCast(menu_ALPHA_OMEGA.len)), .softkeyItem = &menu_ALPHA_OMEGA },
    .{ .menuItem = -3005, .numItems = @as(i16, @intCast(menu_alpha_omega.len)), .softkeyItem = &menu_alpha_omega },
    .{ .menuItem = -3059, .numItems = @as(i16, @intCast(menu_FCNS.len)), .softkeyItem = &menu_FCNS },
    .{ .menuItem = -3009, .numItems = @as(i16, @intCast(menu_alphaMATH.len)), .softkeyItem = &menu_alphaMATH },
    .{ .menuItem = -3010, .numItems = @as(i16, @intCast(menu_alphaMisc.len)), .softkeyItem = &menu_alphaMisc },
    .{ .menuItem = -3006, .numItems = @as(i16, @intCast(menu_alphaFN.len)), .softkeyItem = &menu_alphaFN },
    .{ .menuItem = -3012, .numItems = @as(i16, @intCast(menu_AngleConv_43S.len)), .softkeyItem = &menu_AngleConv_43S },
    .{ .menuItem = -3137, .numItems = @as(i16, @intCast(menu_UnitConv.len)), .softkeyItem = &menu_UnitConv },
    .{ .menuItem = -3036, .numItems = @as(i16, @intCast(menu_ConvE.len)), .softkeyItem = &menu_ConvE },
    .{ .menuItem = -3040, .numItems = @as(i16, @intCast(menu_ConvP.len)), .softkeyItem = &menu_ConvP },
    .{ .menuItem = -3037, .numItems = @as(i16, @intCast(menu_ConvFP.len)), .softkeyItem = &menu_ConvFP },
    .{ .menuItem = -3039, .numItems = @as(i16, @intCast(menu_ConvM.len)), .softkeyItem = &menu_ConvM },
    .{ .menuItem = -3044, .numItems = @as(i16, @intCast(menu_ConvX.len)), .softkeyItem = &menu_ConvX },
    .{ .menuItem = -3043, .numItems = @as(i16, @intCast(menu_ConvV.len)), .softkeyItem = &menu_ConvV },
    .{ .menuItem = -3033, .numItems = @as(i16, @intCast(menu_ConvA.len)), .softkeyItem = &menu_ConvA },
    .{ .menuItem = -3041, .numItems = @as(i16, @intCast(menu_ConvS.len)), .softkeyItem = &menu_ConvS },
    .{ .menuItem = -3034, .numItems = @as(i16, @intCast(menu_ConvAng.len)), .softkeyItem = &menu_ConvAng },
    .{ .menuItem = -3038, .numItems = @as(i16, @intCast(menu_ConvHum.len)), .softkeyItem = &menu_ConvHum },
    .{ .menuItem = -3045, .numItems = @as(i16, @intCast(menu_ConvYmmv.len)), .softkeyItem = &menu_ConvYmmv },
    .{ .menuItem = -3027, .numItems = @as(i16, @intCast(menu_CONST.len)), .softkeyItem = &menu_CONST },
    .{ .menuItem = -3075, .numItems = @as(i16, @intCast(menu_IO.len)), .softkeyItem = &menu_IO },
    .{ .menuItem = -3106, .numItems = @as(i16, @intCast(menu_PRINT.len)), .softkeyItem = &menu_PRINT },
    .{ .menuItem = -2945, .numItems = @as(i16, @intCast(menu_Tam.len)), .softkeyItem = &menu_Tam },
    .{ .menuItem = -2947, .numItems = @as(i16, @intCast(menu_TamCmp.len)), .softkeyItem = &menu_TamCmp },
    .{ .menuItem = -2961, .numItems = @as(i16, @intCast(menu_TamSto.len)), .softkeyItem = &menu_TamSto },
    .{ .menuItem = -3112, .numItems = @as(i16, @intCast(menu_Reg.len)), .softkeyItem = &menu_Reg },
    .{ .menuItem = -2960, .numItems = @as(i16, @intCast(menu_TamShuffle.len)), .softkeyItem = &menu_TamShuffle },
    .{ .menuItem = -2950, .numItems = @as(i16, @intCast(menu_TamLabel.len)), .softkeyItem = &menu_TamLabel },
    .{ .menuItem = -3056, .numItems = @as(i16, @intCast(menu_Eim.len)), .softkeyItem = &menu_Eim },
    .{ .menuItem = -3130, .numItems = @as(i16, @intCast(menu_Timer.len)), .softkeyItem = &menu_Timer },
    .{ .menuItem = -1455, .numItems = @as(i16, @intCast(menu_DELITM.len)), .softkeyItem = &menu_DELITM },
    .{ .menuItem = -3014, .numItems = @as(i16, @intCast(menu_ASN_N.len)), .softkeyItem = &menu_ASN_N },
    .{ .menuItem = -3076, .numItems = @as(i16, @intCast(menu_KEYS.len)), .softkeyItem = &menu_KEYS },
    .{ .menuItem = -3035, .numItems = @as(i16, @intCast(menu_ConvChef.len)), .softkeyItem = &menu_ConvChef },
    .{ .menuItem = -3100, .numItems = @as(i16, @intCast(menu_PLOTFUNC.len)), .softkeyItem = &menu_PLOTFUNC },
    .{ .menuItem = -3003, .numItems = @as(i16, @intCast(menu_ALPHA.len)), .softkeyItem = &menu_ALPHA },
    .{ .menuItem = -3016, .numItems = @as(i16, @intCast(menu_BASE.len)), .softkeyItem = &menu_BASE },
    .{ .menuItem = -3053, .numItems = @as(i16, @intCast(menu_EE.len)), .softkeyItem = &menu_EE },
    .{ .menuItem = -2958, .numItems = @as(i16, @intCast(menu_TamRcl.len)), .softkeyItem = &menu_TamRcl },
    .{ .menuItem = -3134, .numItems = @as(i16, @intCast(menu_TRG.len)), .softkeyItem = &menu_TRG },
    .{ .menuItem = -3104, .numItems = @as(i16, @intCast(menu_PREF.len)), .softkeyItem = &menu_PREF },
    .{ .menuItem = -3113, .numItems = @as(i16, @intCast(menu_REGR.len)), .softkeyItem = &menu_REGR },
    .{ .menuItem = -3086, .numItems = @as(i16, @intCast(menu_MODEL.len)), .softkeyItem = &menu_MODEL },
    .{ .menuItem = -3084, .numItems = @as(i16, @intCast(menu_Misc.len)), .softkeyItem = &menu_Misc },
    .{ .menuItem = -2988, .numItems = @as(i16, @intCast(menu_StdNorml.len)), .softkeyItem = &menu_StdNorml },
    .{ .menuItem = -2946, .numItems = @as(i16, @intCast(menu_TamAlpha.len)), .softkeyItem = &menu_TamAlpha },
    .{ .menuItem = -3132, .numItems = @as(i16, @intCast(menu_TRG_C47.len)), .softkeyItem = &menu_TRG_C47 },
    .{ .menuItem = -3133, .numItems = @as(i16, @intCast(menu_TRG_C47_MORE.len)), .softkeyItem = &menu_TRG_C47_MORE },
    .{ .menuItem = -2954, .numItems = @as(i16, @intCast(menu_TamNonReg.len)), .softkeyItem = &menu_TamNonReg },
    .{ .menuItem = -2949, .numItems = @as(i16, @intCast(menu_TamIndirect.len)), .softkeyItem = &menu_TamIndirect },
    .{ .menuItem = -3020, .numItems = @as(i16, @intCast(menu_BLUE_C47.len)), .softkeyItem = &menu_BLUE_C47 },
    .{ .menuItem = -3064, .numItems = @as(i16, @intCast(menu_GAP_L.len)), .softkeyItem = &menu_GAP_L },
    .{ .menuItem = -3066, .numItems = @as(i16, @intCast(menu_GAP_RX.len)), .softkeyItem = &menu_GAP_RX },
    .{ .menuItem = -3065, .numItems = @as(i16, @intCast(menu_GAP_R.len)), .softkeyItem = &menu_GAP_R },
    .{ .menuItem = -3105, .numItems = @as(i16, @intCast(menu_PREFIX.len)), .softkeyItem = &menu_PREFIX },
    .{ .menuItem = -3127, .numItems = @as(i16, @intCast(menu_ConvStruct.len)), .softkeyItem = &menu_ConvStruct },
    .{ .menuItem = -3114, .numItems = @as(i16, @intCast(menu_RESETS.len)), .softkeyItem = &menu_RESETS },
    .{ .menuItem = -3115, .numItems = @as(i16, @intCast(menu_RIBBONS.len)), .softkeyItem = &menu_RIBBONS },
    .{ .menuItem = -3073, .numItems = @as(i16, @intCast(menu_Inl_Tst.len)), .softkeyItem = &menu_Inl_Tst },
    .{ .menuItem = -3049, .numItems = @as(i16, @intCast(menu_DELETE.len)), .softkeyItem = &menu_DELETE },
    .{ .menuItem = -3144, .numItems = @as(i16, @intCast(menu_YESNO.len)), .softkeyItem = &menu_YESNO },
    .{ .menuItem = -2977, .numItems = @as(i16, @intCast(menu_DISTR.len)), .softkeyItem = &menu_DISTR },
    .{ .menuItem = -3063, .numItems = @as(i16, @intCast(menu_Flg.len)), .softkeyItem = &menu_Flg },
    .{ .menuItem = -3119, .numItems = @as(i16, @intCast(menu_SHOW.len)), .softkeyItem = &menu_SHOW },
    .{ .menuItem = -3123, .numItems = @as(i16, @intCast(menu_Solver_TOOL.len)), .softkeyItem = &menu_Solver_TOOL },
    .{ .menuItem = -3117, .numItems = @as(i16, @intCast(menu_Sf_TOOL.len)), .softkeyItem = &menu_Sf_TOOL },
    .{ .menuItem = -3021, .numItems = @as(i16, @intCast(menu_CASHFL.len)), .softkeyItem = &menu_CASHFL },
    .{ .menuItem = -3011, .numItems = @as(i16, @intCast(menu_AMORT.len)), .softkeyItem = &menu_AMORT },
    .{ .menuItem = -3067, .numItems = @as(i16, @intCast(menu_Grapher.len)), .softkeyItem = &menu_Grapher },
    .{ .menuItem = -3015, .numItems = @as(i16, @intCast(menu_AUDIO.len)), .softkeyItem = &menu_AUDIO },
    .{ .menuItem = -2955, .numItems = @as(i16, @intCast(menu_TamNonRegMax.len)), .softkeyItem = &menu_TamNonRegMax },
    .{ .menuItem = -3098, .numItems = @as(i16, @intCast(menu_PFN_3.len)), .softkeyItem = &menu_PFN_3 },
    .{ .menuItem = -2953, .numItems = @as(i16, @intCast(menu_TamMenu.len)), .softkeyItem = &menu_TamMenu },
    .{ .menuItem = -3092, .numItems = @as(i16, @intCast(menu_NUMTHEORY.len)), .softkeyItem = &menu_NUMTHEORY },
    .{ .menuItem = -3102, .numItems = @as(i16, @intCast(menu_PLOT_STAT.len)), .softkeyItem = &menu_PLOT_STAT },
    .{ .menuItem = -2956, .numItems = @as(i16, @intCast(menu_TamNonRegTrk.len)), .softkeyItem = &menu_TamNonRegTrk },
    .{ .menuItem = -2986, .numItems = @as(i16, @intCast(menu_Pareto.len)), .softkeyItem = &menu_Pareto },
    .{ .menuItem = -3140, .numItems = @as(i16, @intCast(menu_VECCONV.len)), .softkeyItem = &menu_VECCONV },
    .{ .menuItem = -3019, .numItems = @as(i16, @intCast(menu_BITSET.len)), .softkeyItem = &menu_BITSET },
    .{ .menuItem = -3001, .numItems = @as(i16, @intCast(menu_AIMCATALOG.len)), .softkeyItem = &menu_AIMCATALOG },
    .{ .menuItem = -3054, .numItems = @as(i16, @intCast(menu_EIMCATALOG.len)), .softkeyItem = &menu_EIMCATALOG },
    .{ .menuItem = -3060, .numItems = @as(i16, @intCast(menu_FCNS_EIM.len)), .softkeyItem = &menu_FCNS_EIM },
    .{ .menuItem = -3143, .numItems = @as(i16, @intCast(menu_XXFCNS.len)), .softkeyItem = &menu_XXFCNS },
    .{ .menuItem = -3087, .numItems = @as(i16, @intCast(menu_MULTSTK.len)), .softkeyItem = &menu_MULTSTK },
    .{ .menuItem = -2951, .numItems = @as(i16, @intCast(menu_TamLabelOnly.len)), .softkeyItem = &menu_TamLabelOnly },
    .{ .menuItem = -2963, .numItems = @as(i16, @intCast(menu_TamVarOnly.len)), .softkeyItem = &menu_TamVarOnly },
    .{ .menuItem = -2990, .numItems = @as(i16, @intCast(menu_Uniform.len)), .softkeyItem = &menu_Uniform },
    .{ .menuItem = -2978, .numItems = @as(i16, @intCast(menu_DisUniform.len)), .softkeyItem = &menu_DisUniform },
    .{ .menuItem = -3050, .numItems = @as(i16, @intCast(menu_Dev.len)), .softkeyItem = &menu_Dev },
    .{ .menuItem = -2962, .numItems = @as(i16, @intCast(menu_TamStoTVM.len)), .softkeyItem = &menu_TamStoTVM },
    .{ .menuItem = -2959, .numItems = @as(i16, @intCast(menu_TamRclTVM.len)), .softkeyItem = &menu_TamRclTVM },
    .{ .menuItem = -3042, .numItems = @as(i16, @intCast(menu_ConvTemp.len)), .softkeyItem = &menu_ConvTemp },
    .{ .menuItem = -3107, .numItems = @as(i16, @intCast(menu_Printer.len)), .softkeyItem = &menu_Printer },
    .{ .menuItem = -3141, .numItems = @as(i16, @intCast(menu_VECT.len)), .softkeyItem = &menu_VECT },
    .{ .menuItem = -2957, .numItems = @as(i16, @intCast(menu_TamNorm.len)), .softkeyItem = &menu_TamNorm },
    .{ .menuItem = -3017, .numItems = @as(i16, @intCast(menu_Base2.len)), .softkeyItem = &menu_Base2 },
    .{ .menuItem = -2999, .numItems = @as(i16, @intCast(menu_42.len)), .softkeyItem = &menu_42 },
    .{ .menuItem = -3032, .numItems = @as(i16, @intCast(menu_ConvSection.len)), .softkeyItem = &menu_ConvSection },
    .{ .menuItem = -3030, .numItems = @as(i16, @intCast(menu_ConvMaterial.len)), .softkeyItem = &menu_ConvMaterial },
    .{ .menuItem = -3028, .numItems = @as(i16, @intCast(menu_CONV_FLoad.len)), .softkeyItem = &menu_CONV_FLoad },
    .{ .menuItem = -3029, .numItems = @as(i16, @intCast(menu_CONV_MLoad.len)), .softkeyItem = &menu_CONV_MLoad },
    .{ .menuItem = -3031, .numItems = @as(i16, @intCast(menu_CONV_PLoad.len)), .softkeyItem = &menu_CONV_PLoad },
    .{ .menuItem = -2952, .numItems = @as(i16, @intCast(menu_TamLocalLabel.len)), .softkeyItem = &menu_TamLocalLabel },
    .{ .menuItem = -3145, .numItems = @as(i16, @intCast(menu_POLY.len)), .softkeyItem = &menu_POLY },
    .{ .menuItem = -3082, .numItems = @as(i16, @intCast(menu_MENUS.len)), .softkeyItem = &menu_MENUS },
    .{ .menuItem = -3083, .numItems = @as(i16, @intCast(menu_MENUS.len)), .softkeyItem = &menu_MENUS },
    .{ .menuItem = -2923, .numItems = @as(i16, @intCast(menu_STRUCTPGM.len)), .softkeyItem = &menu_STRUCTPGM },
    .{ .menuItem = -3152, .numItems = @as(i16, @intCast(menu_RMODE.len)), .softkeyItem = &menu_RMODE },
    .{ .menuItem = -3156, .numItems = @as(i16, @intCast(menu_DRM.len)), .softkeyItem = &menu_DRM },
    .{ .menuItem = -3157, .numItems = @as(i16, @intCast(menu_RNDMODES.len)), .softkeyItem = &menu_RNDMODES },
    .{ .menuItem = -3153, .numItems = @as(i16, @intCast(menu_EEXPFX.len)), .softkeyItem = &menu_EEXPFX },
} ++ (if (option_drg_cfg) [_]softmenu_t{
    .{ .menuItem = -3154, .numItems = @as(i16, @intCast(menu_DRG.len)), .softkeyItem = &menu_DRG },
} else [_]softmenu_t{}) ++ [_]softmenu_t{
    .{ .menuItem = -3168, .numItems = @as(i16, @intCast(menu_USB.len)), .softkeyItem = &menu_USB },
} ++ (if (option_xfn_1000) [_]softmenu_t{
    .{ .menuItem = -3155, .numItems = @as(i16, @intCast(menu_KEYSETS.len)), .softkeyItem = &menu_KEYSETS },
} else [_]softmenu_t{}) ++ [_]softmenu_t{
    .{ .menuItem = -3191, .numItems = @as(i16, @intCast(menu_UNITS.len)), .softkeyItem = &menu_UNITS },
    .{ .menuItem = -3192, .numItems = @as(i16, @intCast(menu_U_LENGTH.len)), .softkeyItem = &menu_U_LENGTH },
    .{ .menuItem = -3193, .numItems = @as(i16, @intCast(menu_U_AREA.len)), .softkeyItem = &menu_U_AREA },
    .{ .menuItem = -3195, .numItems = @as(i16, @intCast(menu_U_MASS.len)), .softkeyItem = &menu_U_MASS },
    .{ .menuItem = -3196, .numItems = @as(i16, @intCast(menu_U_TIME.len)), .softkeyItem = &menu_U_TIME },
    .{ .menuItem = -3198, .numItems = @as(i16, @intCast(menu_U_PRESSURE.len)), .softkeyItem = &menu_U_PRESSURE },
    .{ .menuItem = -3200, .numItems = @as(i16, @intCast(menu_U_ENERGY.len)), .softkeyItem = &menu_U_ENERGY },
    .{ .menuItem = -3202, .numItems = @as(i16, @intCast(menu_U_SPEED.len)), .softkeyItem = &menu_U_SPEED },
    .{ .menuItem = -3205, .numItems = @as(i16, @intCast(menu_U_STRUCT.len)), .softkeyItem = &menu_U_STRUCT },
    .{ .menuItem = -3204, .numItems = @as(i16, @intCast(menu_U_ELEC.len)), .softkeyItem = &menu_U_ELEC },
    .{ .menuItem = -3209, .numItems = @as(i16, @intCast(menu_U_PREFIX.len)), .softkeyItem = &menu_U_PREFIX },
    .{ .menuItem = -3194, .numItems = @as(i16, @intCast(menu_U_VOLUME.len)), .softkeyItem = &menu_U_VOLUME },
    .{ .menuItem = -3197, .numItems = @as(i16, @intCast(menu_U_TEMPERATURE.len)), .softkeyItem = &menu_U_TEMPERATURE },
    .{ .menuItem = -3199, .numItems = @as(i16, @intCast(menu_U_FORCE.len)), .softkeyItem = &menu_U_FORCE },
    .{ .menuItem = -3201, .numItems = @as(i16, @intCast(menu_U_POWER.len)), .softkeyItem = &menu_U_POWER },
    .{ .menuItem = -3203, .numItems = @as(i16, @intCast(menu_U_ANGLE.len)), .softkeyItem = &menu_U_ANGLE },
    .{ .menuItem = -3206, .numItems = @as(i16, @intCast(menu_U_LIGHT.len)), .softkeyItem = &menu_U_LIGHT },
    .{ .menuItem = -3207, .numItems = @as(i16, @intCast(menu_U_RADIATION.len)), .softkeyItem = &menu_U_RADIATION },
    .{ .menuItem = -3208, .numItems = @as(i16, @intCast(menu_U_VISCOSITY.len)), .softkeyItem = &menu_U_VISCOSITY },
    .{ .menuItem = -3210, .numItems = @as(i16, @intCast(menu_U_FCNS.len)), .softkeyItem = &menu_U_FCNS },
    .{ .menuItem = -3211, .numItems = @as(i16, @intCast(menu_NimUnits.len)), .softkeyItem = &menu_NimUnits },
    .{ .menuItem = -3158, .numItems = @as(i16, @intCast(menu_ConvTime.len)), .softkeyItem = &menu_ConvTime },
    .{ .menuItem = -3159, .numItems = @as(i16, @intCast(menu_ConvForce.len)), .softkeyItem = &menu_ConvForce },
    .{ .menuItem = -3160, .numItems = @as(i16, @intCast(menu_ConvPress.len)), .softkeyItem = &menu_ConvPress },
    .{ .menuItem = 0, .numItems = 0, .softkeyItem = null },
};
// dynamicSoftmenu is a MUTABLE RAM global in C (softmenus.c:1164, written at
// runtime by _dynmenuConstructUser etc.), NOT a TO_QSPI const. It must stay in
// the normal writable data section -- code_data_section is read-only
// (__DATA_CONST on macOS / .text on Windows+Linux), so writing to it there
// faults (EXC_BAD_ACCESS code=2 on macOS, access violation on Windows).
pub export var dynamicSoftmenu = [_]dynamicSoftmenu_t{
    .{ .menuItem = -3090, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3089, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3110, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3138, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3109, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3080, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3126, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3048, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3131, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3013, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3121, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3077, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3111, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3047, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3091, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3026, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3002, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3088, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3147, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3052, .numItems = 0, .menuContent = null },
    .{ .menuItem = -1520, .numItems = 0, .menuContent = null },
    .{ .menuItem = -3146, .numItems = 0, .menuContent = null },
};

// Additional probe-resolved constants for function bodies.
const MNU_M_EDIT = 3079;
const MNU_TAMALPHA = 2946;

const DO_compress = 1;
const nocompress = 0; // screen.h
const NO_raise = 0;
const NO_Show = 1;
const DO_Show = 0;
const NO_Bold = 0;
const NO_LF = 0;
const CATALOG_aint = 6;
const FLAG_CPXj = 32773;
const FLAG_MNUp1 = 32854;
const FLAG_MULTx = 32795;
const ITM_3x1TOSTK = 2041;
const ITM_BITSp2 = 2553;
const ITM_CLKp2 = 2500;
const ITM_PLTf = 2734;
const ITM_PLTFCNS = 2852;
const ITM_CPXexV = 2492;
const ITM_Ek = 1727;
const ITM_Ephik = 1764;
const ITM_Fphik = 1763;
const ITM_Kk = 1726;
const ITM_KtoM = 2104;
const ITM_Lm = 1505;
const ITM_LmALPHA = 1506;
const ITM_MtoK = 2105;
const ITM_MtoTH = 2598;
const ITM_PInk = 1728;
const ITM_Pn = 1550;
const ITM_SIGMAk = 2411;
const ITM_SIGMAp1 = 2412;
const ITM_SIGMApk = 2413;
const ITM_STKTO3x1 = 1931;
const ITM_STORCL_CPERonA = 2646;
const ITM_STORCL_IP = 2639;
const ITM_STORCL_IPonA = 2641;
const ITM_STORCL_PPERonA = 2645;
const ITM_THtoM = 2599;
const ITM_Tn = 1623;
const ITM_Un = 1627;
const ITM_V3toCYL = 2470;
const ITM_V3toSPH = 2471;
const ITM_ZETAphik = 1765;
const ITM_am = 1584;
const ITM_chi2M1 = 1276;
const ITM_chi2Px = 1273;
const ITM_chi2ux = 1275;
const ITM_chi2x = 1274;
const ITM_cn = 1683;
const ITM_dn = 1684;
const ITM_sn = 1682;
const ITM_stkexV2 = 2495;
const ITM_stkexV3 = 2496;
const MNU_MyMenu = 3090;
const RESERVED_VARIABLE_ACC = 2031;
const VAR_CPERonA = 2379;
const VAR_IPonA = 1196;
const VAR_Ip = 1401;
const VAR_PPERonA = 1198;

// ---------------------------------------------------------------------------
// Small C-macro helpers reproduced inline.
// ---------------------------------------------------------------------------
fn TO_BLOCKS(n: i32) u16 {
    return softmenu_math.toBlocks(n);
}
fn cmod(n: i32, d: i32) i32 {
    return softmenu_math.cmod(n, d);
}
fn modulo(n: i32, d: i32) i32 {
    return softmenu_math.modulo(n, d);
}
fn maxI(a: i32, b: i32) i32 {
    return softmenu_math.maxI(a, b);
}
fn minI(a: i32, b: i32) i32 {
    return softmenu_math.minI(a, b);
}
fn REGISTER_REAL34_DATA(a: calcRegister_t) *real34_t {
    return abi.registerReal34Aligned(a);
}
const REGISTER_STRING_DATA = abi.registerString;
fn IS_BASEBLANK_(menuId: i16) bool {
    return menuId == 0 and getSystemFlag(FLAG_BASE_MYM) == 0 and getSystemFlag(FLAG_BASE_HOME) == 0;
}
fn GRAPHMODE() bool {
    return calcMode == CM_PLOT_STAT or calcMode == CM_GRAPH;
}
fn BLOCK_DOUBLEPRESS_MENU(m: i16, x: i32, y: i32) bool {
    return (m == -MNU_ALPHA and y == 0 and (x == 4 or x == 5)) or
        (m == -MNU_M_EDIT and y == 0 and (x == 4 or x == 5)) or
        (m == -MNU_EQ_EDIT and y == 0 and (x == 4 or x == 5)) or
        (m == -MNU_TAMALPHA and y == 0 and (x == 4 or x == 5));
}
// RADIX34_MARK_CHAR, which display.c defines.
const RADIX34_MARK_CHAR = frontier_display.getRadix34MarkChar;

// ---------------------------------------------------------------------------
// getNthString: advance past n NUL-terminated strings.
// ---------------------------------------------------------------------------
pub export fn getNthString(ptr_in: [*c]u8, n_in: i16) callconv(.c) [*c]u8 {
    var p = ptr_in;
    var count = n_in;
    while (count != 0) {
        var len: usize = 0;
        while (p[len] != 0) : (len += 1) {}
        p += len + 1;
        count -= 1;
    }
    return p;
}

// fnDynamicMenu is owned elsewhere; the two cross-owner helpers read its inputs.
pub fn z47_frontier_dynamic_menu_softmenu_id() i16 {
    return softmenuStack[0].softmenuId;
}
pub fn z47_frontier_dynamic_menu_item() i16 {
    return dynamicMenuItem;
}

// Forward declarations (static in C).
// (Zig resolves these automatically since all live in this file.)

// Softmenus that reopen on the page last shown, regardless of FLAG_MNUp1. cfg and state files write retainedPageFirstItem[]. A new softmenu is added at the end.
const retainedPageMenu linksection(code_data_section) = [NUMBER_OF_RETAINED_PAGE_MENUS]i16{ -MNU_TVM, -MNU_UNITCONV };

fn retainedPageSlot(menuItem: i16) ?*i16 {
    for (retainedPageMenu, 0..) |menu_item, i| {
        if (menu_item == menuItem) {
            return &retainedPageFirstItem[i];
        }
    }
    return null;
}

pub export fn fnOpenMenu(menuArg: u16) callconv(.c) void {
    var i: i16 = 0;
    var numItems: i16 = 0;
    i = 0;
    while (softmenu[@intCast(i)].menuItem != 0) {
        if (softmenu[@intCast(i)].menuItem == -%@as(i16, @bitCast(menuArg))) {
            if (i < NUMBER_OF_DYNAMIC_SOFTMENUS) {
                initVariableSoftmenu(i);
                numItems = dynamicSoftmenu[@intCast(i)].numItems;
            } else {
                numItems = softmenu[@intCast(i)].numItems;
            }
            break;
        }
        i += 1;
    }

    if (softmenu[@intCast(i)].menuItem == 0) {
        frontier_error.displayCalcErrorMessage(ERROR_UNDEF_MENU, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "menu '{d}' is not a valid menu item", .{@as(i32, @intCast(menuArg))});
            moreInfoOnError("In function fnOpenMenu:", errorMessage, null, null);
        }
        menuPageNumber = 1;
        return;
    }

    const numItems32: i32 = numItems;
    const mpn: i32 = menuPageNumber;
    if ((mpn > 0) and (mpn <= 9) and ((numItems32 > 18 * (mpn - 1)) or ((numItems32 == 0) and (mpn == 1)))) {
        if (menuArg == MNU_DYNAMIC) {
            i = 0;
            while (i < @as(i16, @intCast(numberOfUserMenus))) : (i += 1) {
                if (frontier_sort.compareString(tmpString, &userMenus[@intCast(i)].menuName, CMP_NAME) == 0) {
                    currentUserMenu = @intCast(i);
                    break;
                }
            }
        }
        frontier_calc_mode.enterAsmModeIfMenuIsACatalog(-%@as(i16, @bitCast(menuArg)), false);
        if (menuArg == MNU_CONVCHEF or menuArg == MNU_CONVV) {
            lastCatalogPosition[@intCast(catalog)] = if (getSystemFlag(FLAG_US) != 0) 18 else 0;
        } else {
            lastCatalogPosition[@intCast(catalog)] = @intCast(18 * (mpn - 1));
        }
        if (retainedPageSlot(-%@as(i16, @bitCast(menuArg)))) |retainedPage| {
            retainedPage.* = lastCatalogPosition[@intCast(catalog)]; // MENU sets the page a retained-page softmenu reopens on
        }
        showSoftmenu(-%@as(i16, @bitCast(menuArg)));
        lastCatalogPosition[CATALOG_NONE] = 0;
    } else {
        if (getSystemFlag(FLAG_IGN1ER) != 0) {
            clearSystemFlag(FLAG_IGN1ER);
            if (comptime extra_info) {
                abi.fmtBufZ(errorMessage[0..512], "Page Number {d} is not a valid page for the menu {d}", .{ @as(c_uint, menuPageNumberU()), @as(c_uint, menuArg) });
                moreInfoOnError("In function fnOpenMenu:", errorMessage, "ignored since IGN1ER system flag was set", null);
            }
        } else {
            frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                abi.fmtBufZ(errorMessage[0..512], "Page Number {d} is not a valid page for the menu {d}", .{ @as(c_uint, menuPageNumberU()), @as(c_uint, menuArg) });
                moreInfoOnError("In function fnOpenMenu:", errorMessage, null, null);
            }
        }
    }
    menuPageNumber = 1;
}
fn menuPageNumberU() u16 {
    return @bitCast(menuPageNumber);
}

pub export fn _stripMenuName(buffer: [*c]u8, name: [*c]u8) callconv(.c) void {
    var i: usize = 0;
    menuPageNumber = 1;
    while (buffer[i] != 0) {
        if ((buffer[i] == STD_CR[0]) and (buffer[i + 1] == STD_CR[1])) {
            if ((buffer[i + 3] == 0) and (buffer[i + 2] > STD_0[0]) and (buffer[i + 2] <= STD_9[0])) {
                name[i] = 0;
                menuPageNumber = @intCast(@as(i32, buffer[i + 2]) - @as(i32, STD_0[0]));
            } else {
                menuPageNumber = 0;
            }
            break;
        } else {
            name[i] = buffer[i];
            i += 1;
        }
    }
    name[i] = 0;
}

pub export fn findMenu(buffer: [*c]u8) callconv(.c) i16 {
    var menu_id: i16 = INVALID_MENU;
    var name: [16]u8 = undefined;
    var i: i16 = undefined;
    var menuItem: i16 = undefined;
    var found: bool = false;

    _stripMenuName(buffer, &name);

    i = 0;
    menuItem = MNU_MyMenu;

    while (menuItem != 0) {
        if ((indexOfItems[@intCast(menuItem)].status & CAT_STATUS) == CAT_MENU) {
            if (frontier_sort.compareString(&name, &indexOfItems[@intCast(menuItem)].itemCatalogName, CMP_CLEANED_STRING_ONLY) == 0) {
                found = true;
                menu_id = menuItem;
                break;
            }
        }
        i += 1;
        menuItem = -%softmenu[@intCast(i)].menuItem;
    }

    if (!found) {
        i = 0;
        while (i < @as(i16, @intCast(numberOfUserMenus))) : (i += 1) {
            if (frontier_sort.compareString(&name, &userMenus[@intCast(i)].menuName, CMP_NAME) == 0) {
                const len: i16 = @intCast(stringByteLength(&name) + 1);
                found = true;
                menu_id = MNU_DYNAMIC;
                _ = frontier_char_string.xcopy(tmpString, &name, @intCast(len));
                break;
            }
        }
    }

    if (!found) {
        i = 0;
        menuItem = MNU_MyMenu;
        while (menuItem != 0) {
            if ((indexOfItems[@intCast(menuItem)].status & CAT_STATUS) == CAT_MNUH) {
                if (frontier_sort.compareString(&name, &indexOfItems[@intCast(menuItem)].itemCatalogName, CMP_CLEANED_STRING_ONLY) == 0) {
                    found = true;
                    menu_id = menuItem;
                    break;
                }
            }
            i += 1;
            menuItem = -%softmenu[@intCast(i)].menuItem;
        }
    }

    if (menu_id == INVALID_MENU) {
        menuPageNumber = 1;
    }
    return menu_id;
}

pub export fn _add_digitglyph(tmp: [*c]u8, xx: i16) callconv(.c) void {
    var i: usize = 0;
    while (STD_0[i] != 0) : (i += 1) {
        tmp[i] = STD_0[i];
    }
    tmp[i] = 0;
    if (xx >= 1 and xx <= 9) {
        tmp[0] +%= @intCast(xx);
    }
}

pub export fn fnGetMenu(_: u16) callconv(.c) void {
    var lenInBytes: i16 = undefined;
    const menuItem: i16 = -%softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem;
    const userMenuId: i16 = softmenuStack[0].userMenuId;
    var menuName: [12]u8 = undefined;
    var firstItem: i16 = undefined;

    liftStack();
    setSystemFlag(FLAG_ASLIFT);

    if (menuItem != MNU_DYNAMIC) {
        lenInBytes = @intCast(stringByteLength(&indexOfItems[@intCast(menuItem)].itemCatalogName) + 1);
        _ = frontier_char_string.xcopy(&menuName, &indexOfItems[@intCast(menuItem)].itemCatalogName, @intCast(lenInBytes));
        firstItem = softmenuStack[0].firstItem;
        if (firstItem >= 18) {
            var tmp: [16]u8 = undefined;
            lenInBytes -= 1;
            menuName[@intCast(lenInBytes)] = STD_CR[0];
            lenInBytes += 1;
            menuName[@intCast(lenInBytes)] = STD_CR[1];
            lenInBytes += 1;
            menuName[@intCast(lenInBytes)] = 0;
            _add_digitglyph(&tmp, @intCast(@divTrunc(@as(i32, firstItem), 18) + 1));
            _ = stringCopy(&menuName[@intCast(stringByteLength(&menuName))], &tmp);
            lenInBytes = @intCast(stringByteLength(&menuName) + 1);
        }
        _ = reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(lenInBytes), amNone);
        if (lastErrorCode == ERROR_RAM_FULL) {
            frontier_error.displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
            fnUndo(NOPARAM);
            return;
        }
        _ = frontier_char_string.xcopy(REGISTER_STRING_DATA(REGISTER_X), &menuName, @intCast(lenInBytes));
    } else {
        lenInBytes = @intCast(stringByteLength(&userMenus[@intCast(userMenuId)].menuName) + 1);
        _ = reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(lenInBytes), amNone);
        if (lastErrorCode == ERROR_RAM_FULL) {
            frontier_error.displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
            fnUndo(NOPARAM);
            return;
        }
        _ = frontier_char_string.xcopy(REGISTER_STRING_DATA(REGISTER_X), &userMenus[@intCast(userMenuId)].menuName, @intCast(lenInBytes));
    }
}

// Collapse adjacent duplicate 15-byte name slots in tmpString (the list must
// already be sorted). Local named labels can repeat across the scan-forward
// search, so the CONV/label menu shows each name once. Returns the new count.
fn _removeDuplicateLabels(n: i16) i16 {
    if (n == 0) return 0;
    var j: i16 = 0;
    var i: i16 = 1;
    while (i < n) : (i += 1) {
        if (!slotsEqual(tmpString + 15 * @as(usize, @intCast(i)), tmpString + 15 * @as(usize, @intCast(j)))) {
            j += 1;
            _ = frontier_char_string.xcopy(tmpString + 15 * @as(usize, @intCast(j)), tmpString + 15 * @as(usize, @intCast(i)), 15);
        }
    }
    return j + 1;
}

// Byte-wise C strcmp equivalence for two NUL-terminated 15-byte name slots.
fn slotsEqual(a: [*c]const u8, b: [*c]const u8) bool {
    var k: usize = 0;
    while (true) : (k += 1) {
        if (a[k] != b[k]) return false;
        if (a[k] == 0) return true;
    }
}

fn sortMenu(a: [*c]const u8, b: [*c]const u8) callconv(.c) c_int {
    return frontier_sort.compareString(a, b, CMP_EXTENSIVE);
}

fn _filterDataType(regist: calcRegister_t, typeFilter: dataType_t, isAngular: bool_t) bool_t {
    const dt: dataType_t = getRegisterDataType(regist);
    if (dt != dtReal34 and dt == typeFilter) {
        return 1;
    }
    if (typeFilter == dtReal34Matrix and dt == dtComplex34Matrix) {
        return 1;
    }
    if (typeFilter == dtReal34 and dt == dtReal34) {
        if (isAngular != 0) {
            return @intFromBool(getRegisterAngularMode(regist) != amNone);
        }
        if (isAngular == 0) {
            return @intFromBool(getRegisterAngularMode(regist) == amNone);
        }
    }
    if (typeFilter == dtNumbers and (dt == dtLongInteger or dt == dtReal34 or dt == dtComplex34)) {
        return 1;
    }
    if (option_unit_algebra and dt == abi.units.dtUnitReal34 and ((typeFilter == dtReal34 and isAngular == 0) or typeFilter == dtNumbers)) { // a unit value files with the plain reals
        return 1;
    }
    return 0;
}

fn _dynmenuConstructVars(mIdx: i16, applyFilter: bool_t, typeFilter: dataType_t, isAngular: bool_t) void {
    var numberOfBytes: u16 = 1;
    var numberOfVars: u16 = 0;
    _ = memset(tmpString, 0, TMP_STR_LENGTH);
    {
        var i: i32 = 0;
        while (i < @as(i32, numberOfNamedVariables) and numberOfVars < MAX_DYNMENU_SLOTS) : (i += 1) {
            const regist: calcRegister_t = @intCast(i + FIRST_NAMED_VARIABLE);
            if (applyFilter == 0 or _filterDataType(regist, typeFilter, isAngular) != 0) {
                const nv = &allNamedVariables[@intCast(i)];
                _ = frontier_char_string.xcopy(&tmpString[15 * @as(usize, numberOfVars)], &nv.variableName[1], nv.variableName[0]);
                const cur: [*c]u8 = &tmpString[15 * @as(usize, numberOfVars)];
                if ((softmenu[@intCast(softmenuStack[2].softmenuId)].menuItem == -%@as(i16, ITM_DELITM)) and
                    ((frontier_sort.compareString(cur, "STATS", CMP_NAME) == 0) or (frontier_sort.compareString(cur, "HISTO", CMP_NAME) == 0) or
                        (frontier_sort.compareString(cur, "Mat_A", CMP_NAME) == 0) or (frontier_sort.compareString(cur, "Mat_B", CMP_NAME) == 0) or
                        (frontier_sort.compareString(cur, "Mat_X", CMP_NAME) == 0)))
                {
                    _ = memset(cur, 0, 15);
                } else {
                    numberOfVars += 1;
                    numberOfBytes += 1 + @as(u16, nv.variableName[0]);
                }
            }
        }
    }
    if (softmenu[@intCast(softmenuStack[2].softmenuId)].menuItem != -%@as(i16, ITM_DELITM)) {
        var i: i32 = FIRST_NAMED_RESERVED_VARIABLE - FIRST_RESERVED_VARIABLE;
        while (i < NUMBER_OF_RESERVED_VARIABLES and numberOfVars < MAX_DYNMENU_SLOTS) : (i += 1) {
            const regist: calcRegister_t = @intCast(i + FIRST_RESERVED_VARIABLE);
            const rv = &allReservedVariables[@intCast(i)];
            if (rv.header.bits.notUsed != 0) {
                continue;
            }
            if (applyFilter == 0 or _filterDataType(regist, typeFilter, isAngular) != 0) {
                _ = frontier_char_string.xcopy(&tmpString[15 * @as(usize, numberOfVars)], &rv.reservedVariableName[1], rv.reservedVariableName[0]);
                numberOfVars += 1;
                numberOfBytes += 1 + @as(u16, rv.reservedVariableName[0]);
            }
        }
    }

    if (numberOfVars != 0) {
        qsort(tmpString, numberOfVars, 15, &sortMenu);
    }

    var ptr: [*c]u8 = malloc(numberOfBytes);
    dynamicSoftmenu[@intCast(mIdx)].menuContent = ptr;
    {
        var i: i32 = 0;
        while (i < @as(i32, numberOfVars)) : (i += 1) {
            const len: i16 = @intCast(stringByteLength(&tmpString[15 * @as(usize, @intCast(i))]) + 1);
            _ = frontier_char_string.xcopy(ptr, &tmpString[15 * @as(usize, @intCast(i))], @intCast(len));
            ptr += @intCast(len);
        }
    }
    dynamicSoftmenu[@intCast(mIdx)].numItems = @intCast(numberOfVars);
}

const MAX_MVAR_DECLARATIONS: u16 = 18; // Solver variables a program may declare, which is the MVAR softmenu's own limit.

fn _dynmenuConstructMVarsFromPgm(label: u16, numberOfBytes: *u16, numberOfVars: *u16) void {
    // No PGMSLV parks currentSolverProgram at 0xffff, and a deleted program leaves
    // currentMvarLabel stale; either way the label block has program material after
    // it, so an unbounded index reads a page rather than zeros.
    if (label >= numberOfLabels) {
        return;
    }
    var step: [*c]u8 = labelList[label].instructionPointer;
    while (numberOfVars.* < MAX_MVAR_DECLARATIONS) {
        // Skip any user REM so a REM before an MVAR is transparent to the MVAR
        // count (matches C); a non-REM non-MVAR step (or .END) ends the count.
        while (frontier_manage.checkOpCodeOfStep(step, ITM_REM)) {
            step = frontier_next_step.findNextStep(step);
        }
        if (!(frontier_manage.checkOpCodeOfStep(step, ITM_MVAR) and step[2] == STRING_LABEL_VARIABLE)) {
            break;
        }
        const varNameLen = frontier_manage.boundProgramNameLength(step + 4, step[3]);
        _ = frontier_char_string.xcopy(&tmpString[numberOfBytes.*], step + 4, varNameLen);
        _ = findOrAllocateNamedVariable(&tmpString[numberOfBytes.*]);
        numberOfBytes.* += @as(u16, varNameLen) + 1;
        numberOfVars.* += 1;
        step = frontier_next_step.findNextStep(step);
    }
}

fn _dynmenuConstructMVars(mIdx: i16) void {
    var numberOfBytes: u16 = 0;
    var numberOfVars: u16 = 0;
    _ = memset(tmpString, 0, TMP_STR_LENGTH);

    if (currentMvarLabel != INVALID_VARIABLE) {
        // Wrapping subtraction, because currentMvarLabel is restored from the
        // state file and any value below FIRST_LABEL reaches here. The C widens
        // to int and narrows back at the uint16_t parameter, so a low label
        // arrives as a huge index that the callee's numberOfLabels bound then
        // rejects; a checked subtraction would trap instead.
        _dynmenuConstructMVarsFromPgm(currentMvarLabel -% FIRST_LABEL, &numberOfBytes, &numberOfVars);
    } else if ((currentSolverStatus & SOLVER_STATUS_USES_FORMULA) != 0) {
        var bufPtr: [*c]u8 = tmpString;
        const errorCode: u8 = lastErrorCode;
        lastErrorCode = ERROR_NONE;
        _ = parseEquation(currentFormula, EQUATION_PARSER_MVAR, &tmpString[TMP_STR_LENGTH - AIM_BUFFER_LENGTH], tmpString);
        while (bufPtr[0] != 0 or numberOfVars < 6) {
            numberOfVars += 1;
            numberOfBytes +%= @intCast(stringByteLength(bufPtr) + 1);
            bufPtr += @intCast(stringByteLength(bufPtr) + 1);
        }
        lastErrorCode = errorCode;
    } else {
        _dynmenuConstructMVarsFromPgm(currentSolverProgram, &numberOfBytes, &numberOfVars);
    }

    dynamicSoftmenu[@intCast(mIdx)].menuContent = malloc(@as(usize, numberOfBytes) + 1); // +1 for the terminator showSoftmenu writes after the last name; avoids malloc(0)
    _ = frontier_char_string.xcopy(dynamicSoftmenu[@intCast(mIdx)].menuContent, tmpString, numberOfBytes);
    dynamicSoftmenu[@intCast(mIdx)].menuContent[numberOfBytes] = 0;
    dynamicSoftmenu[@intCast(mIdx)].numItems = @intCast(numberOfVars);
}

// The label a user menu slot shows: its argument name when it has one, nothing for the
// clearing ITM_NULL, else the item's catalog name, or its softmenu name where the catalog
// name is empty or the item is one of the j/a operator pairs.
fn _dynmenuLbl(menuData: *allowzero const userMenuItem_t) [*c]const u8 {
    const itemId: i16 = menuData.item;
    if (menuData.argumentName[0] != 0) {
        return &menuData.argumentName;
    }
    if (itemId == ITM_NULL) {
        return "";
    }
    const item = &indexOfItems[@intCast(cabs(itemId))];
    if (item.itemCatalogName[0] == 0 or (itemId == ITM_op_j or itemId == ITM_op_j_pol or itemId == ITM_op_a or itemId == ITM_op_a2)) {
        return &item.itemSoftmenuName;
    }
    return &item.itemCatalogName;
}

fn _dynmenuConstructUser(mIdx: i16) void {
    const menuData: [*c]userMenuItem_t = if (dynamicSoftmenu[@intCast(mIdx)].menuItem == -%@as(i16, MNU_DYNAMIC))
        &userMenus[@intCast(currentUserMenu)].menuItem
    else if (dynamicSoftmenu[@intCast(mIdx)].menuItem == -%@as(i16, MNU_MyAlpha))
        userAlphaItems
    else
        userMenuItems;
    var numberOfBytes: i16 = 1;
    var ptr: [*c]u8 = undefined;

    {
        var i: i16 = 0;
        while (i < 18) : (i += 1) {
            const lbl = _dynmenuLbl(&menuData[@intCast(i)]);
            numberOfBytes += @intCast(stringByteLength(lbl) + 1);
        }
    }
    ptr = malloc(@intCast(numberOfBytes));
    dynamicSoftmenu[@intCast(mIdx)].menuContent = ptr;
    {
        var i: i16 = 0;
        while (i < 18) : (i += 1) {
            const lbl = _dynmenuLbl(&menuData[@intCast(i)]);
            const len: i16 = @intCast(stringByteLength(lbl) + 1);
            _ = frontier_char_string.xcopy(ptr, lbl, @intCast(len));
            ptr += @intCast(len);
        }
    }
    dynamicSoftmenu[@intCast(mIdx)].numItems = if (numberOfBytes <= 19) 0 else 18;
}
fn cabs(x: i16) i16 {
    return if (x < 0) -x else x;
}

fn initVariableSoftmenu(mIdx: i16) void {
    var i: i16 = undefined;
    var numberOfBytes: i16 = undefined;
    var numberOfGlobalLabels: i16 = undefined;
    var ptr: [*c]u8 = undefined;

    free(dynamicSoftmenu[@intCast(mIdx)].menuContent);

    switch (-%dynamicSoftmenu[@intCast(mIdx)].menuItem) {
        MNU_MyAlpha => _dynmenuConstructUser(mIdx),
        MNU_MyMenu => _dynmenuConstructUser(mIdx),
        MNU_VAR => _dynmenuConstructVars(mIdx, 0, 0, 0),
        MNU_PROG, MNU_PROGS => {
            numberOfBytes = 1;
            numberOfGlobalLabels = 0;
            _ = memset(tmpString, 0, TMP_STR_LENGTH);
            i = 0;
            while (i < @as(i16, @bitCast(numberOfLabels)) and numberOfGlobalLabels < MAX_DYNMENU_SLOTS) : (i += 1) {
                if ((!tam.colon and (labelList[@intCast(i)].step > 0)) or (tam.colon and labelList[@intCast(i)].program == @as(i16, @bitCast(currentProgramNumber)) and (labelList[@intCast(i)].labelPointer - 1)[0] == LOCAL_LABEL_VARIABLE)) { // Global label or local named label
                    var lblNameLen: u8 = labelList[@intCast(i)].labelPointer[0];
                    if (lblNameLen > 14) { // this menu lays each name out in a fixed 15-byte slot
                        lblNameLen = 14;
                    }
                    _ = frontier_char_string.xcopy(&tmpString[15 * @as(usize, @intCast(numberOfGlobalLabels))], labelList[@intCast(i)].labelPointer + 1, lblNameLen);
                    numberOfGlobalLabels += 1;
                    numberOfBytes += 1 + @as(i16, lblNameLen);
                }
            }
            if (numberOfGlobalLabels != 0) {
                qsort(tmpString, @intCast(numberOfGlobalLabels), 15, &sortMenu);
                if (tam.colon) { // Don't show duplicates for local named labels which use the scan forward search method
                    numberOfGlobalLabels = _removeDuplicateLabels(numberOfGlobalLabels);
                }
            }
            ptr = malloc(@intCast(numberOfBytes));
            dynamicSoftmenu[@intCast(mIdx)].menuContent = ptr;
            i = 0;
            while (i < numberOfGlobalLabels) : (i += 1) {
                const len: i16 = @intCast(stringByteLength(&tmpString[15 * @as(usize, @intCast(i))]) + 1);
                _ = frontier_char_string.xcopy(ptr, &tmpString[15 * @as(usize, @intCast(i))], @intCast(len));
                ptr += @intCast(len);
            }
            dynamicSoftmenu[@intCast(mIdx)].numItems = numberOfGlobalLabels;
        },
        MNU_MATRS => _dynmenuConstructVars(mIdx, 1, dtReal34Matrix, 0),
        MNU_STRINGS => _dynmenuConstructVars(mIdx, 1, dtString, 0),
        MNU_DATES => _dynmenuConstructVars(mIdx, 1, dtDate, 0),
        MNU_TIMES => _dynmenuConstructVars(mIdx, 1, dtTime, 0),
        MNU_ANGLES => _dynmenuConstructVars(mIdx, 1, dtReal34, 1),
        MNU_SINTS => _dynmenuConstructVars(mIdx, 1, dtShortInteger, 0),
        MNU_LINTS => _dynmenuConstructVars(mIdx, 1, dtLongInteger, 0),
        MNU_REALS => _dynmenuConstructVars(mIdx, 1, dtReal34, 0),
        MNU_CPXS => _dynmenuConstructVars(mIdx, 1, dtComplex34, 0),
        MNU_NUMBRS => _dynmenuConstructVars(mIdx, 1, dtNumbers, 0),
        MNU_CONFIGS => _dynmenuConstructVars(mIdx, 1, dtConfig, 0),
        MNU_ALLVARS => _dynmenuConstructVars(mIdx, 0, 0, 0),
        MNU_MVAR => _dynmenuConstructMVars(mIdx),
        MNU_USRMENU, MNU_USRMENUS => {
            numberOfBytes = 1;
            numberOfGlobalLabels = 0;
            _ = memset(tmpString, 0, TMP_STR_LENGTH);
            i = 0;
            while (i < @as(i16, @intCast(numberOfUserMenus)) and numberOfGlobalLabels < MAX_DYNMENU_SLOTS) : (i += 1) {
                const len: i16 = @intCast(stringByteLength(&userMenus[@intCast(i)].menuName));
                if ((softmenu[@intCast(softmenuStack[1].softmenuId)].menuItem != -%@as(i16, ITM_DELITM)) or
                    ((frontier_sort.compareString("HOME", &userMenus[@intCast(i)].menuName, CMP_NAME) != 0) and (frontier_sort.compareString("P.FN", &userMenus[@intCast(i)].menuName, CMP_NAME) != 0)))
                {
                    _ = frontier_char_string.xcopy(&tmpString[15 * @as(usize, @intCast(numberOfGlobalLabels))], &userMenus[@intCast(i)].menuName, @intCast(len));
                    numberOfGlobalLabels += 1;
                    numberOfBytes += 1 + len;
                }
            }
            if (numberOfGlobalLabels != 0) {
                qsort(tmpString, @intCast(numberOfGlobalLabels), 15, &sortMenu);
            }
            ptr = malloc(@intCast(numberOfBytes));
            dynamicSoftmenu[@intCast(mIdx)].menuContent = ptr;
            i = 0;
            while (i < numberOfGlobalLabels) : (i += 1) {
                const len: i16 = @intCast(stringByteLength(&tmpString[15 * @as(usize, @intCast(i))]) + 1);
                _ = frontier_char_string.xcopy(ptr, &tmpString[15 * @as(usize, @intCast(i))], @intCast(len));
                ptr += @intCast(len);
            }
            dynamicSoftmenu[@intCast(mIdx)].numItems = numberOfGlobalLabels;
        },
        MNU_DYNAMIC => _dynmenuConstructUser(mIdx),
        ITM_MENU => {
            numberOfBytes = 0;
            numberOfGlobalLabels = 0;
            _ = memset(tmpString, 0, TMP_STR_LENGTH);
            i = 0;
            while (i < 18) : (i += 1) {
                _ = frontier_char_string.xcopy(&tmpString[@intCast(numberOfBytes)], &programmableMenu.itemName[@intCast(i)], @intCast(stringByteLength(&programmableMenu.itemName[@intCast(i)]) + 1));
                numberOfBytes += @intCast(stringByteLength(&programmableMenu.itemName[@intCast(i)]) + 1);
            }
            ptr = malloc(@intCast(numberOfBytes));
            dynamicSoftmenu[@intCast(mIdx)].menuContent = ptr;
            _ = frontier_char_string.xcopy(ptr, tmpString, @intCast(numberOfBytes));
            dynamicSoftmenu[@intCast(mIdx)].numItems = 18;
        },
        else => {
            abi.fmtBufZ(errorMessage[0..512], "In function initVariableSoftmenu: unexpected variable softmenu {d}!", .{@as(i32, -%dynamicSoftmenu[@intCast(mIdx)].menuItem)});
            frontier_error.displayBugScreen(errorMessage);
        },
    }
}

// ---------------------------------------------------------------------------
// showKey family + softkey helpers.
// ---------------------------------------------------------------------------
var label0: [30]u8 = undefined;
var xx1: i16 = 0;
var maxfLines: i8 = 0;
var maxgLines: i8 = 0;

pub export fn maxfgLines(y: i16) callconv(.c) bool_t {
    if (((maxfLines & 1) == 1) and ((maxgLines & 1) == 1)) {
        return @intFromBool((2 == y) or (1 == y));
    } else if (((maxfLines & 1) == 1) and ((maxgLines & 1) == 0)) {
        return @intFromBool(1 == y);
    } else {
        return 0;
    }
}

fn initSoftkeyCoordinates(label: [*c]const u8, xSoftkey: i16, ySoftKey: i16, x1: *i16, x2: *i16, y1: *i16, y2: *i16) bool_t {
    if (label[0] != 0) {
        if (ySoftKey == 1) {
            maxfLines |= 1;
        }
        if (ySoftKey == 2) {
            maxgLines |= 1;
            maxfLines |= 1;
        }
    }
    if (GRAPHMODE() and xSoftkey >= 2) {
        return 0;
    }
    if (0 <= xSoftkey and xSoftkey <= 5) {
        x1.* = @intCast(KEY_X[@intCast(xSoftkey)]);
        x2.* = @intCast(KEY_X[@intCast(xSoftkey + 1)]);
    } else {
        abi.fmtBufZ(errorMessage[0..512], "In function initSoftkeyCoordinates: xSoftkey={d} must be from 0 to 5", .{@as(i32, xSoftkey)});
        frontier_error.displayBugScreen(errorMessage);
        return 0;
    }
    if (0 <= ySoftKey and ySoftKey <= 2) {
        y1.* = 217 - SOFTMENU_HEIGHT * ySoftKey;
        y2.* = y1.* + SOFTMENU_HEIGHT;
    } else {
        abi.fmtBufZ(errorMessage[0..512], "In function initSoftkeyCoordinates: ySoftKey={d} but must be from 0 to 2!", .{@as(i32, ySoftKey)});
        frontier_error.displayBugScreen(errorMessage);
        return 0;
    }
    return 1;
}

fn truncateAtArrow(label: [*c]u8) void {
    label_truncate.truncateAtArrow(label, STD_RIGHT_ARROW, STD_LEFT_ARROW);
}

fn showSoftkey(label: [*c]const u8, xSoftkey: i16, ySoftKey: i16, videoMode: videoMode_t, showCb: i8, showValue: i16, showText: [*c]const u8) void {
    var x1: i16 = undefined;
    var y1: i16 = undefined;
    var x2: i16 = undefined;
    var y2: i16 = undefined;
    if (initSoftkeyCoordinates(label, xSoftkey, ySoftKey, &x1, &x2, &y1, &y2) == 0) {
        return;
    }
    showKey(label, x1, x2, y1, y2, videoMode, 1, showCb, showValue, showText);
}

fn showSoftkey2(valid: bool_t, labelSM1: [*c]const u8, xSoftkey: i16, ySoftKey: i16, videoMode: videoMode_t, showCb: i8, showValue: i16, showText: [*c]const u8, doubleMidLine: bool_t) void {
    var x1: i16 = undefined;
    var y1: i16 = undefined;
    var x2: i16 = undefined;
    var y2: i16 = undefined;
    if (initSoftkeyCoordinates(labelSM1, xSoftkey, ySoftKey, &x1, &x2, &y1, &y2) == 0) {
        return;
    }
    var label1: [30]u8 = undefined;
    if (xSoftkey == 0 or xSoftkey == 2 or xSoftkey == 4) {
        xx1 = x1;
        label0[0] = 0;
        _ = stringCopy(&label0[@intCast(stringByteLength(&label0))], labelSM1);
        frontier_char_string.compressConversionName(&label0);
    }
    truncateAtArrow(&label0);

    // The odd half draws the pair. `valid` says the two really are a pair; without
    // it a lone item in an odd slot renders as the partner of the key to its left.
    if ((xSoftkey & 1) != 0 and valid != 0) {
        label1[0] = 0;
        _ = stringCopy(&label1[@intCast(stringByteLength(&label1))], labelSM1);
        frontier_char_string.compressConversionName(&label1);
        truncateAtArrow(&label1);
        showKey2(&label0, &label1, xx1, x2, y1, y2, videoMode, showCb, showValue, showText, doubleMidLine);
    }
}

// The checkerboard frame and the key face in one pass: each screen row of the key
// is 24 columns of chequer with the interior columns overwritten by the face, so a
// row costs one bitblt24 per 24-column group instead of one call per grey pixel.
fn drawKeyFrame(x1: i16, x2: i16, y1: i16, y2: i16, videoMode: videoMode_t, topLine: bool_t) void {
    const grx1: i16 = @intCast(maxI(0, x1));
    const gry1: i16 = y1;
    const grx2: i16 = @intCast(minI(@as(i32, x2) + 1, SCREEN_WIDTH));
    const gry2: i16 = @intCast(minI(@as(i32, y2) + @intFromBool(topLine != 0), SCREEN_HEIGHT));
    var col: i16 = grx1;
    while (col < grx2) : (col += 24) {
        const w: i16 = @intCast(minI(24, @as(i32, grx2) - col));
        // columns x1+1 to x2-1
        const inside: u32 = (@as(u32, 0xFFFFFF) >> @intCast(maxI(0, @as(i32, x1) + 1 - col))) & ~(@as(u32, 0xFFFFFF) >> @intCast(minI(24, @as(i32, x2) - col)));
        var row: i16 = gry1;
        while (row < gry2) : (row += 1) {
            var bits: u32 = @as(u32, 0xAAAAAA) >> @intCast((@as(i32, col) + row) & 1);
            if (row != y1 and row != y2) {
                bits = (bits & ~inside) | (if (videoMode == vmNormal) @as(u32, 0) else inside);
            }
            bitblt24(@intCast(col), @intCast(w), @intCast(row), bits >> @intCast(24 - w), BLT_OR, BLT_SET);
        }
    }
}

const YY: i16 = -100;

// The ASSIGN-mode rivets drawn in the corners of a soft key. Shared by the
// single and combined key renderers.
fn showPanelledView(x1: i16, x2: i16, y1: i16, videoMode: videoMode_t) void {
    const _off: i16 = 1;
    if (calcMode == CM_ASSIGN and itemToBeAssigned != 0 and
        (currentMenu() == -%@as(i16, MNU_HOME) or
            currentMenu() == -%@as(i16, MNU_MyMenu) or
            currentMenu() == -%@as(i16, MNU_MyAlpha) or
            currentMenu() == -%@as(i16, MNU_PFN) or
            currentMenu() == -%@as(i16, MNU_DYNAMIC)))
    {
        var xs: [4]i16 = undefined;
        var ys: [4]i16 = undefined;
        var ws: [4]i16 = undefined;
        var hs: [4]i16 = undefined;
        // _off == 2 branch is dead (constant 1); take the else.
        xs[0] = @intCast(maxI(0, x1) + 2 + _off);
        ys[0] = y1 + 1 + _off;
        ws[0] = 3;
        hs[0] = 2;
        xs[1] = @intCast(maxI(0, x1) + 2 + _off);
        ys[1] = y1 + SOFTMENU_HEIGHT - 2 - _off;
        ws[1] = 3;
        hs[1] = 2;
        xs[2] = x2 - 1 - 3 - _off;
        ys[2] = y1 + 1 + _off;
        ws[2] = 3;
        hs[2] = 2;
        xs[3] = x2 - 1 - 3 - _off;
        ys[3] = y1 + SOFTMENU_HEIGHT - 2 - _off;
        ws[3] = 3;
        hs[3] = 2;
        var i: usize = 0;
        while (i < 4) : (i += 1) {
            lcd_fill_rect(@intCast(xs[i]), @intCast(ys[i]), @intCast(ws[i]), @intCast(hs[i]), if (videoMode == vmNormal) LCD_EMPTY_VALUE else LCD_SET_VALUE);
        }
    }
}
fn showKey2(label0in: [*c]const u8, label1in: [*c]const u8, x1: i16, x2: i16, y1: i16, y2: i16, videoMode: videoMode_t, showCb: i8, showValue: i16, showText: [*c]const u8, doubleMidLine: bool_t) void {
    _ = showValue;
    _ = showCb;
    _ = showText;

    // Combined key = two slots with a floating mid-divider; the two names share
    // the width the arrows leave behind. Only clip when the pair together
    // overflows, and let a short partner donate its slack so a long name
    // opposite it is kept whole.
    // The whole string is copied, as the C does. The sole caller hands over
    // label0[30] and label1[30], both NUL-terminated, so at most 30 bytes reach
    // these 50-byte buffers.
    var lab0: [50]u8 = undefined;
    var lab1: [50]u8 = undefined;
    _ = frontier_char_string.xcopy(&lab0, label0in, @intCast(stringByteLength(label0in) + 1));
    _ = frontier_char_string.xcopy(&lab1, label1in, @intCast(stringByteLength(label1in) + 1));
    const arrowR: i16 = @intCast(frontier_screen.showStringEnhanced(STD_RIGHT_ARROW, &standardFont, 0, @intCast(y1 + YY), videoMode, 0, 0, DO_compress, NO_raise, NO_Show, NO_Bold, NO_LF));
    const arrowL: i16 = @intCast(frontier_screen.showStringEnhanced(STD_LEFT_ARROW, &standardFont, 0, @intCast(y1 + YY), videoMode, 0, 0, DO_compress, NO_raise, NO_Show, NO_Bold, NO_LF));
    const w0: i16 = @intCast(frontier_screen.stringWidthC47(&lab0, stdNoEnlarge, DO_compress, 0, 0));
    const w1: i16 = @intCast(frontier_screen.stringWidthC47(&lab1, stdNoEnlarge, DO_compress, 0, 0));
    // px for both names once both arrows and the minimal gaps are reserved
    const avail: i16 = @intCast(maxI(16, @as(i32, x2 - x1) - arrowR - arrowL - 7));
    if (w0 + w1 > avail) { // only intervene when the pair really overflows
        const half: i16 = @divTrunc(avail, 2);
        const b0: u16 = @intCast(if (w1 < half) avail - w1 else half); // a short partner donates its slack to the long side
        const b1: u16 = @intCast(if (w0 < half) avail - w0 else half);
        _ = trimSoftKeyName(b0, &lab0, stdNoEnlarge, DO_compress, 0, 0);
        _ = trimSoftKeyName(b1, &lab1, stdNoEnlarge, DO_compress, 0, 0);
    }
    const label0p: [*c]const u8 = &lab0;
    const label1: [*c]const u8 = &lab1;

    var Text0: i16 = undefined;
    var Arr0: i16 = undefined;
    var midpoint: i16 = undefined;
    var Arr1: i16 = undefined;
    var Text1: i16 = undefined;
    var space: f32 = undefined;
    var space0: f32 = 0;
    var space1: f32 = 0;

    var t: [4][*c]const u8 = undefined;
    var widths: [4]i16 = undefined;
    var arrowSpace: i16 = undefined;
    var w: [4][*c]const u8 = undefined;

    if (getSystemFlag(FLAG_HPCONV) != 0) {
        t[0] = label1;
        t[1] = STD_LEFT_ARROW;
        t[2] = label0p;
        t[3] = STD_RIGHT_ARROW;
        w[0] = label1;
        w[1] = STD_LEFT_ARROW;
        w[2] = STD_RIGHT_ARROW;
        w[3] = label0p;
        arrowSpace = 2;
    } else {
        t[0] = label0p;
        t[1] = STD_RIGHT_ARROW;
        t[2] = label1;
        t[3] = STD_LEFT_ARROW;
        w[0] = label0p;
        w[1] = STD_RIGHT_ARROW;
        w[2] = STD_LEFT_ARROW;
        w[3] = label1;
        arrowSpace = 4;
    }
    {
        var i: usize = 0;
        while (i < 4) : (i += 1) {
            widths[i] = @intCast(frontier_screen.showStringEnhanced(w[i], &standardFont, 0, @intCast(y1 + YY), videoMode, 0, 0, DO_compress, NO_raise, NO_Show, NO_Bold, NO_LF));
        }
    }

    midpoint = @divTrunc(x2 - x1, 2);
    space0 = (@as(f32, @floatFromInt(x2 - x1)) / 2.0 - @as(f32, @floatFromInt(widths[0])) - @as(f32, @floatFromInt(widths[1])) - @as(f32, @floatFromInt(arrowSpace))) / 2.0;
    Text0 = @trunc(@as(f32, @floatFromInt(x1 + midpoint - arrowSpace - widths[1])) - space0 - @as(f32, @floatFromInt(widths[0])));
    Arr0 = x1 + midpoint - arrowSpace - widths[1];
    space1 = (@as(f32, @floatFromInt(x2 - x1)) / 2.0 - @as(f32, @floatFromInt(widths[2])) - @as(f32, @floatFromInt(widths[3])) - @as(f32, @floatFromInt(arrowSpace))) / 2.0;
    Arr1 = x1 + midpoint + arrowSpace;
    Text1 = @trunc(@as(f32, @floatFromInt(x1 + midpoint + arrowSpace + widths[2])) + space1);

    if (space0 < @as(f32, @floatFromInt(arrowSpace)) or space1 < @as(f32, @floatFromInt(arrowSpace))) {
        space = @as(f32, @floatFromInt((x2 - x1) - widths[0] - widths[1] - widths[2] - widths[3])) / 7.0;
        Text0 = @trunc(@as(f32, @floatFromInt(x1)) + space);
        // 3.5 is a double literal in the C, so `space` is promoted and the whole
        // sum is evaluated in double before the truncating store to int16_t.
        midpoint = @trunc(3.5 * @as(f64, space) + @as(f64, @floatFromInt(widths[0])) + @as(f64, @floatFromInt(widths[1])));
        if (getSystemFlag(FLAG_HPCONV) != 0) {
            Arr0 = x1 + midpoint - arrowSpace - widths[1];
            Arr1 = x1 + midpoint + arrowSpace;
        } else {
            Arr0 = @trunc(@as(f32, @floatFromInt(x1)) + space + @as(f32, @floatFromInt(widths[0])) + space);
            Arr1 = @trunc(@as(f32, @floatFromInt(x2)) - space - @as(f32, @floatFromInt(widths[2])) - @as(f32, @floatFromInt(widths[3])) - space);
        }
        Text1 = @trunc(@as(f32, @floatFromInt(x2)) - space - @as(f32, @floatFromInt(widths[3])));
    }

    drawKeyFrame(x1, x2, y1, y2, videoMode, 1);

    const xpos = [4]i16{ Text0, Arr0, Text1, Arr1 };
    {
        var i: usize = 0;
        while (i < 4) : (i += 1) {
            _ = frontier_screen.showStringEnhanced(t[i], &standardFont, @intCast(xpos[i]), @intCast(y1 + 1), videoMode, 0, 0, DO_compress, NO_raise, DO_Show, NO_Bold, NO_LF);
        }
    }
    // Mid vertical line: one stroke normally, two when the pair is drawn as a
    // combined key.
    const midHeight: u32 = @bitCast(@as(i32, @intCast(minI(y2, SCREEN_HEIGHT - 1))) + 1 - y1 - 2 * 5);
    const midColour = if (videoMode == vmNormal) LCD_EMPTY_VALUE else LCD_SET_VALUE;
    if (doubleMidLine == 0) {
        lcd_fill_rect(@intCast(x1 + midpoint), @intCast(y1 + 5), 1, midHeight, midColour);
    } else {
        lcd_fill_rect(@intCast(x1 + midpoint - 1), @intCast(y1 + 5), 1, midHeight, midColour);
        lcd_fill_rect(@intCast(x1 + midpoint + 1), @intCast(y1 + 5), 1, midHeight, midColour);
    }

    showPanelledView(x1, x2, y1, videoMode);
}

// Trim the label from the right, one glyph at a time, until it fits the slot or
// only one glyph is left. A cut that would swallow an arrow is pushed to just
// past it, so the arrow survives.
fn trimSoftKeyName(lim: u16, l: [*c]u8, mode: c_int, comp: c_int, withLeadingEmptyRows: bool_t, withEndingEmptyRows: bool_t) u32 {
    var w: u32 = frontier_screen.stringWidthC47(l, mode, comp, withLeadingEmptyRows, withEndingEmptyRows);
    if (w >= lim) {
        var arrowEnd: i16 = -1; // byte index just past the first arrow, or -1
        var i: i16 = 0;
        while (l[@intCast(i)] != 0 and l[@intCast(i + 1)] != 0) : (i += 1) {
            const a = l[@intCast(i)];
            const b = l[@intCast(i + 1)];
            if ((STD_RIGHT_ARROW[0] == a and STD_RIGHT_ARROW[1] == b) or
                (STD_RIGHT_SHORT_ARROW[0] == a and STD_RIGHT_SHORT_ARROW[1] == b) or
                (STD_LEFT_ARROW[0] == a and STD_LEFT_ARROW[1] == b))
            {
                arrowEnd = i + 2;
                break;
            }
        }
        var cut = frontier_screen.stringAfterPixelsC47(l, mode, comp, lim, withLeadingEmptyRows, withEndingEmptyRows);
        if (cut == l) { // first glyph alone too wide; keep one glyph anyway
            cut = l + @as(usize, @intCast(frontier_char_string.stringNextGlyph(l, 0)));
        }
        if (arrowEnd > 0 and @intFromPtr(cut) < @intFromPtr(l) + @as(usize, @intCast(arrowEnd))) {
            cut = l + @as(usize, @intCast(arrowEnd));
        }
        cut[0] = 0;
        w = frontier_screen.stringWidthC47(l, mode, comp, withLeadingEmptyRows, withEndingEmptyRows);
    }
    return w;
}

// Trim from the left by shifting the remainder down in place, stopping at the
// arrow, which is preserved.
fn trimSoftKeyNameFromLeft(lim: u16, l: [*c]u8, mode: c_int, comp: c_int, withLeadingEmptyRows: bool_t, withEndingEmptyRows: bool_t) u32 {
    var w: u32 = frontier_screen.stringWidthC47(l, mode, comp, withLeadingEmptyRows, withEndingEmptyRows);
    while (w >= lim and l[0] != 0 and l[1] != 0) {
        if ((STD_RIGHT_ARROW[0] == l[0] and STD_RIGHT_ARROW[1] == l[1]) or
            (STD_RIGHT_SHORT_ARROW[0] == l[0] and STD_RIGHT_SHORT_ARROW[1] == l[1]) or
            (STD_LEFT_ARROW[0] == l[0] and STD_LEFT_ARROW[1] == l[1]))
        {
            break;
        }
        const step = frontier_char_string.stringNextGlyph(l, 0);
        if (step == 0) {
            break;
        }
        var k: usize = 0;
        while (l[@as(usize, @intCast(step)) + k] != 0) : (k += 1) {
            l[k] = l[@as(usize, @intCast(step)) + k];
        }
        l[k] = 0;
        w = frontier_screen.stringWidthC47(l, mode, comp, withLeadingEmptyRows, withEndingEmptyRows);
    }
    return w;
}

// Swap every long right arrow in a label for the short one, in place (both are
// two bytes). Returns whether anything changed.
fn shortenRightArrows(l: [*c]u8) bool {
    var changed = false;
    var i: i16 = 0;
    while (l[@intCast(i)] != 0 and l[@intCast(i + 1)] != 0) : (i += 1) {
        if (STD_RIGHT_ARROW[0] == l[@intCast(i)] and STD_RIGHT_ARROW[1] == l[@intCast(i + 1)]) {
            l[@intCast(i)] = STD_RIGHT_SHORT_ARROW[0];
            l[@intCast(i + 1)] = STD_RIGHT_SHORT_ARROW[1];
            changed = true;
            i += 1;
        }
    }
    return changed;
}

// Trim the side the slot position calls for; if it still does not fit, trim the
// other side too. A label too wide for the slot first trades its long right
// arrow for the short one (4 px each in the compressed standard font) and is
// kept whole if that is enough.
fn trimKey(itemName: [*c]u8, x: i16) u32 {
    const lim: u16 = if (x == 5) 65 else 66;
    var w: u32 = frontier_screen.stringWidthC47(itemName, stdNoEnlarge, 1, 0, 0);
    if (w < lim) {
        return w;
    }
    if (shortenRightArrows(itemName)) {
        w = frontier_screen.stringWidthC47(itemName, stdNoEnlarge, 1, 0, 0);
        if (w < lim) {
            return w;
        }
    }
    if ((x & 1) == 0) {
        w = trimSoftKeyName(lim, itemName, stdNoEnlarge, 1, 0, 0);
        if (w >= lim) {
            _ = trimSoftKeyNameFromLeft(lim, itemName, stdNoEnlarge, 1, 0, 0);
        }
    } else {
        w = trimSoftKeyNameFromLeft(lim, itemName, stdNoEnlarge, 1, 0, 0);
        if (w >= lim) {
            _ = trimSoftKeyName(lim, itemName, stdNoEnlarge, 1, 0, 0);
        }
    }
    return w;
}

pub export fn showKey(label: [*c]const u8, x1: i16, x2: i16, y1: i16, y2: i16, videoMode: videoMode_t, topLine: bool_t, showCb: i8, showValue: i16, showText: [*c]const u8) callconv(.c) void {
    var w: i16 = undefined;
    var l: [50]u8 = undefined;
    var ll: [50]u8 = undefined;

    drawKeyFrame(x1, x2, y1, y2, videoMode, topLine);

    _ = frontier_char_string.xcopy(&l, label, @intCast(stringByteLength(label) + 1));

    // Continue with the trimmed label: truncate only if it will not fit even
    // compressed. The uncompressed width then drives the compress decision, or
    // wide labels print uncompressed.
    _ = stringCopy(&ll, frontier_radio_button_catalog.figlabel(&l, showText, showValue));
    _ = trimKey(&ll, 0);
    w = @intCast(frontier_screen.stringWidthC47(&ll, stdNoEnlarge, 0, 0, 0));
    if ((showCb >= 0) or (@as(i32, w) >= @divTrunc((@as(i32, @intCast(minI(x2, SCREEN_WIDTH))) - maxI(0, x1)) * 3, 4))) {
        w = @intCast(frontier_screen.stringWidthC47(&ll, stdNoEnlarge, 1, 0, 0));
        if (showCb >= 0) {
            w = w + 8;
        }
        compressString = 1;
        _ = frontier_screen.showString(&ll, &standardFont, @bitCast(@as(i32, @divTrunc(x1 + x2 - w, 2))), @intCast(y1 + 2), videoMode, 0, 0);
        compressString = 0;
    } else {
        // Clearly short enough, so no trimming was needed anyway.
        _ = frontier_screen.showString(&ll, &standardFont, @bitCast(@as(i32, @divTrunc(x1 + x2 - w, 2))), @intCast(y1 + 2), videoMode, 0, 0);
    }

    if (showCb >= 0) {
        if (videoMode == vmNormal) {
            if (showCb == RB_FALSE) {
                frontier_addons.RB_UNCHECKED(@bitCast(@as(i32, x2 - 11)), @bitCast(@as(i32, y2 - 16)));
            } else if (showCb == RB_TRUE) {
                frontier_addons.RB_CHECKED(@bitCast(@as(i32, x2 - 11)), @bitCast(@as(i32, y2 - 16)));
            } else if (showCb == CB_TRUE) {
                frontier_addons.CB_CHECKED(@bitCast(@as(i32, x2 - 11)), @bitCast(@as(i32, y2 - 16)));
            } else if (showCb == CB_FALSE) {
                frontier_addons.CB_UNCHECKED(@bitCast(@as(i32, x2 - 11)), @bitCast(@as(i32, y2 - 16)));
            } else if (showCb == MB_FALSE) {
                frontier_addons.MB_MACRO(@bitCast(@as(i32, x2 - 11)), @bitCast(@as(i32, y2 - 16)));
            } else if (showCb == MB_TRUE) {
                frontier_addons.MB_MACRO_CHECKED(@bitCast(@as(i32, x2 - 11)), @bitCast(@as(i32, y2 - 16)));
            }
        }
    }

    showPanelledView(x1, x2, y1, videoMode);
}

pub export fn isFunctionItemAMenu(item: i16) callconv(.c) bool_t {
    return @intFromBool(item == ITM_PLOT_SCATR or
        item == ITM_DRM or
        item == ITM_PLOT_ASSESS or
        item == ITM_HPLOT or
        item == ITM_DRAW or
        item == ITM_DRAW_LU or
        item == ITM_CFG or
        item == ITM_GAP_L or
        item == ITM_GAP_RX or
        item == ITM_GAP_R or
        item == ITM_PLOT_STAT or
        item == ITM_PLTf or
        item == ITM_EQ_NEW or
        item == ITM_SIM_EQ or
        item == ITM_DELITM or
        item == ITM_M_EDI or
        item == ITM_M_EDIN or
        item == ITM_CLKp2 or
        item == ITM_PLTFCNS or
        item == ITM_BITSp2 or
        item == ITM_ROUNDMM);
}

var FF: [16]u8 = undefined;
fn changeDotAndIJ(item: i16, itemN: [*c]const u8) [*c]const u8 {
    if ((item == ITM_DREAL or item == SFL_DREAL) and itemN[3] == '.') {
        _ = stringCopy(&FF, itemN);
        FF[3] = RADIX34_MARK_CHAR();
        return &FF;
    } else if (getSystemFlag(FLAG_CPXj) != 0) {
        _ = stringCopy(&FF, itemN);
        if ((item == ITM_op_j or item == ITM_op_j_pol or item == ITM_op_j_SIGN) and FF[1] == STD_op_i[1]) {
            FF[1] +%= 1;
        }
        if (item == ITM_EE_EXP_TH and FF[3] == STD_SUP_i[1]) {
            FF[3] +%= 1;
        }
        return &FF;
    }
    return itemN;
}

const mstr = struct { modeName: [5]u8 };
const modeNames = [_]mstr{
    .{ .modeName = [5]u8{ 'A', 'L', 'L', 0, 0 } },
    .{ .modeName = [5]u8{ 'F', 'I', 'X', 0, 0 } },
    .{ .modeName = [5]u8{ 'S', 'C', 'I', 0, 0 } },
    .{ .modeName = [5]u8{ 'E', 'N', 'G', 0, 0 } },
    .{ .modeName = [5]u8{ 'S', 'I', 'G', 0, 0 } },
    .{ .modeName = [5]u8{ 'P', 'F', 'X', 0, 0 } },
};

fn placeSubscript(itemNr: i16, flt: bool_t, tmpF: f32, itemName: [*c]u8, tmpS: [*c]u8, tmpSS: [*c]u8, showText: [*c]u8) void {
    if (flt != 0 and tmpF == @as(f32, @floatFromInt(@as(i32, @trunc(tmpF)))) and
        ((tmpF >= 0 and tmpF < (if (itemNr == VAR_NPPER or itemNr == VAR_PMT) @as(f32, 100000.0) else @as(f32, 1000000.0))) or
            (tmpF < 0 and -tmpF < (if (itemNr == VAR_NPPER or itemNr == VAR_PMT) @as(f32, 10000.0) else @as(f32, 100000.0)))))
    {
        abi.fmtCStr(tmpS, "{d}", .{@as(c_int, @trunc(tmpF))});
    } else {
        if (tmpF > 0 and tmpF < 1.0e-34) {
            _ = strcpy(tmpS, concat2(STD_GAUSS_WHITE_R, STD_SUB_0));
        } else if (tmpF < 0 and tmpF > -1.0e-34) {
            _ = strcpy(tmpS, concat2(STD_GAUSS_WHITE_L, STD_SUB_0));
        } else if (tmpF > 1.0e34) {
            _ = strcpy(tmpS, concat2(STD_GAUSS_WHITE_R, STD_GAUSS_WHITE_R));
        } else if (tmpF < -1.0e34) {
            _ = strcpy(tmpS, concat2(STD_GAUSS_WHITE_L, STD_GAUSS_WHITE_L));
        } else {
            var convertedRealPerfectly: bool = undefined;
            var tmpBuf: [100]u8 = undefined;
            // 400 / 6 is the key. trimKey cuts the right hand side, the value, off any drawn string of 66 px or more, and the narrowest key takes one column of frame inside
            // that, so 65 is the limit. Measured over 576 keys, the subscript form drawn is never wider than the string tested here.
            _ = strcpy(tmpS, frontier_plotstat.formatDoubleWidth(REGISTER_REAL34_DATA(@intCast(indexOfItems[@intCast(itemNr)].param)), 4, itemName, &convertedRealPerfectly, 400 / 6 - 1, &tmpBuf, 60));
            if (tmpS[0] == '?' or strchr(tmpS, 'E') != null) {
                switch (itemNr) {
                    VAR_ULIM, VAR_LLIM, VAR_UEST, VAR_LEST => {
                        _ = stringCopy(itemName + 3, STD_SPACE_4_PER_EM);
                    },
                    VAR_IPonA, VAR_PPERonA, VAR_CPERonA => {
                        _ = stringCopy(itemName + 1, concat2(STD_SUB_a, STD_SPACE_4_PER_EM));
                    },
                    VAR_PV => {
                        _ = stringCopy(itemName + 1, STD_SUB_v);
                    },
                    VAR_FV => {
                        itemName[1] = 0;
                    },
                    VAR_PMT => {
                        _ = stringCopy(itemName + 1, STD_SUB_m);
                    },
                    else => {},
                }
                _ = strcpy(tmpS, frontier_plotstat.formatDoubleWidth(REGISTER_REAL34_DATA(@intCast(indexOfItems[@intCast(itemNr)].param)), 4, itemName, &convertedRealPerfectly, 400 / 6 - 1, &tmpBuf, 60));
            }
        }
    }

    _ = frontier_plotstat.radixProcess(tmpSS, tmpS);
    // for very short numerics, add one space, and only where the key still holds it: the width tests above were made on the value without this space, and a key already at
    // the limit would lose the value to trimKey.
    var padded: [128]u8 = undefined;
    abi.fmtBufZ(&padded, "{s}\xa0\x04{s}", .{ @as([*:0]const u8, itemName), @as([*:0]const u8, tmpSS) });
    if (stringByteLength(tmpSS) < 4 and frontier_screen.stringWidthC47(&padded, stdNoEnlarge, @intFromBool(nocompress == 0), 0, 0) < (400 / 6 - 1)) {
        abi.fmtCStr(tmpS, "\xa0\x04{s}", .{@as([*:0]const u8, tmpSS)});
    } else {
        abi.fmtCStr(tmpS, "{s}", .{@as([*:0]const u8, tmpSS)});
    }
    // tmpS, not tmpSS: the short-number case above prefixed it with a space.
    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), tmpS);
}
// concat2: build a small comptime-known concatenation of two byte strings on a
// scratch buffer. Used to reproduce C string-literal concatenation (e.g.
// STD_GAUSS_WHITE_R STD_SUB_0). The two operands here are always short STD_*.
// The C writes these as adjacent string literals, which the compiler pastes into
// one constant. Doing the same at comptime keeps them in read-only memory instead
// of a RAM scratch buffer.
fn concat2(comptime a: anytype, comptime b: anytype) [*c]const u8 {
    const joined = comptime blk: {
        const sa: []const u8 = std.mem.span(@as([*:0]const u8, a));
        const sb: []const u8 = std.mem.span(@as([*:0]const u8, b));
        break :blk sa ++ sb ++ "\x00";
    };
    return joined.ptr;
}
extern fn strlen(s: [*c]const u8) usize;
fn strlenc(s: [*c]const u8) usize {
    return strlen(s);
}

/// One significant digit of an accuracy setting, in the shape %G would give it:
/// fixed notation from 1 down to 0.0001 and an exponent below that. Rounds half
/// up, and takes its decimal separator from the radix-mark setting.
fn accToString(s: [*c]u8, x: f32) void {
    var e: i16 = 0;
    var m: f64 = x;
    while (m != 0 and m < 1.0) {
        m *= 10.0;
        e -= 1;
    }
    var d: i16 = @trunc(m + 0.5);
    if (d >= 10) {
        d = 1;
        e += 1;
    }
    if (e >= -4 and e <= 0) { // fixed notation "1", "0.5" .. "0.0001", as %G does
        var i: usize = 0;
        if (e == 0) {
            s[i] = '0' + @as(u8, @intCast(d));
            i += 1;
        } else {
            s[i] = '0';
            i += 1;
            s[i] = RADIX34_MARK_CHAR();
            i += 1;
            var z: i16 = 0;
            while (z < -e - 1) : (z += 1) {
                s[i] = '0';
                i += 1;
            }
            s[i] = '0' + @as(u8, @intCast(d));
            i += 1;
        }
        s[i] = 0;
    } else {
        abi.fmtCStr(s, "{d}E-{f}", .{ d, abi.cZeroPadded(-e, 2) });
    }
}

fn changeSoftKey(menuNr: i16, itemNr: i16, itemName: [*c]u8, vm: *videoMode_t, showCb: *i8, showValue: *i16, showText: [*c]u8) void {
    _ = menuNr;
    var tmpF: f32 = 0;
    var tmpS: [30]u8 = undefined;
    var tmpSS: [20]u8 = undefined;
    var tmpR: real_t = undefined;
    vm.* = if ((itemNr < 0) or (isFunctionItemAMenu(@intCast(itemNr)) != 0)) vmReverse else vmNormal;
    showCb.* = NOVAL;
    showValue.* = NOVAL;
    showText[0] = 0;
    _ = stringCopy(itemName, NOTEXT);
    showText[0] = 0;

    if (itemNr > 0) {
        showCb.* = frontier_radio_button_catalog.fnCbIsSet(@intCast(itemNr));
        showValue.* = frontier_radio_button_catalog.fnItemShowValue(@intCast(itemNr));

        switch (itemNr) {
            VAR_ACC => {
                real34ToReal(REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC), &tmpR);
                if (realIsZero(&tmpR)) {
                    _ = strcpy(&tmpS, "0");
                } else {
                    frontier_register_value_conversions.realToFloat(&tmpR, &tmpF);
                    if (tmpF < 0) {
                        _ = strcpy(&tmpS, "NEG");
                    } else if (tmpF < 1.0e-34) {
                        _ = strcpy(&tmpS, concat2(STD_GAUSS_WHITE_L, "1E-34"));
                    } else if (tmpF > 1) {
                        _ = strcpy(&tmpS, concat2(STD_GAUSS_WHITE_R, "1"));
                    } else {
                        accToString(&tmpS, tmpF);
                    }
                }
                _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &tmpS);
            },
            ITM_PZOOMY, ITM_MZOOMY => {
                if (PLOT_ZMY == zoomOverride) {
                    _ = strcpy(&tmpS, concat2(STD_SPACE_6_PER_EM, STD_SUB_X));
                    showValue.* = NOVAL;
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &tmpS);
                }
            },
            ITM_IPLUS, ITM_IMINUS => {
                if (isMatrixIndexed() != 0 and frontier_register_value_conversions.getRegisterAsRealQuiet(REGISTER_I, &tmpR)) {
                    abi.fmtCStr(&tmpS, "\xa0\x04\xa0\x04{d}", .{@as(u32, @as(u16, @truncate(frontier_real_type.realToUint32C47(&tmpR, null))))});
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &tmpS);
                    showValue.* = NOVAL;
                }
            },
            ITM_JPLUS, ITM_JMINUS => {
                if (isMatrixIndexed() != 0 and frontier_register_value_conversions.getRegisterAsRealQuiet(REGISTER_J, &tmpR)) {
                    abi.fmtCStr(&tmpS, "\xa0\x04\xa0\x04{d}", .{@as(u32, @as(u16, @truncate(frontier_real_type.realToUint32C47(&tmpR, null))))});
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &tmpS);
                    showValue.* = NOVAL;
                }
            },
            VAR_ULIM, VAR_LLIM, VAR_UX, VAR_LX, VAR_UEST, VAR_LEST, VAR_UY, VAR_LY, ITM_STORCL_FV, ITM_STORCL_IPonA, ITM_STORCL_IP, ITM_STORCL_NPPER, ITM_STORCL_PPERonA, ITM_STORCL_CPERonA, ITM_STORCL_PMT, ITM_STORCL_PV, VAR_IPonA, VAR_Ip, VAR_NPPER, VAR_PPERonA, VAR_CPERonA, VAR_PV, VAR_FV, VAR_PMT => {
                _ = stringCopy(itemName, &indexOfItems[@intCast(itemNr)].itemSoftmenuName);
                placeSubscript(itemNr, 0, tmpF, itemName, &tmpS, &tmpSS, showText);
                return;
            },
            ITM_AMORT_P1 => {
                _ = stringCopy(itemName, &indexOfItems[@intCast(itemNr)].itemSoftmenuName);
                tmpF = @floatFromInt(amortP1);
                placeSubscript(itemNr, 1, tmpF, itemName, &tmpS, &tmpSS, showText);
                return;
            },
            ITM_AMORT_P2 => {
                _ = stringCopy(itemName, &indexOfItems[@intCast(itemNr)].itemSoftmenuName);
                tmpF = @floatFromInt(amortP2);
                placeSubscript(itemNr, 1, tmpF, itemName, &tmpS, &tmpSS, showText);
                return;
            },
            ITM_DSP, ITM_UNIT => {
                if (getSystemFlag(FLAG_2TO10) != 0 and displayFormat == DF_UN) {
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), STD_SUB_i);
                }
            },
            ITM_DSPCYCLE => {
                switch (showValue.*) {
                    32700, 32701, 32702, 32703, 32704, 32705 => {
                        _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &modeNames[@intCast(showValue.* - 32700)].modeName);
                        showValue.* = NOVAL;
                    },
                    else => {},
                }
            },
            ITM_SCR => {
                switch (showValue.*) {
                    NC_NORMAL => {
                        showValue.* = NOVAL;
                    },
                    NC_SUBSCRIPT => {
                        _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), if (alphaCase == AC_LOWER) concat3(STD_SUB_s, STD_SUB_u, STD_SUB_b) else if (alphaCase == AC_UPPER) concat3(STD_SUB_S, STD_SUB_U, STD_SUB_B) else "");
                        showValue.* = NOVAL;
                        _ = stringCopy(itemName, &indexOfItems[@intCast(itemNr)].itemSoftmenuName);
                        itemName[0] = STD_alpha[0];
                        itemName[1] = STD_alpha[1];
                        itemName[2] = 0;
                        return;
                    },
                    NC_SUPERSCRIPT => {
                        _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), if (alphaCase == AC_LOWER) concat3(STD_SUP_s, STD_SUP_u, STD_SUP_p) else if (alphaCase == AC_UPPER) concat3(STD_SUP_S, STD_SUP_U, STD_SUP_P) else "");
                        showValue.* = NOVAL;
                        _ = stringCopy(itemName, &indexOfItems[@intCast(itemNr)].itemSoftmenuName);
                        itemName[0] = STD_alpha[0];
                        itemName[1] = STD_alpha[1];
                        itemName[2] = 0;
                        return;
                    },
                    else => {},
                }
            },
            ITM_DENMAX2 => {
                // uint32_t -> int16_t, truncating mod 2^16 as the C assignment does
                showValue.* = @bitCast(@as(u16, @truncate(denMax)));
                if (denMax == 0) {
                    _ = strcpy(showText, concat3(STD_SUB_m, STD_SUB_a, STD_SUB_x));
                    showText[6] = 0;
                    showValue.* = NOVAL;
                }
            },
            ITM_YY_DFLT => {
                showValue.* = @intCast(lastCenturyHighUsed & (YY_MASK_TRACKING - 1));
                showText[0] = 0;
                if ((lastCenturyHighUsed & YY_MASK_OFF) != 0) {
                    showValue.* = NOVAL;
                    _ = strcpy(showText, concat3(STD_SUB_o, STD_SUB_f, STD_SUB_f));
                }
                if ((lastCenturyHighUsed & YY_MASK_TRACKING) != 0) {
                    _ = strcat(showText, concat2(STD_SPACE_3_PER_EM, STD_SUB_t));
                }
            },
            ITM_GAP_L => {
                if (gapItemLeft == ITM_NULL) {
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), "\x01\x01");
                } else {
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &indexOfItems[@intCast(gapItemLeft)].itemSoftmenuName);
                }
                showValue.* = NOVAL;
            },
            ITM_GAP_RX => {
                _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &indexOfItems[@intCast(gapItemRadix)].itemSoftmenuName);
                showValue.* = NOVAL;
            },
            ITM_GAP_R => {
                if (gapItemRight == ITM_NULL) {
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), "\x01\x01");
                } else {
                    _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &indexOfItems[@intCast(gapItemRight)].itemSoftmenuName);
                }
                showValue.* = NOVAL;
            },
            ITM_GRP_L => {
                showValue.* = @intCast(grpGroupingLeft);
            },
            ITM_GRP1_L => {
                showValue.* = @intCast(grpGroupingGr1Left);
            },
            ITM_GRP1_L_OF => {
                showValue.* = @intCast(grpGroupingGr1LeftOverflow);
            },
            ITM_GRP_R => {
                showValue.* = @intCast(grpGroupingRight);
            },
            ITM_GRP_HEX => {
                showValue.* = @intCast(grpGroupingHex);
            },
            ITM_GRP_BIN => {
                showValue.* = @intCast(grpGroupingBin);
            },
            ITM_DRM => {
                _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), STD_SPACE_3_PER_EM);
                _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &indexOfItems[@intCast(@as(i16, displayRoundingMode) + ITM_RM_HALF_EVEN)].itemSoftmenuName);
                showValue.* = NOVAL;
            },
            ITM_ROUNDMM => {
                _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), STD_SPACE_3_PER_EM);
                _ = stringCopy(showText + @as(usize, @intCast(stringByteLength(showText))), &indexOfItems[@intCast(@as(i16, roundingMode) + ITM_RM_HALF_EVEN)].itemSoftmenuName);
                showValue.* = NOVAL;
            },
            ITM_SET_42ALPHA, ITM_SET_42ALPHAX => {
                if (FIRST_LETTERED_REGISTER <= alphaRegister and alphaRegister <= REGISTER_W) {
                    abi.fmtCStr(showText + @as(usize, @intCast(stringByteLength(showText))), "{s}", .{@as([*:0]const u8, frontier_radio_button_catalog.stringToSub(&registerLetter[alphaRegister - FIRST_LETTERED_REGISTER]))});
                    showValue.* = NOVAL;
                } else if (FIRST_NAMED_VARIABLE <= alphaRegister and alphaRegister <= LAST_NAMED_VARIABLE) {
                    abi.fmtCStr(showText + @as(usize, @intCast(stringByteLength(showText))), "{s}", .{@as([*:0]const u8, frontier_radio_button_catalog.stringToSub(if (itemNr == ITM_SET_42ALPHA) "var" else "vr"))});
                    showValue.* = NOVAL;
                }
            },
            else => {},
        }

        if (itemNr == 9999) {
            _ = stringCopy(itemName, &indexOfItems[@intCast(if (getSystemFlag(FLAG_MULTx) == 0) @as(i16, ITM_DOT) else @as(i16, ITM_CROSS))].itemSoftmenuName);
            return;
        } else if ((indexOfItems[@intCast(itemNr)].status & CAT_STATUS) == CAT_CNST) {
            _ = stringCopy(itemName, &indexOfItems[@intCast(itemNr)].itemCatalogName);
        } else {
            _ = stringCopy(itemName, changeDotAndIJ(itemNr, &indexOfItems[@intCast(itemNr)].itemSoftmenuName));
            return;
        }
    } else if (itemNr < 0) {
        if (itemNr == -%@as(i16, MNU_PRINTER)) {
            switch (printerState.printer_model) {
                PRINTER_HP => {
                    abi.fmtCStr(showText + @as(usize, @intCast(stringByteLength(showText))), "\xa0\x04{s}", .{@as([*:0]const u8, frontier_radio_button_catalog.stringToSub(&indexOfItems[@intCast(ITM_PRINTERHP)].itemSoftmenuName))});
                },
                PRINTER_MARTEL => {
                    abi.fmtCStr(showText + @as(usize, @intCast(stringByteLength(showText))), "{s}", .{@as([*:0]const u8, frontier_radio_button_catalog.stringToSub(&indexOfItems[@intCast(ITM_PRINTERMARTEL)].itemSoftmenuName))});
                },
                PRINTER_OTHER => {
                    abi.fmtCStr(showText + @as(usize, @intCast(stringByteLength(showText))), "\xa0\x04{s}", .{@as([*:0]const u8, frontier_radio_button_catalog.stringToSub(&indexOfItems[@intCast(ITM_PRINTEROTHER)].itemSoftmenuName))});
                },
                else => {},
            }
        }
        _ = stringCopy(itemName, &indexOfItems[@intCast(-%itemNr)].itemSoftmenuName);
        return;
    }
}
// Three-operand form of the same comptime paste.
fn concat3(comptime a: anytype, comptime b: anytype, comptime c: anytype) [*c]const u8 {
    const joined = comptime blk: {
        const sa: []const u8 = std.mem.span(@as([*:0]const u8, a));
        const sb: []const u8 = std.mem.span(@as([*:0]const u8, b));
        const sc: []const u8 = std.mem.span(@as([*:0]const u8, c));
        break :blk sa ++ sb ++ sc ++ "\x00";
    };
    return joined.ptr;
}

pub export fn savedspace(itemNr: i16) callconv(.c) bool_t {
    // Each cluster of case labels is gated by its build option; an itemNr
    // matching an enabled cluster (or 9999) returns true. Mirrors the upstream
    // savedspace() #if-gated switch.
    // !OPTION_TVM_AMORT strikes out -MNU_AMORT together with the six AMORT items,
    // on the DM42 packages that drop the option.
    if (comptime !option_tvm_amort) {
        switch (itemNr) {
            -3011, 2716, 2717, 2718, 2719, 2720, 2721 => return 1,
            else => {},
        }
    }
    if (comptime strip_ortho) {
        switch (itemNr) {
            -3093, 1483, 1505, 1506, 1550, 1623, 1627, 1484 => return 1,
            else => {},
        }
    }
    // !OPTION_STOPWATCH strikes out ITM_TIMER. OPTION_STOPWATCH is defined for
    // every target z47 builds, so that cluster is empty and is omitted.
    if (comptime strip_bessel) {
        switch (itemNr) {
            1492, 1665 => return 1,
            else => {},
        }
    }
    // !OPTION_PRIME strikes out ITM_NEXTP and ITM_PRIME. OPTION_PRIME is defined
    // for every target z47 builds, so that cluster is empty and is omitted.
    // !OPTION_ALGDEP strikes out ITM_XtoPOLY and ITM_VtoSUM0.
    if (comptime !option_algdep) {
        switch (itemNr) {
            1971, 1972 => return 1,
            else => {},
        }
    }
    if (comptime strip_elliptic) {
        switch (itemNr) {
            -3055, 1682, 1683, 1684, 1726, 1727, 1728, 1584, 1763, 1764, 1765, 2104, 2105, 2599, 2598, 2395 => return 1,
            else => {},
        }
    }
    // STKTO3x1 / 3x1TOSTK: struck out only when BOTH options are off, since either
    // one keeps the 3-element stack conversions reachable.
    if (comptime (!(option_vector or option_elec))) {
        switch (itemNr) {
            1931, 2041 => return 1,
            else => {},
        }
    }
    // The stk<->v exchanges (stkexV2/V3/V4, STKtoV*/V*toSTK) ride on OPTION_VECTOR
    // alone: fnExchangeStkToMx returns without doing anything when it is off.
    if (comptime (!option_vector)) {
        switch (itemNr) {
            2495, 2496, 1968, 2475, 2477, 2702, 2703, 1966, 1967 => return 1,
            else => {},
        }
    }
    // VECtoREG/REGtoVEC are listed nowhere: the matrix ops still need them.
    if (comptime (!option_vector)) {
        switch (itemNr) {
            2493, 2494, 2492, 2490, 2491, 2471, 2470, 2479, 2480, 2481 => return 1,
            else => {},
        }
    }
    // EE_RCL_V/I/Z and EE_STO_V/I/Z stay live: they run fn3Rcl and fn3Sto, which
    // carry no gate and are needed by the X.FN and stack menus.
    if (comptime (!option_elec)) {
        switch (itemNr) {
            1824, 1825, 1823, 1826, 1813, 1812, 1814, 1815, 2624 => return 1,
            else => {},
        }
    }
    // !OPTION_XFN_1000: the fifteen 1000-digit X.FN items.
    if (comptime !option_xfn_1000) {
        switch (itemNr) {
            2583, 2572, 2562, 2571, 2568, 2567, 2580, 2577, 2578, 2584, 2570, 2569, 2579, 2556, 2557 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_CAUCH: MNU_CAUCH and CAUCHP, CAUCH, CAUCHU, CAUCHM1.
    if (comptime !option_dist_cauch) {
        switch (itemNr) {
            -2975, 1213, 1214, 1215, 1216 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_CHI2: MNU_CHI2 and chi2Px, chi2x, chi2ux, chi2M1.
    if (comptime !option_dist_chi2) {
        switch (itemNr) {
            -2976, 1273, 1274, 1275, 1276 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_EXPON: MNU_EXPON and EXPONP, EXPON, EXPONU, EXPONM1.
    if (comptime !option_dist_expon) {
        switch (itemNr) {
            -2979, 1218, 1219, 1220, 1221 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_WEIBL: MNU_WEIBL and WEIBLP, WEIBL, WEIBLU, WEIBLM1.
    if (comptime !option_dist_weibl) {
        switch (itemNr) {
            -2991, 1268, 1269, 1270, 1271 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_LOGIS: MNU_LOGIS and LOGISP, LOGIS, LOGISU, LOGISM1.
    if (comptime !option_dist_logis) {
        switch (itemNr) {
            -2984, 1243, 1244, 1245, 1246 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_T: MNU_T and TPX, TX, TUX, TM1P.
    if (comptime !option_dist_t) {
        switch (itemNr) {
            -2989, 1263, 1264, 1265, 1266 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_GEV: MNU_GEV and GEVP, GEV, GEVU, GEVM1.
    if (comptime !option_dist_gev) {
        switch (itemNr) {
            -2982, 1282, 1283, 1284, 1285 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_PRTO: MNU_PARETO and the Prto and Prto2 items.
    if (comptime !option_dist_prto) {
        switch (itemNr) {
            -2986, 1287, 1288, 1289, 1290, 1291, 1292, 1293, 1294 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_UNFM: MNU_UNIFORM, MNU_DISUNIFORM and the Unfm and DisU items.
    if (comptime !option_dist_unfm) {
        switch (itemNr) {
            -2990, 2601, 2602, 2603, 2604, -2978, 2606, 2607, 2608, 2609 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_NORML: MNU_NORML, the Norml, LgNrm and StdNorml items, and ERFC,
    // which is the normal CDF in disguise.
    if (comptime !option_dist_norml) {
        switch (itemNr) {
            -2985, 1253, 1254, 1255, 1256, 1238, 1239, 1240, 1241, -2988, 1278, 1279, 1280, 1281, 1467 => return 1,
            else => {},
        }
    }
    // !OPTION_DIST_BINOM: the six of group 3 come out together, F, Binom, NBin,
    // Hyper, Poiss and Geom, with their menus.
    if (comptime !option_dist_binom) {
        switch (itemNr) {
            -2980, -2974, -2983, -2987, -2981, 1223, 1224, 1225, 1226, 1208, 1209, 1210, 1211, 1248, 1249, 1250, 1251, 1233, 1234, 1235, 1236, 1258, 1259, 1260, 1261, 1228, 1229, 1230, 1231 => return 1,
            else => {},
        }
    }
    // !OPTION_UNIT_ALGEBRA: MNU_UNITS to MNU_NIM_UNITS.
    if (comptime !option_unit_algebra) {
        switch (itemNr) {
            -3211...-3191 => return 1,
            else => {},
        }
    }
    // !OPTION_EIGEN: EIGVAL, EIGVEC, M.QR and MSQRT.
    if (comptime !option_eigen) {
        switch (itemNr) {
            1456, 1457, 1646, 2727 => return 1,
            else => {},
        }
    }
    // !OPTION_SLVP_POLY: strike out ITM_SLVP and V->EQ on the packages that drop them.
    if (comptime !option_slvp_poly) {
        switch (itemNr) {
            1965, 1969 => return 1,
            else => {},
        }
    }
    switch (itemNr) {
        9999 => return 1,
        else => {},
    }
    return 0;
}

const typeStrikeOut: u8 = 1;
const typeStrikeThrough: u8 = 2;
fn strokeStrike(type_: u8, condition: bool_t, xStroke: *i16, yStroke: *i16, x: i16, y: i16) void {
    _ = y; // strokeStrike does not use y (matches upstream).
    xStroke.* = x * 67 + 1 + 9;
    while (xStroke.* < x * 67 + 66 - 10) : (xStroke.* += 1) {
        if (type_ == typeStrikeOut) {
            if (@rem(@as(i32, xStroke.*), 3) == 0) {
                yStroke.* -= 1;
            }
        }
        if (condition != 0) {
            setBlackPixel(@intCast(xStroke.*), @bitCast(@as(i32, yStroke.* - 3)));
        } else {
            setWhitePixel(@intCast(xStroke.*), @bitCast(@as(i32, yStroke.* - 3)));
        }
    }
}

pub export fn fnStrikeOutIfNotCoded(itemNr: i16, x: i16, y: i16) callconv(.c) void {
    if (itemNr == -%@as(i16, MNU_HOME) or itemNr == -%@as(i16, MNU_PFN)) {
        return;
    }
    var strike: i16 = 0;
    if (itemNr > 0) {
        // C compares indexOfItems[i].func to the itemToBeCoded FUNCTION address.
        if (indexOfItems[@intCast(itemNr)].func == @as(?*const fn (u16) callconv(.c) void, &frontier_items.itemToBeCoded) or savedspace(itemNr) != 0) {
            strike = 1;
        }
    } else if (itemNr < 0) {
        var m: i16 = 0;
        while (softmenu[@intCast(m)].menuItem != 0) {
            if (softmenu[@intCast(m)].menuItem == @as(i16, @intCast(itemNr))) {
                break;
            }
            m += 1;
        }
        if ((softmenu[@intCast(m)].numItems == 0 or savedspace(itemNr) != 0) and m >= NUMBER_OF_DYNAMIC_SOFTMENUS) {
            strike = -1;
        }
    }

    if (strike != 0) {
        var yStroke: i16 = SCREEN_HEIGHT - y * 23 - 1;
        var xStroke: i16 = undefined;
        strokeStrike(typeStrikeOut, @intFromBool(strike == 1), &xStroke, &yStroke, x, y);
    }
}

pub export fn fnStrikeThroughIfNA(itemNr: i16, x: i16, y: i16) callconv(.c) void {
    var yStroke: i16 = SCREEN_HEIGHT - y * 23 - 9;
    var xStroke: i16 = undefined;
    if (frontier_items.itemNotAvail(itemNr) != 0) {
        strokeStrike(typeStrikeThrough, @intFromBool(itemNr > 0), &xStroke, &yStroke, x, y);
    }
}

// Diagonal hatch drawn over an already-rendered softkey.
pub export fn diagonalsOnTop(x1: i16, x2: i16, y1: i16, y2: i16, vm: videoMode_t) callconv(.c) void {
    var line: i16 = y1 + 3;
    while (line < y2 - 2) : (line += 1) {
        var col: i16 = x1 + 3 + @as(i16, @intCast(@rem(@as(i32, line), 6)));
        while (col < x2 - 2) : (col += 6) {
            if (vm == vmNormal) {
                setBlackPixel(@intCast(col), @intCast(line));
            } else {
                setWhitePixel(@intCast(col), @intCast(line));
            }
        }
    }
}

const menuOps_t = u8;
const openMenu: menuOps_t = 0;
const closeMenu: menuOps_t = 1;

fn setScreenUpdateFromMenu(id: i16, op: menuOps_t) void {
    _ = op; // the close actions are in softmenuCloseHandler; the open and close repaints are the same
    switch (id) {
        -%@as(i16, MNU_XXFCNS), -%@as(i16, MNU_EQN), -%@as(i16, MNU_DISTR), -%@as(i16, MNU_EQ_EDIT), -%@as(i16, MNU_Solver_TOOL) => {
            screenUpdatingMode = SCRUPD_AUTO;
            screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
        },
        -%@as(i16, MNU_MVAR) => {
            screenUpdatingMode = SCRUPD_AUTO;
            screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
        },
        else => {},
    }
}

// The single point for the teardown of a softmenu leaving the stack. Every route
// that removes an entry calls it: the pop in popSoftmenu, the eviction of the
// bottom entry when pushSoftmenu shifts a full stack, and the two stack-removal
// helpers, removeMenuFromStack and removeUserMenuFromStack. A close action keyed
// by menu item belongs here, not in setScreenUpdateFromMenu, which runs on the
// visible pop alone. The re-open collapse in pushSoftmenu lifts an open menu to
// slot 0 without removing it, so it closes nothing and does not call this.
fn softmenuCloseHandler(id: i16) void {
    switch (id) {
        -%@as(i16, MNU_XXFCNS), -%@as(i16, MNU_EQN), -%@as(i16, MNU_DISTR), -%@as(i16, MNU_EQ_EDIT), -%@as(i16, MNU_Solver_TOOL) => {
            solverEstimatesUsed = 0; // leaving a solver menu clears the estimates-used mark, whatever route takes it off the stack
        },
        else => {},
    }
}

pub export var BASE_OVERRIDEONCE: bool_t = 0;

var menuTopLineY: i16 = 0; // the row the menu top line and its triangles are drawn on
var menuTopLineShown: bool_t = 0; // false while the open menu has no top line
var menuTopLineMenu: i16 = 0; // the menu the drawn top line belongs to

pub export fn showMenuTopLine() callconv(.c) void {
    // SHOW and WHO put the blank menu up over the screen, so a line recorded for
    // another menu is no longer on it.
    if (menuTopLineShown == 0 or menuTopLineMenu != currentMenu()) {
        return;
    }

    var x: i16 = 0;
    while (x < (if (GRAPHMODE()) @divTrunc(SCREEN_WIDTH, 3) else SCREEN_WIDTH)) : (x += 1) {
        if (@rem(@as(i32, x), 8) < 4) {
            setBlackPixel(@intCast(x), @intCast(menuTopLineY));
        } else {
            setWhitePixel(@intCast(x), @intCast(menuTopLineY));
        }
    }

    // Triangles indicating more menus, drawn around the top line's centre point.
    const t: f32 = 5;
    const t_o: f32 = 1.6 * t; // offset
    const tt_o: f32 = 2; // total offset
    lcd_fill_rect(0, @intCast(@as(i32, menuTopLineY) - @as(i32, @trunc(t))), 20, @trunc(t + 1), 0); // (see screen.zig: _selectiveClearScreen)
    var xx: i16 = 0;
    while (xx <= @as(i16, @trunc(t))) : (xx += 1) {
        if (catalog == 0) {
            lcd_fill_rect(@intCast(xx), @intCast(@as(i32, @trunc(tt_o - t)) + menuTopLineY - xx + @as(i32, @trunc(t))), @intCast(2 * (@as(i32, @trunc(t)) - xx)), 1, 1);
            lcd_fill_rect(@intCast(xx + @as(i16, @trunc(t_o))), @intCast(@as(i32, @trunc(tt_o - t)) + menuTopLineY - @as(i32, @trunc(t)) + xx + @as(i32, @trunc(t))), @intCast(2 * (@as(i32, @trunc(t)) - xx)), 1, 1);
        } else {
            if (xx != @as(i16, @trunc(t))) {
                lcd_fill_rect(@intCast(xx), @intCast(@as(i32, @trunc(tt_o - t)) + menuTopLineY - xx + @as(i32, @trunc(t))), 2, 1, 1);
                lcd_fill_rect(@intCast(xx + 2 * (@as(i16, @trunc(t)) - xx) - 1), @intCast(@as(i32, @trunc(tt_o - t)) + menuTopLineY - xx + @as(i32, @trunc(t))), 2, 1, 1);
                lcd_fill_rect(@intCast(xx + @as(i16, @trunc(t_o))), @intCast(@as(i32, @trunc(tt_o - t)) + menuTopLineY - @as(i32, @trunc(t)) + xx + @as(i32, @trunc(t))), 2, 1, 1);
                lcd_fill_rect(@intCast(xx + @as(i16, @trunc(t_o)) + 2 * (@as(i16, @trunc(t)) - xx) - 1), @intCast(@as(i32, @trunc(tt_o - t)) + menuTopLineY - @as(i32, @trunc(t)) + xx + @as(i32, @trunc(t))), 2, 1, 1);
            }
        }
    }
}

// A cell of a UNITS menu shows a unit, and one of the prefix menu an SI prefix: the
// row gives the operation. f converts to the unit, or re-expresses the quantity in the
// prefix, and g divides by the unit; a prefix has no g row. Returns the item, or
// ITM_NULL where the menu has nothing for the cell. Outside its own menu the index of
// a cell means nothing, and the name the item already has stays.
fn unitsCellLabel(menuItem: i16, item: i16, x: i16, y: i16, itemName: [*:0]u8) i16 {
    const cell: usize = @intCast(@divTrunc(y, 3) * 6 + x);
    const row = @rem(y, 3);
    const symbol: [*:0]const u8 = if (item == abi.units.ITM_UNITOP) symbol: {
        const unitsHere = unitsMenuOf(menuItem) orelse return item;
        const cells = unitsHere.cells();
        if (cell >= cells.len) return ITM_NULL;
        break :symbol unitSymbolOf(cells[cell]);
    } else if (item == abi.units.ITM_UNITPFX and menuItem == abi.units.MNU_U_PREFIX) symbol: {
        if (cell >= unitPrefixMenuCount() or row == 2) return ITM_NULL;
        break :symbol unitPrefixLabelOfSlot(unitPrefixSlotOfCell(@intCast(cell)));
    } else return item;
    _ = stringCopy(itemName, switch (row) {
        1 => STD_RIGHT_ARROW,
        2 => "/",
        else => "",
    });
    _ = strcat(itemName, symbol);
    return item;
}

pub export fn showSoftmenuCurrentPart() callconv(.c) void {
    menuTopLineShown = 0;
    if (currentMenu() == -%@as(i16, MNU_HOME)) {
        changeToHOME();
    } else if (currentMenu() == -%@as(i16, MNU_PFN)) {
        changeToPFN();
    }

    maxfLines = 0;
    maxgLines = 0;
    var tmp1: [16]u8 = undefined;
    var x: i16 = undefined;
    var y: i16 = undefined;
    var yDotted: i16 = 0;
    var currentFirstItem: i16 = undefined;
    var item: i16 = undefined;
    var numberOfItems: i16 = undefined;
    const m: i16 = softmenuStack[0].softmenuId;
    var dottedTopLine: bool_t = undefined;

    screenUpdatingMode &= ~@as(u8, SCRUPD_MANUAL_MENU | SCRUPD_SKIP_MENU_ONE_TIME);
    setScreenUpdateFromMenu(softmenu[@intCast(m)].menuItem, openMenu);

    if ((!IS_BASEBLANK_(m) or BASE_OVERRIDEONCE != 0) and calcMode != CM_FLAG_BROWSER and calcMode != CM_ASN_BROWSER and calcMode != CM_FONT_BROWSER and calcMode != CM_REGISTER_BROWSER and calcMode != CM_BUG_ON_SCREEN) {
        if (currentMenu() != -%@as(i16, MNU_SHOW)) {
            // The blank menu carries no softkeys or underlines, and the screen owner
            // has already painted over the menu area.
            frontier_screen.clearScreenOld(0, 0, 1);
        }
        BASE_OVERRIDEONCE = 0;
        if (tam.mode == TM_KEY and !tam.keyInputFinished) {
            y = 0;
            while (y <= 2) : (y += 1) {
                x = 0;
                while (x < 6) : (x += 1) {
                    _ = stringCopy(&tmp1, " ");
                    if (1 + x + y * 6 > 9) {
                        tmp1[0] = '1';
                        _ = stringCopy(&tmp1[1], " ");
                        tmp1[1] = @intCast(48 + @rem(@as(i32, 1 + x + y * 6), 10));
                    } else {
                        tmp1[0] = @intCast(48 + 1 + x + y * 6);
                    }
                    showSoftkey(&tmp1, x, y, vmReverse, NOVAL, NOVAL, NOTEXT);
                }
            }
            return;
        }

        if (m < NUMBER_OF_DYNAMIC_SOFTMENUS) {
            if (softmenu[@intCast(m)].menuItem != cachedDynamicMenu or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_DYNAMIC)) {
                initVariableSoftmenu(m);
                cachedDynamicMenu = softmenu[@intCast(m)].menuItem;
            }
            numberOfItems = dynamicSoftmenu[@intCast(m)].numItems;
        } else if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_EQN) and numberOfFormulae == 0) {
            numberOfItems = 1;
        } else {
            numberOfItems = softmenu[@intCast(m)].numItems;
        }
        currentFirstItem = softmenuStack[0].firstItem;

        if (numberOfItems <= 18) {
            dottedTopLine = 0;
            if (catalog != CATALOG_NONE) {
                currentFirstItem = 0;
                softmenuStack[0].firstItem = 0;
                setCatalogLastPos();
            }
        } else {
            dottedTopLine = 1;
            yDotted = @intCast(minI(3, @divTrunc(@as(i32, numberOfItems) + modulo(@as(i32, currentFirstItem) - numberOfItems, 6), 6) - @divTrunc(@as(i32, currentFirstItem), 6)) - 1);

            if (m >= NUMBER_OF_DYNAMIC_SOFTMENUS) {
                item = 6 * (@divTrunc(currentFirstItem, 6) + yDotted);
                if (sixZero(m, item)) {
                    yDotted -= 1;
                }
                item = 6 * (@divTrunc(currentFirstItem, 6) + yDotted);
                if (yDotted >= 0 and sixZero(m, item)) {
                    yDotted -= 1;
                }
                item = 6 * (@divTrunc(currentFirstItem, 6) + yDotted);
                if (yDotted >= 0 and sixZero(m, item)) {
                    yDotted -= 1;
                }
            }
        }

        // 50 bytes, not 16: the user-menu conversion path pastes two names
        // around an arrow, and the MVAR path appends a '*' to a 15-glyph
        // variable name.
        var itemName: [50]u8 = undefined;
        itemName[0] = 0;
        var showText: [16]u8 = undefined;
        showText[0] = 0;
        var vm: videoMode_t = vmNormal;
        var showCb: i8 = NOVAL;
        var showValue: i16 = NOVAL;
        var convUserMenu: bool = false;
        // isOneOfAConvertPair only writes this on an even slot; the odd slot to
        // its right reads what the even slot recorded, so it cannot be per-slot.
        var oddNrPartnerForEven: i16 = 0;
        showText[0] = 0;

        if (m < NUMBER_OF_DYNAMIC_SOFTMENUS) {
            if (numberOfItems == 0) {
                x = 0;
                while (x < 6) : (x += 1) {
                    showSoftkey("", x, 0, vmNormal, NOVAL, NOVAL, NOTEXT);
                }
            } else {
                var ptr: [*c]u8 = getNthString(dynamicSoftmenu[@intCast(m)].menuContent, currentFirstItem);
                y = 0;
                while (y < 3) : (y += 1) {
                    x = 0;
                    while (x < 6) : (x += 1) {
                        if ((x & 1) == 0) {
                            oddNrPartnerForEven = 0;
                        }
                        if (x + 6 * y + currentFirstItem < numberOfItems) {
                            if (ptr[0] != 0) {
                                vm = vmNormal;
                                showText[0] = 0;
                                showCb = NOVAL;
                                showValue = NOVAL;
                                var itemNr: i16 = userMenuItems[@intCast(x + 6 * y)].item;
                                _ = stringCopy(&itemName, ptr);
                                switch (-%softmenu[@intCast(m)].menuItem) {
                                    MNU_USRMENU, MNU_USRMENUS => {
                                        vm = vmReverse;
                                    },
                                    MNU_MyMenu => {
                                        if (itemNr < 0) {
                                            vm = vmReverse;
                                        } else {
                                            convUserMenu = true;
                                            if (userMenuItems[@intCast(x + 6 * y)].argumentName[0] == 0) {
                                                changeSoftKey(softmenu[@intCast(m)].menuItem, itemNr, &itemName, &vm, &showCb, &showValue, &showText);
                                            }
                                        }
                                    },
                                    MNU_MyAlpha => {
                                        vm = if (userAlphaItems[@intCast(x + 6 * y)].item < 0) vmReverse else vmNormal;
                                        itemNr = 0;
                                    },
                                    MNU_DYNAMIC => {
                                        itemNr = userMenus[@intCast(currentUserMenu)].menuItem[@intCast(x + 6 * y)].item;
                                        if (itemNr < 0) {
                                            vm = vmReverse;
                                        } else {
                                            convUserMenu = true;
                                            if (userMenus[@intCast(currentUserMenu)].menuItem[@intCast(x + 6 * y)].argumentName[0] == 0) {
                                                changeSoftKey(softmenu[@intCast(m)].menuItem, itemNr, &itemName, &vm, &showCb, &showValue, &showText);
                                            }
                                        }
                                    },
                                    MNU_1STDERIV, MNU_2NDDERIV, MNU_MVAR => {
                                        if (frontier_sort.compareString(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), &indexOfItems[@intCast(ITM_DRAW)].itemSoftmenuName, CMP_NAME) == 0) {
                                            vm = vmReverse;
                                        } else if (frontier_sort.compareString(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), &indexOfItems[@intCast(ITM_DRAW_LU)].itemSoftmenuName, CMP_NAME) == 0) {
                                            vm = vmReverse;
                                        } else if (frontier_sort.compareString(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), &indexOfItems[@intCast(MNU_GRAPHS)].itemSoftmenuName, CMP_NAME) == 0) {
                                            vm = vmReverse;
                                        } else if (frontier_sort.compareString(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), &indexOfItems[@intCast(MNU_Solver_TOOL)].itemSoftmenuName, CMP_NAME) == 0) {
                                            vm = vmReverse;
                                        } else if (frontier_sort.compareString(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), &indexOfItems[@intCast(MNU_Sf_TOOL)].itemSoftmenuName, CMP_NAME) == 0) {
                                            vm = vmReverse;
                                        }

                                        if (frontier_sort.compareString(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), &indexOfItems[@intCast(ITM_SETSIG2)].itemSoftmenuName, CMP_NAME) == 0) {
                                            _ = strcpy(&itemName, frontier_radio_button_catalog.figlabel(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), "", frontier_radio_button_catalog.fnItemShowValue(ITM_SETSIG2)));
                                        }

                                        var tmpC: [16]u8 = undefined;
                                        tmpC[0] = 0;
                                        const svIdx: i32 = @as(i32, currentSolverVariable) - FIRST_NAMED_VARIABLE;
                                        // Upstream reads allNamedVariables at
                                        // currentSolverVariable whatever it holds. Before
                                        // an integrate picks its variable it is left from
                                        // an earlier solve and can name a slot past
                                        // numberOfNamedVariables, which reads the pool
                                        // beyond the array. Only a variable that names a
                                        // slot is marked.
                                        if (svIdx >= 0 and svIdx < numberOfNamedVariables) {
                                            _ = frontier_char_string.xcopy(&tmpC, &allNamedVariables[@intCast(svIdx)].variableName[1], allNamedVariables[@intCast(svIdx)].variableName[0]);
                                            tmpC[allNamedVariables[@intCast(svIdx)].variableName[0]] = 0;
                                            if (frontier_sort.compareString(getNthString(dynamicSoftmenu[@intCast(m)].menuContent, x + 6 * y), &tmpC, CMP_NAME) == 0) {
                                                _ = strcpy(&itemName, &tmpC);
                                                _ = strcat(&itemName, "*");
                                            }
                                        }
                                        itemNr = 0;
                                    },
                                    MNU_PROG, MNU_PROGS => {
                                        itemNr = 0;
                                        vm = vmNormal;
                                    },
                                    else => {
                                        vm = vmNormal;
                                    },
                                }
                                if (convUserMenu) { // user menus
                                    // Swap the arrows and move the midpoint for a
                                    // conversion pair sitting on a user menu.
                                    const softKeyIx: i16 = (x ^ 1) + 6 * y;
                                    const curMenu: i16 = -%softmenu[@intCast(m)].menuItem;
                                    const itemNrPair: i16 = if (curMenu == MNU_MyMenu)
                                        userMenuItems[@intCast(softKeyIx)].item
                                    else if (curMenu == MNU_DYNAMIC)
                                        userMenus[@intCast(currentUserMenu)].menuItem[@intCast(softKeyIx)].item
                                    else
                                        0;
                                    _ = frontier_conversion_pairs.isOneOfAConvertPair(@intCast(x), itemNr, &oddNrPartnerForEven);
                                    const bothConfigurable = frontier_conversion_pairs.areBothConvertConfigurable(itemNr, itemNrPair);
                                    // A fixed table pair converts directly and renders plainly.
                                    const standardPair = frontier_conversion_pairs.isStandardPair(itemNr, itemNrPair);
                                    const areBothConv = bothConfigurable or standardPair;
                                    const flag = bothConfigurable and !standardPair;
                                    const cond = flag or ((x & 1) == 0) or (itemNr == oddNrPartnerForEven);

                                    if (areBothConv) {
                                        if (getSystemFlag(FLAG_HPCONV) != 0) {
                                            changeSoftKey(softmenu[@intCast(m)].menuItem, frontier_conversion_pairs.conversionPartner(itemNrPair, null, null, null), &itemName, &vm, &showCb, &showValue, &showText);
                                        }
                                        showSoftkey2(@intFromBool(cond), &itemName, x, y, vm, showCb, showValue, &showText, @intFromBool(flag));
                                    } else {
                                        // A single softkey on a user menu.
                                        if (frontier_conversion_pairs.isItemConversion(itemNr)) {
                                            var s1: [64]u8 = undefined;
                                            var s2: [64]u8 = undefined;
                                            _ = stringCopy(&s1, &indexOfItems[@intCast(frontier_conversion_pairs.conversionPartner(itemNr, null, null, null))].itemSoftmenuName);
                                            truncateAtArrow(&s1);
                                            _ = stringCopy(&s2, &indexOfItems[@intCast(itemNr)].itemSoftmenuName);
                                            truncateAtArrow(&s2);
                                            _ = stringCopy(&itemName, &s2);
                                            _ = strcat(&itemName, STD_RIGHT_ARROW);
                                            _ = strcat(&itemName, &s1);
                                            frontier_char_string.compressConversionName(&itemName); // keep E compressed
                                            // Trim the combined key from the less important side, so the
                                            // unit normally on the face of the key dominates.
                                            _ = trimKey(&itemName, @intCast(getSystemFlag(FLAG_HPCONV)));
                                        }
                                        showSoftkey(&itemName, x, y, vm, showCb, showValue, &showText);
                                    }
                                } else { // non-user menus
                                    showSoftkey(&itemName, x, y, vm, showCb, showValue, &showText);
                                }
                                fnStrikeOutIfNotCoded(itemNr, x, y);
                                fnStrikeThroughIfNA(itemNr, x, y);
                            }
                            ptr += @intCast(stringByteLength(ptr) + 1);
                        }
                    }
                }
            }
            if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_MVAR) and (currentSolverStatus & SOLVER_STATUS_USES_FORMULA) != 0 and (currentSolverStatus & SOLVER_STATUS_INTERACTIVE) != 0) {
                showEquation(currentFormula, 0, EQUATION_NO_CURSOR, 0, null, null);
            }
        } else {
            var softkeyItem: [*c]const i16 = softmenu[@intCast(m)].softkeyItem + @as(usize, @intCast(currentFirstItem));
            var itemName2: [16:0]u8 = undefined;
            y = @intCast(@divTrunc(currentFirstItem, 6));
            while (y <= minI(@divTrunc(currentFirstItem, 6) + 2, @divTrunc(numberOfItems, 6))) : ({
                y += 1;
                softkeyItem += 6;
            }) {
                x = 0;
                while (x < 6) : (x += 1) {
                    if (@intFromPtr(softkeyItem + @as(usize, @intCast(x))) >= @intFromPtr(softmenu[@intCast(m)].softkeyItem + @as(usize, @intCast(numberOfItems)))) {
                        item = ITM_NULL;
                    } else {
                        item = softkeyItem[@intCast(x)];
                    }
                    changeSoftKey(softmenu[@intCast(m)].menuItem, item, &itemName2, &vm, &showCb, &showValue, &showText);
                    if (option_unit_algebra) {
                        item = unitsCellLabel(-%softmenu[@intCast(m)].menuItem, item, x, y, &itemName2);
                    }

                    if (item < 0) {
                        var menuLocal: i16 = 0;
                        while (softmenu[@intCast(menuLocal)].menuItem != 0) {
                            if (softmenu[@intCast(menuLocal)].menuItem == item) {
                                break;
                            }
                            menuLocal += 1;
                        }

                        if (item == -%@as(i16, MNU_ASN_N) and calcModel == USER_C47 and !(softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_MENU) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_MENUS))) {
                            showSoftkey(concat2(STD_SIGMA, "+ KEY"), x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (item == -%@as(i16, MNU_ASN_N) and isR47FAM() and !(softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_MENU) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_MENUS))) {
                            showSoftkey(concat2(STD_BOX, " KEY"), x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (item == -%@as(i16, MNU_HOME) or item == -%@as(i16, MNU_PFN)) {
                            showSoftkey(&indexOfItems[@intCast(-%item)].itemSoftmenuName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_MENU) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_MENUS)) {
                            showSoftkey(&indexOfItems[@intCast(-%item)].itemCatalogName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (softmenu[@intCast(menuLocal)].menuItem == 0) {
                            abi.fmtBufZ(errorMessage[0..512], "In function showSoftmenuCurrentPart: softmenu ID {d} not found!", .{@as(i32, item)});
                            frontier_error.displayBugScreen(errorMessage);
                        } else if (softmenu[@intCast(menuLocal)].menuItem == -%@as(i16, MNU_ALPHA_OMEGA) and alphaCase == AC_UPPER) {
                            showSoftkey(&indexOfItems[@intCast(MNU_ALPHA_OMEGA)].itemSoftmenuName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (softmenu[@intCast(menuLocal)].menuItem == -%@as(i16, MNU_ALPHA_OMEGA) and alphaCase == AC_LOWER) {
                            showSoftkey(&indexOfItems[@intCast(MNU_alpha_omega)].itemSoftmenuName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (softmenu[@intCast(menuLocal)].menuItem == -%@as(i16, MNU_ALPHAINTL) and alphaCase == AC_UPPER) {
                            showSoftkey(&indexOfItems[@intCast(MNU_ALPHAINTL)].itemSoftmenuName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (softmenu[@intCast(menuLocal)].menuItem == -%@as(i16, MNU_ALPHAINTL) and alphaCase == AC_LOWER) {
                            showSoftkey(&indexOfItems[@intCast(MNU_ALPHAintl)].itemSoftmenuName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        } else if (softmenu[@intCast(menuLocal)].menuItem == -%@as(i16, MNU_PRINTER)) {
                            showSoftkey(&indexOfItems[@intCast(MNU_PRINTER)].itemSoftmenuName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, &showText);
                        } else {
                            // INLINE_TEST is off -> only the main softmenu display arm.
                            showSoftkey(&indexOfItems[@intCast(-%softmenu[@intCast(menuLocal)].menuItem)].itemSoftmenuName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmReverse, NOVAL, NOVAL, NOTEXT);
                        }
                    } else if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_SYSFL)) {
                        if (indexOfItems[@intCast(item)].itemCatalogName[0] != 0) {
                            if (isSystemFlagWriteProtected(@intCast(indexOfItems[@intCast(item)].param)) != 0) {
                                showSoftkey(changeDotAndIJ(item, &indexOfItems[@intCast(item)].itemCatalogName), x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmNormal, showCb, getSystemFlag(@intCast(indexOfItems[@intCast(item)].param)), NOTEXT);
                            } else {
                                showSoftkey(changeDotAndIJ(item, &indexOfItems[@intCast(item)].itemCatalogName), x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmNormal, if (getSystemFlag(@intCast(indexOfItems[@intCast(item)].param)) != 0) CB_TRUE else CB_FALSE, NOVAL, NOTEXT);
                            }
                        }
                    } else if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_TAMFLAG) and indexOfItems[@intCast(item)].itemCatalogName[0] != 0 and funcIsGetSystemFlag(indexOfItems[@intCast(item)].func)) {
                        showSoftkey(&indexOfItems[@intCast(item)].itemCatalogName, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmNormal, if (getSystemFlag(@intCast(indexOfItems[@intCast(item)].param)) != 0) CB_TRUE else CB_FALSE, NOVAL, NOTEXT);
                    } else if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_ALPHA) and calcMode == CM_PEM and item == ITM_ASSIGN) {
                        // do nothing
                    } else if (item > 0 and indexOfItems[@intCast(item)].itemSoftmenuName[0] != 0) {
                        if (frontier_conversion_units.isItemConversion(item)) {
                            // The softkey text for a fixed-menu conversion pair, including the
                            // HPCONV swap. indexOfItems does not carry the second text part.
                            var www: [64]u8 = undefined;
                            frontier_conversion_units.fullConvSoftMenuItemNameInclHPCONV(item, &www);
                            showSoftkey2(1, &www, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vmNormal, showCb, showValue, &showText, 0);
                        } else {
                            if ((softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_FCNS) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_FCNS_EIM) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_CONST)) or
                                ((softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_IO) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_PFN)) and (item == ITM_STOCFG or item == ITM_RCLCFG)))
                            {
                                _ = stringCopy(&itemName2, changeDotAndIJ(item, &indexOfItems[@intCast(item)].itemCatalogName));
                            }
                            showSoftkey(&itemName2, x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))), vm, showCb, showValue, &showText);
                        }

                        if ((getSystemFlag(FLAG_G_DOUBLETAP) != 0 and (BLOCK_DOUBLEPRESS_MENU(softmenu[@intCast(m)].menuItem, x, y))) or
                            (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_TIMERF) and y == 0))
                        {
                            const yStrokeA: i16 = SCREEN_HEIGHT - (y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6)))) * 23 - 1;
                            const xStrokeA: i16 = x * 67 + 66 - 12;
                            frontier_plotstat.plotline1(xStrokeA + 2 + 4, yStrokeA - 16 - 3 - 1, xStrokeA + 2 + 4 + 5 - 1, yStrokeA - 16 - 3 + 5);
                        }
                    }

                    if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_TIMERF) and y == 0) {
                        var tmpp: [16]u8 = undefined;
                        tmpp[0] = 0;
                        var tmpq: [16]u8 = undefined;
                        tmpq[0] = 0;
                        switch (item) {
                            ITM_TIMER_SIGMA_T => abi.fmtBufZ(&tmpq, "{s}", .{@as([*:0]const u8, concat3("[", STD_SIGMA, "+]"))}),
                            ITM_TIMER_SIGMA_L => abi.fmtBufZ(&tmpq, "[+]", .{}),
                            ITM_TIMER_R_T => abi.fmtBufZ(&tmpq, "[ENTER]", .{}),
                            ITM_TIMER_R_L => abi.fmtBufZ(&tmpq, "[.]", .{}),
                            ITM_TIMER_R_S, ITM_STOP => abi.fmtBufZ(&tmpq, "[R/S]", .{}),
                            ITM_TIMER_RESET => abi.fmtBufZ(&tmpq, "{s}", .{@as([*:0]const u8, concat3("[", STD_LEFT_ARROW, "]"))}),
                            else => {},
                        }
                        var x1: i16 = undefined;
                        var y1: i16 = undefined;
                        var x2: i16 = undefined;
                        var y2: i16 = undefined;
                        if (initSoftkeyCoordinates(&tmpq, x, 2, &x1, &x2, &y1, &y2) != 0) {
                            showKey(&tmpq, x1, x2, y1, y2, vmNormal, 0, NOVAL, NOVAL, &tmpp);
                            diagonalsOnTop(x1, x2, y1, y2, vmNormal);
                        }
                    }

                    fnStrikeOutIfNotCoded(@intCast(item), x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))));
                    fnStrikeThroughIfNA(@intCast(item), x, y - @as(i16, @intCast(@divTrunc(currentFirstItem, 6))));
                }
            }

            if (softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_EQN)) {
                showEquation(currentFormula, 0, EQUATION_NO_CURSOR, 0, null, null);
                dottedTopLine = @intFromBool(numberOfFormulae >= 2);
                yDotted = 2;
            }
            const currentMenuV: i16 = softmenu[@intCast(m)].menuItem;
            if ((currentMenuV == -%@as(i16, MNU_EQ_EDIT)) or ((calcMode == CM_EIM) and ((currentMenuV == -%@as(i16, MNU_EIMCATALOG)) or (currentMenuV == -%@as(i16, MNU_CHARS))))) {
                var cursorShown: bool_t = undefined;
                var rightEllipsis: bool_t = undefined;
                while (true) {
                    showEquation(EQUATION_AIM_BUFFER, @intCast(yCursor), @intCast(xCursor), 1, &cursorShown, &rightEllipsis);
                    if (cursorShown != 0) {
                        break;
                    }
                    if (yCursor > xCursor) {
                        yCursor -= 1;
                    } else {
                        yCursor += 1;
                    }
                }
                if (rightEllipsis == 0 and yCursor > 0) {
                    while (true) {
                        yCursor -= 1;
                        showEquation(EQUATION_AIM_BUFFER, @intCast(yCursor), @intCast(xCursor), 1, &cursorShown, &rightEllipsis);
                        if ((cursorShown == 0) or rightEllipsis != 0) {
                            yCursor += 1;
                            break;
                        }
                        if (yCursor <= 0) break;
                    }
                }
                showEquation(EQUATION_AIM_BUFFER, @intCast(yCursor), @intCast(xCursor), 0, null, null);
            }
            if ((softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_Sfdx) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_Solver_TOOL) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_Sf_TOOL) or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_GRAPHS)) and (currentSolverStatus & SOLVER_STATUS_USES_FORMULA) != 0 and (currentSolverStatus & SOLVER_STATUS_INTERACTIVE) != 0) {
                showEquation(currentFormula, 0, EQUATION_NO_CURSOR, 0, null, null);
            }
        }

        if (0 <= yDotted and yDotted <= 2) {
            yDotted = 217 - SOFTMENU_HEIGHT * yDotted;

            if (dottedTopLine != 0 and (!GRAPHMODE() or softmenu[@intCast(m)].menuItem == -%@as(i16, MNU_PLOT_FUNC))) {
                menuTopLineY = yDotted;
                menuTopLineShown = 1;
                menuTopLineMenu = currentMenu();
                showMenuTopLine();
            }
        }
        showShiftState();
    }
}
fn sixZero(m: i16, item: i16) bool {
    const si = softmenu[@intCast(m)].softkeyItem;
    const i: usize = @intCast(item);
    return si[i] == 0 and si[i + 1] == 0 and si[i + 2] == 0 and si[i + 3] == 0 and si[i + 4] == 0 and si[i + 5] == 0;
}
fn funcIsGetSystemFlag(func: ?*const fn (u16) callconv(.c) void) bool {
    return func == @as(?*const fn (u16) callconv(.c) void, &fnGetSystemFlag);
}

fn pushSoftmenu(softmenuId: i16) void {
    var i: usize = undefined;
    var userMenuId: i16 = undefined;

    if (softmenu[@intCast(softmenuId)].menuItem == -%@as(i16, MNU_DYNAMIC)) {
        userMenuId = @intCast(currentUserMenu);
    } else {
        userMenuId = 0;
    }
    if ((softmenuStack[0].softmenuId == softmenuId) and (softmenuStack[0].userMenuId == userMenuId)) {
        return;
    }

    i = 0;
    while (i < SOFTMENU_STACK_SIZE) : (i += 1) {
        if ((softmenuStack[i].softmenuId == softmenuId) and (softmenuStack[i].userMenuId == userMenuId)) {
            if (catalog == 0) {
                if (getSystemFlag(FLAG_MNUp1) == 0 and (calcMode == CM_NORMAL or calcMode == CM_NIM)) {
                    lastCatalogPosition[CATALOG_NONE] = softmenuStack[i].firstItem;
                    calcMode = softmenuStack[i].calcMode;
                } else {
                    lastCatalogPosition[CATALOG_NONE] = 0;
                }
            }
            _ = frontier_char_string.xcopy(softmenuStack + 1, softmenuStack, @intCast(i * @sizeOf(softmenuStack_t)));
            break;
        }
    }

    if (i == SOFTMENU_STACK_SIZE) {
        // The bottom entry falls off the full stack, so its close handler runs
        // before the shift overwrites it.
        softmenuCloseHandler(softmenu[@intCast(softmenuStack[SOFTMENU_STACK_SIZE - 1].softmenuId)].menuItem);
        _ = frontier_char_string.xcopy(softmenuStack + 1, softmenuStack, (SOFTMENU_STACK_SIZE - 1) * @sizeOf(softmenuStack_t));
    }

    softmenuStack[0].softmenuId = softmenuId;
    softmenuStack[0].firstItem = lastCatalogPosition[@intCast(catalog)];
    lastCatalogPosition[CATALOG_NONE] = 0; // a page taken from the stack above is for this softmenu only, not for the next one pushed
    softmenuStack[0].userMenuId = userMenuId;
    softmenuStack[0].calcMode = calcMode;

    if ((softmenu[@intCast(softmenuId)].menuItem == -%@as(i16, MNU_CONVCHEF) or softmenu[@intCast(softmenuId)].menuItem == -%@as(i16, MNU_CONVV)) and
        ((menu(1) == -%@as(i16, MNU_UNITCONV)) or
            ((menu(1) == -%@as(i16, MNU_MENUS) or menu(1) == -%@as(i16, MNU_USRMENUS)) and menu(2) == -%@as(i16, MNU_CATALOG))))
    {
        softmenuStack[0].firstItem = if (getSystemFlag(FLAG_US) != 0) 18 else 0;
    }

    if (retainedPageSlot(softmenu[@intCast(softmenuId)].menuItem)) |retainedPage| {
        const numItems: i16 = if (softmenuId < NUMBER_OF_DYNAMIC_SOFTMENUS) dynamicSoftmenu[@intCast(softmenuId)].numItems else softmenu[@intCast(softmenuId)].numItems;
        if (retainedPage.* >= 0 and retainedPage.* < numItems) { // a retained-page softmenu opens on its own last page, whatever FLAG_MNUp1 is; a page it does not have is ignored
            softmenuStack[0].firstItem = retainedPage.*;
        }
    }

    doRefreshSoftMenu = 1;
}

pub export fn popSoftmenu() callconv(.c) void {
    screenUpdatingMode &= ~@as(u8, SCRUPD_MANUAL_MENU | SCRUPD_SKIP_MENU_ONE_TIME);
    setScreenUpdateFromMenu(currentMenu(), closeMenu);
    const closesExponentMenu = currentMenu() == -%@as(i16, MNU_EEXPFX); // the EEX key opens this menu during number entry, and the entry continues after it
    softmenuCloseHandler(currentMenu()); // the top menu is leaving the stack

    _ = frontier_char_string.xcopy(softmenuStack, softmenuStack + 1, (SOFTMENU_STACK_SIZE - 1) * @sizeOf(softmenuStack_t));
    _ = memset(softmenuStack + (SOFTMENU_STACK_SIZE - 1), 0, @sizeOf(softmenuStack_t));

    doRefreshSoftMenu = 1;

    if (softmenuStack[0].softmenuId == 0 and calcMode == CM_AIM) {
        softmenuStack[0].softmenuId = 1;
    } else if (softmenuStack[0].softmenuId == 1 and calcMode != CM_AIM) {
        softmenuStack[0].softmenuId = 0;
    }
    if (softmenuStack[0].softmenuId == 0 and getSystemFlag(FLAG_BASE_HOME) != 0 and calcMode != CM_AIM) {
        showSoftmenu(-%@as(i16, MNU_HOME)); // must PUSH HOME to base here; not changeToHOME() which only re-points
    } else if (softmenuStack[0].softmenuId == 0 and getSystemFlag(FLAG_BASE_MYM) != 0 and calcMode != CM_AIM) {
        // already 0
    } else if (softmenuStack[0].softmenuId == 1 and calcMode == CM_AIM) {
        changeToALPHA();
    }

    softmenuStack[0].calcMode = calcMode;

    frontier_calc_mode.enterAsmModeIfMenuIsACatalog(softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem, closesExponentMenu);

    if (softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem == -%@as(i16, MNU_MVAR)) {
        setSystemFlag(FLAG_VMDISP);
    } else {
        clearSystemFlag(FLAG_VMDISP);
    }

    if (softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem == -%@as(i16, MNU_DYNAMIC)) {
        currentUserMenu = @intCast(softmenuStack[0].userMenuId);
    }
}

pub export fn setCurrentUserMenu(item: i16, funcParam: [*c]const u8) callconv(.c) bool_t {
    if (item == -%@as(i16, MNU_DYNAMIC)) {
        var i: u32 = 0;
        while (i < numberOfUserMenus) : (i += 1) {
            if (frontier_sort.compareString(funcParam, &userMenus[@intCast(i)].menuName, CMP_NAME) == 0) {
                currentUserMenu = @intCast(i);
                return 1;
            }
        }
    }
    return 0;
}

pub export fn createHOME() callconv(.c) bool_t {
    return @intFromBool(frontier_assign.createUserMenuFromList("HOME", &menu_HOME, 170));
}

pub export fn createPFN() callconv(.c) bool_t {
    return @intFromBool(frontier_assign.createUserMenuFromList("P.FN", &menu_MyPFN, 171));
}

fn changeToHOME() void {
    if (setCurrentUserMenu(-%@as(i16, MNU_DYNAMIC), "HOME") == 0) {
        showSoftmenu(-%@as(i16, MNU_HOME));
    }
}
fn changeToPFN() void {
    if (setCurrentUserMenu(-%@as(i16, MNU_DYNAMIC), "P.FN") == 0) {
        showSoftmenu(-%@as(i16, MNU_PFN));
    }
}
pub export fn changeToALPHA() callconv(.c) void {
    showSoftmenu(-%@as(i16, MNU_ALPHA));
}

pub export fn menu(n: u8) callconv(.c) i16 {
    if (softmenu[@intCast(softmenuStack[n].softmenuId)].menuItem == -%@as(i16, MNU_DYNAMIC) and frontier_sort.compareString("HOME", &userMenus[@intCast(currentUserMenu)].menuName, CMP_NAME) == 0) {
        return -%@as(i16, MNU_HOME);
    } else if (softmenu[@intCast(softmenuStack[n].softmenuId)].menuItem == -%@as(i16, MNU_DYNAMIC) and frontier_sort.compareString("P.FN", &userMenus[@intCast(currentUserMenu)].menuName, CMP_NAME) == 0) {
        return -%@as(i16, MNU_PFN);
    } else {
        return softmenu[@intCast(softmenuStack[n].softmenuId)].menuItem;
    }
}

pub export fn currentMenu() callconv(.c) i16 {
    return menu(0);
}

pub export fn isAlphaSubmenu(n: u8) callconv(.c) bool_t {
    return @intFromBool(menu(n) == -%@as(i16, MNU_MyAlpha) or
        menu(n) == -%@as(i16, MNU_ALPHA_OMEGA) or
        menu(n) == -%@as(i16, MNU_alpha_omega) or
        menu(n) == -%@as(i16, MNU_ALPHAMATH) or
        menu(n) == -%@as(i16, MNU_ALPHAMISC) or
        menu(n) == -%@as(i16, MNU_ALPHAINTL) or
        menu(n) == -%@as(i16, MNU_ALPHAintl));
}

pub export fn removeUserMenuFromStack(userMenuId: i16) callconv(.c) void {
    var i: i32 = undefined;
    const all: bool_t = if (userMenuId == @as(i16, @intCast(numberOfUserMenus))) 1 else 0;

    i = 0;
    while (i < SOFTMENU_STACK_SIZE) : (i += 1) {
        if (softmenu[@intCast(softmenuStack[@intCast(i)].softmenuId)].menuItem == -%@as(i16, MNU_DYNAMIC)) {
            if ((softmenuStack[@intCast(i)].userMenuId == userMenuId) or all == 1) {
                softmenuCloseHandler(softmenu[@intCast(softmenuStack[@intCast(i)].softmenuId)].menuItem); // this entry is leaving the stack
                _ = frontier_char_string.xcopy(softmenuStack + @as(usize, @intCast(i)), softmenuStack + @as(usize, @intCast(i + 1)), @intCast((SOFTMENU_STACK_SIZE - @as(usize, @intCast(i))) * @sizeOf(softmenuStack_t)));
                softmenuStack[SOFTMENU_STACK_SIZE - 1].softmenuId = 0;
                softmenuStack[SOFTMENU_STACK_SIZE - 1].firstItem = 0;
                softmenuStack[SOFTMENU_STACK_SIZE - 1].userMenuId = 0;
                softmenuStack[SOFTMENU_STACK_SIZE - 1].calcMode = 0;
                i -= 1;
            } else if (softmenuStack[@intCast(i)].userMenuId > userMenuId) {
                softmenuStack[@intCast(i)].userMenuId -= 1;
            }
        }
    }
    if (softmenuStack[0].softmenuId == 0 and getSystemFlag(FLAG_BASE_HOME) != 0 and calcMode != CM_AIM) {
        showSoftmenu(-%@as(i16, MNU_HOME)); // must PUSH HOME to base here; not changeToHOME() which only re-points
    }
}

pub export fn removeMenuFromStack(userMenuId: i16) callconv(.c) void {
    var i: i32 = SOFTMENU_STACK_SIZE - 1;
    while (i >= 0) : (i -= 1) {
        if (menu(@intCast(i)) == userMenuId) {
            softmenuCloseHandler(menu(@intCast(i))); // this entry is leaving the stack
            _ = frontier_char_string.xcopy(softmenuStack + @as(usize, @intCast(i)), softmenuStack + @as(usize, @intCast(i + 1)), @intCast((SOFTMENU_STACK_SIZE - @as(usize, @intCast(i)) - 1) * @sizeOf(softmenuStack_t)));
            _ = memset(softmenuStack + (SOFTMENU_STACK_SIZE - 1), 0, @sizeOf(softmenuStack_t));
            doRefreshSoftMenu = 1;
        }
    }
}

pub export fn extractPFNMenus() callconv(.c) void {
    var ii: i32 = SOFTMENU_STACK_SIZE - 1;
    while (ii >= 0) : (ii -= 1) {
        if (softmenuStack[@intCast(ii)].calcMode == CM_PEM or menu(@intCast(ii)) == -%@as(i16, MNU_PFN)) {
            removeMenuFromStack(menu(@intCast(ii)));
        }
    }
}

// printTrace is IR-printing only.
const c_printTrace = if (ir_printing) @extern(*const fn (func: i16, param: u16) callconv(.c) void, .{ .name = "printTrace" }) else {};

// The MVAR variable list showSoftmenu falls back to when the menu is missing:
// no names, just the empty string that ends a list.
var no_variables: [2]u8 = .{ 0, 0 };

pub export fn showSoftmenu(id_in: i16) callconv(.c) void {
    var id: i16 = id_in;
    var m: i16 = undefined;

    if (comptime ir_printing) {
        if (tam.mode == 0) {
            c_printTrace(id, NOPARAM);
        }
    }

    // INLINE_TEST is off -> the !INLINE_TEST guard returns for MNU_INL_TST.
    if (id == -%@as(i16, MNU_INL_TST)) {
        return;
    }

    screenUpdatingMode &= ~@as(u8, SCRUPD_MANUAL_MENU | SCRUPD_SKIP_MENU_ONE_TIME);
    setScreenUpdateFromMenu(id, openMenu);

    if (id == -%@as(i16, MNU_HOME)) {
        if (setCurrentUserMenu(-%@as(i16, MNU_DYNAMIC), "HOME") == 0) {
            if (createHOME() == 0) {
                return;
            }
        }
        id = -%@as(i16, MNU_DYNAMIC);
    } else if (id == -%@as(i16, MNU_PFN)) {
        if (setCurrentUserMenu(-%@as(i16, MNU_DYNAMIC), "P.FN") == 0) {
            if (createPFN() == 0) {
                return;
            }
        }
        id = -%@as(i16, MNU_DYNAMIC);
    }

    frontier_calc_mode.enterAsmModeIfMenuIsACatalog(id, false);

    if (id == 0) {
        frontier_error.displayBugScreen(bugScreenIdMustNotBe0);
        return;
    }
    if ((softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem == id) and (softmenuStack[0].softmenuId >= NUMBER_OF_DYNAMIC_SOFTMENUS) and catalog == 0) {
        softmenuStack[0].firstItem = 0;
        return;
    }

    screenUpdatingMode &= ~@as(u8, SCRUPD_MANUAL_MENU);

    if (id == -%@as(i16, MNU_ALPHAINTL) and alphaCase == AC_LOWER) {
        id = -%@as(i16, MNU_ALPHAintl);
    } else if (id == -%@as(i16, MNU_ALPHA_OMEGA) and alphaCase == AC_LOWER) {
        id = -%@as(i16, MNU_alpha_omega);
    } else if (((id == -%@as(i16, MNU_Solver) or
        id == -%@as(i16, MNU_Grapher) or
        id == -%@as(i16, MNU_Sf) or
        id == -%@as(i16, MNU_Sf_TOOL) or
        id == -%@as(i16, MNU_Solver_TOOL) or
        id == -%@as(i16, MNU_1STDERIV) or
        id == -%@as(i16, MNU_2NDDERIV)) and numberOfFormulae >= 1) or
        (id == -%@as(i16, MNU_MVAR) and (currentSolverStatus & SOLVER_STATUS_INTERACTIVE) != 0 and (currentSolverStatus & SOLVER_STATUS_USES_FORMULA) == 0 and (currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_INTEGRATE))
    {
        var numberOfVars: i32 = -1;
        var varList: [*c]u8 = null;
        if (id != -%@as(i16, MNU_MVAR)) {
            currentSolverStatus = SOLVER_STATUS_USES_FORMULA | SOLVER_STATUS_INTERACTIVE;
            currentMvarLabel = INVALID_VARIABLE;
        }
        switch (-%id) {
            MNU_Grapher => {
                currentSolverStatus &= ~@as(u16, SOLVER_STATUS_EQUATION_MODE);
                currentSolverStatus |= SOLVER_STATUS_EQUATION_GRAPHER;
            },
            MNU_Solver_TOOL, MNU_Solver => {
                currentSolverStatus &= ~@as(u16, SOLVER_STATUS_EQUATION_MODE);
                currentSolverStatus |= SOLVER_STATUS_EQUATION_SOLVER;
            },
            MNU_Sf_TOOL, MNU_Sf => {
                currentSolverStatus &= ~@as(u16, SOLVER_STATUS_EQUATION_MODE);
                currentSolverStatus |= SOLVER_STATUS_EQUATION_INTEGRATE;
            },
            MNU_1STDERIV => {
                currentSolverStatus &= ~@as(u16, SOLVER_STATUS_EQUATION_MODE);
                currentSolverStatus |= SOLVER_STATUS_EQUATION_1ST_DERIVATIVE;
            },
            MNU_2NDDERIV => {
                currentSolverStatus &= ~@as(u16, SOLVER_STATUS_EQUATION_MODE);
                currentSolverStatus |= SOLVER_STATUS_EQUATION_2ND_DERIVATIVE;
            },
            else => {},
        }
        cachedDynamicMenu = 0;
        if (id == -%@as(i16, MNU_MVAR)) {
            var mm: i16 = 0;
            while (mm < NUMBER_OF_DYNAMIC_SOFTMENUS) : (mm += 1) {
                if (softmenu[@intCast(mm)].menuItem == -%@as(i16, MNU_MVAR)) {
                    initVariableSoftmenu(mm);
                    varList = dynamicSoftmenu[@intCast(mm)].menuContent;
                    if (varList != null) {
                        getNthString(varList, dynamicSoftmenu[@intCast(mm)].numItems)[0] = 0; // lands in the extra byte _dynmenuConstructMVars allocates
                    }
                    break;
                }
            }
            if (varList == null) {
                frontier_error.displayBugScreen("In function showSoftmenu: MVAR not found!");
                varList = &no_variables;
            }
        } else {
            // MVAR: use the scratch area at the end of tmpString (as _dynmenuConstructMVars
            // does) to leave aimBuffer be. In PEM it holds the pending step entry, and a
            // leftover token there makes the next insert delete the current step.
            _ = parseEquation(currentFormula, EQUATION_PARSER_MVAR, &tmpString[TMP_STR_LENGTH - AIM_BUFFER_LENGTH], tmpString);
            varList = tmpString;
        }

        if (id != -%@as(i16, MNU_Solver_TOOL) and id != -%@as(i16, MNU_Sf_TOOL)) {
            id = -%@as(i16, MNU_MVAR);
        }
        while (true) {
            numberOfVars += 1;
            if (getNthString(varList, @intCast(numberOfVars))[0] == 0) break;
        }

        if (numberOfVars > 12) {
            frontier_error.displayCalcErrorMessage(ERROR_EQUATION_TOO_COMPLEX, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                moreInfoOnError("In function showSoftmenu:", "there are more than 12 variables in this equation!", null, null);
            }
        } else if ((((currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_INTEGRATE) or
            ((currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_SOLVER) or
            ((currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_GRAPHER)) and numberOfVars == 1)
        {
            currentSolverVariable = @intCast(findOrAllocateNamedVariable(getNthString(varList, 0)));
        } else if ((currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_1ST_DERIVATIVE or (currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_2ND_DERIVATIVE) {
            if (getNthString(varList, 1)[0] == 0) {
                currentSolverVariable = @intCast(findOrAllocateNamedVariable(getNthString(varList, 0)));
                frontier_items.reallyRunFunction(ITM_STO, @intCast(currentSolverVariable));
                saveForUndo();
                if ((currentSolverStatus & SOLVER_STATUS_EQUATION_MODE) == SOLVER_STATUS_EQUATION_1ST_DERIVATIVE) {
                    fn1stDerivEq(NOPARAM);
                } else {
                    fn2ndDerivEq(NOPARAM);
                }
            }
        }
    } else if (id == -%@as(i16, MNU_ADV) or id == -%@as(i16, MNU_EQN)) {
        currentSolverStatus &= ~@as(u16, SOLVER_STATUS_INTERACTIVE);
        removeMenuFromStack(-%@as(i16, MNU_MVAR));
    } else if (id == -%@as(i16, MNU_GRAPHS)) {
        currentSolverStatus &= ~@as(u16, SOLVER_STATUS_EQUATION_MODE);
        currentSolverStatus |= SOLVER_STATUS_EQUATION_GRAPHER;
    } else if (currentSolverVariable == INVALID_VARIABLE) {
        if (id == -%@as(i16, MNU_Sf_TOOL) or
            id == -%@as(i16, MNU_Sf) or
            id == -%@as(i16, MNU_Solver) or
            id == -%@as(i16, MNU_Grapher) or
            id == -%@as(i16, MNU_Solver_TOOL) or
            id == -%@as(i16, MNU_1STDERIV) or
            id == -%@as(i16, MNU_2NDDERIV))
        {
            id = -%@as(i16, MNU_EQN);
            frontier_error.displayCalcErrorMessage(ERROR_VARIABLE_NOT_SELECTED, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                moreInfoOnError("In function showSoftmenu:", "The solver/integrator variable is not selected. Refusing access to Tools/Solver menu prior to variable selected!", null, null);
            }
        }
    }

    m = 0;
    while (softmenu[@intCast(m)].menuItem != 0) {
        if (softmenu[@intCast(m)].menuItem == id) {
            break;
        }
        m += 1;
    }

    if (softmenu[@intCast(m)].menuItem == 0) {
        abi.fmtBufZ(errorMessage[0..512], "In function showSoftmenu: softmenu {d} not found!", .{@as(i32, id)});
        frontier_error.displayBugScreen(errorMessage);
    } else {
        if (tam.mode != 0 or (calcMode == CM_ASSIGN and tam.alpha)) {
            numberOfTamMenusToPop += 1;
        }
        pushSoftmenu(m);
        if (id == -%@as(i16, MNU_MVAR)) {
            setSystemFlag(FLAG_VMDISP);
        } else {
            clearSystemFlag(FLAG_VMDISP);
        }
    }
}

pub export fn setCatalogLastPos() callconv(.c) void {
    lastCatalogPosition[@intCast(catalog)] = if (catalog != 0) softmenuStack[0].firstItem else 0;
    if (catalog == CATALOG_AINT) {
        lastCatalogPosition[CATALOG_aint] = softmenuStack[0].firstItem;
    } else if (catalog == CATALOG_aint) {
        lastCatalogPosition[CATALOG_AINT] = softmenuStack[0].firstItem;
    }

    if (retainedPageSlot(softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem)) |retainedPage| { // menuUp() and menuDown() call this after every page change
        retainedPage.* = softmenuStack[0].firstItem;
    }
}

pub export fn currentSoftmenuScrolls() callconv(.c) bool_t {
    const menuId: i16 = softmenuStack[0].softmenuId;
    return @intFromBool(menuId > 1 and
        ((menuId < NUMBER_OF_DYNAMIC_SOFTMENUS and dynamicSoftmenu[@intCast(menuId)].numItems > 18) or
            (menuId >= NUMBER_OF_DYNAMIC_SOFTMENUS and softmenu[@intCast(menuId)].numItems > 18)));
}

pub export fn isAlphabeticSoftmenu() callconv(.c) bool_t {
    return isAlphaSubmenu(0);
}

pub export fn isJMAlphaSoftmenu(menuId: i16) callconv(.c) bool_t {
    const menuItem: i16 = softmenu[@intCast(menuId)].menuItem;
    switch (menuItem) {
        -%@as(i16, MNU_MyAlpha), -%@as(i16, MNU_ALPHA) => return 1,
        else => return 0,
    }
}

pub export fn isJMAlphaOnlySoftmenu() callconv(.c) bool_t {
    return @intFromBool(softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem == -%@as(i16, MNU_ALPHA));
}

pub export fn fnPseudoMenu(target: u16) callconv(.c) void {
    var target_menu: u16 = @bitCast(@as(i16, @intCast(target & 0x3fff)));
    if (target_menu == MNU_PLOT_FUNC) {
        if (!(graphToRemainOnScreen != 0 or calcMode == CM_GRAPH or (calcMode == CM_PLOT_STAT and plotStatMx[0] == 'H'))) {
            return; // no graph on screen
        }
        if (plotStatMx[0] == 'S') {
            target_menu = MNU_PLOT_STAT;
        } else if (plotStatMx[0] == 'H') {
            target_menu = MNU_HPLOT; // a histogram is on screen: its menu, HNORM and -ZOOM
        } else if (plotStatMx[0] != 'D') {
            return; // a graph is up, but the tag is neither D nor S
        }
    }
    menuPageNumber = @intCast(target >> 14);
    fnOpenMenu(target_menu);
}

pub export fn dynmenuGetLabel(menuitem: i16) callconv(.c) [*c]u8 {
    return dynmenuGetLabelWithDup(menuitem, null);
}

/// Top of the softmenu stack while it is a dynamic softmenu, NULL while it is a
/// static one: softmenuStack[].softmenuId ranks in softmenu[] and in
/// dynamicSoftmenu[], and only the first NUMBER_OF_DYNAMIC_SOFTMENUS ranks agree.
///
/// Exported because upstream declares it in softmenus.h, so the core
/// solver/integrator owners take the same test.
pub export fn currentDynamicSoftmenu() callconv(.c) ?*dynamicSoftmenu_t {
    const id = softmenuStack[0].softmenuId;
    if (0 <= id and id < NUMBER_OF_DYNAMIC_SOFTMENUS) {
        return &dynamicSoftmenu[@intCast(id)];
    }
    return null;
}

// What a dynamic-menu lookup hands back when there is no menu or no such item:
// an empty label, in a buffer as writable as the menu content it stands in for.
var no_label: [1]u8 = .{0};

pub export fn dynmenuGetLabelWithDup(menuitem_in: i16, dupNum: ?*i16) callconv(.c) [*c]u8 {
    var menuitem = menuitem_in;
    const dynamic = currentDynamicSoftmenu();
    if (dupNum) |dn| {
        dn.* = 0;
    }
    if (dynamic == null or menuitem < 0 or menuitem >= dynamic.?.numItems) {
        return &no_label;
    }
    var labelName: [*c]u8 = dynamic.?.menuContent;
    var prevLabelName: [*c]u8 = labelName;
    while (menuitem > 0) {
        labelName += @intCast(stringByteLength(labelName) + 1);
        menuitem -= 1;
        if (dupNum) |dn| {
            if (frontier_sort.compareString(labelName, prevLabelName, CMP_BINARY) == 0) {
                dn.* += 1;
            } else {
                prevLabelName = labelName;
                dn.* = 0;
            }
        }
    }
    return labelName;
}

pub export fn fnBaseMenu(_: u16) callconv(.c) void {
    BASE_OVERRIDEONCE = 1;
    showSoftmenu(-%@as(i16, MNU_MyMenu));
}

pub export fn fnExitAllMenus(_: u16) callconv(.c) void {
    var cnt: u16 = SOFTMENU_STACK_SIZE - 1;
    while ((softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem != -%@as(i16, MNU_MyMenu) and softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem != -%@as(i16, MNU_MyAlpha)) or (softmenu[@intCast(softmenuStack[1].softmenuId)].menuItem != -%@as(i16, MNU_MyMenu))) {
        popSoftmenu();
        const prev = cnt;
        cnt -%= 1;
        if (prev == 0) {
            break;
        }
    }
    softmenuStack[1].softmenuId = 0;
    popSoftmenu();
}

// fnMenuDump / fnDumpMenus / fnDumpMenusAll are entirely PC_BUILD
// (#if defined(PC_BUILD)); on firmware the bodies compile to empty. They render
// each menu and write the 1bpp frame buffer out as a BMP, one pixel at a time
// through lcd_buffer_pixel_on; debug-only, never exercised by the test suite.
// The --dumpMenus* flags set headlessMode before any of this runs and return
// before gtk_main(), so nothing here may touch the GTK main loop.
// The two Wrapper functions exist because indexOfItems holds void(uint16_t)
// function pointers and cannot carry the output-path argument.
const FILE = opaque {};
extern fn fopen(path: [*c]const u8, mode: [*c]const u8) ?*FILE;
extern fn fclose(f: ?*FILE) c_int;
extern fn fwrite(ptr: ?*const anyopaque, size: usize, n: usize, f: ?*FILE) usize;
extern fn printf(fmt: [*:0]const u8, ...) c_int;
// lcd_buffer_pixel_on tests one pixel of the 1bpp frame buffer for the menu
// dump; bound on non-firmware builds only, and its C bool_t return is a
// one-byte 0/1 here.
const c_lcd_buffer_pixel_on = if (!dmcp_build) @extern(*const fn (x: u32, y: u32) callconv(.c) u8, .{ .name = "lcd_buffer_pixel_on" }) else {};
// hal/io.h:93. One mkdir level: 0 when the directory was created or already
// existed, -1 otherwise (a missing parent is -1, not a recursive create).
const c_create_dir = if (!dmcp_build) @extern(*const fn (dir: [*c]u8) callconv(.c) c_int, .{ .name = "create_dir" }) else {};

// distinctQuotes is propagated to stringToFileNameChars: 0 keeps the legacy
// `"` -> `'` mapping used by --dumpMenus1/2; 1 maps `"` -> `''` so the "f'" and
// "f\"" derivative menus get distinct filenames under --dumpMenusAll.
pub export fn fnMenuDump(menu_arg: u16, item: u16, newFilenameformat: u16, pathIn: [*c]const u8, distinctQuotes: u8) callconv(.c) void {
    if (comptime dmcp_build) {
        _ = &menu_arg;
        _ = &item;
        _ = &newFilenameformat;
        _ = &pathIn;
        _ = &distinctQuotes;
        return;
    }
    if (comptime !dmcp_build) {
        var menuDumpPath: [512]u8 = @splat(0);
        _ = strcpy(&menuDumpPath, "menuDump"); // default output folder

        if (pathIn != null and pathIn[0] != 0 and strlen(pathIn) < menuDumpPath.len) {
            _ = strcpy(&menuDumpPath, pathIn);
        }

        doRefreshSoftMenu = 1;
        showSoftmenu(softmenu[menu_arg].menuItem);
        softmenuStack[0].firstItem +%= @bitCast(item);
        showSoftmenuCurrentPart();
        rom.lcd_refresh(); // the capture is taken from the pushed screen

        var bmpFileName: [1024]u8 = undefined;
        var x: i32 = undefined;
        var y: i32 = undefined;
        var uint32: u32 = undefined;
        var uint16: u16 = undefined;
        var uint8: u8 = 0;

        if (c_create_dir(&menuDumpPath) != 0) {
            _ = printf(">>> menuDump: cannot create folder %s\n", &menuDumpPath);
            return;
        }
        _ = printf(">>> menuDump: output folder is %s\n", &menuDumpPath);

        var asciiString: [448]u8 = undefined;
        var asciiMenuName: [448]u8 = undefined;

        // Both names fit bmpFileName whatever the caller passes: the folder is
        // capped at 511 bytes above and the menu name at 447, leaving the longest
        // possible "<folder>/Menu_%03d_p%d_<name>.bmp" under 1000.
        if (newFilenameformat == 2) {
            frontier_char_string.stringToASCII(&indexOfItems[@intCast(-%softmenu[menu_arg].menuItem)].itemSoftmenuName, &asciiMenuName);
            frontier_char_string.stringToFileNameChars(&asciiMenuName, &asciiString, distinctQuotes);
            abi.fmtBufZ(&bmpFileName, "{s}/{s}.{d}.bmp", .{ std.mem.sliceTo(&menuDumpPath, 0), std.mem.sliceTo(&asciiString, 0), @as(c_int, @intCast(@divTrunc(item, 18) + 1)) });
        } else if (newFilenameformat == 1) {
            frontier_char_string.stringToASCII(&indexOfItems[@intCast(-%softmenu[menu_arg].menuItem)].itemSoftmenuName, &asciiMenuName);
            frontier_char_string.stringToFileNameChars(&asciiMenuName, &asciiString, distinctQuotes);
            abi.fmtBufZ(&bmpFileName, "{s}/Menu_{d:0>3}_p{d}_{s}.bmp", .{ std.mem.sliceTo(&menuDumpPath, 0), @as(u32, @intCast(@as(c_int, menu_arg))), @as(c_int, @intCast(@divTrunc(item, 18) + 1)), std.mem.sliceTo(&asciiString, 0) });
        }

        const bmp = fopen(&bmpFileName, "wb") orelse {
            // Reachable: a filename-format argument outside the two known values
            // leaves bmpFileName unwritten.
            _ = printf(">>> menuDump: cannot open %s for writing\n", &bmpFileName);
            return;
        };

        _ = fwrite("BM", 1, 2, bmp);

        uint32 = ((SCREEN_WIDTH / 8 + 2) * (SCREEN_HEIGHT - 171)) + 0x82;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x00000082;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x0000006c;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = SCREEN_WIDTH;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = SCREEN_HEIGHT - 171;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint16 = 0x0001;
        _ = fwrite(&uint16, 1, 2, bmp);
        uint16 = 0x0001;
        _ = fwrite(&uint16, 1, 2, bmp);
        uint32 = 0;
        _ = fwrite(&uint32, 1, 4, bmp);
        // Size of bitmap data including padding. A menu dump is the softmenu
        // strip, not the whole screen, so this is not the full-screen value the
        // screen dump writes.
        uint32 = (SCREEN_WIDTH / 8 + 2) * (SCREEN_HEIGHT - 171);
        _ = fwrite(&uint32, 1, 4, bmp);
        // Horizontal and vertical print resolution: 2835 pixels/m (72 dpi), so
        // sim and hardware menu dumps produce byte-identical BMPs.
        uint32 = 0x00000b13;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x00000b13;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x00000002;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x00000002;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x73524742;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0;
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x00000002;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0;
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0x00dff5cc;
        _ = fwrite(&uint32, 1, 4, bmp);
        uint32 = 0;
        _ = fwrite(&uint32, 1, 4, bmp);

        uint16 = 0;
        uint32 = 0;
        y = SCREEN_HEIGHT - 1;
        while (y >= 171) : (y -= 1) {
            x = 0;
            while (x < SCREEN_WIDTH) : (x += 1) {
                uint8 <<= 1;
                if (c_lcd_buffer_pixel_on(@intCast(x), @intCast(y)) != 0) {
                    uint8 |= 1;
                }
                if (@rem(x, 8) == 7) {
                    _ = fwrite(&uint8, 1, 1, bmp);
                    uint8 = 0;
                }
            }
            _ = fwrite(&uint16, 1, 2, bmp);
        }

        _ = fclose(bmp);
        _ = printf(">>> menuDump: wrote %s\n", &bmpFileName);
        popSoftmenu();
    }
}

pub export fn fnDumpMenus(newFilenameformat: u16, path: [*c]const u8) callconv(.c) void {
    if (comptime dmcp_build) {
        _ = &newFilenameformat;
        _ = &path;
        return;
    }
    if (comptime !dmcp_build) {
        const cc: i32 = currentSolverStatus;
        currentSolverStatus = currentSolverStatus & (SOLVER_STATUS_USES_FORMULA | SOLVER_STATUS_INTERACTIVE);
        _ = printf("Dumping menus\n");
        var m: i16 = 0;
        var n: i16 = undefined;
        m = 0;
        while (softmenu[@intCast(m)].menuItem != 0) {
            n = 0;
            while (n < softmenu[@intCast(m)].numItems and softmenu[@intCast(m)].numItems != 0) {
                _ = printf("m=%d n=%d softmenu[%u].numItems=%u name:%s.%u\n", @as(c_int, m), @as(c_int, n), @as(c_uint, @intCast(m)), @as(c_uint, @intCast(softmenu[@intCast(m)].numItems)), &indexOfItems[@intCast(m)].itemCatalogName, @as(c_uint, @intCast(@rem(@as(i32, n), 18))));
                switch (-%softmenu[@intCast(m)].menuItem) {
                    MNU_1STDERIV, MNU_2NDDERIV, MNU_Sf, MNU_Solver, MNU_Grapher, MNU_SHOW => {},
                    else => {
                        fnMenuDump(@intCast(m), @intCast(n), newFilenameformat, path, 0);
                    },
                }
                n += 18;
            }
            m += 1;
        }
        currentSolverStatus = @intCast(cc);
    }
}

pub export fn fnDumpMenusWrapper(newFilenameformat: u16) callconv(.c) void {
    fnDumpMenus(newFilenameformat, null);
}

// Superset of fnDumpMenus: keeps the six menus it drops (1stDeriv, 2ndDeriv, Sf,
// Solver, Grapher, SHOW). The five solver-aware menus carry NULL-only data arrays
// and render as blank softkey rows; MNU_SHOW has numItems == 0, so the inner loop
// skips it. Dynamic softmenus skip too, having no static content.
// currentSolverStatus is masked exactly as fnDumpMenus masks it, so the two
// functions emit byte-identical BMPs for the menus they share.
pub export fn fnDumpMenusAll(newFilenameformat: u16, path: [*c]const u8) callconv(.c) void {
    if (comptime dmcp_build) {
        _ = &newFilenameformat;
        _ = &path;
        return;
    }
    if (comptime !dmcp_build) {
        const cc: i32 = currentSolverStatus;
        currentSolverStatus = currentSolverStatus & (SOLVER_STATUS_USES_FORMULA | SOLVER_STATUS_INTERACTIVE);
        _ = printf("Dumping all menus (RefDB47 superset, no skip)\n");
        var m: i16 = 0;
        var n: i16 = undefined;
        m = 0;
        while (softmenu[@intCast(m)].menuItem != 0) {
            n = 0;
            while (n < softmenu[@intCast(m)].numItems and softmenu[@intCast(m)].numItems != 0) {
                _ = printf("m=%d n=%d softmenu[%u].numItems=%u name:%s.%u\n", @as(c_int, m), @as(c_int, n), @as(c_uint, @intCast(m)), @as(c_uint, @intCast(softmenu[@intCast(m)].numItems)), &indexOfItems[@intCast(m)].itemCatalogName, @as(c_uint, @intCast(@rem(@as(i32, n), 18))));
                fnMenuDump(@intCast(m), @intCast(n), newFilenameformat, path, 1);
                n += 18;
            }
            m += 1;
        }
        currentSolverStatus = @intCast(cc);
    }
}

pub export fn fnDumpMenusAllWrapper(newFilenameformat: u16) callconv(.c) void {
    fnDumpMenusAll(newFilenameformat, null);
}

// Formats one line and writes it to f; the CAT sequence lines all fit the buffer.
fn writeCatLine(f: *FILE, comptime format: []const u8, args: anytype) void {
    var line: [192]u8 = undefined;
    const bytes = std.fmt.bufPrint(&line, format, args) catch unreachable;
    _ = fwrite(bytes.ptr, 1, bytes.len, f);
}

// Writes one catalog in its on-screen sequence as TSV: item code, catalog name,
// softmenu name. A submenu entry is stored negated, so its absolute value is the
// item code too.
fn writeOneCatSequence(path: [*:0]const u8, header: []const u8, title: []const u8, items: []const i16) void {
    const f = fopen(path, "w") orelse {
        _ = printf("Cannot open %s for writing.\n", path);
        return;
    };
    writeCatLine(f, "{s}\n\n", .{header});
    writeCatLine(f, "{s}\n\n", .{title});
    writeCatLine(f, "{s}\t{s}\t{s}\n", .{ "nnnn", "cat", "menu" });
    writeCatLine(f, "{s}\t{s}\t{s}\n", .{ "----", "---", "----" });
    for (items) |entry| {
        const code = @abs(entry);
        var catName: [64]u8 = undefined;
        var smName: [64]u8 = undefined;
        abi.c47_string.stringToUtf8(&indexOfItems[code].itemCatalogName, &catName);
        abi.c47_string.stringToUtf8(&indexOfItems[code].itemSoftmenuName, &smName);
        writeCatLine(f, "{d}\t{s}\t{s}\n", .{ code, std.mem.sliceTo(&catName, 0), std.mem.sliceTo(&smName, 0) });
    }
    writeCatLine(f, "\n{d} entries.\n", .{items.len});
    _ = fclose(f);
    _ = printf("CAT sequence written to %s.\n", path);
}

// Writes the CAT FCNS and CAT MENUS catalogs in catalog sequence, one TSV file
// each, for the host's --catsequence. Each file opens with a SHA, version and
// date header. PC_BUILD only: the firmware body is empty.
pub export fn fnWriteCatSequence(fcnsPath: [*:0]const u8, menusPath: [*:0]const u8) callconv(.c) void {
    if (comptime !dmcp_build) {
        var dateStr: [11]u8 = undefined;
        var headerBuf: [128]u8 = undefined;
        const header = std.fmt.bufPrint(&headerBuf, "SHA: {s}\nVersion: {s}\nDate: {s}", .{
            frontier_build_options.version_short,
            frontier_build_options.version1,
            frontier_date_time.isoDateToday(&dateStr),
        }) catch unreachable;
        writeOneCatSequence(fcnsPath, header, "C47/R47 CAT FCNS in catalog sequence", &menu_FCNS);
        writeOneCatSequence(menusPath, header, "C47/R47 CAT MENUS in catalog sequence", &menu_MENUS);
    }
}
