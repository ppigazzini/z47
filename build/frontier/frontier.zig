// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const build_common = @import("../common.zig");

const replaced_core_sources_manifest = @embedFile("frontier_replaced_core_sources.txt");

pub const RuntimeObjects = struct {
    frontier_root: *std.Build.Step.Compile,

    pub fn addToCommand(self: RuntimeObjects, cmd: *std.Build.Step.Run) void {
        cmd.addFileArg2(self.frontier_root.getEmittedBin(), .{});
    }
};

pub const RuntimeObjectOptions = struct {
    strip: ?bool = null,
    unwind_tables: ?std.lang.UnwindTables = null,
    stack_protector: ?bool = null,
    stack_check: ?bool = null,
    omit_frame_pointer: ?bool = null,
    error_tracing: ?bool = null,
    // Instrument the frontier owner object with SanitizerCoverage
    // trace-pc-guard (requires the LLVM backend) so report-zig-coverage.sh can
    // measure which src owner lines a host harness executes. Only the
    // dedicated `coverage` harness sets this; every product/test build keeps it
    // false, so the owner object is unchanged there.
    coverage: bool = false,
    // Distribution clusters to compile out of the frontier object. Each is the
    // INVERSE of an upstream option: strip_16 of OPTION_DIST_NORMAL, strip_17 of
    // OPTION_DIST_C (binomial/f/geometric/hyper/negBinom/poisson), strip_17b of
    // OPTION_DIST_B (cauchy/chi2/expo/logistic/t/weibull) and strip_17c of
    // OPTION_DIST_D (gev/pareto/uniform). build/firmware.zig maps each to the
    // packages whose defines.h block undefines it, from its dm42Package table.
    strip_16: bool = false,
    strip_17: bool = false,
    strip_17b: bool = false,
    strip_17c: bool = false,
    // THE DISTRIBUTION GATES (defines.h): one OPTION_DIST_* per distribution
    // file, defined by the group option that carries it (NORML by DIST_NORMAL;
    // T, LOGIS, CAUCH, WEIBL, EXPON and CHI2 by DIST_B; BINOM, F, GEOM, HYPER,
    // NBIN and POISS by DIST_C; PRTO, GEV and UNFM by DIST_D), so a shipped
    // package takes a whole group or none of it. Each owner reads its own gate,
    // as its upstream file does. build/firmware.zig derives them from the
    // dm42Package table; host and DMCP5 keep every one.
    option_dist_norml: bool = true,
    option_dist_t: bool = true,
    option_dist_logis: bool = true,
    option_dist_cauch: bool = true,
    option_dist_weibl: bool = true,
    option_dist_expon: bool = true,
    option_dist_chi2: bool = true,
    option_dist_binom: bool = true,
    option_dist_f: bool = true,
    option_dist_geom: bool = true,
    option_dist_hyper: bool = true,
    option_dist_nbin: bool = true,
    option_dist_poiss: bool = true,
    option_dist_prto: bool = true,
    option_dist_gev: bool = true,
    option_dist_unfm: bool = true,
    // The inverse of OPTION_DISTRIBUTIONS, which carries the DISTR submenu entry
    // in softmenus.c's menu_PROB (DDMENU). Defaults false: host, DMCP5 and the
    // DM42 packages that keep OPTION_DISTRIBUTIONS keep the DISTR menu.
    strip_15: bool = false,
    // The inverse of OPTION_HP35, which carries the SetHP35 dev-profile shortcut
    // in softmenus.c's menu_Dev. Upstream defines it for host and for every DMCP
    // package, so nothing sets this today; it defaults false, keeping the shortcut.
    strip_21_hp35: bool = false,
    // The inverses of upstream's OPTION_ORTHO, OPTION_BESSEL and OPTION_ELLIPTIC,
    // which gate the matching case labels in softmenus.c's savedspace()
    // strike-out helper. They are three separate options, and the DM42 packages
    // do not drop them together, so they cannot share one flag. Default false
    // (host / DMCP5 keep all three).
    strip_ortho: bool = false,
    strip_bessel: bool = false,
    strip_elliptic: bool = false,
    // The board this object is compiled for, set by the caller that builds for
    // it. DMCP_BUILD selects the backToSystem error tails and drops the PC-only
    // allocation tracking; OLD_HW selects the static-array layout of
    // freeMemoryRegions.
    board: build_common.Board = .host,
    // The kind of executable this object is linked into, set by the caller;
    // see build_common.Linkage.
    linkage: build_common.Linkage = .product,
    // SIM_DM42_RAM: a simulator built with the memory of the DM42. Set by the
    // caller that builds t47dm42; false everywhere else.
    sim_dm42_ram: bool = false,
    // T47: the simulator built as upstream's `make t47` builds it, with -DT47,
    // whose defines.h block undefines MONITOR_IRPRINT and VERBOSE_MINIMUM.
    // Every other macro that block names is already off in a simulator. Set by
    // the callers that build t47 and t47dm42; false everywhere else.
    t47: bool = false,
    // OPTION_ELEC gates the ELEC functions (fnJM body in c47Extensions/jm.c).
    // Upstream defines.h enables it by default and #undef's it for some DM42
    // packages (build/firmware.zig's dm42Package table); DMCP5 keeps it.
    // Defaults true to match a host build.
    option_elec: bool = true,
    // CALCMODEL selects the firmware/sim model the way upstream's compile-time
    // -DCALCMODEL does: it seeds the calcModel global (c47.c) so isR47FAM() and
    // the early startup render (window title, keyboard layout) are correct
    // BEFORE c47-gtk.c re-sets calcModel after restore, and it picks the model's
    // softmenu tables. USER_C47 = 46 (the C47 sim and firmware, and the testSuite
    // default), USER_R47 = 66 (the R47 sim and firmware).
    calcmodel: u8 = 46,
    // IR_PRINTING gates the IR printer paths (printViewAview / printInputPrompt
    // in display.c's fnView/fnAview/fnPrompt). Upstream defines.h enables it by
    // default and #undef's it for some DM42 packages (build/firmware.zig's
    // dm42Package table); DMCP5 (NEW_HW) and host keep it. Defaults true (host).
    ir_printing: bool = true,
    // OPTION_VECTOR gates the 2D/3D vector display special-case in display.c's
    // real34MatrixToDisplayString and the VECTOR menu entries. Upstream enables
    // it by default and #undef's it in the block common to DMCP packages 1-4,
    // so no DM42 package has it; DMCP5 and host do. Defaults true (host).
    option_vector: bool = true,
    // OPTION_SAMPLEPGMS gates loading res/testPgms into program memory on RESET.
    // Upstream enables it by default and #undef's it for NEW_HW and again for
    // packages 1-4, so no DMCP build has it. Defaults true (host), where the
    // load is still gated at runtime on the loadTestPrograms command-line flag.
    option_samplepgms: bool = true,
    // OPTION_EIGEN gates EIGVAL, EIGVEC, M.QR and MSQRT. Upstream enables it by
    // default and #undef's it for some DM42 packages (build/firmware.zig's
    // dm42Package table); DMCP5 and host keep it. Defaults true (host).
    option_eigen: bool = true,
    // OPTION_XFN_1000 gates the 1000-digit XFN surface the frontier owners see:
    // the menu_XFN softkeys, the matching items-table entries and the saved-state
    // gate. Upstream enables it by default and #undef's it in the block
    // common to DMCP packages 1-4, so no DM42 package has it; DMCP5 and host do.
    // Defaults true (host).
    option_xfn_1000: bool = true,
    // OPTION_SLVP_POLY gates the SLVP softkey and its savedspace() strike-out.
    // It is set per DM42 package, from build/firmware.zig's dm42Package table.
    // Defaults true (host).
    option_slvp_poly: bool = true,
    // OPTION_INFSUMS gates the infinity-sum items; the plain programmable sum and
    // product stay either way. Every target z47 builds defines it: the block
    // common to the DM42 packages keeps it. Defaults true (host).
    option_infsums: bool = true,
    // OPTION_EML gates EML, e^Y - Ln X: without it the item binds itemToBeCoded and
    // carries CAT_NONE. Every target z47 builds defines it: the block common to the
    // DM42 packages keeps it. Defaults true (host).
    option_eml: bool = true,
    // OPTION_CSOLVE gates CSOLVE, a complex root of a program: without it the item
    // binds itemToBeCoded and carries CAT_NONE. Every target z47 builds defines it:
    // the block common to the DM42 packages keeps it. Defaults true (host).
    option_csolve: bool = true,
    // OPTION_STRUCTURED_PGM gates the STRUCT programming set: IF/ELSE/ENDIF,
    // DO/WHILE/ENDDO, REPEAT/UNTIL, FOR/NEXT, VALID and CLSTRUC. It is set per DM42
    // package, from build/firmware.zig's dm42Package table: the items exist in
    // every build, but without the option they only report that the hardware cannot
    // run them. Defaults true (host). OPTION_STRUCT_INDENT, which structured.h
    // defines inside the same guard, is this option: PEM and the exported listing
    // indent a structure's body exactly when the structures are compiled in.
    option_structured_pgm: bool = true,
    // OPTION_ALGDEP gates the algebraic number identification pair, x->POLY and
    // V->SUM=0: the two items bind fnAlgdep and fnLindep and carry CAT_FNCT, the
    // POLY menu shows them, savedspace() strikes them out without it, and the
    // display draws the recovered polynomial on the X line. Same "common to
    // packages 1-4" block again, so the same per-target answer. Defaults true (host).
    option_algdep: bool = true,
    // OPTION_TVM_AMORT gates menu_AMORT and screen.c's amort temporary-information
    // lines. It is set per DM42 package, from build/firmware.zig's dm42Package
    // table; DMCP5 and host keep it. Defaults true (host).
    option_tvm_amort: bool = true,
    // OPTION_MX_SHOW gates the enhanced matrix SHOW pages: 11 rows instead of 9,
    // the rolled out one-element-per-line page, the laid flat page for a wide
    // vector, 34 digits instead of 15, the user's own format instead of ALL, and
    // the per-line SIG fit. Same "common to packages 1-4" block as the options
    // above, so the same per-target answer. Defaults true (host).
    option_mx_show: bool = true,
    // OPTION_LP_DP_TIMING gates LP% and DP%, the getter/setter pairs that scale the
    // long-press and double-press timeouts. Without it the four items bind
    // itemToBeCoded and carry CAT_NONE, and every timer keeps its nominal delay.
    // Every target z47 builds defines it. Defaults true (host).
    option_lp_dp_timing: bool = true,
    // OPTION_ATEXT gates ATEXT, which draws the string in a register from the
    // PIXEL position, and the GRMOD pixel operation that string drawing takes on
    // while ATEXT runs. Every target z47 builds defines it. Defaults true (host).
    option_atext: bool = true,
    // OPTION_ATEXT_FONTS gates GRFNT and GRFNT#, the font ATEXT draws with, and the
    // graFont setting they hold: its TI line, its config, state-file and backup
    // round trips. Every target z47 builds defines it. defines.h undefines it
    // without OPTION_ATEXT, and addBuildOptions applies that rule. Defaults true
    // (host).
    option_atext_fonts: bool = true,
    // OPTION_DRG_CFG gates the DRG menu: A.DEG to A.MULπ choose the angular units
    // DRG steps through, NIMDRG lets DRG choose the unit of the number being
    // entered and leave the entry open, and A.AUTO makes the unit DRG lands on the
    // angular mode. It also gates the drgConfig byte that holds those choices and
    // its config, state-file and backup round trips. Every target z47 builds
    // defines it. Defaults true (host).
    option_drg_cfg: bool = true,
    // OPTION_EEX_PREFIX gates the SI prefix menu (EEXPFX) that a long press of EEX
    // opens during number entry, and the centi, deci, deca and hecto items on it.
    // Every target z47 builds defines it. Defaults true (host).
    option_eex_prefix: bool = true,
};

fn manifestContainsPath(manifest: []const u8, needle: []const u8) bool {
    var lines = std.mem.tokenizeAny(u8, manifest, "\r\n");
    while (lines.next()) |line_raw| {
        const line = std.mem.trim(u8, line_raw, " \t");
        if (line.len == 0 or line[0] == '#') {
            continue;
        }
        if (std.mem.eql(u8, line, needle)) {
            return true;
        }
    }
    return false;
}

fn addRuntimeObject(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name_prefix: []const u8,
    options: RuntimeObjectOptions,
) *std.Build.Step.Compile {
    const root_module = b.createModule(.{
        .root_source_file = b.path("src/frontier.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .strip = options.strip,
        .unwind_tables = options.unwind_tables,
        .stack_protector = options.stack_protector,
        .stack_check = options.stack_check,
        .omit_frame_pointer = options.omit_frame_pointer,
        .error_tracing = options.error_tracing,
    });

    // L1 shared ABI bindings: single source of truth for the C
    // numeric layouts + typed constant-blob accessors, imported as `@import("abi")`.
    const abi_module = b.createModule(.{
        .root_source_file = b.path("src/abi/types.zig"),
        .target = target,
        .optimize = optimize,
    });
    root_module.addImport("abi", abi_module);
    // The DMCP ROM function table and system data block, the same registered
    // module the state owners import. Its rtc_read and rtc_write take abi's
    // dt_t and tm_t, which the date and time owners call.
    const dmcp_rom_module = build_common.addDmcpRomModule(b, target, optimize, options.board);
    dmcp_rom_module.addImport("abi", abi_module);
    root_module.addImport("dmcp_rom", dmcp_rom_module);

    addBuildOptions(b, root_module, options);

    const runtime_obj = b.addObject(.{
        .name = b.fmt("{s}-frontier-root", .{name_prefix}),
        .root_module = root_module,
    });
    // One section per global so --gc-sections can drop what this build's feature
    // stripping left unreferenced, and so LLVM's GlobalMerge stops padding
    // unrelated globals into shared blobs. Worth ~570 bytes of .bss, which the
    // DM42's 8Kb SRAM2 budget needs; the .rodata split it also causes costs
    // flash, which only the DM42 is tight on and which stubbing newlib's stdio
    // has since paid for.
    runtime_obj.link_data_sections = true;
    if (options.coverage) {
        runtime_obj.use_llvm = true;
        runtime_obj.sanitize_coverage_trace_pc_guard = true;
    }
    return runtime_obj;
}

/// Register `frontier_build_options` on a module rooted anywhere in the frontier
/// owner tree. Every option the tree reads is added here unconditionally, so a
/// module that compiles a subset of the owners (a parity harness) is given the
/// same option set as the product object and an owner never has to cope with an
/// option being absent.
pub fn addBuildOptions(
    b: *std.Build,
    module: *std.Build.Module,
    options: RuntimeObjectOptions,
) void {
    const build_options = b.addOptions();
    build_options.addOption(bool, "strip_16", options.strip_16);
    build_options.addOption(bool, "strip_17", options.strip_17);
    build_options.addOption(bool, "strip_17b", options.strip_17b);
    build_options.addOption(bool, "strip_17c", options.strip_17c);
    build_options.addOption(bool, "option_dist_norml", options.option_dist_norml);
    build_options.addOption(bool, "option_dist_t", options.option_dist_t);
    build_options.addOption(bool, "option_dist_logis", options.option_dist_logis);
    build_options.addOption(bool, "option_dist_cauch", options.option_dist_cauch);
    build_options.addOption(bool, "option_dist_weibl", options.option_dist_weibl);
    build_options.addOption(bool, "option_dist_expon", options.option_dist_expon);
    build_options.addOption(bool, "option_dist_chi2", options.option_dist_chi2);
    build_options.addOption(bool, "option_dist_binom", options.option_dist_binom);
    build_options.addOption(bool, "option_dist_f", options.option_dist_f);
    build_options.addOption(bool, "option_dist_geom", options.option_dist_geom);
    build_options.addOption(bool, "option_dist_hyper", options.option_dist_hyper);
    build_options.addOption(bool, "option_dist_nbin", options.option_dist_nbin);
    build_options.addOption(bool, "option_dist_poiss", options.option_dist_poiss);
    build_options.addOption(bool, "option_dist_prto", options.option_dist_prto);
    build_options.addOption(bool, "option_dist_gev", options.option_dist_gev);
    build_options.addOption(bool, "option_dist_unfm", options.option_dist_unfm);
    build_options.addOption(bool, "strip_15", options.strip_15);
    build_options.addOption(bool, "strip_21_hp35", options.strip_21_hp35);
    build_options.addOption(bool, "strip_ortho", options.strip_ortho);
    build_options.addOption(bool, "strip_bessel", options.strip_bessel);
    build_options.addOption(bool, "strip_elliptic", options.strip_elliptic);
    // The testSuite build forces EXTRA_INFO_ON_CALC_ERROR to 0, as the firmware
    // does. Left in, the hints would write the shared errorMessage buffer and
    // print on paths the C oracle compiles out.
    build_options.addOption(bool, "extra_info_on_calc_error", build_common.extraInfoOnCalcError(options.board, options.linkage));
    // EXTRA_FILE_CHECKS: config.c's item number bounds and their callers.
    build_options.addOption(bool, "extra_file_checks", build_common.extraFileChecks(options.board));
    // SERIAL_CONSOLE_AVAILABLE: the serial console owner and the main loop take
    // the console port only in a build that has one.
    build_options.addOption(bool, "serial_console", build_common.serialConsoleAvailable(options.board, options.linkage));
    build_options.addOption(bool, "dmcp_build", options.board.isDmcp());
    build_options.addOption(bool, "old_hw", options.board.isOldHw());
    build_options.addOption(bool, "glyph_row_table", !options.board.isOldHw());
    // RAM_SIZE_IN_BLOCKS, MAX_FREE_REGIONS and MAX_ALLOCATED_REGIONS, from
    // defines.h.
    const calculator_memory: build_common.Memory = .of(options.board, options.sim_dm42_ram);
    build_options.addOption(u16, "ram_size_in_blocks", calculator_memory.sizeInBlocks(b));
    build_options.addOption(u16, "max_free_regions", calculator_memory.maxFreeRegions(b));
    build_options.addOption(u16, "max_allocated_regions", calculator_memory.maxAllocatedRegions(b));
    build_options.addOption(bool, "option_elec", options.option_elec);
    build_options.addOption(u8, "calcmodel", options.calcmodel);
    build_options.addOption(bool, "ir_printing", options.ir_printing);
    build_options.addOption(bool, "option_vector", options.option_vector);
    build_options.addOption(bool, "option_samplepgms", options.option_samplepgms);
    build_options.addOption(bool, "option_eigen", options.option_eigen);
    build_options.addOption(bool, "option_xfn_1000", options.option_xfn_1000);
    build_options.addOption(bool, "option_slvp_poly", options.option_slvp_poly);
    build_options.addOption(bool, "option_infsums", options.option_infsums);
    build_options.addOption(bool, "option_eml", options.option_eml);
    build_options.addOption(bool, "option_csolve", options.option_csolve);
    build_options.addOption(bool, "option_structured_pgm", options.option_structured_pgm);
    build_options.addOption(bool, "option_algdep", options.option_algdep);
    build_options.addOption(bool, "option_unit_algebra", build_common.unitAlgebra(options.board, options.linkage));
    build_options.addOption(bool, "option_tvm_amort", options.option_tvm_amort);
    build_options.addOption(bool, "option_mx_show", options.option_mx_show);
    build_options.addOption(bool, "option_lp_dp_timing", options.option_lp_dp_timing);
    build_options.addOption(bool, "option_atext", options.option_atext);
    build_options.addOption(bool, "option_atext_fonts", options.option_atext_fonts and options.option_atext);
    build_options.addOption(bool, "option_drg_cfg", options.option_drg_cfg);
    build_options.addOption(bool, "option_eex_prefix", options.option_eex_prefix);
    // Passed in by whoever also hands the C sources -DTESTSUITE_BUILD, so the Zig
    // owners and the C half of the same executable agree on which build this is:
    // fnSNAP freezes the clock the date/time formatters read, and RESET loads the
    // sample programs. Derived from the target NAME before, which silently left
    // every full-core harness -- all of which define the macro for their C -- on
    // the product's answer.
    build_options.addOption(bool, "is_testsuite_build", options.linkage == .testsuite);
    // MONITOR_IRPRINT and VERBOSE_MINIMUM, as defines.h leaves them: both
    // defined, both undefined under T47, and VERBOSE_MINIMUM undefined under
    // TESTSUITE_BUILD as well. Every site also tests PC_BUILD, which the owners
    // read from dmcp_build.
    build_options.addOption(bool, "monitor_irprint", !options.t47);
    build_options.addOption(bool, "verbose_minimum", !options.t47 and options.linkage != .testsuite);

    // versionStr / versionStr2: assembled here the same way generated.zig builds
    // version.h, so the ported owner needs no C preprocessor stamp.
    // STD_SPACE_3_PER_EM = "\xa0\x04" (fonts.h). VERSION1 is read from the pinned
    // defines.h. compile_date stands in for __DATE__ and so
    // must keep its exact "Mmm dd yyyy" shape with the day space-padded to two
    // columns (date %e, not %-d): the owner reproduces versionDateStr by
    // indexing those eleven columns.
    const sp3 = "\xa0\x04";
    const modeltext = if (options.calcmodel == 66) "R47" else "C47";
    const version1 = build_common.upstreamVersion1(b);
    const stamp = build_common.versionStamp(b);
    const version_str = b.fmt("  {s} {s}.", .{ modeltext, stamp.string(b, sp3) });
    // screen.c: PC_BUILD says Sim, TWO_FILE_PGM (the DM42, OLD_HW) says QSPI,
    // and DMCP5, which has no TWO_FILE_PGM, says No QSPI.
    const sim_or_qspi = switch (options.board) {
        .host => "Sim",
        .dmcp => "QSPI",
        .dmcp5 => "No QSPI",
    };
    const version_str2 = b.fmt("  {s} {s} {s}, dd ", .{ modeltext, sim_or_qspi, version1 });
    build_options.addOption([]const u8, "version_str", version_str);
    build_options.addOption([]const u8, "version_str2", version_str2);
    // versionStrX: what VERS leaves in X.
    build_options.addOption([]const u8, "version_str_x", b.fmt("{s} {s} SHA {s}", .{ modeltext, version1, stamp.short() }));
    // VERSION1 and VERSION_SHORT for the CAT sequence header, as version.h
    // defines VERSION_SHORT.
    build_options.addOption([]const u8, "version1", version1);
    build_options.addOption([]const u8, "version_short", stamp.short());
    build_options.addOption([]const u8, "compile_date", stamp.compile_date);

    module.addOptions("frontier_build_options", build_options);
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
        .frontier_root = addRuntimeObject(b, target, optimize, name_prefix, options),
    };
}

pub fn filterCoreSources(b: *std.Build, core_sources: [][]const u8) ![][]const u8 {
    var filtered = try std.ArrayList([]const u8).initCapacity(b.allocator, core_sources.len);
    errdefer filtered.deinit(b.allocator);

    for (core_sources) |source| {
        if (manifestContainsPath(replaced_core_sources_manifest, source)) {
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
    coverage: bool,
    linkage: build_common.Linkage,
    t47: bool,
    sim_dm42_ram: bool,
) void {
    const runtime_object = addRuntimeObject(b, target, optimize, name_prefix, .{ .calcmodel = calcmodel, .coverage = coverage, .linkage = linkage, .t47 = t47, .sim_dm42_ram = sim_dm42_ram });
    module.addObject(runtime_object);
}
