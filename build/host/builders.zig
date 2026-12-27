// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const build_common = @import("../common.zig");
const calc_state = @import("../state/calc_state.zig");
const constants = @import("../constants/constants.zig");
const flags = @import("../state/flags.zig");
const gtk_gui = @import("gtk_gui.zig");
const jim = @import("jim.zig");
const math_command_wrappers = @import("../mathematics/math_command_wrappers.zig");
const memory = @import("../state/memory.zig");
const keyboard_state = @import("../state/keyboard_state.zig");
const program_serialization = @import("../state/program_serialization.zig");
const frontier = @import("../frontier/frontier.zig");
const solve = @import("../solver/solve.zig");
const host_platform = @import("platform.zig");
const register_metadata = @import("../state/register_metadata.zig");
const tone = @import("../ui/tone.zig");
const host_types = @import("types.zig");
const abi_host = @import("../abi_host.zig");

/// The T47 DSL a simulator carries, and the Jim it calls.
pub const Dsl = struct {
    implementation: union(enum) {
        /// Upstream's C: the harness files, repo-relative, that include its
        /// DSL sources.
        c: []const []const u8,
        /// z47's owners of those sources.
        zig,
    },
    jim: jim.Jim,
};

/// The Zig owners of upstream's src/t47 files: t47_dsl.zig of dsl.c, which
/// brings t47_remote.zig of remote.c and t47_hwtest.zig of hwtest.c, and
/// t47_value.zig of value.c.
pub const T47Owner = enum { dsl, value };

/// One T47 owner as an object. It reaches the calculator and the host layer
/// through the C ABI and Jim through the binding, so the executable it joins
/// links a calculator and `with_jim.library`.
pub fn addT47Object(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    owner: T47Owner,
    with_jim: jim.Jim,
) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path(b.fmt("build/host/t47_{t}.zig", .{owner})),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addImport("abi", b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = target,
        .optimize = optimize,
    }));
    module.addImport("jim", jim.addBinding(b, target, optimize, with_jim));
    const options = b.addOptions();
    options.addOption([]const u8, "version_short", build_common.versionStamp(b).short());
    module.addOptions("t47_options", options);
    return b.addObject(.{
        .name = b.fmt("{s}-t47-{t}", .{ name_prefix, owner }),
        .root_module = module,
    });
}

pub fn addSimulator(
    b: *std.Build,
    host_target: std.Build.ResolvedTarget,
    name: []const u8,
    artifact_name: []const u8,
    optimize: std.lang.Optimize,
    core_sources: []const []const u8,
    gtk_sources: []const []const u8,
    common: host_types.CommonConfig,
    version_headers_dir: std.Build.LazyPath,
    generated: host_types.GeneratedOutputs,
    shared: host_types.SharedObjects,
    calc_model: []const u8,
    sanitize_c: ?std.zig.SanitizeC,
    dsl: ?Dsl,
) *std.Build.Step.Compile {
    std.debug.assert(shared.linkage == .product);
    const core_c_flags = build_common.sanitizerCFlags(host_target, sanitize_c);

    const exe = b.addExecutable(.{
        .name = artifact_name,
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
        // Windows only: the process code page becomes UTF-8, so a command line
        // and a file name keep characters the ANSI code page lacks.
        .win32_manifest = b.path("build/host/windows_utf8.manifest"),
    });
    if (sanitize_c) |level| {
        exe.root_module.sanitize_c = level;
    }
    if (host_target.result.os.tag == .windows) {
        exe.subsystem = .windows;
    }
    host_platform.addHostMacros(exe.root_module, common);
    host_platform.addHostSystemPaths(exe.root_module, common);
    if (common.needs_gnu_source) {
        exe.root_module.addCMacro("_GNU_SOURCE", "1");
    }
    if (common.have_dladdr) {
        exe.root_module.addCMacro("HAVE_DLADDR", "1");
    }
    exe.root_module.addCMacro("CALCMODEL", calc_model);
    // The simulator has a serial console port, as src/c47-gtk/meson.build sets it.
    exe.root_module.addCMacro("SERCON_SIM", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47-gtk"));
    exe.root_module.addIncludePath(version_headers_dir);
    exe.root_module.addIncludePath(generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(generated.constant_pointers_h.dirname());
    if (host_target.result.os.tag == .windows) {
        exe.root_module.addWin32ResourceFile(.{
            .file = build_common.upstreamPath(b, b.fmt("src/c47-gtk/{s}-gtk.rc", .{name})),
            .include_paths = &.{
                build_common.upstreamPath(b, "src/c47"),
                version_headers_dir,
            },
        });
    }
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = build_common.sanitizerVendorCFlags(host_target, sanitize_c) });
    std.debug.assert(core_sources.len == 0);
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47-gtk"), .files = gtk_sources, .flags = build_common.common_gtk_c_flags });
    // CALCMODEL as the id typeDefinitions.h gives it: USER_C47 = 46,
    // USER_R47 = 66. Derived once from this sim's compile-time -DCALCMODEL and
    // handed to every owner family that needs the model, so the GTK shell, the
    // save-file identity line and the calcModel global cannot disagree about
    // which calculator this binary is.
    const calc_model_id: u8 = if (std.mem.eql(u8, calc_model, "USER_R47")) 66 else 46;
    gtk_gui.addToModule(b, exe.root_module, host_target, optimize, artifact_name, calc_model_id, dsl != null, shared.t47, shared.linkage);
    if (dsl) |with| {
        switch (with.implementation) {
            .c => |sources| {
                exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/t47"));
                for (with.jim.include_dirs) |dir| exe.root_module.addIncludePath(dir);
                for (sources) |source| {
                    exe.root_module.addCSourceFile(.{ .file = b.path(source), .flags = build_common.common_gtk_c_flags });
                }
            },
            .zig => for (std.enums.values(T47Owner)) |owner| {
                exe.root_module.addObject(addT47Object(b, host_target, optimize, artifact_name, owner, with.jim));
            },
        }
        exe.root_module.linkLibrary(with.jim.library);
        if (with.jim.missing) |step| exe.step.dependOn(step);
    }
    abi_host.addToModule(b, exe.root_module, host_target, optimize, artifact_name);
    memory.addToModule(b, exe.root_module, host_target, optimize, artifact_name, shared.sim_dm42_ram);
    calc_state.addToModule(b, exe.root_module, host_target, optimize, artifact_name, calc_model_id, shared.linkage, shared.sim_dm42_ram);
    program_serialization.addToModule(b, exe.root_module, host_target, optimize, artifact_name, shared.linkage, shared.sim_dm42_ram);
    register_metadata.addToModule(b, exe.root_module, host_target, optimize, artifact_name, shared.linkage, shared.sim_dm42_ram);
    flags.addToModule(b, exe.root_module, host_target, optimize, artifact_name, shared.linkage);
    math_command_wrappers.addToModule(b, exe.root_module, host_target, optimize, artifact_name, shared.linkage);
    solve.addToModule(b, exe.root_module, host_target, optimize, artifact_name, shared.linkage);
    // The frontier calcModel seed makes the R47 sim boot isR47FAM()=true (correct
    // window title + keyboard layout) at startup, matching upstream's -DCALCMODEL
    // static init of calcModel.
    frontier.addToModule(b, exe.root_module, host_target, optimize, artifact_name, calc_model_id, false, shared.linkage, shared.t47, shared.sim_dm42_ram);
    constants.addToModule(b, exe.root_module, host_target, optimize, artifact_name, shared.linkage);
    tone.addToModule(b, exe.root_module, host_target, optimize, artifact_name);
    exe.root_module.addCSourceFile(.{ .file = generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = generated.constant_pointers2_c, .flags = core_c_flags });
    shared.shortint.link(exe.root_module);
    exe.root_module.addObject(shared.keyboard_state.keyboard_state);
    exe.root_module.addObject(shared.stack_state.stack_state);
    host_platform.linkGtk3(exe.root_module, common);
    host_platform.linkGmp(exe.root_module, host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    if (common.needs_libdl) {
        exe.root_module.linkSystemLibrary("dl", .{});
    }
    if (common.with_pulseaudio) {
        exe.root_module.addCMacro("WITH_PULSEAUDIO", "1");
        exe.root_module.linkSystemLibrary("libpulse-simple", .{ .use_pkg_config = .force, .needed = false });
    }
    return exe;
}

// The testSuite HAL (src/testSuite/hal/*: gui/audio/lcd/io/keys/print_ir) is ported
// to build/tests/testsuite_hal.zig. These helpers drop the ported .c
// shims from the collected testSuite C sources and provide the Zig replacement
// object, used by the main testSuite here and the oracle mini-suites in
// steps.zig.
//
// Basenames (no extension) of the ported testSuite HAL units. Kept extension-
// less so the C-dependency auditor (which scans .zig for path-like .c string
// literals) does not re-flag them as dependencies.
const ported_testsuite_hal = [_][]const u8{ "print_ir", "gui", "audio", "lcd", "io", "keys" };

pub fn addTestSuiteHalObject(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("build/tests/testsuite_hal.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    // C47_PATH_MAX, the width of _ioFileNameOverride.
    module.addImport("abi", b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = target,
        .optimize = optimize,
    }));
    return b.addObject(.{
        .name = b.fmt("{s}-testsuite-hal", .{name_prefix}),
        .root_module = module,
    });
}

// testSuite.c ships the upstream runner's main(). The build renames it so
// build/tests/testsuite_main.zig can own the entry point and install the
// core->shell host hooks (abi.host) before any calculator code runs, which is
// what the interactive entry points do and what upstream gets by linking the
// shell functions directly.
const testsuite_main_source = "testSuite.c";
const testsuite_main_rename = "-Dmain=z47_testsuite_main";

pub fn addTestSuiteMainObject(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("build/tests/testsuite_main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addImport("abi", b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = target,
        .optimize = optimize,
    }));
    return b.addObject(.{
        .name = b.fmt("{s}-testsuite-main", .{name_prefix}),
        .root_module = module,
    });
}

fn withoutSource(b: *std.Build, sources: []const []const u8, drop: []const u8) ![][]const u8 {
    var kept = try std.ArrayList([]const u8).initCapacity(b.allocator, sources.len);
    errdefer kept.deinit(b.allocator);
    for (sources) |source| {
        if (!std.mem.eql(u8, source, drop)) {
            try kept.append(b.allocator, source);
        }
    }
    return try kept.toOwnedSlice(b.allocator);
}

pub fn filterTestSuiteHal(b: *std.Build, sources: []const []const u8) ![][]const u8 {
    var filtered = try std.ArrayList([]const u8).initCapacity(b.allocator, sources.len);
    errdefer filtered.deinit(b.allocator);
    outer: for (sources) |source| {
        if (std.mem.startsWith(u8, source, "hal/")) {
            const rest = source["hal/".len..];
            for (ported_testsuite_hal) |name| {
                // match exactly "<name>.c" (rest == name ++ ".c")
                if (rest.len == name.len + 2 and std.mem.startsWith(u8, rest, name) and
                    rest[name.len] == '.' and rest[name.len + 1] == 'c')
                {
                    continue :outer;
                }
            }
        }
        try filtered.append(b.allocator, source);
    }
    return try filtered.toOwnedSlice(b.allocator);
}

pub fn addTestSuite(
    b: *std.Build,
    host_target: std.Build.ResolvedTarget,
    name: []const u8,
    optimize: std.lang.Optimize,
    core_sources: []const []const u8,
    test_sources: []const []const u8,
    common: host_types.CommonConfig,
    version_headers_dir: std.Build.LazyPath,
    generated: host_types.GeneratedOutputs,
    shared: host_types.SharedObjects,
    sanitize_c: ?std.zig.SanitizeC,
) *std.Build.Step.Compile {
    std.debug.assert(shared.linkage == .testsuite);
    const core_c_flags = build_common.sanitizerCFlags(host_target, sanitize_c);

    const exe = b.addExecutable(.{
        .name = name,
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    if (sanitize_c) |level| {
        exe.root_module.sanitize_c = level;
    }
    host_platform.addHostMacros(exe.root_module, common);
    host_platform.addHostSystemPaths(exe.root_module, common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(version_headers_dir);
    exe.root_module.addIncludePath(generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = build_common.sanitizerVendorCFlags(host_target, sanitize_c) });
    std.debug.assert(core_sources.len == 0);
    const hal_filtered: []const []const u8 = filterTestSuiteHal(b, test_sources) catch test_sources;
    const filtered_test_sources: []const []const u8 = withoutSource(b, hal_filtered, testsuite_main_source) catch hal_filtered;
    const testsuite_main_flags = std.mem.concat(b.allocator, []const u8, &.{ core_c_flags, &.{testsuite_main_rename} }) catch @panic("OOM");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/testSuite"), .files = filtered_test_sources, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/" ++ testsuite_main_source), .flags = testsuite_main_flags });
    exe.root_module.addObject(addTestSuiteHalObject(b, host_target, optimize, name));
    exe.root_module.addObject(addTestSuiteMainObject(b, host_target, optimize, name));
    abi_host.addToModule(b, exe.root_module, host_target, optimize, name);
    memory.addToModule(b, exe.root_module, host_target, optimize, name, shared.sim_dm42_ram);
    calc_state.addToModule(b, exe.root_module, host_target, optimize, name, 46, shared.linkage, shared.sim_dm42_ram); // testSuite is the C47 model
    program_serialization.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage, shared.sim_dm42_ram);
    register_metadata.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage, shared.sim_dm42_ram);
    flags.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    math_command_wrappers.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    solve.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    frontier.addToModule(b, exe.root_module, host_target, optimize, name, 46, false, shared.linkage, shared.t47, shared.sim_dm42_ram); // testSuite is the C47 model
    constants.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    tone.addToModule(b, exe.root_module, host_target, optimize, name);
    exe.root_module.addCSourceFile(.{ .file = generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = generated.constant_pointers2_c, .flags = core_c_flags });
    shared.shortint.link(exe.root_module);
    exe.root_module.addObject(shared.keyboard_state.keyboard_state);
    exe.root_module.addObject(shared.stack_state.stack_state);
    host_platform.linkGtk3(exe.root_module, common);
    host_platform.linkGmp(exe.root_module, host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}

// Save/load round-trip parity harness. Mirrors addTestSuite's full object graph
// (the real calculator core + calc_state) but swaps testSuite.c's main for the
// save_load_roundtrip_harness.c driver, so it exercises the ACTUAL save/restore
// serialization. Used to verify a Zig port of the save/restore bodies.
pub fn addFullCoreHarness(
    b: *std.Build,
    host_target: std.Build.ResolvedTarget,
    name: []const u8,
    harness_source: []const u8,
    optimize: std.lang.Optimize,
    core_sources: []const []const u8,
    test_sources: []const []const u8,
    common: host_types.CommonConfig,
    version_headers_dir: std.Build.LazyPath,
    generated: host_types.GeneratedOutputs,
    shared: host_types.SharedObjects,
    sanitize_c: ?std.zig.SanitizeC,
    coverage: bool,
) *std.Build.Step.Compile {
    std.debug.assert(shared.linkage == .testsuite);
    const core_c_flags = build_common.sanitizerCFlags(host_target, sanitize_c);

    const exe = b.addExecutable(.{
        .name = name,
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    if (sanitize_c) |level| {
        exe.root_module.sanitize_c = level;
    }
    host_platform.addHostMacros(exe.root_module, common);
    host_platform.addHostSystemPaths(exe.root_module, common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(version_headers_dir);
    exe.root_module.addIncludePath(generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = build_common.sanitizerVendorCFlags(host_target, sanitize_c) });
    std.debug.assert(core_sources.len == 0);
    _ = test_sources;
    exe.root_module.addCSourceFile(.{ .file = b.path(harness_source), .flags = core_c_flags });
    exe.root_module.addObject(addTestSuiteHalObject(b, host_target, optimize, name));
    abi_host.addToModule(b, exe.root_module, host_target, optimize, name);
    memory.addToModule(b, exe.root_module, host_target, optimize, name, shared.sim_dm42_ram);
    calc_state.addToModule(b, exe.root_module, host_target, optimize, name, 46, shared.linkage, shared.sim_dm42_ram); // testSuite is the C47 model
    program_serialization.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage, shared.sim_dm42_ram);
    register_metadata.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage, shared.sim_dm42_ram);
    flags.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    math_command_wrappers.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    solve.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    frontier.addToModule(b, exe.root_module, host_target, optimize, name, 46, coverage, shared.linkage, shared.t47, shared.sim_dm42_ram); // C47 model
    constants.addToModule(b, exe.root_module, host_target, optimize, name, shared.linkage);
    tone.addToModule(b, exe.root_module, host_target, optimize, name);
    exe.root_module.addCSourceFile(.{ .file = generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = generated.constant_pointers2_c, .flags = core_c_flags });
    shared.shortint.link(exe.root_module);
    exe.root_module.addObject(shared.keyboard_state.keyboard_state);
    exe.root_module.addObject(shared.stack_state.stack_state);
    host_platform.linkGtk3(exe.root_module, common);
    host_platform.linkGmp(exe.root_module, host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}
