// SPDX-License-Identifier: GPL-3.0-only
//! The T47 DSL differential. One simulator carries upstream's dsl.c and value.c
//! compiled as C; the product simulator carries z47's owners of them and is
//! otherwise built from the same sources. Both run the same scripts and the same
//! commands from a reset calculator, so a difference in what a run prints, how
//! it ends or which files it leaves can only come from the DSL.
//!
//! Each side runs in a sandbox of its own: a copy of its simulator with
//! upstream's res/ beside it. The simulator makes the directory that holds res/
//! its working directory, so a script that writes a relative path writes into
//! the sandbox. The files a case leaves there are compared, then removed.
//!
//! Arguments: <c-simulator> <zig-simulator> <res> <sandbox-root> <commands>
//! <script>... <commands> holds one --exec command per line. A line that starts
//! with # is a comment. The files a command after "names-only " leaves are
//! compared by name and not by content: a full-screen snap paints the status
//! bar's clock, which can move between the two runs. For the same reason, a
//! status line's elapsed time is not compared, and the rest of it is.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

/// A run that outlasts this is stopped and reported. The budget lives here and
/// not in the shell, so a run that never ends is a reported failure.
const run_budget_seconds = 120;
/// The most a run may print on either stream, and the most a file it leaves may
/// hold.
const output_limit = 16 * 1024 * 1024;
const max_failures = 20;

/// The commands initDSL creates. The corpus must reach every one of them.
const dsl_commands = [_][]const u8{
    "asn",       "catfn",  "flag", "hold",     "item",   "loadst",  "menu",
    "nim",       "press",  "reg",  "readp",    "savest", "iofile",  "impreg",
    "expreg",    "expnrg", "snap", "snapmenu", "snapx",  "prttext", "prtsnap",
    "disprealx", "tsvfn",  "var",  "xeq",      "xportp",
};

/// --dslcommands writes its table here, in the working directory.
const command_table = "t47-op-commands.txt";
const names_only_prefix = "names-only ";

const Side = struct {
    name: []const u8,
    dir: Io.Dir,
    exe_name: []const u8,
};

const LeftFile = struct {
    path: []const u8,
    data: []const u8,
};

const Run = struct {
    term: std.process.Child.Term,
    stdout: []const u8,
    stderr: []const u8,
    files: []const LeftFile,
};

const Case = struct {
    label: []const u8,
    args: []const []const u8,
    names_only: bool = false,
    /// The table run leaves the table and prints no session banner.
    table: bool = false,
};

const Differential = struct {
    io: Io,
    sides: [2]Side,
    cases: usize = 0,
    files: usize = 0,
    failures: usize = 0,

    fn fail(self: *Differential, comptime format: []const u8, args: anytype) void {
        std.debug.print("FAIL: " ++ format ++ "\n", args);
        self.failures += 1;
        if (self.failures >= max_failures) {
            std.debug.print("T47 DSL PARITY: stopping after {d} failures\n", .{self.failures});
            std.process.exit(1);
        }
    }

    fn runCase(self: *Differential, arena: Allocator, case: Case) !void {
        self.cases += 1;
        std.debug.print("t47 dsl: {s}\n", .{case.label});
        var runs: [2]Run = undefined;
        for (self.sides, &runs) |side, *run| {
            run.* = try self.runSide(arena, side, case);
        }
        const c = runs[0];
        const zig = runs[1];

        for (self.sides, runs) |side, run| {
            if (run.term != .exited) {
                self.fail("{s}: the {s} side ended with {any}", .{ case.label, side.name, run.term });
            }
        }
        if (!std.meta.eql(c.term, zig.term)) {
            self.fail("{s}: C ended with {any}, Zig with {any}", .{ case.label, c.term, zig.term });
        }
        const banner = if (case.table) "Registered commands written to " else "Registered ";
        if (std.mem.indexOf(u8, c.stdout, banner) == null) {
            self.fail("{s}: the C side printed no '{s}': its DSL did not start", .{ case.label, banner });
        }
        compareText(self, case.label, "stdout", c.stdout, zig.stdout);
        compareText(self, case.label, "stderr", c.stderr, zig.stderr);
        self.compareFiles(case, c.files, zig.files);
    }

    fn runSide(self: *Differential, arena: Allocator, side: Side, case: Case) !Run {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ side.exe_name, "--reset", "--headless" });
        try argv.appendSlice(arena, case.args);
        const result = std.process.run(arena, self.io, .{
            .exe = .{ .path = side.dir },
            .argv = argv.items,
            .cwd = .{ .dir = side.dir },
            .stdout_limit = .limited(output_limit),
            .stderr_limit = .limited(output_limit),
            .timeout = .{ .duration = .{ .raw = .fromSeconds(run_budget_seconds), .clock = .awake } },
        }) catch |err| switch (err) {
            error.Timeout => {
                std.debug.print("T47 DSL PARITY: BUDGET EXCEEDED: the {s} side of {s} ran past {d} seconds\n", .{ side.name, case.label, run_budget_seconds });
                std.process.exit(1);
            },
            error.StreamTooLong => {
                std.debug.print("T47 DSL PARITY: BUDGET EXCEEDED: the {s} side of {s} printed more than {d} bytes\n", .{ side.name, case.label, output_limit });
                std.process.exit(1);
            },
            else => return err,
        };
        return .{
            .term = result.term,
            .stdout = result.stdout,
            .stderr = result.stderr,
            .files = try self.takeLeftFiles(arena, side),
        };
    }

    /// The files a run left in its sandbox, by path, which are then removed so
    /// that the next case starts from the sandbox as it was made.
    fn takeLeftFiles(self: *Differential, arena: Allocator, side: Side) ![]const LeftFile {
        var files: std.ArrayList(LeftFile) = .empty;
        var walker = try side.dir.walkSelectively(arena);
        defer walker.deinit();
        while (try walker.next(self.io)) |entry| {
            const kept = entry.depth() == 1 and
                (std.mem.eql(u8, entry.basename, "res") or std.mem.eql(u8, entry.basename, side.exe_name));
            if (kept) continue;
            switch (entry.kind) {
                .directory => try walker.enter(self.io, entry),
                .file => {
                    const data = try side.dir.readFileAlloc(self.io, entry.path, arena, .limited(output_limit));
                    try files.append(arena, .{ .path = try arena.dupe(u8, entry.path), .data = data });
                },
                else => {},
            }
        }
        std.mem.sort(LeftFile, files.items, {}, struct {
            fn lessThan(_: void, a: LeftFile, b: LeftFile) bool {
                return std.mem.lessThan(u8, a.path, b.path);
            }
        }.lessThan);

        var names: std.ArrayList([]const u8) = .empty;
        var top = side.dir.iterate();
        while (try top.next(self.io)) |entry| {
            if (std.mem.eql(u8, entry.name, "res") or std.mem.eql(u8, entry.name, side.exe_name)) continue;
            try names.append(arena, try arena.dupe(u8, entry.name));
        }
        for (names.items) |name| try side.dir.deleteTree(self.io, name);
        return files.items;
    }

    fn compareFiles(self: *Differential, case: Case, c: []const LeftFile, zig: []const LeftFile) void {
        if (case.table) {
            const table = for (c) |file| {
                if (std.mem.eql(u8, file.path, command_table)) break file;
            } else {
                self.fail("{s}: the C side wrote no {s}", .{ case.label, command_table });
                return;
            };
            if (std.mem.count(u8, table.data, "\n") < 100) {
                self.fail("{s}: the C side's {s} lists fewer than 100 commands", .{ case.label, command_table });
            }
        }
        if (c.len != zig.len) {
            self.fail("{s}: C left {d} files, Zig {d}", .{ case.label, c.len, zig.len });
            for (c) |file| std.debug.print("  C:   {s}\n", .{file.path});
            for (zig) |file| std.debug.print("  Zig: {s}\n", .{file.path});
            return;
        }
        for (c, zig) |c_file, zig_file| {
            self.files += 1;
            if (!std.mem.eql(u8, c_file.path, zig_file.path)) {
                self.fail("{s}: C left {s} where Zig left {s}", .{ case.label, c_file.path, zig_file.path });
            } else if (!case.names_only and !std.mem.eql(u8, c_file.data, zig_file.data)) {
                const at = std.mem.indexOfDiff(u8, c_file.data, zig_file.data).?;
                self.fail("{s}: {s} differs at byte {d} ({d} and {d} bytes)", .{ case.label, c_file.path, at, c_file.data.len, zig_file.data.len });
            }
        }
    }
};

/// printStatus starts each status line with the microseconds since the first,
/// a time no two runs share, printed %10u, so 10 characters wide.
const status_prefix = "Status: ";
const status_time_width = 10;

/// Two lines are the same if they are equal, or if both are status lines equal
/// after the elapsed time.
fn sameLine(first: []const u8, second: []const u8) bool {
    if (std.mem.eql(u8, first, second)) return true;
    const time_end = status_prefix.len + status_time_width;
    if (first.len < time_end or second.len < time_end) return false;
    if (!std.mem.startsWith(u8, first, status_prefix) or !std.mem.startsWith(u8, second, status_prefix)) return false;
    return std.mem.eql(u8, first[time_end..], second[time_end..]);
}

/// Names the first line that differs, which is where a reader starts.
fn compareText(self: *Differential, label: []const u8, stream: []const u8, c: []const u8, zig: []const u8) void {
    if (std.mem.eql(u8, c, zig)) return;
    var c_lines = std.mem.splitScalar(u8, c, '\n');
    var zig_lines = std.mem.splitScalar(u8, zig, '\n');
    var line: usize = 1;
    while (true) : (line += 1) {
        const c_line = c_lines.next();
        const zig_line = zig_lines.next();
        if (c_line == null and zig_line == null) break;
        if (c_line != null and zig_line != null and sameLine(c_line.?, zig_line.?)) continue;
        self.fail("{s}: {s} differs at line {d}\n  C:   {s}\n  Zig: {s}", .{
            label,
            stream,
            line,
            if (c_line) |text| text[0..@min(text.len, 200)] else "<end>",
            if (zig_line) |text| text[0..@min(text.len, 200)] else "<end>",
        });
        return;
    }
}

/// A copy of a directory tree: the sandbox's res/.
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

fn makeSandbox(io: Io, arena: Allocator, root: Io.Dir, name: []const u8, simulator: []const u8, res: Io.Dir) !Side {
    try root.deleteTree(io, name);
    try root.createDirPath(io, name);
    const dir = try root.openDir(io, name, .{ .iterate = true });
    const exe_name = Io.Dir.path.basename(simulator);
    try Io.Dir.cwd().copyFile(simulator, dir, exe_name, io, .{});
    try dir.createDirPath(io, "res");
    const res_copy = try dir.openDir(io, "res", .{});
    defer res_copy.close(io);
    try copyTree(io, arena, res, res_copy);
    return .{ .name = name, .dir = dir, .exe_name = exe_name };
}

/// Whether `word` occurs in `text` as a word of its own, as a command name does.
fn mentions(text: []const u8, word: []const u8) bool {
    var words = std.mem.tokenizeAny(u8, text, " \t\r\n;[]{}\"");
    while (words.next()) |candidate| {
        if (std.mem.eql(u8, candidate, word)) return true;
    }
    return false;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    defer args.deinit();
    _ = args.next();
    const usage = error.Usage;
    const c_simulator = args.next() orelse return usage;
    const zig_simulator = args.next() orelse return usage;
    const res_path = args.next() orelse return usage;
    const sandbox_path = args.next() orelse return usage;
    const commands_path = args.next() orelse return usage;
    var scripts: std.ArrayList([]const u8) = .empty;
    while (args.next()) |script| {
        try scripts.append(arena, try Io.Dir.cwd().realPathFileAlloc(io, script, arena));
    }

    const commands_text = try Io.Dir.cwd().readFileAlloc(io, commands_path, arena, .limited(output_limit));
    var corpus = try std.ArrayList(u8).initCapacity(arena, commands_text.len);
    corpus.appendSliceAssumeCapacity(commands_text);
    for (scripts.items) |script| {
        try corpus.appendSlice(arena, try Io.Dir.cwd().readFileAlloc(io, script, arena, .limited(output_limit)));
    }
    var unreached: usize = 0;
    for (dsl_commands) |command| {
        if (!mentions(corpus.items, command)) {
            std.debug.print("FAIL: the corpus never runs the DSL command {s}\n", .{command});
            unreached += 1;
        }
    }
    if (unreached != 0) std.process.exit(1);

    var res = try Io.Dir.cwd().openDir(io, res_path, .{ .iterate = true });
    defer res.close(io);
    try Io.Dir.cwd().createDirPath(io, sandbox_path);
    var root = try Io.Dir.cwd().openDir(io, sandbox_path, .{});
    defer root.close(io);

    var differential: Differential = .{
        .io = io,
        .sides = .{
            try makeSandbox(io, arena, root, "C", c_simulator, res),
            try makeSandbox(io, arena, root, "Zig", zig_simulator, res),
        },
    };

    var case_arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer case_arena.deinit();

    try differential.runCase(case_arena.allocator(), .{ .label = "--dslcommands", .args = &.{"--dslcommands"}, .table = true });
    for (scripts.items) |script| {
        _ = case_arena.reset(.retain_capacity);
        try differential.runCase(case_arena.allocator(), .{
            .label = Io.Dir.path.basename(script),
            .args = &.{ "--script", script },
        });
    }
    var command_count: usize = 0;
    var lines = std.mem.splitScalar(u8, commands_text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        _ = case_arena.reset(.retain_capacity);
        const names_only = std.mem.startsWith(u8, line, names_only_prefix);
        const command = if (names_only) line[names_only_prefix.len..] else line;
        command_count += 1;
        try differential.runCase(case_arena.allocator(), .{
            .label = command,
            .args = &.{ "--exec", command },
            .names_only = names_only,
        });
    }

    if (differential.failures != 0) {
        std.debug.print("T47 DSL PARITY: {d} differences\n", .{differential.failures});
        std.process.exit(1);
    }
    std.debug.print(
        "t47 dsl: {d} cases on both sides ({d} scripts, {d} commands and the command table), {d} files compared, no differences\n",
        .{ differential.cases, scripts.items.len, command_count, differential.files },
    );
}
