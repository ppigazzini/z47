// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const build_common = @import("../common.zig");
const keyboard_state = @import("../state/keyboard_state.zig");
const shortint = @import("../shortint/shortint.zig");
const stack = @import("../state/stack.zig");

pub const CommonConfig = struct {
    platform_define: []const u8,
    word_size_define: []const u8,
    raspberry: bool,
    decnumber_fastmul: bool,
    with_pulseaudio: bool,
    needs_gnu_source: bool,
    have_dladdr: bool,
    needs_libdl: bool,
};

pub const GeneratedOutputs = struct {
    raster_fonts_data: std.Build.LazyPath,
    softmenu_catalogs: std.Build.LazyPath,
    constant_pointers_c: std.Build.LazyPath,
    constant_pointers_h: std.Build.LazyPath,
    constant_pointers2_c: std.Build.LazyPath,
    test_pgms_bin: std.Build.LazyPath,
};

pub const ShortIntObjects = shortint.RuntimeObjects;
pub const KeyboardStateObjects = keyboard_state.RuntimeObjects;
pub const StackStateObjects = stack.RuntimeObjects;

/// The host objects compiled once per linkage and shared by every executable
/// of that linkage. A builder takes the whole set, so an executable cannot link
/// one linkage's keyboard object beside another's stack object.
pub const SharedObjects = struct {
    linkage: build_common.Linkage,
    /// Upstream's -DT47, the `make t47` build. The set's objects are compiled
    /// with it, and a builder passes it to the objects it compiles itself.
    t47: bool,
    /// Upstream's -DSIM_DM42_RAM, the `make t47dm42` build: the simulator with
    /// the memory of the DM42.
    sim_dm42_ram: bool,
    shortint: ShortIntObjects,
    keyboard_state: KeyboardStateObjects,
    stack_state: StackStateObjects,
};

pub const Context = struct {
    host_target: std.Build.ResolvedTarget,
    common: CommonConfig,
    raw_core_sources: [][]const u8,
    core_sources: [][]const u8,
    gtk_sources: [][]const u8,
    test_sources: [][]const u8,
    version_headers_dir: std.Build.LazyPath,
    generated: GeneratedOutputs,
    /// The shared objects the simulators link.
    product_objects: SharedObjects,
    /// The shared objects every executable whose C half is compiled with
    /// TESTSUITE_BUILD links.
    testsuite_objects: SharedObjects,
    /// The shared objects the t47 executable links: the product's, but for a
    /// keyboard-state object compiled with T47.
    t47_objects: SharedObjects,
    /// The shared objects the t47dm42 executable links: the t47 executable's,
    /// but for a keyboard-state object compiled with SIM_DM42_RAM as well.
    t47dm42_objects: SharedObjects,
};

pub const SimulatorOutputs = struct {
    /// The C47 simulator itself. Exposed so the object-manifest step can walk the
    /// object set the linker is assembled from; see build/object_manifest.zig.
    c47_exe: *std.Build.Step.Compile,
    c47_bin: std.Build.LazyPath,
    r47_bin: std.Build.LazyPath,
};
