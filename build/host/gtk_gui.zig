// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const build_common = @import("../common.zig");

const legacy_gtk_sources_manifest = @embedFile("gtk_gui_legacy_gtk_sources.txt");

fn manifestContainsPath(manifest: []const u8, needle: []const u8) bool {
    var lines = std.mem.tokenizeAny(u8, manifest, "\r\n");
    while (lines.next()) |line_raw| {
        const line = std.mem.trim(u8, line_raw, " \t");
        if (line.len == 0 or line[0] == '#') continue;
        if (std.mem.eql(u8, line, needle)) return true;
    }
    return false;
}

pub fn filterGtkSources(b: *std.Build, gtk_sources: [][]const u8) ![][]const u8 {
    var filtered = try std.ArrayList([]const u8).initCapacity(b.allocator, gtk_sources.len);
    errdefer filtered.deinit(b.allocator);

    for (gtk_sources) |source| {
        if (manifestContainsPath(legacy_gtk_sources_manifest, source)) {
            continue;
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
    calcmodel: u8,
    t47_dsl: bool,
    t47: bool,
    linkage: build_common.Linkage,
) void {

    // Options consumed by gtk_c47_main.zig (the ported main()): the
    // compile-time calc model + the version stamps shown by --help.
    // version_string is VERSION_STRING, its words joined by STD_SPACE_3_PER_EM.
    const gtk_options = b.addOptions();
    gtk_options.addOption(u8, "calcmodel", calcmodel);
    gtk_options.addOption([]const u8, "version_string", build_common.versionStamp(b).string(b, "\xa0\x04"));
    gtk_options.addOption([]const u8, "version1", build_common.upstreamVersion1(b));
    // OPTION_IR_PRINTING, read by the print-out window. defines.h #undef's it
    // only in DM42 package blocks, so every simulator build has it.
    gtk_options.addOption(bool, "ir_printing", true);
    // HAVE_T47_DSL: main runs --script and --exec through the T47 DSL the
    // executable links.
    gtk_options.addOption(bool, "t47_dsl", t47_dsl);
    // VERBOSE_MINIMUM: defines.h defines it and undefines it under T47, the
    // `make t47` build; the testSuite, which also undefines it, has no GUI.
    gtk_options.addOption(bool, "verbose_minimum", !t47);
    // SERIAL_CONSOLE_AVAILABLE: the simulator's serial console (SERCON_SIM),
    // whose port the tport object runs.
    const serial_console = build_common.serialConsoleAvailable(.host, linkage);
    gtk_options.addOption(bool, "serial_console", serial_console);
    // res/ is an imported-upstream path, so in the dev layout it sits under
    // UPSTREAM_ROOT rather than beside build.zig. relocateToResourceDir() probes
    // this subdirectory as well when walking up from the executable; a packaged
    // layout still finds res/ directly and ignores it.
    gtk_options.addOption([]const u8, "upstream_root", build_common.upstreamRootString(b));

    const gtk_options_module = gtk_options.createModule();

    // abi gives the I/O object C47_PATH_MAX, the width of its paths, and the GUI object
    // the layout of printerState.
    const abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = target,
        .optimize = optimize,
    });
    const gui_runtime = b.addObject(.{
        .name = b.fmt("{s}-gtk-gui-runtime", .{name_prefix}),
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/host/gtk_gui_runtime.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "host_gtk_options", .module = gtk_options_module },
                .{ .name = "abi", .module = abi_module },
            },
        }),
    });

    const hal_runtime = b.addObject(.{
        .name = b.fmt("{s}-gtk-hal-runtime", .{name_prefix}),
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/host/gtk_hal_runtime.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });

    const io_runtime = b.addObject(.{
        .name = b.fmt("{s}-gtk-io-runtime", .{name_prefix}),
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/host/gtk_io_runtime.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "host_gtk_options", .module = gtk_options_module },
                .{ .name = "abi", .module = abi_module },
            },
        }),
    });

    const lcd_runtime = b.addObject(.{
        .name = b.fmt("{s}-gtk-lcd-runtime", .{name_prefix}),
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/host/gtk_lcd_runtime.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });

    module.addObject(gui_runtime);
    module.addObject(hal_runtime);
    module.addObject(io_runtime);
    module.addObject(lcd_runtime);

    if (serial_console) {
        const tport_runtime = b.addObject(.{
            .name = b.fmt("{s}-gtk-tport-runtime", .{name_prefix}),
            .root_module = b.createModule(.{
                .root_source_file = b.path("build/host/gtk_tport_runtime.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = &.{.{ .name = "abi", .module = abi_module }},
            }),
        });
        module.addObject(tport_runtime);
        // The TCP and WebSocket ports of the serial console.
        if (target.result.os.tag == .windows) {
            module.linkSystemLibrary("ws2_32", .{ .use_pkg_config = .no });
        }
    }
}
