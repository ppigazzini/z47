// SPDX-License-Identifier: GPL-3.0-only
//
// T47 value parity: the Zig owner of upstream's src/t47/value.c
// (build/host/t47_value.zig) against value.c itself, in one binary.
//
// t47_value_oracle.c compiles value.c a second time under `oracle_` names beside
// the Zig owner. Both share one calculator -- the same registers, named
// variables, labels, menus and item table -- and one Jim interpreter, so a
// difference can only come from the code under test.
//
// WHAT IS COMPARED. For a parser: the status, the parameter it wrote, Jim's
// result text, TEMP_REGISTER_1's type, tag and value, the decNumber status the
// conversions raise, the calculator's error code, and how many named variables
// the call allocated. A call that allocates one leaves the fixture changed, so
// the fixture is rebuilt before the other side runs. For
// convertRegisterToString: the status and the whole output buffer, so a byte
// written past the text differs as well as the text.
//
// THE INPUTS. Every catalog item through dslParseParam with a corpus of
// arguments, and with the names of its own class: the global labels of the demo
// programs fnReset loads, the menus, the system flags. dslParseRegisterArg and
// dslParseFlagArg directly, as dsl.c calls them. parseValueToTempRegister over a
// written corpus and a seeded generated one, each result then rendered by both
// sides of convertRegisterToString, which also renders a register of every type
// under each of the four radix marks. The lane fails when a value type or a name
// class never came up, so a corpus that stops reaching a branch is reported
// rather than passed.

#include <c47.h>
#include <jim.h>

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../../upstream/src/t47/value.h"
#include "../common/harness_resource_budget.h"

// Screen/GUI globals the core references; normally testSuite.c's. Headless here.
GtkWidget      *screen;
calcKeyboard_t  calcKeyboard[43];
int             currentBezel;
int16_t         screenStride;
uint32_t       *screenData;
bool_t          screenChange;
bool_t          gmpMemReported;

// Upstream's value.c under `oracle_` names; the unprefixed names in value.h are
// the Zig owner's exports.
const char *oracle_dslNum(char *buffer, long long value);
int oracle_convertRegisterToString(calcRegister_t regist, char *buffer, size_t bufferSize);
int oracle_dslParseParam(Jim_Interp *interp, int16_t index, const char *arg, uint16_t *outParam);
int oracle_dslParseFlagArg(Jim_Interp *interp, const char *arg, uint16_t *outParam);
int oracle_dslParseRegisterArg(Jim_Interp *interp, int16_t op, const char *arg, uint16_t *outParam);
int oracle_parseValueToTempRegister(Jim_Interp *interp, const char *valueArg);

static Jim_Interp *interp;
static long comparisons;
static int failures;

static void fail(const char *format, ...) {
  va_list args;
  va_start(args, format);
  printf("FAIL: ");
  vprintf(format, args);
  printf("\n");
  va_end(args);
  if(++failures >= 20) {
    printf("T47 VALUE PARITY: stopping after %d failures\n", failures);
    exit(1);
  }
}

// ---------------------------------------------------------------------------
// The fixture: a reset calculator, with the demo programs and their global
// labels fnReset loads, and named variables for the register parsers to find.
// ---------------------------------------------------------------------------
static const char *const fixtureVariables[] = {"TESTVAR", "x", "Vol", "\xce\x94v"};

static void buildFixture(void) {
  fnReset(CONFIRMED);
  for(size_t i = 0; i < sizeof(fixtureVariables) / sizeof(fixtureVariables[0]); i++) {
    char internalName[64];
    utf8ToString((const uint8_t *)fixtureVariables[i], internalName);
    allocateNamedVariable(internalName, dtReal34, REAL34_SIZE_IN_BLOCKS);
  }
}

// ---------------------------------------------------------------------------
// One side's outcome.
// ---------------------------------------------------------------------------
typedef struct {
  int      status;
  uint16_t param;
  char     result[2048];
  uint32_t dataType;
  uint32_t tag;
  uint8_t  value[2048];
  size_t   valueLength;
  int      allocated;
  uint32_t decStatus;
  uint8_t  errorCode;
} outcome_t;

static void resetSide(void) {
  Jim_SetEmptyResult(interp);
  reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
  real34SetZero(REGISTER_REAL34_DATA(TEMP_REGISTER_1));
  ctxtReal34.status = 0;
  lastErrorCode = 0;
}

static void captureTemp(outcome_t *outcome) {
  const uint8_t *data = (const uint8_t *)getRegisterDataPointer(TEMP_REGISTER_1);
  size_t length = 0;

  outcome->dataType = getRegisterDataType(TEMP_REGISTER_1);
  outcome->tag = getRegisterTag(TEMP_REGISTER_1);
  switch(outcome->dataType) {
    case dtReal34:
    case dtDate:
    case dtTime:
      length = REAL34_SIZE_IN_BYTES;
      break;
    case dtUnitReal34:
      length = TO_BYTES(UNIT_REAL34_SIZE_IN_BLOCKS);
      break;
    case dtComplex34:
      length = COMPLEX34_SIZE_IN_BYTES;
      break;
    case dtShortInteger:
      length = sizeof(uint64_t);
      break;
    case dtString:
      data = (const uint8_t *)REGISTER_STRING_DATA(TEMP_REGISTER_1);
      length = strlen((const char *)data) + 1;
      break;
    case dtLongInteger:
      data = REGISTER_LONG_INTEGER_DATA(TEMP_REGISTER_1);
      length = TO_BYTES(getRegisterMaxDataLengthInBlocks(TEMP_REGISTER_1));
      break;
    default:
      break;
  }
  if(length > sizeof(outcome->value)) {
    length = sizeof(outcome->value);
  }
  memcpy(outcome->value, data, length);
  outcome->valueLength = length;
}

static void captureSide(outcome_t *outcome, uint16_t variablesBefore) {
  int length = 0;
  const char *result = Jim_GetString(Jim_GetResult(interp), &length);
  if((size_t)length >= sizeof(outcome->result)) {
    length = (int)sizeof(outcome->result) - 1;
  }
  memcpy(outcome->result, result, (size_t)length);
  outcome->result[length] = 0;
  captureTemp(outcome);
  outcome->allocated = (int)numberOfNamedVariables - (int)variablesBefore;
  outcome->decStatus = ctxtReal34.status;
  outcome->errorCode = lastErrorCode;
}

static void compareOutcomes(const char *what, int index, const char *arg, const outcome_t *zig, const outcome_t *oracle) {
  comparisons++;
  if(zig->status != oracle->status) {
    fail("%s(%d, '%s'): status Zig=%d C=%d", what, index, arg, zig->status, oracle->status);
  }
  else if(zig->param != oracle->param) {
    fail("%s(%d, '%s'): parameter Zig=%u C=%u", what, index, arg, zig->param, oracle->param);
  }
  else if(strcmp(zig->result, oracle->result) != 0) {
    fail("%s(%d, '%s'): result Zig='%s' C='%s'", what, index, arg, zig->result, oracle->result);
  }
  else if(zig->dataType != oracle->dataType || zig->tag != oracle->tag) {
    fail("%s(%d, '%s'): TEMP_REGISTER_1 type/tag Zig=%u/%u C=%u/%u", what, index, arg, zig->dataType, zig->tag, oracle->dataType, oracle->tag);
  }
  else if(zig->valueLength != oracle->valueLength || memcmp(zig->value, oracle->value, zig->valueLength) != 0) {
    fail("%s(%d, '%s'): TEMP_REGISTER_1 value differs (%zu and %zu bytes)", what, index, arg, zig->valueLength, oracle->valueLength);
  }
  else if(zig->allocated != oracle->allocated) {
    fail("%s(%d, '%s'): named variables allocated Zig=%d C=%d", what, index, arg, zig->allocated, oracle->allocated);
  }
  else if(zig->decStatus != oracle->decStatus) {
    fail("%s(%d, '%s'): decNumber status Zig=0x%x C=0x%x", what, index, arg, zig->decStatus, oracle->decStatus);
  }
  else if(zig->errorCode != oracle->errorCode) {
    fail("%s(%d, '%s'): error code Zig=%u C=%u", what, index, arg, zig->errorCode, oracle->errorCode);
  }
}

// ---------------------------------------------------------------------------
// The parameter parsers.
// ---------------------------------------------------------------------------
typedef int (*parser_t)(Jim_Interp *interp, int16_t index, const char *arg, uint16_t *outParam);

static int zigFlag(Jim_Interp *i, int16_t index, const char *arg, uint16_t *outParam) {
  (void)index;
  return dslParseFlagArg(i, arg, outParam);
}

static int oracleFlag(Jim_Interp *i, int16_t index, const char *arg, uint16_t *outParam) {
  (void)index;
  return oracle_dslParseFlagArg(i, arg, outParam);
}

// Runs one side, and rebuilds the fixture when the call allocated a variable.
static void runParser(parser_t parser, int16_t index, const char *arg, outcome_t *outcome) {
  uint16_t variablesBefore = numberOfNamedVariables;
  resetSide();
  outcome->param = 0xBEEF;
  outcome->status = parser(interp, index, arg, &outcome->param);
  captureSide(outcome, variablesBefore);
  if(numberOfNamedVariables != variablesBefore) {
    buildFixture();
  }
}

static outcome_t zigOutcome, oracleOutcome;

static void compareParser(const char *what, parser_t zig, parser_t oracle, int16_t index, const char *arg) {
  runParser(oracle, index, arg, &oracleOutcome);
  runParser(zig, index, arg, &zigOutcome);
  compareOutcomes(what, index, arg, &zigOutcome, &oracleOutcome);
}

static const char *const argumentCorpus[] = {
  "", " ", "0", "00", "1", "5", "9", "10", "42", "99", "100", "101", "111", "112", "200", "211", "249", "250", "251",
  "300", "499", "500", "999", "16383", "16384", "65535", "65536", "2147483647", "2147483648", "4294967296",
  "9223372036854775807", "9223372036854775808", "99999999999999999999999",
  ".", ".0", ".05", ".99", "->", "->X", "->05", "-", "-5", "-1", "+5", "X1", "1X", "5 ", " 5", "#", "0x10",
  "ABC", "abc", "TESTVAR", "testvar", "Vol", "NEWVAR", "\xce\x94v", "\xce\xb1\xce\xb2\xce\xb3", "\xc3\xa9t\xc3\xa9",
  "ABCDEFGHIJKLMNOPQRSTUVWXYZABCDE", "ABCDEFGHIJKLMNOPQRSTUVWXYZABCDEF",
  "ABCDEFGHIJKLMNOPQRSTUVWXYZABCDEFGHIJKLMNOPQRSTUVWXYZABCDEFGHIJKLMNOPQRSTUVWXYZABCDEFGHIJKLMNOPQRSTUV",
  "NNZ", "nnz", "CNORM", "cnorm", "ENORM", "RNORM", "rnorm", "inf", "INF", "Inf", "INFINITY", "infinity", "NaN",
};

#define MAX_NAMES 600
typedef struct {
  char   names[MAX_NAMES][64];
  size_t count;
} nameList_t;

static nameList_t labelNames, menuNames, flagNames;

static void addName(nameList_t *list, const char *internalName) {
  if(list->count < MAX_NAMES) {
    stringToUtf8(internalName, (uint8_t *)list->names[list->count++]);
  }
}

// The global labels the fixture holds. A global label is a length byte and the
// name after the LBL op code.
static void collectLabelNames(void) {
  for(uint16_t lbl = 0; lbl < numberOfLabels; lbl++) {
    if(labelList[lbl].step > 0 && labelList[lbl].labelPointer != NULL) {
      char internalName[32];
      uint8_t length = *labelList[lbl].labelPointer;
      if(length >= sizeof(internalName)) {
        length = sizeof(internalName) - 1;
      }
      memcpy(internalName, labelList[lbl].labelPointer + 1, length);
      internalName[length] = 0;
      addName(&labelNames, internalName);
    }
  }
}

static void collectItemNames(void) {
  for(int i = 0; i < LAST_ITEM; i++) {
    uint16_t category = indexOfItems[i].status & CAT_STATUS;
    if(category == CAT_MENU && indexOfItems[i].itemCatalogName[0] != 0) {
      addName(&menuNames, indexOfItems[i].itemCatalogName);
    }
    else if(category == CAT_SYFL) {
      addName(&flagNames, indexOfItems[i].itemCatalogName);
    }
  }
}

// findMenu copies a name, up to its page mark, into 16 bytes with no bound, and
// dslParseMenuArg hands it any name shorter than 32 bytes, so a longer one
// overflows findMenu's stack. A run of the reference into undefined behaviour
// proves nothing (macOS's stack protector aborts on it), so a menu parameter is
// given no argument whose internal form reaches 16 bytes and is still short
// enough to be passed on.
static long menuArgumentsLeftOut;

static bool_t overflowsFindMenu(const char *arg) {
  char internalName[64];
  if(strlen(arg) >= sizeof(internalName) / 2) {
    return false;
  }
  utf8ToString((const uint8_t *)arg, internalName);
  return strlen(internalName) >= 16;
}

static void compareParserOverCorpus(const char *what, parser_t zig, parser_t oracle, int16_t index, const nameList_t *names, bool_t menuParameter) {
  char letter[2] = {0, 0};
  for(size_t a = 0; a < sizeof(argumentCorpus) / sizeof(argumentCorpus[0]); a++) {
    if(menuParameter && overflowsFindMenu(argumentCorpus[a])) {
      menuArgumentsLeftOut++;
      continue;
    }
    compareParser(what, zig, oracle, index, argumentCorpus[a]);
  }
  for(char c = 'A'; c <= 'Z'; c++) {
    letter[0] = c;
    compareParser(what, zig, oracle, index, letter);
    letter[0] = (char)(c - 'A' + 'a');
    compareParser(what, zig, oracle, index, letter);
  }
  if(names != NULL) {
    for(size_t n = 0; n < names->count; n++) {
      compareParser(what, zig, oracle, index, names->names[n]);
    }
  }
}

static void runParameterDifferential(void) {
  long before = comparisons;
  for(int16_t index = 0; index < LAST_ITEM; index++) {
    const nameList_t *names = NULL;
    bool_t menuParameter = false;
    switch((indexOfItems[index].status & PTP_STATUS) >> 9) {
      case PARAM_LABEL:
      case PARAM_DECLARE_LABEL:
        names = &labelNames;
        break;
      case PARAM_MENU:
        names = &menuNames;
        menuParameter = true;
        break;
      case PARAM_FLAG:
        names = &flagNames;
        break;
      default:
        break;
    }
    compareParserOverCorpus("dslParseParam", dslParseParam, oracle_dslParseParam, index, names, menuParameter);
  }

  static const int16_t operations[] = {-1, 0, ITM_STO, ITM_RCL, ITM_INTEGRAL, ITM_INTEGRAL_YX, LAST_ITEM, LAST_ITEM + 1};
  for(size_t o = 0; o < sizeof(operations) / sizeof(operations[0]); o++) {
    compareParserOverCorpus("dslParseRegisterArg", dslParseRegisterArg, oracle_dslParseRegisterArg, operations[o], NULL, false);
  }
  compareParserOverCorpus("dslParseFlagArg", zigFlag, oracleFlag, 0, &flagNames, false);

  printf("t47 value: %ld parameter comparisons over %d items, %zu labels, %zu menus, %zu system flags, %ld menu arguments left out\n",
         comparisons - before, LAST_ITEM, labelNames.count, menuNames.count, flagNames.count, menuArgumentsLeftOut);
}

// ---------------------------------------------------------------------------
// convertRegisterToString.
// ---------------------------------------------------------------------------
#define RENDER_BUFFER 1024

static void compareRendering(calcRegister_t regist, size_t bufferSize, const char *what) {
  static char zigText[RENDER_BUFFER], oracleText[RENDER_BUFFER];
  memset(zigText, 0xa5, sizeof(zigText));
  memset(oracleText, 0xa5, sizeof(oracleText));

  ctxtReal34.status = 0;
  int oracleStatus = oracle_convertRegisterToString(regist, oracleText, bufferSize);
  uint32_t oracleDecStatus = ctxtReal34.status;
  ctxtReal34.status = 0;
  int zigStatus = convertRegisterToString(regist, zigText, bufferSize);
  uint32_t zigDecStatus = ctxtReal34.status;

  comparisons++;
  if(zigStatus != oracleStatus) {
    fail("convertRegisterToString(%s, %zu): status Zig=%d C=%d", what, bufferSize, zigStatus, oracleStatus);
  }
  else if(memcmp(zigText, oracleText, sizeof(zigText)) != 0) {
    size_t at = 0;
    while(zigText[at] == oracleText[at]) {
      at++;
    }
    oracleText[RENDER_BUFFER - 1] = 0;
    zigText[RENDER_BUFFER - 1] = 0;
    fail("convertRegisterToString(%s, %zu): buffers differ at byte %zu: Zig='%s' C='%s'", what, bufferSize, at, zigText, oracleText);
  }
  else if(zigDecStatus != oracleDecStatus) {
    fail("convertRegisterToString(%s, %zu): decNumber status Zig=0x%x C=0x%x", what, bufferSize, zigDecStatus, oracleDecStatus);
  }
}

static void setReal(calcRegister_t regist, const char *text, uint32_t tag) {
  reallocateRegister(regist, dtReal34, 0, tag);
  stringToReal34(text, REGISTER_REAL34_DATA(regist));
}

static void setComplex(calcRegister_t regist, const char *real, const char *imag) {
  reallocateRegister(regist, dtComplex34, 0, amNone);
  stringToReal34(real, REGISTER_REAL34_DATA(regist));
  stringToReal34(imag, REGISTER_IMAG34_DATA(regist));
}

static void setString(calcRegister_t regist, const char *utf8) {
  char internal[256];
  utf8ToString((const uint8_t *)utf8, internal);
  int length = (int)strlen(internal) + 1;
  reallocateRegister(regist, dtString, TO_BLOCKS(length), amNone);
  memcpy(REGISTER_STRING_DATA(regist), internal, (size_t)length);
}

static void setLongInteger(calcRegister_t regist, const char *decimal) {
  longInteger_t value;
  longIntegerInit(value);
  stringToLongInteger(decimal, 10, value);
  convertLongIntegerToLongIntegerRegister(value, regist);
  longIntegerFree(value);
}

static void setDate(calcRegister_t regist, const char *year, const char *month, const char *day) {
  real34_t y, m, d, jd;
  stringToReal34(year, &y);
  stringToReal34(month, &m);
  stringToReal34(day, &d);
  composeJulianDay(&y, &m, &d, &jd);
  reallocateRegister(regist, dtDate, 0, amNone);
  julianDayToInternalDate(&jd, REGISTER_REAL34_DATA(regist));
}

static void setTime(calcRegister_t regist, const char *seconds) {
  reallocateRegister(regist, dtTime, 0, amNone);
  stringToReal34(seconds, REGISTER_REAL34_DATA(regist));
}

// A register of every type convertRegisterToString renders, and one it does not.
static void runRenderingDifferential(void) {
  static const char *const reals[] = {"1.5", "-0", "0", "1e-6143", "9.999999999999999999999999999999999e6144", "Inf", "-Inf", "NaN", "-NaN"};
  static const uint32_t tags[] = {amRadian, amGrad, amDegree, amDMS, amMultPi, amNone, amSecond, amAngleMask};
  static const uint64_t shorts[] = {0, 1, 0xdeadbeefULL, 0xffffffffffffffffULL, 0x8000000000000000ULL};
  static const uint32_t bases[] = {2, 8, 10, 16};
  static const char *const longs[] = {"0", "-1", "1606938044258990275541962092341162602522202993782792835301376",
                                      "-1000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"};
  static const char *const strings[] = {"", "abc", "\xc3\xa9t\xc3\xa9", "\xce\x94v \xe2\x82\xac"};
  static const char *const times[] = {"0", "3600", "45296.5", "86399.999999999999999999999999999999", "100000.25", "-3600", "-0.5", "359999999"};
  static const uint16_t radixItems[] = {ITM_PERIOD, ITM_COMMA, ITM_WDOT, ITM_WCOMMA};
  const calcRegister_t target = 10;
  long before = comparisons;
  char what[128];

  for(size_t r = 0; r < sizeof(radixItems) / sizeof(radixItems[0]); r++) {
    gapItemRadix = radixItems[r];
    for(size_t i = 0; i < sizeof(reals) / sizeof(reals[0]); i++) {
      for(size_t t = 0; t < sizeof(tags) / sizeof(tags[0]); t++) {
        setReal(target, reals[i], tags[t]);
        snprintf(what, sizeof(what), "real %s tag %u", reals[i], tags[t]);
        compareRendering(target, RENDER_BUFFER, what);
      }
      setComplex(target, reals[i], reals[sizeof(reals) / sizeof(reals[0]) - 1 - i]);
      snprintf(what, sizeof(what), "complex from %s", reals[i]);
      compareRendering(target, RENDER_BUFFER, what);
    }
    for(size_t s = 0; s < sizeof(shorts) / sizeof(shorts[0]); s++) {
      for(size_t b = 0; b < sizeof(bases) / sizeof(bases[0]); b++) {
        convertUInt64ToShortIntegerRegister(0, shorts[s], bases[b], target);
        snprintf(what, sizeof(what), "short integer %llx base %u", (unsigned long long)shorts[s], bases[b]);
        compareRendering(target, RENDER_BUFFER, what);
      }
    }
    for(size_t l = 0; l < sizeof(longs) / sizeof(longs[0]); l++) {
      setLongInteger(target, longs[l]);
      compareRendering(target, RENDER_BUFFER, longs[l]);
    }
    for(size_t s = 0; s < sizeof(strings) / sizeof(strings[0]); s++) {
      setString(target, strings[s]);
      compareRendering(target, RENDER_BUFFER, strings[s]);
    }
    setDate(target, "2024", "2", "29");
    compareRendering(target, RENDER_BUFFER, "date 2024-02-29");
    setDate(target, "-100", "3", "1");
    compareRendering(target, RENDER_BUFFER, "date -100-03-01");
    setDate(target, "1", "1", "1");
    compareRendering(target, RENDER_BUFFER, "date 0001-01-01");
    for(size_t t = 0; t < sizeof(times) / sizeof(times[0]); t++) {
      setTime(target, times[t]);
      snprintf(what, sizeof(what), "time %s", times[t]);
      compareRendering(target, RENDER_BUFFER, what);
    }
    initMatrixRegister(target, 2, 2, false);
    compareRendering(target, RENDER_BUFFER, "real matrix");
    compareRendering(target, 256, "real matrix in 256 bytes");
    compareRendering(target, 255, "real matrix in 255 bytes");
  }
  buildFixture();
  printf("t47 value: %ld rendering comparisons under 4 radix marks\n", comparisons - before);
}

// ---------------------------------------------------------------------------
// parseValueToTempRegister, each result then rendered by both sides.
// ---------------------------------------------------------------------------
static const char *const valueCorpus[] = {
  // dates
  "2024-01-15", "2024-02-29", "2023-02-29", "1900-01-01", "0001-01-01", "9999-12-31", "0000-00-00", "2024-13-01",
  "2024-01-32", "2024-01-15x", "2024-01-15 12", "2024-1-15", "20240115", "2024-01-1", "2024-01-15123456789012345678901234567890",
  // times
  "12:34:56", "00:00:00", "23:59:59", "24:00:00", "12:60:00", "12:00:60", "1:00:00", "12:34:56.", "12:34:56.5",
  "12:34:56.123456789012345678901234567890123", "12:34:56.1234567890123456789012345678901234567890123456",
  "12:34:56x", "99:99:99", "-1:00:00",
  // short integers
  "42#10", "FF#16", "ff#16", "Ff#16", "-5#10", "-0#10", "0#2", "101#2", "102#2", "777#8", "778#8", "Z#16", "10#1",
  "10#17", "10#0", "10#016", "#10", "-#10", "1#", "1#1a", "FFFFFFFFFFFFFFFF#16", "10000000000000000#16",
  "-FFFFFFFFFFFFFFFF#16", "18446744073709551615#10", "18446744073709551616#10", "99999999999999999999999#10",
  "-99999999999999999999999#10", "1#2#3",
  // long integers
  "0", "-0", "1", "-1", "007", "123456789012345678901234567890", "-98765432109876543210987654321", "-", "--1",
  // complex
  "1 + ix2", "1 - ix2", "1 + ix 2", "1 - ix -2", "1.5e3 - ix-2", "1 + 2ix", "1 + ix2ix", "1+ix2", "1 +ix2",
  "-1 + ix1", "1 + IX2", "1 + iX2", "1\t+\tix2", "a + ixb", "1 + ix", "1 - ix", "1 + ix2 + ix3", "1 - ix2 - ix3",
  "1 + 2 + ix3", "inf + ixinf", "NaN + ix1", "1 - ix2IX", "1 + ix 2ix", "1 - ix 2iX",
  // reals
  "1.5", "-1.5", "1e10", "1E-10", "1e9999", "-1e9999", "1e-9999", "inf", "-inf", "Infinity", "NaN", "-NaN", "sNaN",
  ".5", "5.", "1,5", "0x10", "1_000", "+1", " 1", "1 ", "1.2.3", "1e", "e5",
  // unit values
  "0.9144 U{m/s^2}", "-1.5e3 U{kg*m^2/s^2}", "1 U{m}", "1 U{km}", "1 U{}", " U{m}", "x U{m}", "1 U{nosuchunit}", "1 U{m", "1 U{m} ",
  "1 U{m}}", "1  U{m}", "1U{m}", "1 U{m} U{s}", "1 U{m^99}", "1 U{m^-2}", "1 U{1/s}", "1 U{(m)}", "Inf U{m}", "NaN U{m}",
  "12345678901234567890123456789012345678901234567890 U{m}",
  // strings
  "", " ", "hello", "Hello World", "\xc3\xa9t\xc3\xa9", "\xce\x94v", "\xe2\x82\xac", "a#b", ":", "--", "ix",
};

static int typesProduced[16];

static void compareValue(const char *arg) {
  uint16_t variablesBefore = numberOfNamedVariables;

  resetSide();
  oracleOutcome.param = 0;
  oracleOutcome.status = oracle_parseValueToTempRegister(interp, arg);
  captureSide(&oracleOutcome, variablesBefore);
  if(oracleOutcome.status == JIM_OK && oracleOutcome.dataType < 16) {
    typesProduced[oracleOutcome.dataType]++;
    compareRendering(TEMP_REGISTER_1, RENDER_BUFFER, arg);
  }

  resetSide();
  zigOutcome.param = 0;
  zigOutcome.status = parseValueToTempRegister(interp, arg);
  captureSide(&zigOutcome, variablesBefore);

  compareOutcomes("parseValueToTempRegister", 0, arg, &zigOutcome, &oracleOutcome);
}

// A seeded xorshift, so the generated corpus is the same on every run.
static uint32_t generatorState = 0x2f6b4e1d;

static uint32_t nextRandom(void) {
  generatorState ^= generatorState << 13;
  generatorState ^= generatorState >> 17;
  generatorState ^= generatorState << 5;
  return generatorState;
}

static void runValueDifferential(void) {
  static const char alphabet[] = "0123456789abcdefABCDEFxXiIn#-+.:eE \t";
  static char text[1200];
  long before = comparisons;

  for(size_t v = 0; v < sizeof(valueCorpus) / sizeof(valueCorpus[0]); v++) {
    compareValue(valueCorpus[v]);
  }

  // The truncations: the short integer copy at 63 bytes, the time copy at 47,
  // the complex copy at 1023 and its parts at 511, and the string limit.
  for(size_t length = 58; length <= 68; length++) {
    memset(text, '1', length);
    strcpy(text + length - 2, "#2");
    compareValue(text);
    strcpy(text + length - 3, "#10");
    compareValue(text);
  }
  for(size_t length = 40; length <= 52; length++) {
    strcpy(text, "12:34:56.");
    memset(text + 9, '7', length - 9);
    text[length] = 0;
    compareValue(text);
  }
  // value.c copies the imaginary part into 512 bytes and, after a '-', moves
  // it one byte right to make room for the sign: when the copy is 511 bytes and
  // does not end in ix, the C writes a byte past the array. A run of the
  // reference into undefined behaviour proves nothing (macOS's fortified memmove
  // aborts on it), so after a '-' the imaginary text stays below 511 bytes, or
  // is long enough that the 511-byte copy ends in the ix the parser strips.
  for(size_t imaginary = 505; imaginary <= 510; imaginary++) {
    if(imaginary <= 506) {
      strcpy(text, "1 - ix");
      memset(text + 6, '3', imaginary);
      text[6 + imaginary] = 0;
      compareValue(text);
    }
    strcpy(text, "2 + ix");
    memset(text + 6, '4', imaginary);
    text[6 + imaginary] = 0;
    compareValue(text);
  }

  // A complex value. The parser looks for ix short of the last two bytes, so an
  // ix that ends the text is never found, and a space before the sign stays in
  // the real part, which decQuadFromString refuses. What parses is a sign with
  // no space before it and an imaginary part whose 511-byte copy ends in ix.
  static const char *const realParts[] = {"1", "-2.5", "1e-5", "Inf", "NaN", "1 "};
  for(size_t r = 0; r < sizeof(realParts) / sizeof(realParts[0]); r++) {
    for(size_t digits = 507; digits <= 510; digits++) {
      for(int minus = 0; minus <= 1; minus++) {
        if(minus && digits != 509 && digits != 507) {
          continue;                    // the 511-byte copy would not end in ix: see above
        }
        int at = snprintf(text, sizeof(text), "%s%s ", realParts[r], minus ? "-" : "+");
        memset(text + at, '7', digits);
        strcpy(text + at + digits, "ix0");
        compareValue(text);
      }
    }
  }
  for(size_t real = 505; real <= 515; real++) {
    memset(text, '5', real);
    strcpy(text + real, " + ix1");
    compareValue(text);
  }
  for(size_t length = 1016; length <= 1024; length++) {
    memset(text, 'q', length);
    text[length] = 0;
    compareValue(text);
  }
  for(size_t glyphs = 508; glyphs <= 511; glyphs++) {
    for(size_t g = 0; g < glyphs; g++) {
      memcpy(text + 2 * g, "\xc3\xa9", 2);
    }
    text[2 * glyphs] = 0;
    compareValue(text);
  }
  // The unit value's number and unit each fit in 127 bytes.
  for(size_t length = 125; length <= 130; length++) {
    memset(text, '6', length);
    strcpy(text + length, " U{m}");
    compareValue(text);
    strcpy(text, "1 U{m");
    memset(text + 5, 'm', length - 1);
    strcpy(text + 4 + length, "}");
    compareValue(text);
  }
  for(size_t digits = 990; digits <= 1010; digits += 10) {
    text[0] = '9';
    memset(text + 1, '0', digits);
    text[digits + 1] = 0;
    compareValue(text);
  }

  for(int n = 0; n < 40000; n++) {
    size_t length = 1 + nextRandom() % 24;
    for(size_t i = 0; i < length; i++) {
      text[i] = alphabet[nextRandom() % (sizeof(alphabet) - 1)];
    }
    text[length] = 0;
    compareValue(text);
  }

  static const struct { uint32_t type; const char *name; } required[] = {
    {dtLongInteger, "long integer"}, {dtReal34, "real"}, {dtComplex34, "complex"}, {dtTime, "time"},
    {dtDate, "date"}, {dtString, "string"}, {dtShortInteger, "short integer"}, {dtUnitReal34, "real with a unit"},
  };
  for(size_t r = 0; r < sizeof(required) / sizeof(required[0]); r++) {
    if(typesProduced[required[r].type] == 0) {
      fail("parseValueToTempRegister: the corpus produced no %s", required[r].name);
    }
  }
  printf("t47 value: %ld value comparisons, renderings included\n", comparisons - before);
}

int main(void) {
  harnessInstallResourceBudget("t47 value parity");
  // A line at a time, so a run that dies shows the stage it reached.
  setvbuf(stdout, NULL, _IOLBF, 0);

  interp = Jim_CreateInterp();
  Jim_RegisterCoreCommands(interp);
  buildFixture();

  collectLabelNames();
  collectItemNames();
  if(labelNames.count == 0 || menuNames.count == 0 || flagNames.count == 0) {
    fail("the fixture holds %zu global labels, %zu menus and %zu system flags; every class needs one",
         labelNames.count, menuNames.count, flagNames.count);
  }

  runParameterDifferential();
  runRenderingDifferential();
  runValueDifferential();

  Jim_FreeInterp(interp);

  if(failures != 0) {
    printf("T47 VALUE PARITY: %d check(s) FAILED\n", failures);
    return 1;
  }
  printf("T47 VALUE PARITY: OK (%ld comparisons)\n", comparisons);
  return 0;
}
