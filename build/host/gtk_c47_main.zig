// SPDX-License-Identifier: GPL-3.0-only
// Zig port of src/c47-gtk/c47-gtk.c -- the GTK desktop simulator entry point
// (PC_BUILD). Owns the program globals that c47-gtk.c defined and the main()
// that parses CLI args, seeds the calc model, runs the UI startup (the Zig
// z47_startup_* helpers), restores the saved state, configures the foreground
// timers, and enters the GTK main loop. Retires build/host/gtk_c47_gtk_legacy.c.
const std = @import("std");
const builtin = @import("builtin");
const opts = @import("host_gtk_options");

// --- GTK key-image descriptor (typeDefinitions.h, PC_BUILD) ----------------
const calcKeyboard_t = extern struct {
    x: c_int,
    y: c_int,
    width: [4]c_int,
    height: [4]c_int,
    keyImage: [4]?*anyopaque,
};

// --- program globals (defined here; other units extern-declare them) -------
pub export var modelString: [50]u8 = @splat(0);
pub export var mockup: bool = false;
pub export var dumpMenus: u16 = 0;
pub export var dumpMenusAll: bool = false;
// Borrowed argv slot naming the menu-dump output folder; null selects
// fnMenuDump's built-in "menuDump" default.
pub export var menuDumpPath: ?[*:0]u8 = null;
pub export var writeExportAll: bool = false;
// --reset: start from factory defaults with backup.cfg deliberately not read.
pub export var factoryReset: bool = false;
// --catsequence: write CAT FCNS and CAT MENUS in catalog sequence, one TSV file
// each, and exit.
var catSequence: bool = false;
const catFcnsFileName: [*:0]const u8 = "cat-fcns.tsv";
const catMenusFileName: [*:0]const u8 = "cat-menus.tsv";
// --script and --exec: the T47 script file ("-" for stdin) and the inline
// commands. A build without the DSL refuses them.
var scriptFile: ?[*:0]const u8 = null;
var scriptCommand: ?[*:0]const u8 = null;
// --hwtest: the old-style testSuite file the DSL runs, or null for the default
// list of them.
var hwtestRun: bool = false;
var hwtestPath: ?[*:0]const u8 = null;
// --dslcommands: the DSL writes its command table and the run ends.
pub export var dumpDslCmds: bool = false;
// HAVE_T47_DSL: the build carries the T47 DSL.
const have_t47_dsl = opts.t47_dsl;
// dsl.h, the T47 DSL's entry points.
extern fn initDSL() void;
extern fn executeScript(scriptFile: [*:0]const u8) c_int;
extern fn cleanupDSL() void;
extern fn executeCommand(command: [*:0]const u8) c_int;
extern fn executeHwtest(path: ?[*:0]const u8) c_int;
extern var remotePort: ?[*:0]const u8; // remote.h: the port of --remote
extern const dslOpsFileName: [*:0]const u8;
// c47.c owns both; --testPgms and the export lane stage the sample programs,
// --testData fills R10..R38.
extern var loadTestPrograms: bool;
extern var loadTestData: bool;
pub export var config: u8 = 0;
pub export var enableFunctionKeysDisplay: bool = false;
pub export var calcLandscape: bool = false;
pub export var calcAutoLandscapePortrait: bool = true;
pub export var screen: ?*anyopaque = null;
pub export var frmCalc: ?*anyopaque = null;
pub export var screenStride: i16 = 0;
pub export var screenData: ?[*]u32 = null;
pub export var screenChange: bool = false;
pub export var calcKeyboard: [43]calcKeyboard_t = std.mem.zeroes([43]calcKeyboard_t);
pub export var currentBezel: c_int = 0;
pub export var resetKeys: bool = false;
pub export var calcModelNew: u8 = 255;

// --- calc-model constants (defines.h) --------------------------------------
const USER_C47: u8 = 46;
const USER_R47: u8 = 66;
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;
const USER_E47: u8 = 43;
const USER_N47: u8 = 51;
const USER_V47: u8 = 40;
const USER_D47: u8 = 47;
const USER_DM42: u8 = 45;

const CALCMODEL: u8 = opts.calcmodel;
const FLAG_USER: u16 = 0x8014;
const FLAG_AUTXEQ: u16 = 0x801f;
const NOPARAM: u16 = 9876;
const ITM_NOP: u16 = 1542;
const TI_SHOWNOTHING: u8 = 93;
const CONFIRMED: u16 = 9877;
const ITM_RS: i16 = 1725;
const ITM_RIBBON_R47: u16 = 2511;
const ITM_RIBBON_C47: u16 = 2509;
const PGM_RUNNING: u8 = 1;
const SCRUPD_AUTO: u8 = 0;

// --- external state (defined elsewhere) ------------------------------------
extern var calcModel: u8;
extern var c47MemInBlocks: usize;
extern var gmpMemInBytes: usize;
extern var programRunStop: u8;
extern var screenUpdatingMode: u8;

// --- external functions ----------------------------------------------------
const GSourceFunc = *const fn (?*anyopaque) callconv(.c) c_int;
const GThreadFunc = *const fn (?*anyopaque) callconv(.c) ?*anyopaque;
const G_SOURCE_REMOVE: c_int = 0;

extern fn z47_startup_init_ui(argc: *c_int, argv: *[*][*:0]u8) void;
extern fn z47_startup_enter_mainloop() void;
extern fn restoreCalc() void;
extern fn fnC47Show(fnShow_param: u16) void;
extern fn serialConsoleApply() void;
// The GTK timer of the tport owner that polls the serial console port.
const SERCON_TIMER_MS: c_uint = 20; // Period of serconTimer, in milliseconds
extern fn serconTimer(unusedData: ?*anyopaque) callconv(.c) c_int;
extern fn gdk_threads_add_timeout(interval: c_uint, function: *const fn (?*anyopaque) callconv(.c) c_int, data: ?*anyopaque) c_uint;
extern var temporaryInformation: u8;
extern fn fnRESET_MyM(param: u16) void;
extern fn fnKeysManagement(choice: u16) void;
extern fn fnRefreshState() void;
extern fn calcModeNormal() void;
extern fn clearSystemFlag(flag: u32) void;
extern fn getSystemFlag(flag: i32) bool;
extern fn fnClrMod(param: u16) void;
extern fn fnSetJM(param: u16) void;
extern fn fnSetRJ(param: u16) void;
extern fn fnSetHP35(param: u16) void;
extern fn fnReset(confirmation: u16) void;
extern fn fnSaveAllPrograms(param: u16) void;
extern fn mockupSB() void;
extern fn fnScreenDump(param: u16) void;
extern fn fnDumpMenus(param: u16, path: ?[*:0]const u8) void;
extern fn fnDumpMenusAll(param: u16, path: ?[*:0]const u8) void;
// c47.c global. The menu dumps run before the GTK main loop is entered, so they
// set it to keep the owners that pump or draw off a loop that does not exist.
extern var headlessMode: bool;
// c47.c global. Read by fnSNAP, which then captures the screen as it stands
// instead of forcing the repaint that would destroy a graphic screen.
extern var snapSkipRefresh: bool;
// c47.c global. Read by fnSNAP, which then keeps the f or g shift, and its glyph,
// in the capture instead of clearing it first.
extern var snapKeepShift: bool;
extern fn fnWriteCatSequence(fcnsPath: [*:0]const u8, menusPath: [*:0]const u8) void;
extern fn refreshScreen(source: u16) void;
extern fn installCoreHostHooks() void;
extern fn runFunction(func: i16) void;
extern fn mainLoop() void;
extern fn saveCalc() void;
extern fn keyFromGui(fromGui: bool) void;
extern fn guiStartCalcThread(threadMain: GThreadFunc, data: ?*anyopaque) void;
extern fn guiJoinCalcThread() void;
extern fn gtk_main_quit() void;
extern fn g_idle_add(function: GSourceFunc, data: ?*anyopaque) c_uint;
extern fn __gmp_set_memory_functions(
    alloc_fn: *const fn (usize) callconv(.c) ?*anyopaque,
    realloc_fn: *const fn (?*anyopaque, usize, usize) callconv(.c) ?*anyopaque,
    free_fn: *const fn (?*anyopaque, usize) callconv(.c) void,
) void;

// clearScreen is a screen.h macro -> lcd_fill_rect + forceSBupdate.
const LcdFillRectFn = *const fn (x: u32, y: u32, dx: u32, dy: u32, val: c_int) callconv(.c) void;
const c_lcd_fill_rect = @extern(LcdFillRectFn, .{ .name = "lcd_fill_rect" });
extern fn forceSBupdate() void;
const SCREEN_WIDTH: u32 = 400;
const LCD_SET_VALUE: c_int = 0;
fn clearScreen(cnt: u16) void {
    _ = cnt;
    c_lcd_fill_rect(0, 0, SCREEN_WIDTH, 240, LCD_SET_VALUE);
    forceSBupdate();
}
extern fn allocGmp(size: usize) callconv(.c) ?*anyopaque;
extern fn reallocGmp(ptr: ?*anyopaque, old_size: usize, new_size: usize) callconv(.c) ?*anyopaque;
extern fn freeGmp(ptr: ?*anyopaque, size: usize) callconv(.c) void;
extern fn printf(format: [*:0]const u8, ...) c_int;
extern fn stringToASCII(str: [*c]const u8, ascii: [*c]u8) void;
extern fn fflush(stream: ?*anyopaque) c_int;
extern fn chdir(path: [*:0]const u8) c_int;
extern fn access(path: [*:0]const u8, mode: c_int) c_int;

// isR47FAM (defines.h macro): the R47 family of layouts.
inline fn isR47FAM() bool {
    return calcModel == USER_R47f_g or calcModel == USER_R47bk_fg or
        calcModel == USER_R47fg_bk or calcModel == USER_R47fg_g;
}

inline fn argEql(arg: [*:0]u8, lit: [:0]const u8) bool {
    return std.mem.eql(u8, std.mem.span(arg), lit);
}

// The three --dumpMenus* flags each take an optional [path] naming the output
// folder. A following argument is taken as the path unless it starts with '-',
// which keeps the next switch from being swallowed. Answers false when the path
// is present but empty or too long for fnMenuDump's 512-byte buffer; main exits
// with 1 there, doing no work.
fn takeMenuDumpPath(argc: c_int, argv: [*][*:0]u8, arg: *usize, flag: [*:0]const u8) bool {
    if (arg.* + 1 < @as(usize, @intCast(argc)) and argv[arg.* + 1][0] != '-') {
        arg.* += 1;
        const path = argv[arg.*];
        menuDumpPath = path;
        if (path[0] == 0 or std.mem.len(path) >= 500) {
            _ = printf("Error: implausible %s path. No work done.\n", flag);
            return false;
        }
        _ = printf("  menuDump path: %s\n", path);
    }
    return true;
}

// c47-gtk.c's consoleAttached + AttachConsole block + readyToExit(), all of it
// Windows-only. The simulator links as a GUI-subsystem binary, so a headless run
// starts with no console at all and every printf goes nowhere -- attaching the
// parent's console is what makes --dumpMenus, --headless and the refusals below
// produce visible output. Redirection is left alone: stdout is reopened on
// CONOUT$ only when it is not already a real file or pipe.
var consoleAttached: bool = false;

const win_console = struct {
    const ATTACH_PARENT_PROCESS: u32 = 0xFFFFFFFF;
    const FILE_TYPE_UNKNOWN: u32 = 0x0000;
    extern "kernel32" fn AttachConsole(dwProcessId: u32) callconv(.winapi) c_int;
    extern "kernel32" fn FreeConsole() callconv(.winapi) c_int;
    extern "kernel32" fn GetFileType(hFile: ?*anyopaque) callconv(.winapi) u32;
    extern fn _fileno(stream: ?*anyopaque) c_int;
    // The CRT returns the descriptor's HANDLE as an intptr_t, which every
    // Windows ABI returns as it returns a pointer, so it is bound at the HANDLE
    // GetFileType takes.
    extern fn _get_osfhandle(fd: c_int) ?*anyopaque;
    extern fn freopen(path: [*:0]const u8, mode: [*:0]const u8, stream: ?*anyopaque) ?*anyopaque;
    // mingw-w64 resolves stdout/stderr through __acrt_iob_func(n). The FILE* is
    // opaque here because nothing dereferences it.
    extern fn __acrt_iob_func(index: c_uint) ?*anyopaque;
    inline fn stdoutFile() ?*anyopaque {
        return __acrt_iob_func(1);
    }
    inline fn stderrFile() ?*anyopaque {
        return __acrt_iob_func(2);
    }
};

fn attachParentConsole() void {
    if (comptime builtin.target.os.tag != .windows) return;
    if (!headlessMode) return;
    if (win_console.AttachConsole(win_console.ATTACH_PARENT_PROCESS) == 0) return;

    const fd = win_console._fileno(win_console.stdoutFile());
    const already_redirected = fd >= 0 and
        win_console.GetFileType(win_console._get_osfhandle(fd)) != win_console.FILE_TYPE_UNKNOWN;
    if (already_redirected) return;

    _ = win_console.freopen("CONOUT$", "w", win_console.stdoutFile());
    _ = win_console.freopen("CONOUT$", "w", win_console.stderrFile());
    consoleAttached = true;
}

fn readyToExit() void {
    if (comptime builtin.target.os.tag != .windows) return;
    if (consoleAttached) {
        _ = printf("\nYou may need to press ENTER to return to the command prompt\n");
    }
    _ = fflush(win_console.stdoutFile());
    _ = fflush(win_console.stderrFile());
    _ = win_console.FreeConsole();
}

// c47-gtk.c's --help, in its order and wording. Only the --dslcommands line
// depends on the build carrying the T47 DSL.
fn printHelp(activated: [*:0]const u8) void {
    const cc: [*:0]const u8 = if (CALCMODEL == USER_R47) "r" else "c";
    const modeltext: [*:0]const u8 = if (CALCMODEL == USER_R47) "R47" else "C47";
    var version_ascii: [100]u8 = undefined;
    stringToASCII(opts.version_string ++ "\x00", &version_ascii);
    _ = printf("\n-------------------------------------------------------------\n");
    _ = printf("C47/R47 info to be found on 47calc.com\n");
    _ = printf("C47/R47 license GPL3, details on 47calc.com\n");
    _ = printf("\n%s Sim " ++ opts.version1 ++ ", SHA %s.\n", modeltext, &version_ascii);
    _ = printf("Activated: %s\n\n", activated);
    _ = printf("%s47 --background          : specify background picture\n", cc);
    _ = printf("%s47 --functionkeys        : display function key labels\n\n", cc);
    _ = printf("%s47 --landscape           : landscape orientation\n", cc);
    _ = printf("%s47 --portrait            : portrait orientation\n", cc);
    _ = printf("%s47 --auto                : automatic orientation\n\n", cc);
    _ = printf("%s47 --c47                 : C47\n", cc);
    _ = printf("%s47 --r47                 : R47v0 layout (f g)\n", cc);
    _ = printf("%s47 --r47v0               : R47v0 layout (f g)\n", cc);
    _ = printf("%s47 --r47v1               : R47v1 layout (fg bk)\n", cc);
    _ = printf("%s47 --r47v2               : R47v2 layout (fg g)\n", cc);
    _ = printf("%s47 --r47v3               : R47v3 layout (bk fg) \n", cc);
    _ = printf("%s47 --dm42                : DM42 layout\n", cc);
    _ = printf("%s47 --e47                 : E47 layout (SIM only) (retired, historical info only)\n", cc);
    _ = printf("%s47 --n47                 : N47 layout (SIM only) (retired, historical info only)\n", cc);
    _ = printf("%s47 --v47                 : V47 layout (SIM only) (retired, historical info only)\n", cc);
    _ = printf("%s47 --d47                 : D47 layout (SIM only) (retired, historical info only)\n\n", cc);
    _ = printf("%s47 --reset               : factory defaults, do not load backup.cfg (scripted --exec/--script runs never write it back either)\n", cc);
    _ = printf("%s47 --jm                  : Setting profile: Jaco preferences\n", cc);
    _ = printf("%s47 --rj                  : Setting profile: RJvM preferences\n", cc);
    _ = printf("%s47 --hp35                : Setting profile: HP-35 tribute\n\n", cc);
    _ = printf("%s47 --deadkeys            : typewriter style dead keys\n", cc);
    _ = printf("%s47 --swapctrlcode        : ctrl fix for Swiss keyboards\n", cc);
    _ = printf("%s47 --ff                  : PC shift key double-press reaches g, as the single f/g key does\n", cc);
    _ = printf("%s47 --testPgms            : load the test programs testPgms.bin if present; reset calculator with testPgms and create new backup.cfg when exit\n", cc);
    _ = printf("%s47 --testData            : load the test data in Reg 10 to Reg 38\n", cc);
    _ = printf("%s47 --help                : list all SIM switches\n", cc);
    _ = printf("%s47 --h, %s47 -h           : see --help\n\n", cc, cc);
    _ = printf("Dev and Automation\n%s47 --mockup              : output demo status bar layout\n", cc);
    _ = printf("%s47 --dumpMenus1 [path]   : output all static menus to drive; old file name format 'Menu_140_p1_RIBBONS.bmp'; default folder 'menuDump' (auto headless mode)\n", cc);
    _ = printf("%s47 --dumpMenus2 [path]   : output all static menus to drive; new file name format 'RIBBONS.1.bmp';           default folder 'menuDump' (auto headless mode)\n", cc);
    _ = printf("%s47 --dumpMenusAll [path] : RefDB47 superset: every static menu incl. 1stDeriv/2ndDeriv/Sf/Solver/Grapher/SHOW; new file name format; default folder 'menuDump' (auto headless mode)\n", cc);
    _ = printf("%s47 --writeexportall      : output all PROGs (internal use)\n", cc);
    _ = printf("%s47 --script <file>       : execute DSL script from file or - for stdin\n", cc);
    _ = printf("%s47 --exec <commands>     : execute DSL commands inline, ┬ e.g. ./t47 --exec 'nim 123; x!'\n", cc);
    _ = printf("%s47 --e, %s47 -e <commands>: see --exec,                  ┴ e.g. ./t47 --exec 'nim 3; nim -4; xeq yˣ'\n", cc, cc);
    _ = printf("%s47 --hwtest [file]       : over --remote, run an old-style testSuite file, or src/hwSuite/tests/testSuiteList.txt when no file is given\n", cc);
    _ = printf("%s47 --headless            : suppress GTK interface startup\n", cc);
    _ = printf("%s47 --snapskiprefresh     : prevents refresh spoiling the graphic screens for DSL snap\n", cc);
    _ = printf("%s47 --snapkeepshift       : SNAP keeps the f or g shift and its glyph in the capture\n", cc);
    if (comptime have_t47_dsl) {
        _ = printf("%s47 --dslcommands         : produce T47 ops table in %s\n", cc, dslOpsFileName);
    }
    _ = printf("%s47 --catsequence         : produce function and menu tables in %s and %s\n", cc, catFcnsFileName, catMenusFileName);
    if (comptime builtin.target.os.tag == .windows) {
        _ = printf("\nExample for command line operation: \n  %s47.exe --headless --script res/SCRIPTS/example.t47\n", cc);
        _ = printf("Cmd returns the prompt before output ends. Run via 'start /wait %s47.exe ...' or pipe '| more' to prevent that.\n\n", cc);
    } else {
        _ = printf("\nExample: ./%s47 --headless --script ./res/SCRIPTS/example.t47\n\n", cc);
    }
}

// Resources (res/c47_pre.css, res/<model>.png backgrounds, fonts) are opened
// through cwd-relative "res/..." paths, so the simulator only works when the
// working directory contains res/. That breaks the common case of running the
// installed binary directly (e.g. `./zig-out/bin/c47` from zig-out/bin), where
// the CSS/background fail to load and the LCD area shows uninitialised memory.
// Relocate the cwd to the directory that actually holds res/: start at the real
// executable directory and walk up. Two layouts have to work, and res/ sits at a
// different depth in each: a packaged layout has res/ directly beside the exe,
// while the dev layout has it under the imported-upstream root (res/ is an
// upstream path, so it lives at UPSTREAM_ROOT/res, not beside build.zig). Each
// level therefore probes both spellings. No-op if neither is found near the exe,
// leaving cwd untouched so an explicit run-from-a-res-dir still works. Subsumes
// the old macOS-bundle chdir.
fn relocateToResourceDir(argv0: [*:0]const u8) void {
    var exe_buf: [4096]u8 = undefined;
    var dir: []const u8 = undefined;
    if (builtin.target.os.tag == .linux) {
        const rc = std.os.linux.readlink("/proc/self/exe", &exe_buf, exe_buf.len);
        if (rc == 0 or rc > exe_buf.len) {
            dir = std.Io.Dir.path.dirname(std.mem.span(argv0)) orelse return;
        } else {
            dir = std.Io.Dir.path.dirname(exe_buf[0..rc]) orelse return;
        }
    } else {
        dir = std.Io.Dir.path.dirname(std.mem.span(argv0)) orelse return;
    }
    // "" when upstream is mounted at the repo root, in which case the second
    // probe is identical to the first and simply never adds a match.
    const upstream_prefix = if (opts.upstream_root.len == 0 or
        std.mem.eql(u8, opts.upstream_root, "."))
        ""
    else
        opts.upstream_root;

    var level: u8 = 0;
    while (level < 8) : (level += 1) {
        for ([_][]const u8{ "", upstream_prefix }) |prefix| {
            var probe_buf: [4096]u8 = undefined;
            const probe = if (prefix.len == 0)
                std.mem.printSentinel(&probe_buf, "{s}/res/c47_pre.css", .{dir}, 0) catch return
            else
                std.mem.printSentinel(&probe_buf, "{s}/{s}/res/c47_pre.css", .{ dir, prefix }, 0) catch return;
            if (access(probe.ptr, 0) != 0) continue; // F_OK
            var cd_buf: [4096]u8 = undefined;
            const cd = if (prefix.len == 0)
                std.mem.printSentinel(&cd_buf, "{s}", .{dir}, 0) catch return
            else
                std.mem.printSentinel(&cd_buf, "{s}/{s}", .{ dir, prefix }, 0) catch return;
            _ = chdir(cd.ptr);
            return;
        }
        dir = std.Io.Dir.path.dirname(dir) orelse return;
    }
}

pub export fn main(argc: c_int, argv: [*][*:0]u8) callconv(.c) c_int {
    relocateToResourceDir(argv[0]);

    installCoreHostHooks(); // wire the core->shell host boundary before any core code runs
    c47MemInBlocks = 0;
    gmpMemInBytes = 0;
    __gmp_set_memory_functions(&allocGmp, &reallocGmp, &freeGmp);

    modelString[0] = 0;
    calcLandscape = false;
    calcAutoLandscapePortrait = true;

    var arg: usize = 1;
    while (arg < @as(usize, @intCast(argc))) : (arg += 1) {
        if (argEql(argv[arg], "--background")) {
            _ = printf("Activated: %s\n", argv[arg]);
            if (arg + 1 < @as(usize, @intCast(argc)) and argv[arg + 1][0] != 0) {
                arg += 1;
                _ = std.mem.printSentinel(&modelString, "{s}", .{std.mem.span(argv[arg])}, 0) catch {};
                if (arg + 1 < @as(usize, @intCast(argc)) and argv[arg + 1][0] != 0) {
                    arg += 1;
                } else break;
            }
        }
        if (argEql(argv[arg], "--functionkeys")) {
            enableFunctionKeysDisplay = true;
            _ = printf("Activated: %s\n", argv[arg]);
        } else {
            enableFunctionKeysDisplay = false;
        }
        if (argEql(argv[arg], "--landscape")) {
            calcLandscape = true;
            calcAutoLandscapePortrait = false;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--portrait")) {
            calcLandscape = false;
            calcAutoLandscapePortrait = false;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--auto")) {
            calcLandscape = false;
            calcAutoLandscapePortrait = true;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--c47")) {
            calcModelNew = USER_C47;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--r47")) {
            calcModelNew = USER_R47f_g;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--r47v0")) {
            calcModelNew = USER_R47f_g;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--r47v1")) {
            calcModelNew = USER_R47fg_bk;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--r47v2")) {
            calcModelNew = USER_R47fg_g;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--r47v3")) {
            calcModelNew = USER_R47bk_fg;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--e47")) {
            calcModelNew = USER_E47;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--n47")) {
            calcModelNew = USER_N47;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--v47")) {
            calcModelNew = USER_V47;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--d47")) {
            calcModelNew = USER_D47;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--dm42")) {
            calcModelNew = USER_DM42;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--reset")) {
            factoryReset = true;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--jm")) {
            config = 1;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--rj")) {
            config = 2;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--hp35")) {
            config = 3;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--deadkeys")) {
            testDeadKeys = true;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--swapctrlcode")) {
            swapCtrlCode = true;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--ff")) {
            forceFf = true;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--writeexportall")) {
            _ = printf("Activated: %s\n", argv[arg]);
            writeExportAll = true;
            // c47-gtk.c sets both: the export walks program memory, and without
            // the sample programs in it fnSaveAllPrograms writes nothing at all,
            // so the packaging step that consumes PROGRAMS/ALLPGMS has no input.
            loadTestPrograms = true;
        }
        if (argEql(argv[arg], "--script")) {
            _ = printf("Activated: %s\n", argv[arg]);
            if (arg + 1 < @as(usize, @intCast(argc)) and (argEql(argv[arg + 1], "-") or argv[arg + 1][0] != '-')) {
                arg += 1;
                scriptFile = argv[arg];
                _ = printf("File name: %s\n", argv[arg]);
            } else {
                scriptFile = "-"; // no file name: the script comes from stdin
            }
        }
        if (argEql(argv[arg], "--dslcommands")) {
            dumpDslCmds = true;
            headlessMode = true;
            _ = printf("Activated: --dslcommands\n");
        }
        if (argEql(argv[arg], "--catsequence")) {
            catSequence = true;
            headlessMode = true;
            _ = printf("Activated: --catsequence\n");
        }
        if (argEql(argv[arg], "--exec") or argEql(argv[arg], "--e") or argEql(argv[arg], "-e")) {
            _ = printf("Activated: %s\n", argv[arg]);
            if (arg + 1 < @as(usize, @intCast(argc))) {
                arg += 1;
                scriptCommand = argv[arg];
            }
        }
        if (argEql(argv[arg], "--hwtest")) {
            _ = printf("Activated: %s\n", argv[arg]);
            hwtestRun = true;
            headlessMode = true;
            if (arg + 1 < @as(usize, @intCast(argc)) and argv[arg + 1][0] != '-') {
                arg += 1;
                hwtestPath = argv[arg];
                _ = printf("File name: %s\n", argv[arg]);
            }
        }
        if (argEql(argv[arg], "--remote")) {
            _ = printf("Activated: %s\n", argv[arg]);
            if (arg + 1 < @as(usize, @intCast(argc))) {
                arg += 1;
                if (comptime have_t47_dsl) {
                    remotePort = argv[arg];
                }
            }
        }
        if (argEql(argv[arg], "--headless")) {
            headlessMode = true;
            _ = printf("Activated: --headless\n");
        }
        if (argEql(argv[arg], "--snapskiprefresh")) {
            snapSkipRefresh = true;
            _ = printf("Activated: --snapskiprefresh\n");
        }
        if (argEql(argv[arg], "--snapkeepshift")) {
            snapKeepShift = true;
            _ = printf("Activated: --snapkeepshift\n");
        }
        if (argEql(argv[arg], "--mockup")) {
            _ = printf("Activated: %s\n", argv[arg]);
            mockup = true;
        }
        if (argEql(argv[arg], "--dumpMenus1")) {
            _ = printf("Activated: %s\n", argv[arg]);
            dumpMenus = 1;
            headlessMode = true;
            if (!takeMenuDumpPath(argc, argv, &arg, "--dumpMenus1")) return 1;
        }
        if (argEql(argv[arg], "--dumpMenus2")) {
            _ = printf("Activated: %s\n", argv[arg]);
            dumpMenus = 2;
            headlessMode = true;
            if (!takeMenuDumpPath(argc, argv, &arg, "--dumpMenus2")) return 1;
        }
        if (argEql(argv[arg], "--dumpMenusAll")) {
            _ = printf("Activated: %s\n", argv[arg]);
            dumpMenus = 2; // use new filename format
            dumpMenusAll = true;
            headlessMode = true;
            if (!takeMenuDumpPath(argc, argv, &arg, "--dumpMenusAll")) return 1;
        }
        if (argEql(argv[arg], "--testPgms")) {
            loadTestPrograms = true;
            _ = printf("Activated: %s\n", argv[arg]);
        }
        if (argEql(argv[arg], "--testData")) {
            loadTestData = true;
            _ = printf("Activated: %s\n", argv[arg]);
        }

        if (argEql(argv[arg], "--help") or argEql(argv[arg], "--h") or argEql(argv[arg], "-h")) {
            printHelp(argv[arg]);
            return 0;
        }
    }

    // A binary named t47 runs headless unless a switch already made it so.
    if (!headlessMode) {
        const name = std.Io.Dir.path.basename(std.mem.span(argv[0]));
        if (std.mem.eql(u8, name, "t47") or std.mem.eql(u8, name, "t47.exe")) {
            headlessMode = true;
        }
    }

    attachParentConsole();

    // Set the R47/C47 mode for initial startup; honour a command-line override.
    if (calcModel == USER_R47) {
        calcModel = USER_R47f_g;
    }
    if (calcModelNew != 255) {
        calcModel = calcModelNew;
        _ = printf("calcModel A re-set to %d\n", @as(c_int, calcModelNew));
    }

    // gtk_init takes main's argc and argv by address and may remove the options
    // it consumes; nothing below reads either again.
    var gtk_argc = argc;
    var gtk_argv = argv;
    z47_startup_init_ui(&gtk_argc, &gtk_argv);

    if (factoryReset) { // --reset: factory defaults, backup.cfg deliberately not loaded
        fnReset(CONFIRMED);
        _ = printf("Factory reset: backup.cfg not loaded\n");
    } else {
        restoreCalc();
        // A SHOW page is painted once and nothing holds it, so the restore paints it
        // again, on the register it was on. Upstream does this at the end of
        // restoreCalc; z47's restoreCalc stops before the GUI tail, and this is the
        // startup step that stands in for it.
        if (temporaryInformation == TI_SHOWNOTHING) {
            fnC47Show(ITM_NOP);
        }
        serialConsoleApply(); // Applies the restored S.CON and S.MOD, as doLoad does
    }

    if (calcModelNew != 255) {
        calcModel = calcModelNew;
        _ = printf("calcModel B re-set to %d\n", @as(c_int, calcModelNew));
        resetKeys = true;
    }
    if (CALCMODEL == USER_R47) {
        if (!isR47FAM()) {
            fnRESET_MyM(ITM_RIBBON_R47);
            _ = printf("Restoring ribbon to R47 due to calculator model change.\n");
            resetKeys = true;
        }
    }
    if (CALCMODEL == USER_C47) {
        if (calcModel != USER_C47) {
            fnRESET_MyM(ITM_RIBBON_C47);
            _ = printf("Restoring ribbon to C47 due to calculator model change.\n");
            resetKeys = true;
        }
    }
    if (calcModelNew != 255) {
        _ = printf("ClrMod due to calculator model change.\n");
        clearSystemFlag(FLAG_USER);
        fnClrMod(NOPARAM);
        calcModeNormal();
    }
    if (resetKeys) {
        _ = printf("Resetting keys due to incompatible layout.\n");
        fnKeysManagement(calcModel);
        fnRefreshState();
        calcModeNormal();
    }

    switch (config) {
        1 => fnSetJM(0),
        2 => fnSetRJ(0),
        3 => fnSetHP35(0),
        else => {},
    }

    if (writeExportAll) {
        fnReset(CONFIRMED);
        fnSaveAllPrograms(NOPARAM);
        readyToExit();
        return 0;
    }

    if (mockup) {
        fnReset(CONFIRMED);
        clearScreen(120);
        mockupSB();
        fnScreenDump(NOPARAM);
        _ = printf("\n\nOutput file saved.\n\n");
        readyToExit();
        return 0;
    }

    if (dumpMenus > 0) {
        fnReset(CONFIRMED);
        clearScreen(121);
        if (dumpMenusAll) {
            fnDumpMenusAll(dumpMenus, menuDumpPath);
        } else {
            fnDumpMenus(dumpMenus, menuDumpPath);
        }
        _ = printf("\n\nOutput menus saved.\n");
        readyToExit();
        return 0;
    }

    if (catSequence) {
        fnWriteCatSequence(catFcnsFileName, catMenusFileName);
        readyToExit();
        return 0;
    }

    // A script run, or a headless run with nothing above to do, which reads its
    // script from stdin. A build without the DSL says so and fails.
    if (scriptCommand != null or headlessMode or scriptFile != null) {
        if (!hwtestRun and scriptCommand == null and scriptFile == null) {
            scriptFile = "-";
        }
        var ret: c_int = 1;
        if (comptime have_t47_dsl) {
            if (headlessMode) {
                ret = runScript();
            } else {
                guiStartCalcThread(&scriptThreadMain, null);
                z47_startup_enter_mainloop();
                guiJoinCalcThread();
                ret = scriptReturn;
            }
        } else {
            _ = printf("This build has no T47 DSL: dep/jimtcl was missing when the build was configured.\n");
        }
        readyToExit();
        return ret;
    }

    refreshScreen(190);

    if (comptime opts.serial_console) {
        _ = gdk_threads_add_timeout(SERCON_TIMER_MS, &serconTimer, null); // serconTimer polls the serial console port while S.CON is set
    }
    keyFromGui(true);
    guiStartCalcThread(&calcThreadMain, null);
    z47_startup_enter_mainloop();
    guiJoinCalcThread();

    readyToExit();
    return 0;
}

fn quitGtk(unused: ?*anyopaque) callconv(.c) c_int {
    _ = unused;
    gtk_main_quit();
    return G_SOURCE_REMOVE;
}

// The DSL session: the test files of --hwtest, which only a headless run has, the
// inline commands if there are any, else the script.
fn runScript() c_int {
    initDSL();
    const ret = if (hwtestRun) executeHwtest(hwtestPath) else if (scriptCommand) |command| executeCommand(command) else executeScript(scriptFile.?);
    cleanupDSL();
    return ret;
}

var scriptReturn: c_int = 0;

// The calculator thread of a script run with the window: the script presses the
// keys, and GTK keeps the window up to date meanwhile.
fn scriptThreadMain(unused: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = unused;
    scriptReturn = runScript();
    _ = g_idle_add(&quitGtk, null);
    return null;
}

// The calculator thread of an interactive run: the main loop runs until the
// calculator switches off, and the state is saved then.
fn calcThreadMain(unused: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = unused;
    if (getSystemFlag(FLAG_AUTXEQ)) {
        clearSystemFlag(FLAG_AUTXEQ);
        if (programRunStop != PGM_RUNNING) {
            screenUpdatingMode = SCRUPD_AUTO;
            runFunction(ITM_RS);
        }
        refreshScreen(191);
    }

    mainLoop();
    saveCalc();
    _ = g_idle_add(&quitGtk, null);
    return null;
}

extern var testDeadKeys: bool;
extern var swapCtrlCode: bool;
extern var forceFf: bool;
