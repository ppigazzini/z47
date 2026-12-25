// SPDX-License-Identifier: GPL-3.0-only
//! --hwtest: upstream's src/t47/hwtest.c. It runs the old-style testSuite files
//! against the calculator over --remote, or against this build without it, in one
//! process, reusing the DSL commands.
//!
//! A test file is read whole, and its parameters are slices of it. The C copies
//! each into a buffer, and the lengths of those buffers decide which values are
//! cut or skipped, so the slices are cut to the same lengths.
const std = @import("std");
const abi = @import("abi");
const jim = @import("jim");
const dsl = @import("t47_dsl.zig");
const remote = @import("t47_remote.zig");

const Interp = jim.Jim_Interp;
const JIM_OK = jim.JIM_OK;
const Real = abi.Real;
const Real34 = abi.Real34;
const RealContext = abi.RealContext;
const printTruncated = dsl.printTruncated;

const LAST_ITEM = 3616; // items.h

// The lengths of hwtest.c's buffers, less the terminator.
const IN_PARAMS_MAX = 4095;
const OUT_PARAMS_MAX = 8191;
const OP_NAME_MAX = 63;
const TOKEN_MAX = 2599;

extern const indexOfItems: [LAST_ITEM + 1]abi.Item;
extern var ctxtReal34: RealContext;
extern var ctxtReal39: RealContext;
extern var ctxtReal75: RealContext;

extern fn stringToUtf8(str: [*c]const u8, utf8: [*c]u8) void;
extern fn realCompareEqual(number1: *const Real, number2: *const Real) bool;
extern fn decQuadFromString(result: *Real34, string: [*:0]const u8, set: *RealContext) *Real34;
extern fn decimal128ToNumber(source: *const Real34, result: *Real) *Real;
extern fn decNumberFromString(result: *Real, string: [*:0]const u8, set: *RealContext) *Real;
extern fn decNumberAdd(result: *Real, lhs: *const Real, rhs: *const Real, set: *RealContext) *Real;
extern fn decNumberSubtract(result: *Real, lhs: *const Real, rhs: *const Real, set: *RealContext) *Real;
extern fn decNumberMultiply(result: *Real, lhs: *const Real, rhs: *const Real, set: *RealContext) *Real;
extern fn decNumberDivide(result: *Real, lhs: *const Real, rhs: *const Real, set: *RealContext) *Real;
extern fn g_file_get_contents(filename: [*:0]const u8, contents: *?[*]u8, length: *usize, err: ?*?*anyopaque) c_int;
extern fn g_free(mem: ?*anyopaque) void;

/// hwtestActive: true while executeHwtest runs, which silences the per-call
/// chatter of runCatalogItem (dsl.c).
pub var active = false;

fn say(comptime format: []const u8, args: anytype) void {
    var line: [4096]u8 = undefined;
    _ = dsl.fputs(printTruncated(&line, format, args).ptr, dsl.c_stdio.out());
}

fn cut(text: []const u8, max: usize) []const u8 {
    return text[0..@min(text.len, max)];
}

/// atol: the number a text begins with, after any space, or 0.
fn leadingInteger(text: []const u8) i64 {
    const body = std.mem.trimStart(u8, text, " \t");
    const signed = body.len > 0 and (body[0] == '-' or body[0] == '+');
    const value: i64 = dsl.leadingNumber(if (signed) body[1..] else body) orelse 0;
    return if (signed and body[0] == '-') -value else value;
}

/// The text of a file, which the caller frees with g_free, or null.
fn readWholeFile(path: [:0]const u8) ?[]u8 {
    var contents: ?[*]u8 = null;
    var size: usize = 0;
    if (g_file_get_contents(path.ptr, &contents, &size, null) == 0) return null;
    return contents.?[0..size];
}

/// items.h, for the names of the Item: directive, read once from the source as
/// testSuite.c reads it. The C keeps a table of its ITM_ names; the text itself is
/// kept here, and a name is searched for in it.
var itemsHeader: ?[]const u8 = null;

fn hwtestLoadItemNames(testDir: []const u8) []const u8 {
    if (itemsHeader) |text| return text;

    var path: [2200]u8 = undefined;
    const text = readWholeFile(printTruncated(&path, "{s}/../../c47/items.h", .{testDir})) orelse
        readWholeFile("src/c47/items.h") orelse "";
    itemsHeader = text;
    return text;
}

/// The number items.h defines an ITM_ name as.
fn itemNumber(name: []const u8, testDir: []const u8) ?i64 {
    var lines = std.mem.splitScalar(u8, hwtestLoadItemNames(testDir), '\n');
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, " \t\r");
        if (!std.mem.eql(u8, words.next() orelse continue, "#define")) continue;
        if (!std.mem.eql(u8, words.next() orelse continue, name)) continue;
        const value = words.next() orelse continue;
        if (std.ascii.isDigit(value[0]) or value[0] == '-') return leadingInteger(value);
    }
    return null;
}

/// The Func: or Item: directive in force.
const Operation = struct {
    const Kind = enum { func, item };

    kind: Kind,
    name: []const u8,
    /// The number in parentheses after a Func: name.
    param: ?i64 = null,

    /// A constant is driven with cnst, not by a catalogue name.
    fn constant(operation: Operation) ?i64 {
        if (operation.kind != .func or !std.mem.eql(u8, operation.name, "fnConstant")) return null;
        return operation.param;
    }
};

/// A result, or the reason why the case is skipped.
fn Resolved(comptime T: type) type {
    return union(enum) { value: T, skip: [:0]const u8 };
}

/// The catalogue name of the Func:/Item: operation, or the reason why the serial
/// link cannot run it.
fn hwtestCatName(operation: Operation, testDir: []const u8, catName: *[128]u8, reason: *[160]u8) Resolved([:0]const u8) {
    const number: i64 = switch (operation.kind) {
        .func => blk: {
            // The XFN dispatcher takes the item number as its parameter.
            const dispatched: ?i64 = if (std.mem.eql(u8, operation.name, "fnXXfn")) operation.param else null;
            break :blk dispatched orelse
                return .{ .skip = printTruncated(reason, "Func {s} is not reachable by catalogue name", .{operation.name}) };
        },
        .item => if (std.mem.startsWith(u8, operation.name, "ITM_"))
            itemNumber(operation.name, testDir) orelse
                return .{ .skip = printTruncated(reason, "{s} not found in items.h", .{operation.name}) }
        else if (operation.name.len > 0 and std.ascii.isDigit(operation.name[0]))
            leadingInteger(operation.name)
        else
            return .{ .skip = printTruncated(reason, "Item {s} is neither an ITM_ name nor a number", .{operation.name}) },
    };
    if (number <= 0 or number >= LAST_ITEM) {
        return .{ .skip = printTruncated(reason, "item number {d} is out of range", .{number}) };
    }
    stringToUtf8(&indexOfItems[@intCast(number)].itemCatalogName, catName);
    const end = std.mem.findScalar(u8, catName, 0).?;
    if (end == 0) {
        return .{ .skip = printTruncated(reason, "item {d} has no catalogue name", .{number}) };
    }
    return .{ .value = catName[0..end :0] };
}

/// Counts the significant decimal digits of a numeric token: leading zeros
/// skipped, interior and trailing digits counted, the exponent ignored.
fn hwtestSigDigits(token: []const u8) i32 {
    var n: i32 = 0;
    for (token) |c| {
        if (c == 'e' or c == 'E') break;
        if ((c >= '1' and c <= '9') or (c == '0' and n > 0)) {
            n += 1;
        }
    }
    return n;
}

/// How well a value agrees with the one expected: the significant digits that
/// agree, and whether they are enough.
const Agreement = struct { digits: i32, ok: bool };

/// The significant digits a relative error leaves right.
fn correctDigits(relativeError: *const Real) i32 {
    return -relativeError.exponent - relativeError.digits;
}

/// sscanf's %2499s: the first word of a text.
fn firstWord(buffer: *[2500]u8, text: []const u8) [:0]u8 {
    var words = std.mem.tokenizeAny(u8, text, " \t\r\n");
    return printTruncated(buffer, "{s}", .{words.next() orelse ""});
}

fn contains(text: []const u8, part: []const u8) bool {
    return std.mem.indexOf(u8, text, part) != null;
}

/// Compares two values: the whole value on an exact match, else the correct-digit
/// count of the relative error, the testSuite's own count at the 75 digit context.
fn hwtestSigEqual(expected: []const u8, got: []const u8, acc: i32) Agreement {
    var expectedBuffer: [2500]u8 = undefined;
    var gotBuffer: [2500]u8 = undefined;
    const e = firstWord(&expectedBuffer, expected); // the numeric token only; a tagged real reads back with an angle unit such as " radian"
    const g = firstWord(&gotBuffer, got);
    if (contains(e, "NaN") or contains(g, "NaN") or contains(e, "nf") or contains(g, "nf")) {
        const same = std.ascii.eqlIgnoreCase(e, g); // a NaN or an infinity compares by text, since the arithmetic compare of a NaN is never equal
        return .{ .digits = if (same) hwtestSigDigits(e) else 0, .ok = same };
    }

    var e34: Real34 = undefined;
    var ev: Real = undefined;
    var gv: Real = undefined;
    var err: Real = undefined;
    _ = decQuadFromString(&e34, e.ptr, &ctxtReal34); // round the full-length golden to real34 with the rounding mode, as the testSuite does
    _ = decimal128ToNumber(&e34, &ev);
    _ = decNumberFromString(&gv, g.ptr, &ctxtReal75);
    if (realCompareEqual(&ev, &gv)) {
        return .{ .digits = hwtestSigDigits(g), .ok = true }; // the digits the calculator's own 34-digit value carries
    }
    if (abi.realIsZero(&ev)) {
        err = gv;
    } else {
        _ = decNumberSubtract(&err, &ev, &gv, &ctxtReal39);
        _ = decNumberDivide(&err, &err, &ev, &ctxtReal39);
    }
    err.bits &= ~abi.DECNEG;
    const digits = correctDigits(&err);
    return .{ .digits = digits, .ok = digits >= acc };
}

/// Room for a decimal of the XFN engine's 1071 digits, three to a unit.
const Real1071 = extern struct {
    head: Real = undefined,
    tail: [1071 / 3 - abi.DECNUMUNITS]u16 = undefined,
};

/// Asserts an XFN triple: the exact X x Y + Z composite against the decimal of the
/// XFNV line, computed at 1071 digits as the testSuite does.
fn hwtestXfnvCompare(x: [:0]const u8, y: [:0]const u8, z: [:0]const u8, want: []const u8, acc: i32) Agreement {
    var values: [4]Real1071 = @splat(.{});
    const composite = &values[0].head;
    const term = &values[1].head;
    const wanted = &values[2].head;
    const err = &values[3].head;
    var wantBuffer: [TOKEN_MAX + 1]u8 = undefined;
    var c = ctxtReal75;

    c.digits = 1071;
    _ = decNumberFromString(composite, x.ptr, &c);
    _ = decNumberFromString(term, y.ptr, &c);
    _ = decNumberMultiply(composite, composite, term, &c); // X x Y
    _ = decNumberFromString(term, z.ptr, &c);
    _ = decNumberAdd(composite, composite, term, &c); // X x Y + Z, the composite
    _ = decNumberFromString(wanted, printTruncated(&wantBuffer, "{s}", .{want}).ptr, &c);
    if (realCompareEqual(composite, wanted)) {
        return .{ .digits = hwtestSigDigits(want), .ok = true };
    }
    _ = decNumberSubtract(err, composite, wanted, &c);
    if (!abi.realIsZero(wanted)) {
        _ = decNumberDivide(err, err, wanted, &c);
    }
    err.bits &= ~abi.DECNEG;
    const digits = correctDigits(err);
    return .{ .digits = digits, .ok = digits >= acc };
}

/// Runs a DSL command.
fn run(interp: *Interp, comptime format: []const u8, args: anytype) c_int {
    var command: [2600]u8 = undefined;
    return jim.Jim_Eval(interp, printTruncated(&command, format, args).ptr);
}

fn resultText(interp: *Interp) []const u8 {
    return std.mem.span(jim.Jim_String(jim.Jim_GetResult(interp)));
}

/// Reads a register of the target, or of this build, into out, as its display
/// string.
fn hwtestReadReg(interp: *Interp, letter: []const u8, out: []u8) ?[:0]u8 {
    if (run(interp, "reg {s}", .{letter}) != JIM_OK) return null;
    return printTruncated(out, "{s}", .{resultText(interp)});
}

/// One KEY=... token: KEY=Type:"value", or KEY=word.
const Token = struct {
    key: []const u8,
    typeName: []const u8 = "",
    value: []const u8 = "",
    word: []const u8 = "",
};

fn hwtestSplitToken(text: []const u8) Token {
    const token = cut(text, TOKEN_MAX);
    const eq = std.mem.indexOfScalar(u8, token, '=') orelse return .{ .key = token };
    const key = token[0..eq];
    const rest = token[eq + 1 ..];
    const quote = std.mem.indexOfScalar(u8, rest, '"') orelse return .{ .key = key, .word = rest };
    return .{
        .key = key,
        .typeName = if (std.mem.indexOfScalar(u8, rest[0..quote], ':')) |colon| rest[0..colon] else "",
        .value = std.mem.sliceTo(rest[quote + 1 ..], '"'),
    };
}

/// The register a key such as RX names.
fn hwtestRegLetter(key: []const u8) ?[]const u8 {
    if (key.len != 2 or key[0] != 'R' or std.mem.indexOfScalar(u8, "XYZTABCDL", key[1]) == null) return null;
    return key[1..];
}

/// The DSL text reg stores for a typed input value, or the reason when the type is
/// not one the link can set.
fn hwtestRegLiteral(token: Token, out: *[2400]u8, reason: *[160]u8) Resolved([:0]const u8) {
    const value = token.value;
    if (std.ascii.eqlIgnoreCase(token.typeName, "Real")) {
        if (value.len == 0 or contains(value, "NaN") or contains(value, "nan") or contains(value, "Inf") or contains(value, "inf")) {
            return .{ .skip = "special or empty real input" };
        }
        const isReal = std.mem.indexOfAny(u8, value, ".Ee") != null;
        return .{ .value = printTruncated(out, "{s}{s}", .{ value, if (isReal) "" else "." }) }; // a value with no point and no exponent is a long integer to reg, so a point forces a real
    }
    if (std.ascii.eqlIgnoreCase(token.typeName, "LonI")) {
        return .{ .value = printTruncated(out, "{s}", .{value}) };
    }
    return .{ .skip = printTruncated(reason, "register type {s} not supported", .{token.typeName}) };
}

const Tally = struct {
    pass: u32 = 0,
    fail: u32 = 0,
    skip: u32 = 0,

    fn skipped(tally: *Tally, label: []const u8, comptime reason: []const u8, args: anytype) void {
        tally.skip += 1;
        say("SKIP  {s}  (" ++ reason ++ ")\n", .{label} ++ args);
    }
};

const Case = struct {
    label: []const u8,
    testDir: []const u8,
    operation: ?Operation,
    inParams: []const u8,
    outParams: []const u8,
    acc: i32,
};

/// Sets the modes and the flags of an In: line.
fn setModes(interp: *Interp, inParams: []const u8) void {
    var tokens = std.mem.tokenizeScalar(u8, inParams, ' ');
    while (tokens.next()) |text| {
        const token = hwtestSplitToken(text);
        if (std.mem.eql(u8, token.key, "AM")) {
            if (std.ascii.eqlIgnoreCase(token.word, "RAD")) {
                _ = run(interp, "rad", .{});
            } else if (std.ascii.eqlIgnoreCase(token.word, "DEG")) {
                _ = run(interp, "deg", .{});
            } else if (std.ascii.eqlIgnoreCase(token.word, "GRAD")) {
                _ = run(interp, "gradian", .{});
            }
        } else if (std.mem.eql(u8, token.key, "SS")) {
            _ = run(interp, "{s}", .{if (std.mem.eql(u8, token.word, "8")) "ssize8" else "ssize4"});
        } else if (std.mem.eql(u8, token.key, "FL_SPCRES")) {
            _ = run(interp, "flag SPCRES {s}", .{token.word});
        } else if (std.mem.eql(u8, token.key, "FL_CPXRES")) {
            _ = run(interp, "flag CPXRES {s}", .{token.word});
        }
    }
}

/// The token of a key in a parameter list.
fn findToken(params: []const u8, key: []const u8) ?Token {
    var tokens = std.mem.tokenizeScalar(u8, params, ' ');
    while (tokens.next()) |text| {
        const token = hwtestSplitToken(text);
        if (std.mem.eql(u8, token.key, key)) return token;
    }
    return null;
}

/// Runs one case over the open link, or on the local build without --remote: sets
/// the inputs, runs the operation, reads and compares the outputs.
fn hwtestRunCase(interp: *Interp, case: Case, tally: *Tally) void {
    var catNameBuffer: [128]u8 = undefined;
    var reason: [160]u8 = undefined;

    const operation = case.operation orelse
        return tally.skipped(case.label, "no Func: or Item: before this Out:", .{});
    const constant = operation.constant();
    const catName: [:0]const u8 = if (constant != null) "" else switch (hwtestCatName(operation, case.testDir, &catNameBuffer, &reason)) {
        .value => |name| name,
        .skip => |why| return tally.skipped(case.label, "{s}", .{why}),
    };

    // An expected error other than zero is not asserted over the link, so skip it rather than read a stale value.
    {
        var tokens = std.mem.tokenizeScalar(u8, case.outParams, ' ');
        while (tokens.next()) |text| {
            const token = hwtestSplitToken(text);
            if (std.mem.eql(u8, token.key, "EC") and token.word.len != 0 and !std.mem.eql(u8, token.word, "0")) {
                return tally.skipped(case.label, "expected error EC={s}, not asserted over the link", .{token.word});
            }
        }
    }

    _ = run(interp, "clstk", .{});
    setModes(interp, case.inParams);

    // Input registers, highest stack level first, so the order the stack lifts does not matter: every level is set.
    for ([_][]const u8{ "RA", "RB", "RC", "RD", "RT", "RZ", "RY", "RX", "RL" }) |key| {
        const token = findToken(case.inParams, key) orelse continue;
        if (token.typeName.len == 0) continue;
        if (token.value.len > 1590) {
            return tally.skipped(case.label, "input {s} has {d} characters, over the long-transfer limit of 1600", .{ key, token.value.len });
        }
        var literal: [2400]u8 = undefined;
        switch (hwtestRegLiteral(token, &literal, &reason)) {
            .value => |text| _ = run(interp, "reg {s} {s}", .{ hwtestRegLetter(key).?, text }),
            .skip => |why| return tally.skipped(case.label, "{s}", .{why}),
        }
    }

    // The operation. A constant is driven with cnst, the documented route; every other function by its catalogue name.
    if (constant) |number| {
        _ = run(interp, "cnst {d}", .{number});
    } else {
        _ = run(interp, "xeq {{{s}}}", .{catName});
    }

    hwtestCheckOutputs(interp, case, tally);
}

/// Reads and compares the asserted outputs: the stack registers and the XFNV
/// triple. A case with nothing asserted is skipped, not counted correct.
fn hwtestCheckOutputs(interp: *Interp, case: Case, tally: *Tally) void {
    const linkLineMax = remote.REMOTE_LINE_MAX - 1; // a received line is assembled only this far and the rest is dropped
    var asserted: u32 = 0;
    var matched: i32 = 100000;
    var ok = true;
    var detailBuffer: [511]u8 = undefined;
    var detail = std.Io.Writer.fixed(&detailBuffer);

    var tokens = std.mem.tokenizeScalar(u8, case.outParams, ' ');
    while (tokens.next()) |text| {
        const token = hwtestSplitToken(text);
        if (std.mem.eql(u8, token.key, "XFNV")) {
            var xBuffer: [64]u8 = undefined;
            var yBuffer: [2048]u8 = undefined;
            var zBuffer: [64]u8 = undefined;
            if (token.word.len >= linkLineMax) {
                return tally.skipped(case.label, "XFN value {d} digits exceeds the link's {d}-byte line", .{ token.word.len, linkLineMax });
            }
            const x = hwtestReadReg(interp, "X", &xBuffer);
            const y = if (x == null) null else hwtestReadReg(interp, "Y", &yBuffer);
            const z = if (y == null) null else hwtestReadReg(interp, "Z", &zBuffer);
            if (z == null) {
                ok = false;
                detail.print("XFNV X/Y/Z not read; ", .{}) catch {};
                continue;
            }
            if (y.?.len >= linkLineMax) {
                return tally.skipped(case.label, "XFN register Y reached the link's {d}-byte line, so it may be truncated", .{linkLineMax});
            }
            asserted += 1;
            const agreement = hwtestXfnvCompare(x.?, y.?, z.?, token.word, case.acc);
            if (!agreement.ok) {
                ok = false;
                detail.print("XFNV matched {d} digits, floor {d}; ", .{ agreement.digits, case.acc }) catch {};
            }
            matched = @min(matched, agreement.digits);
            continue;
        }
        const letter = hwtestRegLetter(token.key) orelse continue;
        if (!std.ascii.eqlIgnoreCase(token.typeName, "Real") and !std.ascii.eqlIgnoreCase(token.typeName, "LonI")) {
            continue; // complex, matrix and string outputs are not compared here
        }
        if (token.value.len >= linkLineMax) {
            return tally.skipped(case.label, "{s} value {d} digits exceeds the link's {d}-byte line", .{ token.key, token.value.len, linkLineMax });
        }
        asserted += 1;
        if (run(interp, "reg {s}", .{letter}) != JIM_OK) {
            ok = false;
            detail.print("{s} not read back; ", .{token.key}) catch {};
            continue;
        }
        const got = resultText(interp);
        const agreement = hwtestSigEqual(token.value, got, case.acc);
        if (!agreement.ok) {
            ok = false;
            detail.print("{s} want {s} got {s}; ", .{ token.key, token.value, got }) catch {};
        }
        matched = @min(matched, agreement.digits);
    }
    if (asserted == 0) {
        return tally.skipped(case.label, "no real, long-integer or XFNV output to assert", .{});
    }
    if (ok) {
        tally.pass += 1;
        say("PASS  {s}  ({d} sig digits)\n", .{ case.label, matched });
    } else {
        tally.fail += 1;
        say("FAIL  {s}  [{s}]\n", .{ case.label, detail.buffered() });
    }
}

/// A line of a test file or of the list: what stands before a ';', trimmed.
fn lineContent(line: []const u8) []const u8 {
    const code = std.mem.sliceTo(line, ';');
    return std.mem.trim(u8, std.mem.sliceTo(code, '\r'), " \t");
}

/// What follows a directive such as In:, whose case does not matter.
fn directive(line: []const u8, name: []const u8) ?[]const u8 {
    if (!std.ascii.startsWithIgnoreCase(line, name)) return null;
    return std.mem.trimStart(u8, line[name.len..], " ");
}

/// An operation's name, up to the space after it.
fn operationName(text: []const u8) []const u8 {
    const name = cut(text, OP_NAME_MAX);
    return name[0 .. std.mem.indexOfAny(u8, name, " \t") orelse name.len];
}

/// Reads one old-style test file and runs its cases.
fn hwtestRunFile(interp: *Interp, path: [:0]const u8, tally: *Tally) void {
    const contents = readWholeFile(path) orelse {
        say("hwtest: cannot open {s}\n", .{path});
        return;
    };
    defer g_free(contents.ptr);
    const slash = std.mem.findScalarLast(u8, path, '/');
    const testDir = if (slash) |at| path[0..at] else ".";
    const fileName = if (slash) |at| path[at + 1 ..] else path;
    say("\n=== {s} ===\n", .{path});

    var operation: ?Operation = null;
    var inParams: []const u8 = "";
    var acc: i32 = 34;
    var lineNo: u32 = 0;
    var lines = std.mem.splitScalar(u8, contents, '\n');
    while (lines.next()) |line| {
        lineNo += 1;
        const content = lineContent(line);
        if (directive(content, "Acc:")) |text| {
            acc = @truncate(leadingInteger(text));
        } else if (directive(content, "Func:")) |text| {
            const paren = std.mem.indexOfScalar(u8, text, '(');
            operation = .{
                .kind = .func,
                .name = operationName(text[0 .. paren orelse text.len]),
                .param = if (paren) |at| leadingInteger(text[at + 1 ..]) else null,
            };
        } else if (directive(content, "Item:")) |text| {
            operation = .{ .kind = .item, .name = operationName(text) };
        } else if (directive(content, "In:")) |text| {
            inParams = cut(text, IN_PARAMS_MAX);
        } else if (directive(content, "Out:")) |text| {
            const outParams = cut(text, OUT_PARAMS_MAX);
            var label: [256]u8 = undefined;
            hwtestRunCase(interp, .{
                .label = printTruncated(&label, "{s}:{d} {s} {s}", .{
                    fileName,
                    lineNo,
                    if (operation) |op| @tagName(op.kind) else "?",
                    if (operation) |op| op.name else "?",
                }),
                .testDir = testDir,
                .operation = operation,
                .inParams = inParams,
                .outParams = outParams,
                .acc = if (std.mem.indexOf(u8, outParams, "ACC=")) |at| @truncate(leadingInteger(outParams[at + "ACC=".len ..])) else acc,
            }, tally);
        }
    }
}

/// Runs the file at path, or the files of the default list.
pub export fn executeHwtest(path: ?[*:0]const u8) c_int {
    const interp = dsl.g_dsl_interpreter.?;
    var tally: Tally = .{};

    active = true;
    defer active = false;
    const file = if (path) |given| std.mem.span(given) else "";
    if (file.len != 0) {
        hwtestRunFile(interp, file, &tally);
    } else {
        const listPath = "src/hwSuite/tests/testSuiteList.txt";
        const list = readWholeFile(listPath) orelse {
            say("hwtest: cannot open the default list {s}\n", .{listPath});
            return 1;
        };
        defer g_free(list.ptr);
        var lines = std.mem.splitScalar(u8, list, '\n');
        while (lines.next()) |line| {
            const entry = lineContent(line);
            if (entry.len == 0) continue;
            var full: [2300]u8 = undefined;
            hwtestRunFile(interp, printTruncated(&full, "src/hwSuite/{s}", .{entry}), &tally); // the list entries are relative to src/hwSuite
        }
    }
    say("\n---------------------------------------------\n", .{});
    say("total {d}  pass {d}  fail {d}  skip {d}\n", .{ tally.pass + tally.fail + tally.skip, tally.pass, tally.fail, tally.skip });
    return @intFromBool(tally.fail != 0);
}
