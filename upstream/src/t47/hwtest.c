// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors

/**
 * \file hwtest.c
 * \brief --hwtest: runs the old-style testSuite files against the calculator over --remote, in one process, reusing the DSL commands.
 */

#include "c47.h"
#include "c47-gtk.h"
#include "value.h"
#include "remote.h"
#include "dsl.h"

#if defined(PC_BUILD)

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

// Shared with dsl.c: the Jim interpreter executeHwtest drives, and the flag that silences the per-call catalog chatter of runCatalogItem.
extern Jim_Interp *g_dsl_interpreter;
bool_t hwtestActive = FALSE;

// The ITM_ names of items.h, for the Item: directive, read once from the source as testSuite.c reads them, so a name resolves to its number.
typedef struct {
  char    name[64];
  int32_t number;
} hwtestItemName_t;

static hwtestItemName_t *hwtestItemNames = NULL;
static int32_t           hwtestItemNameCount = -1;   // -1 until a load is attempted

static void hwtestLoadItemNames(const char *testDir) {
  char  path[2200], line[1000];
  FILE *itemsH;

  hwtestItemNameCount = 0;
  snprintf(path, sizeof(path), "%s/../../c47/items.h", testDir);
  itemsH = fopen(path, "rb");
  if(itemsH == NULL) {
    itemsH = fopen("src/c47/items.h", "rb");
  }
  if(itemsH == NULL) {
    return;
  }
  while(fgets(line, sizeof(line), itemsH) != NULL) {
    hwtestItemName_t entry;
    memcpy(entry.name, "ITM_", 4);
    if(sscanf(line, " #define ITM_%59s %d", entry.name + 4, &entry.number) == 2) {
      if((hwtestItemNameCount % 500) == 0) {
        hwtestItemNames = realloc(hwtestItemNames, (size_t)(hwtestItemNameCount + 500) * sizeof(hwtestItemName_t));
        if(hwtestItemNames == NULL) {
          hwtestItemNameCount = 0;
          fclose(itemsH);
          return;
        }
      }
      hwtestItemNames[hwtestItemNameCount++] = entry;
    }
  }
  fclose(itemsH);
}

// The catalogue name of the Func:/Item: operation, or NULL with a reason when the serial link cannot run it.
static const char *hwtestCatName(const char *opKind, const char *opName, long opParam, int opParamGiven, const char *testDir, char *catName, char *reason, size_t reasonSize) {
  int32_t number = -1;

  if(strcmp(opKind, "func") == 0) {
    if(strcmp(opName, "fnXXfn") == 0 && opParamGiven) {
      number = (int32_t)opParam;                  // the XFN dispatcher takes the item number as its parameter
    }
    else {
      snprintf(reason, reasonSize, "Func %s is not reachable by catalogue name", opName);
      return NULL;
    }
  }
  else {
    if(strncmp(opName, "ITM_", 4) == 0) {
      if(hwtestItemNameCount < 0) {
        hwtestLoadItemNames(testDir);
      }
      for(int32_t i = 0; i < hwtestItemNameCount; i++) {
        if(strcmp(hwtestItemNames[i].name, opName) == 0) {
          number = hwtestItemNames[i].number;
          break;
        }
      }
      if(number < 0) {
        snprintf(reason, reasonSize, "%s not found in items.h", opName);
        return NULL;
      }
    }
    else if(opName[0] >= '0' && opName[0] <= '9') {
      number = (int32_t)atol(opName);
    }
    else {
      snprintf(reason, reasonSize, "Item %s is neither an ITM_ name nor a number", opName);
      return NULL;
    }
  }
  if(number <= 0 || number >= LAST_ITEM) {
    snprintf(reason, reasonSize, "item number %d is out of range", (int)number);
    return NULL;
  }
  stringToUtf8(indexOfItems[number].itemCatalogName, (uint8_t *)catName);
  if(catName[0] == 0) {
    snprintf(reason, reasonSize, "item %d has no catalogue name", (int)number);
    return NULL;
  }
  return catName;
}

// True when got reaches the required significant digits of expected, the testSuite's own relative-error count at the 75 digit context.
// Counts the significant decimal digits of a numeric token: leading zeros skipped, interior and trailing digits counted, the exponent ignored.
static int32_t hwtestSigDigits(const char *s) {
  int32_t n = 0;
  bool_t started = false;
  for(const char *p = s; *p != 0 && *p != 'e' && *p != 'E'; p++) {
    if(*p >= '1' && *p <= '9') {
      started = true;
      n++;
    }
    else if(*p == '0' && started) {
      n++;
    }
  }
  return n;
}

// Compares two values and reports in *matched the significant digits that agree: the whole value on an exact match, else the correct-digit count of the relative error.
static bool_t hwtestSigEqual(const char *expected, const char *got, int32_t acc, int32_t *matched) {
  char     e[2500], g[2500];
  real_t   ev, gv, err;
  real34_t e34;

  e[0] = 0;
  g[0] = 0;
  sscanf(expected, "%2499s", e);                  // the numeric token only; a tagged real reads back with an angle unit such as " radian"
  sscanf(got, "%2499s", g);
  if(strstr(e, "NaN") != NULL || strstr(g, "NaN") != NULL || strstr(e, "nf") != NULL || strstr(g, "nf") != NULL) {
    *matched = strcasecmp(e, g) == 0 ? hwtestSigDigits(e) : 0;
    return strcasecmp(e, g) == 0;                 // a NaN or an infinity compares by text, since the arithmetic compare of a NaN is never equal
  }
  stringToReal34(e, &e34);                          // round the full-length golden to real34 with the rounding mode, as the testSuite does
  real34ToReal(&e34, &ev);
  stringToReal(g, &gv, &ctxtReal75);
  if(realCompareEqual(&ev, &gv)) {
    *matched = hwtestSigDigits(g);                   // the digits the calculator's own 34-digit value carries
    return true;
  }
  realSubtract(&ev, &gv, &err, &ctxtReal39);
  if(!realIsZero(&ev)) {
    realDivide(&err, &ev, &err, &ctxtReal39);
  }
  else {
    realCopy(&gv, &err);
  }
  realSetPositiveSign(&err);
  *matched = -err.exponent - err.digits;
  return *matched >= acc;
}

// Asserts an XFN triple: the exact X x Y + Z composite against the decimal of the XFNV line, computed at 1071 digits as the testSuite does. *matched reports the agreeing digits.
static bool_t hwtestXfnvCompare(const char *xStr, const char *yStr, const char *zStr, const char *wantStr, int32_t acc, int32_t *matched) {
  REAL_T_ALLOC(xv, 1071);
  REAL_T_ALLOC(tv, 1071);
  REAL_T_ALLOC(wv, 1071);
  REAL_T_ALLOC(ev, 1071);
  realContext_t c = ctxtReal75;
  bool_t equal, ok;

  c.digits = 1071;
  stringToReal(xStr, xv, &c);
  stringToReal(yStr, tv, &c);
  realMultiply(xv, tv, xv, &c);                   // X x Y
  stringToReal(zStr, tv, &c);
  realAdd(xv, tv, xv, &c);                         // X x Y + Z, the composite
  stringToReal(wantStr, wv, &c);
  equal = realCompareEqual(xv, wv);
  realSubtract(xv, wv, ev, &c);
  if(!realIsZero(wv)) {
    realDivide(ev, wv, ev, &c);
  }
  realSetPositiveSign(ev);
  if(equal) {
    *matched = hwtestSigDigits(wantStr);
  }
  else {
    *matched = -ev->exponent - ev->digits;
  }
  ok = equal || (*matched >= acc);
  REAL_T_FREE(ev, 1071);
  REAL_T_FREE(wv, 1071);
  REAL_T_FREE(tv, 1071);
  REAL_T_FREE(xv, 1071);
  return ok;
}

// Reads a register of the target (or this build) into out, as its display string.
static bool_t hwtestReadReg(Jim_Interp *interp, const char *letter, char *out, size_t outSize) {
  char cmd[32];
  snprintf(cmd, sizeof(cmd), "reg %s", letter);
  if(Jim_Eval(interp, cmd) != JIM_OK) {
    return false;
  }
  snprintf(out, outSize, "%s", Jim_String(Jim_GetResult(interp)));
  return true;
}

// The DSL text reg stores for a typed input value, or -1 with a reason when the type is not one the link can set.
static int hwtestRegLiteral(const char *type, const char *value, char *out, size_t outSize, char *reason, size_t reasonSize) {
  if(strcasecmp(type, "Real") == 0) {
    if(value[0] == 0 || strstr(value, "NaN") != NULL || strstr(value, "nan") != NULL || strstr(value, "Inf") != NULL || strstr(value, "inf") != NULL) {
      snprintf(reason, reasonSize, "special or empty real input");
      return -1;
    }
    if(strchr(value, '.') == NULL && strchr(value, 'E') == NULL && strchr(value, 'e') == NULL) {
      snprintf(out, outSize, "%s.", value);       // a value with no point and no exponent is a long integer to reg, so a point forces a real
    }
    else {
      snprintf(out, outSize, "%s", value);
    }
    return 0;
  }
  if(strcasecmp(type, "LonI") == 0) {
    snprintf(out, outSize, "%s", value);
    return 0;
  }
  snprintf(reason, reasonSize, "register type %s not supported", type);
  return -1;
}

// Splits one KEY=... token. Returns the type for a typed value (KEY=Type:"value"), or "" with the bare word for KEY=word.
static void hwtestSplitToken(char *token, char **key, char **type, char **value, char **word) {
  char *eq = strchr(token, '=');

  *key = token;
  *type = (char *)"";
  *value = (char *)"";
  *word = (char *)"";
  if(eq == NULL) {
    return;
  }
  *eq = 0;
  char *rest = eq + 1;
  char *quote = strchr(rest, '"');
  if(quote != NULL) {
    char *colon = strchr(rest, ':');
    if(colon != NULL && colon < quote) {
      *colon = 0;
      *type = rest;
    }
    *value = quote + 1;
    char *endQuote = strchr(quote + 1, '"');
    if(endQuote != NULL) {
      *endQuote = 0;
    }
  }
  else {
    *word = rest;
  }
}

static const char *hwtestRegLetter(const char *key) {
  static const struct { const char *in; const char *letter; } map[] = {
    {"RX", "X"}, {"RY", "Y"}, {"RZ", "Z"}, {"RT", "T"}, {"RA", "A"}, {"RB", "B"}, {"RC", "C"}, {"RD", "D"}, {"RL", "L"}, {NULL, NULL}
  };
  for(int i = 0; map[i].in != NULL; i++) {
    if(strcmp(key, map[i].in) == 0) {
      return map[i].letter;
    }
  }
  return NULL;
}

// Runs one case over the open link (or the local build when no --remote): sets the inputs, runs the operation, reads and compares the outputs.
static void hwtestRunCase(Jim_Interp *interp, const char *testDir, char *inparams, const char *opKind, const char *opName, long opParam, int opParamGiven, char *outparams, int32_t acc, const char *label, int *pass, int *fail, int *skip) {
  char catName[128], reason[160], cmd[2600], token[2600];
  const char *cat;
  bool_t isConstant;

  if(opKind == NULL) {
    (*skip)++;
    printf("SKIP  %s  (no Func: or Item: before this Out:)\n", label);
    return;
  }
  isConstant = (strcmp(opKind, "func") == 0 && strcmp(opName, "fnConstant") == 0 && opParamGiven);  // a constant is driven with cnst, not by a catalogue name
  catName[0] = 0;
  if(!isConstant) {
    cat = hwtestCatName(opKind, opName, opParam, opParamGiven, testDir, catName, reason, sizeof(reason));
    if(cat == NULL) {
      (*skip)++;
      printf("SKIP  %s  (%s)\n", label, reason);
      return;
    }
  }

  // An expected error other than zero is not asserted over the link, so skip it rather than read a stale value.
  {
    char outCopy[8192];
    snprintf(outCopy, sizeof(outCopy), "%s", outparams);
    char *save = NULL;
    for(char *t = strtok_r(outCopy, " ", &save); t != NULL; t = strtok_r(NULL, " ", &save)) {
      char *key, *type, *value, *word;
      char one[2600];
      snprintf(one, sizeof(one), "%s", t);
      hwtestSplitToken(one, &key, &type, &value, &word);
      if(strcmp(key, "EC") == 0 && word[0] != 0 && strcmp(word, "0") != 0) {
        (*skip)++;
        printf("SKIP  %s  (expected error EC=%s, not asserted over the link)\n", label, word);
        return;
      }
    }
  }

  Jim_Eval(interp, "clstk");

  // Modes and flags from In:.
  {
    char inCopy[4096];
    snprintf(inCopy, sizeof(inCopy), "%s", inparams);
    char *save = NULL;
    for(char *t = strtok_r(inCopy, " ", &save); t != NULL; t = strtok_r(NULL, " ", &save)) {
      char *key, *type, *value, *word;
      char one[2600];
      snprintf(one, sizeof(one), "%s", t);
      hwtestSplitToken(one, &key, &type, &value, &word);
      if(strcmp(key, "AM") == 0) {
        if(strcasecmp(word, "RAD") == 0) {
          Jim_Eval(interp, "rad");
        }
        else if(strcasecmp(word, "DEG") == 0) {
          Jim_Eval(interp, "deg");
        }
        else if(strcasecmp(word, "GRAD") == 0) {
          Jim_Eval(interp, "gradian");
        }
      }
      else if(strcmp(key, "SS") == 0) {
        Jim_Eval(interp, strcmp(word, "8") == 0 ? "ssize8" : "ssize4");
      }
      else if(strcmp(key, "FL_SPCRES") == 0) {
        snprintf(cmd, sizeof(cmd), "flag SPCRES %s", word);
        Jim_Eval(interp, cmd);
      }
      else if(strcmp(key, "FL_CPXRES") == 0) {
        snprintf(cmd, sizeof(cmd), "flag CPXRES %s", word);
        Jim_Eval(interp, cmd);
      }
    }
  }

  // Input registers, highest stack level first, so the order the stack lifts does not matter: every level is set.
  {
    static const char *const order[] = {"RA", "RB", "RC", "RD", "RT", "RZ", "RY", "RX", "RL", NULL};
    for(int oi = 0; order[oi] != NULL; oi++) {
      char inCopy[4096];
      snprintf(inCopy, sizeof(inCopy), "%s", inparams);
      char *save = NULL;
      for(char *t = strtok_r(inCopy, " ", &save); t != NULL; t = strtok_r(NULL, " ", &save)) {
        char *key, *type, *value, *word;
        snprintf(token, sizeof(token), "%s", t);
        hwtestSplitToken(token, &key, &type, &value, &word);
        if(strcmp(key, order[oi]) != 0) {
          continue;
        }
        const char *letter = hwtestRegLetter(key);
        char lit[2400];
        if(letter == NULL || type[0] == 0) {
          break;
        }
        if(strlen(value) > 1590) {
          (*skip)++;
          printf("SKIP  %s  (input %s has %zu characters, over the long-transfer limit of 1600)\n", label, key, strlen(value));
          return;
        }
        if(hwtestRegLiteral(type, value, lit, sizeof(lit), reason, sizeof(reason)) != 0) {
          (*skip)++;
          printf("SKIP  %s  (%s)\n", label, reason);
          return;
        }
        snprintf(cmd, sizeof(cmd), "reg %s %s", letter, lit);
        Jim_Eval(interp, cmd);
        break;
      }
    }
  }

  // The operation. A constant is driven with cnst, the documented route; every other function by its catalogue name.
  if(isConstant) {
    snprintf(cmd, sizeof(cmd), "cnst %ld", opParam);
  }
  else {
    snprintf(cmd, sizeof(cmd), "xeq {%s}", catName);
  }
  Jim_Eval(interp, cmd);

  // Read and compare the asserted outputs: the stack registers and the XFNV triple. A case with nothing asserted is skipped, not counted correct.
  {
    const size_t linkLineMax = 2047;              // remote.c REMOTE_LINE_MAX - 1: a received line is assembled only this far and the rest is dropped
    int asserted = 0;
    int32_t matched = 100000;
    bool_t ok = true;
    char detail[512];
    detail[0] = 0;
    char outCopy[8192];
    snprintf(outCopy, sizeof(outCopy), "%s", outparams);
    char *save = NULL;
    for(char *t = strtok_r(outCopy, " ", &save); t != NULL; t = strtok_r(NULL, " ", &save)) {
      char *key, *type, *value, *word;
      int32_t m = 0;
      snprintf(token, sizeof(token), "%s", t);
      hwtestSplitToken(token, &key, &type, &value, &word);
      if(strcmp(key, "XFNV") == 0) {
        char xs[64], ys[2048], zs[64];
        if(strlen(word) >= linkLineMax) {
          (*skip)++;
          printf("SKIP  %s  (XFN value %zu digits exceeds the link's %zu-byte line)\n", label, strlen(word), linkLineMax);
          return;
        }
        if(!hwtestReadReg(interp, "X", xs, sizeof(xs)) || !hwtestReadReg(interp, "Y", ys, sizeof(ys)) || !hwtestReadReg(interp, "Z", zs, sizeof(zs))) {
          ok = false;
          snprintf(detail + strlen(detail), sizeof(detail) - strlen(detail), "XFNV X/Y/Z not read; ");
          continue;
        }
        if(strlen(ys) >= linkLineMax) {
          (*skip)++;
          printf("SKIP  %s  (XFN register Y reached the link's %zu-byte line, so it may be truncated)\n", label, linkLineMax);
          return;
        }
        asserted++;
        if(!hwtestXfnvCompare(xs, ys, zs, word, acc, &m)) {
          ok = false;
          snprintf(detail + strlen(detail), sizeof(detail) - strlen(detail), "XFNV matched %d digits, floor %d; ", (int)m, (int)acc);
        }
        if(m < matched) {
          matched = m;
        }
        continue;
      }
      const char *letter = hwtestRegLetter(key);
      if(letter == NULL) {
        continue;
      }
      if(strcasecmp(type, "Real") != 0 && strcasecmp(type, "LonI") != 0) {
        continue;                                 // complex, matrix and string outputs are not compared here
      }
      if(strlen(value) >= linkLineMax) {
        (*skip)++;
        printf("SKIP  %s  (%s value %zu digits exceeds the link's %zu-byte line)\n", label, key, strlen(value), linkLineMax);
        return;
      }
      asserted++;
      snprintf(cmd, sizeof(cmd), "reg %s", letter);
      if(Jim_Eval(interp, cmd) != JIM_OK) {
        ok = false;
        snprintf(detail + strlen(detail), sizeof(detail) - strlen(detail), "%s not read back; ", key);
        continue;
      }
      const char *gotValue = Jim_String(Jim_GetResult(interp));
      if(!hwtestSigEqual(value, gotValue, acc, &m)) {
        ok = false;
        snprintf(detail + strlen(detail), sizeof(detail) - strlen(detail), "%s want %s got %s; ", key, value, gotValue);
      }
      if(m < matched) {
        matched = m;
      }
    }
    if(asserted == 0) {
      (*skip)++;
      printf("SKIP  %s  (no real, long-integer or XFNV output to assert)\n", label);
      return;
    }
    if(ok) {
      (*pass)++;
      printf("PASS  %s  (%d sig digits)\n", label, (int)matched);
    }
    else {
      (*fail)++;
      printf("FAIL  %s  [%s]\n", label, detail);
    }
  }
}

// Reads one old-style test file and runs its cases.
static void hwtestRunFile(Jim_Interp *interp, const char *path, int *pass, int *fail, int *skip) {
  FILE *f = fopen(path, "rb");
  if(f == NULL) {
    printf("hwtest: cannot open %s\n", path);
    return;
  }
  char testDir[1200];
  snprintf(testDir, sizeof(testDir), "%s", path);
  char *slash = strrchr(testDir, '/');
  if(slash != NULL) {
    *slash = 0;
  }
  else {
    snprintf(testDir, sizeof(testDir), ".");
  }
  printf("\n=== %s ===\n", path);

  char line[100000], inparams[4096], outparams[8192], opName[64], label[256];
  char opKind[8];
  long opParam = 0;
  int  opParamGiven = 0, haveOp = 0, haveIn = 0;
  int32_t acc = 34;
  int lineNo = 0;

  inparams[0] = 0;
  outparams[0] = 0;
  opName[0] = 0;
  opKind[0] = 0;

  while(fgets(line, sizeof(line), f) != NULL) {
    lineNo++;
    char *semi = strchr(line, ';');
    if(semi != NULL) {
      *semi = 0;
    }
    char *nl = strpbrk(line, "\r\n");
    if(nl != NULL) {
      *nl = 0;
    }
    char *s = line;
    while(*s == ' ' || *s == '\t') {
      s++;
    }
    size_t n = strlen(s);
    while(n > 0 && (s[n - 1] == ' ' || s[n - 1] == '\t')) {
      s[--n] = 0;
    }
    if(*s == 0) {
      continue;
    }
    if(strncasecmp(s, "Acc:", 4) == 0) {
      acc = (int32_t)atol(s + 4);
    }
    else if(strncasecmp(s, "Func:", 5) == 0) {
      char *p = s + 5;
      while(*p == ' ') {
        p++;
      }
      opParamGiven = 0;
      opParam = 0;
      char *paren = strchr(p, '(');
      if(paren != NULL) {
        opParam = atol(paren + 1);
        opParamGiven = 1;
        *paren = 0;
      }
      snprintf(opName, sizeof(opName), "%s", p);
      char *sp = strpbrk(opName, " \t");
      if(sp != NULL) {
        *sp = 0;
      }
      snprintf(opKind, sizeof(opKind), "func");
      haveOp = 1;
    }
    else if(strncasecmp(s, "Item:", 5) == 0) {
      char *p = s + 5;
      while(*p == ' ') {
        p++;
      }
      snprintf(opName, sizeof(opName), "%s", p);
      char *sp = strpbrk(opName, " \t");
      if(sp != NULL) {
        *sp = 0;
      }
      opParamGiven = 0;
      snprintf(opKind, sizeof(opKind), "item");
      haveOp = 1;
    }
    else if(strncasecmp(s, "In:", 3) == 0) {
      char *p = s + 3;
      while(*p == ' ') {
        p++;
      }
      snprintf(inparams, sizeof(inparams), "%s", p);
      haveIn = 1;
    }
    else if(strncasecmp(s, "Out:", 4) == 0) {
      char *p = s + 4;
      while(*p == ' ') {
        p++;
      }
      snprintf(outparams, sizeof(outparams), "%s", p);
      int32_t caseAcc = acc;
      char *accEq = strstr(outparams, "ACC=");
      if(accEq != NULL) {
        caseAcc = (int32_t)atol(accEq + 4);
      }
      const char *fileName = strrchr(path, '/');
      fileName = fileName != NULL ? fileName + 1 : path;
      snprintf(label, sizeof(label), "%s:%d %s %s", fileName, lineNo, haveOp ? opKind : "?", haveOp ? opName : "?");
      hwtestRunCase(interp, testDir, haveIn ? inparams : (char *)"", haveOp ? opKind : NULL, opName, opParam, opParamGiven, outparams, caseAcc, label, pass, fail, skip);
    }
  }
  fclose(f);
}

int executeHwtest(const char *path) {
  int pass = 0, fail = 0, skip = 0;

  hwtestActive = TRUE;
  if(path != NULL && path[0] != 0) {
    hwtestRunFile(g_dsl_interpreter, path, &pass, &fail, &skip);
  }
  else {
    const char *listPath = "src/hwSuite/tests/testSuiteList.txt";
    FILE *list = fopen(listPath, "rb");
    if(list == NULL) {
      printf("hwtest: cannot open the default list %s\n", listPath);
      hwtestActive = FALSE;
      return 1;
    }
    char line[1100], full[2300];
    while(fgets(line, sizeof(line), list) != NULL) {
      char *semi = strchr(line, ';');
      if(semi != NULL) {
        *semi = 0;
      }
      char *nl = strpbrk(line, "\r\n");
      if(nl != NULL) {
        *nl = 0;
      }
      char *s = line;
      while(*s == ' ' || *s == '\t') {
        s++;
      }
      size_t n = strlen(s);
      while(n > 0 && (s[n - 1] == ' ' || s[n - 1] == '\t')) {
        s[--n] = 0;
      }
      if(*s == 0) {
        continue;
      }
      snprintf(full, sizeof(full), "src/hwSuite/%s", s);   // the list entries are relative to src/hwSuite
      hwtestRunFile(g_dsl_interpreter, full, &pass, &fail, &skip);
    }
    fclose(list);
  }
  printf("\n---------------------------------------------\n");
  printf("total %d  pass %d  fail %d  skip %d\n", pass + fail + skip, pass, fail, skip);
  hwtestActive = FALSE;
  return fail ? 1 : 0;
}

#endif // PC_BUILD
