// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/browsers/fontBrowser.c: initFontBrowser (computes the
// glyph-row table from the four fonts) and fontBrowser (the on-screen font
// browser application). This is a faithful, line-by-line port of the C.
// fontBrowser.c's OPTION_FONTBROWSER guard compiles the browser body out of the
// old-HW single-file DM42 build. defines.h leaves the option defined for every
// target z47 builds (the host, DMCP5 and the DMCP packages), so the code is
// always present here. The
// font_t flexible-array glyph table is reached via a typed pointer at the
// struct's glyphs offset; min()/max() are reproduced inline. The PC_BUILD
// overflow self-check (printf + exit) is host-only, gated on !dmcp_build.
//
// fontBrowser.c is not reachable from the testSuite; verification is by
// build/link across every target plus the boundary gates.

const std = @import("std");
const frontier_build_options = @import("frontier_build_options");
const abi = @import("abi");
const frontier_char_string = @import("../display/text/char_string.zig");
const frontier_screen = @import("../display/screen.zig");
const dmcp_build: bool = frontier_build_options.dmcp_build;
const glyph_row_table: bool = frontier_build_options.glyph_row_table;

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const videoMode_t = c_int;

// glyph_t — natural C ABI layout (charCode first). Only charCode is read; the
// rest matters for the element stride of the glyphs[] array.
const glyph_t = abi.Glyph;
const font_t = abi.Font;
fn glyphsOf(font: *const font_t) [*]const glyph_t {
    return &font.glyphs;
}

// ---------------------------------------------------------------------------
// Constants / enum values (verified against defines.h / typeDefinitions.h)
// ---------------------------------------------------------------------------
const CM_FONT_BROWSER: u8 = 7;
const FLAG_ALPHA: c_uint = 0x800e;
const FLAG_BOLD: c_uint = 0x8069;
const vmNormal: videoMode_t = 0;

const NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN: u16 = 5;
const NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN: u16 = 8;
const NUMBER_OF_GLYPH_ROWS: usize = 328; // defines.h; sizes the shared glyphRow[] global
const NUMERIC_FONT_HEIGHT: u16 = 36;
const STANDARD_FONT_HEIGHT: u16 = 22;
const SCREEN_WIDTH: i16 = 400;

// STD arrow byte sequences (fonts.h).
const STD_UP_ARROW = "\xa1\x91";
const STD_DOWN_ARROW = "\xa1\x93";

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------
extern var numScreensStandardFont: u8;
extern var numScreensNumericFont: u8;
extern var numScreensNumericFontBold: u8;
extern var numScreensTinyFont: u8;
extern var currentFntScr: u8;
extern var numLinesNumericFont: u8;
extern var numLinesNumericFontBold: u8;
extern var numLinesStandardFont: u8;
extern var numLinesTinyFont: u8;
extern var glyphRow: [NUMBER_OF_GLYPH_ROWS]u16;
extern var previousCalcMode: u8;
extern var calcMode: u8;
extern var hourGlassIconEnabled: bool;
extern var tmpString: [*c]u8;

extern const numericFont: font_t;
extern const numericFontBold: font_t;
extern const standardFont: font_t;
extern const tinyFont: font_t;

// ---------------------------------------------------------------------------
// Function externs
// ---------------------------------------------------------------------------

extern fn sprintf(buf: [*c]u8, fmt: [*:0]const u8, ...) c_int;
extern fn printf(fmt: [*:0]const u8, ...) c_int;
extern fn exit(status: c_int) noreturn;
extern fn getSystemFlag(sf: i32) bool;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(flag: c_uint) void;

// ---------------------------------------------------------------------------
// Inline wrappers (the C macros)
// ---------------------------------------------------------------------------
fn minU16(a: u16, b: u16) u16 {
    return if (a < b) a else b;
}

// glyphRow[line]. The DM42 has no SRAM2 left for the 656 bytes of the table the C
// keeps, so a build without it finds the row in the fonts again: they are
// constant, and one pass over them gives the rows in the order initFontBrowser
// counts them.
fn glyphRowAt(line: u16) u16 {
    if (comptime glyph_row_table) return glyphRow[line];

    var linesBefore = line;
    for ([_]*const font_t{ &numericFont, &numericFontBold, &standardFont, &tinyFont }) |font| {
        var previous: ?u16 = null;
        for (glyphsOf(font)[0..font.numberOfGlyphs]) |glyph| {
            const row = glyph.charCode & 0xfff0;
            if (row == previous) continue;
            if (linesBefore == 0) return row;
            linesBefore -= 1;
            previous = row;
        }
    }
    unreachable; // the browser asks for lines below the four counts only
}

// ===========================================================================
// initFontBrowser
// ===========================================================================
pub export fn initFontBrowser() callconv(.c) void {
    var g: u16 = undefined;

    numLinesNumericFont = 0;
    g = 0;
    while (g < numericFont.numberOfGlyphs) {
        const row = glyphsOf(&numericFont)[g].charCode & 0xfff0;
        if (comptime glyph_row_table) glyphRow[numLinesNumericFont] = row;
        while (g < numericFont.numberOfGlyphs and ((glyphsOf(&numericFont)[g].charCode & 0xfff0) == row)) {
            g += 1;
        }
        numLinesNumericFont += 1;
    }

    numScreensNumericFont = @intCast(numLinesNumericFont / NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN);
    if (numLinesNumericFont % NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN != 0) {
        numScreensNumericFont += 1;
    }

    numLinesNumericFontBold = 0;
    g = 0;
    while (g < numericFontBold.numberOfGlyphs) {
        const row = glyphsOf(&numericFontBold)[g].charCode & 0xfff0;
        if (comptime glyph_row_table) glyphRow[@as(usize, numLinesNumericFont) + numLinesNumericFontBold] = row;
        while (g < numericFontBold.numberOfGlyphs and ((glyphsOf(&numericFontBold)[g].charCode & 0xfff0) == row)) {
            g += 1;
        }
        numLinesNumericFontBold += 1;
    }

    numScreensNumericFontBold = @intCast(numLinesNumericFontBold / NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN);
    if (numLinesNumericFontBold % NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN != 0) {
        numScreensNumericFontBold += 1;
    }

    numLinesStandardFont = 0;
    g = 0;
    while (g < standardFont.numberOfGlyphs) {
        const row = glyphsOf(&standardFont)[g].charCode & 0xfff0;
        if (comptime glyph_row_table) glyphRow[@as(usize, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont] = row;
        while (g < standardFont.numberOfGlyphs and ((glyphsOf(&standardFont)[g].charCode & 0xfff0) == row)) {
            g += 1;
        }
        numLinesStandardFont += 1;
    }

    numScreensStandardFont = @intCast(numLinesStandardFont / NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN);
    if (numLinesStandardFont % NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN != 0) {
        numScreensStandardFont += 1;
    }

    numLinesTinyFont = 0;
    g = 0;
    while (g < tinyFont.numberOfGlyphs) {
        const row = glyphsOf(&tinyFont)[g].charCode & 0xfff0;
        if (comptime glyph_row_table) glyphRow[@as(usize, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont + numLinesTinyFont] = row;
        while (g < tinyFont.numberOfGlyphs and ((glyphsOf(&tinyFont)[g].charCode & 0xfff0) == row)) {
            g += 1;
        }
        numLinesTinyFont += 1;
    }

    numScreensTinyFont = @intCast(numLinesTinyFont / NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN);
    if (numLinesTinyFont % NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN != 0) {
        numScreensTinyFont += 1;
    }

    currentFntScr = 1;

    if (comptime !dmcp_build) { // PC_BUILD
        if (@as(u16, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont + numLinesTinyFont > NUMBER_OF_GLYPH_ROWS) {
            _ = printf("In file defines.h NUMBER_OF_GLYPH_ROWS must be increased from %d to %d\n", @as(c_int, NUMBER_OF_GLYPH_ROWS), @as(c_int, @as(u16, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont + numLinesTinyFont));
            exit(@bitCast(@as(c_int, -1)));
        }
    }
}

// ===========================================================================
// fontBrowser
// ===========================================================================
pub export fn fontBrowser(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;

    var x: u16 = undefined;
    var y: u16 = undefined;
    var first: u16 = undefined;

    hourGlassIconEnabled = false;

    if (calcMode != CM_FONT_BROWSER) {
        previousCalcMode = calcMode;
        calcMode = CM_FONT_BROWSER;
        clearSystemFlag(FLAG_ALPHA);
        return;
    }

    if (currentFntScr >= 1 and currentFntScr <= numScreensNumericFont) { // Numeric font
        x = 0;
        while (x <= 9) : (x += 1) {
            _ = frontier_screen.showGlyphCode('0' + x, &standardFont, 50 + 20 * x, 20, vmNormal, @intFromBool(false), @intFromBool(false), @intFromBool(false));
        }
        x = 0;
        while (x <= 5) : (x += 1) {
            _ = frontier_screen.showGlyphCode('A' + x, &standardFont, 50 + 200 + 20 * x, 20, vmNormal, @intFromBool(false), @intFromBool(false), @intFromBool(false));
        }

        const mem = getSystemFlag(FLAG_BOLD); // Prevent system BOLD setting from overriding the normal Numeric font with Bold
        clearSystemFlag(FLAG_BOLD);
        first = (@as(u16, currentFntScr) - 1) * NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN;
        y = first;
        while (y < minU16(@as(u16, currentFntScr) * NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN, numLinesNumericFont)) : (y += 1) {
            const row = glyphRowAt(y);
            abi.fmtBufZ(tmpString[0..2560], "{X:0>4}", .{@as(u32, if (row < 0x8000) row else row -% 0x8000)});
            _ = frontier_screen.showString(tmpString, &standardFont, 5, NUMERIC_FONT_HEIGHT * (y - first) + 43, vmNormal, @intFromBool(false), @intFromBool(false));
            x = 0;
            while (x <= 15) : (x += 1) {
                _ = frontier_screen.showGlyphCode(row +% x, &numericFont, 46 + 20 * x, NUMERIC_FONT_HEIGHT * (y - first) + 40, vmNormal, 0, 0, 0);
            }
        }
        if (mem) {
            setSystemFlag(FLAG_BOLD);
        }

        if (currentFntScr == 1) {
            _ = frontier_screen.showString("Numeric font. Press " ++ STD_DOWN_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        } else {
            _ = frontier_screen.showString("Numeric font. Press " ++ STD_UP_ARROW ++ ", " ++ STD_DOWN_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        }

        abi.fmtBufZ(tmpString[0..2560], "{d}/{d}", .{ @as(i32, currentFntScr), @as(i32, @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont + numScreensTinyFont) });
        _ = frontier_screen.showString(tmpString, &standardFont, @as(u32, @intCast(SCREEN_WIDTH - frontier_char_string.stringWidth(tmpString, &standardFont, false, true))), 220, vmNormal, 0, 1);
    } else if (currentFntScr > numScreensNumericFont and currentFntScr <= @as(u16, numScreensNumericFont) + numScreensNumericFontBold) { // Numeric font bold
        x = 0;
        while (x <= 9) : (x += 1) {
            _ = frontier_screen.showGlyphCode('0' + x, &standardFont, 50 + 20 * x, 20, vmNormal, 0, 0, 0);
        }
        x = 0;
        while (x <= 5) : (x += 1) {
            _ = frontier_screen.showGlyphCode('A' + x, &standardFont, 50 + 200 + 20 * x, 20, vmNormal, 0, 0, 0);
        }

        first = @as(u16, numLinesNumericFont) + (@as(u16, currentFntScr) - numScreensNumericFont - 1) * NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN;
        y = first;
        while (y < minU16(@as(u16, numLinesNumericFont) + (@as(u16, currentFntScr) - numScreensNumericFont) * NUMBER_OF_NUMERIC_FONT_LINES_PER_SCREEN, @as(u16, numLinesNumericFont) + numLinesNumericFontBold)) : (y += 1) {
            const row = glyphRowAt(y);
            abi.fmtBufZ(tmpString[0..2560], "{X:0>4}", .{@as(u32, if (row < 0x8000) row else row -% 0x8000)});
            _ = frontier_screen.showString(tmpString, &standardFont, 5, NUMERIC_FONT_HEIGHT * (y - first) + 43, vmNormal, 0, 0);
            x = 0;
            while (x <= 15) : (x += 1) {
                _ = frontier_screen.showGlyphCode(row +% x, &numericFontBold, 46 + 20 * x, NUMERIC_FONT_HEIGHT * (y - first) + 40, vmNormal, 0, 0, 0);
            }
        }

        if (currentFntScr == 1) {
            _ = frontier_screen.showString("Numeric font bold. Press " ++ STD_DOWN_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        } else {
            _ = frontier_screen.showString("Numeric font bold. Press " ++ STD_UP_ARROW ++ ", " ++ STD_DOWN_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        }

        abi.fmtBufZ(tmpString[0..2560], "{d}/{d}", .{ @as(i32, currentFntScr), @as(i32, @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont + numScreensTinyFont) });
        _ = frontier_screen.showString(tmpString, &standardFont, @as(u32, @intCast(SCREEN_WIDTH - frontier_char_string.stringWidth(tmpString, &standardFont, false, true))), 220, vmNormal, 0, 1);
    } else if (currentFntScr > @as(u16, numScreensNumericFont) + numScreensNumericFontBold and currentFntScr <= @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont) { // Standard font
        x = 0;
        while (x <= 9) : (x += 1) {
            _ = frontier_screen.showGlyphCode('0' + x, &standardFont, 50 + 20 * x, 20, vmNormal, 0, 0, 0);
        }
        x = 0;
        while (x <= 5) : (x += 1) {
            _ = frontier_screen.showGlyphCode('A' + x, &standardFont, 50 + 200 + 20 * x, 20, vmNormal, 0, 0, 0);
        }

        first = @as(u16, numLinesNumericFont) + numLinesNumericFontBold + (@as(u16, currentFntScr) - numScreensNumericFont - numScreensNumericFontBold - 1) * NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN;
        y = first;
        while (y < minU16(@as(u16, numLinesNumericFont) + numLinesNumericFontBold + (@as(u16, currentFntScr) - numScreensNumericFont - numScreensNumericFontBold) * NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN, @as(u16, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont)) : (y += 1) {
            const row = glyphRowAt(y);
            abi.fmtBufZ(tmpString[0..2560], "{X:0>4}", .{@as(u32, if (row < 0x8000) row else row -% 0x8000)});
            _ = frontier_screen.showString(tmpString, &standardFont, 5, STANDARD_FONT_HEIGHT * (y - first) + 40, vmNormal, 0, 0);
            x = 0;
            while (x <= 15) : (x += 1) {
                _ = frontier_screen.showGlyphCode(row +% x, &standardFont, 50 + 20 * x, STANDARD_FONT_HEIGHT * (y - first) + 40, vmNormal, 0, 0, 0);
            }
        }

        // NOTE: faithful to C (fontBrowser.c:198) — this "last page" check omits the bold term.
        if (currentFntScr == @as(u16, numScreensNumericFont) + numScreensStandardFont + numScreensTinyFont) {
            _ = frontier_screen.showString("Standard font. Press " ++ STD_UP_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        } else {
            _ = frontier_screen.showString("Standard font. Press " ++ STD_UP_ARROW ++ ", " ++ STD_DOWN_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        }

        abi.fmtBufZ(tmpString[0..2560], "{d}/{d}", .{ @as(i32, currentFntScr), @as(i32, @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont + numScreensTinyFont) });
        _ = frontier_screen.showString(tmpString, &standardFont, @as(u32, @intCast(SCREEN_WIDTH - frontier_char_string.stringWidth(tmpString, &standardFont, false, true))), 220, vmNormal, 0, 1);
    } else if (currentFntScr > @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont and currentFntScr <= @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont + numScreensTinyFont) { // Tiny font
        x = 0;
        while (x <= 9) : (x += 1) {
            _ = frontier_screen.showGlyphCode('0' + x, &standardFont, 50 + 20 * x, 20, vmNormal, 0, 0, 0);
        }
        x = 0;
        while (x <= 5) : (x += 1) {
            _ = frontier_screen.showGlyphCode('A' + x, &standardFont, 50 + 200 + 20 * x, 20, vmNormal, 0, 0, 0);
        }

        first = @as(u16, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont + (@as(u16, currentFntScr) - numScreensNumericFont - numScreensNumericFontBold - numScreensStandardFont - 1) * NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN;
        y = first;
        while (y < minU16(@as(u16, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont + (@as(u16, currentFntScr) - numScreensNumericFont - numScreensNumericFontBold - numScreensStandardFont) * NUMBER_OF_STANDARD_FONT_LINES_PER_SCREEN, @as(u16, numLinesNumericFont) + numLinesNumericFontBold + numLinesStandardFont + numLinesTinyFont)) : (y += 1) {
            const row = glyphRowAt(y);
            abi.fmtBufZ(tmpString[0..2560], "{X:0>4}", .{@as(u32, if (row < 0x8000) row else row -% 0x8000)});
            _ = frontier_screen.showString(tmpString, &standardFont, 5, STANDARD_FONT_HEIGHT * (y - first) + 40, vmNormal, 0, 0);
            x = 0;
            while (x <= 15) : (x += 1) {
                _ = frontier_screen.showGlyphCode(row +% x, &tinyFont, 52 + 20 * x, STANDARD_FONT_HEIGHT * (y - first) + 46, vmNormal, 0, 0, 0);
            }
        }

        if (currentFntScr == @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont + numScreensTinyFont) {
            _ = frontier_screen.showString("Tiny font. Press " ++ STD_UP_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        } else {
            _ = frontier_screen.showString("Tiny font. Press " ++ STD_UP_ARROW ++ ", " ++ STD_DOWN_ARROW ++ " or EXIT", &standardFont, 5, 220, vmNormal, 0, 0);
        }

        abi.fmtBufZ(tmpString[0..2560], "{d}/{d}", .{ @as(i32, currentFntScr), @as(i32, @as(u16, numScreensNumericFont) + numScreensNumericFontBold + numScreensStandardFont + numScreensTinyFont) });
        _ = frontier_screen.showString(tmpString, &standardFont, @as(u32, @intCast(SCREEN_WIDTH - frontier_char_string.stringWidth(tmpString, &standardFont, false, true))), 220, vmNormal, 0, 1);
    } else {
        // displayBugScreen(bugScreenShowFonts);
    }
}
