// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors

/**
 * \file dsl.c
 * \brief Jim Tcl-based DSL for calculator control
 */

#include "c47.h"
#include "c47-gtk.h"
#include "value.h"
#include "remote.h"

#if defined(PC_BUILD)

#include "assign.h"
#include "calcMode.h"
#include "keyboard.h"
#include "softmenus.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

// Name of the output file written by --dslcommands
const char *dslOpsFileName = "t47-op-commands.txt";

// Global state - declared in gtkGui.c
extern bool_t scriptingActive;
extern bool_t headlessMode;
extern bool_t dumpDslCmds;

static FILE *dslDumpFile = NULL;

// External declaration for _ioFileNameOverride from hal/io.c
extern char _ioFileNameOverride[C47_PATH_MAX];

// Jim interpreter instance. Not static: hwtest.c's executeHwtest drives it.
Jim_Interp *g_dsl_interpreter = NULL;

// True after asn resolve (itemToBeAssigned may still be ITM_NULL == 0).
static bool_t dslAsnHaveItem = FALSE;

// True while executeHwtest runs, which silences the per-call catalog chatter below. Defined in hwtest.c.
extern bool_t hwtestActive;

// clang-format off
/** runCatalogFunctionByName result codes */
enum {
  CATFN_NOT_FOUND = 0,
  CATFN_OK        = 1,
  CATFN_ERROR     = -1
};
// clang-format on

// =====================================================================
// t47 --remote: the commands that run on the calculator or the simulator at the other end of the port
// =====================================================================

/**
 * Prints the error a remote request left, from its answer "OK <lastErrorCode>", as the calculator shows it.
 */
static void remoteReportError(const char *answer) {
  unsigned code = 0;
  if(sscanf(answer, "OK %u", &code) == 1 && code != ERROR_NONE && code < NUMBER_OF_ERROR_CODES) {
    printf("Remote error %u: %s\n", code, errorMessageOf((uint8_t)code));
  }
}

/**
 * Sends a request, and makes a missing answer or an ERR answer a Jim error.
 */
static const char *remoteShownName = NULL;    // The register, variable or label as the script wrote it, for the errors below

static int remoteCall(Jim_Interp *interp, const char *cmdName, const char *request, char *answer, size_t answerSize, uint32_t timeoutMs) {
  if(!remoteRequest(request, answer, answerSize, timeoutMs)) {
    Jim_SetResultFormatted(interp, "%s: no answer from the remote calculator", cmdName);
    return JIM_ERR;
  }
  if(remoteShownName != NULL && strcmp(answer, "ERR undefined variable") == 0) {   // As the name lookup of this side words them
    Jim_SetResultFormatted(interp, "undefined variable: '%s'", remoteShownName);
    return JIM_ERR;
  }
  if(remoteShownName != NULL && strcmp(answer, "ERR label not found") == 0) {
    Jim_SetResultFormatted(interp, "label not found: '%s'", remoteShownName);
    return JIM_ERR;
  }
  if(strncmp(answer, "ERR", 3) == 0) {
    Jim_SetResultFormatted(interp, "%s: the remote calculator answers %s", cmdName, answer);
    return JIM_ERR;
  }
  return JIM_OK;
}

/**
 * The commands that have no meaning on the remote calculator stop with this error and the reason.
 */
static int remoteRefused(Jim_Interp *interp, const char *cmdName, const char *reason) {
  Jim_SetResultFormatted(interp, "%s: not available with --remote: %s", cmdName, reason);
  return JIM_ERR;
}

/**
 * Runs a catalog item on the remote calculator, by its catalog name and its occurrence among the items of that name.
 */
static int remoteRunItem(Jim_Interp *interp, int16_t index, const char *param, const char *cmdName) {
  char hex[2 * 64 + 1], request[300], answer[300];
  const char *name = indexOfItems[index].itemCatalogName;
  int ordinal = 0;

  if(strlen(name) >= 64) {
    Jim_SetResultFormatted(interp, "%s: the catalog name is too long for a request", cmdName);
    return JIM_ERR;
  }
  for(int16_t i = 1; i <= index; i++) {
    if(strcmp(indexOfItems[i].itemCatalogName, name) == 0) {
      ordinal++;
    }
  }
  remoteHexName(name, hex);
  snprintf(request, sizeof(request), "X %s %d %s", hex, ordinal, param);
  if(remoteCall(interp, cmdName, request, answer, sizeof(answer), REMOTE_PROGRAM_MS) != JIM_OK) {
    return JIM_ERR;
  }
  remoteReportError(answer);
  return JIM_OK;
}

/**
 * Takes the count lines of a value of the remote calculator into TEMP_REGISTER_1: the type and value line, then the elements of a matrix.
 */
static int remoteReadValue(Jim_Interp *interp, unsigned count, const char *cmdName) {
  char line[2048];
  uint32_t elements = 0;

  if(count == 0 || !remoteTypedLine(line, sizeof(line), REMOTE_ANSWER_MS)
     || !typedLineToRegister(TEMP_REGISTER_1, line, &elements) || elements + 1 != count) {
    reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
    Jim_SetResultFormatted(interp, "%s: the remote value did not come whole", cmdName);
    return JIM_ERR;
  }
  for(uint32_t i = 0; i < elements; i++) {
    if(!remoteTypedLine(line, sizeof(line), REMOTE_ANSWER_MS)) {
      reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
      Jim_SetResultFormatted(interp, "%s: a remote matrix element did not come", cmdName);
      return JIM_ERR;
    }
    typedLineToMatrixElement(TEMP_REGISTER_1, i, line);
  }
  return JIM_OK;
}

/**
 * Recalls a register of the remote calculator into TEMP_REGISTER_1: the request R answers with the count of lines of the value. shownName is
 * the register as the script wrote it, for the error of an undefined variable.
 */
static int remoteRecall(Jim_Interp *interp, const char *regist, const char *shownName, const char *cmdName) {
  char request[160], answer[64];
  unsigned count = 0;
  int result;

  snprintf(request, sizeof(request), "R %s", regist);
  remoteShownName = shownName;
  result = remoteCall(interp, cmdName, request, answer, sizeof(answer), REMOTE_ANSWER_MS);
  remoteShownName = NULL;
  if(result != JIM_OK) {
    return JIM_ERR;
  }
  if(sscanf(answer, "OK %u", &count) != 1) {
    Jim_SetResultFormatted(interp, "%s: the remote calculator answers %s", cmdName, answer);
    return JIM_ERR;
  }
  return remoteReadValue(interp, count, cmdName);
}

/**
 * Stores TEMP_REGISTER_1 in a register of the remote calculator: the value line in the request, each matrix element line after the OK of the one before.
 */
static int remoteStore(Jim_Interp *interp, const char *regist, const char *shownName, const char *cmdName) {
  char request[1100], answer[300], element[100], ok[16];
  const char *value;
  const char *type = registerToTypedLine(TEMP_REGISTER_1, &value);
  uint32_t dataType = getRegisterDataType(TEMP_REGISTER_1);
  uint32_t elements = 0;

  if(dataType == dtReal34Matrix || dataType == dtComplex34Matrix) {
    elements = (uint32_t)REGISTER_MATRIX_HEADER(TEMP_REGISTER_1)->matrixRows * REGISTER_MATRIX_HEADER(TEMP_REGISTER_1)->matrixColumns;
  }
  int32_t number;
  if(snprintf(request, sizeof(request), "S %s %s %s", regist, type, value) > 240) {
    // The value is longer than one request line takes, so it follows the request as the parts of a long line after an #L header, at most 230 bytes a part.
    char valueLine[SERCON_JOIN_MAX + 32], part[256];
    int32_t valueLength = snprintf(valueLine, sizeof(valueLine), "%s %s", type, value);
    int32_t parts = (valueLength + 229) / 230;
    if(parts < 2) {
      parts = 2;
    }
    if(parts > SERCON_JOIN_PARTS_MAX || valueLength > SERCON_JOIN_MAX) {
      Jim_SetResultFormatted(interp, "%s: the value is too long for the serial console", cmdName);
      return JIM_ERR;
    }
    snprintf(request, sizeof(request), "S %s #L %d", regist, (int)parts);
    number = remoteSendRequest(request);
    for(int32_t p = 0; p < parts; p++) {
      int32_t from, length;
      if(!remoteTypedLine(ok, sizeof(ok), REMOTE_ANSWER_MS) || strcmp(ok, "OK") != 0) {   // The OK of the header, then of each part but the last
        Jim_SetResultFormatted(interp, "%s: the remote calculator took no part of the value", cmdName);
        return JIM_ERR;
      }
      from = p * 230;
      length = valueLength - from < 230 ? valueLength - from : 230;
      memcpy(part, valueLine + from, (size_t)length);
      part[length] = 0;
      remoteSendTypedLine(part);
    }
  }
  else {
    number = remoteSendRequest(request);
    for(uint32_t i = 0; i < elements; i++) {
      if(!remoteTypedLine(ok, sizeof(ok), REMOTE_ANSWER_MS) || strcmp(ok, "OK") != 0) {
        Jim_SetResultFormatted(interp, "%s: the remote calculator took no matrix element", cmdName);
        return JIM_ERR;
      }
      matrixElementToTypedLine(TEMP_REGISTER_1, i, element);
      remoteSendTypedLine(element);
    }
  }
  if(!remoteAnswer(number, answer, sizeof(answer), REMOTE_ANSWER_MS)) {
    Jim_SetResultFormatted(interp, "%s: no answer from the remote calculator", cmdName);
    return JIM_ERR;
  }
  if(strcmp(answer, "ERR undefined variable") == 0) {             // As the name lookup of this side words it
    Jim_SetResultFormatted(interp, "undefined variable: '%s'", shownName);
    return JIM_ERR;
  }
  if(strncmp(answer, "ERR", 3) == 0) {
    Jim_SetResultFormatted(interp, "%s: the remote calculator answers %s", cmdName, answer);
    return JIM_ERR;
  }
  return JIM_OK;
}

/**
 * The register of a request to the remote calculator, from a register argument as reg and the catalog functions take it: the number of a
 * numbered or lettered register, as both sides number them alike, or '@' and the name of a named variable in hexadecimal digits, '&' when op
 * creates the variable that is not there. The remote calculator searches its list of variables for the name.
 */
static int remoteRegisterWord(Jim_Interp *interp, int16_t op, const char *arg, char *word, size_t wordSize) {
  char internalName[64];
  bool_t solverVariableOperand = (op >= 0 && op < LAST_ITEM)
                                 && (indexOfItems[op].param == TM_SOLVE || op == ITM_INTEGRAL || op == ITM_INTEGRAL_YX);
  bool_t numbered = arg[0] != '\0' && arg[strspn(arg, "0123456789")] == '\0';

  if(numbered || (!solverVariableOperand && arg[0] != '\0' && arg[1] == '\0' && isalpha((unsigned char)arg[0]))) {
    uint16_t param;
    if(dslParseRegisterArg(interp, op, arg, &param) != JIM_OK) {
      return JIM_ERR;
    }
    snprintf(word, wordSize, "%u", (unsigned)param);
    return JIM_OK;
  }
  if(arg[0] == '\0' || strlen(arg) >= sizeof(internalName) / 2 || wordSize < sizeof(internalName) + 2) {
    Jim_SetResultFormatted(interp, "invalid variable name: '%s'", arg);
    return JIM_ERR;
  }
  utf8ToString((const uint8_t *)arg, internalName);
  word[0] = isFunctionAllowingNewVariable((uint16_t)op) ? '&' : '@';
  remoteHexName(internalName, word + 1);
  return JIM_OK;
}

/**
 * The parameter of a catalog function for the request X: a register as remoteRegisterWord() gives it, '#' and a label name, =0 or =1 for the
 * constant of a comparison, or the number of the other parameters, which mean the same on both sides.
 */
static int remoteParamWord(Jim_Interp *interp, int16_t index, const char *arg, char *word, size_t wordSize) {
  uint16_t paramMode = (indexOfItems[index].status & PTP_STATUS) >> 9;
  char internalName[64];
  uint16_t param;

  switch(paramMode) {
    case PARAM_COMPARE:
      if(strcmp(arg, "0") == 0 || strcmp(arg, "1") == 0) {
        snprintf(word, wordSize, "=%s", arg);
        return JIM_OK;
      }
      return remoteRegisterWord(interp, index, arg, word, wordSize);
    case PARAM_REGISTER:
      return remoteRegisterWord(interp, index, arg, word, wordSize);
    case PARAM_LABEL:
    case PARAM_DECLARE_LABEL:
      if(arg[0] != '\0' && arg[strspn(arg, "0123456789")] == '\0') {
        break;                                                    // A numbered label: the number is the parameter on both sides
      }
      if(strlen(arg) >= sizeof(internalName) / 2 || wordSize < sizeof(internalName) + 2) {
        Jim_SetResultFormatted(interp, "label name too long: '%s'", arg);
        return JIM_ERR;
      }
      utf8ToString((const uint8_t *)arg, internalName);
      word[0] = '#';
      remoteHexName(internalName, word + 1);
      return JIM_OK;
    default:
      break;
  }
  if(dslParseParam(interp, index, arg, &param) != JIM_OK) {
    return JIM_ERR;
  }
  snprintf(word, wordSize, "%u", (unsigned)param);
  return JIM_OK;
}

/**
 * The file commands with --remote: the file name, when there is one, goes to the remote calculator with the request I, and the item then runs
 * there, so the file is read or written on the flash disk of the calculator, in the folder its file chooser would show. An item -1 runs
 * nothing: iofile leaves the name for the next file function.
 */
static int remoteFileItem(Jim_Interp *interp, const char *cmdName, const char *fileName, int16_t item, const char *param) {
  char request[2 * SERCON_T47_FILE_MAX + 4], answer[64], internalName[SERCON_T47_FILE_MAX];

  if(fileName != NULL) {
    if(strlen(fileName) >= sizeof(internalName) || (utf8ToString((const uint8_t *)fileName, internalName), strlen(internalName) > 48)) {
      Jim_SetResultFormatted(interp, "%s: the file name '%s' is longer than the 48 bytes the remote calculator takes", cmdName, fileName);
      return JIM_ERR;
    }
    strcpy(request, "I ");
    remoteHexName(internalName, request + 2);
    if(remoteCall(interp, cmdName, request, answer, sizeof(answer), REMOTE_ANSWER_MS) != JIM_OK) {
      return JIM_ERR;
    }
  }
  return item < 0 ? JIM_OK : remoteRunItem(interp, item, param, cmdName);
}

/**
 * Takes the 240 screen rows the remote calculator sends after the answer of D or H, and puts them in the screen of this side, row for row as
 * lcd_line_addr() gives them on both sides, so snap writes the screen of the calculator.
 */
static int remoteScreenRows(Jim_Interp *interp, const char *cmdName) {
  char line[256];

  for(int row = 0; row < SCREEN_HEIGHT; row++) {
    if(!remoteBytesLine(line, sizeof(line), REMOTE_ANSWER_MS) || strlen(line) != 2 * (SCREEN_WIDTH / 8)) {
      Jim_SetResultFormatted(interp, "%s: the remote screen did not come whole", cmdName);
      return JIM_ERR;
    }
    uint8_t *bytes = lcd_line_addr(row);
    for(int i = 0; i < SCREEN_WIDTH / 8; i++) {
      unsigned value = 0;
      sscanf(line + 2 * i, "%2x", &value);
      bytes[i] = (uint8_t)value;
    }
  }
  lcd_refresh();
  return JIM_OK;
}

/**
 * Takes what the remote calculator sends after the answer of D, or of H with a basename: the screen rows, then the stack from X to T, or to D
 * with 8 levels, each register after a line # and its count of lines. The stack and the stack size go to this side, for basename.REGS.TSV.
 */
static int remoteSnapData(Jim_Interp *interp, unsigned eightLevels, const char *cmdName) {
  char line[32];
  unsigned count = 0;

  if(remoteScreenRows(interp, cmdName) != JIM_OK) {
    return JIM_ERR;
  }
  if(eightLevels) {
    setSystemFlag(FLAG_SSIZE8);
  }
  else {
    clearSystemFlag(FLAG_SSIZE8);
  }
  for(calcRegister_t regist = REGISTER_X; regist <= (eightLevels ? REGISTER_D : REGISTER_T); regist++) {
    if(!remoteTypedLine(line, sizeof(line), REMOTE_ANSWER_MS) || sscanf(line, "#%u", &count) != 1 || remoteReadValue(interp, count, cmdName) != JIM_OK) {
      Jim_SetResultFormatted(interp, "%s: the remote stack did not come whole", cmdName);
      return JIM_ERR;
    }
    copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);
  }
  reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
  return JIM_OK;
}

// =====================================================================
// Helper functions not worth extracting to a separate module
// =====================================================================

static void configureKeyTimers(void);

/**
 * The key a PUTK step leaves in the key buffer for the main loop. A script runs without the main loop and processes the key here.
 */
static void dslProcessKeyBuffer(void) {
  if(!emptyKeyBuffer()) {
    configureKeyTimers();
    keyDispatchNow();
  }
  fnTimerExec(TO_FN_EXEC);                // the single press of a softkey waits for a second one; it runs now
}

/**
 * What the main loop does after a key: a calculator that OFF switched off, or that left for the system, saves its state, as the simulator does when it
 * closes, and the screen is pushed.
 */
static void dslEndOfCommand(void) {
  dslProcessKeyBuffer();
  if(ST(STAT_PGM_END) || backToDMCP) {
    CLR_ST(STAT_PGM_END);
    backToDMCP = false;
    saveCalc();
  }
  lcd_refresh();
}

/**
 * Resolve script-provided program filename in the same spirit as UI READP:
 * if a relative path does not exist as-is, also try PROGRAMS/<name>.
 */
static void setReadpFilenameOverride(const char *filename) {
  if(g_file_test(filename, G_FILE_TEST_EXISTS)) {
    strncpy(_ioFileNameOverride, filename, C47_PATH_MAX - 1);
    _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
    return;
  }

  if(strchr(filename, '/') == NULL) {
    char fallback[C47_PATH_MAX];
    snprintf(fallback, sizeof(fallback), "%s/%s", PROGRAMS_DIR, filename);
    if(g_file_test(fallback, G_FILE_TEST_EXISTS)) {
      strncpy(_ioFileNameOverride, fallback, C47_PATH_MAX - 1);
      _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
      return;
    }
  }

  // Let fnLoadProgram report the open/read failure with the original value.
  strncpy(_ioFileNameOverride, filename, C47_PATH_MAX - 1);
  _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
}

/**
 * True when the catalog item expects a script-supplied argument (TAM in UI).
 */
static bool_t itemNeedsScriptArgs(int16_t index) {
  uint16_t p = indexOfItems[index].param;
  return TM_VALUE <= p && p <= TM_CMP;
}

/**
 * Number of Tcl string args required after the command name, or -1 if unsupported.
 */
static int expectedScriptArgCount(int16_t index) {
  switch(indexOfItems[index].status & PTP_STATUS) {
    case PTP_NONE:
      return 0;
    case PTP_REGISTER:
    case PTP_LABEL:
    case PTP_DECLARE_LABEL:
    case PTP_FLAG:
    case PTP_COMPARE:
    case PTP_NUMBER_8:
    case PTP_NUMBER_16:
    case PTP_NUMBER_8_16:
    case PTP_SKIP_BACK:
    case PTP_SHUFFLE:
    case PTP_MENU:
      return 1;
    default:
      return -1;
  }
}

/**
 * Headless DSL has no GUI refresh loop, so a command that queued a plot
 * (GRAPHMODE) would only render during snap's own redraw.  Render it now.
 */
static void dslRenderPendingPlot(void) {
  if(GRAPHMODE) {
    screenUpdatingMode = SCRUPD_AUTO;
    refreshScreen(211);                //dsl.c owns trace id range 210..219
  }
}

/**
 * Run one catalog function, with optional script args parsed per
 * items.c metadata.  The item index is validated, and the function
 * is called with the parsed parameter.
 */
static int runCatalogItem(Jim_Interp *interp, int16_t index, int argArgc, Jim_Obj *const *argArgv, const char *cmdName) {
  if(index < 0 || index >= LAST_ITEM) {
    char ix[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "%s: invalid catalog index %s", cmdName, dslNum(ix, index));
    return JIM_ERR;
  }

  if(index == ITM_DELITM) {
    Jim_SetResultFormatted(interp, "%s: DELITM not supported in scripts yet", cmdName);
    return JIM_ERR;
  }

  item_t item = indexOfItems[index];
  bool_t needsArgs = itemNeedsScriptArgs(index);
  int expected = needsArgs ? expectedScriptArgCount(index) : 0;

  if(needsArgs && expected < 0) {
    Jim_SetResultFormatted(interp, "%s: '%s' not scriptable", cmdName, item.itemCatalogName);
    return JIM_ERR;
  }

  if(!needsArgs) {
    if(argArgc != 0) {
      char got[DSL_NUM_LEN];
      Jim_SetResultFormatted(interp, "%s: wrong # args: expected 0, got %s", cmdName, dslNum(got, argArgc));
      return JIM_ERR;
    }
    if(!hwtestActive) {
      printf("Calling argless catalog function %s, index %d\n", item.itemCatalogName, index);
      fflush(stdout);
    }
    if(remoteActive()) {
      return remoteRunItem(interp, index, "-", cmdName);
    }
    reallyRunFunction(index, item.param);
    dslRenderPendingPlot();
    dslEndOfCommand();
    return JIM_OK;
  }

  if(argArgc != expected) {
    char exp[DSL_NUM_LEN], got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "%s: wrong # args: expected %s, got %s", cmdName, dslNum(exp, expected), dslNum(got, argArgc));
    return JIM_ERR;
  }

  uint16_t param;
  const char *argstr = Jim_String(argArgv[0]);
  if(remoteActive()) {                         // A label and a named variable go by name: the remote calculator searches its labels and variables
    char word[140];
    if(remoteParamWord(interp, index, argstr, word, sizeof(word)) != JIM_OK) {
      return JIM_ERR;
    }
    if(!hwtestActive) {
      printf("Calling catalog function %s(%s), index %d\n", item.itemCatalogName, argstr, index);
      fflush(stdout);
    }
    remoteShownName = argstr;
    int result = remoteRunItem(interp, index, word, cmdName);
    remoteShownName = NULL;
    return result;
  }
  if(dslParseParam(interp, index, argstr, &param) != JIM_OK) {
    return JIM_ERR;
  }
  if(!hwtestActive) {
    printf("Calling catalog function %s(%s), index %d\n", item.itemCatalogName, argstr, index);
    fflush(stdout);
  }
  reallyRunFunction(index, param);
  dslRenderPendingPlot();
  dslEndOfCommand();
  return JIM_OK;
}

/**
 * cmdCatalogFn index - Calls a built-in catalog function by its item index.
 * This binds CAT FCNS to Tcl commands.
 */
static int cmdCatalogFn(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  int index = (int)(intptr_t)Jim_CmdPrivData(interp);
  return runCatalogItem(interp, (int16_t)index, argc - 1, argv + 1, argv[0] ? Jim_String(argv[0]) : "command");
}

/**
 * Register a catalog function directly if its name happens to be a
 * valid Tcl identifier.
 */
static bool_t registerCatFn(Jim_Interp *interp, const char *name, void *idx, char *cmdName, bool_t skipUtf8Identity) {
  if(!name || !name[0]) {
    return FALSE;
  }
  stringToUtf8(name, (uint8_t *)cmdName);
  if(skipUtf8Identity && strcmp(name, cmdName) == 0) {
    return FALSE;  // already registered it under the primary name
  }
  if(compareString(name, name, CMP_NAME) != 0) {
    return FALSE;  // not a "name"
  }
  static const char *exprCommands[] = {"+", "-", "*", "/", "%", "IF", "WHILE", "FOR", NULL};
  for(int i = 0; exprCommands[i] != NULL; ++i) {
    if(strcmp(cmdName, exprCommands[i]) == 0) {
      return FALSE;  // do not shadow Jim expr arithmetic or control commands (lowercasing happens below); xeq IF etc. still reaches the STRUCT ops
    }
  }
  for(int i = 0; cmdName[i]; ++i) {
    unsigned char c = (unsigned char)cmdName[i];
    if(c == '$' || c == ';' || c == '"' || c == '\\' || c == '[' || c == ']' || c == '{' || c == '}' || c == '(' || c == ')') {
      return FALSE;  // refuse commands likely to cause Jim parsing errors
    }
  }
  for(int i = 0; cmdName[i]; ++i) {
    unsigned char c = (unsigned char)cmdName[i];
    if(c < 0x80) {
      cmdName[i] = tolower(c);
    }
  }
  Jim_CreateCommand(interp, cmdName, cmdCatalogFn, idx, NULL);
  return TRUE;
}

/**
 * Look up a catalog function by name and run it.  Core of catfn and
 * the by-name fallback in xeq.
 */
static int runCatalogFunctionByName(Jim_Interp *interp, const char *fnName, int argArgc, Jim_Obj *const *argArgv, const char *cmdName) {
  char internalName[64];
  static const size_t max = sizeof(internalName) / 2;

  if(strlen(fnName) >= max) {
    char mx[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "%s: '%s' exceeds max length %s", cmdName, fnName, dslNum(mx, (long long)max));
    return JIM_ERR;
  }
  utf8ToString((const uint8_t *)fnName, internalName);
  for(int i = 0; i < LAST_ITEM; ++i) {
    item_t item = indexOfItems[i];
    const char *catName = item.itemCatalogName;
    // Match strictness: CMP_NAME strict (exact spelling & space), CMP_COMMAND relax (exact spelling, any space), CMP_CLEANED_STRING_ONLY loose (rank1 equiv., beware not tested)
    const uint16_t itemCategory = item.status & CAT_STATUS;
    if((itemCategory == CAT_FNCT || (itemCategory == CAT_RVAR && (item.status & PTP_STATUS) == PTP_NONE)) && compareString(internalName, catName, CMP_COMMAND) == 0) { // a reserved variable that is a program step, the TVM variables, answers to its name too
      return runCatalogItem(interp, (int16_t)i, argArgc, argArgv, cmdName) == JIM_OK ? CATFN_OK : CATFN_ERROR;
    }
  }
  return CATFN_NOT_FOUND;
}

// =====================================================================
// DSL command implementations
// =====================================================================

/*
 * flag <name> - Get flag state (1 or 0)
 * flag <name> <value> - Set flag (1=set, 0=clear), return new state
 */
static int flagCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "flag: missing flag argument", -1);
    return JIM_ERR;
  }

  const char *flagArg = Jim_String(argv[1]);
  uint16_t param;

  if(dslParseFlagArg(interp, flagArg, &param) != JIM_OK) {
    return JIM_ERR;
  }
  int32_t flagNum = (int32_t)param;

  if(remoteActive()) {
    char request[32], answer[64];
    if(argc != 2 && argc != 3) {
      Jim_SetResultString(interp, "flag: wrong # args: expected 1 or 2", -1);
      return JIM_ERR;
    }
    snprintf(request, sizeof(request), "F %d %s", (int)flagNum, argc == 3 ? Jim_String(argv[2]) : "");
    if(remoteCall(interp, "flag", request, answer, sizeof(answer), REMOTE_ANSWER_MS) != JIM_OK) {
      return JIM_ERR;
    }
    Jim_SetResultString(interp, answer + 3, -1);
    return JIM_OK;
  }

  if(argc == 2) {
    char resultStr[32];
    snprintf(resultStr, sizeof(resultStr), "%d", (getSystemFlag(flagNum)) ? 1 : 0);
    Jim_SetResultString(interp, resultStr, -1);
    return JIM_OK;
  }

  if(argc != 3) {
    char got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "flag: wrong # args: expected 1 or 2, got %s", dslNum(got, argc - 1));
    return JIM_ERR;
  }

  const char *valueArg = Jim_String(argv[2]);
  long newValue;

  if(valueArg[0] == '\0' || valueArg[strspn(valueArg, "0123456789")] != '\0') {
    Jim_SetResultFormatted(interp, "flag: expected numeric value, got '%s'", valueArg);
    return JIM_ERR;
  }

  newValue = strtol(valueArg, NULL, 10);

  if(newValue != 0 && newValue != 1) {
    char got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "flag: value must be 0 or 1, got %s", dslNum(got, newValue));
    return JIM_ERR;
  }

  if(newValue == 1) {
    setSystemFlag(flagNum);
  } else {
    clearSystemFlag(flagNum);
  }

  char resultStr[32];
  snprintf(resultStr, sizeof(resultStr), "%d", (getSystemFlag(flagNum)) ? 1 : 0);
  Jim_SetResultString(interp, resultStr, -1);
  return JIM_OK;
}

/**
 * reg <name> <value> - Set register, return new value
 */
static int regCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "reg: missing register argument", -1);
    return JIM_ERR;
  }

  const char *regArg = Jim_String(argv[1]);
  uint16_t param;

  if(remoteActive()) {
    char buffer[1024], regist[140];
    if(remoteRegisterWord(interp, ITM_RCL, regArg, regist, sizeof(regist)) != JIM_OK) {
      return JIM_ERR;
    }
    if(argc == 3) {
      if(parseValueToTempRegister(interp, Jim_String(argv[2])) != JIM_OK || remoteStore(interp, regist, regArg, "reg") != JIM_OK) {
        return JIM_ERR;
      }
    }
    else if(argc != 2) {
      Jim_SetResultString(interp, "reg: wrong # args: expected 1 or 2", -1);
      return JIM_ERR;
    }
    if(remoteRecall(interp, regist, regArg, "reg") != JIM_OK) {
      return JIM_ERR;
    }
    convertRegisterToString(TEMP_REGISTER_1, buffer, sizeof(buffer));
    reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
    Jim_SetResultString(interp, buffer, -1);
    return JIM_OK;
  }

  if(dslParseRegisterArg(interp, ITM_RCL, regArg, &param) != JIM_OK) {
    return JIM_ERR;
  }
  calcRegister_t regist = (calcRegister_t)param;

  if(!regInRange(regist)) {
    Jim_SetResultFormatted(interp, "invalid register: '%s'", regArg);
    return JIM_ERR;
  }

  if(argc == 2) {
    char buffer[UTF8_STRING_LENGTH];
    convertRegisterToString(regist, buffer, sizeof(buffer));
    Jim_SetResultString(interp, buffer, -1);
    return JIM_OK;
  }

  if(argc != 3) {
    char got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "reg: wrong # args: expected 1 or 2, got %s", dslNum(got, argc - 1));
    return JIM_ERR;
  }

  const char *valueArg = Jim_String(argv[2]);

  // Parse value string into temporary register
  if(parseValueToTempRegister(interp, valueArg) != JIM_OK) {
    return JIM_ERR;
  }

  // Copy from temp to target register
  copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);

  char buffer[UTF8_STRING_LENGTH];
  convertRegisterToString(regist, buffer, sizeof(buffer));
  Jim_SetResultString(interp, buffer, -1);
  return JIM_OK;
}

/**
 * var <name> - Get variable contents
 * var <name> <value> - Set variable, return new value
 */
static int varCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "var: missing variable argument", -1);
    return JIM_ERR;
  }

  const char *varArg = Jim_String(argv[1]);
  uint16_t param;

  if(remoteActive()) {                         // As INPUT, the remote calculator creates the variable that is not there
    char buffer[1024], regist[140];
    if(argc != 2 && argc != 3) {
      char got[DSL_NUM_LEN];
      Jim_SetResultFormatted(interp, "var: wrong # args: expected 1 or 2, got %s", dslNum(got, argc - 1));
      return JIM_ERR;
    }
    if(remoteRegisterWord(interp, ITM_INPUT, varArg, regist, sizeof(regist)) != JIM_OK) {
      return JIM_ERR;
    }
    if(argc == 3 && (parseValueToTempRegister(interp, Jim_String(argv[2])) != JIM_OK || remoteStore(interp, regist, varArg, "var") != JIM_OK)) {
      return JIM_ERR;
    }
    if(remoteRecall(interp, regist, varArg, "var") != JIM_OK) {
      return JIM_ERR;
    }
    convertRegisterToString(TEMP_REGISTER_1, buffer, sizeof(buffer));
    reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
    Jim_SetResultString(interp, buffer, -1);
    return JIM_OK;
  }

  if(dslParseRegisterArg(interp, ITM_INPUT, varArg, &param) != JIM_OK) {
    return JIM_ERR;
  }
  calcRegister_t regist = (calcRegister_t)param;

  if(!regInRange(regist)) {
    Jim_SetResultFormatted(interp, "invalid variable: '%s'", varArg);
    return JIM_ERR;
  }

  if(argc == 2) {
    char buffer[UTF8_STRING_LENGTH];
    convertRegisterToString(regist, buffer, sizeof(buffer));
    Jim_SetResultString(interp, buffer, -1);
    return JIM_OK;
  }

  if(argc != 3) {
    char got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "var: wrong # args: expected 1 or 2, got %s", dslNum(got, argc - 1));
    return JIM_ERR;
  }

  const char *valueArg = Jim_String(argv[2]);

  // Parse value string into temporary register
  if(parseValueToTempRegister(interp, valueArg) != JIM_OK) {
    return JIM_ERR;
  }

  // Copy from temp to target register
  copySourceRegisterToDestRegister(TEMP_REGISTER_1, regist);

  char buffer[UTF8_STRING_LENGTH];
  convertRegisterToString(regist, buffer, sizeof(buffer));
  Jim_SetResultString(interp, buffer, -1);
  return JIM_OK;
}

/**
 * catfn <name> - Calls a built-in catalog function by its name.
 * This is slow due to a linear lookup over a large table.  Prefer
 * the direct call by index by using the item name as a command,
 * when it is a legal Tcl identifier.
 */
static int catfnCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "catfn: missing function name", -1);
    return JIM_ERR;
  }
  const char *fnName = Jim_String(argv[1]);
  int found = runCatalogFunctionByName(interp, fnName, argc - 2, argv + 2, "catfn");
  if(found == CATFN_OK) {
    return JIM_OK;
  }
  if(found == CATFN_ERROR) {
    return JIM_ERR;
  }
  Jim_SetResultFormatted(interp, "catfn: '%s' not in the function catalog", fnName);
  return JIM_ERR;
}

/**
 * item <number> - Calls a built-in catalog function by its numeric item code.
 * Useful for items not registered in the catalog: bypasses name lookup entirely.
 */
static int itemCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "item: missing item number", -1);
    return JIM_ERR;
  }
  jim_wide itemNr;
  if(Jim_GetWide(interp, argv[1], &itemNr) != JIM_OK) {
    Jim_SetResultFormatted(interp, "item: '%#s' is not an integer", argv[1]);
    return JIM_ERR;
  }
  if(itemNr <= 0 || itemNr >= LAST_ITEM) {
    char nr[DSL_NUM_LEN], hi[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "item: item number %s out of range (1..%s)", dslNum(nr, (long long)itemNr), dslNum(hi, LAST_ITEM - 1));
    return JIM_ERR;
  }
  int effectiveArgc = argc - 2;
  for(int i = 2; i < argc; ++i) {
    const char *s = Jim_String(argv[i]);
    if(s != NULL && s[0] == '#') {
      effectiveArgc = i - 2;
      break;
    }
  }
  return runCatalogItem(interp, (int16_t)itemNr, effectiveArgc, argv + 2, "item");
}

/**
 * Copy a Jim string object into a null-terminated C buffer.
 * Jim list elements may not be NUL-terminated when Jim_String is used directly.
 */
static int dslJimObjToCString(Jim_Interp *interp, Jim_Obj *obj, char *buf, size_t bufSize, const char *cmd) {
  int len;
  const char *s = Jim_GetString(obj, &len);

  if(len < 0 || (size_t)len >= bufSize) {
    char ln[DSL_NUM_LEN], mx[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "%s: string too long (%s bytes, max %s)", cmd, dslNum(ln, len), dslNum(mx, (long long)(bufSize - 1)));
    return JIM_ERR;
  }
  memcpy(buf, s, (size_t)len);
  buf[len] = '\0';
  return JIM_OK;
}

/**
 * Copy a UTF-8 script string into aimBuffer for assignGetName1().
 */
static void dslSetAimBuffer(const char *label) {
  char internalName[AIM_BUFFER_LENGTH];

  utf8ToString((const uint8_t *)label, internalName);
  internalName[AIM_BUFFER_LENGTH - 1] = '\0';
  xcopy(aimBuffer, internalName, (uint32_t)strlen(internalName));
  aimBuffer[strlen(internalName)] = '\0';
}

/**
 * Leave assign mode the same way a successful softkey assign does.
 */
static void dslFinishAssign(void) {
  calcMode = previousCalcMode;
  shiftF = shiftG = false;
  catalog = CATALOG_NONE;
  screenUpdatingMode &= ~SCRUPD_MANUAL_MENU;
  screenUpdatingMode &= ~SCRUPD_MANUAL_STACK;
  refreshScreen(210);                  //dsl.c owns trace id range 210..219
  screenUpdatingMode &= ~SCRUPD_ONE_TIME_FLAGS;
}

/**
 * Resolve a label into itemToBeAssigned via assignGetName1().
 */
static int dslAsnResolveLabel(Jim_Interp *interp, const char *label) {
  char internalName[AIM_BUFFER_LENGTH];

  utf8ToString((const uint8_t *)label, internalName);
  internalName[AIM_BUFFER_LENGTH - 1] = '\0';

  if(compareString(internalName, "NULL", CMP_NAME) == 0) {
    itemToBeAssigned = ITM_NULL;
    dslAsnHaveItem = TRUE;
    return JIM_OK;
  }

  dslSetAimBuffer(label);
  assignGetName1();

  if(itemToBeAssigned == ASSIGN_CLEAR) {
    Jim_SetResultFormatted(interp, "asn: unknown assignable name '%s'", label);
    return JIM_ERR;
  }

  dslAsnHaveItem = TRUE;
  return JIM_OK;
}

/**
 * Parse a non-negative integer Tcl argument.
 */
static int dslParseIntArg(Jim_Interp *interp, const char *cmdName, const char *arg, long minVal, long maxVal, long *outVal) {
  char *end = NULL;

  if(arg[0] == '\0' || arg[strspn(arg, "0123456789")] != '\0') {
    Jim_SetResultFormatted(interp, "%s: expected integer, got '%s'", cmdName, arg);
    return JIM_ERR;
  }

  *outVal = strtol(arg, &end, 10);
  if(*outVal < minVal || *outVal > maxVal) {
    char val[DSL_NUM_LEN], lo[DSL_NUM_LEN], hi[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "%s: value %s out of range [%s..%s]", cmdName, dslNum(val, *outVal), dslNum(lo, minVal), dslNum(hi, maxVal));
    return JIM_ERR;
  }

  return JIM_OK;
}

/**
 * Assign itemToBeAssigned to a softmenu slot on the current menu.
 */
static int dslAsnAssignSlot(Jim_Interp *interp, long fwRow, long col, bool_t finish) {
  long position;
  int16_t menuId;

  if(fwRow < 0 || fwRow > 2 || col < 1 || col > 6) {
    char rw[DSL_NUM_LEN], cl[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "asn: row must be 0..2 and column 1..6, got row %s col %s", dslNum(rw, fwRow), dslNum(cl, col));
    return JIM_ERR;
  }

  if(!dslAsnHaveItem) {
    Jim_SetResultString(interp, "asn: nothing to assign (use 'asn resolve' first)", -1);
    return JIM_ERR;
  }

  position = fwRow * 6 + (col - 1);
  menuId = currentMenu();

  switch(-menuId) {
    case MNU_MyMenu:
      assignToMyMenu((uint16_t)position);
      break;
    case MNU_MyAlpha:
      assignToMyAlpha((uint16_t)position);
      break;
    case MNU_DYNAMIC:
      assignToUserMenu((uint16_t)position);
      break;
    case MNU_HOME:
      if(!setCurrentUserMenu(-MNU_DYNAMIC, "HOME")) {
        Jim_SetResultString(interp, "asn: failed to open HOME menu", -1);
        return JIM_ERR;
      }
      assignToUserMenu((uint16_t)position);
      break;
    case MNU_PFN:
      if(!setCurrentUserMenu(-MNU_DYNAMIC, "P.FN")) {
        Jim_SetResultString(interp, "asn: failed to open P.FN menu", -1);
        return JIM_ERR;
      }
      assignToUserMenu((uint16_t)position);
      break;
    default:
      Jim_SetResultFormatted(interp, "asn: cannot assign to menu '%s'", indexOfItems[-menuId].itemCatalogName);
      return JIM_ERR;
  }

  if(finish) {
    dslFinishAssign();
    dslAsnHaveItem = FALSE;
  }

  return JIM_OK;
}

/**
 * menu <name> - Open a softmenu by catalog name (MyMenu via fnBaseMenu).
 */
static int menuCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  char internalName[64];

  if(argc != 2) {
    char got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "menu: wrong # args: expected 1, got %s", dslNum(got, argc - 1));
    return JIM_ERR;
  }
  if(strlen(Jim_String(argv[1])) >= sizeof(internalName) / 2) {
    Jim_SetResultFormatted(interp, "menu: '%s' not found", Jim_String(argv[1]));
    return JIM_ERR;
  }

  utf8ToString((const uint8_t *)Jim_String(argv[1]), internalName);
  internalName[sizeof(internalName) - 1] = '\0';

  if(remoteActive()) {                         // The remote calculator looks the name up as below
    char request[2 * 64 + 4], answer[64];
    strcpy(request, "M ");
    remoteHexName(internalName, request + 2);
    if(remoteCall(interp, "menu", request, answer, sizeof(answer), REMOTE_ANSWER_MS) != JIM_OK) {
      return JIM_ERR;
    }
    if(strcmp(answer, "OK") != 0) {
      Jim_SetResultFormatted(interp, "menu: '%s' not found", Jim_String(argv[1]));
      return JIM_ERR;
    }
    return JIM_OK;
  }

  if(compareString(internalName, "MyMenu", CMP_NAME) == 0 || compareString(internalName, "MyM", CMP_NAME) == 0) {
    fnBaseMenu(0);
    return JIM_OK;
  }

  for(int i = 0; softmenu[i].menuItem != 0; ++i) {
    int16_t menuItem = softmenu[i].menuItem;
    const char *catName = indexOfItems[-menuItem].itemCatalogName;
    const char *smName = indexOfItems[-menuItem].itemSoftmenuName;

    if(compareString(internalName, catName, CMP_NAME) == 0 || (smName[0] != '\0' && compareString(internalName, smName, CMP_NAME) == 0)) {
      showSoftmenu(menuItem);
      return JIM_OK;
    }
  }

  Jim_SetResultFormatted(interp, "menu: '%s' not found", Jim_String(argv[1]));
  return JIM_ERR;
}

/**
 * asn - Assign-to-softkey operations (wraps fnAssign / assignGetName1).
 */
static int asnCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteRefused(interp, "asn", "assign on the calculator with press and the keys of ASN");
  }
  if(argc == 1) {
    fnAssign(0);
    dslAsnHaveItem = FALSE;
    return JIM_OK;
  }

  const char *sub = Jim_String(argv[1]);

  if(strcmp(sub, "resolve") == 0) {
    char labelBuf[AIM_BUFFER_LENGTH];

    if(argc != 3) {
      char got[DSL_NUM_LEN];
      Jim_SetResultFormatted(interp, "asn: wrong # args: expected 'asn resolve name', got %s args", dslNum(got, argc - 1));
      return JIM_ERR;
    }
    if(dslJimObjToCString(interp, argv[2], labelBuf, sizeof(labelBuf), "asn") != JIM_OK) {
      return JIM_ERR;
    }
    return dslAsnResolveLabel(interp, labelBuf);
  }

  if(strcmp(sub, "to") == 0) {
    long fwRow;
    long col;

    if(argc != 4) {
      char got[DSL_NUM_LEN];
      Jim_SetResultFormatted(interp, "asn: wrong # args: expected 'asn to row col', got %s args", dslNum(got, argc - 1));
      return JIM_ERR;
    }
    if(dslParseIntArg(interp, "asn", Jim_String(argv[2]), 0, 2, &fwRow) != JIM_OK) {
      return JIM_ERR;
    }
    if(dslParseIntArg(interp, "asn", Jim_String(argv[3]), 1, 6, &col) != JIM_OK) {
      return JIM_ERR;
    }
    return dslAsnAssignSlot(interp, fwRow, col, TRUE);
  }

  if(argc == 3 || argc == 4) {
    long fwRow;
    long col;

    if(dslParseIntArg(interp, "asn", Jim_String(argv[1]), 0, 2, &fwRow) != JIM_OK) {
      return JIM_ERR;
    }
    if(dslParseIntArg(interp, "asn", Jim_String(argv[2]), 1, 6, &col) != JIM_OK) {
      return JIM_ERR;
    }
    if(argc == 3) {
      return JIM_OK;
    }

    char labelBuf[AIM_BUFFER_LENGTH];

    if(dslJimObjToCString(interp, argv[3], labelBuf, sizeof(labelBuf), "asn") != JIM_OK) {
      return JIM_ERR;
    }
    if(labelBuf[0] == '\0') {
      return JIM_OK;
    }

    if(dslAsnResolveLabel(interp, labelBuf) != JIM_OK) {
      return JIM_ERR;
    }
    return dslAsnAssignSlot(interp, fwRow, col, TRUE);
  }

  Jim_SetResultString(interp, "asn: usage: asn | asn resolve <name> | asn to <row> <col> | asn <row> <col> [<label>]", -1);
  return JIM_ERR;
}

/**
 * pemstate - The PEM cursor as "<step>" (0 while the cursor sits on the 0000 program header).
 * The display and the insertion point derive from the same globals, so a script can assert where
 * the next step lands without reading pixels.
 */
static int pemstateCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  (void)argc;
  (void)argv;
  Jim_SetResultInt(interp, pemCursorIsZerothStep ? 0 : (jim_wide)currentLocalStepNumber);
  return JIM_OK;
}

/**
 * menus - The softmenu stack, top first, as the menus' catalogue names down to MyMenu: "CONV U.FCNS MyMenu". Element 0
 * is the current menu, so an assertion on what a prompt leaves behind uses the stack rather than a screen.
 */
static int menusCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  (void)argc;
  (void)argv;
  char names[SOFTMENU_STACK_SIZE * 24] = "";
  for(int n = 0; n < SOFTMENU_STACK_SIZE; n++) {
    const char *name = indexOfItems[-softmenu[softmenuStack[n].softmenuId].menuItem].itemCatalogName;
    if(n > 0) {
      strcat(names, " ");
    }
    strcat(names, name);
    if(strcmp(name, "MyMenu") == 0) {
      break;
    }
  }
  Jim_SetResultString(interp, names, -1);
  return JIM_OK;
}

/**
 * freezeclock <yyyy-mm-dd> - Fix the date the status bar renders, so a capture reproduces byte
 * for byte on any day. The time freezes with it, on the test suite's fixed 12:34.
 */
static int freezeclockCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  int y, m, d;
  if(argc < 2 || sscanf(Jim_String(argv[1]), "%d-%d-%d", &y, &m, &d) != 3 || y < 1900 || m < 1 || m > 12 || d < 1 || d > 31) {
    Jim_SetResultString(interp, "freezeclock: takes yyyy-mm-dd", -1);
    return JIM_ERR;
  }
  freezeTestClock((uint32_t)y, (uint32_t)m, (uint32_t)d);
  return JIM_OK;
}

/**
 * readp <filename> - Load a program from file (like READP menu command)
 */
/**
 * readp with --remote: sends the program of a .p47 file as S.SENDp sends one, the header and RECEIVE lines of up to 126 bytes, each one after the OK
 * of the line before, for the request G, which loads it with the checks of READP on the calculator.
 */
static int remoteReadp(Jim_Interp *interp, const char *filename) {
  char path[C47_PATH_MAX + 16], text[32], header[64], request[8], answer[64], line[2 * SERCON_LINE_BYTES + 1];
  unsigned version = 0, count = 0;
  FILE *file = fopen(filename, "r");

  if(file == NULL) {
    snprintf(path, sizeof(path), "PROGRAMS/%s", filename);   // The folder where READP of the simulator searches for it
    file = fopen(path, "r");
  }
  if(file == NULL) {
    Jim_SetResultFormatted(interp, "readp: cannot open '%s'", filename);
    return JIM_ERR;
  }
  static const char *headerLines[] = {"PROGRAM_FILE_FORMAT", NULL, "C47_program_file_version", NULL, "PROGRAM", NULL};
  for(int i = 0; i < 6; i++) {
    if(fgets(text, sizeof(text), file) == NULL) {
      text[0] = 0;
    }
    text[strcspn(text, "\r\n")] = 0;
    if((headerLines[i] != NULL && strcmp(text, headerLines[i]) != 0) || (i == 3 && sscanf(text, "%u", &version) != 1)
       || (i == 5 && (sscanf(text, "%u", &count) != 1 || count == 0 || count > 65535))) {
      fclose(file);
      Jim_SetResultFormatted(interp, "readp: '%s' is not a C47 program file", filename);
      return JIM_ERR;
    }
  }
  uint8_t *bytes = malloc(count);
  for(unsigned i = 0; i < count; i++) {
    unsigned byte;
    if(fgets(text, sizeof(text), file) == NULL || sscanf(text, "%u", &byte) != 1 || byte > 255) {
      free(bytes);
      fclose(file);
      Jim_SetResultFormatted(interp, "readp: '%s' has fewer program bytes than its count", filename);
      return JIM_ERR;
    }
    bytes[i] = (uint8_t)byte;
  }
  fclose(file);

  strcpy(request, "G");
  int32_t number = remoteSendRequest(request);
  snprintf(header, sizeof(header), "#P%u %u", count, version);
  remoteSendBytesLine(header);
  for(unsigned sent = 0; ; ) {
    if(!remoteTypedLine(text, sizeof(text), REMOTE_ANSWER_MS) || strcmp(text, "OK") != 0) {
      free(bytes);
      Jim_SetResultFormatted(interp, "readp: the remote calculator took no program line");
      return JIM_ERR;
    }
    if(sent == count) {
      break;
    }
    unsigned length = 0;
    for(; length < SERCON_LINE_BYTES && sent < count; length++, sent++) {
      sprintf(line + 2 * length, "%02x", bytes[sent]);
    }
    remoteSendBytesLine(line);
  }
  free(bytes);
  if(!remoteAnswer(number, answer, sizeof(answer), REMOTE_ANSWER_MS)) {
    Jim_SetResultString(interp, "readp: no answer from the remote calculator", -1);
    return JIM_ERR;
  }
  unsigned code = 0;
  if(sscanf(answer, "OK %u", &code) != 1 || code != ERROR_NONE) {
    Jim_SetResultFormatted(interp, "readp: the remote calculator did not load '%s': %s", filename,
                           code != ERROR_NONE && code < NUMBER_OF_ERROR_CODES ? errorMessageOf((uint8_t)code) : answer);
    return JIM_ERR;
  }
  printf("Remote: %s loaded, %u bytes\n", filename, count);
  return JIM_OK;
}

static int readpCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    if(argc < 2) {
      Jim_SetResultString(interp, "readp: missing filename", -1);
      return JIM_ERR;
    }
    return remoteReadp(interp, Jim_String(argv[1]));
  }
  if(argc < 2) {
    Jim_SetResultString(interp, "readp: missing filename", -1);
    return JIM_ERR;
  }

  const char *filename = Jim_String(argv[1]);

  lastErrorCode = ERROR_NONE;
  setReadpFilenameOverride(filename);
  fnLoadProgram(0);

  if(temporaryInformation != TI_PROGRAM_LOADED) {
    const char *detail = (lastErrorCode != ERROR_NONE)
        ? errorMessageOf(lastErrorCode)
        : "unknown error";
    Jim_SetResultFormatted(interp, "readp: failed to load '%s': %s", filename, detail);
    return JIM_ERR;
  }

  return JIM_OK;
}

/**
 * xportp <labelname> <filename> - Export a program to RTF (like the XPORTP menu command).
 */
static int xportpCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc != 3) {
    char got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "xportp: wrong # args: expected <label> <filename>, got %s", dslNum(got, argc - 1));
    return JIM_ERR;
  }

  const char *labelName = Jim_String(argv[1]);
  const char *filename = Jim_String(argv[2]);
  char internalLabel[64];
  static const size_t maxLabel = sizeof(internalLabel) / 2;

  if(strlen(labelName) >= maxLabel) {
    char mx[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "xportp: '%s' exceeds max length %s", labelName, dslNum(mx, maxLabel));
    return JIM_ERR;
  }
  utf8ToString((const uint8_t *)labelName, internalLabel);
  if(remoteActive()) {                         // The remote calculator finds the global label and writes the file on its flash disk
    char word[2 * sizeof(internalLabel) + 2];
    word[0] = '#';
    remoteHexName(internalLabel, word + 1);
    remoteShownName = labelName;
    int result = remoteFileItem(interp, "xportp", filename, ITM_EXPORTP, word);
    remoteShownName = NULL;
    if(result != JIM_OK && strncmp(Jim_String(Jim_GetResult(interp)), "label not found", 15) == 0) {
      Jim_SetResultFormatted(interp, "xportp: '%s' not found as a global label", labelName);   // As this side words it
    }
    return result;
  }
  calcRegister_t label = findNamedLabel(internalLabel, GLOBAL_LABELS);
  if(label == INVALID_VARIABLE) {
    Jim_SetResultFormatted(interp, "xportp: '%s' not found as a global label", labelName);
    return JIM_ERR;
  }

  strncpy(_ioFileNameOverride, filename, C47_PATH_MAX - 1);
  _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';

  lastErrorCode = ERROR_NONE;
  reallyRunFunction(ITM_EXPORTP, (uint16_t)label);

  if(lastErrorCode != ERROR_NONE) {
    Jim_SetResultFormatted(interp, "xportp: export of '%s' failed: %s", labelName, errorMessageOf(lastErrorCode));
    return JIM_ERR;
  }

  return JIM_OK;
}

/**
 * xeq <labelname> - Execute a label, emulating the XEQ key action
 */

#undef UTF8_FAIL_DEBUG

static int xeqCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "xeq: missing label name", -1);
    return JIM_ERR;
  }
  const char *labelName = Jim_String(argv[1]);
  char internalLabel[64];
  static const size_t maxLabel = sizeof(internalLabel) / 2;

  // labelName is UTF-8 from Jim but findNamedLabel compares CMP_BINARY against internal-encoded labels, so non-ASCII never
  // matches (gamma 0xCE 0xB3 UTF-8 vs 0x83 0xB3 internal). Convert here as runCatalogFunctionByName does; not in findNamedLabel
  if(strlen(labelName) >= maxLabel) {
    char mx[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "xeq: '%s' exceeds max length %s", labelName, dslNum(mx, maxLabel));
    return JIM_ERR;
  }
  utf8ToString((const uint8_t *)labelName, internalLabel);
  if(remoteActive()) {
    char hex[2 * 64 + 1], request[160], answer[64];
    remoteHexName(internalLabel, hex);
    snprintf(request, sizeof(request), "P %s", hex);
    if(remoteCall(interp, "xeq", request, answer, sizeof(answer), REMOTE_PROGRAM_MS) != JIM_OK) {
      return JIM_ERR;
    }
    if(strcmp(answer, "NOLABEL") != 0) {
      remoteReportError(answer);
      return JIM_OK;
    }
    int found = runCatalogFunctionByName(interp, labelName, argc - 2, argv + 2, "xeq");
    if(found == CATFN_OK) {
      return JIM_OK;
    }
    if(found != CATFN_ERROR) {
      Jim_SetResultFormatted(interp, "xeq: '%s' not found as label or function", labelName);
    }
    return JIM_ERR;
  }
  calcRegister_t label = findNamedLabel(internalLabel, STRING_LABEL_VARIABLE);

  if(label == INVALID_VARIABLE) {
    // Original UTF-8 labelName here, not internalLabel: runCatalogFunctionByName does its own utf8ToString.
    int found = runCatalogFunctionByName(interp, labelName, argc - 2, argv + 2, "xeq");
    if(found == CATFN_OK) {
      return JIM_OK;
    }
    if(found == CATFN_ERROR) {
      return JIM_ERR;
    }
    #if defined(UTF8_FAIL_DEBUG)
      // Label lookup missed. Dump both encodings so a conversion fault is visible.
      // utf8 is the raw Jim input, internal is what findNamedLabel actually searched for.
      printf("xeq: miss; utf8='%s' internal=", labelName);
      for(const unsigned char *p = (const unsigned char *)internalLabel; *p; ++p) {
        printf("%02X ", *p);
      }
      printf("\n");
    #endif // UTF8_FAIL_DEBUG
    Jim_SetResultFormatted(interp, "xeq: '%s' not found as label or function", labelName);
    return JIM_ERR;
  }

  dynamicMenuItem = -1;  // clear stale dynamic menu context
  reallyRunFunction(ITM_XEQ, (uint16_t)label);
  dslRenderPendingPlot();
  dslEndOfCommand();
  return JIM_OK;
}

/**
 * Helper for pressOne() to handle the common elements for each keypress.
 */
static int injectScriptKey(Jim_Interp *interp, const char *keyCode, uint32_t keyval) {
  if(!(headlessMode ? scriptInjectKeyHeadless(keyval) : scriptInjectGtkKey(keyval))) {
    Jim_SetResultFormatted(interp, "press: failed to inject key '%s'", keyCode);
    return JIM_ERR;
  }
  return JIM_OK;
}

/**
 * The timer callbacks mainLoop() installs. A script runs without the main loop and leaves every callback pointer unset, and a key press starts and fires
 * timers.
 */
static void configureKeyTimers(void) {
  static bool_t timersConfigured = false;
  if(timersConfigured) {
    return;
  }
  fnTimerReset();
  fnTimerConfig(TO_FG_LONG, refreshFn, TO_FG_LONG);
  fnTimerConfig(TO_CL_LONG, refreshFn, TO_CL_LONG);
  fnTimerConfig(TO_FG_TIMR, refreshFn, TO_FG_TIMR);
  fnTimerConfig(TO_FN_LONG, refreshFn, TO_FN_LONG);
  fnTimerConfig(TO_FN_EXEC, execFnTimeout, 0);
  fnTimerConfig(TO_3S_CTFF, shiftCutoff, TO_3S_CTFF);
  fnTimerConfig(TO_CL_DROP, fnTimerDummy1, TO_CL_DROP);
  fnTimerConfig(TO_AUTO_REPEAT, execAutoRepeat, 0);
  fnTimerConfig(TO_TIMER_APP, execTimerApp, 0);
  fnTimerConfig(TO_ASM_ACTIVE, refreshFn, TO_ASM_ACTIVE);
  fnTimerConfig(TO_KB_ACTV, fnTimerEndOfActivity, TO_KB_ACTV);
  timersConfigured = true;
}

/**
 * A press of a calculator key and its release, each processed before the next comes, as a key pressed and let go on the calculator.
 */
static void clickKey(const char *data) {
  keyPushKey(data, true, 1);
  keyDispatchNow();
  keyPushKey(data, false, 1);
  keyDispatchNow();
}

/**
 * @f and @g press the f and the g key of the layout. The C47 has one key for both, pressed once for f and twice for g.
 */
static int pressShift(Jim_Interp *interp, bool_t g) {
  const calcKey_t *keys = getSystemFlag(FLAG_USER) ? kbd_usr : kbd_std;
  int fgKey = -1;
  char data[12]; // 10 digits + minus sign + trailing 0
  for(int i = 0; i < 37; i++) {
    if(keys[i].primary == (g ? ITM_SHIFTg : ITM_SHIFTf)) {
      snprintf(data, sizeof(data), "%02d", i);
      clickKey(data);
      return JIM_OK;
    }
    if(keys[i].primary == KEY_fg) {
      fgKey = i;
    }
  }
  if(fgKey < 0) {
    Jim_SetResultFormatted(interp, "press: the keyboard has no %s key", g ? "g" : "f");
    return JIM_ERR;
  }
  snprintf(data, sizeof(data), "%02d", fgKey);
  clickKey(data);
  if(g) {
    clickKey(data);
  }
  return JIM_OK;
}

/**
 * pressOne <keycode> - Fake a Gtk keypress event for a single
 * calculator keyboard key.  At the moment, it only understands
 * events corresponding to ASCII characters, plus a symbolic "ENTER".
 */
/**
 * press with --remote: the key as the request K takes it. A character of the PC keyboard has no key of the calculator, except Enter and R/S.
 */
static int remotePressOne(Jim_Interp *interp, const char *keyCode) {
  char request[32], answer[64];
  const char *key = NULL;

  if(keyCode[0] == 'F' && keyCode[1] >= '1' && keyCode[1] <= '6' && keyCode[2] == '\0') {
    key = keyCode;
  }
  else if(strcmp(keyCode, "@f") == 0 || strcmp(keyCode, "@g") == 0) {
    key = keyCode + 1;
  }
  else if(strncmp(keyCode, "@k ", 3) == 0 && strlen(keyCode) == 5) {
    key = keyCode + 3;
  }
  else if(strcasecmp(keyCode, "ENTER") == 0) {
    key = "12";
  }
  else if(strcasecmp(keyCode, "R/S") == 0) {
    key = "35";
  }
  if(key == NULL) {
    Jim_SetResultFormatted(interp, "press: '%s' with --remote: expected F1..F6, @f, @g, \"@k NN\" with NN 00..36, Enter or R/S", keyCode);
    return JIM_ERR;
  }
  snprintf(request, sizeof(request), "K %s", key);
  if(remoteCall(interp, "press", request, answer, sizeof(answer), REMOTE_PROGRAM_MS) != JIM_OK) {
    return JIM_ERR;
  }
  remoteReportError(answer);
  return JIM_OK;
}

static int pressOne(Jim_Interp *interp, const char *keyCode) {
  if(remoteActive()) {
    return remotePressOne(interp, keyCode);
  }
  configureKeyTimers();
  if(keyCode[0] == 'F' && keyCode[1] >= '1' && keyCode[1] <= '6' && keyCode[2] == '\0') {
    clickKey(keyCode + 1);
    fnTimerExec(TO_FN_EXEC);              // the single press waits for a second one; it runs now, as the next key makes it run
    return JIM_OK;
  }
  if(keyCode[0] == 'F' && keyCode[1] >= '1' && keyCode[1] <= '9') {
    // F7..F18 replay what execFnTimeout emits after the double-tap window: shifts already reset, the row folded into the key digit ('7'.. for f, '='.. for g).
    long n = strtol(keyCode + 1, NULL, 10);
    if(n >= 7 && n <= 18) {
      char charKey[2] = { (char)('0' + n), 0 };
      shiftF = false;
      shiftG = false;
      btnFnClicked(NULL, (gpointer)charKey);
      return JIM_OK;
    }
  }
  if(strcmp(keyCode, "@f") == 0 || strcmp(keyCode, "@g") == 0) {
    return pressShift(interp, keyCode[1] == 'g');
  }
  if(strncmp(keyCode, "@k ", 3) == 0) {
    const char *keyId = keyCode + 3;
    if(strlen(keyId) != 2 || keyId[0] < '0' || keyId[0] > '9' || keyId[1] < '0' || keyId[1] > '9') {
      Jim_SetResultFormatted(interp, "press: invalid @k token '%s' (expected '@k NN')", keyCode);
      return JIM_ERR;
    }
    // kbd_std_*/kbd_usr hold 37 keys; see c47.h and the kbd_usr declaration in c47.c. No caller range-checks the index.
    const int keyNumber = (keyId[0] - '0') * 10 + (keyId[1] - '0');
    if(keyNumber >= 37) {
      Jim_SetResultFormatted(interp, "press: '%s' is out of range (physical keys are 00..36)", keyCode);
      return JIM_ERR;
    }
    clickKey(keyId);
    return JIM_OK;
  }

  if(strlen(keyCode) == 1) {
    /* Presume the ASCII value of the char == the GTK_KEY_* value */
    uint32_t keyval = (uint32_t)(unsigned char)keyCode[0];
    return injectScriptKey(interp, keyCode, keyval);
  } else if(strcasecmp(keyCode, "ENTER") == 0) {
    /* The Gtk "Return" keypress event code is ugly; allow the user
           to give this symbolic name instead. */
    return injectScriptKey(interp, keyCode, GDK_KEY_Return);
  } else if(strcasecmp(keyCode, "R/S") == 0) {
    /* to give this symbolic name instead. */
    return injectScriptKey(interp, keyCode, GDK_KEY_backslash);
  }

  Jim_SetResultFormatted(interp, "press: Invalid key code '%s' (expected F1..F6, F7..F18 for the deferred f/g rows, @f, @g, \"@k NN\" with NN 00..36, a single char, Enter or R/S)", keyCode);
  return JIM_ERR;
}

/**
 * nim <string> - Add a string to the NIM buffer
 */
static int nimCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "nim: missing string argument", -1);
    return JIM_ERR;
  }
  long long digits = 0;
  for(const char *p = Jim_String(argv[1]); *p != 0 && *p != 'e' && *p != 'E'; p++) {
    if(*p >= '0' && *p <= '9') {
      digits++;
    }
  }
  if(digits > MAX_LONG_INTEGER_DIGITS) {  // mantissa digits, counted before any key reaches NIM
    char got[DSL_NUM_LEN], mx[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "nim: %s digits exceed max length %s", dslNum(got, digits), dslNum(mx, (long long)MAX_LONG_INTEGER_DIGITS));
    return JIM_ERR;
  }
  if(remoteActive()) {  // The keys the number entry below gives, for the request N: the digits, '.', E, and C for CHS where the entry below sends it
    char keys[MAX_LONG_INTEGER_SIZE_IN_BITS + 40], request[sizeof(keys) + 4], answer[64];
    size_t k = 0;
    bool_t inExponent = FALSE, mantissaNeg = FALSE, exponentNeg = FALSE, signEmitted = FALSE;
    const char *start = Jim_String(argv[1]);
    for(const char *p = start; *p != 0 && k < sizeof(keys) - 4; p++) {
      if(*p >= '0' && *p <= '9') {
        keys[k++] = *p;
      } else if(*p == '.' || *p == ',') {
        keys[k++] = '.';
      } else if(*p == '-' && !inExponent && p == start) {
        mantissaNeg = TRUE;
      } else if(*p == '-' && inExponent && (*(p - 1) == 'e' || *(p - 1) == 'E')) {
        exponentNeg = TRUE;
      } else if(*p == 'e' || *p == 'E') {
        if(mantissaNeg && !signEmitted) {
          keys[k++] = 'C';
          signEmitted = TRUE;
        }
        inExponent = TRUE;
        keys[k++] = 'E';
      } else if(*p != ' ') {
        char pos[DSL_NUM_LEN];
        Jim_SetResultFormatted(interp, "nim: invalid character at position %s", dslNum(pos, (long long)(p - start)));
        return JIM_ERR;
      }
    }
    if(mantissaNeg && !signEmitted) {
      keys[k++] = 'C';
    }
    if(exponentNeg) {
      keys[k++] = 'C';
    }
    keys[k] = 0;
    snprintf(request, sizeof(request), "N %s", keys);
    return remoteCall(interp, "nim", request, answer, sizeof(answer), REMOTE_ANSWER_MS);
  }
  if(temporaryInformation != TI_NO_INFO) {  // incoming digits clear the temporary information as processKeyAction does for a digit key; displayNim then caps the entry
    if(SHOWMODE) {
      closeShowMenu();
    }
    temporaryInformation = TI_NO_INFO;
    screenUpdatingMode = SCRUPD_AUTO;
    screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
  }
  if(calcMode == CM_GRAPH) {  // incoming digits, change modes and go to the GRAPHS input page as the keyboard digit path does; addItemToNimBuffer opens NIM only from CM_NORMAL
    calcMode = CM_NORMAL;
    showSoftmenu(-MNU_GRAPHS);
    screenUpdatingMode &= SCRUPD_MANUAL_MENU;
    refreshScreen(212);                //dsl.c owns trace id range 210..219
  }
  printf("NIM: ");  // NIM sequentially accepts numerals and - as typed. That means -4.5E-5 is to be entered as [4.5 - E5 -] and this is automated below
  const char *start = Jim_String(argv[1]);
  bool_t inExponent = FALSE;
  bool_t mantissaNeg = FALSE;
  bool_t exponentNeg = FALSE;
  bool_t signEmitted = FALSE;  // mantissa CHS already sent before E
  for(const char *p = start; *p != 0; p++) {
    printf("%c", *p);
    int16_t item;
    if(*p >= '0' && *p <= '9') {
      item = ITM_0 + (*p - '0');
    } else if(*p == '.' || *p == ',') {
      item = ITM_PERIOD;
    } else if(*p == '-') {
      // Defer the sign: a leading '-' negates the mantissa, a '-' right after E negates the exponent. Either
      // way the CHS is applied after that component's digits, simulate key entry (you type 4 then CHS, not -4).
      if(!inExponent && p == start) {
        mantissaNeg = TRUE;
      } else if(inExponent && (*(p - 1) == 'e' || *(p - 1) == 'E')) {
        exponentNeg = TRUE;
      } else {
        printf("\n");
        fflush(stdout);
        char pos[DSL_NUM_LEN];
        Jim_SetResultFormatted(interp, "nim: unexpected '-' at position %s", dslNum(pos, (long long)(p - start)));
        return JIM_ERR;
      }
      continue;
    } else if(*p == 'e' || *p == 'E') {
      // Mantissa is complete: emit its deferred sign before the E.
      if(mantissaNeg && !signEmitted) {
        addItemToNimBuffer(ITM_CHS);
        refreshRegisterLine(REGISTER_X);
        signEmitted = TRUE;
      }
      inExponent = TRUE;
      item = ITM_EXPONENT;
    } else if(*p == ' ') {
      //break;  // space terminates the number
      continue;  // skip embedded spaces
    } else {
      printf("\n");
      fflush(stdout);
      char ch[2] = {*p, 0};                                                     // one character reaches the formatter as a string, not as %c
      Jim_SetResultFormatted(interp, "nim: invalid character '%s' (expected 0-9, . , - e E or space)", ch);
      return JIM_ERR;
    }
    addItemToNimBuffer(item);
    refreshRegisterLine(REGISTER_X);
  }
  // Emit any still-pending signs at end of number.
  if(mantissaNeg && !signEmitted) {
    addItemToNimBuffer(ITM_CHS);  // no exponent: mantissa sign at end
    refreshRegisterLine(REGISTER_X);
  }
  if(exponentNeg) {
    addItemToNimBuffer(ITM_CHS);  // exponent sign at end
    refreshRegisterLine(REGISTER_X);
  }

  printf("\n");
  fflush(stdout);
  closeNim();
  return JIM_OK;
}

/**
 * press <keycode> - Press a keyboard key (like pressing the button)
 */
static int pressCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "press: missing key code argument", -1);
    return JIM_ERR;
  }

  if(Jim_IsList(argv[1])) {
    int listLen = Jim_ListLength(interp, argv[1]);
    for(int i = 0; i < listLen; i++) {
      Jim_Obj *elemObj;
      if(Jim_ListIndex(interp, argv[1], i, &elemObj, JIM_NONE) != JIM_OK) {
        return JIM_ERR;
      }
      const char *keyCode = Jim_String(elemObj);
      if(pressOne(interp, keyCode) != JIM_OK) {
        return JIM_ERR;
      }
    }
  } else {
    const char *keyCode = Jim_String(argv[1]);
    if(pressOne(interp, keyCode) != JIM_OK) {
      return JIM_ERR;
    }
  }

  dslEndOfCommand();
  return JIM_OK;
}

static int snapAnyCmd(int argc, Jim_Obj *const *argv, void (*capture)(uint16_t));

/**
 * hold <keycode> <ms> [<basename>] - Hold a key down for <ms> milliseconds, then release it. Only "@k NN" and F1..F6 are held; the shifts and the ASCII
 * injections have no separate press and release. The main loop is what services the timers in a GUI run, so the wait below calls
 * refreshTimer() itself every 5 ms. This is what makes the long press ladder reachable headless.
 * A basename captures the screen while the key is still down, which is the only way to read the command preview a long press paints.
 */
static int remoteSnap(Jim_Interp *interp, int argc, Jim_Obj *const *argv, void (*capture)(uint16_t), bool_t screenTaken);

static int holdCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {                         // The remote calculator keeps the key down and runs its timers; with a basename it sends its screen while the key is down
    char request[48], answer[64];
    unsigned error = 0, rows = 0, eightLevels = 0;
    long ms;
    const char *keyCode = (argc == 3 || argc == 4) ? Jim_String(argv[1]) : "";
    bool_t fnKey = (keyCode[0] == 'F' && keyCode[1] >= '1' && keyCode[1] <= '6' && keyCode[2] == '\0');

    if((argc != 3 && argc != 4) || Jim_GetLong(interp, argv[2], &ms) != JIM_OK || ms < 0 || ms > 60000
       || (!fnKey && (strncmp(keyCode, "@k ", 3) != 0 || strlen(keyCode) != 5))) {
      Jim_SetResultString(interp, "hold: expected <F1..F6 or \"@k NN\"> <milliseconds up to 60000> [<basename>]", -1);
      return JIM_ERR;
    }
    snprintf(request, sizeof(request), "H %s %ld %d", fnKey ? keyCode : keyCode + 3, ms, argc == 4 ? 1 : 0);
    if(remoteCall(interp, "hold", request, answer, sizeof(answer), (uint32_t)ms + REMOTE_ANSWER_MS) != JIM_OK) {
      return JIM_ERR;
    }
    if(sscanf(answer, "OK %u %u %u", &error, &rows, &eightLevels) < 2) {
      Jim_SetResultFormatted(interp, "hold: the remote calculator answers %s", answer);
      return JIM_ERR;
    }
    if(rows > 0) {
      Jim_Obj *snapArgv[2] = {argv[0], argv[3]};
      if(remoteSnapData(interp, eightLevels, "hold") != JIM_OK || remoteSnap(interp, 2, snapArgv, fnSNAP, true) != JIM_OK) {
        return JIM_ERR;
      }
    }
    snprintf(answer, sizeof(answer), "OK %u", error);
    remoteReportError(answer);
    return JIM_OK;
  }
  long ms;

  configureKeyTimers();

  if(argc != 3 && argc != 4) {
    Jim_SetResultString(interp, "hold: expected <keycode> <milliseconds> [<basename>]", -1);
    return JIM_ERR;
  }
  if(Jim_GetLong(interp, argv[2], &ms) != JIM_OK) {
    return JIM_ERR;
  }

  const char *keyCode = Jim_String(argv[1]);
  bool_t fnKey = (keyCode[0] == 'F' && keyCode[1] >= '1' && keyCode[1] <= '6' && keyCode[2] == '\0');

  if(!fnKey && strncmp(keyCode, "@k ", 3) != 0) {
    Jim_SetResultFormatted(interp, "hold: '%s' is not F1..F6 or \"@k NN\"", keyCode);
    return JIM_ERR;
  }

  const char *data = fnKey ? keyCode + 1 : keyCode + 3;

  keyPushKey(data, true, 1);
  keyDispatchNow();

  for(long elapsed = 0; elapsed < ms; elapsed += 5) {
    usleep(5000);
    refreshTimer();
    if(elapsed % SCREEN_REFRESH_PERIOD == 0) {          // the main loop refreshes the screen each SCREEN_REFRESH_PERIOD, which is what expires the command preview
      refreshLcd();
      lcd_refresh();
    }
  }

  if(argc == 4) {
    Jim_Obj *snapArgv[2] = {argv[0], argv[3]};
    snapAnyCmd(2, snapArgv, fnSNAP);
  }

  keyPushKey(data, false, 1);
  keyDispatchNow();
  if(fnKey) {
    fnTimerExec(TO_FN_EXEC);              // a release below the first stage leaves the single press waiting for a second one; it runs now
  }

  dslEndOfCommand();
  return JIM_OK;
}

/**
 * loadst [<filename>] - Load state from file
 */
static int loadstCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteFileItem(interp, "loadst", argc > 1 ? Jim_String(argv[1]) : NULL, ITM_LOADST, "-");
  }
  if(argc > 1) {
    strncpy(_ioFileNameOverride, Jim_String(argv[1]), C47_PATH_MAX - 1);
    _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
  }

  fnLoad(LM_STATE_LOAD);
  return JIM_OK;
}

/**
 * savest [<filename>] - Save state to file
 */
static int savestCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteFileItem(interp, "savest", argc > 1 ? Jim_String(argv[1]) : NULL, ITM_SAVEST, "-");
  }
  if(argc > 1) {
    strncpy(_ioFileNameOverride, Jim_String(argv[1]), C47_PATH_MAX - 1);
    _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
  }

  fnSave(SM_STATE_SAVE);
  return JIM_OK;
}

/**
 * iofile <filename> - Set the one-shot file name override and call nothing, so the next file function reached by
 * key press or by item takes that name instead of the chooser. The file commands below set it for themselves.
 */
static int iofileCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc != 2) {
    Jim_SetResultString(interp, "iofile: usage: iofile <filename>", -1);
    return JIM_ERR;
  }
  if(remoteActive()) {                         // The next file function of the remote calculator takes it, there
    return remoteFileItem(interp, "iofile", Jim_String(argv[1]), -1, "-");
  }

  strncpy(_ioFileNameOverride, Jim_String(argv[1]), C47_PATH_MAX - 1);
  _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
  return JIM_OK;
}

/**
 * impreg [<filename>] - Import a data (.d47) register file, IMPORTr with a filename override so the
 * GTK file chooser is bypassed in headless runs. Mirrors loadst.
 */
static int impregCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteFileItem(interp, "impreg", argc > 1 ? Jim_String(argv[1]) : NULL, ITM_IMPREGS, "-");
  }
  if(argc > 1) {
    strncpy(_ioFileNameOverride, Jim_String(argv[1]), C47_PATH_MAX - 1);
    _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
  }

  fnLoadRegisters(NOPARAM);
  return JIM_OK;
}

/**
 * expreg <register> [<filename>] - Export one register to a data (.d47) file, EXPreg with a filename
 * override so the GTK file chooser is bypassed in headless runs. Mirrors savest; register as for reg.
 */
static int expregCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "expreg: missing register argument", -1);
    return JIM_ERR;
  }
  if(remoteActive()) {
    char word[140];
    if(remoteRegisterWord(interp, ITM_EXPX, Jim_String(argv[1]), word, sizeof(word)) != JIM_OK) {
      return JIM_ERR;
    }
    return remoteFileItem(interp, "expreg", argc > 2 ? Jim_String(argv[2]) : NULL, ITM_EXPX, word);
  }

  uint16_t param;
  if(dslParseRegisterArg(interp, ITM_STO, Jim_String(argv[1]), &param) != JIM_OK) {
    return JIM_ERR;
  }

  if(argc > 2) {
    strncpy(_ioFileNameOverride, Jim_String(argv[2]), C47_PATH_MAX - 1);
    _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
  }

  fnSaveRegister(param);
  return JIM_OK;
}

/**
 * expnrg <n> [<filename>] - Export registers R00..R(n-1) to a data (.d47) file, EXPnrg with a
 * filename override so the GTK file chooser is bypassed in headless runs. Mirrors expreg.
 */
static int expnrgCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc < 2) {
    Jim_SetResultString(interp, "expnrg: missing register count argument", -1);
    return JIM_ERR;
  }

  long n;
  if(Jim_GetLong(interp, argv[1], &n) != JIM_OK || n < 1 || n > LAST_SPARE_REGISTER + 1) {
    Jim_SetResultFormatted(interp, "expnrg: invalid register count '%#s'", argv[1]);
    return JIM_ERR;
  }

  if(remoteActive()) {
    char number[16];
    snprintf(number, sizeof(number), "%ld", n);
    return remoteFileItem(interp, "expnrg", argc > 2 ? Jim_String(argv[2]) : NULL, ITM_EXPNREG, number);
  }

  if(argc > 2) {
    strncpy(_ioFileNameOverride, Jim_String(argv[2]), C47_PATH_MAX - 1);
    _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';
  }

  fnSaveNRegisters((uint16_t)n);
  return JIM_OK;
}

/**
 * tsvfnSet <basename> <kind> - Set the TSV file name override to basename.kind.TSV
 */
static void tsvfnSet(const char *baseName, const char *kind) {
  snprintf(filename_csv, sizeof(filename_csv), "%s.%s.TSV", baseName, kind);
  preventFilenameTimeout();
  clearSystemFlag(FLAG_PRTACT);
  printf("Overrode TSV file name to %s\n", filename_csv);
  fflush(stdout);
}

/**
 * tsvfnClear - Clear the TSV file name override
 */
static void tsvfnClear(void) {
  cancelFilename = true;
  filename_csv[0] = '\0';
  mem__32 = 0;
  printf("Cleared TSV file name override\n");
  fflush(stdout);
}

/**
 * snapAnyCmd - The body of snap, snapmenu and snapx.  The capture function decides which band of the screen is written, and the file names are the same for all three.
 */
static int snapAnyCmd(int argc, Jim_Obj *const *argv, void (*capture)(uint16_t)) {
  if(argc > 1) {
    const char *baseName = Jim_String(argv[1]);
    char bmpFileName[C47_PATH_MAX];

    snprintf(bmpFileName, sizeof(bmpFileName), "%s.bmp", baseName);
    strncpy(_ioFileNameOverride, bmpFileName, C47_PATH_MAX - 1);
    _ioFileNameOverride[C47_PATH_MAX - 1] = '\0';

    tsvfnSet(baseName, "REGS");
  }

  capture(0);
  if(argc > 1) {
    tsvfnClear();
  }

  return JIM_OK;
}

/**
 * snap [<basename>] - Wrap SNAP, the whole screen.  With a name it produces basename.bmp and basename.REGS.TSV, and without one the dated file name is used instead.
 */
/**
 * snap, snapmenu and snapx with --remote: the screen and the stack of the remote calculator come to this side, unless they came already with
 * hold, and the capture writes them as it writes the screen of this side, without the refresh that would draw this side's screen over them.
 */
static int remoteSnap(Jim_Interp *interp, int argc, Jim_Obj *const *argv, void (*capture)(uint16_t), bool_t screenTaken) {
  const char *cmdName = Jim_String(argv[0]);
  char answer[64];
  unsigned rows = 0, eightLevels = 0;
  bool_t savedSkip = snapSkipRefresh;

  if(!screenTaken) {
    if(remoteCall(interp, cmdName, "D", answer, sizeof(answer), REMOTE_ANSWER_MS) != JIM_OK) {
      return JIM_ERR;
    }
    if(sscanf(answer, "OK %u %u", &rows, &eightLevels) != 2 || rows != SCREEN_HEIGHT || remoteSnapData(interp, eightLevels, cmdName) != JIM_OK) {
      Jim_SetResultFormatted(interp, "%s: the remote screen did not come whole", cmdName);
      return JIM_ERR;
    }
  }
  snapSkipRefresh = true;
  snapAnyCmd(argc, argv, capture);
  snapSkipRefresh = savedSkip;
  return JIM_OK;
}

static int snapCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteSnap(interp, argc, argv, fnSNAP, false);
  }
  return snapAnyCmd(argc, argv, fnSNAP);
}

/**
 * snapmenu [<basename>] - Wrap SNAPMENU, the softkey menu band alone, which is the band --dumpMenus1 writes.  The output files are named exactly as snap names them.
 */
static int snapmenuCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteSnap(interp, argc, argv, fnSNAPMENU, false);
  }
  return snapAnyCmd(argc, argv, fnSNAPMENU);
}

/**
 * snapx [<basename>] - Wrap SNAPX, the band above the menu, which is the register X line in the big bold numericFont.  Output file names are exactly as snap writes them.
 */
static int snapxCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteSnap(interp, argc, argv, fnSNAPXNonBold, false);
  }
  return snapAnyCmd(argc, argv, fnSNAPXNonBold);
}

/**
 * prttext - Return the UTF-8 characters of the HP 82240 print-out. Graphic ESC columns are excluded.
 * prttext clear - Clear the print-out paper and text buffers.
 */
static int prttextCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc == 1) {
    Jim_SetResultString(interp, printerWindowGetText(), -1);
    return JIM_OK;
  }
  if(argc == 2 && strcmp(Jim_String(argv[1]), "clear") == 0) {
    printerWindowClear();
    Jim_SetResultString(interp, "", -1);
    return JIM_OK;
  }
  Jim_SetResultString(interp, "prttext: expected no args, or clear", -1);
  return JIM_ERR;
}

/**
 * prtsnap [<basename>] - Write the HP 82240 paper roll as a 1-bit BMP. With a name it produces basename.bmp; without one a dated file name is used.
 */
static int prtsnapCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  char bmpFileName[C47_PATH_MAX];

  if(argc > 2) {
    Jim_SetResultString(interp, "prtsnap: expected [<basename>]", -1);
    return JIM_ERR;
  }
  if(argc == 2) {
    snprintf(bmpFileName, sizeof(bmpFileName), "%s.bmp", Jim_String(argv[1]));
  }
  else {
    time_t rawTime;
    struct tm *timeInfo;

    time(&rawTime);
    timeInfo = localtime(&rawTime);
    strftime(bmpFileName, sizeof(bmpFileName), "%Y%m%d-%H%M%S00-prt.bmp", timeInfo);
    for(int i = 0; i < 100; i++) {
      FILE *existing;

      bmpFileName[15] = (char)('0' + i / 10);
      bmpFileName[16] = (char)('0' + i % 10);
      existing = fopen(bmpFileName, "rb");
      if(existing == NULL) {
        break;
      }
      fclose(existing);
    }
  }

  if(!printerWindowWriteBmp(bmpFileName)) {
    Jim_SetResultFormatted(interp, "prtsnap: cannot write %s", bmpFileName);
    return JIM_ERR;
  }
  Jim_SetResultString(interp, bmpFileName, -1);
  return JIM_OK;
}

/**
 * disprealx - Return a real X as the display shows it, the rounded as-displayed text that displayValueX takes under the live format. A non-real X returns nothing.
 */
static int disprealxCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(argc != 1) {
    char got[DSL_NUM_LEN];
    Jim_SetResultFormatted(interp, "disprealx: wrong # args: expected 0, got %s", dslNum(got, argc - 1));
    return JIM_ERR;
  }
  if(remoteActive()) {                         // The remote calculator gives its X as displayed, in hexadecimal digits
    char answer[4 + 2 * DISPLAY_VALUE_LEN], text[DISPLAY_VALUE_LEN];
    size_t length = 0;
    if(remoteCall(interp, "disprealx", "Q", answer, sizeof(answer), REMOTE_ANSWER_MS) != JIM_OK) {
      return JIM_ERR;
    }
    for(const char *hex = answer + 2; *hex == ' ' || (hex[0] != '\0' && hex[1] != '\0'); ) {
      unsigned value = 0;
      if(*hex == ' ') {
        hex++;
        continue;
      }
      if(sscanf(hex, "%2x", &value) != 1 || length >= sizeof(text) - 1) {
        break;
      }
      text[length++] = (char)value;
      hex += 2;
    }
    text[length] = '\0';
    Jim_SetResultString(interp, text, -1);
    return JIM_OK;
  }
  if(getRegisterDataType(REGISTER_X) != dtReal34) {
    Jim_SetResultString(interp, "", -1);                            // only a real34 X fills displayValueX safely; other types return nothing
    return JIM_OK;
  }

  uint8_t savedTemporaryInformation = temporaryInformation;
  temporaryInformation = TI_NO_INFO;  // a pending TI, such as the reset splash, would replace the X line
  updateDisplayValueX = true;
  displayValueX[0] = 0;
  refreshRegisterLine(REGISTER_X);
  updateDisplayValueX = false;
  temporaryInformation = savedTemporaryInformation;

  Jim_SetResultString(interp, displayValueX, -1);
  return JIM_OK;
}

/**
 * tsvfn [<path>] - Set the TSV output file name.  Affects virtual
 * printing, stats, graphs…  With no argument: clear the override.
 */
static int tsvfnCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  if(remoteActive()) {
    return remoteRefused(interp, "tsvfn", "the calculator writes no TSV file; snap writes basename.REGS.TSV on this side");
  }
  if(argc > 1) {
    tsvfnSet(Jim_String(argv[1]), "T47");
  } else {
    tsvfnClear();
  }
  return JIM_OK;
}

static void reportIfDslErrorAndEnd(Jim_Interp *interp, int ret) {
  if(ret != JIM_OK) {
    const char *errorMsg = Jim_GetString(Jim_GetResult(interp), NULL);
    fprintf(stderr, "%s\n", errorMsg);
    fflush(stderr);

    // Try to get and print stack trace
    Jim_Obj *traceObj = Jim_GetVariableStr(interp, "errorInfo", 0);
    if(traceObj) {
      const char *trace = Jim_GetString(traceObj, NULL);
      fprintf(stderr, "%s\n", trace);
      fflush(stderr);
    }
  } else {
    printf("End of script.\n- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -\n");
    printRegisterToConsole(REGISTER_X, "Register X:", "\n");
    fflush(stdout);
  }
}

// =====================================================================
// DSL Execution - Reads a line at a time from the script and passes it
// to Jim Tcl for evaluation.
// =====================================================================

int executeScript(const char *scriptFile) {
  int ret;

  Jim_Interp *interp = g_dsl_interpreter;
  if(strcmp(scriptFile, "-") == 0) {
    ret = Jim_Eval(interp, "package require aio;"
                           "eval [info source [stdin read] stdin 1]");
  } else {
    // Read from file
    ret = Jim_EvalFile(interp, scriptFile);
  }

  reportIfDslErrorAndEnd(interp, ret);

  return ret;
}

int executeCommand(const char *command) {
  int ret;

  Jim_Interp *interp = g_dsl_interpreter;
  ret = Jim_Eval(interp, command);

  reportIfDslErrorAndEnd(interp, ret);

  return ret;
}

// =====================================================================
// DSL initialization
// =====================================================================

/**
 * serve <seconds> - Answers the requests of t47 --remote for that long, as the simulator does from its serial console timer: S.CON and T47 must be set.
 * With it a t47 run takes the place of the calculator at the other end of --remote.
 */
static int serveCmd(Jim_Interp *interp, int argc, Jim_Obj *const *argv) {
  long seconds;
  if(argc != 2 || dslParseIntArg(interp, "serve", Jim_String(argv[1]), 1, 86400, &seconds) != JIM_OK) {
    if(argc != 2) {
      Jim_SetResultString(interp, "serve: expected the seconds to answer requests", -1);
    }
    return JIM_ERR;
  }
  if(remoteActive()) {
    return remoteRefused(interp, "serve", "this side drives a calculator and serves none");
  }
  gint64 end = g_get_monotonic_time() + (gint64)seconds * G_USEC_PER_SEC;
  while(g_get_monotonic_time() < end) {
    usbconPoll();
    serialConsoleRequestPoll();
    dslProcessKeyBuffer();
    g_usleep(1000);
  }
  return JIM_OK;
}

void initDSL(void) {
  scriptingActive = TRUE;

  // unbuffered for the DSL session so all output is visible immediately.
  setvbuf(stdout, NULL, _IONBF, 0);
  setvbuf(stderr, NULL, _IONBF, 0);

  // Create Jim interpreter
  Jim_Interp *interp = g_dsl_interpreter = Jim_CreateInterp();

  // Register core Tcl commands
  Jim_RegisterCoreCommands(interp);
  Jim_InitStaticExtensions(interp);

  // Register 🟧 CAT FCNS entries as global commands.
  char cmdName[64];
  size_t added = 0, total = 0;
  if(dumpDslCmds) {
    dslDumpFile = fopen(dslOpsFileName, "w");
    if(dslDumpFile != NULL) {
      fprintf(dslDumpFile, "C47/R47 ops registered as T47 commands\n");
      fprintf(dslDumpFile, "\n");
      fprintf(dslDumpFile, "%s\t%s\t%s\t%s\n", "nnnn", "reg", "cat", "menu");
      fprintf(dslDumpFile, "%s\t%s\t%s\t%s\n", "----", "---", "---", "----");
    }
  }
  for(int i = 0; i < LAST_ITEM; ++i) {
    item_t item = indexOfItems[i];
    const uint16_t itemCategory = item.status & CAT_STATUS;
    if(itemCategory == CAT_FNCT || (itemCategory == CAT_RVAR && (item.status & PTP_STATUS) == PTP_NONE)) { // a reserved variable that is a program step, the TVM variables, registers as a command alongside the functions
      ++total;
      void *idx = (void *)(intptr_t)i;
      char catName[64];
      char smName[64];
      stringToUtf8(item.itemCatalogName, (uint8_t *)catName);
      stringToUtf8(item.itemSoftmenuName, (uint8_t *)smName);
      // Pass the original internal names to registerCatFn; it converts to UTF-8 itself. The catName/smName UTF-8
      // copies above are only for the dump columns. Passing them in here would double-convert and corrupt glyphs.
      bool_t reg = registerCatFn(interp, item.itemCatalogName, idx, cmdName, FALSE);
      if(!reg) {
        reg = registerCatFn(interp, item.itemSoftmenuName, idx, cmdName, TRUE);
      }
      if(reg) {
        ++added;
        if(dslDumpFile != NULL) {
          fprintf(dslDumpFile, "%d\t%s\t%s\t%s\n", i, cmdName, catName, smName);
        }
      }
    }
  }
  if(dslDumpFile != NULL) {
    fprintf(dslDumpFile, "\nRegistered %zu of %zu possible catalog functions.\n", added, total);
    fclose(dslDumpFile);
    dslDumpFile = NULL;
    printf("Registered commands written to %s.\n", dslOpsFileName);
    fflush(stdout);
    exit(0);
  }
  printf("Registered %zu of %zu possible catalog functions for T47.\n- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -\n", added, total);
  fflush(stdout);

  // Register DSL commands afterward so that our commands having the
  // same name as catalog functions override them.
  // clang-format off
  Jim_CreateCommand(interp, "asn",    asnCmd,    NULL, NULL);
  Jim_CreateCommand(interp, "catfn",  catfnCmd,  NULL, NULL);
  Jim_CreateCommand(interp, "flag",   flagCmd,   NULL, NULL);
  Jim_CreateCommand(interp, "hold",   holdCmd,   NULL, NULL);
  Jim_CreateCommand(interp, "item",   itemCmd,   NULL, NULL);
  Jim_CreateCommand(interp, "loadst", loadstCmd, NULL, NULL);
  Jim_CreateCommand(interp, "menu",   menuCmd,   NULL, NULL);
  Jim_CreateCommand(interp, "menus",  menusCmd,  NULL, NULL);
  Jim_CreateCommand(interp, "nim",    nimCmd,    NULL, NULL);
  Jim_CreateCommand(interp, "pemstate", pemstateCmd, NULL, NULL);
  Jim_CreateCommand(interp, "freezeclock", freezeclockCmd, NULL, NULL);
  Jim_CreateCommand(interp, "press",  pressCmd,  NULL, NULL);
  Jim_CreateCommand(interp, "reg",    regCmd,    NULL, NULL);
  Jim_CreateCommand(interp, "readp",  readpCmd,  NULL, NULL);
  Jim_CreateCommand(interp, "savest", savestCmd, NULL, NULL);
  Jim_CreateCommand(interp, "iofile", iofileCmd, NULL, NULL);
  Jim_CreateCommand(interp, "impreg", impregCmd, NULL, NULL);
  Jim_CreateCommand(interp, "expreg", expregCmd, NULL, NULL);
  Jim_CreateCommand(interp, "expnrg", expnrgCmd, NULL, NULL);
  Jim_CreateCommand(interp, "snap",   snapCmd,   NULL, NULL);
  Jim_CreateCommand(interp, "snapmenu", snapmenuCmd, NULL, NULL);
  Jim_CreateCommand(interp, "snapx",  snapxCmd,  NULL, NULL);
  Jim_CreateCommand(interp, "prttext", prttextCmd, NULL, NULL);
  Jim_CreateCommand(interp, "prtsnap", prtsnapCmd, NULL, NULL);
  Jim_CreateCommand(interp, "disprealx", disprealxCmd, NULL, NULL);
  Jim_CreateCommand(interp, "tsvfn",  tsvfnCmd,  NULL, NULL);
  Jim_CreateCommand(interp, "var",    varCmd,    NULL, NULL);
  Jim_CreateCommand(interp, "xeq",    xeqCmd,    NULL, NULL);
  Jim_CreateCommand(interp, "xportp", xportpCmd, NULL, NULL);
  Jim_CreateCommand(interp, "serve",  serveCmd,  NULL, NULL);

  if(remotePort != NULL && !remoteActive()) {
    char error[300];
    if(!remoteOpen(remotePort, error, sizeof(error))) {
      printf("--remote: %s\n", error);
      exit(1);
    }
    if(factoryReset) {   // --reset with --remote: the remote calculator is reset too, and keeps S.CON and T47
      char answer[64];
      if(!remoteRequest("Z", answer, sizeof(answer), REMOTE_ANSWER_MS) || strncmp(answer, "OK", 2) != 0) {
        printf("--remote: the reset of %s did not answer OK\n", remotePort);
        exit(1);
      }
    }
  }
  // clang-format on
}

// =====================================================================
// DSL cleanup
// =====================================================================

void cleanupDSL(void) {
  if(g_dsl_interpreter) {
    Jim_FreeInterp(g_dsl_interpreter);
    g_dsl_interpreter = NULL;
  }
}

#endif // PC_BUILD
