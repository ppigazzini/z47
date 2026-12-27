// SPDX-License-Identifier: GPL-3.0-only
const abi = @import("abi");
const std = @import("std");
const header_owned = @import("calc_state_header.zig");
const policy_owned = @import("calc_state_policy.zig");
const runtime = @import("calc_state_runtime.zig");
const codec = @import("calc_state_register_codec.zig");
const restore_owned = @import("calc_state_restore.zig");
const calc_state = @import("calc_state.zig"); // intra-object Zig-to-Zig
const build_options = @import("calc_state_build_options");

// EXTRA_FILE_CHECKS: the item numbers a state or data file supplies are bounded.
const extra_file_checks: bool = build_options.extra_file_checks;
extern fn boundItemNumbers() void; // config.c, under EXTRA_FILE_CHECKS

// --- Data-file (register import) primitives ---
extern fn ioFileOpen(path: c_int, mode: c_int) c_int;
extern fn ioFileClose() void;
extern fn show_warning(string: [*c]u8) void;
const refreshScreen = abi.host.requestRefresh; // routed through the host-callback boundary
extern fn showHideHourGlass() void;
extern fn displayCalcErrorMessage(error_code: u8, errMessageRegisterLine: i16) void;
extern fn sprintf(str: [*c]u8, format: [*c]const u8, ...) c_int;
extern var screenUpdatingMode: u8;
extern var temporaryInformation: u8;
extern var hourGlassIconEnabled: bool;

const ioPathRegImport: c_int = 14;
const ioModeRead: c_int = 0;
const SCRUPD_AUTO: u8 = 0x00;
const TI_DATA_LOADED: u16 = 143;
const ERROR_CANNOT_READ_FILE: u8 = 35;
const ERROR_INVALID_CORRUPTED_DATA: u8 = 18;
const ERROR_RAM_FULL: u8 = 11;
const ERROR_REPACK_RAM: u8 = 78;
const ERROR_INVALID_INTEGER_INPUT: u8 = 9;
const ERROR_OUT_OF_RANGE: u8 = 8;
extern fn serialConsoleApply() void;
const TI_NO_INFO: u8 = 0;
const ERR_REGISTER_LINE: i16 = 102; // REGISTER_Z
const REGISTER_X_LINE: i16 = 100;
const CONFIRMED: u16 = 9877; // items.h: confirmation for RESET, CLPALL, CLALL

// Post-restore program-memory screen (manage.c owner, shell object).
extern fn programMemoryHasOverlongLabelName(step: [*c]u8) bool;
extern fn fnClPAll(confirmation: u16) void;
// registers.c's companion to updateShortIntegerMasks. Owned by the
// register-metadata owner (registers_compat_exports.zig); c43 calls the two
// together at both load exits.
pub extern fn clampShortIntegerRegistersToWordSize() void;
extern var beginOfProgramMemory: [*c]u8;

pub fn doSave(save_type: u16) void {
    runtime.showSavingStatus();

    if (runtime.checkPower()) {
        return;
    }

    const ret = runtime.openSave(save_type);
    if (ret != runtime.FILE_OK) {
        if (ret == runtime.FILE_CANCEL) {
            return;
        }

        runtime.displayWriteError();
        return;
    }

    // The busy indicator is raised only once the file is open -- a cancelled or
    // refused save never shows it -- and dropped again after the file is closed,
    // unconditionally, so a save also clears an hourglass a caller left raised.
    hourGlassIconEnabled = true;
    showHideHourGlass();

    runtime.writeSaveSections();

    runtime.closeFile();

    hourGlassIconEnabled = false;
    runtime.temporaryInformation = runtime.TI_SAVED;
}

pub fn doLoad(load_mode: u16, s: u16, n: u16, d: u16, load_type: u16) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    runtime.resetLoadContext();

    const ret = runtime.openLoad(load_type);
    if (ret != runtime.FILE_OK) {
        if (ret == runtime.FILE_CANCEL) {
            return;
        }

        runtime.displayReadError();
        return;
    }

    calc_state.startRestore();
    runtime.forClearLoops(); // a state file carries no running FOR structure

    if (load_mode == runtime.LM_ALL) {
        runtime.unwindAllSubroutines();
    }

    const header = header_owned.parseSaveFileRevision();
    const enable_load = policy_owned.canEnableLoad(load_mode, load_type, header.loaded_version);
    // An entry that did not fit the pool is skipped. The RAM full it raised is
    // reported once the load ends, since NAMED_VARIABLES clears lastErrorCode.
    var ramFull = false;
    var repackRam = false;
    if (enable_load) {
        const allow_user_keys = runtime.allowUserKeys(header.saved_calc_model);
        // restoreOneSection() only returns false at END_CONFIG, which a file that
        // stops short -- truncated, or with a count that swallowed its last section --
        // never reaches: every further call then reads an empty section name, matches
        // nothing and returns true. Loop on ioEof() as well, as doLoadDataFile() does.
        while (runtime.ioEof() == 0 and runtime.restoreOneSection(load_mode, s, n, d, allow_user_keys)) {
            ramFull = ramFull or runtime.lastErrorCode == ERROR_RAM_FULL;
            repackRam = repackRam or runtime.lastErrorCode == ERROR_REPACK_RAM;
            if ((ramFull or repackRam) and load_mode == runtime.LM_PROGRAMS) { // the programs did not fit: the equations in memory are not replaced
                break;
            }
        }

        // Menu items renumbered into one block: move the stored menu links. This
        // covers LOADR and LOADV too, which restore a Conf register.
        if (header.loaded_version < 10000028) restore_owned.convertOldMenuNumbers();
        if (comptime extra_file_checks) boundItemNumbers();

        runtime.fixupR47ShiftKeys();

        // The register section precedes shortIntegerWordSize in the file and the
        // file stores neither mask, so rederive both from the loaded word size
        // (config.c updateShortIntegerMasks) before any later short-integer op,
        // then clamp every short-integer register to it so no out-of-range bits
        // survive the load. Upstream calls the two together here.
        runtime.updateShortIntegerMasks();
        clampShortIntegerRegistersToWordSize();
    }

    runtime.lastErrorCode = runtime.ERROR_NONE;
    runtime.previousErrorCode = runtime.lastErrorCode;
    if (repackRam) {
        displayCalcErrorMessage(ERROR_REPACK_RAM, ERR_REGISTER_LINE);
    } else if (ramFull) {
        displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
    } else if (calc_state.shortIntegerRefused) {
        displayCalcErrorMessage(ERROR_INVALID_INTEGER_INPUT, ERR_REGISTER_LINE);
    } else if (calc_state.matrixRefused) {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }

    // The PROGRAMS section is applied in place, so a file claiming a label name longer than MAX_LABEL_NAME_LENGTH leaves nothing to roll back to.
    // Clear the program area to an empty .END. and report the file as corrupt. fnClPAll also removes all XEQ key assignments, the right scope once every label is gone.
    if (enable_load and (load_mode == runtime.LM_ALL or load_mode == runtime.LM_PROGRAMS) and
        programMemoryHasOverlongLabelName(beginOfProgramMemory))
    {
        fnClPAll(CONFIRMED);
        displayCalcErrorMessage(ERROR_INVALID_CORRUPTED_DATA, ERR_REGISTER_LINE);
    }

    runtime.closeFile();
    runtime.restartPostLoadTimers();
    policy_owned.setPostLoadTemporaryInformation(load_mode, load_type, header.loaded_version);
    if (runtime.lastErrorCode != runtime.ERROR_NONE) {
        runtime.temporaryInformation = TI_NO_INFO; // the error is displayed instead of the confirmation
    }
    runtime.cachedDynamicMenu = 0;
    if (load_mode == runtime.LM_ALL or load_mode == runtime.LM_SYSTEM_STATE) {
        serialConsoleApply(); // S.CON and S.MOD of the loaded state
    }
}

// Load a register data file (DATA_FILE format) written by doSaveDataFile.
// Faithful port of saveRestoreCalcState.c doLoadDataFile: validate the two
// header lines, then replay each section via restoreOneSection until EOF.
// restoreOneSection only returns false after SYSTEM_STATE (absent from data
// files), so the loop is driven by ioEof() instead.
pub fn doLoadDataFile(load_mode: u16, s: u16, n: u16, d: u16) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    const ret = ioFileOpen(ioPathRegImport, ioModeRead);
    if (ret != runtime.FILE_OK) {
        if (ret == runtime.FILE_CANCEL) {
            screenUpdatingMode = SCRUPD_AUTO;
            refreshScreen(2998);
            return;
        } else {
            displayCalcErrorMessage(ERROR_CANNOT_READ_FILE, ERR_REGISTER_LINE);
            return;
        }
    }

    hourGlassIconEnabled = true;
    showHideHourGlass();

    calc_state.startRestore();
    codec.dataFileMode = true; // accept compact complex form / free-form matrix whitespace

    var line: [4000]u8 = undefined;
    runtime.readLine(line[0..]); // line 1 must be "DATA_FILE_REVISION"
    if (!runtime.lineEquals(line[0..], "DATA_FILE_REVISION")) {
        abi.fmtBufZ(line[0..4000], " \nThis is not a C47/R47 data file\n \nIt will not be loaded.", .{});
        show_warning(&line[0]);
        codec.dataFileMode = false;
        ioFileClose();
        return;
    }
    runtime.readLine(line[0..]); // line 2 must be exactly "0"
    if (!runtime.lineEquals(line[0..], "0")) {
        abi.fmtBufZ(line[0..4000], " \n   !!! Data file revision not supported !!!\nNot compatible with current version\n \nIt will not be loaded.", .{});
        show_warning(&line[0]);
        codec.dataFileMode = false;
        ioFileClose();
        return;
    }

    // A data file without a version line pair is treated as written by the
    // current version; the C47/R47_data_file_00 branch in restoreOneSection
    // overrides this when the pair is present, so version-gated content -- the
    // Conf register descriptor -- is judged on the writing firmware's version
    // rather than on whatever the last state load happened to leave behind.
    runtime.setLoadedVersion(runtime.configFileVersion());

    while (runtime.ioEof() == 0) {
        _ = runtime.restoreOneSection(load_mode, s, n, d, false);
    }

    // Menu items renumbered into one block: a data file is written with the Conf
    // register descriptor, so its stored menu links move too.
    if (runtime.getLoadedVersion() < 10000028) restore_owned.convertOldMenuNumbers();
    if (comptime extra_file_checks) boundItemNumbers();

    // Sanitise loaded short integers, as doLoad does. A normal data file carries
    // no word size, so this is a no-op; but a hand-crafted file could include an
    // OTHER_CONFIGURATION_STUFF section that reassigns shortIntegerWordSize
    // without rederiving the mask. Same missing pair as in doLoad above.
    runtime.updateShortIntegerMasks();
    clampShortIntegerRegistersToWordSize();

    codec.dataFileMode = false;
    ioFileClose();
    if (calc_state.shortIntegerRefused) {
        displayCalcErrorMessage(ERROR_INVALID_INTEGER_INPUT, ERR_REGISTER_LINE);
    } else if (calc_state.matrixRefused) {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
    temporaryInformation = if (runtime.lastErrorCode == runtime.ERROR_NONE) @as(u8, TI_DATA_LOADED) else TI_NO_INFO;

    screenUpdatingMode = SCRUPD_AUTO;
    refreshScreen(2999);
}
