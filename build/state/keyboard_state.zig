// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const abi_host = @import("../abi_host.zig");
const build_common = @import("../common.zig");

pub const RuntimeObjects = struct {
    keyboard_state: *std.Build.Step.Compile,

    pub fn link(self: RuntimeObjects, module: *std.Build.Module) void {
        module.addObject(self.keyboard_state);
    }

    pub fn addToCommand(self: RuntimeObjects, cmd: *std.Build.Step.Run) void {
        cmd.addFileArg2(self.keyboard_state.getEmittedBin(), .{});
    }
};

pub const RuntimeObjectOptions = struct {
    strip: ?bool = null,
    unwind_tables: ?std.lang.UnwindTables = null,
    stack_protector: ?bool = null,
    stack_check: ?bool = null,
    omit_frame_pointer: ?bool = null,
    error_tracing: ?bool = null,
    // CALCMODEL == USER_R47 for the R47 firmware variants (dmcpr47 / dmcp5r47).
    // The DMCP key ring buffer's keyBuffer_pop applies convertKeyCode only under
    // that compile-time model, and the keyboard-state object is shared between a
    // HW's C47 and R47 builds, so the distinction is threaded as a build option.
    is_r47: bool = false,
    // The board this object is compiled for, set by the caller that builds
    // for it; every board fact below derives from it.
    board: build_common.Board = .host,
    // The kind of executable this object is linked into, set by the caller;
    // see build_common.Linkage.
    linkage: build_common.Linkage = .product,
    // SIM_DM42_RAM: a simulator built with the memory of the DM42. Set by the
    // caller that builds t47dm42; false everywhere else.
    sim_dm42_ram: bool = false,
    // T47: upstream's `make t47` build, whose -DT47 undefines MONITOR_IRPRINT.
    // Set by the callers that build t47 and t47dm42; false everywhere else.
    t47: bool = false,
    // OPTION_STRUCTURED_PGM: leavePem runs VALID on the way out of the program
    // editor when AVALID is set, and holds the editor open on a fault. It is set
    // per DM42 package, from build/firmware.zig's dm42Package table. Defaults true
    // (host).
    option_structured_pgm: bool = true,
    // OPTION_IR_PRINTING: the IR printer paths. defines.h drops it on DM42
    // package 1 only; it is set per package from build/firmware.zig's
    // dm42Package table. Defaults true (host).
    ir_printing: bool = true,
    // OPTION_DRG_CFG: DRG during number entry chooses the unit of the number and
    // leaves the entry open. Every target z47 builds defines it. Defaults true.
    option_drg_cfg: bool = true,
    // OPTION_EEX_PREFIX: EEX in number entry opens the SI prefix menu, its long
    // press clears the temporary ENG, and the menu closes on the next key. Every
    // target z47 builds defines it. Defaults true.
    option_eex_prefix: bool = true,
    // Build this object with SanitizerCoverage
    // trace-pc-guard so report-zig-coverage.sh can resolve the keyboard-state Zig
    // owner lines the host coverage harness executes. Measurement-only: set ONLY
    // for the dedicated coverage harness variant, never a product/test object,
    // because the sancov handler symbol is linked only into that binary.
    coverage: bool = false,
};

const replaced_core_sources = [_][]const u8{
    "keyboard.c",
    "c47Extensions/" ++ "keyboardTweak.c",
};

const GeneratedHeaderDirs = struct {
    version_headers_dir: std.Build.LazyPath,
    softmenu_catalogs_dir: std.Build.LazyPath,
    constant_pointers_h_dir: std.Build.LazyPath,
};

pub const HostModuleConfig = struct {
    platform_define: []const u8,
    word_size_define: []const u8,
    raspberry: bool,
    decnumber_fastmul: bool,
    needs_gnu_source: bool,
    have_dladdr: bool,
    generated_headers: GeneratedHeaderDirs,
};

pub const FirmwareModuleConfig = struct {
    board_source_dir: []const u8,
    sdk_include_dir: []const u8,
    board_macro: ?[]const u8 = null,
    decnumber_fastmul: bool,
    generated_headers: GeneratedHeaderDirs,
};

fn addRuntimeObjectWithIncludeDir(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    root_source_file: std.Build.LazyPath,
    options: RuntimeObjectOptions,
) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = root_source_file,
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
    // The DMCP ROM function table the key-queue and LCD wrappers reach on
    // firmware.
    const dmcp_rom_module = build_common.addDmcpRomModule(b, target, optimize, options.board);
    module.addImport("dmcp_rom", dmcp_rom_module);

    addBuildOptions(b, module, options);

    const object = b.addObject(.{
        .name = b.fmt("{s}-keyboard-state", .{name_prefix}),
        .root_module = module,
    });
    if (options.coverage) {
        object.use_llvm = true;
        object.sanitize_coverage_trace_pc_guard = true;
    }
    return object;
}

fn addGeneratedHeaderDirs(module: *std.Build.Module, headers: GeneratedHeaderDirs) void {
    module.addIncludePath(headers.version_headers_dir);
    module.addIncludePath(headers.softmenu_catalogs_dir);
    module.addIncludePath(headers.constant_pointers_h_dir);
}

fn configureHostModule(module: *std.Build.Module, config: HostModuleConfig) void {
    module.addCMacro("PC_BUILD", "1");
    module.addCMacro("__GI_SCANNER__", "1");
    module.addCMacro(config.platform_define, "1");
    module.addCMacro(config.word_size_define, "1");
    if (config.raspberry) {
        module.addCMacro("RASPBERRY", "1");
    }
    if (config.decnumber_fastmul) {
        module.addCMacro("DECNUMBER_FASTMUL", "1");
    }
    if (config.needs_gnu_source) {
        module.addCMacro("_GNU_SOURCE", "1");
    }
    if (config.have_dladdr) {
        module.addCMacro("HAVE_DLADDR", "1");
    }

    module.addIncludePath(build_common.upstreamPath(module.owner, "dep/decNumberICU"));
    module.addIncludePath(build_common.upstreamPath(module.owner, "src/c47"));
    addGeneratedHeaderDirs(module, config.generated_headers);
}

fn configureFirmwareModule(module: *std.Build.Module, config: FirmwareModuleConfig) void {
    module.addCMacro("DMCP_BUILD", "1");
    module.addCMacro("OS32BIT", "1");
    if (config.board_macro) |macro| {
        module.addCMacro(macro, "1");
    }
    if (config.decnumber_fastmul) {
        module.addCMacro("DECNUMBER_FASTMUL", "1");
    }

    module.addIncludePath(build_common.upstreamPath(module.owner, "dep/decNumberICU"));
    module.addIncludePath(build_common.upstreamPath(module.owner, "src/c47"));
    module.addIncludePath(module.owner.path(config.board_source_dir));
    module.addIncludePath(module.owner.path(config.sdk_include_dir));
    addGeneratedHeaderDirs(module, config.generated_headers);
}

/// Adds `keyboard_state_build_options` to `module`: every option the keyboard
/// owners read, always all of them, so an owner never has to probe for one.
pub fn addBuildOptions(b: *std.Build, module: *std.Build.Module, options: RuntimeObjectOptions) void {
    const kb_build_options = b.addOptions();
    kb_build_options.addOption(bool, "is_r47", options.is_r47);
    // OLD_HW selects the DM42 memory pool size, which leavePem uses to find the
    // end of RAM.
    kb_build_options.addOption(bool, "state_old_hw", options.board.isOldHw());
    // RAM_SIZE_IN_BLOCKS, from defines.h.
    kb_build_options.addOption(u16, "ram_size_in_blocks", build_common.Memory.of(options.board, options.sim_dm42_ram).sizeInBlocks(b));
    kb_build_options.addOption(bool, "option_structured_pgm", options.option_structured_pgm);
    kb_build_options.addOption(bool, "ir_printing", options.ir_printing);
    // MONITOR_IRPRINT: defines.h defines it and undefines it under T47.
    kb_build_options.addOption(bool, "monitor_irprint", !options.t47);
    kb_build_options.addOption(bool, "option_drg_cfg", options.option_drg_cfg);
    kb_build_options.addOption(bool, "option_eex_prefix", options.option_eex_prefix);
    // The testSuite compiles with EXTRA_INFO_ON_CALC_ERROR forced to 0, as the
    // firmware does; keep the owner's diagnostics out of both.
    kb_build_options.addOption(bool, "extra_info_on_calc_error", build_common.extraInfoOnCalcError(options.board, options.linkage));
    kb_build_options.addOption(bool, "option_unit_algebra", build_common.unitAlgebra(options.board, options.linkage));
    module.addOptions("keyboard_state_build_options", kb_build_options);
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
    return addHostRuntimeObjectsWithOptions(b, target, optimize, name_prefix, .{
        .platform_define = "LINUX",
        .word_size_define = "OS64BIT",
        .raspberry = false,
        .decnumber_fastmul = false,
        .needs_gnu_source = true,
        .have_dladdr = true,
        .generated_headers = .{
            .version_headers_dir = build_common.upstreamPath(b, "src/c47"),
            .softmenu_catalogs_dir = build_common.upstreamPath(b, "src/c47"),
            .constant_pointers_h_dir = build_common.upstreamPath(b, "src/c47"),
        },
    }, options);
}

pub fn addHostRuntimeObjects(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    config: HostModuleConfig,
) RuntimeObjects {
    return addHostRuntimeObjectsWithOptions(b, target, optimize, name_prefix, config, .{});
}

pub fn addHostRuntimeObjectsWithOptions(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    config: HostModuleConfig,
    options: RuntimeObjectOptions,
) RuntimeObjects {
    const object = addRuntimeObjectWithIncludeDir(b, target, optimize, name_prefix, b.path("src/core/input/keyboard_state.zig"), options);
    configureHostModule(object.root_module, config);
    return .{ .keyboard_state = object };
}

pub fn addFirmwareRuntimeObjects(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    config: FirmwareModuleConfig,
) RuntimeObjects {
    return addFirmwareRuntimeObjectsWithOptions(b, target, optimize, name_prefix, config, .{});
}

pub fn addFirmwareRuntimeObjectsWithOptions(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    config: FirmwareModuleConfig,
    options: RuntimeObjectOptions,
) RuntimeObjects {
    const object = addRuntimeObjectWithIncludeDir(b, target, optimize, name_prefix, b.path("src/core/input/keyboard_state.zig"), options);
    configureFirmwareModule(object.root_module, config);
    return .{ .keyboard_state = object };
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

// NO addParityExecutable HERE, deliberately.
//
// The keyboard parity lane used to be a unit executable with a 238-line
// hand-written oracle covering ~4% of keyboard.c -- and by its own driver's
// admission the handler cases had already been deleted, leaving four pure
// translation helpers checked against a hand-written reference. It is now a
// FULL-CORE differential (build/host/steps.zig: keyboard_state_parity) against
// c43's own keyboard.c.
//
// A unit harness was never possible here: keyboard.c reads GdkEvent fields and
// declares a GdkEventButton by value, so it needs real gtk+-3.0 headers, and it
// leaves 313 symbols undefined. In a full core, which links GTK anyway, all 313
// are already defined -- the stub burden is zero. That inversion is why the
// report chose option C for this file and option A for the others.
