// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const abi_host = @import("../abi_host.zig");
const build_common = @import("../common.zig");
const host_builders = @import("builders.zig");
const host_platform = @import("platform.zig");
const jim = @import("jim.zig");
const shortint = @import("../shortint/shortint.zig");
const calc_state = @import("../state/calc_state.zig");
const constants = @import("../constants/constants.zig");
const flags = @import("../state/flags.zig");
const frontier = @import("../frontier/frontier.zig");
const math_command_wrappers = @import("../mathematics/math_command_wrappers.zig");
const keyboard_state = @import("../state/keyboard_state.zig");
const memory = @import("../state/memory.zig");
const program_serialization = @import("../state/program_serialization.zig");
const register_metadata = @import("../state/register_metadata.zig");
const stack = @import("../state/stack.zig");
const tone = @import("../ui/tone.zig");
const host_types = @import("types.zig");

// No z47 test list. z47 is a PORT of c43 and the c43 testSuite is the parity
// ORACLE: z47 runs it unmodified so the pass count is directly comparable to c43's.
// Cases z47 writes itself, run through c43's driver, are z47 checking itself against
// its own expectations -- and they made the total incomparable (12872 here against
// c43's 12830) while requiring a probe patched into c43's testSuite.c.
//
// z47's own verification belongs in z47's own harnesses -- the *_parity steps below,
// which link a Zig owner against a C oracle and diff. testSuiteList_logical_boolean_ops.txt
// stays: it names only c43's corpus files, so it is a focused SUBSET of the oracle,
// not an extension of it.

/// The CWD for a harness that reaches one of upstream's CWD-relative resource
/// opens -- in practice `res/testPgms/testPgms.bin`, which stages the test
/// programs, opened by the ported `config.zig` exactly as upstream's `config.c`
/// opens it. The literal cannot move without breaking 1:1 parity, so the CWD is
/// what has to be right, and the right CWD is the imported root: that is the
/// directory upstream's own code is written to run in.
///
/// This matters more than it looks. A missing testPgms.bin does NOT fail the run
/// -- it prints one line and continues with no program memory, which surfaced as
/// an integer-overflow panic in `calc_state_progmem.offsetWithinBlock` 12872 tests
/// later. Only three harnesses plus the testSuite reach it; the rest deliberately
/// stay at the repo root, because several pass repo-root-relative arguments.
fn upstreamCwd(b: *std.Build) std.Build.LazyPath {
    return b.path(build_common.upstreamRootString(b));
}

/// The relative path from `upstreamCwd(b)` back to the build root: one `..` per
/// component of UPSTREAM_ROOT, or "." when the import is mounted at the root.
///
/// Steps that run from the imported root but must read or write something in z47's
/// tree need this. Deliberately plain string arithmetic over UPSTREAM_ROOT: the
/// result is relative to the step's CWD, so it holds wherever the build root sits.
fn buildRootFromUpstreamCwd(b: *std.Build) []const u8 {
    const root = build_common.upstreamRootString(b);
    if (root.len == 0 or std.mem.eql(u8, root, ".")) return ".";

    var components: usize = 1;
    for (root) |byte| {
        if (byte == '/') components += 1;
    }
    var parts = std.ArrayList([]const u8).initCapacity(b.allocator, components) catch @panic("OOM");
    for (0..components) |_| parts.appendAssumeCapacity("..");
    return b.pathJoin(parts.items);
}

/// A copy of `artifact` without its debug sections, symbol table kept, for a
/// lane that starts it under valgrind once per input. GNU objcopy, because
/// `zig objcopy --strip-debug` does not handle these executables.
fn withoutDebugSections(b: *std.Build, artifact: *std.Build.Step.Compile, name: []const u8) std.Build.LazyPath {
    const strip = b.addSystemCommand(&.{ "objcopy", "--strip-debug" });
    strip.addArtifactArg(artifact);
    return strip.addOutputFileArg(name);
}

fn addTestSuiteRun(b: *std.Build, test_suite: *std.Build.Step.Compile, list_path: []const u8) *std.Build.Step.Run {
    const run_test_suite = b.addRunArtifact(test_suite);
    run_test_suite.setCwd(upstreamCwd(b));
    // The list is passed as a resolved file argument rather than a CWD-relative
    // string: the lists live on both sides of the boundary (upstream's under
    // src/testSuite/tests/, z47's under build/tests/), so no single CWD can
    // spell both. testSuite.c derives the per-test directory and items.h from
    // dirname(argv[1]), which keeps working with an absolute path.
    run_test_suite.addFileArg2(b.path(list_path), .{});
    return run_test_suite;
}

fn addMathLnComplexOracle(
    b: *std.Build,
    context: host_types.Context,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const core_c_flags = if (context.host_target.result.os.tag == .windows)
        build_common.common_c_flags_windows
    else
        build_common.common_c_flags;

    const exe = b.addExecutable(.{
        .name = "math-ln-complex-oracle",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, context.host_target, optimize, "math-ln-complex-oracle");
    host_platform.addHostMacros(exe.root_module, context.common);
    host_platform.addHostSystemPaths(exe.root_module, context.common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(context.version_headers_dir);
    exe.root_module.addIncludePath(context.generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = core_c_flags });
    // The Zig owner tree exports the same command wrappers the C defines, so the
    // C files it replaces have to come out or the link is a wall of duplicate
    // symbols -- the same filter every other math oracle below applies.
    // mathematics/ln.c is among them, so the C lnComplex this oracle exists to
    // differentiate against arrives via math_ln_complex_reference.c below, which
    // includes that file with only the owner-exported entry points renamed.
    const ln_complex_core_sources = math_command_wrappers.filterCoreSources(b, context.raw_core_sources) catch @panic("filterCoreSources failed");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47"), .files = ln_complex_core_sources, .flags = core_c_flags });

    const math_ln_complex_module = b.createModule(.{
        .root_source_file = b.path("src/core/numeric/command_wrappers.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(context.host_target),
    });
    // The owner tree reaches the shared C layouts as `@import("abi")`, so the
    // module has to register it the way every other math oracle here does.
    const math_ln_complex_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    math_ln_complex_module.addImport("abi", math_ln_complex_abi_module);
    // Give the focused oracle the whole mathematics option set at its host
    // defaults, so the owners it compiles are the ones the sim compiles.
    // export_public_ln_complex stays false: every one of these lanes already has a
    // C lnComplex and lnComplexDirect to link -- the ln-complex differential the
    // real ln.c bodies under their own names, the others the weak stubs in
    // math_wrappers_eigen_link_stubs.c -- so an exported owner copy would be a
    // second definition of each symbol.
    math_command_wrappers.addBuildOptions(b, math_ln_complex_module, .{ .export_public_ln_complex = false });
    const math_ln_complex_object = b.addObject(.{
        .name = "math-ln-complex-oracle-owned",
        .root_module = math_ln_complex_module,
    });

    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/testSuite.c"), .flags = &.{ "-Dmain=z47_math_ln_complex_oracle_testsuite_main", "-Wno-date-time", "-fno-sanitize=undefined" } });
    exe.root_module.addObject(host_builders.addTestSuiteHalObject(b, context.host_target, optimize, exe.name));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_ln_complex_diff.c"), .flags = core_c_flags });
    // math_ln_complex_runtime_constants.c is deliberately NOT linked: every
    // z47_math_wrappers_const_* accessor it defines now comes from the owner
    // tree (command_wrappers/helpers.zig), so linking both is a duplicate.
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_link_stubs.c"), .flags = core_c_flags });
    // C side of the differential: the real ln.c body, with only the entry
    // points the Zig owner also exports renamed away. lnComplex keeps its name.
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_ln_complex_reference.c"), .flags = core_c_flags });
    exe.root_module.addObject(math_ln_complex_object);
    exe.root_module.addCSourceFile(.{ .file = context.generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers2_c, .flags = core_c_flags });
    host_platform.linkGtk3(exe.root_module, context.common);
    host_platform.linkGmp(exe.root_module, context.host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}

fn addMathEigenOracle(
    b: *std.Build,
    context: host_types.Context,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const core_c_flags = if (context.host_target.result.os.tag == .windows)
        build_common.common_c_flags_windows
    else
        build_common.common_c_flags;

    const exe = b.addExecutable(.{
        .name = "math-eigen-oracle",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, context.host_target, optimize, "math-eigen-oracle");
    host_platform.addHostMacros(exe.root_module, context.common);
    host_platform.addHostSystemPaths(exe.root_module, context.common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(context.version_headers_dir);
    exe.root_module.addIncludePath(context.generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = core_c_flags });
    // raw_core_sources minus ONLY the math-replaced files (matrix.c /
    // comparisonReals.c / slvq.c / slvc.c): the Zig math module below provides
    // those symbols. The fully-filtered context.core_sources would also drop
    // frontier/state-replaced C this math-only harness still needs as C, so use
    // the math replaced-manifest filter specifically.
    const eigen_core_sources = math_command_wrappers.filterCoreSources(b, context.raw_core_sources) catch @panic("filterCoreSources failed");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47"), .files = eigen_core_sources, .flags = core_c_flags });

    const eigen_module = b.createModule(.{
        .root_source_file = b.path("src/core/numeric/command_wrappers.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(context.host_target),
    });
    const eigen_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    eigen_module.addImport("abi", eigen_abi_module);
    // Give the focused oracle the whole mathematics option set at its host
    // defaults, so the owners it compiles are the ones the sim compiles.
    // export_public_ln_complex stays false: every one of these lanes already has a
    // C lnComplex and lnComplexDirect to link -- the ln-complex differential the
    // real ln.c bodies under their own names, the others the weak stubs in
    // math_wrappers_eigen_link_stubs.c -- so an exported owner copy would be a
    // second definition of each symbol.
    math_command_wrappers.addBuildOptions(b, eigen_module, .{ .export_public_ln_complex = false });
    const eigen_object = b.addObject(.{
        .name = "math-eigen-oracle-owned",
        .root_module = eigen_module,
    });

    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/testSuite.c"), .flags = &.{ "-Dmain=z47_math_eigen_oracle_testsuite_main", "-Wno-date-time", "-fno-sanitize=undefined" } });
    exe.root_module.addObject(host_builders.addTestSuiteHalObject(b, context.host_target, optimize, exe.name));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_diff.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_link_stubs.c"), .flags = core_c_flags });
    exe.root_module.addObject(eigen_object);
    exe.root_module.addCSourceFile(.{ .file = context.generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers2_c, .flags = core_c_flags });
    host_platform.linkGtk3(exe.root_module, context.common);
    host_platform.linkGmp(exe.root_module, context.host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}

fn addMathRealRectangularToPolarOracle(
    b: *std.Build,
    context: host_types.Context,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const core_c_flags = if (context.host_target.result.os.tag == .windows)
        build_common.common_c_flags_windows
    else
        build_common.common_c_flags;

    const exe = b.addExecutable(.{
        .name = "math-real-rectangular-to-polar-oracle",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, context.host_target, optimize, "math-real-rectangular-to-polar-oracle");
    host_platform.addHostMacros(exe.root_module, context.common);
    host_platform.addHostSystemPaths(exe.root_module, context.common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(context.version_headers_dir);
    exe.root_module.addIncludePath(context.generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = core_c_flags });
    const filtered_core_sources = math_command_wrappers.filterCoreSources(b, context.raw_core_sources) catch @panic("filterCoreSources failed");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47"), .files = filtered_core_sources, .flags = core_c_flags });

    const helper_module = b.createModule(.{
        .root_source_file = b.path("src/core/numeric/command_wrappers.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(context.host_target),
    });
    const helper_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    helper_module.addImport("abi", helper_abi_module);
    // Give the focused oracle the whole mathematics option set at its host
    // defaults, so the owners it compiles are the ones the sim compiles.
    // export_public_ln_complex stays false: every one of these lanes already has a
    // C lnComplex and lnComplexDirect to link -- the ln-complex differential the
    // real ln.c bodies under their own names, the others the weak stubs in
    // math_wrappers_eigen_link_stubs.c -- so an exported owner copy would be a
    // second definition of each symbol.
    math_command_wrappers.addBuildOptions(b, helper_module, .{ .export_public_ln_complex = false });
    const helper_object = b.addObject(.{
        .name = "math-real-rectangular-to-polar-oracle-owned",
        .root_module = helper_module,
    });

    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/testSuite.c"), .flags = &.{ "-Dmain=z47_math_real_rectangular_to_polar_oracle_testsuite_main", "-Wno-date-time", "-fno-sanitize=undefined" } });
    exe.root_module.addObject(host_builders.addTestSuiteHalObject(b, context.host_target, optimize, exe.name));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_real_rectangular_to_polar_diff.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_reference/to_polar_reference.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_link_stubs.c"), .flags = core_c_flags });
    exe.root_module.addObject(helper_object);
    exe.root_module.addCSourceFile(.{ .file = context.generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers2_c, .flags = core_c_flags });
    host_platform.linkGtk3(exe.root_module, context.common);
    host_platform.linkGmp(exe.root_module, context.host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}

fn addMathAtan2Oracle(
    b: *std.Build,
    context: host_types.Context,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const core_c_flags = if (context.host_target.result.os.tag == .windows)
        build_common.common_c_flags_windows
    else
        build_common.common_c_flags;

    const exe = b.addExecutable(.{
        .name = "math-atan2-oracle",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, context.host_target, optimize, "math-atan2-oracle");
    host_platform.addHostMacros(exe.root_module, context.common);
    host_platform.addHostSystemPaths(exe.root_module, context.common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(context.version_headers_dir);
    exe.root_module.addIncludePath(context.generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = core_c_flags });
    const filtered_core_sources = math_command_wrappers.filterCoreSources(b, context.raw_core_sources) catch @panic("filterCoreSources failed");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47"), .files = filtered_core_sources, .flags = core_c_flags });

    const helper_module = b.createModule(.{
        .root_source_file = b.path("src/core/numeric/command_wrappers.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(context.host_target),
    });
    const helper_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    helper_module.addImport("abi", helper_abi_module);
    // Give the focused oracle the whole mathematics option set at its host
    // defaults, so the owners it compiles are the ones the sim compiles.
    // export_public_ln_complex stays false: every one of these lanes already has a
    // C lnComplex and lnComplexDirect to link -- the ln-complex differential the
    // real ln.c bodies under their own names, the others the weak stubs in
    // math_wrappers_eigen_link_stubs.c -- so an exported owner copy would be a
    // second definition of each symbol.
    math_command_wrappers.addBuildOptions(b, helper_module, .{ .export_public_ln_complex = false });
    const helper_object = b.addObject(.{
        .name = "math-atan2-oracle-owned",
        .root_module = helper_module,
    });

    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/testSuite.c"), .flags = &.{ "-Dmain=z47_math_atan2_oracle_testsuite_main", "-Wno-date-time", "-fno-sanitize=undefined" } });
    exe.root_module.addObject(host_builders.addTestSuiteHalObject(b, context.host_target, optimize, exe.name));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_atan2_diff.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_reference/wp34s_reference.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_link_stubs.c"), .flags = core_c_flags });
    exe.root_module.addObject(helper_object);
    exe.root_module.addCSourceFile(.{ .file = context.generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers2_c, .flags = core_c_flags });
    host_platform.linkGtk3(exe.root_module, context.common);
    host_platform.linkGmp(exe.root_module, context.host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}

fn addMathAtanOracle(
    b: *std.Build,
    context: host_types.Context,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const core_c_flags = if (context.host_target.result.os.tag == .windows)
        build_common.common_c_flags_windows
    else
        build_common.common_c_flags;

    const exe = b.addExecutable(.{
        .name = "math-atan-oracle",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, context.host_target, optimize, "math-atan-oracle");
    host_platform.addHostMacros(exe.root_module, context.common);
    host_platform.addHostSystemPaths(exe.root_module, context.common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(context.version_headers_dir);
    exe.root_module.addIncludePath(context.generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = core_c_flags });
    const filtered_core_sources = math_command_wrappers.filterCoreSources(b, context.raw_core_sources) catch @panic("filterCoreSources failed");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47"), .files = filtered_core_sources, .flags = core_c_flags });

    const helper_module = b.createModule(.{
        .root_source_file = b.path("src/core/numeric/command_wrappers.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(context.host_target),
    });
    const helper_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    helper_module.addImport("abi", helper_abi_module);
    // Give the focused oracle the whole mathematics option set at its host
    // defaults, so the owners it compiles are the ones the sim compiles.
    // export_public_ln_complex stays false: every one of these lanes already has a
    // C lnComplex and lnComplexDirect to link -- the ln-complex differential the
    // real ln.c bodies under their own names, the others the weak stubs in
    // math_wrappers_eigen_link_stubs.c -- so an exported owner copy would be a
    // second definition of each symbol.
    math_command_wrappers.addBuildOptions(b, helper_module, .{ .export_public_ln_complex = false });
    const helper_object = b.addObject(.{
        .name = "math-atan-oracle-owned",
        .root_module = helper_module,
    });

    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/testSuite.c"), .flags = &.{ "-Dmain=z47_math_atan_oracle_testsuite_main", "-Wno-date-time", "-fno-sanitize=undefined" } });
    exe.root_module.addObject(host_builders.addTestSuiteHalObject(b, context.host_target, optimize, exe.name));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_atan_diff.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_reference/wp34s_reference.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_link_stubs.c"), .flags = core_c_flags });
    exe.root_module.addObject(helper_object);
    exe.root_module.addCSourceFile(.{ .file = context.generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers2_c, .flags = core_c_flags });
    host_platform.linkGtk3(exe.root_module, context.common);
    host_platform.linkGmp(exe.root_module, context.host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}

fn addMathRealTrigPrimitivesOracle(
    b: *std.Build,
    context: host_types.Context,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const core_c_flags = if (context.host_target.result.os.tag == .windows)
        build_common.common_c_flags_windows
    else
        build_common.common_c_flags;

    const exe = b.addExecutable(.{
        .name = "math-real-trig-primitives-oracle",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, context.host_target, optimize, "math-real-trig-primitives-oracle");
    host_platform.addHostMacros(exe.root_module, context.common);
    host_platform.addHostSystemPaths(exe.root_module, context.common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(context.version_headers_dir);
    exe.root_module.addIncludePath(context.generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = core_c_flags });
    const filtered_core_sources = math_command_wrappers.filterCoreSources(b, context.raw_core_sources) catch @panic("filterCoreSources failed");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47"), .files = filtered_core_sources, .flags = core_c_flags });

    const helper_module = b.createModule(.{
        .root_source_file = b.path("src/core/numeric/command_wrappers.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(context.host_target),
    });
    const helper_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    helper_module.addImport("abi", helper_abi_module);
    // Give the focused oracle the whole mathematics option set at its host
    // defaults, so the owners it compiles are the ones the sim compiles.
    // export_public_ln_complex stays false: every one of these lanes already has a
    // C lnComplex and lnComplexDirect to link -- the ln-complex differential the
    // real ln.c bodies under their own names, the others the weak stubs in
    // math_wrappers_eigen_link_stubs.c -- so an exported owner copy would be a
    // second definition of each symbol.
    math_command_wrappers.addBuildOptions(b, helper_module, .{ .export_public_ln_complex = false });
    const helper_object = b.addObject(.{
        .name = "math-real-trig-primitives-oracle-owned",
        .root_module = helper_module,
    });

    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/testSuite.c"), .flags = &.{ "-Dmain=z47_math_real_trig_primitives_oracle_testsuite_main", "-Wno-date-time", "-fno-sanitize=undefined" } });
    exe.root_module.addObject(host_builders.addTestSuiteHalObject(b, context.host_target, optimize, exe.name));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_real_trig_primitives_diff.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_reference/wp34s_reference.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_link_stubs.c"), .flags = core_c_flags });
    exe.root_module.addObject(helper_object);
    exe.root_module.addCSourceFile(.{ .file = context.generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers2_c, .flags = core_c_flags });
    host_platform.linkGtk3(exe.root_module, context.common);
    host_platform.linkGmp(exe.root_module, context.host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}

fn addMathCircularTrigOracle(
    b: *std.Build,
    context: host_types.Context,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const core_c_flags = if (context.host_target.result.os.tag == .windows)
        build_common.common_c_flags_windows
    else
        build_common.common_c_flags;

    const exe = b.addExecutable(.{
        .name = "math-circular-trig-oracle",
        .root_module = b.createModule(.{
            .root_source_file = null,
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    abi_host.addToModule(b, exe.root_module, context.host_target, optimize, "math-circular-trig-oracle");
    host_platform.addHostMacros(exe.root_module, context.common);
    host_platform.addHostSystemPaths(exe.root_module, context.common);
    exe.root_module.addCMacro("TESTSUITE_BUILD", "1");
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    exe.root_module.addIncludePath(build_common.upstreamPath(b, "src/testSuite"));
    exe.root_module.addIncludePath(context.version_headers_dir);
    exe.root_module.addIncludePath(context.generated.softmenu_catalogs.dirname());
    exe.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "dep"), .files = build_common.decnumber_sources, .flags = core_c_flags });
    const filtered_core_sources = math_command_wrappers.filterCoreSources(b, context.raw_core_sources) catch @panic("filterCoreSources failed");
    exe.root_module.addCSourceFiles(.{ .root = build_common.upstreamPath(b, "src/c47"), .files = filtered_core_sources, .flags = core_c_flags });

    const helper_module = b.createModule(.{
        .root_source_file = b.path("src/core/numeric/command_wrappers.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = build_common.objectLinkLibc(context.host_target),
    });
    const helper_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    helper_module.addImport("abi", helper_abi_module);
    // Give the focused oracle the whole mathematics option set at its host
    // defaults, so the owners it compiles are the ones the sim compiles.
    // export_public_ln_complex stays false: every one of these lanes already has a
    // C lnComplex and lnComplexDirect to link -- the ln-complex differential the
    // real ln.c bodies under their own names, the others the weak stubs in
    // math_wrappers_eigen_link_stubs.c -- so an exported owner copy would be a
    // second definition of each symbol.
    math_command_wrappers.addBuildOptions(b, helper_module, .{ .export_public_ln_complex = false });
    const helper_object = b.addObject(.{
        .name = "math-circular-trig-oracle-owned",
        .root_module = helper_module,
    });

    exe.root_module.addCSourceFile(.{ .file = build_common.upstreamPath(b, "src/testSuite/testSuite.c"), .flags = &.{ "-Dmain=z47_math_circular_trig_oracle_testsuite_main", "-Wno-date-time", "-fno-sanitize=undefined" } });
    exe.root_module.addObject(host_builders.addTestSuiteHalObject(b, context.host_target, optimize, exe.name));
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_circular_trig_diff.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_reference/wp34s_reference.c"), .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("build/tests/math_wrappers/math_wrappers_eigen_link_stubs.c"), .flags = core_c_flags });
    exe.root_module.addObject(helper_object);
    exe.root_module.addCSourceFile(.{ .file = context.generated.raster_fonts_data, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = core_c_flags });
    exe.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers2_c, .flags = core_c_flags });
    host_platform.linkGtk3(exe.root_module, context.common);
    host_platform.linkGmp(exe.root_module, context.host_target);
    exe.root_module.linkSystemLibrary("m", .{});
    return exe;
}
pub fn registerSteps(b: *std.Build, context: host_types.Context, optimize: std.lang.Optimize, t47_dsl: bool, upstream_t47: ?[]const u8) host_types.SimulatorOutputs {
    // The products carry z47's DSL when the build carries one at all; the
    // sanitized simulators build their Jim sanitized too.
    const product_dsl: ?host_builders.Dsl = if (t47_dsl) .{
        .implementation = .zig,
        .jim = jim.add(b, context.host_target, optimize, null),
    } else null;
    const asan_dsl: ?host_builders.Dsl = if (t47_dsl) .{
        .implementation = .zig,
        .jim = jim.add(b, context.host_target, optimize, .full),
    } else null;
    const sim = host_builders.addSimulator(
        b,
        context.host_target,
        "c47",
        "c47",
        optimize,
        context.core_sources,
        context.gtk_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.product_objects,
        "USER_C47",
        null,
        product_dsl,
    );
    const sim_install = b.addInstallArtifact(sim, .{});
    b.getInstallStep().dependOn(&sim_install.step);
    const sim_step = b.step("sim", "Build the C47 simulator");
    sim_step.dependOn(&sim_install.step);

    const all_step = b.step("all", "Build the C47 simulator");
    all_step.dependOn(&sim_install.step);

    const simr47 = host_builders.addSimulator(
        b,
        context.host_target,
        "r47",
        "r47",
        optimize,
        context.core_sources,
        context.gtk_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.product_objects,
        "USER_R47",
        null,
        product_dsl,
    );
    const simr47_install = b.addInstallArtifact(simr47, .{});
    const simr47_step = b.step("simr47", "Build the R47 simulator");
    simr47_step.dependOn(&simr47_install.step);

    const both_step = b.step("both", "Build both host simulators");
    both_step.dependOn(&sim_install.step);
    both_step.dependOn(&simr47_install.step);

    // Upstream's `make t47`: the R47 simulator built with -DT47, which leaves out
    // its MONITOR_IRPRINT and VERBOSE_MINIMUM traces, installed as t47.
    // Upstream's packages do not carry it.
    const t47 = host_builders.addSimulator(
        b,
        context.host_target,
        "r47",
        "t47",
        optimize,
        context.core_sources,
        context.gtk_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.t47_objects,
        "USER_R47",
        null,
        product_dsl,
    );
    const t47_install = b.addInstallArtifact(t47, .{});
    const t47_step = b.step("t47", "Build the R47 simulator as upstream's make t47 builds it, installed as t47");
    t47_step.dependOn(&t47_install.step);

    const simulator_smoke_cmd = build_common.addBashCommandFmt(b,
        \\bash build/host/simulator_smoke.sh zig-out/bin/c47 C47
        \\bash build/host/simulator_smoke.sh zig-out/bin/r47 R47
    , .{});
    simulator_smoke_cmd.step.dependOn(&sim_install.step);
    simulator_smoke_cmd.step.dependOn(&simr47_install.step);
    const simulator_smoke_step = b.step("simulator_smoke", "Run the Linux Xvfb-backed simulator smoke probe");
    simulator_smoke_step.dependOn(&simulator_smoke_cmd.step);

    const sim_asan = host_builders.addSimulator(
        b,
        context.host_target,
        "c47",
        "c47-asan",
        optimize,
        context.core_sources,
        context.gtk_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.product_objects,
        "USER_C47",
        .full,
        asan_dsl,
    );
    const simr47_asan = host_builders.addSimulator(
        b,
        context.host_target,
        "r47",
        "r47-asan",
        optimize,
        context.core_sources,
        context.gtk_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.product_objects,
        "USER_R47",
        .full,
        asan_dsl,
    );
    const both_asan_step = b.step("both_asan", "Build both host simulators with native Zig C sanitizing");
    both_asan_step.dependOn(&sim_asan.step);
    both_asan_step.dependOn(&simr47_asan.step);

    const test_suite = host_builders.addTestSuite(
        b,
        context.host_target,
        "testSuite",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
    );

    const logical_shortint_parity = shortint.addParityExecutable(
        b,
        context.host_target,
        optimize,
        context.product_objects.shortint,
    );
    const run_logical_shortint_parity = b.addRunArtifact(logical_shortint_parity);
    run_logical_shortint_parity.setCwd(b.path("."));
    const logical_shortint_parity_step = b.step("logical_shortint_parity", "Run the short-integer logical parity suite");
    logical_shortint_parity_step.dependOn(&run_logical_shortint_parity.step);

    const rotate_bits_parity = shortint.addRotateBitsParityExecutable(
        b,
        context.host_target,
        optimize,
        context.product_objects.shortint.rotate_bits,
    );
    const run_rotate_bits_parity = b.addRunArtifact(rotate_bits_parity);
    run_rotate_bits_parity.setCwd(b.path("."));
    const rotate_bits_parity_step = b.step("rotate_bits_parity", "Run the rotate-bits parity suite");
    rotate_bits_parity_step.dependOn(&run_rotate_bits_parity.step);

    const run_logical_boolean_ops_suite = addTestSuiteRun(b, test_suite, "build/tests/testSuiteList_logical_boolean_ops.txt");
    const logical_boolean_ops_suite_step = b.step("logical_boolean_ops_suite", "Run the logical boolean operator suite");
    logical_boolean_ops_suite_step.dependOn(&run_logical_boolean_ops_suite.step);

    const stack_state_parity_objects = stack.addRuntimeObjectsWithOptions(b, context.host_target, optimize, "stack-parity", .{ .linkage = .fake_harness });
    const stack_state_parity = stack.addParityExecutable(b, context.host_target, optimize, stack_state_parity_objects);
    const run_stack_state_parity = b.addRunArtifact(stack_state_parity);
    run_stack_state_parity.setCwd(b.path("."));
    const stack_state_parity_step = b.step("stack_state_parity", "Run the stack-state parity suite");
    stack_state_parity_step.dependOn(&run_stack_state_parity.step);

    // register-metadata parity: the Zig owner against c43's OWN
    // registers.c, compiled a second time under `oracle_` renames into the same
    // binary. Both sides then share globalRegister, the named variables, the RAM
    // slab and the free list, so nothing is modelled.
    //
    // A FULL CORE and not a linked unit harness. registers.c does
    // compile clean against upstream's c47.h -- but the unit harness was built on a
    // MOCK c47.h whose registerHeader_t is a packed word rather than c43's bitfield
    // struct, and compiling registers.c against it yields 424 errors. Rebuilding
    // that world means rebuilding 1649 lines of fake runtime shared with the
    // stack-state lane; here the stub burden is zero.
    const register_metadata_parity_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "registerMetadataParity",
        "build/tests/register_metadata/register_metadata_parity_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    register_metadata_parity_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/register_metadata/register_metadata_oracle.c"),
        // build_common.sanitizerCFlags's `.off` set, as every other imported-C
        // source in this harness gets. See the calc_state lane for why: the lane
        // diffs z47 against c43 as z47 ships it, not audits c43 under UBSan.
        .flags = &.{ "-Wno-date-time", "-fno-sanitize=undefined" },
    });
    const run_register_metadata_parity = b.addRunArtifact(register_metadata_parity_harness);
    run_register_metadata_parity.setCwd(upstreamCwd(b));
    const register_metadata_parity_step = b.step("register_metadata_parity", "Run the register-metadata differential against c43's own registers.c");
    register_metadata_parity_step.dependOn(&run_register_metadata_parity.step);

    const flags_parity = flags.addParityExecutable(b, context.host_target, optimize, context.common);
    const run_flags_parity = b.addRunArtifact(flags_parity);
    run_flags_parity.setCwd(b.path("."));
    const flags_parity_step = b.step("flags_parity", "Run the system-flags parity suite");
    flags_parity_step.dependOn(&run_flags_parity.step);

    const memory_parity = memory.addParityExecutable(b, context.host_target, optimize);
    const run_memory_parity = b.addRunArtifact(memory_parity);
    run_memory_parity.setCwd(b.path("."));
    const memory_parity_step = b.step("memory_parity", "Run the memory-state parity suite");
    memory_parity_step.dependOn(&run_memory_parity.step);

    // calc-state parity: z47's `.sav` bytes against c43's own,
    // in ONE binary. calc_state_oracle.c compiles c43's saveRestoreCalcState.c a
    // second time under `oracle_` renames, beside the Zig owner that replaced it,
    // so both implementations share the same globals, the same register pool, the
    // same value codecs and the same file I/O -- nothing is modelled, so a
    // difference can only come from the code under test.
    //
    // A FULL CORE and not a unit harness, deliberately. The unit
    // shape and its own stop condition fired: sharing the value codecs "for real"
    // needs registers.c, memory.c, charString.c, registerValueConversions.c,
    // longIntegerType, dateTime, decNumber and GMP linked live, which is not the
    // "handful of files" the milestone allowed. Here the stub burden is ZERO,
    // because addFullCoreHarness already defines every one of the 210 symbols
    // saveRestoreCalcState.c leaves undefined. charstring_diff is the precedent.
    const calc_state_parity_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "calcStateParity",
        "build/tests/calc_state/calc_state_parity_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    calc_state_parity_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/calc_state/calc_state_oracle.c"),
        // CALCMODEL picks the save file's C47_/R47_ identity tag inside
        // saveRestoreCalcState.c. The Zig owner's calc_model_user_id is USER_C47
        // for every non-r47 build name, so the oracle has to be the same model or
        // the lane would report a divergence it manufactured itself.
        //
        // The rest are build_common.sanitizerCFlags's `.off` set, which every
        // other imported-C source in this harness is compiled with. The oracle
        // must take them too: upstream's restoreOneSection reads programList_t
        // through an under-aligned slab pointer, and with UBSan left on for this
        // one file the lane aborts inside c43's own code instead of comparing it.
        // The lane exists to diff z47 against c43 as z47 ships it, not to audit
        // c43 -- and auditing the whole imported tree under UBSan is a different
        // job with a different owner.
        .flags = &.{ "-DCALCMODEL=USER_C47", "-Wno-date-time", "-fno-sanitize=undefined" },
    });
    const matrix_editor_parity_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "matrixEditorParity",
        "build/tests/matrix_editor/matrix_editor_parity_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    matrix_editor_parity_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/matrix_editor/matrix_editor_oracle.c"),
        .flags = &.{ "-Wno-date-time", "-fno-sanitize=undefined" },
    });
    const run_matrix_editor_parity = b.addRunArtifact(matrix_editor_parity_harness);
    run_matrix_editor_parity.setCwd(upstreamCwd(b));
    const matrix_editor_parity_step = b.step("matrix_editor_parity", "Run the matrix-editor differential against c43's own matrixEditor.c");
    matrix_editor_parity_step.dependOn(&run_matrix_editor_parity.step);

    const run_calc_state_parity = b.addRunArtifact(calc_state_parity_harness);
    run_calc_state_parity.setCwd(upstreamCwd(b));
    const calc_state_parity_step = b.step("calc_state_parity", "Run the calc-state differential against c43's own saveRestoreCalcState.c");
    calc_state_parity_step.dependOn(&run_calc_state_parity.step);

    // NOT a parity lane, despite the name it once carried. Its
    // golden was the C `doSave` bytes once; it has since been regenerated from
    // z47's OWN save path a dozen times (stats call-order, FLAG_SIGZEROS, the G4b
    // deletion), so the reference is a z47 self-portrait that does not move when
    // c43 moves. Checks B/C/D are honest round-trip idempotence. Check A is a
    // re-pinnable snapshot: real value as a change detector, none as parity.
    const saveload_roundtrip_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "saveLoadRoundtrip",
        "build/tests/calc_state/save_load_roundtrip_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    const run_saveload_roundtrip = b.addRunArtifact(saveload_roundtrip_harness);
    run_saveload_roundtrip.setCwd(upstreamCwd(b));
    run_saveload_roundtrip.addFileArg2(b.path("build/tests/calc_state/save_load_golden.sav"), .{});
    const saveload_roundtrip_step = b.step("saveload_roundtrip", "Run the save/load round-trip + golden-snapshot harness");
    saveload_roundtrip_step.dependOn(&run_saveload_roundtrip.step);

    // Regenerate the golden save file from the current implementation -- which is
    // exactly why the golden is a snapshot and not a parity reference.
    const gen_saveload_golden = b.addRunArtifact(saveload_roundtrip_harness);
    gen_saveload_golden.setCwd(upstreamCwd(b));
    // Resolved file argument, not a string: the step runs from the imported root, so
    // the path must be CWD-independent, which `addFileArg` gives. It does declare the
    // golden as an input to a step that overwrites it, which is harmless for a manual
    // regeneration step and is what run_saveload_roundtrip above already does for the
    // read.
    gen_saveload_golden.addFileArg2(b.path("build/tests/calc_state/save_load_golden.sav"), .{});
    gen_saveload_golden.addArg("--write-golden");
    const saveload_golden_step = b.step("saveload_golden", "Regenerate the save/load golden snapshot");
    saveload_golden_step.dependOn(&gen_saveload_golden.step);

    // Keyboard ENTRY-layer harness: drives the host btnClicked entry path
    // (btnClicked -> btnPressed/Released -> processKeyAction -> NIM/exec), which
    // the main testSuite never reaches (it calls funcToTest directly).
    const keyboard_entry_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "keyboardEntry",
        "build/tests/keyboard_state/keyboard_entry_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    const run_keyboard_entry = b.addRunArtifact(keyboard_entry_harness);
    run_keyboard_entry.setCwd(upstreamCwd(b));
    const keyboard_entry_step = b.step("keyboard_entry_spec", "Run the keyboard entry-layer (btnClicked) harness against its specified expectations");
    keyboard_entry_step.dependOn(&run_keyboard_entry.step);

    // A coverage build of the keyboard harness -- the same full core,
    // but instrumented with sancov trace-pc-guard (LLVM backend) plus a
    // PC-recording runtime, so report-zig-coverage.sh can measure which
    // Zig-owner source lines the host harness actually executes. kcov is not
    // available in this environment and Zig has no -fprofile-instr path, so
    // this is the coverage mechanism. Measurement-only: the sancov flag and the
    // handler are compiled ONLY into this dedicated binary, never a product or
    // normal-test one.
    //
    // The keyboard_state and stack_state owners are exercised
    // by this harness (btnClicked dispatch + stack ops), but the shared context
    // objects are built WITHOUT the coverage flag and reused by sim/test, so we
    // cannot flip sancov on them (the handler symbol is linked only here). Instead
    // build dedicated "keyboardEntryCov" variants of just those two objects with
    // coverage=true and link them into this harness, so the report resolves their
    // Zig owner lines too -- not only the frontier owners compiled into the module.
    // The HostModuleConfig mirrors host/context.zig's keyboard_state wiring.
    const cov_keyboard_state_objects = keyboard_state.addHostRuntimeObjectsWithOptions(
        b,
        context.host_target,
        optimize,
        "keyboardEntryCov",
        .{
            .platform_define = context.common.platform_define,
            .word_size_define = context.common.word_size_define,
            .raspberry = context.common.raspberry,
            .decnumber_fastmul = context.common.decnumber_fastmul,
            .needs_gnu_source = context.common.needs_gnu_source,
            .have_dladdr = context.common.have_dladdr,
            .generated_headers = .{
                .version_headers_dir = context.version_headers_dir,
                .softmenu_catalogs_dir = context.generated.softmenu_catalogs.dirname(),
                .constant_pointers_h_dir = context.generated.constant_pointers_h.dirname(),
            },
        },
        .{ .coverage = true, .linkage = .testsuite },
    );
    const cov_stack_state_objects = stack.addRuntimeObjectsWithOptions(
        b,
        context.host_target,
        optimize,
        "keyboardEntryCov",
        .{ .coverage = true, .linkage = .testsuite },
    );
    const coverage_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "keyboardEntryCov",
        "build/tests/keyboard_state/keyboard_entry_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        .{
            .linkage = .testsuite,
            .t47 = false,
            .shortint = context.testsuite_objects.shortint,
            .keyboard_state = cov_keyboard_state_objects,
            .stack_state = cov_stack_state_objects,
        },
        null,
        true,
    );
    coverage_harness.use_llvm = true;
    coverage_harness.sanitize_coverage_trace_pc_guard = true;
    coverage_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/coverage/sancov_handler.c"),
        .flags = &.{},
    });
    const run_coverage = b.addRunArtifact(coverage_harness);
    run_coverage.setCwd(upstreamCwd(b));
    // cov_pcs.txt does not exist until the harness writes it, so no LazyPath helper
    // applies and setEnvironmentVariable takes a plain string. Express it relative to
    // the CWD instead: climb out of the imported root back to the build root. Pure
    // string work, so it is portable by construction -- no std.Build path API, which
    // is what broke this lane twice (`pathFromRoot`, then `build_root`).
    run_coverage.setEnvironmentVariable(
        "Z47_COV_PCS_PATH",
        b.pathJoin(&.{ buildRootFromUpstreamCwd(b), "cov_pcs.txt" }),
    );
    const coverage_step = b.step("coverage", "Build+run the sancov-instrumented keyboard harness, emitting cov_pcs.txt for report-zig-coverage.sh");
    coverage_step.dependOn(&run_coverage.step);

    // C-vs-Zig differential. The same full core, plus the pinned
    // upstream C oracle (extract_oracle.sh -> charstring_diff_oracle.c) linked
    // beside the Zig owner export, so the harness can byte-compare the two over
    // an enumerated input space. This is the catch the parity suites cannot give
    // for the replaced (compiled-out) owners -- on a pin advance the oracle
    // tracks the new upstream C, so a Zig owner not re-ported to match goes RED.
    const charstring_diff_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "charstringDiff",
        "build/tests/charstring_diff/charstring_diff_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    charstring_diff_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/charstring_diff/charstring_diff_oracle.c"),
        .flags = &.{},
    });
    const run_charstring_diff = b.addRunArtifact(charstring_diff_harness);
    run_charstring_diff.setCwd(b.path("."));
    const charstring_diff_step = b.step("charstring_diff", "Run the C-vs-Zig differential (stringGlyphLength vs the pinned upstream oracle)");
    charstring_diff_step.dependOn(&run_charstring_diff.step);

    // Format-equivalence oracle: a self-contained differential that proves
    // each C sprintf conversion byte-equal to its std.fmt translation over a fuzz
    // matrix (libc snprintf is the ground truth). Gates the sprintf->std.fmt
    // migration -- a translation may only be applied at a call site once it is
    // GREEN here. Pure Zig + libc; no core link needed.
    const format_spec_exe = b.addExecutable(.{
        .name = "format-spec-oracle",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/tests/format/format_spec.zig"),
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "float_format", .module = b.createModule(.{
                    .root_source_file = b.path("src/abi/float_format.zig"),
                    .target = context.host_target,
                    .optimize = optimize,
                }) },
                .{ .name = "c_int_format", .module = b.createModule(.{
                    .root_source_file = b.path("src/abi/c_int_format.zig"),
                    .target = context.host_target,
                    .optimize = optimize,
                }) },
            },
        }),
    });
    const run_format_spec = b.addRunArtifact(format_spec_exe);
    run_format_spec.setCwd(b.path("."));
    const format_spec_step = b.step("format_spec", "Run the sprintf<->std.fmt format-equivalence check against libc");
    format_spec_step.dependOn(&run_format_spec.step);

    // Headless .p47 program runner: load a user program file through the real
    // load path and XEQ it from the top on the full calc core (no GTK). Catches
    // crashes and (wrapped in `timeout`) infinite loops in the actual programs.
    // The example path carries the UPSTREAM_ROOT hop because res/ is imported:
    //   zig build pgm_run -Dpgm=upstream/res/PROGRAMS/BinetV4.p47
    const pgm_run_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "pgmRun",
        "build/tests/pgm_run/pgm_run_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    const run_pgm_run = b.addRunArtifact(pgm_run_harness);
    run_pgm_run.setCwd(b.path("."));
    if (b.option([]const u8, "pgm", "the .p47 program to load and run")) |pgm| {
        run_pgm_run.addArgs(&.{pgm});
    }
    const pgm_run_step = b.step("pgm_run", "Load and XEQ a .p47 program on the full core (-Dpgm=<file.p47>)");
    pgm_run_step.dependOn(&run_pgm_run.step);

    // Run a corpus of MALFORMED .p47 files through the real program-load path
    // under UBSan and Zig's safety checks. The load path is the empirical bug
    // surface (upstream 577 statefile overflow, decode-literal-base-oob), and the
    // existing cov tests only exercise VALID round-trips. A graceful reject (no
    // labels -> exit 1) passes; an undefined access or a tripped safety check
    // fails the driver.
    const pgm_run_asan = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "pgmRunAsan",
        "build/tests/pgm_run/pgm_run_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        .full,
        false,
    );
    const pgm_load_fuzz_cmd = b.addSystemCommand(&.{ "bash", "build/tests/pgm_run/run-pgm-load-fuzz.sh" });
    pgm_load_fuzz_cmd.addArtifactArg2(pgm_run_asan, .{});
    pgm_load_fuzz_cmd.addArg("build/tests/pgm_run/malformed");
    pgm_load_fuzz_cmd.setCwd(b.path("."));
    const pgm_load_fuzz_step = b.step("pgm_load_fuzz", "Run malformed .p47 files through the load path under UBSan and Zig safety checks");
    pgm_load_fuzz_step.dependOn(&pgm_load_fuzz_cmd.step);

    // The same treatment for STATE files. saveload_roundtrip
    // and saveload_golden only round-trip files the calculator just wrote, so
    // without it the bounds checks in calc_state_restore.zig and the
    // matrix-dimension guard would have no adversarial coverage at all.
    // Built at the default optimize level on purpose: Zig's safety checks are the
    // detector here, since an out-of-range @intCast on the load path traps in a
    // safe build and wraps silently in the firmware, which builds `small`.
    const state_load_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "stateLoadFuzz",
        "build/tests/calc_state/state_load_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        .full,
        false,
    );
    const state_load_fuzz_cmd = b.addSystemCommand(&.{ "bash", "build/tests/calc_state/run-state-load-fuzz.sh" });
    state_load_fuzz_cmd.addArtifactArg2(state_load_harness, .{});
    state_load_fuzz_cmd.addArg("build/tests/calc_state/malformed");
    state_load_fuzz_cmd.setCwd(b.path("."));
    const state_load_fuzz_step = b.step("state_load_fuzz", "Run malformed state files through the real restore path");
    state_load_fuzz_step.dependOn(&state_load_fuzz_cmd.step);

    // The pool under valgrind's memcheck: both malformed-load corpora and the
    // save/load round-trip. free_list.zig keeps the pool's free blocks no-access
    // and each newly claimed block undefined, so a read or write through a freed
    // block, or a decision taken on bytes nothing wrote, is reported at the
    // instruction; every run fails on any memcheck report. The runs share one
    // working directory and its c47Test.sav, so they are chained, not parallel.
    // The corpora start valgrind once per file and load mode, and reading a
    // harness's DWARF at every start costs more than the run itself, so they run
    // copies stripped of debug sections; the symbol table stays, and a report
    // still names its functions. The single round-trip run keeps the debug
    // information and skips only the inlining records.
    const memcheck_args = [_][]const u8{ "valgrind", "--quiet", "--read-inline-info=no", "--error-exitcode=97", "--exit-on-first-error=yes" };
    const memcheck_wrapper = "valgrind --quiet --read-inline-info=no --error-exitcode=97 --exit-on-first-error=yes";
    const pgm_load_valgrind_cmd = b.addSystemCommand(&.{ "bash", "build/tests/pgm_run/run-pgm-load-fuzz.sh" });
    pgm_load_valgrind_cmd.addFileArg2(withoutDebugSections(b, pgm_run_asan, "pgmRunAsan"), .{});
    pgm_load_valgrind_cmd.addArg("build/tests/pgm_run/malformed");
    pgm_load_valgrind_cmd.setCwd(b.path("."));
    pgm_load_valgrind_cmd.setEnvironmentVariable("HARNESS_WRAPPER", memcheck_wrapper);
    const state_load_valgrind_cmd = b.addSystemCommand(&.{ "bash", "build/tests/calc_state/run-state-load-fuzz.sh" });
    state_load_valgrind_cmd.addFileArg2(withoutDebugSections(b, state_load_harness, "stateLoadFuzz"), .{});
    state_load_valgrind_cmd.addArg("build/tests/calc_state/malformed");
    state_load_valgrind_cmd.setCwd(b.path("."));
    state_load_valgrind_cmd.setEnvironmentVariable("HARNESS_WRAPPER", memcheck_wrapper);
    state_load_valgrind_cmd.step.dependOn(&pgm_load_valgrind_cmd.step);
    const saveload_valgrind_cmd = b.addSystemCommand(&memcheck_args);
    saveload_valgrind_cmd.addArtifactArg2(saveload_roundtrip_harness, .{});
    saveload_valgrind_cmd.addFileArg2(b.path("build/tests/calc_state/save_load_golden.sav"), .{});
    saveload_valgrind_cmd.setCwd(upstreamCwd(b));
    saveload_valgrind_cmd.step.dependOn(&state_load_valgrind_cmd.step);
    const memcheck_suite_step = b.step("memcheck_suite", "Run the load corpora and the save/load round-trip under valgrind's memcheck");
    memcheck_suite_step.dependOn(&saveload_valgrind_cmd.step);

    // Program-memory pointer-math harness: verifies the HW-geometry-dependent
    // save/load logic (RAM_SIZE_IN_BLOCKS + the cross-hardware relocation) for
    // BOTH the NEW_HW (host/DMCP5/DM42n) and OLD_HW (DMCP/original DM42) lanes.
    // The host parity round-trip only covers NEW_HW; this makes the OLD_HW
    // firmware lane verifiable without a device.
    const progmem_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/core/persist/calc_state_progmem.zig"),
            .target = context.host_target,
            .optimize = optimize,
        }),
    });
    const run_progmem_test = b.addRunArtifact(progmem_test);
    const progmem_test_step = b.step("state-progmem-test", "Run the program-memory pointer-math harness (NEW_HW + OLD_HW)");
    progmem_test_step.dependOn(&run_progmem_test.step);

    // The key ring buffer the main loop dispatches from. The testSuite pushes no
    // keys, so it never fills or wraps the buffer; its embedded tests are the
    // only check of the buffer mechanics.
    const ringbuffer_test_module = b.createModule(.{
        .root_source_file = b.path("src/core/input/keyboard_state_ringbuffer.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    keyboard_state.addBuildOptions(b, ringbuffer_test_module, .{});
    const ringbuffer_test = b.addTest(.{ .root_module = ringbuffer_test_module });
    const run_ringbuffer_test = b.addRunArtifact(ringbuffer_test);
    const ringbuffer_test_step = b.step("keyboard_ringbuffer_test", "Run the key ring-buffer mechanics tests");
    ringbuffer_test_step.dependOn(&run_ringbuffer_test.step);

    // Jim Tcl as the T47 DSL will link it, through z47's binding. Jim's C and
    // the test both take UBSan, Jim with the vendored-C exclusions, so the lane
    // runs the interpreter under the same checks as the sanitizing lanes.
    const jim_test_module = b.createModule(.{
        .root_source_file = b.path("build/tests/jim/jim_test.zig"),
        .target = context.host_target,
        .optimize = optimize,
        .link_libc = true,
    });
    jim_test_module.sanitize_c = .full;
    const jim_for_test = jim.add(b, context.host_target, optimize, .full);
    jim_test_module.addImport("jim", jim.addBinding(b, context.host_target, optimize, jim_for_test));
    jim_test_module.linkLibrary(jim_for_test.library);
    const jim_test = b.addTest(.{ .root_module = jim_test_module });
    const run_jim_test = b.addRunArtifact(jim_test);
    const jim_test_step = b.step("jim_test", "Run Jim Tcl through z47's binding, as the T47 DSL will");
    jim_test_step.dependOn(&run_jim_test.step);

    // Jim's own test suite, run by a jimsh over Jim as the products link it,
    // against the failures recorded for this OS. jimsh's Jim_initjimshInit comes
    // from z47's port of Jim's extension generator, whose tests run first: it
    // must write the libraries upstream bakes byte for byte.
    const jim_for_suite = jim.add(b, context.host_target, optimize, null);
    const jim_suite_runner = b.addExecutable(.{
        .name = "jimSuite",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/tests/jim/jim_suite.zig"),
            .target = context.host_target,
            .optimize = optimize,
        }),
    });
    const run_jim_suite = b.addRunArtifact(jim_suite_runner);
    run_jim_suite.addArtifactArg(jim.addShell(b, context.host_target, optimize, jim_for_suite));
    run_jim_suite.addDirectoryArg(build_common.upstreamPath(b, "dep/jimtcl"));
    _ = run_jim_suite.addOutputDirectoryArg("sandbox");
    run_jim_suite.addFileArg(b.path("build/tests/jim/jim_suite_expected.txt"));
    const run_extension_generator_test = b.addRunArtifact(jim.addExtensionGeneratorTest(b, jim_for_suite));
    const jim_suite_step = b.step("jim_suite", "Run Jim Tcl's test suite with a jimsh over Jim as the products link it, against the failures recorded for this OS");
    jim_suite_step.dependOn(&run_extension_generator_test.step);
    jim_suite_step.dependOn(&run_jim_suite.step);

    // The R47 simulator with upstream's T47 DSL compiled in as C, the reference
    // z47's DSL is measured against. The spec scripts drive it headless: each
    // checks its own results and fails the run with a Tcl error. --reset keeps
    // a developer's backup.cfg out of the readings. gtk_init runs headless too,
    // as upstream's does, so on Linux the lane needs a display (XVFB in the
    // battery).
    const t47_c_oracle = host_builders.addSimulator(
        b,
        context.host_target,
        "r47",
        "r47-t47-c-oracle",
        optimize,
        context.core_sources,
        context.gtk_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.product_objects,
        "USER_R47",
        null,
        .{
            .implementation = .{ .c = &.{ "build/tests/t47/t47_dsl_reference.c", "build/tests/t47/t47_value_reference.c" } },
            .jim = jim.add(b, context.host_target, optimize, null),
        },
    );
    const t47_spec_step = b.step("t47_spec", "Run the T47 spec scripts through upstream's C DSL on z47's host layer");
    var t47_spec_scripts: std.ArrayList(std.Build.LazyPath) = .empty;
    t47_spec_scripts.append(b.allocator, b.path("build/tests/t47/press.t47")) catch @panic("OOM");
    t47_spec_scripts.append(b.allocator, b.path("build/tests/t47/registers.t47")) catch @panic("OOM");
    // Upstream's own check of the print-out exports. It writes /tmp/prttext-hi,
    // a path Windows does not have.
    if (context.host_target.result.os.tag != .windows) {
        t47_spec_scripts.append(b.allocator, build_common.upstreamPath(b, "res/SCRIPTS/prttext.t47")) catch @panic("OOM");
    }
    for (t47_spec_scripts.items) |script| {
        const run_script = b.addRunArtifact(t47_c_oracle);
        run_script.addArgs(&.{ "--reset", "--headless", "--script" });
        // The simulator changes to the directory that holds res/ before it reads
        // the script.
        run_script.addFileArg2(script, .{ .make_absolute = true });
        run_script.expectExitCode(0);
        t47_spec_step.dependOn(&run_script.step);
    }

    // The Zig owner of upstream's value.c against value.c itself, compiled a
    // second time under `oracle_` names, in one full core. Both read and write
    // the same registers, variables and Jim interpreter, so a difference can
    // only come from the code under test. The lane needs no display.
    const t47_value_jim = jim.add(b, context.host_target, optimize, null);
    const t47_value_parity_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "t47ValueParity",
        "build/tests/t47/t47_value_parity_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    for (t47_value_jim.include_dirs) |dir| t47_value_parity_harness.root_module.addIncludePath(dir);
    // value.c reaches strcasecmp through string.h, which declares it under
    // _GNU_SOURCE on Linux; the simulator that ships value.c defines it there.
    const t47_value_oracle_flags: []const []const u8 = if (context.common.needs_gnu_source)
        &.{ "-Wno-date-time", "-fno-sanitize=undefined", "-D_GNU_SOURCE=1" }
    else
        &.{ "-Wno-date-time", "-fno-sanitize=undefined" };
    t47_value_parity_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/t47/t47_value_oracle.c"),
        .flags = t47_value_oracle_flags,
    });
    t47_value_parity_harness.root_module.addObject(host_builders.addT47Object(b, context.host_target, optimize, "t47ValueParity", .value, t47_value_jim));
    t47_value_parity_harness.root_module.linkLibrary(t47_value_jim.library);
    if (t47_value_jim.missing) |step| t47_value_parity_harness.step.dependOn(step);
    const run_t47_value_parity = b.addRunArtifact(t47_value_parity_harness);
    run_t47_value_parity.setCwd(upstreamCwd(b));
    const t47_value_parity_step = b.step("t47_value_parity", "Run the T47 value differential against upstream's own value.c");
    t47_value_parity_step.dependOn(&run_t47_value_parity.step);

    // Two simulators on the same T47 inputs: the spec scripts, upstream's
    // res/SCRIPTS except the benchmark (it prints timings), a command corpus and
    // the --dslcommands table, each side in a sandbox that holds a copy of res/.
    // Linux needs a display here too.
    //
    // t47_dsl_parity is the DSL differential: upstream's C DSL in t47_c_oracle
    // against z47's in the product r47, which is otherwise built from the same
    // sources. t47_trace_spec runs the product r47 against t47, which must print
    // the same less the lines -DT47 switches off. t47_product_parity runs
    // upstream's own t47, built by upstream's make t47 at the pin, against
    // z47's: the one T47 lane whose reference shares nothing with z47's build.
    const t47_dsl_parity_step = b.step("t47_dsl_parity", "Run upstream's C T47 DSL and z47's Zig DSL on the same scripts and commands, and compare");
    const t47_trace_spec_step = b.step("t47_trace_spec", "Run the R47 simulator and t47 on the same T47 scripts and commands, and check t47 prints the same less the traces -DT47 switches off");
    const t47_product_parity_step = b.step("t47_product_parity", "Run upstream's t47, built by upstream's make t47 at the pin, and z47's t47 on the same T47 scripts and commands, and compare");
    if (t47_dsl) {
        const t47_differential = b.addExecutable(.{
            .name = "t47Differential",
            .root_module = b.createModule(.{
                .root_source_file = b.path("build/tests/t47/t47_dsl_parity.zig"),
                .target = context.host_target,
                .optimize = optimize,
            }),
        });
        const Simulator = union(enum) { artifact: *std.Build.Step.Compile, path: std.Build.LazyPath };
        const T47Lane = struct { step: *std.Build.Step, mode: []const u8, first: Simulator, second: Simulator };
        var t47_lanes: std.ArrayList(T47Lane) = .empty;
        t47_lanes.appendSlice(b.allocator, &.{
            .{ .step = t47_dsl_parity_step, .mode = "same", .first = .{ .artifact = t47_c_oracle }, .second = .{ .artifact = simr47 } },
            .{ .step = t47_trace_spec_step, .mode = "t47", .first = .{ .artifact = simr47 }, .second = .{ .artifact = t47 } },
        }) catch @panic("OOM");
        if (upstream_t47) |reference| {
            t47_lanes.append(b.allocator, .{
                .step = t47_product_parity_step,
                .mode = "product",
                .first = .{ .path = .{ .cwd_relative = reference } },
                .second = .{ .artifact = t47 },
            }) catch @panic("OOM");
        } else {
            t47_product_parity_step.dependOn(&b.addFail("t47_product_parity measures z47's t47 against upstream's, and this build was given none: build it with `bash .github/project/build-upstream-t47.sh <dir>` and pass -Dupstream-t47=<dir>/t47").step);
        }
        for (t47_lanes.items) |lane| {
            const run = b.addRunArtifact(t47_differential);
            // GTK's accessibility bridge finds no AT-SPI bus under a virtual display,
            // and warns on stderr with the process's name and pid and the time, which
            // no two runs share. The simulator smoke run turns it off the same way.
            run.setEnvironmentVariable("NO_AT_BRIDGE", "1");
            run.addArg(lane.mode);
            for ([_]Simulator{ lane.first, lane.second }) |simulator| switch (simulator) {
                .artifact => |artifact| run.addArtifactArg(artifact),
                .path => |executable| run.addFileArg(executable),
            };
            run.addDirectoryArg(build_common.upstreamPath(b, "res"));
            _ = run.addOutputDirectoryArg("sandboxes");
            run.addFileArg(b.path("build/tests/t47/dsl_commands.txt"));
            run.addFileArg(b.path("build/tests/t47/press.t47"));
            run.addFileArg(b.path("build/tests/t47/registers.t47"));
            for ([_][]const u8{ "args", "example", "opamp-mymenu", "prttext", "values" }) |script| {
                run.addFileArg(build_common.upstreamPath(b, b.fmt("res/SCRIPTS/{s}.t47", .{script})));
            }
            lane.step.dependOn(&run.step);
        }
    } else {
        const reason = "measures the simulators' DSL, and this build carries none: check out dep/jimtcl, or drop -Dt47-dsl=false";
        t47_dsl_parity_step.dependOn(&b.addFail("t47_dsl_parity " ++ reason).step);
        t47_trace_spec_step.dependOn(&b.addFail("t47_trace_spec " ++ reason).step);
        t47_product_parity_step.dependOn(&b.addFail("t47_product_parity " ++ reason).step);
    }

    // The idiomatic-refactor colocated `test {}` blocks. These
    // are hermetic (no C runtime) -- the L1 abi ABI-contract asserts and, as the
    // L2 owner cores land, their pure-logic tests. The C parity oracle stays the
    // authority for behavior; this covers invariants the oracle cannot express.
    const idiom_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/abi/types.zig"),
            .target = context.host_target,
            .optimize = optimize,
        }),
    });
    const run_idiom_test = b.addRunArtifact(idiom_test);
    const idiom_test_step = b.step("idiom-test", "Run the idiomatic-Zig colocated test blocks");
    idiom_test_step.dependOn(&run_idiom_test.step);

    // Seam-and-core harness: cross-check the abi/types.zig numeric mirrors
    // against the translate-c'd upstream decNumber-family headers, so a wrong
    // layout (silent-corruption class) fails here rather than at runtime. This
    // must gate green before abi/types.zig is generated. Wiring mirrors the
    // generate_constants translate-c root (dep/decNumberICU + src/c47 includes).
    const abi_layout_c_bindings = build_common.addTranslator(b, .{
        .c_source_file = b.path("build/tools/translate_c/abi_layout_oracle.h"),
        .target = context.host_target,
        .optimize = optimize,
    });
    abi_layout_c_bindings.defineCMacro("PC_BUILD", "1");
    abi_layout_c_bindings.defineCMacro(context.common.platform_define, "1");
    abi_layout_c_bindings.defineCMacro(context.common.word_size_define, "1");
    abi_layout_c_bindings.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    abi_layout_c_bindings.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    // The root includes <gmp.h>, which only Linux puts on the default search path.
    host_platform.configureGmpTranslator(b, &abi_layout_c_bindings);
    const abi_layout_module = b.createModule(.{
        .root_source_file = b.path("build/tests/abi_layout/abi_layout_oracle.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    abi_layout_module.addImport("c_bindings", abi_layout_c_bindings.mod);
    abi_layout_module.addImport("abi", b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    }));
    // C-side static-assert companion: the bitfield/union types translate-c can
    // only expose as opaque are pinned here, compiled against the upstream C.
    abi_layout_module.link_libc = true;
    abi_layout_module.addCSourceFile(.{
        .file = b.path("build/tests/abi_layout/abi_layout_c_asserts.c"),
        .flags = &.{
            "-DPC_BUILD=1",
            b.fmt("-D{s}=1", .{context.common.platform_define}),
            b.fmt("-D{s}=1", .{context.common.word_size_define}),
        },
    });
    abi_layout_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    abi_layout_module.addIncludePath(build_common.upstreamPath(b, "src/c47"));
    const abi_layout_test = b.addTest(.{ .root_module = abi_layout_module });
    const run_abi_layout_test = b.addRunArtifact(abi_layout_test);
    const abi_layout_step = b.step("abi-layout-parity", "Cross-check abi/types.zig mirrors against the upstream C layout");
    abi_layout_step.dependOn(&run_abi_layout_test.step);

    // keyboard parity: the Zig owner against c43's OWN
    // keyboard.c, compiled a second time under `oracle_` renames into the same
    // binary. Option C from the report, and the only shape that works: keyboard.c
    // reads GdkEvent fields and declares a GdkEventButton by value, so a headless
    // unit harness cannot compile it at all -- while in a full core, which links
    // GTK anyway, all 313 symbols it leaves undefined are already defined and the
    // stub burden is zero.
    const keyboard_state_parity_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "keyboardParity",
        "build/tests/keyboard_state/keyboard_state_parity_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    keyboard_state_parity_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/keyboard_state/keyboard_state_oracle.c"),
        // build_common.sanitizerCFlags's `.off` set, as every other imported-C
        // source in this harness gets. See the calc_state lane for the reasoning.
        .flags = &.{ "-Wno-date-time", "-fno-sanitize=undefined" },
    });
    const run_keyboard_state_parity = b.addRunArtifact(keyboard_state_parity_harness);
    run_keyboard_state_parity.setCwd(upstreamCwd(b));
    const keyboard_state_parity_step = b.step("keyboard_state_parity", "Run the keyboard differential against c43's own keyboard.c");
    keyboard_state_parity_step.dependOn(&run_keyboard_state_parity.step);

    const math_command_wrappers_parity = math_command_wrappers.addParityExecutable(b, context.host_target, optimize);
    const run_math_command_wrappers_parity = b.addRunArtifact(math_command_wrappers_parity);
    run_math_command_wrappers_parity.setCwd(b.path("."));
    const math_command_wrappers_parity_step = b.step("math_command_wrappers_parity", "Run the math-command wrapper parity suite");
    math_command_wrappers_parity_step.dependOn(&run_math_command_wrappers_parity.step);

    // The math-wrapper differential: c43's own thirteen mathematics/*.c compiled
    // beside the Zig owners that replaced them, on real decNumber, the real
    // register file and the real constant blob, comparing state after each call.
    //
    // This is a FULL CORE and not a unit harness because the wrappers cannot be
    // compared in isolation from the arithmetic they dispatch into. The
    // math_command_wrappers unit lane runs on a hand-declared real_t with a fake
    // runtime, so it can compare which runtime functions a wrapper CALLED but not
    // what it computed; compiling c43's real files into that lane makes them
    // disagree with the fake leaves, not with the owner. Both lanes are live: the
    // unit one covers dispatch and error paths, this one covers results.
    const math_wrappers_full_core_harness = host_builders.addFullCoreHarness(
        b,
        context.host_target,
        "mathWrappersFullCoreParity",
        "build/tests/math_wrappers_full_core/math_wrappers_full_core_parity_harness.c",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        null,
        false,
    );
    math_wrappers_full_core_harness.root_module.addCSourceFile(.{
        .file = b.path("build/tests/math_wrappers_full_core/math_wrappers_full_core_oracle.c"),
        // build_common.sanitizerCFlags's `.off` set, as every other imported-C
        // source in this harness gets. See the calc_state lane for the reasoning.
        .flags = &.{ "-Wno-date-time", "-fno-sanitize=undefined" },
    });
    const run_math_wrappers_full_core = b.addRunArtifact(math_wrappers_full_core_harness);
    run_math_wrappers_full_core.setCwd(upstreamCwd(b));
    const math_wrappers_full_core_step = b.step("math_wrappers_full_core_parity", "Run the math-wrapper differential against c43's own mathematics sources");
    math_wrappers_full_core_step.dependOn(&run_math_wrappers_full_core.step);

    const math_ln_complex_oracle = addMathLnComplexOracle(b, context, optimize);
    const run_math_ln_complex_oracle = b.addRunArtifact(math_ln_complex_oracle);
    run_math_ln_complex_oracle.setCwd(upstreamCwd(b));
    const math_ln_complex_oracle_step = b.step("math_ln_complex_oracle", "Run the direct lnComplex helper oracle");
    math_ln_complex_oracle_step.dependOn(&run_math_ln_complex_oracle.step);

    const math_eigen_oracle = addMathEigenOracle(b, context, optimize);
    const run_math_eigen_oracle = b.addRunArtifact(math_eigen_oracle);
    run_math_eigen_oracle.setCwd(upstreamCwd(b));
    const eigen_golden_step = b.step("eigen_golden", "Run the eigenvalue workers against hand-verified golden values");
    eigen_golden_step.dependOn(&run_math_eigen_oracle.step);

    const math_real_rectangular_to_polar_oracle = addMathRealRectangularToPolarOracle(b, context, optimize);
    const run_math_real_rectangular_to_polar_oracle = b.addRunArtifact(math_real_rectangular_to_polar_oracle);
    run_math_real_rectangular_to_polar_oracle.setCwd(upstreamCwd(b));
    const math_real_rectangular_to_polar_oracle_step = b.step("math_real_rectangular_to_polar_oracle", "Run the direct realRectangularToPolar helper oracle");
    math_real_rectangular_to_polar_oracle_step.dependOn(&run_math_real_rectangular_to_polar_oracle.step);

    const math_atan_oracle = addMathAtanOracle(b, context, optimize);
    const run_math_atan_oracle = b.addRunArtifact(math_atan_oracle);
    run_math_atan_oracle.setCwd(upstreamCwd(b));
    const math_atan_oracle_step = b.step("math_atan_oracle", "Run the direct C47_WP34S_Atan helper oracle");
    math_atan_oracle_step.dependOn(&run_math_atan_oracle.step);

    const math_real_trig_primitives_oracle = addMathRealTrigPrimitivesOracle(b, context, optimize);
    const run_math_real_trig_primitives_oracle = b.addRunArtifact(math_real_trig_primitives_oracle);
    run_math_real_trig_primitives_oracle.setCwd(upstreamCwd(b));
    const math_real_trig_primitives_oracle_step = b.step("math_real_trig_primitives_oracle", "Run the direct real trig primitive oracle");
    math_real_trig_primitives_oracle_step.dependOn(&run_math_real_trig_primitives_oracle.step);

    const math_circular_trig_oracle = addMathCircularTrigOracle(b, context, optimize);
    const run_math_circular_trig_oracle = b.addRunArtifact(math_circular_trig_oracle);
    run_math_circular_trig_oracle.setCwd(upstreamCwd(b));
    const math_circular_trig_oracle_step = b.step("math_circular_trig_oracle", "Run the direct circular trig helper oracle");
    math_circular_trig_oracle_step.dependOn(&run_math_circular_trig_oracle.step);

    const math_atan2_oracle = addMathAtan2Oracle(b, context, optimize);
    const run_math_atan2_oracle = b.addRunArtifact(math_atan2_oracle);
    run_math_atan2_oracle.setCwd(upstreamCwd(b));
    const math_atan2_oracle_step = b.step("math_atan2_oracle", "Run the direct C47_WP34S_Atan2 helper oracle");
    math_atan2_oracle_step.dependOn(&run_math_atan2_oracle.step);

    const math_random_parity = math_command_wrappers.addRandomParityExecutable(b, context.host_target, optimize);
    const run_math_random_parity = b.addRunArtifact(math_random_parity);
    run_math_random_parity.setCwd(b.path("."));
    const math_random_parity_step = b.step("math_random_parity", "Run the math random and PCG parity suite");
    math_random_parity_step.dependOn(&run_math_random_parity.step);

    const constants_parity = constants.addParityExecutable(b, context.host_target, optimize, .{
        .header = context.generated.constant_pointers_h,
        .blob = context.generated.constant_pointers_c,
        .table = context.generated.constant_pointers2_c,
    });
    const run_constants_parity = b.addRunArtifact(constants_parity);
    run_constants_parity.setCwd(b.path("."));
    const constants_parity_step = b.step("constants_parity", "Run the constants-command parity suite");
    constants_parity_step.dependOn(&run_constants_parity.step);

    const tone_parity = tone.addParityExecutable(b, context.host_target, optimize);
    const run_tone_parity = b.addRunArtifact(tone_parity);
    run_tone_parity.setCwd(b.path("."));
    const tone_parity_step = b.step("tone_parity", "Run the tone UI parity suite");
    tone_parity_step.dependOn(&run_tone_parity.step);

    const distribution_owners_module = b.createModule(.{
        .root_source_file = b.path("src/shell/distributions/distributions_test_owners.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    // The owner tree reaches the shared C layouts as `@import("abi")`, so the
    // module has to register it the way every other oracle here does.
    const distribution_owners_abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = context.host_target,
        .optimize = optimize,
    });
    distribution_owners_module.addImport("abi", distribution_owners_abi_module);
    // The distribution owners (via frontier_distribution_runtime) expect the same
    // frontier_build_options the product frontier object gets, so they are given
    // the whole set rather than the handful this subtree happens to read today.
    // The harness is a host-style link, so every value is the host default: all
    // distributions in, the EXTRA_INFO hints on, and dmcp_build/old_hw false, which
    // is what resolves code_section to .text / __TEXT.
    frontier.addBuildOptions(b, distribution_owners_module, .{});
    const distribution_spec = b.addExecutable(.{
        .name = "distribution-spec",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/tests/distributions/distribution_spec.zig"),
            .target = context.host_target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "dist_owners", .module = distribution_owners_module },
            },
        }),
    });
    abi_host.addToModule(b, distribution_spec.root_module, context.host_target, optimize, "distribution-spec");
    // Match the production decNumber compile: it includes decNumber.h directly
    // (not c47.h), so DECNUMDIGITS keeps its default of 1 and the library mallocs
    // working buffers per operation. Forcing DECNUMDIGITS=75 instead sized those
    // buffers onto the stack and overran the caller frame on in-place ops.
    const distribution_dec_flags: []const []const u8 = if (context.host_target.result.os.tag == .windows)
        &.{ "-Wno-date-time", "-fno-sanitize=undefined", "-fno-strict-aliasing", "-DDECNUMBER_FASTMUL=1" }
    else
        &.{ "-Wno-date-time", "-fno-sanitize=undefined", "-DDECNUMBER_FASTMUL=1" };
    distribution_spec.root_module.addIncludePath(build_common.upstreamPath(b, "dep/decNumberICU"));
    distribution_spec.root_module.addCSourceFiles(.{
        .root = build_common.upstreamPath(b, "dep"),
        .files = build_common.decnumber_sources,
        .flags = distribution_dec_flags,
    });
    // The owners read c43's constants through abi.constants, which indexes the
    // generated `constants` blob, so the lane links the generator's own blob rather
    // than a copy of it. The blob is a byte array that needs nothing from the core
    // headers, and the constants lane's mock `c47.h` is the header that compiles it
    // headless; the generated directory supplies the constantPointers.h it includes.
    distribution_spec.root_module.addIncludePath(b.path("build/tests/constants"));
    distribution_spec.root_module.addIncludePath(context.generated.constant_pointers_h.dirname());
    distribution_spec.root_module.addCSourceFile(.{ .file = context.generated.constant_pointers_c, .flags = &.{} });
    const run_distribution_spec = b.addRunArtifact(distribution_spec);
    run_distribution_spec.setCwd(b.path("."));
    const distribution_spec_step = b.step("distribution_spec", "Run the statistical distributions against their closed forms");
    distribution_spec_step.dependOn(&run_distribution_spec.step);

    const program_serialization_parity = program_serialization.addParityExecutable(b, context.host_target, optimize, context.common);
    const run_program_serialization_parity = b.addRunArtifact(program_serialization_parity);
    run_program_serialization_parity.setCwd(b.path("."));
    const program_serialization_parity_step = b.step("program_serialization_parity", "Run the program-serialization parity suite");
    program_serialization_parity_step.dependOn(&run_program_serialization_parity.step);

    const run_test_suite = addTestSuiteRun(b, test_suite, build_common.upstreamPathString(b, "src/testSuite/tests/testSuiteList.txt"));
    const test_step = b.step("test", "Run the host test suite");
    test_step.dependOn(&run_test_suite.step);

    const test_suite_asan = host_builders.addTestSuite(
        b,
        context.host_target,
        "testSuite-asan",
        optimize,
        context.core_sources,
        context.test_sources,
        context.common,
        context.version_headers_dir,
        context.generated,
        context.testsuite_objects,
        .full,
    );
    const run_test_suite_asan = addTestSuiteRun(b, test_suite_asan, build_common.upstreamPathString(b, "src/testSuite/tests/testSuiteList.txt"));
    const test_asan_step = b.step("test_asan", "Run the host test suite with native Zig C sanitizing");
    test_asan_step.dependOn(&run_test_suite_asan.step);

    // The host test suite under valgrind's memcheck: free_list.zig marks the
    // pool's free blocks no-access and each newly claimed block undefined, so a
    // read through a freed block, or a decision on bytes nothing wrote, fails
    // the run at the instruction. decNumber's word scans past its last digit
    // are suppressed line by line (decNumberWordScanSuppressions). The range
    // below the stack pointer is where the compiler's stack probes land: a
    // 4-byte read one to four pages below it, before a large frame claims
    // them.
    const run_test_suite_memcheck = b.addSystemCommand(&.{ "valgrind", "--error-exitcode=97", "--ignore-range-below-sp=16384-4093" });
    run_test_suite_memcheck.addPrefixedFileArg("--suppressions=", build_common.decNumberWordScanSuppressions(b));
    run_test_suite_memcheck.addArtifactArg(test_suite);
    run_test_suite_memcheck.addFileArg(b.path(build_common.upstreamPathString(b, "src/testSuite/tests/testSuiteList.txt")));
    run_test_suite_memcheck.setCwd(upstreamCwd(b));
    const test_memcheck_step = b.step("test_memcheck", "Run the host test suite under valgrind's memcheck");
    test_memcheck_step.dependOn(&run_test_suite_memcheck.step);

    const repeattest_step = b.step("repeattest", "Run the host test suite incrementally");
    repeattest_step.dependOn(&run_test_suite.step);

    const update_fonts = b.addUpdateSourceFiles();
    update_fonts.addCopyFileToSource(context.generated.raster_fonts_data, build_common.upstreamPathString(b, "src/generated/" ++ "rasterFontsData.c"));
    const fonts_step = b.step("fonts", "Refresh rasterFontsData.c from the font generator");
    fonts_step.dependOn(&update_fonts.step);

    const update_constants = b.addUpdateSourceFiles();
    update_constants.addCopyFileToSource(context.generated.constant_pointers_c, build_common.upstreamPathString(b, "src/generated/" ++ "constantPointers.c"));
    update_constants.addCopyFileToSource(context.generated.constant_pointers_h, build_common.upstreamPathString(b, "src/generated/constantPointers.h"));
    update_constants.addCopyFileToSource(context.generated.constant_pointers2_c, build_common.upstreamPathString(b, "src/generated/" ++ "constantPointers2.c"));
    const constants_step = b.step("constants", "Refresh generated constant pointer sources");
    constants_step.dependOn(&update_constants.step);

    const update_catalogs = b.addUpdateSourceFiles();
    update_catalogs.addCopyFileToSource(context.generated.softmenu_catalogs, build_common.upstreamPathString(b, "src/generated/softmenuCatalogs.h"));
    const catalogs_step = b.step("catalogs", "Refresh generated softmenu catalogs");
    catalogs_step.dependOn(&update_catalogs.step);

    const update_testpgms = b.addUpdateSourceFiles();
    // Writes z47's OWN baseline, NOT the vendored copy: upstream's
    // res/testPgms/testPgms.bin stays byte-identical to the pin, and
    // check-imported-tree-pin.py holds it there. z47 used to carry a regenerated
    // blob (22179 bytes against upstream's 22205) inside the imported tree as a
    // tracked divergence for no reason anyone recorded; the full suite passes
    // identically on upstream's pristine copy, which was measured before
    // reverting it. If upstream's own copy is ever genuinely stale for z47, say
    // so in imported-tree-divergences.txt rather than forking it silently.
    update_testpgms.addCopyFileToSource(context.generated.test_pgms_bin, "build/generated/testPgms.bin");
    const testpgms_step = b.step("testpgms", "Refresh the generated test program image");
    testpgms_step.dependOn(&update_testpgms.step);
    const testPgms_step = b.step("testPgms", "Refresh the generated test program image");
    testPgms_step.dependOn(&update_testpgms.step);

    // These regenerate build/generated/testPgms.bin -- z47's OWN baseline, outside the
    // vendored tree. It is a GENERATED ARTEFACT under a freshness contract:
    // run-host-parity-battery.sh regenerates it and CI's "Compare tracked generated
    // artifacts" step `git diff --exit-code`s it, so a change in the ported
    // generator's output fails the build. It is a self-regression check, not a parity
    // claim. It used to be written into upstream/res/testPgms/testPgms.bin, which put
    // a z47 build product inside the imported tree and kept that tree from ever
    // matching its pin.
    test_step.dependOn(&update_testpgms.step);
    test_asan_step.dependOn(&update_testpgms.step);
    repeattest_step.dependOn(&update_testpgms.step);

    const generated_step = b.step("generated", "Regenerate the host generator outputs and the tracked testPgms image");
    generated_step.dependOn(&update_fonts.step);
    generated_step.dependOn(&update_constants.step);
    generated_step.dependOn(&update_catalogs.step);
    generated_step.dependOn(&update_testpgms.step);

    const outputs: host_types.SimulatorOutputs = .{
        .c47_exe = sim,
        .c47_bin = sim.getEmittedBin(),
        .r47_bin = simr47.getEmittedBin(),
    };

    addCleanStep(b);
    addDocsStep(b);

    return outputs;
}

fn addCleanStep(b: *std.Build) void {
    // EVERY line here except .zig-cache/zig-out mirrors upstream's own `make clean`
    // (upstream/Makefile, the `rm -rf build build.sim ...` recipe), so every one of
    // those targets is UPSTREAM-relative and has to be prefixed with UPSTREAM_ROOT.
    //
    // This is not a tidiness point. `rm -rf build` meant upstream's meson output
    // directory when the import sat at the repo root. z47 now owns `build/` -- the
    // entire Zig build system -- so an unprefixed `rm -rf build` makes
    // `zig build clean` delete 205 tracked files, including the build description
    // that defines this very step. Anything added here must be checked against the
    // z47-owned roots first; check-clean-step-targets.py does that mechanically.
    const upstream_root = build_common.upstreamRootString(b);
    const cmd = build_common.addBashCommandFmt(b,
        \\set -u
        \\u='{s}'
        \\rm -f "$u"/wp43 "$u"/wp43.exe "$u"/c47 "$u"/c47.exe "$u"/r47 "$u"/r47.exe
        \\rm -rf "$u"/wp43-windows* "$u"/wp43-macos* "$u"/wp43-linux* "$u"/wp43-dm42*
        \\rm -rf "$u"/c47-windows* "$u"/c47-macos* "$u"/c47-linux* "$u"/c47-dmcp* "$u"/r47-dmcp*
        \\rm -rf "$u"/build "$u"/build.sim "$u"/build.dmcp "$u"/build.dmcp.* "$u"/build.dmcp5 "$u"/build.rel "$u"/build.rel.debug
        \\rm -rf "$u"/res/testPgms/ALLPGMS
        \\rm -f "$u"/src/generated/*.c "$u"/src/generated/constantPointers.h "$u"/src/generated/softmenuCatalogs.h
        \\rm -f "$u"/src_files_stamp "$u"/testPgms_stamp
        \\rm -rf .zig-cache zig-out
    , .{upstream_root});

    const step = b.step("clean", "Remove build artifacts and generated files without Make or Meson");
    step.dependOn(&cmd.step);
}

fn addDocsStep(b: *std.Build) void {
    // The bash command runs in the build root (addBashCommandFmt sets cwd to "."),
    // so a build-root-relative install path is what the tools want.
    const docs_build_root = b.pathJoin(&.{ "zig-out", "docs/code" });
    const docs_source_root = build_common.upstreamPathString(b, "docs/code");
    const cmd = build_common.addBashCommandFmt(b,
        \\for tool in python3 doxygen; do
        \\  command -v "$tool" >/dev/null 2>&1 || {{
        \\    echo "missing required documentation tool: $tool" >&2
        \\    exit 1
        \\  }}
        \\done
        \\python3 -c 'import sphinx, breathe, furo' >/dev/null 2>&1 || {{
        \\  echo "missing required Python docs packages; install {s}/requirements.txt" >&2
        \\  exit 1
        \\}}
        \\rm -rf '{s}'
        \\mkdir -p '{s}'
        \\python3 -m sphinx -M html '{s}' '{s}'
    , .{ docs_source_root, docs_build_root, docs_build_root, docs_source_root, docs_build_root });

    const step = b.step("docs", "Build documentation with Zig-owned Sphinx orchestration");
    step.dependOn(&cmd.step);
}
