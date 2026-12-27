// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const build_common = @import("../common.zig");
const abi_host = @import("../abi_host.zig");
const host_platform = @import("../host/platform.zig");
const host_types = @import("../host/types.zig");

pub const RuntimeObjects = struct {
    program_serialization: *std.Build.Step.Compile,

    pub fn addToCommand(self: RuntimeObjects, cmd: *std.Build.Step.Run) void {
        cmd.addFileArg2(self.program_serialization.getEmittedBin(), .{});
    }
};

pub const RuntimeObjectOptions = struct {
    // The board this object is compiled for, set by the caller that builds
    // for it; every board fact below derives from it.
    board: build_common.Board = .host,
    // The kind of executable this object is linked into, set by the caller;
    // see build_common.Linkage.
    linkage: build_common.Linkage = .product,
    // SIM_DM42_RAM: a simulator built with the memory of the DM42. Set by the
    // caller that builds t47dm42; false everywhere else.
    sim_dm42_ram: bool = false,
    // OPTION_STRUCTURED_PGM: the exported and stored program is refused while a
    // structure carries no partner number, a load runs VALID under AVALID, and the
    // listing indents a structure's body (OPTION_STRUCT_INDENT, which structured.h
    // defines inside the same guard). It is set per DM42 package, from
    // build/firmware.zig's dm42Package table; DMCP5 and host have it.
    option_structured_pgm: bool = true,
    // OPTION_IR_PRINTING: the IR printer paths. defines.h drops it on DM42
    // package 1 only; it is set per package from build/firmware.zig's
    // dm42Package table. Defaults true (host).
    ir_printing: bool = true,
    strip: ?bool = null,
    unwind_tables: ?std.lang.UnwindTables = null,
    stack_protector: ?bool = null,
    stack_check: ?bool = null,
    omit_frame_pointer: ?bool = null,
    error_tracing: ?bool = null,
};

const replaced_core_sources = [_][]const u8{
    "saveRestorePrograms.c",
};

fn addRuntimeObject(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    options: RuntimeObjectOptions,
) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("src/core/program/program_serialization.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(target),
        .strip = options.strip,
        .unwind_tables = options.unwind_tables,
        .stack_protector = options.stack_protector,
        .stack_check = options.stack_check,
        .omit_frame_pointer = options.omit_frame_pointer,
        .error_tracing = options.error_tracing,
    });
    // L1 shared ABI bindings.
    const abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addImport("abi", abi_module);
    const build_options = b.addOptions();
    // OLD_HW selects the DM42 memory pool size.
    build_options.addOption(bool, "state_old_hw", options.board.isOldHw());
    // RAM_SIZE_IN_BLOCKS, from defines.h.
    build_options.addOption(u16, "ram_size_in_blocks", build_common.Memory.of(options.board, options.sim_dm42_ram).sizeInBlocks(b));
    build_options.addOption(bool, "option_structured_pgm", options.option_structured_pgm);
    build_options.addOption(bool, "ir_printing", options.ir_printing);
    build_options.addOption(bool, "extra_info_on_calc_error", build_common.extraInfoOnCalcError(options.board, options.linkage));
    module.addOptions("program_serialization_build_options", build_options);
    // The DMCP ROM shim is shared by the calc-state and program-serialization
    // owners, so it is a REGISTERED module: directory-free, letting each owner
    // family live in its own subdirectory without a cross-module relative import.
    const dmcp_rom_module = build_common.addDmcpRomModule(b, target, optimize, options.board);
    module.addImport("dmcp_rom", dmcp_rom_module);

    return b.addObject(.{
        .name = b.fmt("{s}-program-serialization", .{name_prefix}),
        .root_module = module,
    });
}

pub fn addRuntimeObjects(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
) RuntimeObjects {
    return addRuntimeObjectsWithOptions(b, target, optimize, name_prefix, .{});
}

pub fn addRuntimeObjectsWithOptions(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    options: RuntimeObjectOptions,
) RuntimeObjects {
    return .{
        .program_serialization = addRuntimeObject(b, target, optimize, name_prefix, options),
    };
}

pub fn filterCoreSources(b: *std.Build, core_sources: [][]const u8) ![][]const u8 {
    var filtered = try std.ArrayList([]const u8).initCapacity(b.allocator, core_sources.len);
    errdefer filtered.deinit(b.allocator);

    outer: for (core_sources) |source| {
        for (replaced_core_sources) |removed| {
            if (std.mem.eql(u8, source, removed)) {
                continue :outer;
            }
        }
        try filtered.append(b.allocator, source);
    }

    return try filtered.toOwnedSlice(b.allocator);
}

pub fn addToModule(
    b: *std.Build,
    module: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    linkage: build_common.Linkage,
    sim_dm42_ram: bool,
) void {
    const runtime_object = addRuntimeObject(b, target, optimize, name_prefix, .{ .linkage = linkage, .sim_dm42_ram = sim_dm42_ram });

    module.addObject(runtime_object);
}

pub fn addParityExecutable(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    common: host_types.CommonConfig,
) *std.Build.Step.Compile {
    const runtime_object = addRuntimeObject(b, target, optimize, "parity", .{ .linkage = .fake_harness });
    const exe = b.addExecutable(.{
        .name = "program-serialization-parity",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, target, optimize, "program-serialization-parity");

    // The oracle compiles c43's own saveRestorePrograms.c, which reaches c43's
    // defines.h / items.h / typeDefinitions.h / hal/io.h. Those refuse to compile
    // without knowing which build they are in, so the lane takes the SAME
    // PC_BUILD/platform/word-size macros the product host build uses.
    host_platform.addHostMacros(exe.root_module, common);

    exe.root_module.addIncludePath(b.path("build/tests/program_serialization"));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/program_serialization/program_serialization_fake_runtime.c"), .flags = &.{} });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/program_serialization/program_serialization_oracle.c"), .flags = &.{} });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/program_serialization/program_serialization_parity.c"), .flags = &.{} });
    exe.root_module.addObject(runtime_object);
    return exe;
}
