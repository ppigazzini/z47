// SPDX-License-Identifier: GPL-3.0-only
//
// The DMCP ROM function table, the one place a build object declares it. Every
// lft_ifc.h macro an owner calls is one entry below, named as the SDK names it
// and typed by its dmcp.h or ff_ifc.h prototype: lcd_refresh, for one, is the
// function at LIBRARY_FN_BASE + 48. None of them is a linkable symbol, so a Zig
// extern cannot resolve them on firmware. LIBRARY_FN_BASE and the system data
// block address come from the board's SDK headers, through the build options;
// both are 0 on host, which has neither.
//
// An entry points into a ROM only the calculator has. The key buffer, sleep,
// delay, timer, power and screen push entries are the exception: hal/keys.h and
// hal/lcd.h give the host the same functions under the same names, defined by the
// simulator's HAL and the testSuite's, so on host those entries bind that
// definition and an owner calls the one name on both lanes, as upstream's shared
// code does. Any other entry may only be called by firmware code: an owner
// reaches it from inside its `if (comptime dmcp_build)`-style branch, and keeps
// its own host path beside it. powerCheckScreen wraps power_check_screen with a
// host answer, for the state owners that call it on both lanes.
//
// get_flag_dmy, set_flag_dmy, is_flag_clk24 and set_flag_clk24 are not in the
// table: they are function pointers in the system data block (dmcp.h), read here
// on firmware and no-ops on host.
//
// rtc_read and rtc_write take abi's dt_t and tm_t, so an object whose owners
// call them gives this module its `abi` import.
const abi = @import("abi");
const builtin = @import("builtin");
const dmcp_rom_build_options = @import("dmcp_rom_build_options");

const is_dmcp_build = builtin.target.os.tag == .freestanding;
const LIBRARY_FN_BASE: usize = dmcp_rom_build_options.library_fn_base;

// The SDK's text display state (dmcp.h disp_stat_t).
pub const disp_stat_t = extern struct {
    f: ?*const anyopaque, // line_font_t
    x: i16,
    y: i16,
    ln_offs: i16,
    y_top_grd: i16,
    ya: i8,
    yb: i8,
    xspc: i8,
    xoffs: i8,
    fixed: u8,
    inv: u8,
    bgfill: u8,
    lnfill: u8,
    newln: u8,
    post_offs: ?[*]const u8,
};

// file_sel_fn_t (dmcp.h): what file_selection_screen calls with the chosen file.
// `data` is the void * the program handed file_selection_screen, bound at what
// z47 hands it: the buffer the chosen path is copied into.
pub const file_sel_fn_t = fn (fpath: [*:0]const u8, fname: [*:0]const u8, data: ?[*]u8) callconv(.c) c_int;

// FatFs (ff_ifc.h). FRESULT is an enum with no negative value, which GCC lays out
// as unsigned int.
pub const FRESULT = u32;
pub const UINT = c_uint;
pub const FSIZE_t = u32;
const FATFS = opaque {};
const _FDID = extern struct {
    fs: ?*FATFS,
    id: u16,
    attr: u8,
    stat: u8,
    sclust: u32,
    objsize: FSIZE_t,
    lockid: UINT,
};
pub const FIL = extern struct {
    obj: _FDID,
    flag: u8,
    err: u8,
    fptr: FSIZE_t,
    clust: u32,
    sect: u32,
    dir_sect: u32,
    dir_ptr: ?[*]u8,
    cltbl: ?[*]u32,
    buf: [512]u8,
};

// lft_ifc.h, in table order.
pub const LCD_power_on: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 24) else @extern(*const fn () callconv(.c) void, .{ .name = "LCD_power_on" });
pub const LCD_power_off: *const fn (clear: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 28) else @extern(*const fn (clear: c_int) callconv(.c) void, .{ .name = "LCD_power_off" });
pub const LCD_write_line: *const fn (buf: [*]u8) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 32) else @extern(*const fn (buf: [*]u8) callconv(.c) void, .{ .name = "LCD_write_line" });
pub const bitblt24: *const fn (x: u32, dx: u32, y: u32, val: u32, blt_op: c_int, fill: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 36) else @extern(*const fn (x: u32, dx: u32, y: u32, val: u32, blt_op: c_int, fill: c_int) callconv(.c) void, .{ .name = "bitblt24" });
pub const lcd_line_addr: *const fn (y: c_int) callconv(.c) [*]u8 = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 40) else @extern(*const fn (y: c_int) callconv(.c) [*]u8, .{ .name = "lcd_line_addr" });
pub const lcd_clear_buf: *const fn () callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 44);
pub const lcd_refresh: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 48) else @extern(*const fn () callconv(.c) void, .{ .name = "lcd_refresh" });
pub const lcd_forced_refresh: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 52) else @extern(*const fn () callconv(.c) void, .{ .name = "lcd_forced_refresh" });
pub const lcd_refresh_lines: *const fn (ln: c_int, cnt: c_int) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 56);
pub const lcd_fill_rect: *const fn (x: u32, y: u32, dx: u32, dy: u32, val: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 60) else @extern(*const fn (x: u32, y: u32, dx: u32, dy: u32, val: c_int) callconv(.c) void, .{ .name = "lcd_fill_rect" });
pub const lcd_set_buf_cleared: *const fn (val: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 84) else @extern(*const fn (val: c_int) callconv(.c) void, .{ .name = "lcd_set_buf_cleared" });
pub const lcd_get_buf_cleared: *const fn () callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 88) else @extern(*const fn () callconv(.c) c_int, .{ .name = "lcd_get_buf_cleared" });
pub const lcd_setLine: *const fn (ds: ?*disp_stat_t, ln_nr: c_int) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 104);
pub const lcd_writeText: *const fn (ds: ?*disp_stat_t, text: [*]const u8) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 124);
pub const rtc_read: *const fn (tm: *abi.TimeShort, dt: *abi.DateShort) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 204);
pub const rtc_write: *const fn (tm: *abi.TimeShort, dt: *abi.DateShort) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 208);
pub const rtc_wakeup_delay: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 228) else @extern(*const fn () callconv(.c) void, .{ .name = "rtc_wakeup_delay" });
pub const get_vbat: *const fn () callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 240) else @extern(*const fn () callconv(.c) c_int, .{ .name = "get_vbat" });
pub const start_buzzer_freq: *const fn (freq: u32) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 244);
pub const stop_buzzer: *const fn () callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 248);
pub const beep_volume_up: *const fn () callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 252);
pub const beep_volume_down: *const fn () callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 256);
pub const get_beep_volume: *const fn () callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 260);
pub const set_reset_state_file: *const fn (str: [*]const u8) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 284);
pub const usb_powered: *const fn () callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 288);
// The auxiliary buffer is the firmware's tmpString, which every owner reads
// 4-byte aligned.
pub const aux_buf_ptr: *const fn () callconv(.c) [*]align(4) u8 = @ptrFromInt(LIBRARY_FN_BASE + 292);
pub const write_buf_ptr: *const fn () callconv(.c) [*]u8 = @ptrFromInt(LIBRARY_FN_BASE + 296);
pub const print_byte: *const fn (b: u8) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 300);
pub const printer_get_delay: *const fn () callconv(.c) c_uint = @ptrFromInt(LIBRARY_FN_BASE + 304);
pub const printer_set_delay: *const fn (val: c_uint) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 308);
pub const printer_advance_buf: *const fn (what: c_int) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 312);
pub const printer_busy_for: *const fn (what: c_int) callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 316);
pub const disp_disk_info: *const fn (hdr: [*]const u8) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 332);
pub const file_selection_screen: *const fn (title: [*]const u8, base_dir: [*]const u8, ext: [*]const u8, sel_fn: ?*const file_sel_fn_t, disp_new: c_int, overwrite_check: c_int, data: ?[*]u8) callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 336);
pub const power_check_screen: *const fn () callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 340);
pub const create_screenshot: *const fn (report_error: c_int) callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 376) else @extern(*const fn (report_error: c_int) callconv(.c) c_int, .{ .name = "create_screenshot" });
pub const key_empty: *const fn () callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 380) else @extern(*const fn () callconv(.c) c_int, .{ .name = "key_empty" });
pub const key_push: *const fn (k1: c_int) callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 384) else @extern(*const fn (k1: c_int) callconv(.c) c_int, .{ .name = "key_push" });
pub const key_tail: *const fn () callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 388) else @extern(*const fn () callconv(.c) c_int, .{ .name = "key_tail" });
pub const key_pop: *const fn () callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 392) else @extern(*const fn () callconv(.c) c_int, .{ .name = "key_pop" });
pub const key_pop_all: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 400) else @extern(*const fn () callconv(.c) void, .{ .name = "key_pop_all" });
pub const wait_for_key_press: *const fn () callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 408);
pub const runner_get_key: *const fn (repeat: ?*c_int) callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 412);
pub const wait_for_key_release: *const fn (tout: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 420) else @extern(*const fn (tout: c_int) callconv(.c) void, .{ .name = "wait_for_key_release" });
pub const reset_auto_off: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 440) else @extern(*const fn () callconv(.c) void, .{ .name = "reset_auto_off" });
pub const is_menu_auto_off: *const fn () callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 448);
pub const check_create_dir: *const fn (dir: [*]const u8) callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 464);
pub const sys_disk_write_enable: *const fn (val: c_int) callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 480);
pub const sys_is_disk_write_enable: *const fn () callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 488);
pub const sys_timer_disable: *const fn (timer_ix: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 500) else @extern(*const fn (timer_ix: c_int) callconv(.c) void, .{ .name = "sys_timer_disable" });
pub const sys_timer_start: *const fn (timer_ix: c_int, ms_value: u32) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 504) else @extern(*const fn (timer_ix: c_int, ms_value: u32) callconv(.c) void, .{ .name = "sys_timer_start" });
pub const sys_delay: *const fn (ms_delay: u32) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 516) else @extern(*const fn (ms_delay: u32) callconv(.c) void, .{ .name = "sys_delay" });
pub const sys_current_ms: *const fn () callconv(.c) u32 = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 524) else @extern(*const fn () callconv(.c) u32, .{ .name = "sys_current_ms" });
pub const sys_sleep: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 536) else @extern(*const fn () callconv(.c) void, .{ .name = "sys_sleep" });
pub const sys_reset: *const fn () callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 544);
pub const draw_power_off_image: *const fn (allow_errors: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 556) else @extern(*const fn (allow_errors: c_int) callconv(.c) void, .{ .name = "draw_power_off_image" });
pub const f_open: *const fn (fp: ?*FIL, path: [*]const u8, mode: u8) callconv(.c) FRESULT = @ptrFromInt(LIBRARY_FN_BASE + 564);
pub const f_close: *const fn (fp: ?*FIL) callconv(.c) FRESULT = @ptrFromInt(LIBRARY_FN_BASE + 568);
pub const f_read: *const fn (fp: ?*FIL, buff: ?*anyopaque, btr: UINT, br: *UINT) callconv(.c) FRESULT = @ptrFromInt(LIBRARY_FN_BASE + 572);
pub const f_write: *const fn (fp: ?*FIL, buff: ?*const anyopaque, btw: UINT, bw: *UINT) callconv(.c) FRESULT = @ptrFromInt(LIBRARY_FN_BASE + 576);
pub const f_lseek: *const fn (fp: ?*FIL, ofs: FSIZE_t) callconv(.c) FRESULT = @ptrFromInt(LIBRARY_FN_BASE + 580);
pub const make_date_filename: *const fn (str: [*]u8, dir: [*]const u8, ext: [*]const u8) callconv(.c) void = @ptrFromInt(LIBRARY_FN_BASE + 604);
pub const lcd_refresh_dma: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 644) else @extern(*const fn () callconv(.c) void, .{ .name = "lcd_refresh_dma" });
pub const lcd_refresh_wait: *const fn () callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 648) else @extern(*const fn () callconv(.c) void, .{ .name = "lcd_refresh_wait" });
pub const run_menu_item_sys: *const fn (line_id: u8) callconv(.c) c_int = @ptrFromInt(LIBRARY_FN_BASE + 728);
pub const f_unlink: *const fn (path: [*]const u8) callconv(.c) FRESULT = @ptrFromInt(LIBRARY_FN_BASE + 768);
// The serial console of DMCP5 3.58, the last entries of its table. The DM42's
// table stops before them, and only a build with a console port reaches them;
// the simulator provides the same calls over its own port.
pub const usb_serial_read_line: *const fn (chan_nr: u8, buf: ?[*]u8, buflen: c_int, is_overflow: ?*u8) callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 804) else @extern(*const fn (chan_nr: u8, buf: ?[*]u8, buflen: c_int, is_overflow: ?*u8) callconv(.c) c_int, .{ .name = "usb_serial_read_line" });
pub const usb_serial_write: *const fn (chan_nr: u8, buf: [*]const u8, len: c_int) callconv(.c) void = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 808) else @extern(*const fn (chan_nr: u8, buf: [*]const u8, len: c_int) callconv(.c) void, .{ .name = "usb_serial_write" });
pub const usb_serial_ioctl: *const fn (op: c_int, val: c_int) callconv(.c) c_int = if (is_dmcp_build) @ptrFromInt(LIBRARY_FN_BASE + 812) else @extern(*const fn (op: c_int, val: c_int) callconv(.c) c_int, .{ .name = "usb_serial_ioctl" });

// power_check_screen paints the low-battery screen and reports whether the power
// is low; host has no battery, so it is never low there.
pub fn powerCheckScreen() bool {
    return is_dmcp_build and power_check_screen() != 0;
}

// sys_sdb_t (dmcp.h), the system data block. It sits at a fixed address on each
// board, and only firmware code may reach it.
const SDB_BASE: usize = dmcp_rom_build_options.sdb_base;
const GetFlagFn = *const fn () callconv(.c) c_int;
const SetFlagFn = *const fn (val: c_int) callconv(.c) void;
pub const SysSdb = extern struct {
    calc_state: u32,
    ppgm_fp: ?*FIL,
    key_to_alpha_table: ?[*:0]const u8,
    run_menu_item_app: ?*const anyopaque,
    menu_line_str_app: ?*const anyopaque,
    after_fat_format: ?*const anyopaque,
    get_flag_dmy: GetFlagFn,
    set_flag_dmy: SetFlagFn,
    is_flag_clk24: GetFlagFn,
    set_flag_clk24: SetFlagFn,
    is_beep_mute: GetFlagFn,
    set_beep_mute: SetFlagFn,
    pds_t20: ?*disp_stat_t,
    pds_t24: ?*disp_stat_t,
    pds_fReg: ?*disp_stat_t,
    timer2_counter: ?*u32,
    timer3_counter: ?*u32,
    msc_end_cb: ?*const fn () callconv(.c) void,
};
comptime {
    // dmcp.h's layout on the 32-bit boards, where the block exists.
    if (@sizeOf(usize) == 4 and @offsetOf(SysSdb, "pds_t24") != 52) @compileError("sys_sdb_t layout");
}

/// `sdb` (dmcp.h).
pub fn sdb() *volatile SysSdb {
    return @ptrFromInt(SDB_BASE);
}

// The calc_state bits (dmcp.h), which hal/keys.h gives the host at the same
// positions. On firmware the word is the system data block's; on host it is the
// HAL's `calc_state`, which the simulator's main loop and the testSuite share.
pub const STAT_RUNNING: u32 = 0x00000002;
pub const STAT_SUSPENDED: u32 = 0x00000004;
pub const STAT_KEYUP_WAIT: u32 = 0x00000008;
pub const STAT_OFF: u32 = 0x00000010;
pub const STAT_PGM_END: u32 = 0x00000200;
pub const STAT_CLK_WKUP_ENABLE: u32 = 0x00000400;
pub const STAT_CLK_WKUP_FLAG: u32 = 0x00001000;
pub const STAT_POWER_CHANGE: u32 = 0x00008000;

fn calcState() *volatile u32 {
    return if (is_dmcp_build) &sdb().calc_state else @extern(*u32, .{ .name = "calc_state" });
}
/// `ST` (dmcp.h, hal/keys.h).
pub fn ST(x: u32) u32 {
    return calcState().* & x;
}
/// `SET_ST` (dmcp.h, hal/keys.h).
pub fn SET_ST(x: u32) void {
    calcState().* |= x;
}
/// `CLR_ST` (dmcp.h, hal/keys.h).
pub fn CLR_ST(x: u32) void {
    calcState().* &= ~x;
}

// hal/keys.h: the pop the main loop's ring buffer takes keys with, and the host
// events. The calculator's key buffer holds calculator keys only, so on firmware
// keyPopForMainLoop is key_pop and no key code is a host event; on host the HAL
// defines all three, and a host event is a code from KEY_HOST_EVENT_FIRST up.
pub fn keyPopForMainLoop() c_int {
    if (is_dmcp_build) return key_pop();
    return @extern(*const fn () callconv(.c) c_int, .{ .name = "keyPopForMainLoop" })();
}
pub fn keyIsHostEvent(key: c_int) bool {
    if (is_dmcp_build) return false;
    return @extern(*const fn (key: c_int) callconv(.c) bool, .{ .name = "keyIsHostEvent" })(key);
}
pub fn keyDispatchHostEvent(key: c_int) void {
    if (is_dmcp_build) return;
    @extern(*const fn (key: c_int) callconv(.c) void, .{ .name = "keyDispatchHostEvent" })(key);
}

// convertKeyCode maps a key code of the board's physical layout to the C47 key
// numbers: c47.c's function on firmware. The simulator and the testSuite push
// the C47 key numbers themselves, so on host there is nothing to convert.
pub fn convertKeyCode(key: c_int) c_int {
    if (is_dmcp_build) return @extern(*const fn (key: c_int) callconv(.c) c_int, .{ .name = "convertKeyCode" })(key);
    return key;
}

// DMCP's date order, SYS_MDY, SYS_DMY or SYS_YMD, and its 24-hour clock flag.
pub fn get_flag_dmy() c_int {
    return if (is_dmcp_build) sdb().get_flag_dmy() else 0;
}
pub fn set_flag_dmy(val: c_int) void {
    if (is_dmcp_build) sdb().set_flag_dmy(val);
}
pub fn is_flag_clk24() bool {
    return is_dmcp_build and sdb().is_flag_clk24() != 0;
}
pub fn set_flag_clk24(val: c_int) void {
    if (is_dmcp_build) sdb().set_flag_clk24(val);
}
