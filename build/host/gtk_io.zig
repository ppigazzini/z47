// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const opts = @import("host_gtk_options");

const FILE_ERROR: c_int = 0;
const FILE_OK: c_int = 1;
const FILE_CANCEL: c_int = 2;

const SAVE_DIR = "SAVFILES";
const STATE_DIR = "STATE";
const DATA_DIR = "DATA";
const DATA_EXT = ".d47";
const DATA_PATTERN = "*.d47";
const PROGRAMS_DIR = "PROGRAMS";
const ALL_PROGRAMS_SUBDIR = "ALLPGMS";
const LIB_DIR = "LIBRARY";
const LIB_FILE = "C47.dat";
const STATE_PATTERN = "*.s47";
const PROGRAM_PATTERN = "*.p47";
const RTF_PATTERN = "*.rtf";
const PROGRAM_EXT = ".p47";
const RTF_EXT = ".rtf";
const FILENAME_BUFFER_LENGTH: usize = 400;
// defines.h C47_PATH_MAX: what a remembered folder is stored in, what base_dir
// has to hold, and the size of the name ioFileOpen hands the choosers.
const C47_PATH_MAX: usize = @import("abi").C47_PATH_MAX;
// c47.c's PC_BUILD-only chooser folders, one per group of disk functions.
extern var lastFolderData: [C47_PATH_MAX]u8;
extern var lastFolderState: [C47_PATH_MAX]u8;
extern var lastFolderPrograms: [C47_PATH_MAX]u8;

// A running program names the file it loads in register X.
const PGM_RUNNING: u8 = 1;
const REGISTER_X: i16 = 100;
const dtString: u32 = 5;
extern var programRunStop: u8;
extern var headlessMode: bool;
extern fn getRegisterDataType(regist: i16) u32;
extern fn getRegisterDataPointer(regist: i16) [*c]align(4) u8;

// hal/gui.c: runs a call on the GTK thread and returns when it has finished.
extern fn guiRunSync(func: *const fn (data: ?*anyopaque) callconv(.c) void, data: ?*anyopaque) void;

const GTK_FILE_CHOOSER_ACTION_OPEN: c_int = 0;
const GTK_FILE_CHOOSER_ACTION_SAVE: c_int = 1;
const GTK_DIALOG_DESTROY_WITH_PARENT: c_int = 1 << 1;
const GTK_MESSAGE_WARNING: c_int = 1;
const GTK_BUTTONS_OK: c_int = 1;
const GTK_RESPONSE_ACCEPT: c_int = -3;

const IO_PATH_MANUAL_SAVE: c_int = 0;
const IO_PATH_AUTO_SAVE: c_int = 1;
const IO_PATH_PGM_FILE: c_int = 2;
const IO_PATH_TEST_PGMS: c_int = 3;
const IO_PATH_BACKUP: c_int = 4;
const IO_PATH_REG_DUMP: c_int = 5;
const IO_PATH_SAVE_STATE_FILE: c_int = 6;
const IO_PATH_LOAD_STATE_FILE: c_int = 7;
const IO_PATH_SAVE_PROGRAM: c_int = 8;
const IO_PATH_EXPORT_RTF_PROGRAM: c_int = 10;
const IO_PATH_LOAD_PROGRAM: c_int = 11;
const IO_PATH_SAVE_ALL_PROGRAMS: c_int = 12;
const IO_PATH_EXPORT_RTF_ALL_PROGRAMS: c_int = 13;
const IO_PATH_REG_IMPORT: c_int = 14;
const IO_PATH_REG_EXPORT: c_int = 15;

const IO_MODE_READ: c_int = 0;
const IO_MODE_WRITE: c_int = 1;
const IO_MODE_UPDATE: c_int = 2;
const STATE_FILE_NAME_VAR_LENGTH: usize = 20;
const DEFAULT_SAVE_NAME_BUFFER_LENGTH: usize = 7 * 11 + 1;

const USER_C47: u8 = 46;
const USER_R47: u8 = 66;

const SAVE_FILE_C47 = "C47.sav";
const SAVE_FILE_R47 = "R47.sav";
const AUTO_SAVE_FILE_C47 = "C47auto.sav";
const AUTO_SAVE_FILE_R47 = "R47auto.sav";

const gtk_decls = @import("gtk_gui_host_decls.zig");
const GtkWidget = gtk_decls.GtkWidget;
const gtk_window_set_title = gtk_decls.gtk_window_set_title;
const GtkFileChooserNative = opaque {};
const GtkFileFilter = opaque {};

extern fn fopen(filename: [*c]const u8, mode: [*c]const u8) ?*anyopaque;
extern fn fwrite(ptr: ?*const anyopaque, size: usize, nitems: usize, stream: ?*anyopaque) usize;
extern fn fread(ptr: ?*anyopaque, size: usize, nitems: usize, stream: ?*anyopaque) usize;
extern fn fseek(stream: ?*anyopaque, offset: c_long, whence: c_int) c_int;
extern fn fclose(stream: ?*anyopaque) c_int;
extern fn feof(stream: ?*anyopaque) c_int;
extern fn remove(pathname: [*c]const u8) c_int;
extern fn strcpy(dest: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strcat(dest: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strlen(s: [*c]const u8) usize;
extern fn g_get_current_dir() [*c]u8;
extern fn g_free(mem: ?*anyopaque) void;
extern fn g_object_unref(object: ?*anyopaque) void;
extern fn stringToASCII(str: [*c]const u8, ascii: [*c]u8) void;

// GTK's GTK_FILE_CHOOSER, GTK_NATIVE_DIALOG, GTK_WINDOW and GTK_DIALOG casts
// hand back the pointer they are given, so each function is bound at the object
// this owner passes it: the GtkFileChooserNative it creates, or the GtkWidget
// that frmCalc and the message dialog are.
extern fn gtk_file_chooser_native_new(
    title: [*c]const u8,
    parent: ?*GtkWidget,
    action: c_int,
    accept_label: [*c]const u8,
    cancel_label: [*c]const u8,
) ?*GtkFileChooserNative;
extern fn gtk_file_chooser_set_do_overwrite_confirmation(chooser: *GtkFileChooserNative, do_overwrite_confirmation: c_int) void;
extern fn gtk_file_chooser_set_current_folder(chooser: *GtkFileChooserNative, folder: [*c]const u8) c_int;
extern fn gtk_file_chooser_set_current_name(chooser: *GtkFileChooserNative, name: [*c]const u8) void;
extern fn gtk_file_filter_new() ?*GtkFileFilter;
extern fn gtk_file_filter_add_pattern(filter: ?*GtkFileFilter, pattern: [*c]const u8) void;
extern fn gtk_file_chooser_add_filter(chooser: *GtkFileChooserNative, filter: ?*GtkFileFilter) void;
extern fn gtk_native_dialog_run(dialog: *GtkFileChooserNative) c_int;
extern fn gtk_file_chooser_get_filename(chooser: *GtkFileChooserNative) [*c]u8;
extern fn gtk_message_dialog_new(
    parent: ?*GtkWidget,
    flags: c_int,
    message_type: c_int,
    buttons: c_int,
    message_format: [*c]const u8,
    ...,
) ?*GtkWidget;
extern fn gtk_dialog_run(dialog: ?*GtkWidget) c_int;
extern fn gtk_widget_destroy(widget: ?*GtkWidget) void;

extern var fileNameSelected: [STATE_FILE_NAME_VAR_LENGTH]u8;
extern var frmCalc: ?*GtkWidget;
extern var tmpStringLabelOrVariableName: [*c]u8;

fn createDir(path: [*:0]const u8) c_int {
    switch (std.posix.errno(std.posix.system.mkdir(path, 0o775))) {
        .SUCCESS, .EXIST => return 0,
        else => return -1,
    }
}

// hal/io.h:93 declares create_dir for every unit, and softmenus.c's menu dump
// calls it by that name, so the HAL has to publish it and not just use it
// internally. One mkdir level: 0 when the directory was created or already
// existed, -1 otherwise, so a missing parent is an error rather than a
// recursive create.
pub export fn create_dir(dir: [*c]u8) callconv(.c) c_int {
    return createDir(dir);
}

// snprintf(base_dir, C47_PATH_MAX, "%s/" dir, current_dir): the current
// directory and the group's folder, cut at what base_dir holds.
fn populateProgramBaseDir(base_dir: *[C47_PATH_MAX]u8, comptime dir_name: []const u8) c_int {
    const current_dir = g_get_current_dir();
    if (current_dir == null) return FILE_ERROR;
    defer g_free(current_dir);

    _ = std.mem.printSentinel(base_dir, "{s}/" ++ dir_name, .{std.mem.sliceTo(current_dir, 0)}, 0) catch {
        base_dir[C47_PATH_MAX - 1] = 0;
    };
    return FILE_OK;
}

// base_dir "/" X ext, the name of the file a running program loads, from the
// string in register X. A name that does not fit the C47_PATH_MAX bytes of
// ioFileOpen is refused before any byte of it is written.
fn fileNameFromRegisterX(base_dir: [*c]const u8, comptime ext: []const u8, filename: [*c]u8) c_int {
    if (getRegisterDataType(REGISTER_X) != dtString) {
        return FILE_ERROR;
    }
    const dir = std.mem.sliceTo(base_dir, 0);
    const name = std.mem.sliceTo(getRegisterDataPointer(REGISTER_X) + 4, 0); // REGISTER_STRING_DATA: past the strLgIntHeader_t
    if (dir.len + 1 + name.len + ext.len >= C47_PATH_MAX) {
        return FILE_ERROR;
    }
    _ = std.mem.printSentinel(filename[0..C47_PATH_MAX], "{s}/{s}" ++ ext, .{ dir, name }, 0) catch unreachable;
    return FILE_OK;
}

// Keeps the folder part of a chosen file, so the next chooser of that group opens
// where this one was left. Both separators are checked: the GTK build runs on
// Windows too. A name with no separator, or one directly under the root, leaves
// the stored folder alone and the group keeps opening on its default folder.
fn rememberFolder(folder: *[C47_PATH_MAX]u8, filename: [*c]const u8) void {
    const name = std.mem.sliceTo(filename, 0);
    var i = name.len;
    while (i > 0 and name[i - 1] != '/' and name[i - 1] != '\\') : (i -= 1) {}
    if (i > 1 and i <= C47_PATH_MAX) {
        @memcpy(folder[0 .. i - 1], name[0 .. i - 1]);
        folder[i - 1] = 0;
    }
}

fn selectedFileNameSource(filename: [*c]u8) [*c]u8 {
    const length = strlen(filename);
    const min_start = if (length + 1 > STATE_FILE_NAME_VAR_LENGTH)
        length - STATE_FILE_NAME_VAR_LENGTH + 1
    else
        0;

    var start = length;
    while (start > min_start) : (start -= 1) {
        const ch = filename[start - 1];
        if (ch == '/' or ch == '\\' or ch == 0) break;
    }

    return filename + start;
}

// hal/io.h and c47-gtk/hal/io.c name the save files and backup.cfg from the
// compile-time CALCMODEL, never from the layout chosen at run time.
const built_for_r47 = opts.calcmodel == USER_R47;

fn saveFileName() [*c]const u8 {
    return if (built_for_r47) SAVE_FILE_R47 else SAVE_FILE_C47;
}

fn autoSaveFileName() [*c]const u8 {
    return if (built_for_r47) AUTO_SAVE_FILE_R47 else AUTO_SAVE_FILE_C47;
}

fn backupFileName() [*c]const u8 {
    return if (opts.calcmodel == USER_C47) "backup.cfg" else "backupR47.cfg";
}

// The chooser is a GTK dialog, so it runs on the GTK thread, and the calculator
// thread waits for the answer.
const FileSelection = struct {
    title: [*c]const u8,
    base_dir: [*c]const u8,
    ext: [*c]const u8,
    disp_save: c_int,
    overwrite_check: c_int,
    data: ?[*]u8,
    result: c_int,
};
var pendingSelection: FileSelection = undefined;

fn runFileSelectionScreen(unused: ?*anyopaque) callconv(.c) void {
    _ = unused;
    const selection = &pendingSelection;
    selection.result = fileSelectionScreenNow(selection.title, selection.base_dir, selection.ext, selection.disp_save, selection.overwrite_check, selection.data);
}

pub fn fileSelectionScreen(
    title: [*c]const u8,
    base_dir: [*c]const u8,
    ext: [*c]const u8,
    disp_save: c_int,
    overwrite_check: c_int,
    data: ?[*]u8,
) c_int {
    pendingSelection = .{ .title = title, .base_dir = base_dir, .ext = ext, .disp_save = disp_save, .overwrite_check = overwrite_check, .data = data, .result = FILE_ERROR };
    guiRunSync(&runFileSelectionScreen, null);
    return pendingSelection.result;
}

fn fileSelectionScreenNow(
    title: [*c]const u8,
    base_dir: [*c]const u8,
    ext: [*c]const u8,
    disp_save: c_int,
    overwrite_check: c_int,
    data: ?[*]u8,
) c_int {
    // No GUI: frmCalc is null, so no chooser can run and no filename can be
    // produced. Scripts naming their file take the override, not this path.
    // FILE_ERROR, not FILE_CANCEL: callers return quietly on FILE_CANCEL with
    // lastErrorCode at ERROR_NONE, while FILE_ERROR raises their cannot-read or
    // cannot-write error.
    if (headlessMode) {
        std.debug.print("{s}: no file chooser without a GUI; name the file in the script instead (loadst, savest, readp, impreg and expreg all take one)\n", .{std.mem.sliceTo(title, 0)});
        return FILE_ERROR;
    }

    const filename: [*c]u8 = data orelse return FILE_ERROR;
    var untitled: [DEFAULT_SAVE_NAME_BUFFER_LENGTH]u8 = @splat(0);

    _ = strcpy(&untitled, filename);

    const native = gtk_file_chooser_native_new(
        title,
        frmCalc,
        if (disp_save != 0) GTK_FILE_CHOOSER_ACTION_SAVE else GTK_FILE_CHOOSER_ACTION_OPEN,
        if (disp_save != 0) "_Save" else "_Load",
        "_Cancel",
    ) orelse return FILE_ERROR;
    defer g_object_unref(native);

    if (overwrite_check != 0) {
        gtk_file_chooser_set_do_overwrite_confirmation(native, 1);
    }

    _ = gtk_file_chooser_set_current_folder(native, base_dir);
    if (disp_save != 0) {
        gtk_file_chooser_set_current_name(native, &untitled);
    }

    const filter = gtk_file_filter_new();
    if (filter != null) {
        gtk_file_filter_add_pattern(filter, ext);
        gtk_file_chooser_add_filter(native, filter);
    }

    const response = gtk_native_dialog_run(native);
    if (response != GTK_RESPONSE_ACCEPT) {
        return FILE_CANCEL;
    }

    const selected_filename = gtk_file_chooser_get_filename(native);
    if (selected_filename == null) {
        return FILE_ERROR;
    }
    defer g_free(selected_filename);

    const chosen = std.mem.sliceTo(selected_filename, 0);
    const ext_suffix = std.mem.sliceTo(ext + 1, 0);
    // the filename doesn't have the expected extension, or is too short to hold one
    const add_extension = disp_save != 0 and !std.mem.endsWith(u8, chosen, ext_suffix);
    if (chosen.len + @as(usize, if (add_extension) 4 else 0) >= C47_PATH_MAX) { // data is the C47_PATH_MAX bytes of ioFileOpen()
        return FILE_ERROR;
    }
    _ = strcpy(filename, selected_filename);
    if (add_extension) {
        _ = strcat(filename, ext + 1);
    }

    return FILE_OK;
}

pub fn ioFileNameFromFilePath(override: *[C47_PATH_MAX]u8, path: c_int, filename: [*c]u8) c_int {
    var base_dir: [C47_PATH_MAX]u8 = @splat(0);

    // A name set beforehand stands in for the chooser and the default name, once.
    if (override[0] != 0) {
        const name = std.mem.sliceTo(override[0 .. C47_PATH_MAX - 1], 0);
        @memcpy(filename[0..name.len], name);
        @memset(filename[name.len..C47_PATH_MAX], 0);
        @memset(override, 0);
        return FILE_OK;
    }

    switch (path) {
        IO_PATH_MANUAL_SAVE => {
            if (createDir(SAVE_DIR) != 0) return FILE_ERROR;
            _ = strcpy(filename, SAVE_DIR ++ "/");
            _ = strcat(filename, saveFileName());
            return FILE_OK;
        },
        IO_PATH_AUTO_SAVE => {
            if (createDir(SAVE_DIR) != 0) return FILE_ERROR;
            _ = strcpy(filename, SAVE_DIR ++ "/");
            _ = strcat(filename, autoSaveFileName());
            return FILE_OK;
        },
        IO_PATH_PGM_FILE => {
            if (createDir(LIB_DIR) != 0) return FILE_ERROR;
            _ = strcpy(filename, LIB_DIR ++ "/" ++ LIB_FILE);
            return FILE_OK;
        },
        IO_PATH_TEST_PGMS => {
            _ = strcpy(filename, "res/testPgms/testPgms.bin");
            return FILE_OK;
        },
        IO_PATH_BACKUP => {
            _ = strcpy(filename, backupFileName());
            return FILE_OK;
        },
        IO_PATH_REG_DUMP => {
            return FILE_OK;
        },
        IO_PATH_REG_EXPORT, IO_PATH_REG_IMPORT => {
            if (createDir(DATA_DIR) != 0) return FILE_ERROR;
            if (populateProgramBaseDir(&base_dir, DATA_DIR) != FILE_OK) return FILE_ERROR;
            if (lastFolderData[0] != 0) _ = strcpy(&base_dir, &lastFolderData);
            var ret: c_int = 0;
            if (path == IO_PATH_REG_EXPORT) {
                ret = fileSelectionScreen("Export Register/Flag Data File", &base_dir, DATA_PATTERN, 1, 1, filename);
            } else if (programRunStop == PGM_RUNNING) { // Get the program name to load from register X
                ret = fileNameFromRegisterX(&base_dir, DATA_EXT, filename);
            } else {
                ret = fileSelectionScreen("Import Register/Flag Data File", &base_dir, DATA_PATTERN, 0, 0, filename);
            }
            if (ret == FILE_OK) rememberFolder(&lastFolderData, filename);
            return ret;
        },
        IO_PATH_SAVE_STATE_FILE => {
            if (createDir(STATE_DIR) != 0) return FILE_ERROR;
            if (populateProgramBaseDir(&base_dir, STATE_DIR) != FILE_OK) return FILE_ERROR;
            if (lastFolderState[0] != 0) _ = strcpy(&base_dir, &lastFolderState);
            const ret = fileSelectionScreen("Save State File", &base_dir, STATE_PATTERN, 1, 1, filename);
            if (ret == FILE_OK) rememberFolder(&lastFolderState, filename);
            return ret;
        },
        IO_PATH_LOAD_STATE_FILE => {
            if (createDir(STATE_DIR) != 0) return FILE_ERROR;
            if (populateProgramBaseDir(&base_dir, STATE_DIR) != FILE_OK) return FILE_ERROR;
            if (lastFolderState[0] != 0) _ = strcpy(&base_dir, &lastFolderState);
            const ret = fileSelectionScreen("Load State File", &base_dir, STATE_PATTERN, 0, 0, filename);
            if (ret == FILE_OK) rememberFolder(&lastFolderState, filename);
            return ret;
        },
        IO_PATH_SAVE_PROGRAM => {
            if (createDir(PROGRAMS_DIR) != 0) return FILE_ERROR;
            if (populateProgramBaseDir(&base_dir, PROGRAMS_DIR) != FILE_OK) return FILE_ERROR;
            if (lastFolderPrograms[0] != 0 and programRunStop != PGM_RUNNING) _ = strcpy(&base_dir, &lastFolderPrograms);
            stringToASCII(tmpStringLabelOrVariableName, filename);
            const ret = fileSelectionScreen("Save Program File", &base_dir, PROGRAM_PATTERN, 1, 1, filename);
            if (ret == FILE_OK and programRunStop != PGM_RUNNING) rememberFolder(&lastFolderPrograms, filename);
            return ret;
        },
        IO_PATH_EXPORT_RTF_PROGRAM => {
            if (createDir(PROGRAMS_DIR) != 0) return FILE_ERROR;
            if (populateProgramBaseDir(&base_dir, PROGRAMS_DIR) != FILE_OK) return FILE_ERROR;
            if (lastFolderPrograms[0] != 0 and programRunStop != PGM_RUNNING) _ = strcpy(&base_dir, &lastFolderPrograms);
            stringToASCII(tmpStringLabelOrVariableName, filename);
            const ret = fileSelectionScreen("Export Program File RTF", &base_dir, RTF_PATTERN, 1, 1, filename);
            if (ret == FILE_OK and programRunStop != PGM_RUNNING) rememberFolder(&lastFolderPrograms, filename);
            return ret;
        },
        IO_PATH_LOAD_PROGRAM => {
            if (createDir(PROGRAMS_DIR) != 0) return FILE_ERROR;
            if (populateProgramBaseDir(&base_dir, PROGRAMS_DIR) != FILE_OK) return FILE_ERROR;
            if (lastFolderPrograms[0] != 0 and programRunStop != PGM_RUNNING) _ = strcpy(&base_dir, &lastFolderPrograms);
            const ret = if (programRunStop == PGM_RUNNING) // Get the program name to load from register X
                fileNameFromRegisterX(&base_dir, PROGRAM_EXT, filename)
            else
                fileSelectionScreen("Load Program File", &base_dir, PROGRAM_PATTERN, 0, 0, filename);
            if (ret == FILE_OK and programRunStop != PGM_RUNNING) rememberFolder(&lastFolderPrograms, filename);
            return ret;
        },
        IO_PATH_SAVE_ALL_PROGRAMS => {
            if (createDir(PROGRAMS_DIR) != 0) return FILE_ERROR;
            if (createDir(PROGRAMS_DIR ++ "/" ++ ALL_PROGRAMS_SUBDIR) != 0) return FILE_ERROR;
            stringToASCII(tmpStringLabelOrVariableName, filename);
            var filename_all: [FILENAME_BUFFER_LENGTH]u8 = @splat(0);
            _ = strcpy(&filename_all, PROGRAMS_DIR ++ "/" ++ ALL_PROGRAMS_SUBDIR ++ "/");
            _ = strcat(&filename_all, filename);
            _ = strcpy(filename, &filename_all);
            _ = strcat(filename, PROGRAM_EXT);
            return FILE_OK;
        },
        IO_PATH_EXPORT_RTF_ALL_PROGRAMS => {
            if (createDir(PROGRAMS_DIR) != 0) return FILE_ERROR;
            if (createDir(PROGRAMS_DIR ++ "/" ++ ALL_PROGRAMS_SUBDIR) != 0) return FILE_ERROR;
            stringToASCII(tmpStringLabelOrVariableName, filename);
            var filename_all: [FILENAME_BUFFER_LENGTH]u8 = @splat(0);
            _ = strcpy(&filename_all, PROGRAMS_DIR ++ "/" ++ ALL_PROGRAMS_SUBDIR ++ "/");
            _ = strcat(&filename_all, filename);
            _ = strcpy(filename, &filename_all);
            _ = strcat(filename, RTF_EXT);
            return FILE_OK;
        },
        else => return FILE_ERROR,
    }
}

pub fn ioFileOpen(handle: *?*anyopaque, override: *[C47_PATH_MAX]u8, path: c_int, mode: c_int) c_int {
    if (handle.* != null) return FILE_ERROR;

    var filename: [C47_PATH_MAX]u8 = @splat(0);
    _ = strcpy(&filename, "untitled");
    fileNameSelected[0] = 0;

    const ret = ioFileNameFromFilePath(override, path, &filename);
    if (ret != FILE_OK) return ret;

    const filemode: [*c]const u8 = switch (mode) {
        IO_MODE_READ => "rb",
        IO_MODE_WRITE => "wb",
        IO_MODE_UPDATE => "r+b",
        else => return FILE_ERROR,
    };

    handle.* = fopen(&filename, filemode);
    if (handle.* != null) {
        if (mode == IO_MODE_READ) {
            _ = strcpy(&fileNameSelected, selectedFileNameSource(&filename));
        }
        return FILE_OK;
    }
    return FILE_ERROR;
}

pub fn ioFileWrite(handle: ?*anyopaque, buffer: ?*const anyopaque, size: u32) void {
    if (handle) |f| {
        _ = fwrite(buffer, 1, size, f);
    }
}

pub fn ioFileRead(handle: ?*anyopaque, buffer: ?*anyopaque, size: u32) u32 {
    if (handle) |f| {
        return @intCast(fread(buffer, 1, size, f));
    }
    return 0;
}

pub fn ioFileSeek(handle: ?*anyopaque, position: u32) void {
    if (handle) |f| {
        _ = fseek(f, @intCast(position), 0);
    }
}

pub fn ioFileClose(handle: *?*anyopaque) void {
    if (handle.*) |f| {
        _ = fclose(f);
        handle.* = null;
    }
}

pub fn ioEof(handle: ?*anyopaque) c_int {
    if (handle) |f| {
        return feof(f);
    }
    return 1;
}

// The warning showWarning hands the GTK thread, which guiRunSync waits for.
var pendingWarning: [*c]u8 = null;

fn showWarningDialog(unused: ?*anyopaque) callconv(.c) void {
    _ = unused;
    const string = pendingWarning;
    const dialog = gtk_message_dialog_new(
        frmCalc,
        GTK_DIALOG_DESTROY_WITH_PARENT,
        GTK_MESSAGE_WARNING,
        GTK_BUTTONS_OK,
        "%s",
        string,
    ) orelse return;
    gtk_window_set_title(dialog, "Warning");
    _ = gtk_dialog_run(dialog);
    gtk_widget_destroy(dialog);
}

pub fn showWarning(string: [*c]u8) void {
    // No GUI: gtk_dialog_run has no window to run on, so the terminal is the only
    // place a warning can go.
    if (headlessMode) {
        std.debug.print("Warning: {s}\n", .{std.mem.sliceTo(string, 0)});
        return;
    }
    pendingWarning = string;
    guiRunSync(&showWarningDialog, null);
}
