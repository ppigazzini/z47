// SPDX-License-Identifier: GPL-3.0-only
//! Two simulators run the same T47 scripts and commands from a reset calculator,
//! and what each run prints, how it ends and which files it leaves are compared.
//!
//! In `same` mode, the T47 DSL differential: the first simulator carries
//! upstream's src/t47 compiled as C, the second z47's owners of those files,
//! and both are otherwise built from the same sources, so any difference can only
//! come from the DSL.
//!
//! In `t47` mode, the R47 simulator against the t47 executable, which is the
//! same simulator built as upstream's `make t47` builds it. -DT47 undefines
//! MONITOR_IRPRINT and VERBOSE_MINIMUM, so t47 must print what the R47 simulator
//! prints less the lines those two switches guard, and match it in all else
//! but one register: the refresh trace VERBOSE_MINIMUM guards formats through
//! TEMP_REGISTER_1, so a state the R47 simulator saves holds a value there that
//! t47's does not, as upstream's do. A run that removes no line of either switch
//! fails, since it could not tell a switch left on from one turned off.
//!
//! In `product` mode, upstream's t47, built by upstream's own make t47 at the
//! pin, against z47's t47. Neither side shares a build with the other, so a
//! difference can come from anything z47 ports, the host layer included.
//!
//! Each side runs in a sandbox of its own: a copy of its simulator with
//! upstream's res/ beside it. The simulator makes the directory that holds res/
//! its working directory, so a script that writes a relative path writes into
//! the sandbox. The files a case leaves there are compared, then removed.
//!
//! Arguments: same|t47|product <first-simulator> <second-simulator> <res> <sandbox-root>
//! <commands> <script>... A <script> that ends in .txt is a test file in the old
//! testSuite format, run with --hwtest, and any other runs with --script.
//! <commands> holds one --exec command per line. A line that starts with # is a
//! comment. The files a command after "names-only "
//! leaves are compared by name and not by content: a full-screen snap paints the
//! status bar's clock, which can move between the two runs. For the same reason,
//! a status line's elapsed time is not compared, and the rest of it is.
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
/// How much of a differing file's line is printed on either side of the first
/// byte that differs.
const diff_context = 60;

/// The commands initDSL creates. The corpus must reach every one of them.
const dsl_commands = [_][]const u8{
    "asn",       "catfn",  "flag",    "freezeclock", "hold",   "item",   "loadst",
    "menu",      "menus",  "nim",     "pemstate",    "press",  "reg",    "readp",
    "savest",    "serve",  "iofile",  "impreg",      "expreg", "expnrg", "snap",
    "snapmenu",  "snapx",  "prttext", "prtsnap",     "tsvfn",  "var",    "xeq",
    "disprealx", "xportp",
};

/// A command whose output holds characters no Windows ANSI code page does, so a
/// simulator that decodes its command line through one prints '?' for them.
/// Both sides share the host layer that decodes it, so only an absolute check
/// sees this.
const command_line_probe = "puts {⎙x yˣ}";
const command_line_probe_output = "⎙x yˣ";

/// The end of a test file's name, which --hwtest runs.
const test_file_suffix = ".txt";

/// --dslcommands writes its table here, in the working directory.
const command_table = "t47-op-commands.txt";
const names_only_prefix = "names-only ";

const Mode = enum { same, t47, product };

/// The lines the R47 simulator prints and t47 does not, by the text each starts
/// with: every MONITOR_IRPRINT line, and the VERBOSE_MINIMUM lines z47 prints.
const monitor_irprint_lines = [_][]const u8{"**[DL]** "};
const verbose_minimum_lines = [_][]const u8{
    "addItemToNimBuffer: delayCloseNim=",
    "   refrsh(",
    "----------- ############################ CREATING ",
    "Checking all btn widgets for consistency...",
    "Consistency check complete - none found.",
    // reallyRunFunction decodes the item's names to ASCII under the switch, and
    // stringToASCII reports a glyph it cannot name.
    "Not decoded, replace with _: ",
};

/// The refresh trace (screen.c's refreshScreen) writes screenUpdatingMode into
/// TEMP_REGISTER_1 to format it, and a saved state lists every global register,
/// so in t47 mode a state file is compared less that register's type and value.
/// defines.h numbers TEMP_REGISTER_1 135, and the next record is 136.
const trace_scratch_record = "\nR135\n";
const after_trace_scratch_record = "\nR136\n";
const state_file_suffix = ".s47";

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
    /// Output each side must print, whatever the other prints.
    must_print: ?[]const u8 = null,
};

const Differential = struct {
    io: Io,
    mode: Mode,
    title: []const u8,
    sides: [2]Side,
    cases: usize = 0,
    files: usize = 0,
    failures: usize = 0,
    /// In t47 mode, the lines removed from the first side's output, for
    /// MONITOR_IRPRINT and for VERBOSE_MINIMUM.
    monitor_irprint_removed: usize = 0,
    verbose_minimum_removed: usize = 0,
    /// In t47 mode, the state files that differ only in TEMP_REGISTER_1.
    trace_scratch_differed: usize = 0,

    fn fail(self: *Differential, comptime format: []const u8, args: anytype) void {
        std.debug.print("FAIL: " ++ format ++ "\n", args);
        self.failures += 1;
        if (self.failures >= max_failures) {
            std.debug.print("{s}: stopping after {d} failures\n", .{ self.title, self.failures });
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
        const first = runs[0];
        const second = runs[1];

        for (self.sides, runs) |side, run| {
            if (run.term != .exited) {
                self.fail("{s}: the {s} side ended with {any}", .{ case.label, side.name, run.term });
            }
        }
        if (!std.meta.eql(first.term, second.term)) {
            self.fail("{s}: {s} ended with {any}, {s} with {any}", .{ case.label, self.sides[0].name, first.term, self.sides[1].name, second.term });
        }
        const banner = if (case.table) "Registered commands written to " else "Registered ";
        if (std.mem.indexOf(u8, first.stdout, banner) == null) {
            self.fail("{s}: the {s} side printed no '{s}': its DSL did not start", .{ case.label, self.sides[0].name, banner });
        }
        if (case.must_print) |text| {
            for (self.sides, runs) |side, run| {
                if (std.mem.indexOf(u8, run.stdout, text) == null) {
                    self.fail("{s}: the {s} side printed no \"{f}\": its command line did not arrive as UTF-8", .{ case.label, side.name, std.zig.fmtString(text) });
                }
            }
        }
        const expected_stdout = switch (self.mode) {
            .same, .product => first.stdout,
            .t47 => try self.withoutSwitchedLines(arena, first.stdout),
        };
        compareText(self, case.label, "stdout", expected_stdout, second.stdout);
        compareText(self, case.label, "stderr", first.stderr, second.stderr);
        self.compareFiles(case, first.files, second.files);
    }

    /// The first side's output less the lines t47 does not print.
    fn withoutSwitchedLines(self: *Differential, arena: Allocator, text: []const u8) ![]const u8 {
        var kept: std.ArrayList(u8) = .empty;
        var lines = std.mem.splitScalar(u8, text, '\n');
        var first_line = true;
        while (lines.next()) |line| {
            if (startsWithAny(line, &monitor_irprint_lines)) {
                self.monitor_irprint_removed += 1;
                continue;
            }
            if (startsWithAny(line, &verbose_minimum_lines)) {
                self.verbose_minimum_removed += 1;
                continue;
            }
            if (!first_line) try kept.append(arena, '\n');
            try kept.appendSlice(arena, line);
            first_line = false;
        }
        return kept.items;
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
                std.debug.print("{s}: BUDGET EXCEEDED: the {s} side of {s} ran past {d} seconds\n", .{ self.title, side.name, case.label, run_budget_seconds });
                std.process.exit(1);
            },
            error.StreamTooLong => {
                std.debug.print("{s}: BUDGET EXCEEDED: the {s} side of {s} printed more than {d} bytes\n", .{ self.title, side.name, case.label, output_limit });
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

    fn compareFiles(self: *Differential, case: Case, first: []const LeftFile, second: []const LeftFile) void {
        const names = .{ self.sides[0].name, self.sides[1].name };
        if (case.table) {
            const table = for (first) |file| {
                if (std.mem.eql(u8, file.path, command_table)) break file;
            } else {
                self.fail("{s}: the {s} side wrote no {s}", .{ case.label, names[0], command_table });
                return;
            };
            if (std.mem.count(u8, table.data, "\n") < 100) {
                self.fail("{s}: the {s} side's {s} lists fewer than 100 commands", .{ case.label, names[0], command_table });
            }
        }
        if (first.len != second.len) {
            self.fail("{s}: {s} left {d} files, {s} {d}", .{ case.label, names[0], first.len, names[1], second.len });
            for (first) |file| std.debug.print("  {s}: {s}\n", .{ names[0], file.path });
            for (second) |file| std.debug.print("  {s}: {s}\n", .{ names[1], file.path });
            return;
        }
        for (first, second) |first_file, second_file| {
            self.files += 1;
            std.debug.print("  left {s}, {d} bytes\n", .{ first_file.path, first_file.data.len });
            if (!std.mem.eql(u8, first_file.path, second_file.path)) {
                self.fail("{s}: {s} left {s} where {s} left {s}", .{ case.label, names[0], first_file.path, names[1], second_file.path });
            } else if (!case.names_only and !std.mem.eql(u8, first_file.data, second_file.data)) {
                if (self.mode == .t47 and std.mem.endsWith(u8, first_file.path, state_file_suffix) and
                    sameButTraceScratch(first_file.data, second_file.data))
                {
                    self.trace_scratch_differed += 1;
                    continue;
                }
                const at = std.mem.indexOfDiff(u8, first_file.data, second_file.data).?;
                self.fail("{s}: {s} differs at byte {d} ({d} and {d} bytes)", .{ case.label, first_file.path, at, first_file.data.len, second_file.data.len });
                for (self.sides, [_][]const u8{ first_file.data, second_file.data }) |side, data| {
                    std.debug.print("  {s}: \"{f}\"\n", .{ side.name, std.zig.fmtString(lineAround(data, at)) });
                }
            }
        }
    }
};

/// The line of `data` that holds byte `at`, or its end when `at` is past it,
/// cut to `diff_context` bytes on either side of `at`.
fn lineAround(data: []const u8, at: usize) []const u8 {
    const from = @min(at, data.len);
    const line_start = if (std.mem.findScalarLast(u8, data[0..from], '\n')) |newline| newline + 1 else 0;
    const line_end = std.mem.findScalarPos(u8, data, from, '\n') orelse data.len;
    return data[@max(line_start, from -| diff_context)..@min(line_end, from + diff_context)];
}

fn startsWithAny(line: []const u8, prefixes: []const []const u8) bool {
    for (prefixes) |prefix| {
        if (std.mem.startsWith(u8, line, prefix)) return true;
    }
    return false;
}

/// A saved state as the text up to TEMP_REGISTER_1's type and the text from the
/// next register on, or null when it lists neither.
fn aroundTraceScratch(state: []const u8) ?[2][]const u8 {
    const record = std.mem.indexOf(u8, state, trace_scratch_record) orelse return null;
    const value = record + trace_scratch_record.len;
    const next = std.mem.indexOfPos(u8, state, value, after_trace_scratch_record) orelse return null;
    return .{ state[0..value], state[next..] };
}

/// Two saved states are the same but for TEMP_REGISTER_1 if both list it and
/// all else is equal.
fn sameButTraceScratch(first: []const u8, second: []const u8) bool {
    const first_parts = aroundTraceScratch(first) orelse return false;
    const second_parts = aroundTraceScratch(second) orelse return false;
    return std.mem.eql(u8, first_parts[0], second_parts[0]) and std.mem.eql(u8, first_parts[1], second_parts[1]);
}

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
fn compareText(self: *Differential, label: []const u8, stream: []const u8, first: []const u8, second: []const u8) void {
    if (std.mem.eql(u8, first, second)) return;
    var first_lines = std.mem.splitScalar(u8, first, '\n');
    var second_lines = std.mem.splitScalar(u8, second, '\n');
    var line: usize = 1;
    while (true) : (line += 1) {
        const first_line = first_lines.next();
        const second_line = second_lines.next();
        if (first_line == null and second_line == null) break;
        if (first_line != null and second_line != null and sameLine(first_line.?, second_line.?)) continue;
        self.fail("{s}: {s} differs at line {d}\n  {s}: {s}\n  {s}: {s}", .{
            label,
            stream,
            line,
            self.sides[0].name,
            if (first_line) |text| text[0..@min(text.len, 200)] else "<end>",
            self.sides[1].name,
            if (second_line) |text| text[0..@min(text.len, 200)] else "<end>",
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
    const mode = std.meta.stringToEnum(Mode, args.next() orelse return usage) orelse return usage;
    const first_simulator = args.next() orelse return usage;
    const second_simulator = args.next() orelse return usage;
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

    const side_names: [2][]const u8 = switch (mode) {
        .same => .{ "C", "Zig" },
        .t47 => .{ "r47", "t47" },
        .product => .{ "upstream", "z47" },
    };
    var differential: Differential = .{
        .io = io,
        .mode = mode,
        .title = switch (mode) {
            .same => "T47 DSL PARITY",
            .t47 => "T47 TRACE SPEC",
            .product => "T47 PRODUCT PARITY",
        },
        .sides = .{
            try makeSandbox(io, arena, root, side_names[0], first_simulator, res),
            try makeSandbox(io, arena, root, side_names[1], second_simulator, res),
        },
    };

    var case_arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer case_arena.deinit();

    try differential.runCase(case_arena.allocator(), .{ .label = "--dslcommands", .args = &.{"--dslcommands"}, .table = true });
    try differential.runCase(case_arena.allocator(), .{
        .label = command_line_probe,
        .args = &.{ "--exec", command_line_probe },
        .must_print = command_line_probe_output,
    });
    for (scripts.items) |script| {
        _ = case_arena.reset(.retain_capacity);
        try differential.runCase(case_arena.allocator(), .{
            .label = Io.Dir.path.basename(script),
            .args = &.{ if (std.mem.endsWith(u8, script, test_file_suffix)) "--hwtest" else "--script", script },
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

    if (mode == .t47) {
        if (differential.monitor_irprint_removed == 0) {
            differential.fail("the R47 simulator printed no MONITOR_IRPRINT line, so the run cannot show t47 leaves them out", .{});
        }
        if (differential.verbose_minimum_removed == 0) {
            differential.fail("the R47 simulator printed no VERBOSE_MINIMUM line, so the run cannot show t47 leaves them out", .{});
        }
    }
    if (differential.failures != 0) {
        std.debug.print("{s}: {d} differences\n", .{ differential.title, differential.failures });
        std.process.exit(1);
    }
    std.debug.print(
        "t47 dsl: {d} cases on both sides ({d} scripts and test files, {d} commands, the command table and the command-line probe), {d} files compared, no differences\n",
        .{ differential.cases, scripts.items.len, command_count, differential.files },
    );
    if (mode == .t47) {
        std.debug.print(
            "t47 trace: t47 printed the R47 simulator's output less {d} MONITOR_IRPRINT and {d} VERBOSE_MINIMUM lines; {d} saved states differ only in TEMP_REGISTER_1\n",
            .{ differential.monitor_irprint_removed, differential.verbose_minimum_removed, differential.trace_scratch_differed },
        );
    }
}
