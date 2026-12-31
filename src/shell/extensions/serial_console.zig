// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/c47Extensions/serialConsole.c: the C47 side of the USB
// serial console.
// FLAG_SERCON (S.CON) switches the console on and off through SERIO_IS_ENABLED.
// On the calculator the console is part of the DMCP5 firmware, version 3.58 or
// newer. In the simulator the host usbcon owner provides the same calls, over the
// pseudo-terminal and the TCP port of the host tport owner.
// S.MOD (usbMode) selects what is streamed to the PC, one bit per stream:
//   1 (USBMOD_LCD): the screen rows, on channel 0
//   2 (USBMOD_KEYS): the key reports, on channel 0
//   4 (USBMOD_PRINTF): the printf output, on channel 1
//   8 (USBMOD_IR): a copy of the bytes sent to the IR printer, on channel 10
// The default of S.MOD is 3, the screen and the keys.
// DMCP5 3.58 does not support SERIO_SEND_IR (it returns SER_IOCTL_INVALID), so
// serialConsoleIrByte makes the copy of the printer bytes.
// The PC sends the commands V, L and K on channel 0; the firmware handles them,
// and usbcon does so in the simulator.
// S.SEND sends lines on channels 2 to 9, and S.RCV takes lines from channel 2 or
// 3; text is sent as UTF-8.
// The PC can also send the requests V, X and M on channel 3;
// serialConsoleRequestPoll answers them on the same channel. While the system flag
// T47 is set as well, it also answers the requests of t47 --remote.
//
// build_options.serial_console is SERIAL_CONSOLE_AVAILABLE. A build without a
// console keeps every entry point: the five send and receive functions show an
// I/O error and the others do nothing.

const std = @import("std");
const abi = @import("abi");
const build_options = @import("frontier_build_options");
const rom = @import("dmcp_rom");

const serial_console: bool = build_options.serial_console;
const dmcp_build: bool = build_options.dmcp_build;
const extra_info: bool = build_options.extra_info_on_calc_error;
const option_unit_algebra: bool = build_options.option_unit_algebra;

const calcRegister_t = i16;
const real34_t = abi.Real34;
const real34Matrix_t = abi.Real34Matrix;
const registerHeader_t = abi.RegisterHeader;
const mpz_struct = abi.Mpz;
const item_t = abi.Item;
const softmenu_t = abi.Softmenu;

// S.MOD: the streams of the serial console, one bit per stream
const USBMOD_LCD: u8 = 1; // The screen rows, on channel 0 (SERIO_SEND_LCD)
const USBMOD_KEYS: u8 = 2; // The key reports, on channel 0 (SERIO_SEND_KEYS)
const USBMOD_PRINTF: u8 = 4; // The printf output, on channel 1 (SERIO_SEND_PRINTF)
const USBMOD_IR: u8 = 8; // A copy of the bytes sent to the IR printer, as "IR" lines on channel SERCON_IR_CHANNEL
const USBMOD_MAX: u32 = 15;

const SERCON_IR_CHANNEL: u8 = 10; // Output channel for the IR printer copy. It is reserved for this, so S.SEND only uses channels 2 to 9
const SERCON_BYTES_CHAR: u8 = 0x02; // First byte of a line of bytes (S.SEND_b, S.RCV), before the hexadecimal digits; S.SEND removes it from a string
const SERCON_TYPED_CHAR: u8 = 0x03; // First byte of a line with a value in the state file format (S.SEND, S.RCV); S.SEND removes it from a string
const SERCON_LINE_WAIT_MS: u32 = 2000; // How long S.RCV waits for each following line of a value, or of bytes after a header, before it shows an I/O error
const SERCON_LINE_DROPPED: i32 = -2; // Returned by takeLine when a line was dropped: longer than the input FIFO, or cut by an overflow
const SERCON_JOIN_MAX: i32 = 1600; // Maximum size of a long line joined from its parts after a #L header: the UTF-8 of the longest string register
const SERCON_JOIN_PARTS_MAX: i32 = 16; // Maximum number of parts of a long line
const SERCON_HEADER_MAX: u32 = 4095; // Largest byte count in a header of bytes: the bytes go into a 1 by n vector, and matrixColumns is a 12-bit field
const SERCON_LINE_BYTES: u32 = 126; // Program bytes per line of S.SEND_p: SERCON_BYTES_CHAR, 252 digits and '\n' make 254 bytes, inside the 256-byte input FIFO
const SERCON_REQUEST_CHAR: u8 = 0x05; // First byte of a request from the PC, and of its answer
const SERCON_REQUEST_CHANNEL: u16 = 3; // Channel for the requests and their answers; S.RCV and S.RCV_p also take lines from it
const SERCON_HELD_LINES: u8 = 4; // How many non-request lines of SERCON_REQUEST_CHANNEL are kept for S.RCV and S.RCV_p while later requests are answered

const SERCON_REQUEST_POLL_MS: u32 = 50; // While S.CON is set, the cable is in and a host has the port open, the wait for a key ends at least this often, to answer requests
const SERCON_IDLE_POLL_MS: u32 = 1000; // While S.CON is set and the cable is in, but no host has the port open, the wait for a key ends this often, to find a host

const US_PRINTF_CHANNEL: u8 = 1; // Channel for the printf output
const SERCON_WRITE_MAX: i32 = 128; // Maximum number of bytes given to one usb_serial_write

// The serial console names and values, as in dmcp.h of DMCP5 3.58
const US_CHAN0_CHAR: u8 = 0x10; // A byte 0x10 + n switches the stream to channel n, up to 0x1a
const US_LINEEND_CHAR: u8 = '\n';
const US_OVERFLOW_CHAR: u8 = 0x0f;
const USIN_CHAN_SIZE: usize = 256; // Bytes buffered per input channel
const USIN_MAX_READLINES: i32 = 16; // Lines buffered per input channel
const SER_IOCTL_READ: c_int = std.math.minInt(c_int);
const SERIO_IS_ENABLED: c_int = 0x01;
const SERIO_IS_ACTIVE: c_int = 0x02;
const SERIO_IS_CONNECTED: c_int = 0x03;
const SERIO_LINE_READY: c_int = 0x08;
const SERIO_SEND_PRINTF: c_int = 0x10;
const SERIO_SEND_LCD: c_int = 0x11;
const SERIO_SEND_KEYS: c_int = 0x12;

const PRINTF_BYTES: usize = 128; // The longest printf line sent on channel 1, its final '\n' included
const IR_LINE_BYTES: usize = 60; // Printer bytes per "IR" line: "IR ", 120 hexadecimal digits and '\n' make 124 bytes, one usb_serial_write

// defines.h
const FLAG_SERCON: i32 = 0x8077;
const FLAG_T47: i32 = 0x8078;
const FLAG_SSIZE8: i32 = 0x8018;
const FLAG_ASLIFT: u32 = 0xc023;
const SETTING_SIOICON: i32 = 0x0085;
const TI_NO_INFO: u8 = 0;
const TI_WHO: u8 = 11;
const TI_SHOWNOTHING: u8 = 93;
const TI_USB_MODE: u8 = 158;
const TI_USB_MODE_ONLY: u8 = 159;
const ERROR_NONE: u8 = 0;
const ERROR_LABEL_NOT_FOUND: u8 = 6;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_RAM_FULL: u8 = 11;
const ERROR_WORD_SIZE_TOO_SMALL: u8 = 14;
const ERROR_IO: u8 = 17;
const ERROR_INVALID_CORRUPTED_DATA: u8 = 18;
const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;
const ERROR_STRING_WOULD_BE_TOO_LONG: u8 = 33;
const ERROR_NOT_ENOUGH_MEMORY_FOR_NEW_MATRIX: u8 = 39;
const ERR_REGISTER_LINE: calcRegister_t = 102; // REGISTER_Z
const REGISTER_X: calcRegister_t = 100;
const REGISTER_T: calcRegister_t = 103;
const REGISTER_D: calcRegister_t = 107;
const TEMP_REGISTER_1: calcRegister_t = 135;
const INVALID_VARIABLE: calcRegister_t = 2199;
const STRING_LABEL_VARIABLE: u8 = 253;
const GLOBAL_LABELS: u8 = STRING_LABEL_VARIABLE; // Only global labels
const FIRST_LC_LOCAL_LABEL: i32 = 112;
const SIM_UNSIGN: u8 = 0;
const PGM_RUNNING: u8 = 1;
const PGM_PAUSED: u8 = 3;
const SCRUPD_AUTO: u8 = 0;
const SCREEN_WIDTH: usize = 400;
const SCREEN_HEIGHT: usize = 240;
const SCREEN_REFRESH_PERIOD: u32 = 100; // ms, on a host
const CONFIRMED: u16 = 9877;
const DISPLAY_VALUE_LEN: usize = 80;
const ITM_XEQ: i16 = 3;
const ITM_CHS: i16 = 97;
const ITM_0: i16 = 540;
const ITM_PERIOD: i16 = 820;
const ITM_EXPONENT: i16 = 990;
const ITM_NOP: u16 = 1542;
const MNU_SHOW: i16 = 3119;
const CMP_NAME: i32 = 3;
const LAST_ITEM: i16 = 3616;
const TMP_STR_LENGTH: usize = 2560;
const MAX_STRING_BYTE_LENGTH: i32 = 1020;
const BYTES_PER_BLOCK: u32 = 4;
const amNone: u32 = 5;

// typeDefinitions.h data types
const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtTime: u32 = 3;
const dtDate: u32 = 4;
const dtString: u32 = 5;
const dtReal34Matrix: u32 = 6;
const dtComplex34Matrix: u32 = 7;
const dtShortInteger: u32 = 8;

// USER_* model ids for the isR47FAM macro.
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;

const hexDigit = "0123456789abcdef";

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------
extern var usbMode: u8;
extern var temporaryInformation: u8;
extern var lastErrorCode: u8;
extern var shortIntegerMode: u8;
extern var shortIntegerWordSize: u8;
extern var shortIntegerMask: u64;
extern var serialIOIconEnabled: bool;
extern var programRunStop: u8;
extern var calcModel: u8;
extern var calcMode: u8;
extern var screenUpdatingMode: u8;
extern var screenHoldsDrawnPixels: bool;
extern var updateDisplayValueX: bool;
extern var displayValueX: [DISPLAY_VALUE_LEN]u8;
extern var dynamicMenuItem: i16;
extern var shiftF: bool;
extern var shiftG: bool;
extern var headlessMode: bool;
extern var errorMessage: [*c]u8;
extern var tmpString: [*c]u8;
const indexOfItems = @extern([*c]const item_t, .{ .name = "indexOfItems" });
const softmenu = @extern([*c]const softmenu_t, .{ .name = "softmenu" });
// The name the next file function takes in place of its file chooser (hal/io.c).
const ioFileNameOverride = @extern([*]u8, .{ .name = "_ioFileNameOverride" });

// globalRegister is a static array only on DMCP+OLD_HW; elsewhere a malloc'd pointer.
const globalRegister_is_array = dmcp_build and build_options.old_hw;
const globalRegister_array = if (globalRegister_is_array)
    @extern([*c]registerHeader_t, .{ .name = "globalRegister" })
else {};
const globalRegister_ptr = if (!globalRegister_is_array)
    @extern(*?[*]registerHeader_t, .{ .name = "globalRegister" })
else {};
fn globalRegister() [*]registerHeader_t {
    if (comptime globalRegister_is_array) return globalRegister_array;
    return globalRegister_ptr.*.?;
}

// ---------------------------------------------------------------------------
// Function externs
// ---------------------------------------------------------------------------
extern fn getSystemFlag(sf: i32) bool;
extern fn setSystemFlag(sf: u32) void;
extern fn clearSystemFlag(sf: u32) void;
extern fn setSystemFlagChanged(sf: i32) void;
extern fn refreshStatusBar() void;
extern fn displayCalcErrorMessage(errorCode: u8, errMessageRegisterLine: calcRegister_t) void;
extern fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void;
extern fn getRegisterAsUint32Param(regist: u16, value: *u32) bool;
extern fn liftStack() void;
extern fn convertUInt64ToShortIntegerRegister(sign: i16, value: u64, base: u32, regist: calcRegister_t) void;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn convertLongIntegerRegisterToLongInteger(regist: calcRegister_t, lgInt: *mpz_struct) void;
extern fn __gmpz_cmp_ui(op: *const mpz_struct, v: c_ulong) c_int;
extern fn __gmpz_get_ui(op: *const mpz_struct) c_ulong;
extern fn __gmpz_clear(op: *mpz_struct) void;
extern fn linkToRealMatrixRegister(regist: calcRegister_t, linkedMatrix: *real34Matrix_t) void;
extern fn initMatrixRegister(regist: calcRegister_t, rows: u16, cols: u16, complex: bool) bool;
extern fn real34IsAnInteger(x: *const real34_t) bool;
extern fn real34CompareGreaterThan(number1: *const real34_t, number2: *const real34_t) bool;
extern fn decQuadIsNaN(value: *const real34_t) u32;
extern fn decQuadIsInfinite(value: *const real34_t) u32;
extern fn decQuadIsZero(value: *const real34_t) u32;
extern fn decQuadFromInt32(result: *real34_t, value: i32) *real34_t;
extern fn decQuadFromUInt32(result: *real34_t, value: u32) *real34_t;
extern fn decQuadZero(result: *real34_t) *real34_t;
extern fn decQuadToUInt32(value: *const real34_t, context: *abi.RealContext, rounding: c_int) u32;
extern var ctxtReal34: abi.RealContext;
extern fn utf8ToStringWithLength(utf8In: [*c]const u8, strIn: [*c]u8, maxBytes: usize) void;
extern fn stringToUtf8(strIn: [*c]const u8, utf8In: [*c]u8) void;
extern fn xcopy(dest: ?*anyopaque, source: ?*const anyopaque, n: u32) ?*anyopaque;
extern fn allocC47Blocks(sizeInBlocks: usize) ?[*]align(4) u8;
extern fn freeC47Blocks(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) void;
extern fn getUptimeMs() u32;
extern fn findNamedLabel(labelName: [*c]const u8, labelType: u8) calcRegister_t;
extern fn findNamedVariable(variableName: [*c]const u8) calcRegister_t;
extern fn findOrAllocateNamedVariable(variableName: [*c]const u8) calcRegister_t;
extern fn itemToBeCoded(unusedButMandatoryParameter: u16) void;
extern fn reallyRunFunction(func: i16, param: u16) void;
extern fn refreshScreen(source: u16) void;
extern fn compareString(stra: [*c]const u8, strb: [*c]const u8, comparisonType: i32) i32;
extern fn fnBaseMenu(unusedButMandatoryParameter: u16) void;
extern fn showSoftmenu(id: i16) void;
extern fn currentMenu() i16;
extern fn recallShowStatus() void;
extern fn fnC47Show(fnShow_param: u16) void;
extern fn refreshRegisterLine(regist: calcRegister_t) void;
extern fn addItemToNimBuffer(item: i16) void;
extern fn closeNim() void;
extern fn regInRange(regist: u16) bool;
extern fn copySourceRegisterToDestRegister(rSource: calcRegister_t, rDest: calcRegister_t) void;
extern fn doFnReset(confirmation: u16, autoSav: bool) void;
extern fn clearKeyBuffer() void;
extern fn btnClicked(unused: ?*anyopaque, data: [*c]const u8) void;
extern fn btnPressed(data: [*c]const u8) void;
extern fn btnReleased(data: [*c]const u8) void;
extern fn btnFnClicked(unused: ?*anyopaque, data: [*c]const u8) void;
extern fn btnFnPressed(data: [*c]const u8) void;
extern fn btnFnReleased(data: [*c]const u8) void;
extern fn refreshTimer() void;
// The timers a headless simulator installs for the request H.
extern fn refreshLcd() void;
extern fn fnTimerReset() void;
extern fn fnTimerConfig(nr: u8, func: ?*const TimerFn, param: u16) void;
const TimerFn = fn (param: u16) callconv(.c) void;
extern fn refreshFn(timerType: u16) void;
extern fn execFnTimeout(key: u16) void;
extern fn shiftCutoff(unusedButMandatoryParameter: u16) void;
extern fn fnTimerDummy1(param: u16) void;
extern fn execTimerApp(timerType: u16) void;
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strlen(s: [*c]const u8) usize;
extern fn strcmp(a: [*c]const u8, b: [*c]const u8) c_int;
extern fn vsnprintf(buffer: [*c]u8, size: usize, format: [*c]const u8, arguments: ?*anyopaque) c_int;

// saveRestoreCalcState.c: the state file format of one value
extern fn registerToTypedLine(regist: calcRegister_t, value: *[*c]const u8) [*c]const u8;
extern fn matrixElementToTypedLine(regist: calcRegister_t, element: u32, line: [*c]u8) void;
extern fn typedLineToRegister(regist: calcRegister_t, line: [*c]const u8, elements: *u32) bool;
extern fn typedLineToMatrixElement(regist: calcRegister_t, element: u32, line: [*c]const u8) void;

// saveRestorePrograms.c: the program bytes of S.SEND_p and S.RCV_p
extern fn programBytesOfLabel(label: u16, start: *?[*]const u8, version: *u32) u32;
extern fn reserveProgramBytes(pgmSizeInByte: u32) ?[*]u8;
extern fn trimProgramBytes() void;
extern fn releaseProgramBytes() void;
extern fn loadProgramBytes(bytes: [*]const u8, pgmSizeInByte: u32, version: u32) bool;

// The serial console calls: the DMCP5 firmware's, or the simulator's usbcon owner.
fn usbSerialIoctl(op: c_int, val: c_int) c_int {
    return rom.usb_serial_ioctl(op, val);
}
fn usbSerialWrite(channel: u16, buf: [*]const u8, len: i32) void {
    rom.usb_serial_write(@truncate(channel), buf, len);
}
fn usbSerialReadLine(channel: u16, buf: ?[*]u8, buflen: c_int, is_overflow: ?*u8) c_int {
    return rom.usb_serial_read_line(@truncate(channel), buf, buflen, is_overflow);
}

// Runs the simulator's port; the DMCP5 firmware runs its own.
const usbconPollExtern = if (serial_console and !dmcp_build) @extern(*const fn () callconv(.c) void, .{ .name = "usbconPoll" }) else {};
fn usbconPoll() void {
    if (comptime serial_console and !dmcp_build) usbconPollExtern();
}

fn moreInfo(function: [*:0]const u8, what: ?[*:0]const u8) void {
    if (comptime extra_info) moreInfoOnError(function, what, null, null);
}

fn noSerialConsole(function: [*:0]const u8) void {
    displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
    moreInfo(function, "this build has no serial console.");
}

fn isR47FAM() bool {
    return calcModel == USER_R47f_g or calcModel == USER_R47bk_fg or calcModel == USER_R47fg_bk or calcModel == USER_R47fg_g;
}

fn toBlocks(n: u32) u16 {
    return @intCast((n + (BYTES_PER_BLOCK - 1)) / BYTES_PER_BLOCK);
}

const registerReal34 = abi.registerReal34;
const registerShortInteger = abi.registerShortInteger;
const registerString = abi.registerString; // REGISTER_STRING_DATA
const registerMatrixHeader = abi.registerMatrixHeader;

var irBytes: [IR_LINE_BYTES]u8 = undefined; // Printer bytes collected for the next "IR" line
var irByteCount: u8 = 0;

/// Copies FLAG_SERCON to SERIO_IS_ENABLED, and the bits of S.MOD to
/// SERIO_SEND_LCD, SERIO_SEND_KEYS and SERIO_SEND_PRINTF.
pub export fn serialConsoleApply() callconv(.c) void {
    if (comptime serial_console) {
        _ = usbSerialIoctl(SERIO_IS_ENABLED, if (getSystemFlag(FLAG_SERCON)) 1 else 0);
        _ = usbSerialIoctl(SERIO_SEND_LCD, if ((usbMode & USBMOD_LCD) != 0) 1 else 0);
        _ = usbSerialIoctl(SERIO_SEND_KEYS, if ((usbMode & USBMOD_KEYS) != 0) 1 else 0);
        _ = usbSerialIoctl(SERIO_SEND_PRINTF, if ((usbMode & USBMOD_PRINTF) != 0) 1 else 0);
    }
}

/// Switches the console off and on again when the USB cable is plugged in while
/// FLAG_SERCON is set.
///
/// On a DM42n with DMCP5 3.58, a console switched on without a cable does not
/// create the port when the cable is plugged in later. Switching the console off
/// and on again creates it. checkBattery calls this function when the power
/// changes from battery to USB.
pub export fn serialConsoleCableIn() callconv(.c) void {
    if (comptime serial_console and dmcp_build) {
        if (getSystemFlag(FLAG_SERCON)) {
            _ = usbSerialIoctl(SERIO_IS_ENABLED, 0);
            _ = usbSerialIoctl(SERIO_IS_ENABLED, 1);
        }
    }
}

/// Copies the printf switch and the console switch of the firmware back into
/// S.MOD and FLAG_SERCON after the DMCP menu, which can change both. A value is
/// used only when usb_serial_ioctl returns 0 or 1.
pub export fn serialConsoleReadDmcp() callconv(.c) void {
    if (comptime serial_console) {
        const sendPrintf = usbSerialIoctl(SERIO_SEND_PRINTF, SER_IOCTL_READ);
        const enabled = usbSerialIoctl(SERIO_IS_ENABLED, SER_IOCTL_READ);

        if (sendPrintf == 0 or sendPrintf == 1) {
            usbMode = (usbMode & ~USBMOD_PRINTF) | (if (sendPrintf != 0) USBMOD_PRINTF else 0);
        }
        if (enabled == 1) {
            setSystemFlag(@intCast(FLAG_SERCON));
        } else if (enabled == 0) {
            clearSystemFlag(@intCast(FLAG_SERCON));
        }
    }
}

/// S.MOD: sets the streams of the serial console from a register, 0 to
/// USBMOD_MAX, and switches the streams accordingly. Any other value shows Out
/// of range and leaves S.MOD unchanged.
pub export fn fnUsbMode(regist: u16) callconv(.c) void {
    var value: u32 = 0;
    if (getRegisterAsUint32Param(regist, &value) and value <= USBMOD_MAX) {
        usbMode = @intCast(value);
        serialConsoleApply();
        temporaryInformation = TI_USB_MODE;
    } else if (lastErrorCode == ERROR_NONE) {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

/// S.MOD#: puts S.MOD in X as a binary short integer.
pub export fn fnGetUsbMode(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    const numberOfBits: u32 = 4 + @as(u32, @intFromBool(shortIntegerMode != SIM_UNSIGN)); // One bit per stream, and one more for the sign bit in a signed mode

    if (numberOfBits > shortIntegerWordSize) {
        displayCalcErrorMessage(ERROR_WORD_SIZE_TOO_SMALL, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            if (std.mem.printSentinel(errorMessage[0..64], "S.MOD# takes {d} bits, the word size is {d}", .{ numberOfBits, shortIntegerWordSize }, 0)) |text| {
                moreInfoOnError("In function fnGetUsbMode:", text.ptr, null, null);
            } else |_| {}
        }
        return;
    }
    liftStack();
    convertUInt64ToShortIntegerRegister(0, usbMode, 2, REGISTER_X);
    setSystemFlag(FLAG_ASLIFT);
    temporaryInformation = TI_USB_MODE;
}

/// Switches one stream of S.MOD on or off: the check boxes of the USB menu.
pub export fn fnUsbModeBit(bit: u16) callconv(.c) void {
    usbMode ^= @truncate(bit);
    serialConsoleApply();
    temporaryInformation = TI_USB_MODE_ONLY; // A check box sets S.MOD directly, X is not used, so X is not shown
}

/// Copies one byte sent to the IR printer to the serial console, while bit 8 of
/// S.MOD is set. The bytes are sent on channel SERCON_IR_CHANNEL as a line "IR "
/// followed by their hexadecimal digits, at each printer line feed ('\n' or
/// 0x04), and after every IR_LINE_BYTES bytes.
pub export fn serialConsoleIrByte(byte: u8) callconv(.c) void {
    if (comptime serial_console) {
        if ((usbMode & USBMOD_IR) == 0) {
            return;
        }
        irBytes[irByteCount] = byte;
        irByteCount += 1;
        if (irByteCount < IR_LINE_BYTES and byte != '\n' and byte != 0x04) {
            return;
        }
        if (usbSerialIoctl(SERIO_IS_CONNECTED, SER_IOCTL_READ) == 1) {
            var line: [3 + 2 * IR_LINE_BYTES + 1]u8 = undefined;
            var length: usize = 0;
            line[0] = 'I';
            line[1] = 'R';
            line[2] = ' ';
            length = 3;
            for (irBytes[0..irByteCount]) |b| {
                line[length] = hexDigit[b >> 4];
                line[length + 1] = hexDigit[b & 15];
                length += 2;
            }
            line[length] = US_LINEEND_CHAR;
            length += 1;
            usbSerialWrite(SERCON_IR_CHANNEL, &line, @intCast(length));
        }
        irByteCount = 0;
    }
}

/// 1 while the port is on, 0 otherwise. Only a build with a serial console
/// exports it; elsewhere serialConsoleIsOn() is the constant 0.
fn serialConsoleIsOnImpl() callconv(.c) c_int {
    return @intFromBool(usbSerialIoctl(SERIO_IS_ENABLED, SER_IOCTL_READ) == 1);
}
comptime {
    if (serial_console) @export(&serialConsoleIsOnImpl, .{ .name = "serialConsoleIsOn" });
}

/// Sends one printf as a line on channel 1, when SERIO_SEND_PRINTF is on and the
/// PC has the port open. The text is cut to PRINTF_BYTES - 2 bytes, and a '\n'
/// is added when the text does not end with one. arguments is the caller's
/// va_list, which every target passes as one pointer-sized value.
pub export fn serialConsolePrintf(format: [*c]const u8, arguments: ?*anyopaque) callconv(.c) void {
    if (comptime serial_console) {
        if (usbSerialIoctl(SERIO_SEND_PRINTF, SER_IOCTL_READ) != 1 or usbSerialIoctl(SERIO_IS_CONNECTED, SER_IOCTL_READ) != 1) {
            return;
        }
        var text: [PRINTF_BYTES]u8 = undefined;
        var length: i32 = vsnprintf(&text, PRINTF_BYTES - 1, format, arguments);
        if (length <= 0) {
            return;
        }
        if (length > PRINTF_BYTES - 2) {
            length = PRINTF_BYTES - 2;
        }
        if (text[@intCast(length - 1)] != US_LINEEND_CHAR) {
            text[@intCast(length)] = US_LINEEND_CHAR;
            length += 1;
        }
        usbSerialWrite(US_PRINTF_CHANNEL, &text, length);
    }
}

// Shows or hides the serial I/O annunciator and redraws the status bar, as
// setPrinterSBI does for the printer annunciator.
fn setSerialIOSBI(status: bool) void {
    serialIOIconEnabled = status;
    setSystemFlagChanged(SETTING_SIOICON);
    refreshStatusBar();
}

// True when the serial console is on; an I/O error, with function as the first
// line of its detail, when it is off.
fn serialConsoleEnabled(function: [*:0]const u8) bool {
    if (usbSerialIoctl(SERIO_IS_ENABLED, SER_IOCTL_READ) == 1) {
        return true;
    }
    displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
    moreInfo(function, "the serial console is off.");
    return false;
}

// The I/O error of a receive when no line is waiting.
fn noLineWaiting(function: [*:0]const u8) void {
    displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
    moreInfo(function, "no line is waiting on the serial console.");
}

// The I/O error of a send when the console is off or no host has the port open.
fn noHost(function: [*:0]const u8) void {
    displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
    moreInfo(function, "the serial console is off, or no host has the port open.");
}

// True when the port is active and a host has it open.
fn hostConnected() bool {
    return usbSerialIoctl(SERIO_IS_ACTIVE, SER_IOCTL_READ) > 0 and usbSerialIoctl(SERIO_IS_CONNECTED, SER_IOCTL_READ) > 0;
}

var heldLine: [SERCON_HELD_LINES][USIN_CHAN_SIZE + 1]u8 = undefined; // Lines of SERCON_REQUEST_CHANNEL that are not requests, kept for S.RCV and S.RCV_p
var heldLength: [SERCON_HELD_LINES]i32 = undefined; // Length of each kept line, or SERCON_LINE_DROPPED
var heldFirst: u8 = 0; // Index of the oldest kept line
var heldCount: u8 = 0; // Number of kept lines, 0 to SERCON_HELD_LINES
var heldSkip: bool = false; // Set while a T47 request S or G takes its lines directly: takeLine then takes them from the input FIFO and leaves the kept lines

// Takes the oldest complete line from the input FIFO of a channel into line
// (USIN_CHAN_SIZE + 1 bytes, ending in a 0 byte), without its '\n' and a '\r'
// before it. The length of the line, -1 when no complete line is waiting, or
// SERCON_LINE_DROPPED when the line was longer than the FIFO or cut by an
// overflow, which the caller reports.
fn readFifoLine(channel: u16, line: [*]u8) i32 {
    var i: i32 = 0;
    while (i < USIN_MAX_READLINES) : (i += 1) {
        var overflow: u8 = 0;
        if (usbSerialIoctl(SERIO_LINE_READY, channel) <= 0) {
            break;
        }
        var n: i32 = usbSerialReadLine(channel, line, USIN_CHAN_SIZE, &overflow);
        if (n == 0) {
            break;
        }
        if (n < 0) {
            _ = usbSerialReadLine(channel, null, USIN_CHAN_SIZE, null); // The line is longer than the FIFO and is discarded
            return SERCON_LINE_DROPPED;
        }
        if (overflow != 0 or line[@intCast(n - 1)] != US_LINEEND_CHAR) {
            return SERCON_LINE_DROPPED; // The line was cut by an overflow
        }
        n -= 1;
        line[@intCast(n)] = 0;
        if (n > 0 and line[@intCast(n - 1)] == '\r') {
            n -= 1;
            line[@intCast(n)] = 0;
        }
        return n;
    }
    return -1;
}

// The oldest complete line waiting on an input channel, as readFifoLine returns
// it. On SERCON_REQUEST_CHANNEL the lines kept by serialConsoleRequestPoll come
// first, oldest first, and then the lines of the input FIFO.
fn takeLine(channel: u16, line: [*]u8) i32 {
    if (channel == SERCON_REQUEST_CHANNEL and heldCount > 0 and !heldSkip) {
        const length = heldLength[heldFirst];
        if (length >= 0) {
            _ = xcopy(line, &heldLine[heldFirst], @intCast(length + 1));
        }
        heldFirst = (heldFirst + 1) % SERCON_HELD_LINES;
        heldCount -= 1;
        return length;
    }
    return readFifoLine(channel, line);
}

// The value of a hexadecimal digit, 0 to 15, or -1 when the byte is not one.
fn hexValue(digit: u8) i32 {
    return switch (digit) {
        '0'...'9' => digit - '0',
        'a'...'f' => digit - 'a' + 10,
        'A'...'F' => digit - 'A' + 10,
        else => -1,
    };
}

// A real as a byte, 0 to 255, or -1 when the value is not an integer from 0 to 255.
fn real34ToByte(value: *const real34_t) i32 {
    const isSpecial = decQuadIsNaN(value) != 0 or decQuadIsInfinite(value) != 0;
    const isNegative = (value.bytes[15] & 0x80) == 0x80;
    if (isSpecial or !real34IsAnInteger(value) or (isNegative and decQuadIsZero(value) == 0)) {
        return -1;
    }
    var limit: real34_t = undefined;
    _ = decQuadFromInt32(&limit, 255);
    if (real34CompareGreaterThan(value, &limit)) {
        return -1;
    }
    return @intCast(decQuadToUInt32(value, &ctxtReal34, DEC_ROUND_DOWN));
}
const DEC_ROUND_DOWN: c_int = 5;

// Writes the part of a line built so far and empties it.
fn flushPart(channel: u16, part: *[SERCON_WRITE_MAX]u8, length: *i32) void {
    usbSerialWrite(channel, part, length.*);
    usbconPoll();
    length.* = 0;
}

// Adds one byte, as two hexadecimal digits, to a line of S.SEND_b, and sends the
// part of the line built so far when the buffer is full.
fn appendHexByte(channel: u16, part: *[SERCON_WRITE_MAX]u8, length: *i32, byte: u8) void {
    if (length.* > SERCON_WRITE_MAX - 2) {
        flushPart(channel, part, length);
    }
    part[@intCast(length.*)] = hexDigit[byte >> 4];
    part[@intCast(length.* + 1)] = hexDigit[byte & 0x0f];
    length.* += 2;
}

// Ends a line: '\n', after sending a full buffer first.
fn endLine(channel: u16, part: *[SERCON_WRITE_MAX]u8, length: *i32) void {
    if (length.* == SERCON_WRITE_MAX) {
        flushPart(channel, part, length);
    }
    part[@intCast(length.*)] = US_LINEEND_CHAR;
    length.* += 1;
    flushPart(channel, part, length);
}

// Converts received UTF-8 text to a C47 string in text (TMP_STR_LENGTH -
// (USIN_CHAN_SIZE + 1) bytes) and puts it in X, after lifting the stack. False,
// with the error shown, when the text is too long for a string register.
fn receivedTextToX(utf8: [*]const u8, text: [*]u8) bool {
    utf8ToStringWithLength(utf8, text, TMP_STR_LENGTH - (USIN_CHAN_SIZE + 1));
    const length: i32 = @intCast(strlen(text));
    if (length >= MAX_STRING_BYTE_LENGTH) {
        displayCalcErrorMessage(ERROR_STRING_WOULD_BE_TOO_LONG, ERR_REGISTER_LINE);
        moreInfo("In function fnUsbReceive:", "the text is longer than a string register takes.");
        return false;
    }
    liftStack();
    _ = reallocateRegister(REGISTER_X, dtString, toBlocks(@intCast(length + 1)), amNone);
    _ = xcopy(registerString(REGISTER_X), text, @intCast(length + 1));
    return true;
}

/// S.SEND_b: sends the bytes of X as one line on a serial console channel:
/// SERCON_BYTES_CHAR, then two lower case hexadecimal digits per byte. A short
/// integer gives the bytes of its word size, most significant byte first. A long
/// integer or a real from 0 to 255 gives one byte. A real matrix gives one byte
/// per element, row by row; each element must be an integer from 0 to 255.
pub export fn fnUsbSendBytes(channel: u16) callconv(.c) void {
    if (comptime !serial_console) {
        noSerialConsole("In function fnUsbSendBytes:");
        return;
    }
    const dataType = getRegisterDataType(REGISTER_X);
    var byteCount: i32 = 0;
    var singleByte: i32 = -1;

    switch (dataType) {
        dtShortInteger => {
            byteCount = @divTrunc(@as(i32, shortIntegerWordSize) + 7, 8);
        },
        dtLongInteger => {
            var value: mpz_struct = undefined;
            convertLongIntegerRegisterToLongInteger(REGISTER_X, &value);
            if (!(value._mp_size < 0) and __gmpz_cmp_ui(&value, 255) <= 0) {
                singleByte = @intCast(__gmpz_get_ui(&value));
            }
            __gmpz_clear(&value);
            byteCount = 1;
        },
        dtReal34 => {
            singleByte = real34ToByte(registerReal34(REGISTER_X));
            byteCount = 1;
        },
        dtReal34Matrix => {
            var matrix: real34Matrix_t = undefined;
            linkToRealMatrixRegister(REGISTER_X, &matrix);
            byteCount = @as(i32, matrix.header.matrixRows) * @as(i32, matrix.header.matrixColumns);
            var i: usize = 0;
            while (i < byteCount) : (i += 1) {
                if (real34ToByte(&matrix.matrixElements.?[i]) < 0) {
                    singleByte = -2;
                    break;
                }
            }
        },
        else => {
            displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
            moreInfo("In function fnUsbSendBytes:", "X is not a short integer, a long integer, a real or a real matrix.");
            return;
        },
    }

    if (if (dataType == dtLongInteger or dataType == dtReal34) singleByte < 0 else singleByte == -2) {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        moreInfo("In function fnUsbSendBytes:", "a byte is an integer from 0 to 255.");
        return;
    }

    usbconPoll();
    if (!hostConnected()) {
        noHost("In function fnUsbSendBytes:");
        return;
    }

    // The line is sent in parts of at most SERCON_WRITE_MAX bytes, one usb_serial_write per part
    var part: [SERCON_WRITE_MAX]u8 = undefined;
    var length: i32 = 0;
    part[0] = SERCON_BYTES_CHAR;
    length = 1;
    setSerialIOSBI(true);
    if (dataType == dtShortInteger) {
        const value: u64 = registerShortInteger(REGISTER_X).* & shortIntegerMask;
        var i: i32 = byteCount - 1;
        while (i >= 0) : (i -= 1) {
            appendHexByte(channel, &part, &length, @truncate(value >> @intCast(8 * i)));
        }
    } else if (dataType == dtReal34Matrix) {
        var matrix: real34Matrix_t = undefined;
        linkToRealMatrixRegister(REGISTER_X, &matrix);
        var i: usize = 0;
        while (i < byteCount) : (i += 1) {
            appendHexByte(channel, &part, &length, @intCast(real34ToByte(&matrix.matrixElements.?[i])));
        }
    } else {
        appendHexByte(channel, &part, &length, @intCast(singleByte));
    }
    endLine(channel, &part, &length);
    setSerialIOSBI(false);
}

// Adds one byte to a line, and sends the part of the line built so far when the
// buffer is full. The bytes that would end the line or switch the channel on the
// wire, '\n', 0x0f (US_OVERFLOW_CHAR) and the channel bytes 0x10 to 0x1a, are
// left out.
fn appendLineByte(channel: u16, part: *[SERCON_WRITE_MAX]u8, length: *i32, byte: u8) void {
    if (byte == US_LINEEND_CHAR or (byte >= US_OVERFLOW_CHAR and byte <= US_CHAN0_CHAR + 10)) {
        return;
    }
    if (length.* == SERCON_WRITE_MAX) {
        flushPart(channel, part, length);
    }
    part[@intCast(length.*)] = byte;
    length.* += 1;
}

// Sends one line of a value: SERCON_TYPED_CHAR, the type tag and a space when
// there is a tag (null for a line with one matrix element), then the text and '\n'.
fn sendTypedLine(channel: u16, tag: ?[]const u8, text: []const u8) void {
    var part: [SERCON_WRITE_MAX]u8 = undefined;
    var length: i32 = 1;

    part[0] = SERCON_TYPED_CHAR;
    if (tag) |t| {
        for (t) |c| {
            appendLineByte(channel, &part, &length, c);
        }
        appendLineByte(channel, &part, &length, ' ');
    }
    for (text) |c| {
        appendLineByte(channel, &part, &length, c);
    }
    endLine(channel, &part, &length);
}

// Waits up to SERCON_LINE_WAIT_MS for a complete line on an input channel. Its
// length, or -1 when no line arrived in time.
fn waitLine(channel: u16, line: [*]u8) i32 {
    const start = getUptimeMs();

    while (true) {
        const length = takeLine(channel, line);
        if (length != -1) {
            return length;
        }
        if (getUptimeMs() -% start > SERCON_LINE_WAIT_MS) {
            return -1;
        }
        if (comptime dmcp_build) {
            rom.sys_delay(1);
        }
        usbconPoll();
    }
}

// The text of a line after its SERCON_TYPED_CHAR, when the line starts with one.
fn typedLineText(line: [*]u8) [*]u8 {
    return if (line[0] == SERCON_TYPED_CHAR) line + 1 else line;
}

// Sends the line SERCON_TYPED_CHAR "ERR" and the reason in place of an OK; the PC
// then stops sending and shows the reason.
fn refuseLine(channel: u16, reason: [*:0]const u8) void {
    sendTypedLine(channel, "ERR", std.mem.span(reason));
}

// Reports a missing line on the calculator and to the PC: a line dropped because
// it was longer than the FIFO (SERCON_LINE_DROPPED), or a line that did not
// arrive in time (-1), with late as the detail.
fn lineMissing(channel: u16, length: i32, function: [*:0]const u8, late: ?[*:0]const u8) void {
    if (length == SERCON_LINE_DROPPED) {
        displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
        moreInfo(function, "a line longer than the 256 byte input FIFO was dropped.");
        refuseLine(channel, "a line longer than 256 bytes was dropped");
        return;
    }
    displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
    moreInfo(function, late);
    refuseLine(channel, "a line did not come in time");
}

// Sends X in the format of the state file: one line with SERCON_TYPED_CHAR, the
// type tag and the value, and for a matrix one more line per element.
fn sendValue(channel: u16) void {
    const dataType = getRegisterDataType(REGISTER_X);

    if (dataType != dtReal34 and dataType != dtComplex34 and dataType != dtLongInteger and dataType != dtShortInteger and dataType != dtTime and dataType != dtDate and
        dataType != dtReal34Matrix and dataType != dtComplex34Matrix and !(option_unit_algebra and dataType == abi.units.dtUnitReal34))
    {
        displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        moreInfo("In function fnUsbSend:", "X is not a value of the stack in the state file.");
        return;
    }

    var value: [*c]const u8 = null;
    const tag = registerToTypedLine(REGISTER_X, &value);
    sendTypedLine(channel, std.mem.span(tag), std.mem.span(value));
    if (dataType == dtReal34Matrix or dataType == dtComplex34Matrix) {
        var element: [100]u8 = undefined;
        const header = registerMatrixHeader(REGISTER_X);
        const elements: u32 = @as(u32, header.matrixRows) * header.matrixColumns;
        var i: u32 = 0;
        while (i < elements) : (i += 1) {
            matrixElementToTypedLine(REGISTER_X, i, &element);
            sendTypedLine(channel, null, std.mem.sliceTo(&element, 0));
        }
    }
}

// Converts the hexadecimal digits of a line of bytes into bytes, two digits per
// byte; spaces between the digits are ignored. The number of bytes, or -1 when a
// character is not a hexadecimal digit or the number of digits is odd.
fn hexToBytes(digits: [*]const u8, length: i32, bytes: [*]u8) i32 {
    var byteCount: i32 = 0;
    var high: i32 = -1;

    var i: usize = 0;
    while (i < length) : (i += 1) {
        if (digits[i] == ' ') {
            continue;
        }
        const digit = hexValue(digits[i]);
        if (digit < 0) {
            return -1;
        }
        if (high < 0) {
            high = digit;
        } else {
            bytes[@intCast(byteCount)] = @intCast((high << 4) | digit);
            byteCount += 1;
            high = -1;
        }
    }
    return if (high < 0) byteCount else -1;
}

// Lifts the stack and moves TEMP_REGISTER_1 to X by exchanging the register
// headers, as fnSwapXY does for X and Y. A matrix is not copied, so it takes RAM
// only once.
fn tempRegisterToX() void {
    liftStack();
    const registers = globalRegister();
    const received = registers[@intCast(TEMP_REGISTER_1)];
    registers[@intCast(TEMP_REGISTER_1)] = registers[@intCast(REGISTER_X)];
    registers[@intCast(REGISTER_X)] = received;
    _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
}

fn clearTempRegister() void {
    _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
}

// The error for a line of bytes that is not made of pairs of hexadecimal digits,
// or that does not have the number of bytes given in its header.
fn badBytes() void {
    displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
    moreInfo("In function fnUsbReceive:", "the line is not bytes as pairs of hexadecimal digits, or not the bytes its header announced.");
}

fn noMemoryForVector(channel: u16) void {
    displayCalcErrorMessage(ERROR_NOT_ENOUGH_MEMORY_FOR_NEW_MATRIX, ERR_REGISTER_LINE);
    moreInfo("In function fnUsbReceive:", "not enough memory for the vector.");
    refuseLine(channel, "not enough memory");
}

// Puts the bytes of a line, after its SERCON_BYTES_CHAR, in X as a 1 by n real
// vector. A line with "#" and a number from 1 to SERCON_HEADER_MAX is a header:
// the bytes then come on the following lines, up to 126 bytes per line. After the
// header and after each line, SERCON_TYPED_CHAR "OK" is sent on the channel and
// the next line is awaited for up to SERCON_LINE_WAIT_MS. line is in tmpString,
// and is also the buffer for the following lines.
fn receiveBytes(channel: u16, line: [*]u8, length: i32) void {
    const bytes: [*]u8 = tmpString + USIN_CHAN_SIZE + 1;
    var vector: real34Matrix_t = undefined;

    if (length > 1 and line[0] == '#') {
        var count: u32 = 0;
        var i: usize = 1;
        while (i < length) : (i += 1) {
            if (line[i] < '0' or line[i] > '9' or count > SERCON_HEADER_MAX) {
                count = 0;
                break;
            }
            count = 10 * count + (line[i] - '0');
        }
        if (count == 0 or count > SERCON_HEADER_MAX) {
            if (line[1] == 'P') {
                displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
                moreInfo("In function fnUsbReceive:", "the line is the header of a program: S.RCVp takes a program.");
                refuseLine(channel, "a program: run S.RCVp");
                return;
            }
            badBytes();
            refuseLine(channel, "not a header of bytes");
            return;
        }
        if (!initMatrixRegister(TEMP_REGISTER_1, 1, @intCast(count), false)) {
            clearTempRegister();
            noMemoryForVector(channel);
            return;
        }
        sendTypedLine(channel, null, "OK");
        var received: u32 = 0;
        while (received < count) {
            const lineLength = waitLine(channel, line);
            if (lineLength < 0) {
                clearTempRegister();
                lineMissing(channel, lineLength, "In function fnUsbReceive:", "a line of bytes did not come in time.");
                return;
            }
            const skip: i32 = if (lineLength > 0 and line[0] == SERCON_BYTES_CHAR) 1 else 0;
            const byteCount = hexToBytes(line + @as(usize, @intCast(skip)), lineLength - skip, bytes);
            if (byteCount <= 0 or received + @as(u32, @intCast(byteCount)) > count) {
                clearTempRegister();
                badBytes();
                refuseLine(channel, "not the bytes of the header");
                return;
            }
            linkToRealMatrixRegister(TEMP_REGISTER_1, &vector);
            for (0..@intCast(byteCount)) |k| {
                _ = decQuadFromUInt32(&vector.matrixElements.?[received + k], bytes[k]);
            }
            received += @intCast(byteCount);
            sendTypedLine(channel, null, "OK");
        }
        tempRegisterToX();
        return;
    }

    const byteCount = hexToBytes(line, length, bytes);
    if (byteCount <= 0) {
        badBytes();
        refuseLine(channel, "not bytes as hexadecimal digits");
        return;
    }
    liftStack();
    if (!initMatrixRegister(REGISTER_X, 1, @intCast(byteCount), false)) {
        noMemoryForVector(channel);
        return;
    }
    linkToRealMatrixRegister(REGISTER_X, &vector);
    for (0..@intCast(byteCount)) |k| {
        _ = decQuadFromUInt32(&vector.matrixElements.?[k], bytes[k]);
    }
    sendTypedLine(channel, null, "OK");
}

// Puts in X a value sent in the format of the state file: the line after its
// SERCON_TYPED_CHAR, and for a matrix the element lines that follow. After each
// line SERCON_TYPED_CHAR "OK" is sent on the channel, and for a matrix each
// element line is awaited for up to SERCON_LINE_WAIT_MS. The value is built in
// TEMP_REGISTER_1 and moved to X only when it is complete.
fn receiveValue(channel: u16, line: [*]u8) void {
    var elements: u32 = 0;

    if (!typedLineToRegister(TEMP_REGISTER_1, typedLineText(line), &elements)) {
        clearTempRegister();
        if (lastErrorCode == ERROR_NONE) {
            displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
            moreInfo("In function fnUsbReceive:", "the line is not a type tag of the state file and its value.");
        }
        refuseLine(channel, "not a value");
        return;
    }
    sendTypedLine(channel, null, "OK");
    var i: u32 = 0;
    while (i < elements) : (i += 1) {
        const lineLength = waitLine(channel, line);
        if (lineLength < 0) {
            clearTempRegister();
            lineMissing(channel, lineLength, "In function fnUsbReceive:", "a matrix element line did not come in time.");
            return;
        }
        typedLineToMatrixElement(TEMP_REGISTER_1, i, typedLineText(line));
        sendTypedLine(channel, null, "OK");
    }
    tempRegisterToX();
}

/// S.SEND: sends X on a serial console channel, 2 to 9: a string as one line of
/// text, any other value in the state file format.
pub export fn fnUsbSend(channel: u16) callconv(.c) void {
    if (comptime !serial_console) {
        noSerialConsole("In function fnUsbSend:");
        return;
    }
    usbconPoll();
    if (!hostConnected()) {
        noHost("In function fnUsbSend:");
        return;
    }

    if (getRegisterDataType(REGISTER_X) != dtString) {
        setSerialIOSBI(true);
        sendValue(channel);
        setSerialIOSBI(false);
        return;
    }

    // The UTF-8 bytes of a string of MAX_STRING_BYTE_LENGTH bytes fit in
    // tmpString. The bytes that would end the line or switch the channel on the
    // wire, '\n', 0x0f (US_OVERFLOW_CHAR) and the channel bytes 0x10 to 0x1a, are
    // removed before the final '\n' is added. SERCON_BYTES_CHAR and
    // SERCON_TYPED_CHAR are removed too, so that a line of text never starts like
    // a line of bytes or a line with a value.
    const line: [*]u8 = tmpString;
    var length: i32 = 0;
    stringToUtf8(registerString(REGISTER_X), line);
    var i: usize = 0;
    while (line[i] != 0) : (i += 1) {
        const c = line[i];
        if (c != US_LINEEND_CHAR and c != SERCON_BYTES_CHAR and c != SERCON_TYPED_CHAR and (c < US_OVERFLOW_CHAR or c > US_CHAN0_CHAR + 10)) {
            line[@intCast(length)] = c;
            length += 1;
        }
    }
    line[@intCast(length)] = US_LINEEND_CHAR;
    length += 1;

    setSerialIOSBI(true);
    var sent: i32 = 0;
    while (sent < length) : (sent += SERCON_WRITE_MAX) {
        usbSerialWrite(channel, line + @as(usize, @intCast(sent)), @min(length - sent, SERCON_WRITE_MAX));
        usbconPoll();
    }
    setSerialIOSBI(false);
}

// Joins the parts of a long line that follow its header, SERCON_TYPED_CHAR "#L"
// and the number of parts. Each part is a line with SERCON_TYPED_CHAR and up to
// the FIFO size minus 2 bytes of the long line. The header and every part except
// the last are answered with OK; the last part is answered by the function that
// uses the joined line. The joined line, ending in a 0 byte, in SERCON_JOIN_MAX +
// 1 bytes of C47 memory that the caller frees; null when an error was shown.
fn joinLine(channel: u16, line: [*]u8, length: i32, joinedLength: *i32) ?[*]u8 {
    var parts: i32 = 0;
    var position: i32 = 4;
    while (position < length and line[@intCast(position)] >= '0' and line[@intCast(position)] <= '9' and parts <= SERCON_JOIN_PARTS_MAX) {
        parts = 10 * parts + (line[@intCast(position)] - '0');
        position += 1;
    }
    if (line[3] != ' ' or position != length or parts < 2 or parts > SERCON_JOIN_PARTS_MAX) {
        displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
        moreInfo("In function fnUsbReceive:", "the line is not a header #L of a long line and its count of parts.");
        refuseLine(channel, "not a header of a long line");
        return null;
    }
    const joinBlocks = toBlocks(SERCON_JOIN_MAX + 1);
    const joined: [*]u8 = allocC47Blocks(joinBlocks) orelse {
        displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
        refuseLine(channel, "not enough memory");
        return null;
    };
    sendTypedLine(channel, null, "OK");
    var total: i32 = 0;
    var part: i32 = 0;
    while (part < parts) : (part += 1) {
        const partLength = waitLine(channel, line);
        if (partLength < 0) {
            freeC47Blocks(joined, joinBlocks);
            lineMissing(channel, partLength, "In function fnUsbReceive:", "a part of a long line did not come in time.");
            return null;
        }
        if (partLength == 0 or line[0] != SERCON_TYPED_CHAR or total + partLength - 1 > SERCON_JOIN_MAX) {
            freeC47Blocks(joined, joinBlocks);
            displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
            moreInfo("In function fnUsbReceive:", "a part of a long line is not a line of 0x03, or the parts are longer than 1600 bytes.");
            refuseLine(channel, "not a part of a long line, or longer than 1600 bytes");
            return null;
        }
        _ = xcopy(joined + @as(usize, @intCast(total)), line + 1, @intCast(partLength - 1));
        total += partLength - 1;
        if (part < parts - 1) {
            sendTypedLine(channel, null, "OK");
        }
    }
    joined[@intCast(total)] = 0;
    joinedLength.* = total;
    return joined;
}

/// S.RCV: takes the oldest line waiting on a serial console channel, 2 or 3, and
/// puts it in X; the first byte of the line gives its kind:
/// SERCON_BYTES_CHAR, bytes as pairs of hexadecimal digits into a 1 by n real
/// vector, or a header of such bytes; SERCON_TYPED_CHAR, a value in the format
/// of S.SEND; any other first byte, a string. Each line is answered with OK, or
/// with ERR and a reason when it is refused. A line longer than the FIFO comes in
/// parts after a header "#L" and is joined first.
pub export fn fnUsbReceive(channel: u16) callconv(.c) void {
    if (comptime !serial_console) {
        noSerialConsole("In function fnUsbReceive:");
        return;
    }
    usbconPoll();
    if (!serialConsoleEnabled("In function fnUsbReceive:")) {
        return;
    }

    // The first USIN_CHAN_SIZE + 1 bytes of tmpString take each received line;
    // the bytes of a line of bytes, or the C47 string, go after them
    var line: [*]u8 = tmpString;
    setSerialIOSBI(true);
    var length = takeLine(channel, line);
    if (length == SERCON_LINE_DROPPED) {
        lineMissing(channel, length, "In function fnUsbReceive:", null);
        setSerialIOSBI(false);
        return;
    }
    if (length < 0) {
        setSerialIOSBI(false);
        noLineWaiting("In function fnUsbReceive:");
        return;
    }
    var joined: ?[*]u8 = null; // A long line, joined from its parts, in C47 memory
    if (length > 2 and line[0] == SERCON_TYPED_CHAR and line[1] == '#' and line[2] == 'L') {
        joined = joinLine(channel, line, length, &length);
        line = joined orelse {
            setSerialIOSBI(false);
            return;
        };
    }
    if (length > 0 and line[0] == SERCON_BYTES_CHAR) {
        receiveBytes(channel, line + 1, length - 1);
    } else if (length > 0 and line[0] == SERCON_TYPED_CHAR) {
        receiveValue(channel, line);
    } else if (receivedTextToX(line, tmpString + USIN_CHAN_SIZE + 1)) {
        sendTypedLine(channel, null, "OK");
    } else {
        refuseLine(channel, "the text is longer than a string register takes");
    }
    if (joined) |j| {
        freeC47Blocks(j, toBlocks(SERCON_JOIN_MAX + 1));
    }
    setSerialIOSBI(false);
}

// The error for a line that is not a header of S.SEND_p.
fn badProgramHeader() void {
    displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
    moreInfo("In function fnUsbReceiveProgram:", "the line is not a program header: #P, a byte count from 1 to 65535, a space and a version.");
}

// The decimal number at position in a line, moving position past it; -1 when
// there is no digit there or the number is over 65535.
fn lineNumber(line: [*]const u8, position: *i32, length: i32) i32 {
    var number: i32 = -1;
    while (position.* < length and line[@intCast(position.*)] >= '0' and line[@intCast(position.*)] <= '9') {
        number = (if (number < 0) 0 else 10 * number) + (line[@intCast(position.*)] - '0');
        position.* += 1;
        if (number > std.math.maxInt(u16)) {
            return -1;
        }
    }
    return number;
}

/// S.SEND_p: sends the program of the global label named in X, in the bytes
/// WRITEP writes. The first line is the header: SERCON_BYTES_CHAR, "#P", the
/// byte count, a space and the program file version. Then come the program
/// bytes, as lines of SERCON_BYTES_CHAR and up to SERCON_LINE_BYTES bytes in
/// pairs of hexadecimal digits.
pub export fn fnUsbSendProgram(channel: u16) callconv(.c) void {
    if (comptime !serial_console) {
        noSerialConsole("In function fnUsbSendProgram:");
        return;
    }
    if (getRegisterDataType(REGISTER_X) != dtString) {
        displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        moreInfo("In function fnUsbSendProgram:", "X is not the name of a program as a string.");
        return;
    }
    const label = findNamedLabel(registerString(REGISTER_X), GLOBAL_LABELS);
    if (label == INVALID_VARIABLE) {
        displayCalcErrorMessage(ERROR_LABEL_NOT_FOUND, ERR_REGISTER_LINE);
        moreInfo("In function fnUsbSendProgram:", "no global label has the name in X.");
        return;
    }

    usbconPoll();
    if (!hostConnected()) {
        noHost("In function fnUsbSendProgram:");
        return;
    }

    var start: ?[*]const u8 = null;
    var version: u32 = 0;
    const byteCount = programBytesOfLabel(@bitCast(label), &start, &version);
    if (byteCount == 0) {
        return;
    }
    const program = start orelse return;

    // Each line is sent in parts of at most SERCON_WRITE_MAX bytes, one usb_serial_write per part
    var part: [SERCON_WRITE_MAX]u8 = undefined;
    const header = std.mem.print(&part, "{c}#P{d} {d}\n", .{ SERCON_BYTES_CHAR, byteCount, version }) catch unreachable;
    var length: i32 = @intCast(header.len);
    setSerialIOSBI(true);
    flushPart(channel, &part, &length);
    var i: u32 = 0;
    while (i < byteCount) : (i += 1) {
        if (i % SERCON_LINE_BYTES == 0) {
            part[@intCast(length)] = SERCON_BYTES_CHAR;
            length += 1;
        }
        appendHexByte(channel, &part, &length, program[i]);
        if (i % SERCON_LINE_BYTES == SERCON_LINE_BYTES - 1 or i == byteCount - 1) {
            endLine(channel, &part, &length);
        }
    }
    setSerialIOSBI(false);
}

/// S.RCV_p: loads a program sent by S.SEND_p. The oldest line waiting on the
/// channel, 2 or 3, is its header, and the byte lines follow, each one after an
/// OK. The bytes go straight into the free program memory after the last
/// program, so there is no second copy in RAM, and the program is loaded with the
/// checks READP makes. A wrong header or line, a line that does not arrive within
/// SERCON_LINE_WAIT_MS, or a refusal by those checks shows an error, leaves the
/// program memory unchanged, and answers the PC with ERR and a reason.
pub export fn fnUsbReceiveProgram(channel: u16) callconv(.c) void {
    if (comptime !serial_console) {
        noSerialConsole("In function fnUsbReceiveProgram:");
        return;
    }
    usbconPoll();
    if (!serialConsoleEnabled("In function fnUsbReceiveProgram:")) {
        return;
    }

    // The first USIN_CHAN_SIZE + 1 bytes of tmpString take each received line; the bytes of the line go after them
    const line: [*]u8 = tmpString;
    const bytes: [*]u8 = tmpString + USIN_CHAN_SIZE + 1;
    setSerialIOSBI(true);
    const length = takeLine(channel, line);
    if (length == SERCON_LINE_DROPPED) {
        lineMissing(channel, length, "In function fnUsbReceiveProgram:", null);
        setSerialIOSBI(false);
        return;
    }
    if (length < 0) {
        setSerialIOSBI(false);
        noLineWaiting("In function fnUsbReceiveProgram:");
        return;
    }

    var position: i32 = 3;
    var byteCount: i32 = -1;
    var version: i32 = -1;
    if (length > 3 and line[0] == SERCON_BYTES_CHAR and line[1] == '#' and line[2] == 'P') {
        byteCount = lineNumber(line, &position, length);
        if (position < length and line[@intCast(position)] == ' ') {
            position += 1;
            version = lineNumber(line, &position, length);
        }
    }
    if (byteCount <= 0 or version < 0 or position != length) {
        badProgramHeader();
        refuseLine(channel, "not a program: run S.RCV");
        setSerialIOSBI(false);
        return;
    }

    const reserved: ?[*]u8 = reserveProgramBytes(@intCast(byteCount)); // Free program memory after the last program, so there is no second copy in RAM
    const program = reserved orelse {
        refuseLine(channel, "not enough program memory");
        setSerialIOSBI(false);
        return;
    };
    sendTypedLine(channel, null, "OK");
    var received: i32 = 0;
    while (received < byteCount) {
        const lineLength = waitLine(channel, line);
        if (lineLength < 0) {
            releaseProgramBytes();
            lineMissing(channel, lineLength, "In function fnUsbReceiveProgram:", "a line of the program did not come in time.");
            setSerialIOSBI(false);
            return;
        }
        const skip: i32 = if (lineLength > 0 and line[0] == SERCON_BYTES_CHAR) 1 else 0;
        const lineBytes = hexToBytes(line + @as(usize, @intCast(skip)), lineLength - skip, bytes);
        if (lineBytes <= 0 or received + lineBytes > byteCount) {
            releaseProgramBytes();
            badBytes();
            refuseLine(channel, "not the bytes of the header");
            setSerialIOSBI(false);
            return;
        }
        _ = xcopy(program + @as(usize, @intCast(received)), bytes, @intCast(lineBytes));
        received += lineBytes;
        sendTypedLine(channel, null, "OK");
    }
    if (loadProgramBytes(program, @intCast(byteCount), @intCast(version))) {
        trimProgramBytes(); // Gives back the unused part of the reserved memory, so the free memory is the same as after READP
    } else {
        releaseProgramBytes();
        refuseLine(channel, "the program is not loaded");
    }
    setSerialIOSBI(false);
}

// Host requests. While S.CON is set, the PC can send requests on
// SERCON_REQUEST_CHANNEL, one per line, and each request gets one answer line on
// the same channel:
//   SERCON_REQUEST_CHAR <n> <verb> <arguments>   and the answer   SERCON_REQUEST_CHAR <n> <answer>
// n is a number chosen by the PC; the answer repeats it, so the PC can match each
// answer to its request. The verbs are:
//   V                          answer: OK <C47 or R47> <version> <LAST_ITEM>
//   X <name> <k> <parameter>   runs the k-th item with that catalogue name ("-": the parameter of the item table). Answer: OK <lastErrorCode>
//   M <name>                   opens the softmenu with that catalogue or softmenu name, or MyMenu. Answer: OK, or NOMENU
// A name is sent as hexadecimal digits, two per byte of the calculator character
// encoding, so no byte of the name can end the line or switch the channel.
// The parameter of X is one of: a register number; @ and the name of a named
// variable; & and the name of a variable, created when it does not exist; # and
// the name of a label (a global label with that name, or else the local label A
// to L or a to l); =0 or =1, the constants 0 and 1 of a comparison.
// A request that cannot be understood gets ERR and the reason. A line on the
// channel that is not a request is kept for S.RCV and S.RCV_p, and the requests
// that come after it wait until one of those functions has taken it.

var requestBusy: bool = false; // True while a request runs, so a poll made during the request does not start another one

// Sends an answer: SERCON_REQUEST_CHAR, the request number, a space and the text.
fn requestAnswer(number: i32, text: [*:0]const u8) void {
    var part: [SERCON_WRITE_MAX]u8 = undefined;
    var length: i32 = 1;
    var head: [16]u8 = undefined;

    part[0] = SERCON_REQUEST_CHAR;
    const headText = std.mem.print(&head, "{d} ", .{number}) catch unreachable;
    for (headText) |c| {
        appendLineByte(SERCON_REQUEST_CHANNEL, &part, &length, c);
    }
    for (std.mem.span(text)) |c| {
        appendLineByte(SERCON_REQUEST_CHANNEL, &part, &length, c);
    }
    endLine(SERCON_REQUEST_CHANNEL, &part, &length);
}

// The next word of a request, ended by a 0 byte written over the space after it;
// text moves past it and past the spaces that follow.
fn requestWord(text: *[*]u8) [*:0]u8 {
    const word = text.*;
    var length: usize = 0;
    while (word[length] != 0 and word[length] != ' ') {
        length += 1;
    }
    text.* = word + length;
    while (text.*[0] == ' ') {
        text.*[0] = 0;
        text.* += 1;
    }
    return word[0..length :0].ptr;
}

// Converts a name given in hexadecimal digits, two per byte, into bytes in the
// same buffer. False when the number of digits is odd, a character is not a
// hexadecimal digit, or the name is longer than 48 bytes.
fn requestHexName(name: [*:0]u8) bool {
    const length = strlen(name);
    if (length == 0 or length % 2 != 0 or length > 96) {
        return false;
    }
    var i: usize = 0;
    while (i < length) : (i += 2) {
        const high = hexValue(name[i]);
        const low = hexValue(name[i + 1]);
        if (high < 0 or low < 0) {
            return false;
        }
        name[i / 2] = @intCast(high * 16 + low);
    }
    name[length / 2] = 0;
    return true;
}

// A decimal number of a request, or -1 when there is no digit, a character is not
// a digit, or the number is over 65535.
fn requestNumber(word: [*:0]const u8) i32 {
    var position: i32 = 0;
    const length: i32 = @intCast(strlen(word));
    const number = lineNumber(word, &position, length);
    return if (position == length) number else -1;
}

// Sends the answer OK with the last error code, as it is after a key press.
fn requestAnswerError(number: i32) void {
    var text: [16]u8 = undefined;
    const answer = std.mem.printSentinel(&text, "OK {d}", .{lastErrorCode}, 0) catch unreachable;
    requestAnswer(number, answer.ptr);
}

// The register of a request: a number, '@' and a variable name, or '&' and the
// name of a variable that is created when it does not exist; -1 otherwise.
fn requestRegister(word: [*:0]u8) i32 {
    if (word[0] == '@' or word[0] == '&') {
        if (!requestHexName(word + 1)) {
            return -1;
        }
        const regist = if (word[0] == '&') findOrAllocateNamedVariable(word + 1) else findNamedVariable(word + 1);
        return if (regist == INVALID_VARIABLE) -1 else regist;
    }
    return requestNumber(word);
}

// The label for a parameter '#' and a name: the global label with that name, or
// else the local label A to L or a to l; -1 otherwise.
fn requestLabel(name: [*:0]u8) i32 {
    if (!requestHexName(name)) {
        return -1;
    }
    const label = findNamedLabel(name, STRING_LABEL_VARIABLE);
    if (label != INVALID_VARIABLE) {
        return label;
    }
    if (name[1] == 0 and name[0] >= 'A' and name[0] <= 'L') {
        return 100 + @as(i32, name[0] - 'A');
    }
    if (name[1] == 0 and name[0] >= 'a' and name[0] <= 'l') {
        return FIRST_LC_LOCAL_LABEL + @as(i32, name[0] - 'a');
    }
    return -1;
}

fn isWord(word: [*:0]const u8, text: [*:0]const u8) bool {
    return strcmp(word, text) == 0;
}

// The request X: runs the k-th item with a catalogue name, with the parameter
// given in the item table, a register, a variable, a label or the constant 0 or 1.
fn requestRunItem(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const name = requestWord(&arguments);
    var ordinal = requestNumber(requestWord(&arguments));
    const parameter = requestWord(&arguments);
    var param: i32 = if (isWord(parameter, "-")) -2 else if (parameter[0] == '#') requestLabel(parameter + 1) else requestRegister(parameter);

    if (isWord(parameter, "=0") or isWord(parameter, "=1")) { // The constant 0 or 1, as used by a comparison
        _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
        if (parameter[1] == '0') {
            _ = decQuadZero(registerReal34(TEMP_REGISTER_1));
        } else {
            _ = decQuadFromInt32(registerReal34(TEMP_REGISTER_1), 1);
        }
        param = TEMP_REGISTER_1;
    }

    if (param == -1 and (parameter[0] == '#' or parameter[0] == '@')) {
        requestAnswer(number, if (parameter[0] == '#') "ERR label not found" else "ERR undefined variable");
        return;
    }
    if (!requestHexName(name) or ordinal < 1 or param == -1) {
        requestAnswer(number, "ERR X takes a name in hexadecimal digits, its occurrence from 1, and a parameter, a variable, a label or -");
        return;
    }
    var item: i16 = 1;
    while (item < LAST_ITEM) : (item += 1) {
        const entry = &indexOfItems[@intCast(item)];
        if (strcmp(&entry.itemCatalogName, name) == 0) {
            ordinal -= 1;
            if (ordinal == 0) {
                if (@intFromPtr(entry.func) == @intFromPtr(&itemToBeCoded)) {
                    requestAnswer(number, "ERR the item is not in this build");
                    return;
                }
                lastErrorCode = ERROR_NONE; // Clears the error shown, as a key press does
                reallyRunFunction(item, if (param == -2) entry.param else @intCast(param));
                refreshScreen(220);
                requestAnswerError(number);
                return;
            }
        }
    }
    requestAnswer(number, "ERR no item of that name");
}

// The request M: opens the softmenu with a catalogue or softmenu name, or MyMenu.
fn requestMenu(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const name = requestWord(&arguments);

    if (!requestHexName(name)) {
        requestAnswer(number, "ERR M takes a menu name in hexadecimal digits");
        return;
    }
    if (compareString(name, "MyMenu", CMP_NAME) == 0 or compareString(name, "MyM", CMP_NAME) == 0) {
        fnBaseMenu(0);
        refreshScreen(230);
        requestAnswer(number, "OK");
        return;
    }
    var i: usize = 0;
    while (softmenu[i].menuItem != 0) : (i += 1) {
        const menuItem = softmenu[i].menuItem;
        const entry = &indexOfItems[@intCast(-@as(i32, menuItem))];
        const softmenuName: [*c]const u8 = &entry.itemSoftmenuName;
        if (compareString(name, &entry.itemCatalogName, CMP_NAME) == 0 or (softmenuName[0] != 0 and compareString(name, softmenuName, CMP_NAME) == 0)) {
            showSoftmenu(menuItem);
            refreshScreen(231);
            requestAnswer(number, "OK");
            return;
        }
    }
    requestAnswer(number, "NOMENU");
}

// The host requests of t47 --remote, taken with V, X and M while the system flag T47
// is set as well as S.CON:
//   P <name>                   XEQ of the global label of that name: OK <lastErrorCode> when the program stops, or NOLABEL
//   N <keys>                   number entry: the digits, '.', 'E' and 'C' for CHS, as the keys would give them, then the entry closes: OK
//   R <register>               OK <lines>, then the value as SERCON_TYPED_CHAR lines, the matrix elements after it
//   S <register> <typed line>  stores a value; for a matrix each element line follows, after the SERCON_TYPED_CHAR OK of the line before: OK
//   F <flag> [0 or 1]          gives or sets a system flag: OK <0 or 1>
//   T                          OK <calcMode> <programRunStop> <lastErrorCode>
//   G                          loads a program: the line after the request is the header of S.SENDp, and S.RCVp takes it and its lines, each
//                              one after an OK, as from S.RCVp 3: OK <lastErrorCode>
//   D                          the screen as SNAP takes it: OK 240 <0, or 1 with 8 stack levels>, then the screen rows as SERCON_BYTES_CHAR
//                              lines, the 50 bytes lcd_line_addr gives for rows 0 to 239, then the stack from X to T or D: for each register
//                              a SERCON_TYPED_CHAR line # and its count of lines, and these lines as R sends them
//   K <key>                    a key pressed and released: F1 to F6, f, g, or the key number 00 to 36: OK <lastErrorCode>, when a program it
//                              starts stops
//   H <key> <ms> <0 or 1>      a key held for ms milliseconds, F1 to F6 or 00 to 36: OK <lastErrorCode> 0; with 1 the screen and the stack
//                              while the key is still down: OK <lastErrorCode> 240 <0 or 1>, and the lines of D after it
//   Q                          OK and X as the display shows it, in hexadecimal digits; OK alone for an X that is not a real
//   Z                          RESET, confirmed: doFnReset keeps S.CON and T47, so the link stays and OK is sent on it
//   I <name>                   the file name the next file function takes in place of its file chooser, in the folder of that chooser when
//                              the name has no folder: OK
// A register of R and S is a number, @ and the name of a named variable, or & and the
// name of a variable created when it is not there.

var t47PendingNumber: i32 = -1; // The request P whose program is running: answered when it stops

fn t47ProgramRuns() bool {
    return programRunStop == PGM_RUNNING or programRunStop == PGM_PAUSED;
}

// Sends an answer made of a format and its values.
fn requestAnswerFmt(number: i32, comptime format: []const u8, values: anytype) void {
    var text: [64]u8 = undefined;
    const answer = std.mem.printSentinel(&text, format, values, 0) catch unreachable;
    requestAnswer(number, answer.ptr);
}

fn t47RunLabel(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const name = requestWord(&arguments);

    if (!requestHexName(name)) {
        requestAnswer(number, "ERR P takes a label name in hexadecimal digits");
        return;
    }
    const label = findNamedLabel(name, STRING_LABEL_VARIABLE);
    if (label == INVALID_VARIABLE) {
        requestAnswer(number, "NOLABEL");
        return;
    }
    dynamicMenuItem = -1;
    lastErrorCode = ERROR_NONE;
    reallyRunFunction(ITM_XEQ, @bitCast(label));
    if (t47ProgramRuns()) {
        t47PendingNumber = number; // The program runs from the main event cycle: serialConsoleRequestPoll answers when it stops
        return;
    }
    refreshScreen(221);
    requestAnswerError(number);
}

fn requestNumberEntry(number: i32, keys: [*:0]const u8) void {
    if (temporaryInformation != TI_NO_INFO) { // As a digit key clears the temporary information
        temporaryInformation = TI_NO_INFO;
        screenUpdatingMode = SCRUPD_AUTO;
    }
    for (std.mem.span(keys)) |key| {
        addItemToNimBuffer(switch (key) {
            '0'...'9' => ITM_0 + @as(i16, key - '0'),
            '.' => ITM_PERIOD,
            'E' => ITM_EXPONENT,
            'C' => ITM_CHS,
            else => {
                requestAnswer(number, "ERR N takes the keys 0 to 9, '.', E and C");
                return;
            },
        });
    }
    closeNim();
    refreshScreen(222);
    requestAnswer(number, "OK");
}

// The count of lines t47SendValue sends for a register: the value line, and a line
// for each element of a matrix.
fn t47ValueLines(regist: calcRegister_t) u32 {
    const dataType = getRegisterDataType(regist);
    if (dataType == dtReal34Matrix or dataType == dtComplex34Matrix) {
        const header = registerMatrixHeader(regist);
        return 1 + @as(u32, header.matrixRows) * header.matrixColumns;
    }
    return 1;
}

// Sends a register as S.SEND sends it: the type and value line, then the element
// lines of a matrix.
fn t47SendValue(regist: calcRegister_t) void {
    var value: [*c]const u8 = null;
    const tag = registerToTypedLine(regist, &value);
    const elements = t47ValueLines(regist) - 1;

    sendTypedLine(SERCON_REQUEST_CHANNEL, std.mem.span(tag), std.mem.span(value));
    var i: u32 = 0;
    while (i < elements) : (i += 1) {
        var element: [100]u8 = undefined;
        matrixElementToTypedLine(regist, i, &element);
        sendTypedLine(SERCON_REQUEST_CHANNEL, null, std.mem.sliceTo(&element, 0));
    }
}

// Sends the 240 screen rows, as lcd_line_addr gives them, each a SERCON_BYTES_CHAR
// line of 100 hexadecimal digits.
fn t47SendScreen() void {
    var part: [SERCON_WRITE_MAX]u8 = undefined;

    for (0..SCREEN_HEIGHT) |row| {
        const bytes = rom.lcd_line_addr(@intCast(row))[0 .. SCREEN_WIDTH / 8];
        var length: i32 = 1;
        part[0] = SERCON_BYTES_CHAR;
        for (bytes) |byte| {
            appendHexByte(SERCON_REQUEST_CHANNEL, &part, &length, byte);
        }
        endLine(SERCON_REQUEST_CHANNEL, &part, &length);
    }
}

// Sends what SNAP captures: the screen, refreshed first as fnSNAP refreshes it, then
// the stack from X to T, or to D with 8 levels. errorCode is the error code for the
// answer of H, or null for the answer of D.
fn t47SendSnap(number: i32, errorCode: ?u8) void {
    const last = if (getSystemFlag(FLAG_SSIZE8)) REGISTER_D else REGISTER_T;
    const eightLevels = @intFromBool(last == REGISTER_D);

    if (!screenHoldsDrawnPixels) { // As fnSNAP: a SHOW page is drawn again, any other screen refreshed, a screen a program drew kept
        if (currentMenu() == -MNU_SHOW and temporaryInformation != TI_WHO) {
            recallShowStatus();
            fnC47Show(ITM_NOP);
        } else {
            if (temporaryInformation != TI_SHOWNOTHING) {
                screenUpdatingMode = SCRUPD_AUTO;
            }
            refreshScreen(233);
        }
    }
    if (errorCode) |code| {
        requestAnswerFmt(number, "OK {d} {d} {d}", .{ code, SCREEN_HEIGHT, eightLevels });
    } else {
        requestAnswerFmt(number, "OK {d} {d}", .{ SCREEN_HEIGHT, eightLevels });
    }
    t47SendScreen();
    var regist = REGISTER_X;
    while (regist <= last) : (regist += 1) {
        var count: [16]u8 = undefined;
        sendTypedLine(SERCON_REQUEST_CHANNEL, null, std.mem.print(&count, "#{d}", .{t47ValueLines(regist)}) catch unreachable);
        t47SendValue(regist);
    }
}

const T47Key = enum { function, number };

// The key of a request K or H: "1" to "6" for F1 to F6, or the key number "00" to
// "36"; null for no key. The key functions take a pointer to key.
fn t47Key(wordZ: [*:0]const u8, key: *[2:0]u8) ?T47Key {
    const word = std.mem.span(wordZ);
    if (word.len != 2) return null;

    if (word[0] == 'F' and word[1] >= '1' and word[1] <= '6') {
        key.* = .{ word[1], 0 };
        return .function;
    }
    if (word[0] >= '0' and word[0] <= '3' and word[1] >= '0' and word[1] <= '9' and (word[0] - '0') * 10 + (word[1] - '0') <= 36) {
        key.* = .{ word[0], word[1] };
        return .number;
    }
    return null;
}

var t47PressedKey: [2:0]u8 = @splat(0); // The key functions keep a pointer to it
var t47HeldKey: [2:0]u8 = @splat(0);

fn t47Press(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const word = requestWord(&arguments);

    if (isWord(word, "f") or isWord(word, "g")) {
        if (word[0] == 'f') {
            shiftF = !shiftF;
            shiftG = shiftG and !shiftF;
        } else {
            shiftG = !shiftG;
            shiftF = shiftF and !shiftG;
        }
        refreshScreen(227);
        requestAnswer(number, "OK 0");
        return;
    }
    const key = t47Key(word, &t47PressedKey) orelse {
        requestAnswer(number, "ERR K takes F1 to F6, f, g, or a key number 00 to 36");
        return;
    };
    if (std.mem.eql(u8, &t47PressedKey, "32")) {
        clearKeyBuffer(); // else an R/S that PUTK left in the key buffer starts the program again after this EXIT
    }
    lastErrorCode = ERROR_NONE;
    switch (key) {
        .function => btnFnClicked(null, &t47PressedKey),
        .number => btnClicked(null, &t47PressedKey),
    }
    if (t47ProgramRuns()) {
        t47PendingNumber = number; // R/S or XEQ started a program: serialConsoleRequestPoll answers when it stops
        return;
    }
    refreshScreen(228);
    requestAnswerError(number);
}

var t47TimersConfigured: bool = false;

// A headless simulator never installs the timers of its GTK main, which the long
// press needs.
fn t47ConfigureTimers() void {
    if (!headlessMode or t47TimersConfigured) return;

    fnTimerReset();
    const timers = [_]struct { nr: u8, func: *const TimerFn, param: u16 }{
        .{ .nr = 0, .func = &refreshFn, .param = 0 }, // TO_FG_LONG
        .{ .nr = 1, .func = &refreshFn, .param = 1 }, // TO_CL_LONG
        .{ .nr = 2, .func = &refreshFn, .param = 2 }, // TO_FG_TIMR
        .{ .nr = 3, .func = &refreshFn, .param = 3 }, // TO_FN_LONG
        .{ .nr = 4, .func = &execFnTimeout, .param = 0 }, // TO_FN_EXEC
        .{ .nr = 5, .func = &shiftCutoff, .param = 5 }, // TO_3S_CTFF
        .{ .nr = 6, .func = &fnTimerDummy1, .param = 6 }, // TO_CL_DROP
        .{ .nr = 8, .func = &execTimerApp, .param = 0 }, // TO_TIMER_APP
        .{ .nr = 9, .func = &refreshFn, .param = 9 }, // TO_ASM_ACTIVE
    };
    for (timers) |timer| {
        fnTimerConfig(timer.nr, timer.func, timer.param);
    }
    t47TimersConfigured = true;
}

fn t47Hold(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const key = t47Key(requestWord(&arguments), &t47HeldKey);
    const ms = requestNumber(requestWord(&arguments));
    const snap = requestWord(&arguments);

    if (key == null or ms < 0 or (!isWord(snap, "0") and !isWord(snap, "1"))) {
        requestAnswer(number, "ERR H takes F1 to F6 or a key number 00 to 36, the milliseconds, and 0 or 1");
        return;
    }
    if (comptime !dmcp_build) t47ConfigureTimers();
    lastErrorCode = ERROR_NONE;
    switch (key.?) {
        .function => btnFnPressed(&t47HeldKey),
        .number => btnPressed(&t47HeldKey),
    }
    var elapsed: u32 = 0;
    while (elapsed < ms) : (elapsed += 5) { // The timers of the long press run here, as the key wait of the main event cycle runs them
        rom.sys_delay(5);
        refreshTimer();
        if (comptime !dmcp_build) {
            if (elapsed % SCREEN_REFRESH_PERIOD == 0) {
                refreshLcd();
            }
        }
        usbconPoll();
    }
    if (snap[0] == '1') {
        t47SendSnap(number, lastErrorCode);
    } else {
        requestAnswerFmt(number, "OK {d} 0", .{lastErrorCode});
    }
    switch (key.?) {
        .function => btnFnReleased(&t47HeldKey),
        .number => btnReleased(&t47HeldKey),
    }
    if (!t47ProgramRuns()) {
        refreshScreen(229);
    }
}

fn t47FileName(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const name = requestWord(&arguments);

    if (!requestHexName(name)) { // At most 48 bytes, which every hal/io.c holds
        requestAnswer(number, "ERR I takes a file name in hexadecimal digits, of up to 48 bytes");
        return;
    }
    _ = strcpy(ioFileNameOverride, name);
    requestAnswer(number, "OK");
}

fn t47DisplayedX(number: i32) void {
    var text: [4 + 2 * DISPLAY_VALUE_LEN]u8 = undefined;
    var length: usize = 2;

    text[0..2].* = "OK".*;
    if (getRegisterDataType(REGISTER_X) == dtReal34) { // As disprealx of t47: only a real X fills displayValueX
        const savedTemporaryInformation = temporaryInformation;
        temporaryInformation = TI_NO_INFO;
        updateDisplayValueX = true;
        displayValueX[0] = 0;
        refreshRegisterLine(REGISTER_X);
        updateDisplayValueX = false;
        temporaryInformation = savedTemporaryInformation;
        text[2] = ' ';
        length = 3;
        for (std.mem.sliceTo(&displayValueX, 0)) |c| {
            if (length >= text.len - 3) break;
            text[length] = hexDigit[c >> 4];
            text[length + 1] = hexDigit[c & 0x0f];
            length += 2;
        }
        refreshScreen(232);
    }
    text[length] = 0;
    requestAnswer(number, text[0..length :0].ptr);
}

// The register of a request R or S; null when the request was refused.
fn t47Register(number: i32, word: [*:0]u8) ?calcRegister_t {
    const named = word[0] == '@';
    const regist = requestRegister(word);

    if (regist < 0 or !regInRange(@intCast(regist))) {
        requestAnswer(number, if (named) "ERR undefined variable" else "ERR no register of that number");
        return null;
    }
    return @intCast(regist);
}

fn t47Recall(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const regist = t47Register(number, requestWord(&arguments)) orelse return;

    requestAnswerFmt(number, "OK {d}", .{t47ValueLines(regist)});
    t47SendValue(regist);
}

fn t47Store(number: i32, argumentsIn: [*]u8, line: [*]u8) void {
    var arguments = argumentsIn;
    const regist = t47Register(number, requestWord(&arguments)) orelse return;
    var joined: ?[*]u8 = null; // A value too long for one request line, joined from the parts after its #L header, in C47 memory
    defer if (joined) |bytes| freeC47Blocks(bytes, toBlocks(SERCON_JOIN_MAX + 1));

    if (arguments[0] == '#' and arguments[1] == 'L') { // The value follows as the parts of a long line, joined as fnUsbReceive joins a long line for S.RCV
        const headerLength = strlen(arguments);
        std.mem.copyForwards(u8, line[1..][0 .. headerLength + 1], arguments[0 .. headerLength + 1]);
        line[0] = SERCON_TYPED_CHAR;
        var joinedLength: i32 = 0;
        heldSkip = true;
        joined = joinLine(SERCON_REQUEST_CHANNEL, line, @intCast(headerLength + 1), &joinedLength);
        heldSkip = false;
        arguments = joined orelse return;
    }
    var elements: u32 = 0;
    if (!typedLineToRegister(TEMP_REGISTER_1, arguments, &elements)) {
        clearTempRegister();
        requestAnswer(number, "ERR the value is not a type tag of the state file and its value");
        return;
    }
    var i: u32 = 0;
    while (i < elements) : (i += 1) {
        sendTypedLine(SERCON_REQUEST_CHANNEL, null, "OK");
        heldSkip = true;
        const length = waitLine(SERCON_REQUEST_CHANNEL, line);
        heldSkip = false;
        if (length < 0) {
            clearTempRegister();
            requestAnswer(number, "ERR a matrix element line did not come in time");
            return;
        }
        typedLineToMatrixElement(TEMP_REGISTER_1, i, typedLineText(line));
    }
    copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);
    clearTempRegister();
    refreshScreen(223);
    requestAnswer(number, "OK");
}

fn t47Flag(number: i32, argumentsIn: [*]u8) void {
    var arguments = argumentsIn;
    const flag = requestNumber(requestWord(&arguments));
    const value = requestWord(&arguments);

    if (flag < 0) {
        requestAnswer(number, "ERR no flag of that number");
        return;
    }
    if (isWord(value, "1")) {
        setSystemFlag(@intCast(flag));
    } else if (isWord(value, "0")) {
        clearSystemFlag(@intCast(flag));
    } else if (value[0] != 0) {
        requestAnswer(number, "ERR F takes 0 or 1");
        return;
    }
    refreshScreen(224);
    requestAnswer(number, if (getSystemFlag(flag)) "OK 1" else "OK 0");
}

fn t47LoadProgram(number: i32) void {
    const start = getUptimeMs();
    while (usbSerialIoctl(SERIO_LINE_READY, SERCON_REQUEST_CHANNEL) <= 0 and getUptimeMs() -% start <= SERCON_LINE_WAIT_MS) { // The header can come after the request
        if (comptime dmcp_build) {
            rom.sys_delay(1);
        }
        usbconPoll();
    }
    lastErrorCode = ERROR_NONE;
    heldSkip = true;
    fnUsbReceiveProgram(SERCON_REQUEST_CHANNEL);
    heldSkip = false;
    refreshScreen(226);
    requestAnswerError(number);
}

// Runs a request of t47 --remote other than V, X and M. line is the request line,
// for the element lines S stores.
fn t47Request(number: i32, verb: [*:0]const u8, textIn: [*]u8, line: [*]u8) void {
    var text = textIn;

    if (verb[0] == 0 or verb[1] != 0) {
        requestAnswer(number, "ERR unknown request");
        return;
    }
    switch (verb[0]) {
        'P' => t47RunLabel(number, text),
        'N' => requestNumberEntry(number, requestWord(&text)),
        'R' => t47Recall(number, text),
        'S' => t47Store(number, text, line),
        'F' => t47Flag(number, text),
        'G' => t47LoadProgram(number),
        'D' => t47SendSnap(number, null),
        'K' => t47Press(number, text),
        'H' => t47Hold(number, text),
        'Q' => t47DisplayedX(number),
        'I' => t47FileName(number, text),
        'T' => requestAnswerFmt(number, "OK {d} {d} {d}", .{ calcMode, programRunStop, lastErrorCode }),
        'Z' => {
            doFnReset(CONFIRMED, false); // S.CON and T47 are set, so doFnReset sets them again and the answer goes out on the same link
            requestAnswer(number, "OK");
        },
        else => requestAnswer(number, "ERR unknown request"),
    }
}

// Runs one request line: SERCON_REQUEST_CHAR, the number, the verb and its
// arguments, converted in the same buffer. The verbs are V, X and M, and those of
// t47 --remote while T47 is set.
fn hostRequest(line: [*]u8) void {
    var text: [*]u8 = line + 1;
    const number = requestNumber(requestWord(&text));
    const verb = requestWord(&text);
    var answer: [64]u8 = undefined;

    if (number < 0) {
        return; // Without a request number there is no way to answer
    }
    if (isWord(verb, "V")) {
        const reply = std.mem.printSentinel(&answer, "OK {s} {s} {d}", .{ if (isR47FAM()) "R47" else "C47", build_options.version_short, LAST_ITEM }, 0) catch unreachable;
        requestAnswer(number, reply.ptr);
    } else if (isWord(verb, "X")) {
        requestRunItem(number, text);
    } else if (isWord(verb, "M")) {
        requestMenu(number, text);
    } else if (getSystemFlag(FLAG_T47)) {
        t47Request(number, verb, text, line);
    } else {
        requestAnswer(number, "ERR unknown request");
    }
}

/// The longest wait for a key, in ms, while requests from the PC are answered, and 0
/// while they are not.
///
/// With S.CON set and the USB cable in (SERIO_IS_ACTIVE), it is
/// SERCON_REQUEST_POLL_MS when a host has the port open (SERIO_IS_CONNECTED), and
/// SERCON_IDLE_POLL_MS otherwise, so that the first request of a host is answered
/// within that time. The wait for a key then ends at least that often, and
/// serialConsoleRequestPoll runs. Neither wait restarts the auto-off time: an idle
/// calculator powers off with the cable in.
pub export fn serialConsoleRequestWake() callconv(.c) u32 {
    if (comptime serial_console) {
        if (!getSystemFlag(FLAG_SERCON) or usbSerialIoctl(SERIO_IS_ACTIVE, SER_IOCTL_READ) != 1) {
            return 0;
        }
        return if (usbSerialIoctl(SERIO_IS_CONNECTED, SER_IOCTL_READ) == 1) SERCON_REQUEST_POLL_MS else SERCON_IDLE_POLL_MS;
    }
    return 0;
}

var requestLine: [USIN_CHAN_SIZE + 1]u8 = undefined; // The request; not in tmpString, because findNamedLabel writes to tmpString while it searches for a label

/// Takes the requests waiting on SERCON_REQUEST_CHANNEL, runs them, and answers each
/// one on the same channel. It is called from program_main
/// while the calculator waits for a key, never while a program runs. A line that
/// is not a request is kept for S.RCV and S.RCV_p, up to SERCON_HELD_LINES lines,
/// and the requests after it are still answered. When SERCON_HELD_LINES lines
/// are kept, no request is taken until S.RCV or S.RCV_p takes one of them, or
/// S.CON is cleared.
pub export fn serialConsoleRequestPoll() callconv(.c) void {
    if (comptime serial_console) {
        if (!getSystemFlag(FLAG_SERCON)) {
            heldCount = 0; // S.CON is off: the lines kept for S.RCV and S.RCV_p are dropped, and requests are answered again when S.CON is set
        }
        if (!requestBusy and t47PendingNumber >= 0) {
            if (!getSystemFlag(FLAG_T47) or !getSystemFlag(FLAG_SERCON)) {
                t47PendingNumber = -1; // T47 cleared while the program of a request P ran: its answer is not sent later, when T47 is set again
            } else if (t47ProgramRuns()) {
                return; // No other request while the program of a request P or K runs
            } else {
                requestBusy = true;
                refreshScreen(225);
                requestAnswerError(t47PendingNumber);
                t47PendingNumber = -1;
                requestBusy = false;
                return;
            }
        }
        if (requestBusy or heldCount == SERCON_HELD_LINES or programRunStop == PGM_RUNNING or serialConsoleRequestWake() == 0) {
            return;
        }
        requestBusy = true;
        while (getSystemFlag(FLAG_SERCON) and heldCount < SERCON_HELD_LINES) {
            const length = readFifoLine(SERCON_REQUEST_CHANNEL, &requestLine);
            if (length == -1) {
                break;
            }
            if (length > 0 and requestLine[0] == SERCON_REQUEST_CHAR) {
                hostRequest(&requestLine);
                rom.reset_auto_off(); // An answered request restarts the auto-off time, as a key does
                if (t47PendingNumber >= 0) {
                    break; // The program of a request P or K runs: the next requests wait for its answer
                }
            } else { // A line for S.RCV or S.RCV_p, or a dropped-line report: kept for them, after the lines already kept
                const slot = (heldFirst + heldCount) % SERCON_HELD_LINES;
                if (length >= 0) {
                    _ = xcopy(&heldLine[slot], &requestLine, @intCast(length + 1));
                }
                heldLength[slot] = length;
                heldCount += 1;
            }
        }
        requestBusy = false;
    }
}
