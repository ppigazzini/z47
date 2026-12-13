// SPDX-License-Identifier: GPL-3.0-only
// The simulator's file I/O: upstream's c47-gtk/hal/io.c.
const gtk_io_owned = @import("gtk_io.zig");

const STATE_FILE_NAME_VAR_LENGTH: usize = 20;

// A one-shot file name, which the T47 DSL's file commands set. While it is not
// empty, the next file opened takes it in place of the chooser or the default
// name, or SNAP's next screen dump in place of a timestamped one, and clears it.
// io.h declares it as an unsized array.
pub export var _ioFileNameOverride: [@import("abi").C47_PATH_MAX]u8 = @splat(0);

var io_file_handle: ?*anyopaque = null;

extern var fileNameSelected: [STATE_FILE_NAME_VAR_LENGTH]u8;

pub export fn file_selection_screen(
    title: [*c]const u8,
    base_dir: [*c]const u8,
    ext: [*c]const u8,
    disp_save: c_int,
    overwrite_check: c_int,
    data: ?[*]u8,
) callconv(.c) c_int {
    return gtk_io_owned.fileSelectionScreen(title, base_dir, ext, disp_save, overwrite_check, data);
}

pub export fn _ioFileNameFromFilePath(path: c_int, filename: [*c]u8) callconv(.c) c_int {
    return gtk_io_owned.ioFileNameFromFilePath(&_ioFileNameOverride, path, filename);
}

pub export fn ioFileOpen(path: c_int, mode: c_int) callconv(.c) c_int {
    return gtk_io_owned.ioFileOpen(&io_file_handle, &_ioFileNameOverride, path, mode);
}

pub export fn ioFileWrite(buffer: ?*const anyopaque, size: u32) callconv(.c) void {
    gtk_io_owned.ioFileWrite(io_file_handle, buffer, size);
}

pub export fn ioFileRead(buffer: ?*anyopaque, size: u32) callconv(.c) u32 {
    return gtk_io_owned.ioFileRead(io_file_handle, buffer, size);
}

pub export fn ioFileSeek(position: u32) callconv(.c) void {
    gtk_io_owned.ioFileSeek(io_file_handle, position);
}

pub export fn ioFileClose() callconv(.c) void {
    gtk_io_owned.ioFileClose(&io_file_handle);
}

pub export fn ioEof() callconv(.c) c_int {
    return gtk_io_owned.ioEof(io_file_handle);
}

pub export fn show_warning(string: [*c]u8) callconv(.c) void {
    gtk_io_owned.showWarning(string);
}

pub export fn fnDiskInfo(unused_but_mandatory_parameter: u16) callconv(.c) void {
    _ = unused_but_mandatory_parameter;
}
