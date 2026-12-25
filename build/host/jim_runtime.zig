// SPDX-License-Identifier: GPL-3.0-only
//! Jim Tcl's API as upstream's T47 DSL calls it, in jim.h's spellings so that a
//! port of src/t47 reads like the C. The functions, types and status codes are
//! jim.h's own, translated by build/tools/translate_c/jim_boundary.h. The
//! functions below are jim.h's macros that are statements or field accesses in
//! C, which translate-c cannot carry: the ones the DSL uses and the ones they
//! expand to. Each does what its jim.h definition does.
const jim_h = @import("jim_h");

pub const Jim_Interp = jim_h.Jim_Interp;
pub const Jim_Obj = jim_h.Jim_Obj;
pub const Jim_CmdProc = jim_h.Jim_CmdProc;
pub const Jim_DelCmdProc = jim_h.Jim_DelCmdProc;

pub const JIM_OK = jim_h.JIM_OK;
pub const JIM_ERR = jim_h.JIM_ERR;
pub const JIM_NONE = jim_h.JIM_NONE;

pub const Jim_CreateInterp = jim_h.Jim_CreateInterp;
pub const Jim_FreeInterp = jim_h.Jim_FreeInterp;
pub const Jim_RegisterCoreCommands = jim_h.Jim_RegisterCoreCommands;
pub const Jim_InitStaticExtensions = jim_h.Jim_InitStaticExtensions;
pub const Jim_CreateCommand = jim_h.Jim_CreateCommand;
pub const Jim_Eval = jim_h.Jim_Eval;
pub const Jim_EvalFile = jim_h.Jim_EvalFile;
pub const Jim_NewStringObj = jim_h.Jim_NewStringObj;
pub const Jim_NewIntObj = jim_h.Jim_NewIntObj;
pub const Jim_FreeObj = jim_h.Jim_FreeObj;
pub const Jim_String = jim_h.Jim_String;
pub const Jim_GetString = jim_h.Jim_GetString;
pub const Jim_SetResultFormatted = jim_h.Jim_SetResultFormatted;
pub const Jim_GetVariableStr = jim_h.Jim_GetVariableStr;
pub const Jim_IsList = jim_h.Jim_IsList;
pub const Jim_ListLength = jim_h.Jim_ListLength;
pub const Jim_ListIndex = jim_h.Jim_ListIndex;
pub const Jim_GetWide = jim_h.Jim_GetWide;
/// Takes a `long *`, 32 bits on Windows, as it is in upstream's Windows build.
pub const Jim_GetLong = jim_h.Jim_GetLong;

/// `++(objPtr)->refCount`.
pub fn Jim_IncrRefCount(obj: *Jim_Obj) void {
    obj.refCount += 1;
}

/// The last reference frees the object.
pub fn Jim_DecrRefCount(interp: *Jim_Interp, obj: *Jim_Obj) void {
    obj.refCount -= 1;
    if (obj.refCount <= 0) Jim_FreeObj(interp, obj);
}

/// Takes the new result's reference before releasing the old one, so setting
/// the result to the object that already holds it keeps it alive.
pub fn Jim_SetResult(interp: *Jim_Interp, obj: *Jim_Obj) void {
    Jim_IncrRefCount(obj);
    Jim_DecrRefCount(interp, interp.result);
    interp.result = obj;
}

/// A new string object as the result; `len` -1 measures `s` up to its terminator.
pub fn Jim_SetResultString(interp: *Jim_Interp, s: [*:0]const u8, len: c_int) void {
    Jim_SetResult(interp, Jim_NewStringObj(interp, s, len));
}

/// An integer object as the result.
pub fn Jim_SetResultInt(interp: *Jim_Interp, value: jim_h.jim_wide) void {
    Jim_SetResult(interp, Jim_NewIntObj(interp, value));
}

pub fn Jim_GetResult(interp: *Jim_Interp) *Jim_Obj {
    return interp.result;
}

/// The private data the running command was created with.
pub fn Jim_CmdPrivData(interp: *Jim_Interp) ?*anyopaque {
    return interp.cmdPrivData;
}
