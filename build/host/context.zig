// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const build_common = @import("../common.zig");
const calc_state = @import("../state/calc_state.zig");
const constants = @import("../constants/constants.zig");
const gtk_gui = @import("gtk_gui.zig");
const math_command_wrappers = @import("../mathematics/math_command_wrappers.zig");
const shortint = @import("../shortint/shortint.zig");
const flags = @import("../state/flags.zig");
const keyboard_state = @import("../state/keyboard_state.zig");
const memory = @import("../state/memory.zig");
const program_serialization = @import("../state/program_serialization.zig");
const frontier = @import("../frontier/frontier.zig");
const solve = @import("../solver/solve.zig");
const register_metadata = @import("../state/register_metadata.zig");
const stack = @import("../state/stack.zig");
const tone = @import("../ui/tone.zig");
const host_generated = @import("generated.zig");
const host_platform = @import("platform.zig");
const host_types = @import("types.zig");

// The src/c47 files upstream compiles into its simulator alone, never into its
// core list (usbcon_src in src/c47/meson.build). The core list is what the
// math-only lanes compile as C, beside testSuite.c; the simulator takes these
// from their Zig owners, which frontier_replaced_core_sources.txt lists.
const replaced_core_sources = [_][]const u8{
    "c47Extensions/usbcon.c",
};

fn withoutSimulatorOnlySources(b: *std.Build, sources: [][]const u8) ![][]const u8 {
    var kept = try std.ArrayList([]const u8).initCapacity(b.allocator, sources.len);
    errdefer kept.deinit(b.allocator);
    outer: for (sources) |source| {
        for (replaced_core_sources) |replaced| {
            if (std.mem.eql(u8, source, replaced)) continue :outer;
        }
        try kept.append(b.allocator, source);
    }
    return try kept.toOwnedSlice(b.allocator);
}

pub fn prepareContext(
    b: *std.Build,
    optimize: std.lang.Optimize,
    raspberry: bool,
    decnumber_fastmul: bool,
) !host_types.Context {
    const host_target = build_common.resolveBuildHostTarget(b);
    const common = try host_platform.resolveCommonConfig(b, host_target, raspberry, decnumber_fastmul);
    const core_sources = try withoutSimulatorOnlySources(b, try build_common.collectRelativeCFiles(b, build_common.upstreamPathString(b, "src/c47")));
    const core_sources_without_shortint = try shortint.filterCoreSources(b, core_sources);
    const core_sources_without_register_metadata = try register_metadata.filterCoreSources(b, core_sources_without_shortint);
    const core_sources_without_state = try stack.filterCoreSources(b, core_sources_without_register_metadata);
    const core_sources_without_flags = try flags.filterCoreSources(b, core_sources_without_state);
    const core_sources_without_memory = try memory.filterCoreSources(b, core_sources_without_flags);
    const core_sources_without_program_serialization = try program_serialization.filterCoreSources(b, core_sources_without_memory);
    const core_sources_without_calc_state = try calc_state.filterCoreSources(b, core_sources_without_program_serialization);
    const core_sources_without_keyboard_state = try keyboard_state.filterCoreSources(b, core_sources_without_calc_state);
    const core_sources_without_math_command_wrappers = try math_command_wrappers.filterCoreSources(b, core_sources_without_keyboard_state);
    const core_sources_without_solver = try solve.filterCoreSources(b, core_sources_without_math_command_wrappers);
    const core_sources_without_frontier = try frontier.filterCoreSources(b, core_sources_without_solver);
    const core_sources_without_constants = try constants.filterCoreSources(b, core_sources_without_frontier);
    const core_sources_without_tone = try tone.filterCoreSources(b, core_sources_without_constants);

    const version_headers_dir = try host_generated.addVersionHeaders(b);
    const generated = try host_generated.addGeneratorSteps(b, host_target, optimize, common);

    const gtk_sources = try build_common.collectRelativeCFiles(b, build_common.upstreamPathString(b, "src/c47-gtk"));

    const keyboard_config: keyboard_state.HostModuleConfig = .{
        .platform_define = common.platform_define,
        .word_size_define = common.word_size_define,
        .raspberry = common.raspberry,
        .decnumber_fastmul = common.decnumber_fastmul,
        .needs_gnu_source = common.needs_gnu_source,
        .have_dladdr = common.have_dladdr,
        .generated_headers = .{
            .version_headers_dir = version_headers_dir,
            .softmenu_catalogs_dir = generated.softmenu_catalogs.dirname(),
            .constant_pointers_h_dir = generated.constant_pointers_h.dirname(),
        },
    };

    const product_objects = addSharedObjects(b, host_target, optimize, .product, "host", keyboard_config);
    return .{
        .host_target = host_target,
        .common = common,
        .raw_core_sources = core_sources,
        .core_sources = core_sources_without_tone,
        .gtk_sources = try gtk_gui.filterGtkSources(b, gtk_sources),
        .test_sources = try build_common.collectRelativeCFiles(b, build_common.upstreamPathString(b, "src/testSuite")),
        .version_headers_dir = version_headers_dir,
        .generated = generated,
        .product_objects = product_objects,
        .testsuite_objects = addSharedObjects(b, host_target, optimize, .testsuite, "testSuite", keyboard_config),
        .t47_objects = .{
            .linkage = .product,
            .t47 = true,
            .sim_dm42_ram = false,
            .shortint = product_objects.shortint,
            .keyboard_state = keyboard_state.addHostRuntimeObjectsWithOptions(b, host_target, optimize, "t47", keyboard_config, .{ .linkage = .product, .t47 = true }),
            .stack_state = product_objects.stack_state,
        },
        .t47dm42_objects = .{
            .linkage = .product,
            .t47 = true,
            .sim_dm42_ram = true,
            .shortint = product_objects.shortint,
            .keyboard_state = keyboard_state.addHostRuntimeObjectsWithOptions(b, host_target, optimize, "t47dm42", keyboard_config, .{ .linkage = .product, .t47 = true, .sim_dm42_ram = true }),
            .stack_state = product_objects.stack_state,
        },
    };
}

/// The shortint, keyboard-state and stack-state objects for one linkage. The
/// testSuite needs its own set: TESTSUITE_BUILD compiles the EXTRA_INFO hints
/// and the testSuite-only paths of these owners differently from the simulator.
fn addSharedObjects(
    b: *std.Build,
    host_target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    linkage: build_common.Linkage,
    name_prefix: []const u8,
    keyboard_config: keyboard_state.HostModuleConfig,
) host_types.SharedObjects {
    return .{
        .linkage = linkage,
        .t47 = false,
        .sim_dm42_ram = false,
        .shortint = shortint.addRuntimeObjectsWithOptions(b, host_target, optimize, name_prefix, .{ .linkage = linkage }),
        .keyboard_state = keyboard_state.addHostRuntimeObjectsWithOptions(b, host_target, optimize, name_prefix, keyboard_config, .{ .linkage = linkage }),
        .stack_state = stack.addRuntimeObjectsWithOptions(b, host_target, optimize, name_prefix, .{ .linkage = linkage }),
    };
}
