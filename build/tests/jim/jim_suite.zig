// SPDX-License-Identifier: GPL-3.0-only
//! Jim Tcl's own test suite, run by a jimsh built over the library the
//! simulators link. Jim's runall.tcl runs each file in a child interpreter when
//! the interp extension is there; upstream's extensions leave it out, so, as
//! runall.tcl then does, every tests/*.test runs in a jimsh process of its own.
//! The runs happen in a sandbox, a copy of tests/ beside a copy of tcltest.tcl,
//! since the tests source both and write files where they sit.
//!
//! Each file prints its totals and the ID of every test it failed. The run
//! passes when the failures on this OS are exactly the ones the expectations
//! file records for it: an unrecorded failure fails the run, and so does a
//! recorded one that no longer fails. A file that ends without printing its
//! totals counts as a failure of the ID "-".
//!
//! Arguments: <jimsh> <jimtcl> <sandbox-root> <expectations>. The expectations
//! file holds one failure per line: the OS (linux, macos or windows), the test
//! file, the test ID and why it fails. A line that starts with # is a comment.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;

/// A file that outlasts this is stopped and fails. The budget lives here and
/// not in the shell, so a file that never ends is a reported failure.
const file_budget_seconds = 60;
/// The most a file may print on either stream.
const output_limit = 16 * 1024 * 1024;
const os_name = @tagName(builtin.os.tag);
/// The ID that stands for a file that printed no totals.
const no_report = "-";
const test_suffix = ".test";
/// The line tcltest prints after a file's list of failures.
const failures_end: [60]u8 = @splat('-');

const Expectation = struct {
    file: []const u8,
    id: []const u8,
    failed: bool = false,
};

const Totals = struct {
    tests: u32 = 0,
    passed: u32 = 0,
    skipped: u32 = 0,
    failed: u32 = 0,

    fn add(self: *Totals, other: Totals) void {
        self.tests += other.tests;
        self.passed += other.passed;
        self.skipped += other.skipped;
        self.failed += other.failed;
    }
};

/// What one file's run printed: its totals, unless it printed none, whether it
/// skipped itself whole, and the IDs it listed as failed.
const Report = struct {
    totals: ?Totals = null,
    skipped_whole: bool = false,
    failed_ids: []const []const u8 = &.{},
};

/// The expectations for this OS.
fn readExpectations(arena: Allocator, text: []const u8) ![]Expectation {
    var expectations: std.ArrayList(Expectation) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var number: usize = 0;
    while (lines.next()) |raw| {
        number += 1;
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.tokenizeAny(u8, line, " \t");
        const os = fields.next().?;
        const file = fields.next() orelse return malformed(number);
        const id = fields.next() orelse return malformed(number);
        if (fields.rest().len == 0) return malformed(number);
        if (std.meta.stringToEnum(enum { linux, macos, windows }, os) == null) return malformed(number);
        if (std.mem.eql(u8, os, os_name)) try expectations.append(arena, .{ .file = file, .id = id });
    }
    return expectations.items;
}

fn malformed(number: usize) error{MalformedExpectations} {
    std.debug.print("jim suite: expectations line {d} is not \"<os> <file> <id> <why>\"\n", .{number});
    return error.MalformedExpectations;
}

/// Reads what tcltest's testreport and skiptest print.
fn parseReport(arena: Allocator, stdout: []const u8) !Report {
    var report: Report = .{};
    var failed_ids: std.ArrayList([]const u8) = .empty;
    var in_failures = false;
    var lines = std.mem.splitScalar(u8, stdout, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (in_failures) {
            if (std.mem.eql(u8, line, &failures_end)) {
                in_failures = false;
                continue;
            }
            const tab = std.mem.findScalarLast(u8, line, '\t') orelse continue;
            try failed_ids.append(arena, line[tab + 1 ..]);
            continue;
        }
        if (std.mem.startsWith(u8, line, "FAILED: ")) {
            in_failures = true;
            continue;
        }
        if (std.mem.find(u8, line, ":   --- skipped") != null) {
            report.skipped_whole = true;
            continue;
        }
        const totals_at = std.mem.find(u8, line, ": Total ") orelse continue;
        report.totals = parseTotals(line[totals_at + 2 ..]) orelse continue;
    }
    report.failed_ids = failed_ids.items;
    return report;
}

/// "Total %5d   Passed %5d  Skipped %5d  Failed %5d".
fn parseTotals(text: []const u8) ?Totals {
    var fields = std.mem.tokenizeScalar(u8, text, ' ');
    var totals: Totals = .{};
    const counts = [_]struct { []const u8, *u32 }{
        .{ "Total", &totals.tests },
        .{ "Passed", &totals.passed },
        .{ "Skipped", &totals.skipped },
        .{ "Failed", &totals.failed },
    };
    for (counts) |count| {
        const label, const value = count;
        if (!std.mem.eql(u8, fields.next() orelse return null, label)) return null;
        value.* = std.fmt.parseInt(u32, fields.next() orelse return null, 10) catch return null;
    }
    return totals;
}

const Suite = struct {
    io: Io,
    jimsh: []const u8,
    tests: Io.Dir,
    expectations: []Expectation,
    totals: Totals = .{},
    files: usize = 0,
    files_skipped: usize = 0,
    problems: usize = 0,

    fn problem(self: *Suite, comptime format: []const u8, args: anytype) void {
        std.debug.print("FAIL: " ++ format ++ "\n", args);
        self.problems += 1;
    }

    fn runFile(self: *Suite, arena: Allocator, file: []const u8) !void {
        self.files += 1;
        const budget: Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(file_budget_seconds), .clock = .awake } };
        const result = std.process.run(arena, self.io, .{
            .argv = &.{ self.jimsh, file },
            .cwd = .{ .dir = self.tests },
            .stdout_limit = .limited(output_limit),
            .stderr_limit = .limited(output_limit),
            .timeout = budget.toDeadline(self.io),
        }) catch |err| switch (err) {
            error.Timeout => return self.failed(file, no_report, "ran past {d} seconds", .{file_budget_seconds}),
            error.StreamTooLong => return self.failed(file, no_report, "printed more than {d} bytes", .{output_limit}),
            else => return err,
        };

        const report = try parseReport(arena, result.stdout);
        const exited_clean = result.term == .exited and result.term.exited == 0;
        if (report.skipped_whole and exited_clean) {
            self.files_skipped += 1;
            std.debug.print("jim suite: {s}: skipped whole\n", .{file});
            return;
        }
        const totals = report.totals orelse {
            self.failed(file, no_report, "ended with {any} and printed no totals", .{result.term});
            std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
            return;
        };
        self.totals.add(totals);
        std.debug.print("jim suite: {s}: {d} tests, {d} passed, {d} skipped, {d} failed\n", .{ file, totals.tests, totals.passed, totals.skipped, totals.failed });
        if (report.failed_ids.len != totals.failed) {
            self.failed(file, no_report, "listed {d} failures and counted {d}", .{ report.failed_ids.len, totals.failed });
        }
        if (exited_clean == (totals.failed != 0)) {
            self.failed(file, no_report, "counted {d} failures and ended with {any}", .{ totals.failed, result.term });
        }
        for (report.failed_ids) |id| self.failed(file, id, "failed", .{});
        if (totals.failed != 0) std.debug.print("{s}", .{result.stdout});
    }

    /// A failure of `id` in `file`: expected when the expectations record it,
    /// and a problem otherwise.
    fn failed(self: *Suite, file: []const u8, id: []const u8, comptime format: []const u8, args: anytype) void {
        for (self.expectations) |*expectation| {
            if (std.mem.eql(u8, expectation.file, file) and std.mem.eql(u8, expectation.id, id)) {
                expectation.failed = true;
                std.debug.print("jim suite: {s} {s} " ++ format ++ ", as recorded\n", .{ file, id } ++ args);
                return;
            }
        }
        self.problem("{s} {s} " ++ format ++ ", and the expectations do not record it: {s} {s} {s}", .{ file, id } ++ args ++ .{ os_name, file, id });
    }
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    defer args.deinit();
    _ = args.next();
    const usage = error.Usage;
    const jimsh = try Io.Dir.cwd().realPathFileAlloc(io, args.next() orelse return usage, arena);
    const jimtcl_path = args.next() orelse return usage;
    const sandbox_path = args.next() orelse return usage;
    const expectations_path = args.next() orelse return usage;

    const expectations_text = try Io.Dir.cwd().readFileAlloc(io, expectations_path, arena, .limited(output_limit));
    const expectations = try readExpectations(arena, expectations_text);

    var jimtcl = try Io.Dir.cwd().openDir(io, jimtcl_path, .{});
    defer jimtcl.close(io);
    var source_tests = try jimtcl.openDir(io, "tests", .{ .iterate = true });
    defer source_tests.close(io);

    try Io.Dir.cwd().createDirPath(io, sandbox_path);
    var sandbox = try Io.Dir.cwd().openDir(io, sandbox_path, .{});
    defer sandbox.close(io);
    try jimtcl.copyFile("tcltest.tcl", sandbox, "tcltest.tcl", io, .{});
    try sandbox.deleteTree(io, "tests");
    try sandbox.createDirPath(io, "tests");
    var tests = try sandbox.openDir(io, "tests", .{});
    defer tests.close(io);
    try copyTree(io, arena, source_tests, tests);

    var files: std.ArrayList([]const u8) = .empty;
    var entries = source_tests.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind == .file and std.mem.endsWith(u8, entry.name, test_suffix)) {
            try files.append(arena, try arena.dupe(u8, entry.name));
        }
    }
    std.mem.sort([]const u8, files.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);
    if (files.items.len == 0) {
        std.debug.print("jim suite: no {s} file in {s}/tests\n", .{ test_suffix, jimtcl_path });
        std.process.exit(1);
    }

    var suite: Suite = .{
        .io = io,
        .jimsh = jimsh,
        .tests = tests,
        .expectations = expectations,
    };
    var file_arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer file_arena.deinit();
    for (files.items) |file| {
        _ = file_arena.reset(.retain_capacity);
        try suite.runFile(file_arena.allocator(), file);
    }
    for (expectations) |expectation| {
        if (!expectation.failed) {
            suite.problem("{s} {s} is recorded as failing on {s}, and did not fail", .{ expectation.file, expectation.id, os_name });
        }
    }

    const totals = suite.totals;
    std.debug.print(
        "jim suite: {d} files on {s}, {d} skipped whole; {d} tests, {d} passed, {d} skipped, {d} failed, {d} failures recorded\n",
        .{ suite.files, os_name, suite.files_skipped, totals.tests, totals.passed, totals.skipped, totals.failed, expectations.len },
    );
    if (suite.problems != 0) {
        std.debug.print("JIM SUITE: {d} problems\n", .{suite.problems});
        std.process.exit(1);
    }
}

fn copyTree(io: Io, gpa: Allocator, source: Io.Dir, dest: Io.Dir) !void {
    var walker = try source.walk(gpa);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        switch (entry.kind) {
            .directory => try dest.createDirPath(io, entry.path),
            .file => try source.copyFile(entry.path, dest, entry.path, io, .{}),
            else => {},
        }
    }
}
