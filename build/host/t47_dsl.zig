//! The Zig owner of upstream's src/t47/dsl.c: the T47 DSL's Tcl commands over the
//! calculator, its script and command runners, and the registration of the
//! function catalog as commands. 1:1 with the C, in its order. dsl.c is a
//! PC_BUILD file, and so is this owner: it joins the simulators only, together
//! with t47_remote.zig, the link of --remote, and t47_hwtest.zig, the cases of
//! --hwtest, which it imports.
//!
//! Output goes through C stdio, as the C's does, so that it interleaves with
//! what the calculator prints in the order the C's would.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("abi");
const jim = @import("jim");
const remote = @import("t47_remote.zig");
const hwtest = @import("t47_hwtest.zig");

const remoteActive = remote.remoteActive;
const REMOTE_ANSWER_MS = remote.REMOTE_ANSWER_MS;
const REMOTE_PROGRAM_MS = remote.REMOTE_PROGRAM_MS;

const Interp = jim.Jim_Interp;
const Obj = jim.Jim_Obj;
const JIM_OK = jim.JIM_OK;
const JIM_ERR = jim.JIM_ERR;
const JIM_NONE = jim.JIM_NONE;

const bool_t = bool;
const calcRegister_t = i16;
const calcKey_t = abi.CalcKey;
const item_t = abi.Item;
const softmenu_t = abi.Softmenu;

// value.h
const DSL_NUM_LEN = 24;

// items.h, defines.h, the calculator's headers.
const LAST_ITEM: i16 = 3616;
const ITM_NULL: i16 = 0;
const ITM_XEQ: i16 = 3;
const ITM_INPUT: i16 = 43;
const ITM_STO: i16 = 44;
const ITM_RCL: i16 = 51;
const ITM_CHS: i16 = 97;
const ITM_0: i16 = 540;
const ITM_PERIOD: i16 = 820;
const ITM_EXPONENT: i16 = 990;
const ITM_DELITM: i16 = 1455;
const ITM_EXPORTP: i16 = 1576;
const ITM_INTEGRAL_YX: i16 = 1690;
const ITM_INTEGRAL: i16 = 1700;
const ITM_SHIFTf: i16 = 1731;
const ITM_SHIFTg: i16 = 1732;
const KEY_fg: i16 = 1893;
const ITM_SAVEST: i16 = 2387;
const ITM_LOADST: i16 = 2388;
const ITM_EXPNREG: i16 = 2760;
const ITM_EXPX: i16 = 2761;
const ITM_IMPREGS: i16 = 2762;
const MNU_DYNAMIC: i16 = 3052;
const MNU_GRAPHS: i16 = 3068;
const MNU_HOME: i16 = 3070;
const MNU_MyAlpha: i16 = 3089;
const MNU_MyMenu: i16 = 3090;
const MNU_PFN: i16 = 3095;
const TM_VALUE: u16 = 10001;
const TM_SOLVE: u16 = 10010;
const TM_CMP: u16 = 10022;
const CAT_STATUS: u16 = 0x00f0;
const CAT_FNCT: u16 = 1 << 4;
const CAT_RVAR: u16 = 6 << 4;
const PTP_STATUS: u16 = 0x1e00;
const PTP_NONE: u16 = 0 << 9;
const PTP_DECLARE_LABEL: u16 = 1 << 9;
const PTP_LABEL: u16 = 2 << 9;
const PTP_REGISTER: u16 = 3 << 9;
const PTP_FLAG: u16 = 4 << 9;
const PTP_NUMBER_8: u16 = 5 << 9;
const PTP_NUMBER_16: u16 = 6 << 9;
const PTP_COMPARE: u16 = 7 << 9;
const PTP_SKIP_BACK: u16 = 9 << 9;
const PTP_NUMBER_8_16: u16 = 10 << 9;
const PTP_SHUFFLE: u16 = 11 << 9;
const PTP_MENU: u16 = 12 << 9;
const CMP_NAME: i32 = 3;
const CMP_COMMAND: i32 = 4;
const ASSIGN_CLEAR: i16 = -32768;
const REGISTER_X: calcRegister_t = 100;
const REGISTER_T: calcRegister_t = 103;
const REGISTER_D: calcRegister_t = 107;
const LAST_SPARE_REGISTER: calcRegister_t = 125;
const INVALID_VARIABLE: calcRegister_t = 2199;
const GLOBAL_LABELS: u8 = 253;
const STRING_LABEL_VARIABLE: u8 = 253;
const FLAG_USER: u32 = 0x8014;
const FLAG_SSIZE8: u32 = 0x8018;
const FLAG_PRTACT: u32 = 0xc020;
const TI_NO_INFO: u8 = 0;
const TI_PROGRAM_LOADED: u8 = 86;
const ERROR_NONE: u8 = 0;
const NUMBER_OF_ERROR_CODES: u32 = 129;
const CM_NORMAL: u8 = 0;
const CM_PLOT_STAT: u8 = 8;
const CM_GRAPH: u8 = 15;
const CATALOG_NONE: i16 = 0;
const SCRUPD_AUTO: u8 = 0x00;
const SCRUPD_MANUAL_STACK: u8 = 0x02;
const SCRUPD_MANUAL_MENU: u8 = 0x04;
const SCRUPD_SKIP_STATUSBAR_ONE_TIME: u8 = 0x10;
const SCRUPD_ONE_TIME_FLAGS: u8 = 0xf0;
const STAT_PGM_END: u32 = 0x00000200;
const MAX_LONG_INTEGER_DIGITS: i64 = 1001;
const MAX_LONG_INTEGER_SIZE_IN_BITS = 3328;
const SOFTMENU_STACK_SIZE = 8;
const SCREEN_WIDTH = 400;
const SCREEN_HEIGHT = 240;
const DISPLAY_VALUE_LEN = 80;
const AIM_BUFFER_LENGTH = 1024;
const UTF8_STRING_LENGTH = 1020 * 3 / 2 + 1;
const C47_PATH_MAX = abi.C47_PATH_MAX;
const FILENAMELEN = 1024;
const PROGRAMS_DIR = "PROGRAMS";
const SCREEN_REFRESH_PERIOD = 100;
const LM_STATE_LOAD: u16 = 7;
const SM_STATE_SAVE: u16 = 1;
const NOPARAM: u16 = 9876;
const dtReal34: u32 = 1;
const dtReal34Matrix: u32 = 6;
const dtComplex34Matrix: u32 = 7;
const amNone: u32 = 5;
const SERCON_JOIN_MAX = 1600;
const SERCON_JOIN_PART_BYTES = 230; // at most this many bytes of a long value line a part
const SERCON_LINE_BYTES = 126;
const T47_FILE_NAME_BYTES = 48; // the longest file name the request I takes
const USER_V47: u8 = 40;
const USER_E47: u8 = 43;
const USER_DM42: u8 = 45;
const USER_C47: u8 = 46;
const USER_D47: u8 = 47;
const USER_N47: u8 = 51;
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;
const TO_FG_LONG: u8 = 0;
const TO_CL_LONG: u8 = 1;
const TO_FG_TIMR: u8 = 2;
const TO_FN_LONG: u8 = 3;
const TO_FN_EXEC: u8 = 4;
const TO_3S_CTFF: u8 = 5;
const TO_CL_DROP: u8 = 6;
const TO_AUTO_REPEAT: u8 = 7;
const TO_TIMER_APP: u8 = 8;
const TO_ASM_ACTIVE: u8 = 9;
const TO_KB_ACTV: u8 = 10;

// gdk/gdkkeysyms.h
const GDK_KEY_Return: u32 = 0xff0d;
const GDK_KEY_backslash: u32 = 0x05c;

// The C stdio streams. Each C library spells them its own way.
pub const c_stdio = switch (builtin.target.os.tag) {
    .windows => struct {
        // mingw-w64 resolves stdout/stderr through __acrt_iob_func(n).
        extern fn __acrt_iob_func(index: c_uint) ?*anyopaque;
        const IONBF: c_int = 0x0004;
        pub fn out() ?*anyopaque {
            return __acrt_iob_func(1);
        }
        fn err() ?*anyopaque {
            return __acrt_iob_func(2);
        }
    },
    .macos => struct {
        extern var __stdoutp: ?*anyopaque;
        extern var __stderrp: ?*anyopaque;
        const IONBF: c_int = 2;
        pub fn out() ?*anyopaque {
            return __stdoutp;
        }
        fn err() ?*anyopaque {
            return __stderrp;
        }
    },
    else => struct {
        extern var stdout: ?*anyopaque;
        extern var stderr: ?*anyopaque;
        const IONBF: c_int = 2;
        pub fn out() ?*anyopaque {
            return stdout;
        }
        fn err() ?*anyopaque {
            return stderr;
        }
    },
};

extern fn printf(format: [*:0]const u8, ...) c_int;
pub extern fn fputs(s: [*:0]const u8, stream: ?*anyopaque) c_int;
extern fn fflush(stream: ?*anyopaque) c_int;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fclose(stream: ?*anyopaque) c_int;
extern fn setvbuf(stream: ?*anyopaque, buffer: ?[*]u8, mode: c_int, size: usize) c_int;
extern fn exit(status: c_int) noreturn;

// GLib, which the simulator links. g_usleep stands for usleep and the local
// date-time format for strftime over localtime: mingw-w64 has neither usleep
// nor time and localtime as linkable symbols.
extern fn g_file_test(filename: [*:0]const u8, test_: c_int) c_int;
extern fn g_usleep(microseconds: c_ulong) void;
extern fn g_date_time_new_now_local() ?*anyopaque;
extern fn g_date_time_format(datetime: ?*anyopaque, format: [*:0]const u8) ?[*:0]u8;
extern fn g_date_time_unref(datetime: ?*anyopaque) void;
extern fn g_free(mem: ?*anyopaque) void;
extern fn g_get_monotonic_time() i64;
extern fn g_file_get_contents(filename: [*:0]const u8, contents: *?[*]u8, length: *usize, err: ?*?*anyopaque) c_int;
const G_FILE_TEST_EXISTS: c_int = 1 << 4;

// The calculator.
extern const indexOfItems: [@as(usize, LAST_ITEM) + 1]item_t;
const softmenu = @extern([*c]const softmenu_t, .{ .name = "softmenu" });
extern var calc_state: u32;
extern var backToDMCP: bool_t;
extern var softmenuStack: [SOFTMENU_STACK_SIZE]abi.SoftmenuStack;
extern var pemCursorIsZerothStep: bool_t;
extern var currentLocalStepNumber: u16;
extern var snapSkipRefresh: bool;
extern var calcMode: u8;
extern var calcModel: u8;
extern var previousCalcMode: u8;
extern var shiftF: bool_t;
extern var shiftG: bool_t;
extern var catalog: i16;
extern var screenUpdatingMode: u8;
extern var temporaryInformation: u8;
extern var lastErrorCode: u8;
extern var itemToBeAssigned: i16;
extern var aimBuffer: [*c]u8;
extern var dynamicMenuItem: i16;
extern var displayValueX: [DISPLAY_VALUE_LEN]u8;
extern var updateDisplayValueX: bool_t;
extern var filename_csv: [FILENAMELEN]u8;
extern var cancelFilename: bool_t;
extern var mem__32: u32;
extern var kbd_usr: [37]calcKey_t;
extern const kbd_std_C47: [37]calcKey_t;
extern const kbd_std_DM42: [37]calcKey_t;
extern const kbd_std_R47f_g: [37]calcKey_t;
extern const kbd_std_R47bk_fg: [37]calcKey_t;
extern const kbd_std_R47fg_bk: [37]calcKey_t;
extern const kbd_std_R47fg_g: [37]calcKey_t;
extern const kbd_std_E47: [37]calcKey_t;
extern const kbd_std_D47: [37]calcKey_t;
extern const kbd_std_V47: [37]calcKey_t;
extern const kbd_std_N47: [37]calcKey_t;

extern fn saveCalc() void;
extern fn lcd_line_addr(row: c_int) [*c]u8;
extern fn reallocateRegister(reg: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn isFunctionAllowingNewVariable(op: u16) bool;
extern fn registerToTypedLine(regist: calcRegister_t, value: *[*c]const u8) [*c]const u8;
extern fn matrixElementToTypedLine(regist: calcRegister_t, element: u32, line: [*c]u8) void;
extern fn typedLineToRegister(regist: calcRegister_t, line: [*c]u8, elements: *u32) bool;
extern fn typedLineToMatrixElement(regist: calcRegister_t, element: u32, line: [*c]u8) void;
extern fn btnFnClicked(unused: ?*anyopaque, data: [*c]const u8) void;
extern fn freezeTestClock(year: u32, month: u32, day: u32) void;
extern fn usbconPoll() void;
extern fn serialConsoleRequestPoll() void;
extern fn lcd_refresh() void;
extern fn refreshScreen(source: u16) void;
extern fn refreshLcd() void;
extern fn refreshRegisterLine(regist: calcRegister_t) void;
extern fn reallyRunFunction(func: i16, param: u16) void;
extern fn compareString(stra: [*c]const u8, strb: [*c]const u8, comparisonType: i32) i32;
extern fn stringToUtf8(str: [*c]const u8, utf8: [*c]u8) void;
extern fn utf8ToString(utf8: [*c]const u8, str: [*c]u8) void;
extern fn xcopy(dest: ?[*]u8, source: ?[*]const u8, n: u32) ?[*]u8;
extern fn getSystemFlag(sf: i32) bool;
extern fn setSystemFlag(sf: u32) void;
extern fn clearSystemFlag(sf: u32) void;
extern fn regInRange(regist: u16) bool;
extern fn copySourceRegisterToDestRegister(source: calcRegister_t, dest: calcRegister_t) void;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn findNamedLabel(labelName: [*c]const u8, labelType: u8) calcRegister_t;
extern fn errorMessageOf(errorCode: u8) [*c]const u8;
extern fn assignGetName1() void;
extern fn assignToMyMenu(position: u16) void;
extern fn assignToMyAlpha(position: u16) void;
extern fn assignToUserMenu(position: u16) void;
extern fn setCurrentUserMenu(item: i16, funcParam: [*c]const u8) bool_t;
extern fn currentMenu() i16;
extern fn fnAssign(mode: u16) void;
extern fn fnBaseMenu(unused: u16) void;
extern fn showSoftmenu(id: i16) void;
extern fn fnLoadProgram(unused: u16) void;
extern fn fnLoad(loadMode: u16) void;
extern fn fnSave(saveMode: u16) void;
extern fn fnLoadRegisters(unused: u16) void;
extern fn fnSaveRegister(regist: u16) void;
extern fn fnSaveNRegisters(n: u16) void;
extern fn fnSNAP(unused: u16) void;
extern fn fnSNAPMENU(unused: u16) void;
extern fn fnSNAPXNonBold(unused: u16) void;
extern fn preventFilenameTimeout() void;
extern fn addItemToNimBuffer(item: i16) void;
extern fn closeNim() void;
extern fn showModeActive() bool;
extern fn closeShowMenu() void;
extern fn printRegisterToConsole(regist: calcRegister_t, before: [*:0]const u8, after: [*:0]const u8) void;
extern fn fnTimerReset() void;
extern fn fnTimerConfig(nr: u8, func: ?*const fn (u16) callconv(.c) void, param: u16) void;
extern fn fnTimerExec(nr: u8) void;
extern fn refreshTimer() void;
extern fn refreshFn(timerType: u16) void;
extern fn execFnTimeout(key: u16) void;
extern fn shiftCutoff(unused: u16) void;
extern fn fnTimerDummy1(param: u16) void;
extern fn execAutoRepeat(key: u16) void;
extern fn execTimerApp(timerType: u16) void;
extern fn fnTimerEndOfActivity(param: u16) void;

// The GTK host layer.
extern var _ioFileNameOverride: [C47_PATH_MAX]u8;
extern var scriptingActive: bool;
extern var headlessMode: bool_t;
extern var dumpDslCmds: bool;
extern var factoryReset: bool;
extern fn keyPushKey(data: [*c]const u8, press: bool, button: u8) void;
extern fn keyDispatchNow() void;
extern fn emptyKeyBuffer() bool;
extern fn scriptInjectKeyHeadless(keyval: u32) c_int;
extern fn scriptInjectGtkKey(keyval: u32) c_int;
extern fn printerWindowGetText() [*:0]const u8;
extern fn printerWindowClear() void;
extern fn printerWindowWriteBmp(path: [*:0]const u8) bool;

// value.h, ported in build/host/t47_value.zig.
extern fn dslNum(buffer: [*]u8, value: c_longlong) [*:0]const u8;
extern fn dslParseRegisterArg(interp: *Interp, op: i16, arg: [*:0]const u8, outParam: *u16) c_int;
extern fn dslParseFlagArg(interp: *Interp, arg: [*:0]const u8, outParam: *u16) c_int;
extern fn dslParseParam(interp: *Interp, index: i16, arg: [*:0]const u8, outParam: *u16) c_int;
extern fn convertRegisterToString(regist: calcRegister_t, buffer: [*]u8, bufferSize: usize) c_int;
extern fn parseValueToTempRegister(interp: *Interp, valueArg: [*:0]const u8) c_int;

const TEMP_REGISTER_1: calcRegister_t = 135;

// The kbd_std macro (c47.h) of a PC build: every layout the simulator can be
// switched to.
fn kbdStd() *const [37]calcKey_t {
    return switch (calcModel) {
        USER_C47 => &kbd_std_C47,
        USER_DM42 => &kbd_std_DM42,
        USER_R47f_g => &kbd_std_R47f_g,
        USER_R47bk_fg => &kbd_std_R47bk_fg,
        USER_R47fg_bk => &kbd_std_R47fg_bk,
        USER_R47fg_g => &kbd_std_R47fg_g,
        USER_E47 => &kbd_std_E47,
        USER_D47 => &kbd_std_D47,
        USER_V47 => &kbd_std_V47,
        USER_N47 => &kbd_std_N47,
        else => &kbd_std_C47,
    };
}

// GRAPHMODE and SHOWMODE (defines.h).
fn graphMode() bool {
    return calcMode == CM_PLOT_STAT or calcMode == CM_GRAPH;
}

/// The arguments Jim hands a command, without the C's out-of-bounds reach.
pub fn argString(argv: [*c]const [*c]Obj, i: usize) [*:0]const u8 {
    return std.mem.span(jim.Jim_String(argv[i])).ptr;
}

/// strncpy(dest, source, dest.len - 1) and a terminator in the last byte.
fn copyTruncated(dest: []u8, source: [*:0]const u8) void {
    const text = std.mem.span(source);
    const n = @min(text.len, dest.len - 1);
    @memcpy(dest[0..n], text[0..n]);
    @memset(dest[n..], 0);
}

/// snprintf: the prefix that fits, always terminated, returned as the text.
pub fn printTruncated(dest: []u8, comptime format: []const u8, args: anytype) [:0]u8 {
    var writer = std.Io.Writer.fixed(dest[0 .. dest.len - 1]);
    writer.print(format, args) catch {};
    dest[writer.end] = 0;
    return dest[0..writer.end :0];
}

/// Name of the output file written by --dslcommands
pub export var dslOpsFileName: [*:0]const u8 = "t47-op-commands.txt";

var dslDumpFile: ?*anyopaque = null;

// Jim interpreter instance. Public: t47_hwtest.zig's executeHwtest drives it.
pub var g_dsl_interpreter: ?*Interp = null;

// True after asn resolve (itemToBeAssigned may still be ITM_NULL == 0).
var dslAsnHaveItem: bool_t = false;

/// runCatalogFunctionByName result codes
const CATFN_NOT_FOUND: c_int = 0;
const CATFN_OK: c_int = 1;
const CATFN_ERROR: c_int = -1;

/// The private data each catalog command is created with: a byte of this array,
/// whose distance from its start is the item's index. The C passes the index
/// cast to a pointer; a pointer into the array carries it without a cast.
var catalogSlots: [@intCast(LAST_ITEM)]u8 = @splat(0);

fn catalogSlotIndex(private: ?*anyopaque) c_int {
    const address = if (private) |p| @intFromPtr(p) else return 0;
    return @intCast(address - @intFromPtr(&catalogSlots));
}

// =====================================================================
// t47 --remote: the commands that run on the calculator or the simulator at the other end of the port
// =====================================================================

/// sscanf's %u: the digits a text begins with, after any space, or null.
pub fn leadingNumber(text: []const u8) ?u32 {
    const digits = std.mem.trimStart(u8, text, " \t");
    const end = for (digits, 0..) |c, i| {
        if (!std.ascii.isDigit(c)) break i;
    } else digits.len;
    return std.fmt.parseUnsigned(u32, digits[0..end], 10) catch null;
}

/// sscanf(answer, "OK %u %u ..."): the numbers after OK, and how many came.
fn answerNumbers(answer: []const u8, numbers: []u32) usize {
    const rest = std.mem.cutPrefix(u8, answer, "OK") orelse return 0;
    var words = std.mem.tokenizeScalar(u8, rest, ' ');
    for (numbers, 0..) |*number, i| {
        const word = words.next() orelse return i;
        number.* = leadingNumber(word) orelse return i;
    }
    return numbers.len;
}

/// Prints the error a remote request left, from its answer "OK <lastErrorCode>",
/// as the calculator shows it.
fn remoteReportError(answer: []const u8) void {
    var code = [1]u32{0};
    if (answerNumbers(answer, &code) == 1 and code[0] != ERROR_NONE and code[0] < NUMBER_OF_ERROR_CODES) {
        _ = printf("Remote error %u: %s\n", @as(c_uint, code[0]), errorMessageOf(@intCast(code[0])));
    }
}

var remoteShownName: ?[*:0]const u8 = null; // The register, variable or label as the script wrote it, for the errors below

/// Sends a request and returns its answer. A missing answer or an ERR answer is a
/// Jim error, and null.
fn remoteCall(interp: *Interp, cmdName: [*:0]const u8, request: []const u8, buffer: []u8, timeoutMs: u32) ?[:0]u8 {
    const answer = remote.remoteRequest(request, buffer, timeoutMs) orelse {
        jim.Jim_SetResultFormatted(interp, "%s: no answer from the remote calculator", cmdName);
        return null;
    };
    if (remoteShownName) |shownName| { // As the name lookup of this side words them
        if (std.mem.eql(u8, answer, "ERR undefined variable")) {
            jim.Jim_SetResultFormatted(interp, "undefined variable: '%s'", shownName);
            return null;
        }
        if (std.mem.eql(u8, answer, "ERR label not found")) {
            jim.Jim_SetResultFormatted(interp, "label not found: '%s'", shownName);
            return null;
        }
    }
    if (std.mem.startsWith(u8, answer, "ERR")) {
        jim.Jim_SetResultFormatted(interp, "%s: the remote calculator answers %s", cmdName, answer.ptr);
        return null;
    }
    return answer;
}

/// The commands that have no meaning on the remote calculator stop with this
/// error and the reason.
fn remoteRefused(interp: *Interp, cmdName: [*:0]const u8, reason: [*:0]const u8) c_int {
    jim.Jim_SetResultFormatted(interp, "%s: not available with --remote: %s", cmdName, reason);
    return JIM_ERR;
}

/// Runs a catalog item on the remote calculator, by its catalog name and its
/// occurrence among the items of that name.
fn remoteRunItem(interp: *Interp, index: i16, param: []const u8, cmdName: [*:0]const u8) c_int {
    var request: [300]u8 = undefined;
    var buffer: [300]u8 = undefined;
    const name = std.mem.sliceTo(&indexOfItems[@intCast(index)].itemCatalogName, 0);
    var ordinal: u32 = 0;

    for (indexOfItems[1 .. @as(usize, @intCast(index)) + 1]) |*item| {
        if (std.mem.eql(u8, std.mem.sliceTo(&item.itemCatalogName, 0), name)) {
            ordinal += 1;
        }
    }
    const answer = remoteCall(interp, cmdName, printTruncated(&request, "X {x} {d} {s}", .{ name, ordinal, param }), &buffer, REMOTE_PROGRAM_MS) orelse return JIM_ERR;
    remoteReportError(answer);
    return JIM_OK;
}

/// Leaves a plain real in TEMP_REGISTER_1, which frees what a value took.
fn releaseTempRegister() void {
    _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
}

/// Takes the count lines of a value of the remote calculator into
/// TEMP_REGISTER_1: the type and value line, then the elements of a matrix.
fn remoteReadValue(interp: *Interp, count: u32, cmdName: [*:0]const u8) c_int {
    var buffer: [remote.REMOTE_LINE_MAX]u8 = undefined;
    var elements: u32 = 0;

    const first: ?[:0]u8 = if (count == 0) null else remote.remoteTypedLine(&buffer, REMOTE_ANSWER_MS);
    if (first == null or !typedLineToRegister(TEMP_REGISTER_1, first.?.ptr, &elements) or elements + 1 != count) {
        releaseTempRegister();
        jim.Jim_SetResultFormatted(interp, "%s: the remote value did not come whole", cmdName);
        return JIM_ERR;
    }
    for (0..elements) |i| {
        const line = remote.remoteTypedLine(&buffer, REMOTE_ANSWER_MS) orelse {
            releaseTempRegister();
            jim.Jim_SetResultFormatted(interp, "%s: a remote matrix element did not come", cmdName);
            return JIM_ERR;
        };
        typedLineToMatrixElement(TEMP_REGISTER_1, @intCast(i), line.ptr);
    }
    return JIM_OK;
}

/// Recalls a register of the remote calculator into TEMP_REGISTER_1: the request
/// R answers with the count of lines of the value. shownName is the register as
/// the script wrote it, for the error of an undefined variable.
fn remoteRecall(interp: *Interp, regist: []const u8, shownName: [*:0]const u8, cmdName: [*:0]const u8) c_int {
    var request: [160]u8 = undefined;
    var buffer: [64]u8 = undefined;
    var count = [1]u32{0};

    remoteShownName = shownName;
    const called = remoteCall(interp, cmdName, printTruncated(&request, "R {s}", .{regist}), &buffer, REMOTE_ANSWER_MS);
    remoteShownName = null;
    const answer = called orelse return JIM_ERR;
    if (answerNumbers(answer, &count) != 1) {
        jim.Jim_SetResultFormatted(interp, "%s: the remote calculator answers %s", cmdName, answer.ptr);
        return JIM_ERR;
    }
    return remoteReadValue(interp, count[0], cmdName);
}

/// True when the remote calculator answers the line before with OK, and so waits
/// for the next one.
fn remoteTookLine() bool {
    var buffer: [16]u8 = undefined;
    const line = remote.remoteTypedLine(&buffer, REMOTE_ANSWER_MS) orelse return false;
    return std.mem.eql(u8, line, "OK");
}

/// Stores TEMP_REGISTER_1 in a register of the remote calculator: the value line
/// in the request, each matrix element line after the OK of the one before.
fn remoteStore(interp: *Interp, regist: []const u8, shownName: [*:0]const u8, cmdName: [*:0]const u8) c_int {
    var request: [1100]u8 = undefined;
    var buffer: [300]u8 = undefined;
    var valuePointer: [*c]const u8 = null;
    const typeTag = std.mem.span(registerToTypedLine(TEMP_REGISTER_1, &valuePointer));
    const value = std.mem.span(valuePointer);
    const dataType = getRegisterDataType(TEMP_REGISTER_1);
    const elements: u32 = if (dataType == dtReal34Matrix or dataType == dtComplex34Matrix) blk: {
        const header = abi.registerMatrixHeader(TEMP_REGISTER_1);
        break :blk @as(u32, header.matrixRows) * header.matrixColumns;
    } else 0;
    var number: i32 = undefined;

    if ("S   ".len + regist.len + typeTag.len + value.len > 240) {
        // The value is longer than one request line takes, so it follows the request as the parts of a long line after an #L header.
        var lineBuffer: [SERCON_JOIN_MAX + 32]u8 = undefined;
        if (typeTag.len + 1 + value.len > SERCON_JOIN_MAX) {
            jim.Jim_SetResultFormatted(interp, "%s: the value is too long for the serial console", cmdName);
            return JIM_ERR;
        }
        const valueLine = printTruncated(&lineBuffer, "{s} {s}", .{ typeTag, value });
        // SERCON_JOIN_MAX bytes make 7 parts, under the 16 a long line may have; a header announces at least 2.
        const parts = @max(2, std.math.divCeil(usize, valueLine.len, SERCON_JOIN_PART_BYTES) catch unreachable);
        number = remote.remoteSendRequest(printTruncated(&request, "S {s} #L {d}", .{ regist, parts }));
        for (0..parts) |part| {
            if (!remoteTookLine()) { // The OK of the header, then of each part but the last
                jim.Jim_SetResultFormatted(interp, "%s: the remote calculator took no part of the value", cmdName);
                return JIM_ERR;
            }
            const from = @min(part * SERCON_JOIN_PART_BYTES, valueLine.len);
            remote.remoteSendTypedLine(valueLine[from..@min(from + SERCON_JOIN_PART_BYTES, valueLine.len)]);
        }
    } else {
        number = remote.remoteSendRequest(printTruncated(&request, "S {s} {s} {s}", .{ regist, typeTag, value }));
        for (0..elements) |i| {
            var element: [100]u8 = undefined;
            if (!remoteTookLine()) {
                jim.Jim_SetResultFormatted(interp, "%s: the remote calculator took no matrix element", cmdName);
                return JIM_ERR;
            }
            matrixElementToTypedLine(TEMP_REGISTER_1, @intCast(i), &element);
            remote.remoteSendTypedLine(std.mem.sliceTo(&element, 0));
        }
    }
    const answer = remote.remoteAnswer(number, &buffer, REMOTE_ANSWER_MS) orelse {
        jim.Jim_SetResultFormatted(interp, "%s: no answer from the remote calculator", cmdName);
        return JIM_ERR;
    };
    if (std.mem.eql(u8, answer, "ERR undefined variable")) { // As the name lookup of this side words it
        jim.Jim_SetResultFormatted(interp, "undefined variable: '%s'", shownName);
        return JIM_ERR;
    }
    if (std.mem.startsWith(u8, answer, "ERR")) {
        jim.Jim_SetResultFormatted(interp, "%s: the remote calculator answers %s", cmdName, answer.ptr);
        return JIM_ERR;
    }
    return JIM_OK;
}

/// A register or a parameter as a request takes it.
const RequestWord = [140]u8;

/// Internal names a request carries: the script's name is under half this long,
/// since a UTF-8 text can double in the internal encoding.
const REQUEST_NAME_LEN = 64;

/// The register of a request to the remote calculator, from a register argument
/// as reg and the catalog functions take it: the number of a numbered or lettered
/// register, as both sides number them alike, or '@' and the name of a named
/// variable in hexadecimal digits, '&' when op creates the variable that is not
/// there. The remote calculator searches its list of variables for the name.
fn remoteRegisterWord(interp: *Interp, op: i16, argPointer: [*:0]const u8, word: *RequestWord) ?[:0]u8 {
    const arg = std.mem.span(argPointer);
    const solverVariableOperand = op >= 0 and op < LAST_ITEM and
        (indexOfItems[@intCast(op)].param == TM_SOLVE or op == ITM_INTEGRAL or op == ITM_INTEGRAL_YX);

    if (isDigitsOnly(arg) or (!solverVariableOperand and arg.len == 1 and std.ascii.isAlphabetic(arg[0]))) {
        var param: u16 = 0;
        if (dslParseRegisterArg(interp, op, argPointer, &param) != JIM_OK) {
            return null;
        }
        return printTruncated(word, "{d}", .{param});
    }
    if (arg.len == 0 or arg.len >= REQUEST_NAME_LEN / 2) {
        jim.Jim_SetResultFormatted(interp, "invalid variable name: '%s'", argPointer);
        return null;
    }
    var internalName: [REQUEST_NAME_LEN]u8 = undefined;
    utf8ToString(argPointer, &internalName);
    return printTruncated(word, "{c}{x}", .{
        @as(u8, if (isFunctionAllowingNewVariable(@bitCast(op))) '&' else '@'),
        std.mem.sliceTo(&internalName, 0),
    });
}

/// The parameter of a catalog function for the request X: a register as
/// remoteRegisterWord() gives it, '#' and a label name, =0 or =1 for the constant
/// of a comparison, or the number of the other parameters, which mean the same on
/// both sides.
fn remoteParamWord(interp: *Interp, index: i16, argPointer: [*:0]const u8, word: *RequestWord) ?[:0]u8 {
    const arg = std.mem.span(argPointer);

    switch (indexOfItems[@intCast(index)].status & PTP_STATUS) {
        PTP_COMPARE => {
            if (std.mem.eql(u8, arg, "0") or std.mem.eql(u8, arg, "1")) {
                return printTruncated(word, "={s}", .{arg});
            }
            return remoteRegisterWord(interp, index, argPointer, word);
        },
        PTP_REGISTER => return remoteRegisterWord(interp, index, argPointer, word),
        PTP_LABEL, PTP_DECLARE_LABEL => if (!isDigitsOnly(arg)) { // A numbered label: the number is the parameter on both sides
            if (arg.len >= REQUEST_NAME_LEN / 2) {
                jim.Jim_SetResultFormatted(interp, "label name too long: '%s'", argPointer);
                return null;
            }
            var internalName: [REQUEST_NAME_LEN]u8 = undefined;
            utf8ToString(argPointer, &internalName);
            return printTruncated(word, "#{x}", .{std.mem.sliceTo(&internalName, 0)});
        },
        else => {},
    }
    var param: u16 = 0;
    if (dslParseParam(interp, index, argPointer, &param) != JIM_OK) {
        return null;
    }
    return printTruncated(word, "{d}", .{param});
}

/// The file commands with --remote: the file name, when there is one, goes to the
/// remote calculator with the request I, and the item then runs there, so the file
/// is read or written on the flash disk of the calculator, in the folder its file
/// chooser would show. No item runs nothing: iofile leaves the name for the next
/// file function.
fn remoteFileItem(interp: *Interp, cmdName: [*:0]const u8, fileName: ?[*:0]const u8, item: ?i16, param: []const u8) c_int {
    if (fileName) |name| {
        var internalName: [REQUEST_NAME_LEN]u8 = undefined;
        var request: [2 * REQUEST_NAME_LEN + 4]u8 = undefined;
        var buffer: [64]u8 = undefined;
        const fits = std.mem.len(name) < internalName.len;
        if (fits) {
            utf8ToString(name, &internalName);
        }
        if (!fits or std.mem.sliceTo(&internalName, 0).len > T47_FILE_NAME_BYTES) {
            jim.Jim_SetResultFormatted(interp, "%s: the file name '%s' is longer than the 48 bytes the remote calculator takes", cmdName, name);
            return JIM_ERR;
        }
        _ = remoteCall(interp, cmdName, printTruncated(&request, "I {x}", .{std.mem.sliceTo(&internalName, 0)}), &buffer, REMOTE_ANSWER_MS) orelse return JIM_ERR;
    }
    return remoteRunItem(interp, item orelse return JIM_OK, param, cmdName);
}

/// The file name a file command may have as its argument.
fn optionalArg(argc: c_int, argv: [*c]const [*c]Obj, i: usize) ?[*:0]const u8 {
    return if (argc > i) argString(argv, i) else null;
}

/// Takes the 240 screen rows the remote calculator sends after the answer of D or
/// H, and puts them in the screen of this side, row for row as lcd_line_addr()
/// gives them on both sides, so snap writes the screen of the calculator.
fn remoteScreenRows(interp: *Interp, cmdName: [*:0]const u8) c_int {
    var buffer: [256]u8 = undefined;

    for (0..SCREEN_HEIGHT) |row| {
        const line = remote.remoteBytesLine(&buffer, REMOTE_ANSWER_MS);
        if (line == null or line.?.len != 2 * (SCREEN_WIDTH / 8)) {
            jim.Jim_SetResultFormatted(interp, "%s: the remote screen did not come whole", cmdName);
            return JIM_ERR;
        }
        const bytes = lcd_line_addr(@intCast(row))[0 .. SCREEN_WIDTH / 8];
        for (bytes, 0..) |*byte, i| {
            byte.* = std.fmt.parseUnsigned(u8, line.?[2 * i ..][0..2], 16) catch 0;
        }
    }
    lcd_refresh();
    return JIM_OK;
}

/// Takes what the remote calculator sends after the answer of D, or of H with a
/// basename: the screen rows, then the stack from X to T, or to D with 8 levels,
/// each register after a line # and its count of lines. The stack and the stack
/// size go to this side, for basename.REGS.TSV.
fn remoteSnapData(interp: *Interp, eightLevels: bool, cmdName: [*:0]const u8) c_int {
    var buffer: [32]u8 = undefined;

    if (remoteScreenRows(interp, cmdName) != JIM_OK) {
        return JIM_ERR;
    }
    if (eightLevels) {
        setSystemFlag(FLAG_SSIZE8);
    } else {
        clearSystemFlag(FLAG_SSIZE8);
    }
    var regist = REGISTER_X;
    while (regist <= (if (eightLevels) REGISTER_D else REGISTER_T)) : (regist += 1) {
        const line = remote.remoteTypedLine(&buffer, REMOTE_ANSWER_MS) orelse "";
        const count = if (std.mem.cutPrefix(u8, line, "#")) |digits| leadingNumber(digits) else null;
        if (count == null or remoteReadValue(interp, count.?, cmdName) != JIM_OK) {
            jim.Jim_SetResultFormatted(interp, "%s: the remote stack did not come whole", cmdName);
            return JIM_ERR;
        }
        copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);
    }
    releaseTempRegister();
    return JIM_OK;
}

/// The value the remote calculator sent, as the result of reg and var.
fn setRemoteResult(interp: *Interp) void {
    setRegisterResult(interp, TEMP_REGISTER_1);
    releaseTempRegister();
}

// =====================================================================
// Helper functions not worth extracting to a separate module
// =====================================================================

/// The key a PUTK step leaves in the key buffer for the main loop. A script runs without the main loop and processes the key here.
fn dslProcessKeyBuffer() void {
    if (!emptyKeyBuffer()) {
        configureKeyTimers();
        keyDispatchNow();
    }
    fnTimerExec(TO_FN_EXEC); // the single press of a softkey waits for a second one; it runs now
}

/// What the main loop does after a key: a calculator that OFF switched off, or that left for the system, saves its state, as the simulator does when it
/// closes, and the screen is pushed.
fn dslEndOfCommand() void {
    dslProcessKeyBuffer();
    if ((STAT_PGM_END & calc_state) != 0 or backToDMCP) {
        calc_state &= ~STAT_PGM_END;
        backToDMCP = false;
        saveCalc();
    }
    lcd_refresh();
}

/// Resolve script-provided program filename in the same spirit as UI READP:
/// if a relative path does not exist as-is, also try PROGRAMS/<name>.
fn setReadpFilenameOverride(filename: [*:0]const u8) void {
    if (g_file_test(filename, G_FILE_TEST_EXISTS) != 0) {
        copyTruncated(&_ioFileNameOverride, filename);
        return;
    }

    if (std.mem.indexOfScalar(u8, std.mem.span(filename), '/') == null) {
        var fallback: [C47_PATH_MAX]u8 = undefined;
        const fallbackText = printTruncated(&fallback, "{s}/{s}", .{ PROGRAMS_DIR, std.mem.span(filename) });
        if (g_file_test(fallbackText.ptr, G_FILE_TEST_EXISTS) != 0) {
            copyTruncated(&_ioFileNameOverride, fallbackText.ptr);
            return;
        }
    }

    // Let fnLoadProgram report the open/read failure with the original value.
    copyTruncated(&_ioFileNameOverride, filename);
}

/// True when the catalog item expects a script-supplied argument (TAM in UI).
fn itemNeedsScriptArgs(index: i16) bool_t {
    const p = indexOfItems[@intCast(index)].param;
    return TM_VALUE <= p and p <= TM_CMP;
}

/// Number of Tcl string args required after the command name, or -1 if unsupported.
fn expectedScriptArgCount(index: i16) c_int {
    return switch (indexOfItems[@intCast(index)].status & PTP_STATUS) {
        PTP_NONE => 0,
        PTP_REGISTER, PTP_LABEL, PTP_DECLARE_LABEL, PTP_FLAG, PTP_COMPARE, PTP_NUMBER_8, PTP_NUMBER_16, PTP_NUMBER_8_16, PTP_SKIP_BACK, PTP_SHUFFLE, PTP_MENU => 1,
        else => -1,
    };
}

/// Headless DSL has no GUI refresh loop, so a command that queued a plot
/// (GRAPHMODE) would only render during snap's own redraw.  Render it now.
fn dslRenderPendingPlot() void {
    if (graphMode()) {
        screenUpdatingMode = SCRUPD_AUTO;
        refreshScreen(211); //dsl.c owns trace id range 210..219
    }
}

/// Jim's result as the text a C string buffer holds: up to its first NUL.
fn setResultText(interp: *Interp, buffer: []const u8) void {
    const len = std.mem.indexOfScalar(u8, buffer, 0) orelse buffer.len;
    jim.Jim_SetResult(interp, jim.Jim_NewStringObj(interp, buffer.ptr, @intCast(len)));
}

/// Run one catalog function, with optional script args parsed per
/// items.c metadata.  The item index is validated, and the function
/// is called with the parsed parameter.
fn runCatalogItem(interp: *Interp, index: i16, argArgc: c_int, argArgv: [*c]const [*c]Obj, cmdName: [*:0]const u8) c_int {
    if (index < 0 or index >= LAST_ITEM) {
        var ix: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "%s: invalid catalog index %s", cmdName, dslNum(&ix, index));
        return JIM_ERR;
    }

    if (index == ITM_DELITM) {
        jim.Jim_SetResultFormatted(interp, "%s: DELITM not supported in scripts yet", cmdName);
        return JIM_ERR;
    }

    const item = indexOfItems[@intCast(index)];
    const needsArgs = itemNeedsScriptArgs(index);
    const expected: c_int = if (needsArgs) expectedScriptArgCount(index) else 0;

    if (needsArgs and expected < 0) {
        jim.Jim_SetResultFormatted(interp, "%s: '%s' not scriptable", cmdName, @as([*]const u8, &item.itemCatalogName));
        return JIM_ERR;
    }

    if (!needsArgs) {
        if (argArgc != 0) {
            var got: [DSL_NUM_LEN]u8 = undefined;
            jim.Jim_SetResultFormatted(interp, "%s: wrong # args: expected 0, got %s", cmdName, dslNum(&got, argArgc));
            return JIM_ERR;
        }
        if (!hwtest.active) {
            _ = printf("Calling argless catalog function %s, index %d\n", @as([*]const u8, &item.itemCatalogName), @as(c_int, index));
            _ = fflush(c_stdio.out());
        }
        if (remoteActive()) {
            return remoteRunItem(interp, index, "-", cmdName);
        }
        reallyRunFunction(index, item.param);
        dslRenderPendingPlot();
        dslEndOfCommand();
        return JIM_OK;
    }

    if (argArgc != expected) {
        var exp: [DSL_NUM_LEN]u8 = undefined;
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "%s: wrong # args: expected %s, got %s", cmdName, dslNum(&exp, expected), dslNum(&got, argArgc));
        return JIM_ERR;
    }

    var param: u16 = 0;
    const argstr = argString(argArgv, 0);
    if (remoteActive()) { // A label and a named variable go by name: the remote calculator searches its labels and variables
        var wordBuffer: RequestWord = undefined;
        const word = remoteParamWord(interp, index, argstr, &wordBuffer) orelse return JIM_ERR;
        if (!hwtest.active) {
            _ = printf("Calling catalog function %s(%s), index %d\n", @as([*]const u8, &item.itemCatalogName), argstr, @as(c_int, index));
            _ = fflush(c_stdio.out());
        }
        remoteShownName = argstr;
        defer remoteShownName = null;
        return remoteRunItem(interp, index, word, cmdName);
    }
    if (dslParseParam(interp, index, argstr, &param) != JIM_OK) {
        return JIM_ERR;
    }
    if (!hwtest.active) {
        _ = printf("Calling catalog function %s(%s), index %d\n", @as([*]const u8, &item.itemCatalogName), argstr, @as(c_int, index));
        _ = fflush(c_stdio.out());
    }
    reallyRunFunction(index, param);
    dslRenderPendingPlot();
    dslEndOfCommand();
    return JIM_OK;
}

/// cmdCatalogFn index - Calls a built-in catalog function by its item index.
/// This binds CAT FCNS to Tcl commands.
fn cmdCatalogFn(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    const index = catalogSlotIndex(jim.Jim_CmdPrivData(interp));
    const cmdName: [*:0]const u8 = if (argv[0] != null) argString(argv, 0) else "command";
    return runCatalogItem(interp, @intCast(index), argc - 1, argv + 1, cmdName);
}

/// Register a catalog function directly if its name happens to be a
/// valid Tcl identifier.
fn registerCatFn(interp: *Interp, name: [*c]const u8, idx: ?*anyopaque, cmdName: *[64]u8, skipUtf8Identity: bool_t) bool_t {
    if (name[0] == 0) {
        return false;
    }
    stringToUtf8(name, cmdName);
    const nameText = std.mem.sliceTo(name, 0);
    const cmdText = std.mem.sliceTo(cmdName, 0);
    if (skipUtf8Identity and std.mem.eql(u8, nameText, cmdText)) {
        return false; // already registered it under the primary name
    }
    if (compareString(name, name, CMP_NAME) != 0) {
        return false; // not a "name"
    }
    const exprCommands = [_][]const u8{ "+", "-", "*", "/", "%", "IF", "WHILE", "FOR" };
    for (exprCommands) |command| {
        if (std.mem.eql(u8, cmdText, command)) {
            return false; // do not shadow Jim expr arithmetic or control commands (lowercasing happens below); xeq IF etc. still reaches the STRUCT ops
        }
    }
    for (cmdText) |c| {
        if (c == '$' or c == ';' or c == '"' or c == '\\' or c == '[' or c == ']' or c == '{' or c == '}' or c == '(' or c == ')') {
            return false; // refuse commands likely to cause Jim parsing errors
        }
    }
    for (cmdText) |*c| {
        if (c.* < 0x80) {
            c.* = std.ascii.toLower(c.*);
        }
    }
    _ = jim.Jim_CreateCommand(interp, cmdName, &cmdCatalogFn, idx, null);
    return true;
}

/// Look up a catalog function by name and run it.  Core of catfn and
/// the by-name fallback in xeq.
fn runCatalogFunctionByName(interp: *Interp, fnName: [*:0]const u8, argArgc: c_int, argArgv: [*c]const [*c]Obj, cmdName: [*:0]const u8) c_int {
    var internalName: [64]u8 = undefined;
    const max = internalName.len / 2;

    if (std.mem.len(fnName) >= max) {
        var mx: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "%s: '%s' exceeds max length %s", cmdName, fnName, dslNum(&mx, max));
        return JIM_ERR;
    }
    utf8ToString(fnName, &internalName);
    for (0..@intCast(LAST_ITEM)) |i| {
        const item = indexOfItems[i];
        const catName: [*]const u8 = &item.itemCatalogName;
        // Match strictness: CMP_NAME strict (exact spelling & space), CMP_COMMAND relax (exact spelling, any space), CMP_CLEANED_STRING_ONLY loose (rank1 equiv., beware not tested)
        const itemCategory = item.status & CAT_STATUS;
        if ((itemCategory == CAT_FNCT or (itemCategory == CAT_RVAR and (item.status & PTP_STATUS) == PTP_NONE)) and compareString(&internalName, catName, CMP_COMMAND) == 0) { // a reserved variable that is a program step, the TVM variables, answers to its name too
            return if (runCatalogItem(interp, @intCast(i), argArgc, argArgv, cmdName) == JIM_OK) CATFN_OK else CATFN_ERROR;
        }
    }
    return CATFN_NOT_FOUND;
}

// =====================================================================
// DSL command implementations
// =====================================================================

/// strtol over text that holds digits alone: the value, or LONG_MAX when it
/// does not fit in the platform's long.
fn digitsToLong(text: []const u8) i64 {
    const long_max: i64 = std.math.maxInt(c_long);
    var value: i64 = 0;
    for (text) |c| {
        value = std.math.mul(i64, value, 10) catch return long_max;
        value = std.math.add(i64, value, c - '0') catch return long_max;
        if (value > long_max) return long_max;
    }
    return value;
}

fn isDigitsOnly(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

// flag <name> - Get flag state (1 or 0)
// flag <name> <value> - Set flag (1=set, 0=clear), return new state
fn flagCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "flag: missing flag argument", -1);
        return JIM_ERR;
    }

    const flagArg = argString(argv, 1);
    var param: u16 = 0;

    if (dslParseFlagArg(interp, flagArg, &param) != JIM_OK) {
        return JIM_ERR;
    }
    const flagNum: i32 = param;

    if (remoteActive()) {
        var request: [32]u8 = undefined;
        var buffer: [64]u8 = undefined;
        if (argc != 2 and argc != 3) {
            jim.Jim_SetResultString(interp, "flag: wrong # args: expected 1 or 2", -1);
            return JIM_ERR;
        }
        const setting: []const u8 = if (optionalArg(argc, argv, 2)) |text| std.mem.span(text) else "";
        const answer = remoteCall(interp, "flag", printTruncated(&request, "F {d} {s}", .{ flagNum, setting }), &buffer, REMOTE_ANSWER_MS) orelse return JIM_ERR;
        jim.Jim_SetResultString(interp, answer[@min(answer.len, "OK ".len)..].ptr, -1);
        return JIM_OK;
    }

    if (argc == 2) {
        jim.Jim_SetResultString(interp, if (getSystemFlag(flagNum)) "1" else "0", -1);
        return JIM_OK;
    }

    if (argc != 3) {
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "flag: wrong # args: expected 1 or 2, got %s", dslNum(&got, argc - 1));
        return JIM_ERR;
    }

    const valueArg = argString(argv, 2);

    if (!isDigitsOnly(std.mem.span(valueArg))) {
        jim.Jim_SetResultFormatted(interp, "flag: expected numeric value, got '%s'", valueArg);
        return JIM_ERR;
    }

    const newValue = digitsToLong(std.mem.span(valueArg));

    if (newValue != 0 and newValue != 1) {
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "flag: value must be 0 or 1, got %s", dslNum(&got, newValue));
        return JIM_ERR;
    }

    if (newValue == 1) {
        setSystemFlag(param);
    } else {
        clearSystemFlag(param);
    }

    jim.Jim_SetResultString(interp, if (getSystemFlag(flagNum)) "1" else "0", -1);
    return JIM_OK;
}

/// The value of a register or a variable as text, the result of reg and var.
fn setRegisterResult(interp: *Interp, regist: calcRegister_t) void {
    var buffer: [UTF8_STRING_LENGTH]u8 = @splat(0);
    _ = convertRegisterToString(regist, &buffer, buffer.len);
    setResultText(interp, &buffer);
}

/// reg <name> <value> - Set register, return new value
fn regCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "reg: missing register argument", -1);
        return JIM_ERR;
    }

    const regArg = argString(argv, 1);
    var param: u16 = 0;

    if (remoteActive()) {
        var word: RequestWord = undefined;
        const remoteRegister = remoteRegisterWord(interp, ITM_RCL, regArg, &word) orelse return JIM_ERR;
        if (argc == 3) {
            if (parseValueToTempRegister(interp, argString(argv, 2)) != JIM_OK or remoteStore(interp, remoteRegister, regArg, "reg") != JIM_OK) {
                return JIM_ERR;
            }
        } else if (argc != 2) {
            jim.Jim_SetResultString(interp, "reg: wrong # args: expected 1 or 2", -1);
            return JIM_ERR;
        }
        if (remoteRecall(interp, remoteRegister, regArg, "reg") != JIM_OK) {
            return JIM_ERR;
        }
        setRemoteResult(interp);
        return JIM_OK;
    }

    if (dslParseRegisterArg(interp, ITM_RCL, regArg, &param) != JIM_OK) {
        return JIM_ERR;
    }
    const regist: calcRegister_t = @bitCast(param);

    if (!regInRange(param)) {
        jim.Jim_SetResultFormatted(interp, "invalid register: '%s'", regArg);
        return JIM_ERR;
    }

    if (argc == 2) {
        setRegisterResult(interp, regist);
        return JIM_OK;
    }

    if (argc != 3) {
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "reg: wrong # args: expected 1 or 2, got %s", dslNum(&got, argc - 1));
        return JIM_ERR;
    }

    const valueArg = argString(argv, 2);

    // Parse value string into temporary register
    if (parseValueToTempRegister(interp, valueArg) != JIM_OK) {
        return JIM_ERR;
    }

    // Copy from temp to target register
    copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);

    setRegisterResult(interp, regist);
    return JIM_OK;
}

/// var <name> - Get variable contents
/// var <name> <value> - Set variable, return new value
fn varCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "var: missing variable argument", -1);
        return JIM_ERR;
    }

    const varArg = argString(argv, 1);
    var param: u16 = 0;

    if (remoteActive()) { // As INPUT, the remote calculator creates the variable that is not there
        var word: RequestWord = undefined;
        if (argc != 2 and argc != 3) {
            var got: [DSL_NUM_LEN]u8 = undefined;
            jim.Jim_SetResultFormatted(interp, "var: wrong # args: expected 1 or 2, got %s", dslNum(&got, argc - 1));
            return JIM_ERR;
        }
        const remoteRegister = remoteRegisterWord(interp, ITM_INPUT, varArg, &word) orelse return JIM_ERR;
        if (argc == 3 and (parseValueToTempRegister(interp, argString(argv, 2)) != JIM_OK or remoteStore(interp, remoteRegister, varArg, "var") != JIM_OK)) {
            return JIM_ERR;
        }
        if (remoteRecall(interp, remoteRegister, varArg, "var") != JIM_OK) {
            return JIM_ERR;
        }
        setRemoteResult(interp);
        return JIM_OK;
    }

    if (dslParseRegisterArg(interp, ITM_INPUT, varArg, &param) != JIM_OK) {
        return JIM_ERR;
    }
    const regist: calcRegister_t = @bitCast(param);

    if (!regInRange(param)) {
        jim.Jim_SetResultFormatted(interp, "invalid variable: '%s'", varArg);
        return JIM_ERR;
    }

    if (argc == 2) {
        setRegisterResult(interp, regist);
        return JIM_OK;
    }

    if (argc != 3) {
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "var: wrong # args: expected 1 or 2, got %s", dslNum(&got, argc - 1));
        return JIM_ERR;
    }

    const valueArg = argString(argv, 2);

    // Parse value string into temporary register
    if (parseValueToTempRegister(interp, valueArg) != JIM_OK) {
        return JIM_ERR;
    }

    // Copy from temp to target register
    copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);

    setRegisterResult(interp, regist);
    return JIM_OK;
}

/// catfn <name> - Calls a built-in catalog function by its name.
/// This is slow due to a linear lookup over a large table.  Prefer
/// the direct call by index by using the item name as a command,
/// when it is a legal Tcl identifier.
fn catfnCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "catfn: missing function name", -1);
        return JIM_ERR;
    }
    const fnName = argString(argv, 1);
    const found = runCatalogFunctionByName(interp, fnName, argc - 2, argv + 2, "catfn");
    if (found == CATFN_OK) {
        return JIM_OK;
    }
    if (found == CATFN_ERROR) {
        return JIM_ERR;
    }
    jim.Jim_SetResultFormatted(interp, "catfn: '%s' not in the function catalog", fnName);
    return JIM_ERR;
}

/// item <number> - Calls a built-in catalog function by its numeric item code.
/// Useful for items not registered in the catalog: bypasses name lookup entirely.
fn itemCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "item: missing item number", -1);
        return JIM_ERR;
    }
    var itemNr: c_longlong = 0;
    if (jim.Jim_GetWide(interp, argv[1], &itemNr) != JIM_OK) {
        jim.Jim_SetResultFormatted(interp, "item: '%#s' is not an integer", argv[1]);
        return JIM_ERR;
    }
    if (itemNr <= 0 or itemNr >= LAST_ITEM) {
        var nr: [DSL_NUM_LEN]u8 = undefined;
        var hi: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "item: item number %s out of range (1..%s)", dslNum(&nr, itemNr), dslNum(&hi, LAST_ITEM - 1));
        return JIM_ERR;
    }
    var effectiveArgc = argc - 2;
    var i: c_int = 2;
    while (i < argc) : (i += 1) {
        const s = jim.Jim_String(argv[@intCast(i)]);
        if (s != null and s[0] == '#') {
            effectiveArgc = i - 2;
            break;
        }
    }
    return runCatalogItem(interp, @intCast(itemNr), effectiveArgc, argv + 2, "item");
}

/// Copy a Jim string object into a null-terminated C buffer.
/// Jim list elements may not be NUL-terminated when Jim_String is used directly.
fn dslJimObjToCString(interp: *Interp, obj: [*c]Obj, buf: []u8, cmd: [*:0]const u8) c_int {
    var len: c_int = 0;
    const s = jim.Jim_GetString(obj, &len);

    if (len < 0 or @as(usize, @intCast(len)) >= buf.len) {
        var ln: [DSL_NUM_LEN]u8 = undefined;
        var mx: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "%s: string too long (%s bytes, max %s)", cmd, dslNum(&ln, len), dslNum(&mx, @intCast(buf.len - 1)));
        return JIM_ERR;
    }
    const n: usize = @intCast(len);
    @memcpy(buf[0..n], s[0..n]);
    buf[n] = 0;
    return JIM_OK;
}

/// Copy a UTF-8 script string into aimBuffer for assignGetName1().
fn dslSetAimBuffer(label: [*:0]const u8) void {
    var internalName: [AIM_BUFFER_LENGTH]u8 = undefined;

    utf8ToString(label, &internalName);
    internalName[AIM_BUFFER_LENGTH - 1] = 0;
    const len = std.mem.indexOfScalar(u8, &internalName, 0).?;
    _ = xcopy(aimBuffer, &internalName, @intCast(len));
    aimBuffer[len] = 0;
}

/// Leave assign mode the same way a successful softkey assign does.
fn dslFinishAssign() void {
    calcMode = previousCalcMode;
    shiftF = false;
    shiftG = false;
    catalog = CATALOG_NONE;
    screenUpdatingMode &= ~SCRUPD_MANUAL_MENU;
    screenUpdatingMode &= ~SCRUPD_MANUAL_STACK;
    refreshScreen(210); //dsl.c owns trace id range 210..219
    screenUpdatingMode &= ~SCRUPD_ONE_TIME_FLAGS;
}

/// Resolve a label into itemToBeAssigned via assignGetName1().
fn dslAsnResolveLabel(interp: *Interp, label: [*:0]const u8) c_int {
    var internalName: [AIM_BUFFER_LENGTH]u8 = undefined;

    utf8ToString(label, &internalName);
    internalName[AIM_BUFFER_LENGTH - 1] = 0;

    if (compareString(&internalName, "NULL", CMP_NAME) == 0) {
        itemToBeAssigned = ITM_NULL;
        dslAsnHaveItem = true;
        return JIM_OK;
    }

    dslSetAimBuffer(label);
    assignGetName1();

    if (itemToBeAssigned == ASSIGN_CLEAR) {
        jim.Jim_SetResultFormatted(interp, "asn: unknown assignable name '%s'", label);
        return JIM_ERR;
    }

    dslAsnHaveItem = true;
    return JIM_OK;
}

/// Parse a non-negative integer Tcl argument.
fn dslParseIntArg(interp: *Interp, cmdName: [*:0]const u8, arg: [*:0]const u8, minVal: i64, maxVal: i64, outVal: *i64) c_int {
    if (!isDigitsOnly(std.mem.span(arg))) {
        jim.Jim_SetResultFormatted(interp, "%s: expected integer, got '%s'", cmdName, arg);
        return JIM_ERR;
    }

    outVal.* = digitsToLong(std.mem.span(arg));
    if (outVal.* < minVal or outVal.* > maxVal) {
        var val: [DSL_NUM_LEN]u8 = undefined;
        var lo: [DSL_NUM_LEN]u8 = undefined;
        var hi: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "%s: value %s out of range [%s..%s]", cmdName, dslNum(&val, outVal.*), dslNum(&lo, minVal), dslNum(&hi, maxVal));
        return JIM_ERR;
    }

    return JIM_OK;
}

/// Assign itemToBeAssigned to a softmenu slot on the current menu.
fn dslAsnAssignSlot(interp: *Interp, fwRow: i64, col: i64, finish: bool_t) c_int {
    if (fwRow < 0 or fwRow > 2 or col < 1 or col > 6) {
        var rw: [DSL_NUM_LEN]u8 = undefined;
        var cl: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "asn: row must be 0..2 and column 1..6, got row %s col %s", dslNum(&rw, fwRow), dslNum(&cl, col));
        return JIM_ERR;
    }

    if (!dslAsnHaveItem) {
        jim.Jim_SetResultString(interp, "asn: nothing to assign (use 'asn resolve' first)", -1);
        return JIM_ERR;
    }

    const position: u16 = @intCast(fwRow * 6 + (col - 1));
    const menuId: i32 = currentMenu();

    switch (-menuId) {
        MNU_MyMenu => assignToMyMenu(position),
        MNU_MyAlpha => assignToMyAlpha(position),
        MNU_DYNAMIC => assignToUserMenu(position),
        MNU_HOME => {
            if (!setCurrentUserMenu(-MNU_DYNAMIC, "HOME")) {
                jim.Jim_SetResultString(interp, "asn: failed to open HOME menu", -1);
                return JIM_ERR;
            }
            assignToUserMenu(position);
        },
        MNU_PFN => {
            if (!setCurrentUserMenu(-MNU_DYNAMIC, "P.FN")) {
                jim.Jim_SetResultString(interp, "asn: failed to open P.FN menu", -1);
                return JIM_ERR;
            }
            assignToUserMenu(position);
        },
        else => {
            jim.Jim_SetResultFormatted(interp, "asn: cannot assign to menu '%s'", @as([*]const u8, &indexOfItems[@intCast(-menuId)].itemCatalogName));
            return JIM_ERR;
        },
    }

    if (finish) {
        dslFinishAssign();
        dslAsnHaveItem = false;
    }

    return JIM_OK;
}

/// menu <name> - Open a softmenu by catalog name (MyMenu via fnBaseMenu).
fn menuCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    var internalName: [64]u8 = undefined;

    if (argc != 2) {
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "menu: wrong # args: expected 1, got %s", dslNum(&got, argc - 1));
        return JIM_ERR;
    }

    if (std.mem.len(argString(argv, 1)) >= internalName.len / 2) {
        jim.Jim_SetResultFormatted(interp, "menu: '%s' not found", argString(argv, 1));
        return JIM_ERR;
    }

    utf8ToString(argString(argv, 1), &internalName);
    internalName[internalName.len - 1] = 0;

    if (remoteActive()) { // The remote calculator looks the name up as below
        var request: [2 * internalName.len + 4]u8 = undefined;
        var buffer: [64]u8 = undefined;
        const answer = remoteCall(interp, "menu", printTruncated(&request, "M {x}", .{std.mem.sliceTo(&internalName, 0)}), &buffer, REMOTE_ANSWER_MS) orelse return JIM_ERR;
        if (!std.mem.eql(u8, answer, "OK")) {
            jim.Jim_SetResultFormatted(interp, "menu: '%s' not found", argString(argv, 1));
            return JIM_ERR;
        }
        return JIM_OK;
    }

    if (compareString(&internalName, "MyMenu", CMP_NAME) == 0 or compareString(&internalName, "MyM", CMP_NAME) == 0) {
        fnBaseMenu(0);
        return JIM_OK;
    }

    var i: usize = 0;
    while (softmenu[i].menuItem != 0) : (i += 1) {
        const menuItem = softmenu[i].menuItem;
        const menuIndex: usize = @intCast(-@as(i32, menuItem));
        const catName: [*]const u8 = &indexOfItems[menuIndex].itemCatalogName;
        const smName: [*]const u8 = &indexOfItems[menuIndex].itemSoftmenuName;

        if (compareString(&internalName, catName, CMP_NAME) == 0 or (smName[0] != 0 and compareString(&internalName, smName, CMP_NAME) == 0)) {
            showSoftmenu(menuItem);
            return JIM_OK;
        }
    }

    jim.Jim_SetResultFormatted(interp, "menu: '%s' not found", argString(argv, 1));
    return JIM_ERR;
}

/// asn - Assign-to-softkey operations (wraps fnAssign / assignGetName1).
fn asnCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (remoteActive()) {
        return remoteRefused(interp, "asn", "assign on the calculator with press and the keys of ASN");
    }
    if (argc == 1) {
        fnAssign(0);
        dslAsnHaveItem = false;
        return JIM_OK;
    }

    const sub = std.mem.span(argString(argv, 1));

    if (std.mem.eql(u8, sub, "resolve")) {
        var labelBuf: [AIM_BUFFER_LENGTH:0]u8 = undefined;

        if (argc != 3) {
            var got: [DSL_NUM_LEN]u8 = undefined;
            jim.Jim_SetResultFormatted(interp, "asn: wrong # args: expected 'asn resolve name', got %s args", dslNum(&got, argc - 1));
            return JIM_ERR;
        }
        if (dslJimObjToCString(interp, argv[2], &labelBuf, "asn") != JIM_OK) {
            return JIM_ERR;
        }
        return dslAsnResolveLabel(interp, &labelBuf);
    }

    if (std.mem.eql(u8, sub, "to")) {
        var fwRow: i64 = 0;
        var col: i64 = 0;

        if (argc != 4) {
            var got: [DSL_NUM_LEN]u8 = undefined;
            jim.Jim_SetResultFormatted(interp, "asn: wrong # args: expected 'asn to row col', got %s args", dslNum(&got, argc - 1));
            return JIM_ERR;
        }
        if (dslParseIntArg(interp, "asn", argString(argv, 2), 0, 2, &fwRow) != JIM_OK) {
            return JIM_ERR;
        }
        if (dslParseIntArg(interp, "asn", argString(argv, 3), 1, 6, &col) != JIM_OK) {
            return JIM_ERR;
        }
        return dslAsnAssignSlot(interp, fwRow, col, true);
    }

    if (argc == 3 or argc == 4) {
        var fwRow: i64 = 0;
        var col: i64 = 0;

        if (dslParseIntArg(interp, "asn", argString(argv, 1), 0, 2, &fwRow) != JIM_OK) {
            return JIM_ERR;
        }
        if (dslParseIntArg(interp, "asn", argString(argv, 2), 1, 6, &col) != JIM_OK) {
            return JIM_ERR;
        }
        if (argc == 3) {
            return JIM_OK;
        }

        var labelBuf: [AIM_BUFFER_LENGTH:0]u8 = undefined;

        if (dslJimObjToCString(interp, argv[3], &labelBuf, "asn") != JIM_OK) {
            return JIM_ERR;
        }
        if (labelBuf[0] == 0) {
            return JIM_OK;
        }

        if (dslAsnResolveLabel(interp, &labelBuf) != JIM_OK) {
            return JIM_ERR;
        }
        return dslAsnAssignSlot(interp, fwRow, col, true);
    }

    jim.Jim_SetResultString(interp, "asn: usage: asn | asn resolve <name> | asn to <row> <col> | asn <row> <col> [<label>]", -1);
    return JIM_ERR;
}

/// pemstate - The PEM cursor as "<step>" (0 while the cursor sits on the 0000 program header).
/// The display and the insertion point derive from the same globals, so a script can assert where
/// the next step lands without reading pixels.
fn pemstateCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    _ = argc;
    _ = argv;
    const interp: *Interp = interp_c;
    jim.Jim_SetResultInt(interp, if (pemCursorIsZerothStep) 0 else currentLocalStepNumber);
    return JIM_OK;
}

/// menus - The softmenu stack, top first, as the menus' catalogue names down to MyMenu: "CONV U.FCNS MyMenu". Element 0
/// is the current menu, so an assertion on what a prompt leaves behind uses the stack rather than a screen.
fn menusCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    _ = argc;
    _ = argv;
    const interp: *Interp = interp_c;
    var names: [SOFTMENU_STACK_SIZE * 24]u8 = undefined;
    var writer = std.Io.Writer.fixed(&names);
    for (&softmenuStack, 0..) |*entry, n| {
        const menuItem: i32 = softmenu[@intCast(entry.softmenuId)].menuItem;
        const name = std.mem.sliceTo(&indexOfItems[@intCast(-menuItem)].itemCatalogName, 0);
        writer.print("{s}{s}", .{ if (n > 0) " " else "", name }) catch unreachable; // a name is at most 15 bytes
        if (std.mem.eql(u8, name, "MyMenu")) {
            break;
        }
    }
    jim.Jim_SetResult(interp, jim.Jim_NewStringObj(interp, &names, @intCast(writer.end)));
    return JIM_OK;
}

/// sscanf(text, "%d-%d-%d"): a date's three numbers, or null.
fn parseDashedDate(text: []const u8) ?[3]u32 {
    var parts = std.mem.splitScalar(u8, text, '-');
    var date: [3]u32 = undefined;
    for (&date, 0..) |*number, i| {
        const part = parts.next() orelse return null;
        if (i < 2 and !isDigitsOnly(part)) return null;
        number.* = leadingNumber(part) orelse return null;
    }
    return date;
}

/// freezeclock <yyyy-mm-dd> - Fix the date the status bar renders, so a capture reproduces byte
/// for byte on any day. The time freezes with it, on the test suite's fixed 12:34.
fn freezeclockCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    const parsed: ?[3]u32 = if (optionalArg(argc, argv, 1)) |text| parseDashedDate(std.mem.span(text)) else null;
    if (parsed) |date| {
        const year, const month, const day = date;
        if (year >= 1900 and month >= 1 and month <= 12 and day >= 1 and day <= 31) {
            freezeTestClock(year, month, day);
            return JIM_OK;
        }
    }
    jim.Jim_SetResultString(interp, "freezeclock: takes yyyy-mm-dd", -1);
    return JIM_ERR;
}

const FileLines = std.mem.SplitIterator(u8, .scalar);

/// The next line of a text file without its end, or an empty line past the last.
fn nextFileLine(fileLines: *FileLines) []const u8 {
    return std.mem.trimEnd(u8, fileLines.next() orelse "", "\r");
}

const ProgramHeader = struct { version: u32, count: u32 };

/// The header of a .p47 file, or null when the text has none.
fn programFileHeader(fileLines: *FileLines) ?ProgramHeader {
    if (!std.mem.eql(u8, nextFileLine(fileLines), "PROGRAM_FILE_FORMAT")) return null;
    _ = nextFileLine(fileLines);
    if (!std.mem.eql(u8, nextFileLine(fileLines), "C47_program_file_version")) return null;
    const version = leadingNumber(nextFileLine(fileLines)) orelse return null;
    if (!std.mem.eql(u8, nextFileLine(fileLines), "PROGRAM")) return null;
    const count = leadingNumber(nextFileLine(fileLines)) orelse return null;
    return if (count == 0 or count > 65535) null else .{ .version = version, .count = count };
}

/// readp with --remote: sends the program of a .p47 file as S.SENDp sends one, the header and RECEIVE lines of up to 126 bytes, each one after the OK
/// of the line before, for the request G, which loads it with the checks of READP on the calculator.
fn remoteReadp(interp: *Interp, filename: [*:0]const u8) c_int {
    var contents: ?[*]u8 = null;
    var size: usize = 0;
    if (g_file_get_contents(filename, &contents, &size, null) == 0) {
        var path: [C47_PATH_MAX + 16]u8 = undefined;
        const fallback = printTruncated(&path, "{s}/{s}", .{ PROGRAMS_DIR, std.mem.span(filename) }); // The folder where READP of the simulator searches for it
        if (g_file_get_contents(fallback.ptr, &contents, &size, null) == 0) {
            jim.Jim_SetResultFormatted(interp, "readp: cannot open '%s'", filename);
            return JIM_ERR;
        }
    }
    defer g_free(contents);

    var fileLines = std.mem.splitScalar(u8, contents.?[0..size], '\n');
    const header = programFileHeader(&fileLines) orelse {
        jim.Jim_SetResultFormatted(interp, "readp: '%s' is not a C47 program file", filename);
        return JIM_ERR;
    };
    var program: [65535]u8 = undefined;
    const bytes = program[0..header.count];
    for (bytes) |*byte| {
        const value = leadingNumber(nextFileLine(&fileLines)) orelse 256;
        byte.* = std.math.cast(u8, value) orelse {
            jim.Jim_SetResultFormatted(interp, "readp: '%s' has fewer program bytes than its count", filename);
            return JIM_ERR;
        };
    }

    var line: [2 * SERCON_LINE_BYTES + 1]u8 = undefined;
    const number = remote.remoteSendRequest("G");
    remote.remoteSendBytesLine(printTruncated(&line, "#P{d} {d}", .{ header.count, header.version }));
    var sent: usize = 0;
    while (true) {
        if (!remoteTookLine()) {
            jim.Jim_SetResultString(interp, "readp: the remote calculator took no program line", -1);
            return JIM_ERR;
        }
        if (sent == bytes.len) {
            break;
        }
        const length = @min(bytes.len - sent, SERCON_LINE_BYTES);
        remote.remoteSendBytesLine(printTruncated(&line, "{x}", .{bytes[sent..][0..length]}));
        sent += length;
    }

    var buffer: [64]u8 = undefined;
    const answer = remote.remoteAnswer(number, &buffer, REMOTE_ANSWER_MS) orelse {
        jim.Jim_SetResultString(interp, "readp: no answer from the remote calculator", -1);
        return JIM_ERR;
    };
    var code = [1]u32{0};
    if (answerNumbers(answer, &code) != 1 or code[0] != ERROR_NONE) {
        const detail: [*c]const u8 = if (code[0] != ERROR_NONE and code[0] < NUMBER_OF_ERROR_CODES) errorMessageOf(@intCast(code[0])) else answer.ptr;
        jim.Jim_SetResultFormatted(interp, "readp: the remote calculator did not load '%s': %s", filename, detail);
        return JIM_ERR;
    }
    _ = printf("Remote: %s loaded, %u bytes\n", filename, @as(c_uint, header.count));
    return JIM_OK;
}

/// readp <filename> - Load a program from file (like READP menu command)
fn readpCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "readp: missing filename", -1);
        return JIM_ERR;
    }

    const filename = argString(argv, 1);

    if (remoteActive()) {
        return remoteReadp(interp, filename);
    }

    lastErrorCode = ERROR_NONE;
    setReadpFilenameOverride(filename);
    fnLoadProgram(0);

    if (temporaryInformation != TI_PROGRAM_LOADED) {
        const detail: [*c]const u8 = if (lastErrorCode != ERROR_NONE)
            errorMessageOf(lastErrorCode)
        else
            "unknown error";
        jim.Jim_SetResultFormatted(interp, "readp: failed to load '%s': %s", filename, detail);
        return JIM_ERR;
    }

    return JIM_OK;
}

/// xportp <labelname> <filename> - Export a program to RTF (like the XPORTP menu command).
fn xportpCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc != 3) {
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "xportp: wrong # args: expected <label> <filename>, got %s", dslNum(&got, argc - 1));
        return JIM_ERR;
    }

    const labelName = argString(argv, 1);
    const filename = argString(argv, 2);
    var internalLabel: [64]u8 = undefined;
    const maxLabel = internalLabel.len / 2;

    if (std.mem.len(labelName) >= maxLabel) {
        var mx: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "xportp: '%s' exceeds max length %s", labelName, dslNum(&mx, maxLabel));
        return JIM_ERR;
    }
    utf8ToString(labelName, &internalLabel);
    if (remoteActive()) { // The remote calculator finds the global label and writes the file on its flash disk
        var word: RequestWord = undefined;
        remoteShownName = labelName;
        const result = remoteFileItem(interp, "xportp", filename, ITM_EXPORTP, printTruncated(&word, "#{x}", .{std.mem.sliceTo(&internalLabel, 0)}));
        remoteShownName = null;
        if (result != JIM_OK and std.mem.startsWith(u8, std.mem.span(jim.Jim_String(jim.Jim_GetResult(interp))), "label not found")) {
            jim.Jim_SetResultFormatted(interp, "xportp: '%s' not found as a global label", labelName); // As this side words it
        }
        return result;
    }
    const label = findNamedLabel(&internalLabel, GLOBAL_LABELS);
    if (label == INVALID_VARIABLE) {
        jim.Jim_SetResultFormatted(interp, "xportp: '%s' not found as a global label", labelName);
        return JIM_ERR;
    }

    copyTruncated(&_ioFileNameOverride, filename);

    lastErrorCode = ERROR_NONE;
    reallyRunFunction(ITM_EXPORTP, @bitCast(label));

    if (lastErrorCode != ERROR_NONE) {
        jim.Jim_SetResultFormatted(interp, "xportp: export of '%s' failed: %s", labelName, errorMessageOf(lastErrorCode));
        return JIM_ERR;
    }

    return JIM_OK;
}

/// The name xeq was given, which is no label, as a catalog function.
fn xeqCatalogFunction(interp: *Interp, name: [*:0]const u8, argc: c_int, argv: [*c]const [*c]Obj) c_int {
    const found = runCatalogFunctionByName(interp, name, argc - 2, argv + 2, "xeq");
    if (found == CATFN_OK) {
        return JIM_OK;
    }
    if (found != CATFN_ERROR) {
        jim.Jim_SetResultFormatted(interp, "xeq: '%s' not found as label or function", name);
    }
    return JIM_ERR;
}

/// xeq <labelname> - Execute a label, emulating the XEQ key action
fn xeqCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "xeq: missing label name", -1);
        return JIM_ERR;
    }
    const labelName = argString(argv, 1);
    var internalLabel: [64]u8 = undefined;
    const maxLabel = internalLabel.len / 2;

    // labelName is UTF-8 from Jim but findNamedLabel compares CMP_BINARY against internal-encoded labels, so non-ASCII never
    // matches (gamma 0xCE 0xB3 UTF-8 vs 0x83 0xB3 internal). Convert here as runCatalogFunctionByName does; not in findNamedLabel
    if (std.mem.len(labelName) >= maxLabel) {
        var mx: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "xeq: '%s' exceeds max length %s", labelName, dslNum(&mx, maxLabel));
        return JIM_ERR;
    }
    utf8ToString(labelName, &internalLabel);
    if (remoteActive()) {
        var request: [160]u8 = undefined;
        var buffer: [64]u8 = undefined;
        const answer = remoteCall(interp, "xeq", printTruncated(&request, "P {x}", .{std.mem.sliceTo(&internalLabel, 0)}), &buffer, REMOTE_PROGRAM_MS) orelse return JIM_ERR;
        if (!std.mem.eql(u8, answer, "NOLABEL")) {
            remoteReportError(answer);
            return JIM_OK;
        }
        return xeqCatalogFunction(interp, labelName, argc, argv);
    }
    const label = findNamedLabel(&internalLabel, STRING_LABEL_VARIABLE);

    if (label == INVALID_VARIABLE) {
        // Original UTF-8 labelName here, not internalLabel: runCatalogFunctionByName does its own utf8ToString.
        return xeqCatalogFunction(interp, labelName, argc, argv);
    }

    dynamicMenuItem = -1; // clear stale dynamic menu context
    reallyRunFunction(ITM_XEQ, @bitCast(label));
    dslRenderPendingPlot();
    dslEndOfCommand();
    return JIM_OK;
}

/// Helper for pressOne() to handle the common elements for each keypress.
fn injectScriptKey(interp: *Interp, keyCode: [*:0]const u8, keyval: u32) c_int {
    const injected = if (headlessMode) scriptInjectKeyHeadless(keyval) else scriptInjectGtkKey(keyval);
    if (injected == 0) {
        jim.Jim_SetResultFormatted(interp, "press: failed to inject key '%s'", keyCode);
        return JIM_ERR;
    }
    return JIM_OK;
}

var timersConfigured: bool_t = false;

/// The timer callbacks mainLoop() installs. A script runs without the main loop and leaves every callback pointer unset, and a key press starts and fires
/// timers.
fn configureKeyTimers() void {
    if (timersConfigured) {
        return;
    }
    fnTimerReset();
    fnTimerConfig(TO_FG_LONG, &refreshFn, TO_FG_LONG);
    fnTimerConfig(TO_CL_LONG, &refreshFn, TO_CL_LONG);
    fnTimerConfig(TO_FG_TIMR, &refreshFn, TO_FG_TIMR);
    fnTimerConfig(TO_FN_LONG, &refreshFn, TO_FN_LONG);
    fnTimerConfig(TO_FN_EXEC, &execFnTimeout, 0);
    fnTimerConfig(TO_3S_CTFF, &shiftCutoff, TO_3S_CTFF);
    fnTimerConfig(TO_CL_DROP, &fnTimerDummy1, TO_CL_DROP);
    fnTimerConfig(TO_AUTO_REPEAT, &execAutoRepeat, 0);
    fnTimerConfig(TO_TIMER_APP, &execTimerApp, 0);
    fnTimerConfig(TO_ASM_ACTIVE, &refreshFn, TO_ASM_ACTIVE);
    fnTimerConfig(TO_KB_ACTV, &fnTimerEndOfActivity, TO_KB_ACTV);
    timersConfigured = true;
}

/// A press of a calculator key and its release, each processed before the next comes, as a key pressed and let go on the calculator.
fn clickKey(data: [*:0]const u8) void {
    keyPushKey(data, true, 1);
    keyDispatchNow();
    keyPushKey(data, false, 1);
    keyDispatchNow();
}

/// @f and @g press the f and the g key of the layout. The C47 has one key for both, pressed once for f and twice for g.
fn pressShift(interp: *Interp, g: bool_t) c_int {
    const keys: *const [37]calcKey_t = if (getSystemFlag(FLAG_USER)) &kbd_usr else kbdStd();
    var fgKey: i32 = -1;
    var data: [12]u8 = undefined; // 10 digits + minus sign + trailing 0
    for (0..37) |i| {
        if (keys[i].primary == (if (g) ITM_SHIFTg else ITM_SHIFTf)) {
            clickKey(printTruncated(&data, "{d:0>2}", .{i}).ptr);
            return JIM_OK;
        }
        if (keys[i].primary == KEY_fg) {
            fgKey = @intCast(i);
        }
    }
    if (fgKey < 0) {
        jim.Jim_SetResultFormatted(interp, "press: the keyboard has no %s key", @as([*:0]const u8, if (g) "g" else "f"));
        return JIM_ERR;
    }
    const keyData = printTruncated(&data, "{d:0>2}", .{@as(u32, @intCast(fgKey))});
    clickKey(keyData.ptr);
    if (g) {
        clickKey(keyData.ptr);
    }
    return JIM_OK;
}

/// True for F1..F6, the softkeys a press and a hold take.
fn isSoftkey(key: []const u8) bool {
    return key.len == 2 and key[0] == 'F' and key[1] >= '1' and key[1] <= '6';
}

/// press with --remote: the key as the request K takes it. A character of the PC keyboard has no key of the calculator, except Enter and R/S.
fn remotePressOne(interp: *Interp, keyCode: [*:0]const u8) c_int {
    const code = std.mem.span(keyCode);
    const key: []const u8 = if (isSoftkey(code))
        code
    else if (std.mem.eql(u8, code, "@f") or std.mem.eql(u8, code, "@g"))
        code[1..]
    else if (std.mem.startsWith(u8, code, "@k ") and code.len == 5)
        code[3..]
    else if (std.ascii.eqlIgnoreCase(code, "ENTER"))
        "12"
    else if (std.ascii.eqlIgnoreCase(code, "R/S"))
        "35"
    else {
        jim.Jim_SetResultFormatted(interp, "press: '%s' with --remote: expected F1..F6, @f, @g, \"@k NN\" with NN 00..36, Enter or R/S", keyCode);
        return JIM_ERR;
    };
    var request: [32]u8 = undefined;
    var buffer: [64]u8 = undefined;
    const answer = remoteCall(interp, "press", printTruncated(&request, "K {s}", .{key}), &buffer, REMOTE_PROGRAM_MS) orelse return JIM_ERR;
    remoteReportError(answer);
    return JIM_OK;
}

/// pressOne <keycode> - Fake a Gtk keypress event for a single
/// calculator keyboard key.  At the moment, it only understands
/// events corresponding to ASCII characters, plus a symbolic "ENTER".
fn pressOne(interp: *Interp, keyCode: [*:0]const u8) c_int {
    if (remoteActive()) {
        return remotePressOne(interp, keyCode);
    }
    configureKeyTimers();
    const key = std.mem.span(keyCode);
    if (isSoftkey(key)) {
        clickKey(keyCode + 1);
        fnTimerExec(TO_FN_EXEC); // the single press waits for a second one; it runs now, as the next key makes it run
        return JIM_OK;
    }
    if (key.len >= 2 and key[0] == 'F' and key[1] >= '1' and key[1] <= '9') {
        // F7..F18 replay what execFnTimeout emits after the double-tap window: shifts already reset, the row folded into the key digit ('7'.. for f, '='.. for g).
        const n = leadingNumber(key[1..]) orelse 0;
        if (n >= 7 and n <= 18) {
            const charKey = [1:0]u8{@intCast('0' + n)};
            shiftF = false;
            shiftG = false;
            btnFnClicked(null, &charKey);
            return JIM_OK;
        }
    }
    if (std.mem.eql(u8, key, "@f") or std.mem.eql(u8, key, "@g")) {
        return pressShift(interp, key[1] == 'g');
    }
    if (std.mem.startsWith(u8, key, "@k ")) {
        const keyId = key[3..];
        if (keyId.len != 2 or keyId[0] < '0' or keyId[0] > '9' or keyId[1] < '0' or keyId[1] > '9') {
            jim.Jim_SetResultFormatted(interp, "press: invalid @k token '%s' (expected '@k NN')", keyCode);
            return JIM_ERR;
        }
        // kbd_std_*/kbd_usr hold 37 keys; see c47.h and the kbd_usr declaration in c47.c. No caller range-checks the index.
        const keyNumber = @as(u32, keyId[0] - '0') * 10 + (keyId[1] - '0');
        if (keyNumber >= 37) {
            jim.Jim_SetResultFormatted(interp, "press: '%s' is out of range (physical keys are 00..36)", keyCode);
            return JIM_ERR;
        }
        clickKey(keyCode + 3);
        return JIM_OK;
    }

    if (key.len == 1) {
        // Presume the ASCII value of the char == the GTK_KEY_* value
        const keyval: u32 = key[0];
        return injectScriptKey(interp, keyCode, keyval);
    } else if (std.ascii.eqlIgnoreCase(key, "ENTER")) {
        // The Gtk "Return" keypress event code is ugly; allow the user
        // to give this symbolic name instead.
        return injectScriptKey(interp, keyCode, GDK_KEY_Return);
    } else if (std.ascii.eqlIgnoreCase(key, "R/S")) {
        // to give this symbolic name instead.
        return injectScriptKey(interp, keyCode, GDK_KEY_backslash);
    }

    jim.Jim_SetResultFormatted(interp, "press: Invalid key code '%s' (expected F1..F6, F7..F18 for the deferred f/g rows, @f, @g, \"@k NN\" with NN 00..36, a single char, Enter or R/S)", keyCode);
    return JIM_ERR;
}

/// nim with --remote: the keys the number entry of nim gives, for the request N: the digits, '.', E, and C for CHS where that entry sends it.
fn remoteNim(interp: *Interp, start: []const u8) c_int {
    var keyBuffer: [MAX_LONG_INTEGER_SIZE_IN_BITS + 40]u8 = undefined;
    var keys: std.ArrayList(u8) = .initBuffer(&keyBuffer);
    var inExponent = false;
    var mantissaNeg = false;
    var exponentNegated = false;
    var signEmitted = false;
    for (start, 0..) |c, p| {
        if (keys.items.len >= keyBuffer.len - 4) break; // a pass adds up to two keys
        if (c >= '0' and c <= '9') {
            keys.appendAssumeCapacity(c);
        } else if (c == '.' or c == ',') {
            keys.appendAssumeCapacity('.');
        } else if (c == '-' and !inExponent and p == 0) {
            mantissaNeg = true;
        } else if (c == '-' and inExponent and (start[p - 1] == 'e' or start[p - 1] == 'E')) {
            exponentNegated = true;
        } else if (c == 'e' or c == 'E') {
            if (mantissaNeg and !signEmitted) {
                keys.appendAssumeCapacity('C');
                signEmitted = true;
            }
            inExponent = true;
            keys.appendAssumeCapacity('E');
        } else if (c != ' ') {
            var pos: [DSL_NUM_LEN]u8 = undefined;
            jim.Jim_SetResultFormatted(interp, "nim: invalid character at position %s", dslNum(&pos, @intCast(p)));
            return JIM_ERR;
        }
    }

    var request: [keyBuffer.len + 4]u8 = undefined;
    var buffer: [64]u8 = undefined;
    _ = remoteCall(interp, "nim", printTruncated(&request, "N {s}{s}{s}", .{
        keys.items,
        if (mantissaNeg and !signEmitted) "C" else "",
        if (exponentNegated) "C" else "",
    }), &buffer, REMOTE_ANSWER_MS) orelse return JIM_ERR;
    return JIM_OK;
}

/// nim <string> - Add a string to the NIM buffer
fn nimCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "nim: missing string argument", -1);
        return JIM_ERR;
    }
    const start = std.mem.span(argString(argv, 1));
    var digits: c_longlong = 0;
    for (start) |c| {
        if (c == 'e' or c == 'E') break;
        if (c >= '0' and c <= '9') {
            digits += 1;
        }
    }
    if (digits > MAX_LONG_INTEGER_DIGITS) { // mantissa digits, counted before any key reaches NIM
        var got: [DSL_NUM_LEN]u8 = undefined;
        var mx: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "nim: %s digits exceed max length %s", dslNum(&got, digits), dslNum(&mx, MAX_LONG_INTEGER_DIGITS));
        return JIM_ERR;
    }
    if (remoteActive()) {
        return remoteNim(interp, start);
    }
    if (temporaryInformation != TI_NO_INFO) { // incoming digits clear the temporary information as processKeyAction does for a digit key; displayNim then caps the entry
        if (showModeActive()) {
            closeShowMenu();
        }
        temporaryInformation = TI_NO_INFO;
        screenUpdatingMode = SCRUPD_AUTO;
        screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
    }
    if (calcMode == CM_GRAPH) { // incoming digits, change modes and go to the GRAPHS input page as the keyboard digit path does; addItemToNimBuffer opens NIM only from CM_NORMAL
        calcMode = CM_NORMAL;
        showSoftmenu(-MNU_GRAPHS);
        screenUpdatingMode &= SCRUPD_MANUAL_MENU;
        refreshScreen(212); //dsl.c owns trace id range 210..219
    }
    _ = printf("NIM: "); // NIM sequentially accepts numerals and - as typed. That means -4.5E-5 is to be entered as [4.5 - E5 -] and this is automated below
    var inExponent = false;
    var mantissaNeg = false;
    var exponentNeg = false;
    var signEmitted = false; // mantissa CHS already sent before E
    for (start, 0..) |c, p| {
        _ = printf("%c", @as(c_int, c));
        var item: i16 = undefined;
        if (c >= '0' and c <= '9') {
            item = ITM_0 + (c - '0');
        } else if (c == '.' or c == ',') {
            item = ITM_PERIOD;
        } else if (c == '-') {
            // Defer the sign: a leading '-' negates the mantissa, a '-' right after E negates the exponent. Either
            // way the CHS is applied after that component's digits, simulate key entry (you type 4 then CHS, not -4).
            if (!inExponent and p == 0) {
                mantissaNeg = true;
            } else if (inExponent and (start[p - 1] == 'e' or start[p - 1] == 'E')) {
                exponentNeg = true;
            } else {
                _ = printf("\n");
                _ = fflush(c_stdio.out());
                var pos: [DSL_NUM_LEN]u8 = undefined;
                jim.Jim_SetResultFormatted(interp, "nim: unexpected '-' at position %s", dslNum(&pos, @intCast(p)));
                return JIM_ERR;
            }
            continue;
        } else if (c == 'e' or c == 'E') {
            // Mantissa is complete: emit its deferred sign before the E.
            if (mantissaNeg and !signEmitted) {
                addItemToNimBuffer(ITM_CHS);
                refreshRegisterLine(REGISTER_X);
                signEmitted = true;
            }
            inExponent = true;
            item = ITM_EXPONENT;
        } else if (c == ' ') {
            //break;  // space terminates the number
            continue; // skip embedded spaces
        } else {
            _ = printf("\n");
            _ = fflush(c_stdio.out());
            const ch = [2:0]u8{ c, 0 }; // one character reaches the formatter as a string, not as %c
            jim.Jim_SetResultFormatted(interp, "nim: invalid character '%s' (expected 0-9, . , - e E or space)", &ch);
            return JIM_ERR;
        }
        addItemToNimBuffer(item);
        refreshRegisterLine(REGISTER_X);
    }
    // Emit any still-pending signs at end of number.
    if (mantissaNeg and !signEmitted) {
        addItemToNimBuffer(ITM_CHS); // no exponent: mantissa sign at end
        refreshRegisterLine(REGISTER_X);
    }
    if (exponentNeg) {
        addItemToNimBuffer(ITM_CHS); // exponent sign at end
        refreshRegisterLine(REGISTER_X);
    }

    _ = printf("\n");
    _ = fflush(c_stdio.out());
    closeNim();
    return JIM_OK;
}

/// press <keycode> - Press a keyboard key (like pressing the button)
fn pressCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "press: missing key code argument", -1);
        return JIM_ERR;
    }

    if (jim.Jim_IsList(argv[1]) != 0) {
        const listLen = jim.Jim_ListLength(interp, argv[1]);
        var i: c_int = 0;
        while (i < listLen) : (i += 1) {
            var elemObj: [*c]Obj = null;
            if (jim.Jim_ListIndex(interp, argv[1], i, &elemObj, JIM_NONE) != JIM_OK) {
                return JIM_ERR;
            }
            const keyCode = std.mem.span(jim.Jim_String(elemObj)).ptr;
            if (pressOne(interp, keyCode) != JIM_OK) {
                return JIM_ERR;
            }
        }
    } else {
        const keyCode = argString(argv, 1);
        if (pressOne(interp, keyCode) != JIM_OK) {
            return JIM_ERR;
        }
    }

    dslEndOfCommand();
    return JIM_OK;
}

/// hold with --remote: the remote calculator keeps the key down and runs its timers; with a basename it sends its screen while the key is down.
fn remoteHold(interp: *Interp, argc: c_int, argv: [*c]const [*c]Obj) c_int {
    const key: []const u8 = if (argc == 3 or argc == 4) std.mem.span(argString(argv, 1)) else "";
    const fnKey = isSoftkey(key);
    var ms: c_long = 0;

    if ((argc != 3 and argc != 4) or jim.Jim_GetLong(interp, argv[2], &ms) != JIM_OK or ms < 0 or ms > 60000 or
        (!fnKey and (!std.mem.startsWith(u8, key, "@k ") or key.len != 5)))
    {
        jim.Jim_SetResultString(interp, "hold: expected <F1..F6 or \"@k NN\"> <milliseconds up to 60000> [<basename>]", -1);
        return JIM_ERR;
    }
    const duration: u32 = @intCast(ms);
    var request: [48]u8 = undefined;
    var buffer: [64]u8 = undefined;
    const answer = remoteCall(interp, "hold", printTruncated(&request, "H {s} {d} {d}", .{
        if (fnKey) key else key[3..],
        duration,
        @intFromBool(argc == 4),
    }), &buffer, duration + REMOTE_ANSWER_MS) orelse return JIM_ERR;
    var numbers: [3]u32 = @splat(0); // the error, the screen rows that follow, and whether the stack has 8 levels
    if (answerNumbers(answer, &numbers) < 2) {
        jim.Jim_SetResultFormatted(interp, "hold: the remote calculator answers %s", answer.ptr);
        return JIM_ERR;
    }
    if (numbers[1] > 0 and argc == 4) {
        const snapArgv = [2][*c]Obj{ argv[0], argv[3] };
        if (remoteSnapData(interp, numbers[2] != 0, "hold") != JIM_OK or remoteSnap(interp, 2, &snapArgv, &fnSNAP, true) != JIM_OK) {
            return JIM_ERR;
        }
    }
    remoteReportError(printTruncated(&buffer, "OK {d}", .{numbers[0]}));
    return JIM_OK;
}

/// hold <keycode> <ms> [<basename>] - Hold a key down for <ms> milliseconds, then release it. Only "@k NN" and F1..F6 are held; the shifts and the ASCII
/// injections have no separate press and release. The main loop is what services the timers in a GUI run, so the wait below calls
/// refreshTimer() itself every 5 ms. This is what makes the long press ladder reachable headless.
/// A basename captures the screen while the key is still down, which is the only way to read the command preview a long press paints.
fn holdCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (remoteActive()) {
        return remoteHold(interp, argc, argv);
    }
    var ms: c_long = 0;

    configureKeyTimers();

    if (argc != 3 and argc != 4) {
        jim.Jim_SetResultString(interp, "hold: expected <keycode> <milliseconds> [<basename>]", -1);
        return JIM_ERR;
    }
    if (jim.Jim_GetLong(interp, argv[2], &ms) != JIM_OK) {
        return JIM_ERR;
    }

    const keyCode = argString(argv, 1);
    const key = std.mem.span(keyCode);
    const fnKey = isSoftkey(key);

    if (!fnKey and !std.mem.startsWith(u8, key, "@k ")) {
        jim.Jim_SetResultFormatted(interp, "hold: '%s' is not F1..F6 or \"@k NN\"", keyCode);
        return JIM_ERR;
    }

    const data = if (fnKey) keyCode + 1 else keyCode + 3;

    keyPushKey(data, true, 1);
    keyDispatchNow();

    var elapsed: c_long = 0;
    while (elapsed < ms) : (elapsed += 5) {
        g_usleep(5000);
        refreshTimer();
        if (@rem(elapsed, SCREEN_REFRESH_PERIOD) == 0) { // the main loop refreshes the screen each SCREEN_REFRESH_PERIOD, which is what expires the command preview
            refreshLcd();
            lcd_refresh();
        }
    }

    if (argc == 4) {
        const snapArgv = [2][*c]Obj{ argv[0], argv[3] };
        _ = snapAnyCmd(2, &snapArgv, &fnSNAP);
    }

    keyPushKey(data, false, 1);
    keyDispatchNow();
    if (fnKey) {
        fnTimerExec(TO_FN_EXEC); // a release below the first stage leaves the single press waiting for a second one; it runs now
    }

    dslEndOfCommand();
    return JIM_OK;
}

/// loadst [<filename>] - Load state from file
fn loadstCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (remoteActive()) {
        return remoteFileItem(interp, "loadst", optionalArg(argc, argv, 1), ITM_LOADST, "-");
    }
    if (argc > 1) {
        copyTruncated(&_ioFileNameOverride, argString(argv, 1));
    }

    fnLoad(LM_STATE_LOAD);
    return JIM_OK;
}

/// savest [<filename>] - Save state to file
fn savestCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (remoteActive()) {
        return remoteFileItem(interp, "savest", optionalArg(argc, argv, 1), ITM_SAVEST, "-");
    }
    if (argc > 1) {
        copyTruncated(&_ioFileNameOverride, argString(argv, 1));
    }

    fnSave(SM_STATE_SAVE);
    return JIM_OK;
}

/// iofile <filename> - Set the one-shot file name override and call nothing, so the next file function reached by
/// key press or by item takes that name instead of the chooser. The file commands below set it for themselves.
fn iofileCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc != 2) {
        jim.Jim_SetResultString(interp, "iofile: usage: iofile <filename>", -1);
        return JIM_ERR;
    }
    if (remoteActive()) { // The next file function of the remote calculator takes it, there
        return remoteFileItem(interp, "iofile", argString(argv, 1), null, "-");
    }

    copyTruncated(&_ioFileNameOverride, argString(argv, 1));
    return JIM_OK;
}

/// impreg [<filename>] - Import a data (.d47) register file, IMPORTr with a filename override so the
/// GTK file chooser is bypassed in headless runs. Mirrors loadst.
fn impregCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (remoteActive()) {
        return remoteFileItem(interp, "impreg", optionalArg(argc, argv, 1), ITM_IMPREGS, "-");
    }
    if (argc > 1) {
        copyTruncated(&_ioFileNameOverride, argString(argv, 1));
    }

    fnLoadRegisters(NOPARAM);
    return JIM_OK;
}

/// expreg <register> [<filename>] - Export one register to a data (.d47) file, EXPreg with a filename
/// override so the GTK file chooser is bypassed in headless runs. Mirrors savest; register as for reg.
fn expregCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "expreg: missing register argument", -1);
        return JIM_ERR;
    }
    if (remoteActive()) {
        var wordBuffer: RequestWord = undefined;
        const word = remoteRegisterWord(interp, ITM_EXPX, argString(argv, 1), &wordBuffer) orelse return JIM_ERR;
        return remoteFileItem(interp, "expreg", optionalArg(argc, argv, 2), ITM_EXPX, word);
    }

    var param: u16 = 0;
    if (dslParseRegisterArg(interp, ITM_STO, argString(argv, 1), &param) != JIM_OK) {
        return JIM_ERR;
    }

    if (argc > 2) {
        copyTruncated(&_ioFileNameOverride, argString(argv, 2));
    }

    fnSaveRegister(param);
    return JIM_OK;
}

/// expnrg <n> [<filename>] - Export registers R00..R(n-1) to a data (.d47) file, EXPnrg with a
/// filename override so the GTK file chooser is bypassed in headless runs. Mirrors expreg.
fn expnrgCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc < 2) {
        jim.Jim_SetResultString(interp, "expnrg: missing register count argument", -1);
        return JIM_ERR;
    }

    var n: c_long = 0;
    if (jim.Jim_GetLong(interp, argv[1], &n) != JIM_OK or n < 1 or n > LAST_SPARE_REGISTER + 1) {
        jim.Jim_SetResultFormatted(interp, "expnrg: invalid register count '%#s'", argv[1]);
        return JIM_ERR;
    }

    if (remoteActive()) {
        var number: [16]u8 = undefined;
        return remoteFileItem(interp, "expnrg", optionalArg(argc, argv, 2), ITM_EXPNREG, printTruncated(&number, "{d}", .{n}));
    }

    if (argc > 2) {
        copyTruncated(&_ioFileNameOverride, argString(argv, 2));
    }

    fnSaveNRegisters(@intCast(n));
    return JIM_OK;
}

/// tsvfnSet <basename> <kind> - Set the TSV file name override to basename.kind.TSV
fn tsvfnSet(baseName: []const u8, kind: []const u8) void {
    const name = printTruncated(&filename_csv, "{s}.{s}.TSV", .{ baseName, kind });
    preventFilenameTimeout();
    clearSystemFlag(FLAG_PRTACT);
    _ = printf("Overrode TSV file name to %s\n", name.ptr);
    _ = fflush(c_stdio.out());
}

/// tsvfnClear - Clear the TSV file name override
fn tsvfnClear() void {
    cancelFilename = true;
    filename_csv[0] = 0;
    mem__32 = 0;
    _ = printf("Cleared TSV file name override\n");
    _ = fflush(c_stdio.out());
}

/// snapAnyCmd - The body of snap, snapmenu and snapx.  The capture function decides which band of the screen is written, and the file names are the same for all three.
fn snapAnyCmd(argc: c_int, argv: [*c]const [*c]Obj, capture: *const fn (u16) callconv(.c) void) c_int {
    if (argc > 1) {
        const baseName = std.mem.span(argString(argv, 1));
        var bmpFileName: [C47_PATH_MAX]u8 = undefined;

        const bmp = printTruncated(&bmpFileName, "{s}.bmp", .{baseName});
        copyTruncated(&_ioFileNameOverride, bmp.ptr);

        tsvfnSet(baseName, "REGS");
    }

    capture(0);
    if (argc > 1) {
        tsvfnClear();
    }

    return JIM_OK;
}

/// snap, snapmenu and snapx with --remote: the screen and the stack of the remote calculator come to this side, unless they came already with
/// hold, and the capture writes them as it writes the screen of this side, without the refresh that would draw this side's screen over them.
fn remoteSnap(interp: *Interp, argc: c_int, argv: [*c]const [*c]Obj, capture: *const fn (u16) callconv(.c) void, screenTaken: bool) c_int {
    const cmdName = argString(argv, 0);

    if (!screenTaken) {
        var buffer: [64]u8 = undefined;
        var numbers: [2]u32 = @splat(0); // the screen rows that follow, and whether the stack has 8 levels
        const answer = remoteCall(interp, cmdName, "D", &buffer, REMOTE_ANSWER_MS) orelse return JIM_ERR;
        if (answerNumbers(answer, &numbers) != 2 or numbers[0] != SCREEN_HEIGHT or remoteSnapData(interp, numbers[1] != 0, cmdName) != JIM_OK) {
            jim.Jim_SetResultFormatted(interp, "%s: the remote screen did not come whole", cmdName);
            return JIM_ERR;
        }
    }
    const savedSkip = snapSkipRefresh;
    snapSkipRefresh = true;
    defer snapSkipRefresh = savedSkip;
    _ = snapAnyCmd(argc, argv, capture);
    return JIM_OK;
}

/// snap [<basename>] - Wrap SNAP, the whole screen.  With a name it produces basename.bmp and basename.REGS.TSV, and without one the dated file name is used instead.
fn snapCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    if (remoteActive()) {
        return remoteSnap(interp_c, argc, argv, &fnSNAP, false);
    }
    return snapAnyCmd(argc, argv, &fnSNAP);
}

/// snapmenu [<basename>] - Wrap SNAPMENU, the softkey menu band alone, which is the band --dumpMenus1 writes.  The output files are named exactly as snap names them.
fn snapmenuCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    if (remoteActive()) {
        return remoteSnap(interp_c, argc, argv, &fnSNAPMENU, false);
    }
    return snapAnyCmd(argc, argv, &fnSNAPMENU);
}

/// snapx [<basename>] - Wrap SNAPX, the band above the menu, which is the register X line in the big bold numericFont.  Output file names are exactly as snap writes them.
fn snapxCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    if (remoteActive()) {
        return remoteSnap(interp_c, argc, argv, &fnSNAPXNonBold, false);
    }
    return snapAnyCmd(argc, argv, &fnSNAPXNonBold);
}

/// prttext - Return the UTF-8 characters of the HP 82240 print-out. Graphic ESC columns are excluded.
/// prttext clear - Clear the print-out paper and text buffers.
fn prttextCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    if (argc == 1) {
        jim.Jim_SetResultString(interp, printerWindowGetText(), -1);
        return JIM_OK;
    }
    if (argc == 2 and std.mem.eql(u8, std.mem.span(argString(argv, 1)), "clear")) {
        printerWindowClear();
        jim.Jim_SetResultString(interp, "", -1);
        return JIM_OK;
    }
    jim.Jim_SetResultString(interp, "prttext: expected no args, or clear", -1);
    return JIM_ERR;
}

/// prtsnap [<basename>] - Write the HP 82240 paper roll as a 1-bit BMP. With a name it produces basename.bmp; without one a dated file name is used.
fn prtsnapCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    var bmpFileName: [C47_PATH_MAX]u8 = undefined;
    var name: [:0]u8 = undefined;

    if (argc > 2) {
        jim.Jim_SetResultString(interp, "prtsnap: expected [<basename>]", -1);
        return JIM_ERR;
    }
    if (argc == 2) {
        name = printTruncated(&bmpFileName, "{s}.bmp", .{std.mem.span(argString(argv, 1))});
    } else {
        // strftime(bmpFileName, sizeof(bmpFileName), "%Y%m%d-%H%M%S00-prt.bmp", localtime(now))
        const now = g_date_time_new_now_local();
        const stamp = g_date_time_format(now, "%Y%m%d-%H%M%S");
        name = printTruncated(&bmpFileName, "{s}00-prt.bmp", .{if (stamp) |text| std.mem.span(text) else ""});
        g_free(stamp);
        g_date_time_unref(now);
        for (0..100) |i| {
            if (name.len < 17) break;
            name[15] = @intCast('0' + i / 10);
            name[16] = @intCast('0' + i % 10);
            const existing = fopen(name.ptr, "rb");
            if (existing == null) {
                break;
            }
            _ = fclose(existing);
        }
    }

    if (!printerWindowWriteBmp(name.ptr)) {
        jim.Jim_SetResultFormatted(interp, "prtsnap: cannot write %s", name.ptr);
        return JIM_ERR;
    }
    jim.Jim_SetResultString(interp, name.ptr, -1);
    return JIM_OK;
}

/// disprealx with --remote: the remote calculator gives its X as displayed, in hexadecimal digits.
fn remoteDisprealx(interp: *Interp) c_int {
    var buffer: [4 + 2 * DISPLAY_VALUE_LEN]u8 = undefined;
    var text: [DISPLAY_VALUE_LEN - 1]u8 = undefined;
    var length: usize = 0;
    const answer = remoteCall(interp, "disprealx", "Q", &buffer, REMOTE_ANSWER_MS) orelse return JIM_ERR;
    const digits = std.mem.trimStart(u8, answer[@min(answer.len, "OK".len)..], " ");
    while (length < text.len and digits.len >= 2 * (length + 1)) : (length += 1) {
        text[length] = std.fmt.parseUnsigned(u8, digits[2 * length ..][0..2], 16) catch break;
    }
    jim.Jim_SetResult(interp, jim.Jim_NewStringObj(interp, &text, @intCast(length)));
    return JIM_OK;
}

/// disprealx - Return a real X as the display shows it, the rounded as-displayed text that displayValueX takes under the live format. A non-real X returns nothing.
fn disprealxCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    _ = argv;
    const interp: *Interp = interp_c;
    if (argc != 1) {
        var got: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "disprealx: wrong # args: expected 0, got %s", dslNum(&got, argc - 1));
        return JIM_ERR;
    }
    if (remoteActive()) {
        return remoteDisprealx(interp);
    }
    if (getRegisterDataType(REGISTER_X) != dtReal34) {
        jim.Jim_SetResultString(interp, "", -1); // only a real34 X fills displayValueX safely; other types return nothing
        return JIM_OK;
    }

    const savedTemporaryInformation = temporaryInformation;
    temporaryInformation = TI_NO_INFO; // a pending TI, such as the reset splash, would replace the X line
    updateDisplayValueX = true;
    displayValueX[0] = 0;
    refreshRegisterLine(REGISTER_X);
    updateDisplayValueX = false;
    temporaryInformation = savedTemporaryInformation;

    setResultText(interp, &displayValueX);
    return JIM_OK;
}

/// tsvfn [<path>] - Set the TSV output file name.  Affects virtual
/// printing, stats, graphs…  With no argument: clear the override.
fn tsvfnCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    if (remoteActive()) {
        return remoteRefused(interp_c, "tsvfn", "the calculator writes no TSV file; snap writes basename.REGS.TSV on this side");
    }
    if (argc > 1) {
        tsvfnSet(std.mem.span(argString(argv, 1)), "T47");
    } else {
        tsvfnClear();
    }
    return JIM_OK;
}

fn reportIfDslErrorAndEnd(interp: *Interp, ret: c_int) void {
    if (ret != JIM_OK) {
        const errorMsg: [*:0]const u8 = std.mem.span(jim.Jim_GetString(jim.Jim_GetResult(interp), null)).ptr;
        _ = fputs(errorMsg, c_stdio.err());
        _ = fputs("\n", c_stdio.err());
        _ = fflush(c_stdio.err());

        // Try to get and print stack trace
        const traceObj = jim.Jim_GetVariableStr(interp, "errorInfo", 0);
        if (traceObj != null) {
            const trace: [*:0]const u8 = std.mem.span(jim.Jim_GetString(traceObj, null)).ptr;
            _ = fputs(trace, c_stdio.err());
            _ = fputs("\n", c_stdio.err());
            _ = fflush(c_stdio.err());
        }
    } else {
        _ = printf("End of script.\n- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -\n");
        printRegisterToConsole(REGISTER_X, "Register X:", "\n");
        _ = fflush(c_stdio.out());
    }
}

// =====================================================================
// DSL Execution - Reads a line at a time from the script and passes it
// to Jim Tcl for evaluation.
// =====================================================================

pub export fn executeScript(scriptFile: [*:0]const u8) c_int {
    const interp = g_dsl_interpreter;
    const ret = if (std.mem.eql(u8, std.mem.span(scriptFile), "-"))
        jim.Jim_Eval(interp, "package require aio;" ++
            "eval [info source [stdin read] stdin 1]")
    else
        // Read from file
        jim.Jim_EvalFile(interp, scriptFile);

    reportIfDslErrorAndEnd(interp.?, ret);

    return ret;
}

pub export fn executeCommand(command: [*:0]const u8) c_int {
    const interp = g_dsl_interpreter;
    const ret = jim.Jim_Eval(interp, command);

    reportIfDslErrorAndEnd(interp.?, ret);

    return ret;
}

// =====================================================================
// DSL initialization
// =====================================================================

/// serve <seconds> - Answers the requests of t47 --remote for that long, as the simulator does from its serial console timer: S.CON and T47 must be set.
/// With it a t47 run takes the place of the calculator at the other end of --remote.
fn serveCmd(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    const interp: *Interp = interp_c;
    var seconds: i64 = 0;
    if (argc != 2) {
        jim.Jim_SetResultString(interp, "serve: expected the seconds to answer requests", -1);
        return JIM_ERR;
    }
    if (dslParseIntArg(interp, "serve", argString(argv, 1), 1, 86400, &seconds) != JIM_OK) {
        return JIM_ERR;
    }
    if (remoteActive()) {
        return remoteRefused(interp, "serve", "this side drives a calculator and serves none");
    }
    const end = g_get_monotonic_time() + seconds * std.time.us_per_s;
    while (g_get_monotonic_time() < end) {
        usbconPoll();
        serialConsoleRequestPoll();
        dslProcessKeyBuffer();
        g_usleep(1000);
    }
    return JIM_OK;
}

/// Opens the port of --remote, if one was given. A port that cannot be used ends
/// the program.
fn openRemotePort() void {
    const port = remote.remotePort orelse return;
    if (remoteActive()) return;

    var errorBuffer: [300]u8 = undefined;
    if (remote.remoteOpen(port, &errorBuffer)) |reason| {
        _ = printf("--remote: %s\n", reason.ptr);
        exit(1);
    }
    if (factoryReset) { // --reset with --remote: the remote calculator is reset too, and keeps S.CON and T47
        var buffer: [64]u8 = undefined;
        const answer = remote.remoteRequest("Z", &buffer, REMOTE_ANSWER_MS) orelse "";
        if (!std.mem.startsWith(u8, answer, "OK")) {
            _ = printf("--remote: the reset of %s did not answer OK\n", port);
            exit(1);
        }
    }
}

/// Writes one line of the --dslcommands table.
fn dumpLine(comptime format: []const u8, args: anytype) void {
    var line: [512]u8 = undefined;
    _ = fputs(printTruncated(&line, format, args).ptr, dslDumpFile);
}

pub export fn initDSL() void {
    scriptingActive = true;

    // unbuffered for the DSL session so all output is visible immediately.
    _ = setvbuf(c_stdio.out(), null, c_stdio.IONBF, 0);
    _ = setvbuf(c_stdio.err(), null, c_stdio.IONBF, 0);

    // Create Jim interpreter
    const created: ?*Interp = jim.Jim_CreateInterp();
    g_dsl_interpreter = created;
    const interp = created.?;

    // Register core Tcl commands
    jim.Jim_RegisterCoreCommands(interp);
    _ = jim.Jim_InitStaticExtensions(interp);

    // Register 🟧 CAT FCNS entries as global commands.
    var cmdName: [64]u8 = undefined;
    var added: usize = 0;
    var total: usize = 0;
    if (dumpDslCmds) {
        dslDumpFile = fopen(dslOpsFileName, "w");
        if (dslDumpFile != null) {
            dumpLine("C47/R47 ops registered as T47 commands\n", .{});
            dumpLine("\n", .{});
            dumpLine("{s}\t{s}\t{s}\t{s}\n", .{ "nnnn", "reg", "cat", "menu" });
            dumpLine("{s}\t{s}\t{s}\t{s}\n", .{ "----", "---", "---", "----" });
        }
    }
    for (0..@intCast(LAST_ITEM)) |i| {
        const item = indexOfItems[i];
        const itemCategory = item.status & CAT_STATUS;
        if (itemCategory == CAT_FNCT or (itemCategory == CAT_RVAR and (item.status & PTP_STATUS) == PTP_NONE)) { // a reserved variable that is a program step, the TVM variables, registers as a command alongside the functions
            total += 1;
            const idx: ?*anyopaque = &catalogSlots[i];
            var catName: [64]u8 = undefined;
            var smName: [64]u8 = undefined;
            stringToUtf8(&item.itemCatalogName, &catName);
            stringToUtf8(&item.itemSoftmenuName, &smName);
            // Pass the original internal names to registerCatFn; it converts to UTF-8 itself. The catName/smName UTF-8
            // copies above are only for the dump columns. Passing them in here would double-convert and corrupt glyphs.
            var reg = registerCatFn(interp, &item.itemCatalogName, idx, &cmdName, false);
            if (!reg) {
                reg = registerCatFn(interp, &item.itemSoftmenuName, idx, &cmdName, true);
            }
            if (reg) {
                added += 1;
                if (dslDumpFile != null) {
                    dumpLine("{d}\t{s}\t{s}\t{s}\n", .{ i, std.mem.sliceTo(&cmdName, 0), std.mem.sliceTo(&catName, 0), std.mem.sliceTo(&smName, 0) });
                }
            }
        }
    }
    if (dslDumpFile != null) {
        dumpLine("\nRegistered {d} of {d} possible catalog functions.\n", .{ added, total });
        _ = fclose(dslDumpFile);
        dslDumpFile = null;
        _ = printf("Registered commands written to %s.\n", dslOpsFileName);
        _ = fflush(c_stdio.out());
        exit(0);
    }
    _ = printf("Registered %zu of %zu possible catalog functions for T47.\n- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -\n", added, total);
    _ = fflush(c_stdio.out());

    // Register DSL commands afterward so that our commands having the
    // same name as catalog functions override them.
    _ = jim.Jim_CreateCommand(interp, "asn", &asnCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "catfn", &catfnCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "flag", &flagCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "hold", &holdCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "item", &itemCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "loadst", &loadstCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "menu", &menuCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "menus", &menusCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "nim", &nimCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "pemstate", &pemstateCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "freezeclock", &freezeclockCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "press", &pressCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "reg", &regCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "readp", &readpCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "savest", &savestCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "iofile", &iofileCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "impreg", &impregCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "expreg", &expregCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "expnrg", &expnrgCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "snap", &snapCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "snapmenu", &snapmenuCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "snapx", &snapxCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "prttext", &prttextCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "prtsnap", &prtsnapCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "disprealx", &disprealxCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "tsvfn", &tsvfnCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "var", &varCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "xeq", &xeqCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "xportp", &xportpCmd, null, null);
    _ = jim.Jim_CreateCommand(interp, "serve", &serveCmd, null, null);

    openRemotePort();
}

// =====================================================================
// DSL cleanup
// =====================================================================

pub export fn cleanupDSL() void {
    if (g_dsl_interpreter) |interp| {
        jim.Jim_FreeInterp(interp);
        g_dsl_interpreter = null;
    }
}
