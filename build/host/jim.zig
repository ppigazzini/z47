// SPDX-License-Identifier: GPL-3.0-only
//! Jim Tcl, the interpreter of upstream's T47 DSL, built the way upstream's
//! src/t47/meson.build builds it: the same core, extension and platform files,
//! the Tcl libraries and static-extension loader upstream bakes into
//! src/t47/jimgen, and upstream's per-OS jimautoconf header in place of Jim's
//! own configure. The sources are the submodule at dep/jimtcl, which
//! check-imported-tree-pin.py holds at the commit upstream pins.
//!
//! `addBinding` is the way in for Zig: a module that carries the translated
//! jim.h and z47's binding over it. It links nothing; the executable that runs
//! the code links `jim.library`. `add` is the way in for C that includes jim.h
//! itself. `addShell` builds jimsh, which upstream does not, to run Jim's own
//! test suite over the library upstream's build makes.
const std = @import("std");
const build_common = @import("../common.zig");

/// Jim's core and extensions, relative to the imported dep/ directory, in
/// meson's order: jim_core_src, then jim_ext_src.
const sources = [_][]const u8{
    "jimtcl/jim.c",
    "jimtcl/jimiocompat.c",
    "jimtcl/jim-subcmd.c",
    "jimtcl/jim-format.c",
    "jimtcl/utf8.c",
    "jimtcl/jimregexp.c",
    "jimtcl/jim-package.c",
    "jimtcl/jim-aio.c",
    "jimtcl/jim-array.c",
    "jimtcl/jim-clock.c",
    "jimtcl/jim-exec.c",
    "jimtcl/jim-file.c",
    "jimtcl/jim-pack.c",
    "jimtcl/jim-readdir.c",
    "jimtcl/jim-regexp.c",
};

/// meson's jim_platform_src for each side of its windows test.
const posix_sources = [_][]const u8{ "jimtcl/jim-tty.c", "jimtcl/openpty.c", "jimtcl/jim-signal.c" };
const windows_sources = [_][]const u8{ "jimtcl/jim-win32compat.c", "jimtcl/jim-nosignal.c" };

/// Upstream's baked Tcl libraries and static-extension loaders, relative to the
/// imported root. The Windows loader leaves out the signal extension.
const baked_sources = [_][]const u8{
    "src/t47/jimgen/_glob.c",
    "src/t47/jimgen/_stdlib.c",
    "src/t47/jimgen/_tclcompat.c",
};
const posix_loader = "src/t47/jimgen/jim-load-static-exts.c";
const windows_loader = "src/t47/jimgen/jim-load-static-exts-win32.c";

/// meson's jim_c_args; -UWIN32 is added on Windows, as meson adds it.
const jim_c_flags = [_][]const u8{ "-w", "-DUSE_UTF8", "-D_GNU_SOURCE" };

/// jimsh's own sources, relative to dep/jimtcl, as Jim's build lists them. The
/// rest of jimsh, Jim_initjimshInit, Jim's build generates from initjimsh.tcl.
const shell_sources = [_][]const u8{ "jimsh.c", "jim-interactive.c" };

/// The Tcl libraries upstream bakes, by the names the generator's test embeds
/// them under: each library and the C upstream's build generated from it.
const baked_libraries = [_][]const u8{ "stdlib", "tclcompat", "glob" };

/// Whether the dep/jimtcl submodule is checked out. A checkout that builds
/// other targets may skip it, so configuring must not need it.
pub fn present(b: *std.Build) bool {
    const path = build_common.upstreamPathString(b, "dep/jimtcl/jim.c");
    const full_path = b.root.joinString(b.allocator, path) catch @panic("OOM");
    std.Io.Dir.cwd().access(b.graph.io, full_path, .{}) catch return false;
    return true;
}

/// The directory holding upstream's jimautoconf header for `target`, under the
/// name Jim's sources include. meson picks win32 for Windows, macos for Darwin
/// and linux for everything else.
fn autoconfDir(b: *std.Build, target: std.Build.ResolvedTarget) std.Build.LazyPath {
    const header = switch (target.result.os.tag) {
        .windows => "src/t47/jimautoconf-win32.h",
        .macos => "src/t47/jimautoconf-macos.h",
        else => "src/t47/jimautoconf-linux.h",
    };
    const files = b.addWriteFiles();
    _ = files.addCopyFile(build_common.upstreamPath(b, header), "jimautoconf.h");
    return files.getDirectory();
}

/// Jim's static library and the include directories its sources and jim.h
/// need, in meson's order: the configured header, src/t47 for jim-config.h, its
/// jimgen/ for the Unicode tables utf8.c includes, and Jim's own directory. A
/// step that reads either fails with the fetch command when the submodule is
/// not checked out.
pub const Jim = struct {
    library: *std.Build.Step.Compile,
    include_dirs: [4]std.Build.LazyPath,
    missing: ?*std.Build.Step,
};

fn includeDirs(b: *std.Build, target: std.Build.ResolvedTarget) [4]std.Build.LazyPath {
    return .{
        autoconfDir(b, target),
        build_common.upstreamPath(b, "src/t47"),
        build_common.upstreamPath(b, "src/t47/jimgen"),
        build_common.upstreamPath(b, "dep/jimtcl"),
    };
}

/// The flags meson compiles Jim with for `target`, and the vendored-C
/// exclusions of `sanitize_c`.
fn cFlags(b: *std.Build, target: std.Build.ResolvedTarget, sanitize_c: ?std.zig.SanitizeC) []const []const u8 {
    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &jim_c_flags) catch @panic("OOM");
    if (target.result.os.tag == .windows) flags.append(b.allocator, "-UWIN32") catch @panic("OOM");
    flags.appendSlice(b.allocator, build_common.sanitizerVendorCFlags(target, sanitize_c)) catch @panic("OOM");
    return flags.items;
}

/// Jim as a static library. `sanitize_c` is the caller's, and Jim's sources
/// take the vendored-C flags, so a sanitizing build runs Jim with the same
/// named exclusions as decNumber.
fn addLibrary(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    sanitize_c: ?std.zig.SanitizeC,
    include_dirs: []const std.Build.LazyPath,
    missing: ?*std.Build.Step,
) *std.Build.Step.Compile {
    const lib = b.addLibrary(.{
        .linkage = .static,
        .name = "jim",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    if (sanitize_c) |level| lib.root_module.sanitize_c = level;
    if (missing) |step| lib.step.dependOn(step);

    const windows = target.result.os.tag == .windows;
    const flags = cFlags(b, target, sanitize_c);

    for (include_dirs) |dir| lib.root_module.addIncludePath(dir);
    const platform_sources: []const []const u8 = if (windows) &windows_sources else &posix_sources;
    lib.root_module.addCSourceFiles(.{
        .root = build_common.upstreamPath(b, "dep"),
        .files = &sources,
        .flags = flags,
    });
    lib.root_module.addCSourceFiles(.{
        .root = build_common.upstreamPath(b, "dep"),
        .files = platform_sources,
        .flags = flags,
    });
    lib.root_module.addCSourceFiles(.{
        .root = b.path(build_common.upstreamRootString(b)),
        .files = &baked_sources,
        .flags = flags,
    });
    lib.root_module.addCSourceFile(.{
        .file = build_common.upstreamPath(b, if (windows) windows_loader else posix_loader),
        .flags = flags,
    });
    return lib;
}

/// The step that fails a build reading Jim when the submodule is not checked out.
fn missingStep(b: *std.Build) *std.Build.Step {
    return &b.addFail(b.fmt(
        "Jim Tcl is missing; run `git submodule update --init {s}`",
        .{build_common.upstreamPathString(b, "dep/jimtcl")},
    )).step;
}

/// Jim for `target`, built with `sanitize_c`.
pub fn add(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    sanitize_c: ?std.zig.SanitizeC,
) Jim {
    const missing: ?*std.Build.Step = if (present(b)) null else missingStep(b);
    const include_dirs = includeDirs(b, target);
    return .{
        .library = addLibrary(b, target, optimize, sanitize_c, &include_dirs, missing),
        .include_dirs = include_dirs,
        .missing = missing,
    };
}

/// jim.h translated for `target`, with build/host/jim_runtime.zig over it as
/// the module's root. Importing the module does not link Jim: the executable
/// that runs the code links `jim.library`, once, since the DSL owners that
/// import the module are objects, which link nothing.
pub fn addBinding(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    jim: Jim,
) *std.Build.Module {
    const translator = build_common.addTranslator(b, .{
        .name = "jim_h",
        .c_source_file = b.path("build/tools/translate_c/jim_boundary.h"),
        .target = target,
        .optimize = optimize,
    });
    if (jim.missing) |step| translator.run.step.dependOn(step);
    for (jim.include_dirs) |dir| translator.addIncludePath(dir);

    const binding = b.createModule(.{
        .root_source_file = b.path("build/host/jim_runtime.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    binding.addImport("jim_h", translator.mod);
    return binding;
}

/// build/tools/make_c_ext.zig, the port of Jim's make-c-ext.tcl, built for
/// the machine running the build.
fn addExtensionGenerator(b: *std.Build) *std.Build.Step.Compile {
    return b.addExecutable(.{
        .name = "make_c_ext",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/tools/make_c_ext.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
}

/// The generator's tests, with each library upstream bakes and the C upstream's
/// build generated from it embedded under the names the tests read.
pub fn addExtensionGeneratorTest(b: *std.Build, jim: Jim) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("build/tools/make_c_ext.zig"),
        .target = b.graph.host,
        .optimize = .Debug,
    });
    for (baked_libraries) |library| {
        module.addAnonymousImport(b.fmt("{s}_tcl", .{library}), .{
            .root_source_file = build_common.upstreamPath(b, b.fmt("dep/jimtcl/{s}.tcl", .{library})),
        });
        module.addAnonymousImport(b.fmt("{s}_c", .{library}), .{
            .root_source_file = build_common.upstreamPath(b, b.fmt("src/t47/jimgen/_{s}.c", .{library})),
        });
    }
    const test_exe = b.addTest(.{ .name = "make_c_ext_test", .root_module = module });
    if (jim.missing) |step| test_exe.step.dependOn(step);
    return test_exe;
}

/// jimsh for `target` over `jim`, as Jim's own build makes it: jimsh.c, the
/// interactive prompt, and Jim_initjimshInit, which the generator writes from
/// initjimsh.tcl. Its own files take meson's flags unsanitized, as the products'
/// Jim does.
pub fn addShell(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    jim: Jim,
) *std.Build.Step.Compile {
    const generate = b.addRunArtifact(addExtensionGenerator(b));
    if (jim.missing) |step| generate.step.dependOn(step);
    generate.addFileArg(build_common.upstreamPath(b, "dep/jimtcl/initjimsh.tcl"));
    const init_source = generate.addOutputFileArg("_initjimsh.c");

    const shell = b.addExecutable(.{
        .name = "jimsh",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    if (jim.missing) |step| shell.step.dependOn(step);
    const flags = cFlags(b, target, null);
    for (jim.include_dirs) |dir| shell.root_module.addIncludePath(dir);
    shell.root_module.addCSourceFiles(.{
        .root = build_common.upstreamPath(b, "dep/jimtcl"),
        .files = &shell_sources,
        .flags = flags,
    });
    shell.root_module.addCSourceFile(.{ .file = init_source, .flags = flags });
    shell.root_module.linkLibrary(jim.library);
    return shell;
}
