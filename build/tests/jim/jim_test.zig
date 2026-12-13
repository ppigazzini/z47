// SPDX-License-Identifier: GPL-3.0-only
//! Jim Tcl as z47 builds it, through z47's binding (build/host/jim_runtime.zig).
//! Each test sets up an interpreter the way upstream's initDSL does: core
//! commands, then the static extensions. What it proves: the library compiles
//! and runs on this target with upstream's configuration headers, the baked Tcl
//! libraries and extensions load, strings are UTF-8, and the binding's versions
//! of jim.h's macros keep Jim's reference counts and private data right. The
//! build runs it under UBSan with the vendored-C exclusions.
const std = @import("std");
const jim = @import("jim");

const Interp = jim.Jim_Interp;
const Obj = jim.Jim_Obj;

fn newInterp() !*Interp {
    const created: ?*Interp = jim.Jim_CreateInterp();
    const interp = created orelse return error.NoInterpreter;
    jim.Jim_RegisterCoreCommands(interp);
    if (jim.Jim_InitStaticExtensions(interp) != jim.JIM_OK) return error.StaticExtensions;
    return interp;
}

/// The script's result as text; an error carries Jim's message to the log.
fn eval(interp: *Interp, script: [*:0]const u8) ![]const u8 {
    const status = jim.Jim_Eval(interp, script);
    const result = std.mem.span(jim.Jim_String(jim.Jim_GetResult(interp)));
    if (status != jim.JIM_OK) {
        std.debug.print("{s}: {s}\n", .{ script, result });
        return error.Eval;
    }
    return result;
}

test "expr evaluates" {
    const interp = try newInterp();
    defer jim.Jim_FreeInterp(interp);
    try std.testing.expectEqualStrings("42", try eval(interp, "expr {6*7}"));
}

test "the baked Tcl libraries define their procs" {
    const interp = try newInterp();
    defer jim.Jim_FreeInterp(interp);
    try std.testing.expectEqualStrings("lambda", try eval(interp, "info procs lambda"));
    try std.testing.expectEqualStrings("parray", try eval(interp, "info procs parray"));
    try std.testing.expectEqualStrings("glob", try eval(interp, "info procs glob"));
}

test "the static extensions load, aio's stdin among them" {
    const interp = try newInterp();
    defer jim.Jim_FreeInterp(interp);
    _ = try eval(interp, "package require aio");
    try std.testing.expectEqualStrings("stdin", try eval(interp, "info commands stdin"));
}

test "strings are UTF-8, as USE_UTF8 configures them" {
    const interp = try newInterp();
    defer jim.Jim_FreeInterp(interp);
    try std.testing.expectEqualStrings("1", try eval(interp, "string length \xc3\xa9"));
}

test "Jim_GetLong reads a value every target's long holds" {
    const interp = try newInterp();
    defer jim.Jim_FreeInterp(interp);
    const obj: *Obj = jim.Jim_NewStringObj(interp, "2147483647", -1);
    jim.Jim_IncrRefCount(obj);
    defer jim.Jim_DecrRefCount(interp, obj);
    var value: c_long = 0;
    try std.testing.expectEqual(jim.JIM_OK, jim.Jim_GetLong(interp, obj, &value));
    try std.testing.expectEqual(@as(i64, 2147483647), @as(i64, value));
}

test "Jim_SetResult holds one reference, and setting the same object again keeps it" {
    const interp = try newInterp();
    defer jim.Jim_FreeInterp(interp);
    const obj: *Obj = jim.Jim_NewStringObj(interp, "kept", -1);
    jim.Jim_SetResult(interp, obj);
    try std.testing.expectEqual(@as(c_int, 1), obj.refCount);
    jim.Jim_SetResult(interp, obj);
    try std.testing.expectEqual(@as(c_int, 1), obj.refCount);
    try std.testing.expectEqualStrings("kept", std.mem.span(jim.Jim_String(jim.Jim_GetResult(interp))));
}

var private_slot: u8 = 0;

/// A command whose result is its argument count, if Jim hands it the private
/// data it was created with.
fn countArgs(interp_c: [*c]Interp, argc: c_int, argv: [*c]const [*c]Obj) callconv(.c) c_int {
    _ = argv;
    const interp: *Interp = interp_c;
    const private = jim.Jim_CmdPrivData(interp) orelse return jim.JIM_ERR;
    if (private != @as(*anyopaque, &private_slot)) return jim.JIM_ERR;
    jim.Jim_SetResultString(interp, switch (argc) {
        3 => "three",
        else => "other",
    }, -1);
    return jim.JIM_OK;
}

test "a Zig command gets its private data and sets its result" {
    const interp = try newInterp();
    defer jim.Jim_FreeInterp(interp);
    try std.testing.expectEqual(jim.JIM_OK, jim.Jim_CreateCommand(interp, "countargs", &countArgs, &private_slot, null));
    try std.testing.expectEqualStrings("three", try eval(interp, "countargs a b"));
}
