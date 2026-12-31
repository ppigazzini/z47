// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The WP43 and C47 Authors

/********************************************//**
 * \file testSuite.c
 ***********************************************/

#include "c47.h"

// The floor a real34 comparison must reach, in correct significant digits. It is the
// value every case gets unless the file lowers it: a build that computes a result at
// 75 internal digits instead of 159, or through the solver instead of the formula, is
// still correct but reaches fewer digits, and the case has to say how many.
//   Acc: <n>   in a file sets the floor for every case that follows
//   ACC=<n>    on one Out: line sets it for that line only
#define DEFAULT_CORRECT_SIGNIFICANT_DIGITS 30

int32_t fileSignificantDigits = DEFAULT_CORRECT_SIGNIFICANT_DIGITS; // set by Acc:
int32_t requiredSignificantDigits = DEFAULT_CORRECT_SIGNIFICANT_DIGITS; // in force for the Out: line being checked


extern const int16_t menu_FCNS[];
extern const int16_t menu_CONST[];
extern const int16_t menu_MENUS[];
extern const int16_t menu_SYSFL[];
extern const int16_t menu_alpha_INTL[];
extern const int16_t menu_alpha_intl[];
extern const int16_t menu_REGIST[];
extern const softmenu_t softmenu[];
const char *_ioFileNameFromFilePath(ioFilePath_t path); // the suite's own HAL (hal/io.c); no public header declares it
static uint32_t parseComplexLiteral(char *r, char *real, char *imag, char *angMod, bool_t *polarLiteral); // the In: and Out: Cplx literal, rectangular or polar
#define REGISTER_TEXT_LENGTH 3040                                 // printRegisterToString: the 3000-byte long integer text behind its prefix, the longest of the types
#define EXPECTED_TEXT_LENGTH (REGISTER_TEXT_LENGTH + 4006 + 100)  // expectedAndShouldBeValueForElement: its prefixes, a 4006-byte expected element and the register text
char line[100000], lastInParameters[10000], fileName[1000], *filePath, filePathName[2000], registerExpectedAndValue[EXPECTED_TEXT_LENGTH], realString[2400];
char testCaseName[1000], testCasePrefix[1000], testCaseSuffix[1000];
int32_t lineNumber, numTestsFile, numTestsTotal, successfulTests, failedTests;
int32_t functionIndex, funcType, correctSignificantDigits;
bool_t reportAccuracy = false; // --report-accuracy: print the digits every comparison reached, so a floor is measured rather than guessed
char **selectedEntries = NULL; // list entries named after the list file on the command line; none named runs every entry
int32_t numSelectedEntries = 0, numSelectedEntriesFound = 0;
bool_t noFailForNow = true; // abortTest counts a failure only while set; starts true so the run's first test can fail
// Set by every rejection path in functionToCall() and itemToCall(); the Out: handler fails the case, and the next setup line or the end of the file clears it.
bool_t caseSetupFailed;
// Set when an Out: line has already failed the case, so countUnreportedSetupFailure() does not count that same rejection again when the file or the block ends.
bool_t caseSetupReported;
// Set by reallyRunFunction() when it reports GMP memory that is not freed; the Out: handler fails the case and clears it.
bool_t gmpMemReported;
// The bytes the printer route sent (hal/print_ir.c); every In: line clears them, the PRX= check compares them
extern char    printedBytes[4096];
extern int32_t printedLength;

uint16_t label, functionParameter;

GtkWidget      *screen;
calcKeyboard_t  calcKeyboard[43];
int             currentBezel; // 0=normal, 1=AIM, 2=TAM
int16_t         screenStride;
uint32_t       *screenData;
bool_t          screenChange;

void (*funcToTest)(uint16_t);
void runPgm(uint16_t unusedButMandatoryParameter);
void covBackupRoundtrip(uint16_t which);
void covBackupDecimalRoundtrip(uint16_t unusedButMandatoryParameter);
void covBackupMim(uint16_t unusedButMandatoryParameter);
void covBackupTextNul(uint16_t unusedButMandatoryParameter);
void covUtf8Encode(uint16_t unusedButMandatoryParameter);
void covKeyLabelRestore(uint16_t unusedButMandatoryParameter);
void covBackupCorruptRegionCount(uint16_t which);
void covBackupCorruptTamFunction(uint16_t which);
void covDataDecimalRoundtrip(uint16_t unusedButMandatoryParameter);
void covDataShortIntSign(uint16_t unusedButMandatoryParameter);
void covConvToSI(uint16_t itemNr);
void covConvFromSI(uint16_t itemNr);
void covStateRoundtrip(uint16_t unusedButMandatoryParameter);
void covShortIntWordSizeRestore(uint16_t unusedButMandatoryParameter);
void covRestoreItemNumbers(uint16_t which);
void covLoadRamFull(uint16_t which);
void covLoadLocalsAfterRefusal(uint16_t which);
void covConfigRounding(uint16_t which);
void covEqCalc(uint16_t unusedButMandatoryParameter);
void covEqCheck(uint16_t which);
void covDerivEq(uint16_t order);
void covSolveRoot(uint16_t which);
void covCpxSolveRoot(uint16_t which);
void covEqSolveDispatch(uint16_t which);
void covDataLongIntSign(uint16_t unusedButMandatoryParameter);
void covDataMatrixDimension(uint16_t unusedButMandatoryParameter);
void covStateMatrixDimension(uint16_t unusedButMandatoryParameter);
void covMimRowCol(uint16_t op);
void covPolarNimClose(uint16_t returnZeroSigns);
void covIndexedElement(uint16_t op);
void covDerivErr(uint16_t which);
void covSolveErr(uint16_t which);
void covLoadPgm(uint16_t unusedButMandatoryParameter);
void covLoadPgmLongLabel(uint16_t unusedButMandatoryParameter);
void covRestoreWeekRule(uint16_t unusedButMandatoryParameter);
void covLoadStateLongLabel(uint16_t unusedButMandatoryParameter);
void covIterationTi(uint16_t which);
#if defined(OPTION_UNIT_ALGEBRA)
void covUnitCompareTi(uint16_t unusedButMandatoryParameter);
void covUnitExpr(uint16_t which);
void covNimUnitAttach(uint16_t which);
void covUnitExactExponent(uint16_t op);
void covUnitDigits(uint16_t op);
void covUnitEqual(uint16_t unusedButMandatoryParameter);
void covUnitEditRoundTrip(uint16_t which);
void covUnitKeyCaption(uint16_t unusedButMandatoryParameter);
void covUnitSolveRefuse(uint16_t unusedButMandatoryParameter);
void covUnitAssign(uint16_t which);
void covUnitAssignRoundtrip(uint16_t unusedButMandatoryParameter);
void covUnitAssignName(uint16_t which);
#endif // OPTION_UNIT_ALGEBRA
void covExportLongLiteral(uint16_t unusedButMandatoryParameter);
void covComparisonTi(uint16_t which);
void covCheckValueTi(uint16_t which);
void covRealType(uint16_t which);
void covNamedVariableFold(uint16_t unusedButMandatoryParameter);
void covStatsRegister(uint16_t unusedButMandatoryParameter);
void covHistoElement(uint16_t element);
void covVarianceCentred(uint16_t unusedButMandatoryParameter);
void covPolarDisplayCap(uint16_t unusedButMandatoryParameter);
void covDecimalDisplay(uint16_t which);
void covScreenFma(uint16_t unusedButMandatoryParameter);
void covPrinterNumber(uint16_t unusedButMandatoryParameter);
void covScreenPolar(uint16_t options);
void covExpFixedTag(uint16_t which);
void covExpFixedKey(uint16_t which);
void covBinaryPrefix(uint16_t which);
void covRegParam(uint16_t options);
void covIndirectRegParam(uint16_t localCount);
void covDerivPgm(uint16_t order);
void covDerivMvarPgm(uint16_t which);
void covDerivAccPgm(uint16_t which);
void covDerivUi(uint16_t which);
void covSolvePgm(uint16_t unusedButMandatoryParameter);
void covMvarPageNoProgram(uint16_t unusedButMandatoryParameter);
void covIntegrate(uint16_t which);
void covIntegrateCheck(uint16_t which);
void covRmIteration(uint16_t which);
void covIntegrateErr(uint16_t which);
void covMvarKey(uint16_t which);
void covFigLabel(uint16_t which);
void covMatrixEditorScroll(uint16_t which);
void covIntegratePgm(uint16_t which);
void covNamedVariableCache(uint16_t unusedButMandatoryParameter);
void covSumProd(uint16_t which);
#if defined(OPTION_ALGDEP)
  void covAlgdep(uint16_t which);
#endif // OPTION_ALGDEP
void covISumProd(uint16_t which);
void covProgramFlow(uint16_t which);
void covTvm(uint16_t which);
void covTvmPmt(uint16_t which);
void covEff(uint16_t unusedButMandatoryParameter);
void covEffToI(uint16_t unusedButMandatoryParameter);
void covAmort(uint16_t which);
void covAmortNext(uint16_t which);
void covEqSet(uint16_t which);
void covEqClear(uint16_t unusedButMandatoryParameter);
void covVecToEqnRoundTrip(uint16_t unusedButMandatoryParameter);
void covLoadGraphPgms(uint16_t unusedButMandatoryParameter);
void covRestoreShortIntBase(uint16_t which);
void covLoadUndoErrPgms(uint16_t unusedButMandatoryParameter);
void covErrThenUndo(uint16_t unusedButMandatoryParameter);
void covLoadNestedPgms(uint16_t unusedButMandatoryParameter);
void covLoadCsolvePgms(uint16_t unusedButMandatoryParameter);
void covCsolveMenu(uint16_t unusedButMandatoryParameter);
void covEngineFlags(uint16_t which);
void covSolveKeepsStack(uint16_t which);
void covPlotKeepsStack(uint16_t unusedButMandatoryParameter);
void covLoadNestedFastPgms(uint16_t unusedButMandatoryParameter);
void covShowShortInteger(uint16_t unusedButMandatoryParameter);
void covBmpName(uint16_t which);
void covHashBmp(uint16_t which);
void covRealToDouble(uint16_t unusedButMandatoryParameter);
void covResultConversion(uint16_t which);
void covAdjustResult(uint16_t which);
void covTimerInput(uint16_t unusedButMandatoryParameter);

static const char regNames[] = "XYZTABCDLIJKMNPQRSEFGHOUVW";

// Omitted trailing coverageDriver fields are zero by the C standard; silence the per-row -Wextra noise the same way reservedRegisterLookup.h does.
#if (defined __GNUC__ && __GNUC__ + (__GNUC_MINOR__ >= 6) > 4) || (defined __clang__ && __clang_major__ >= 3)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wmissing-field-initializers"
#endif
const funcTest_t funcTestNoParam[] = {
  // Save / restore calc state (serializers; file I/O).
  {"fnSaveRegister",             fnSaveRegister                 },
  {"fnSaveStackRegisters",       fnSaveStackRegisters           },
  {"fnSave",                     fnSave                         },
  {"fnSaveAllPrograms",          fnSaveAllPrograms              },
  {"fnSaveProgram",              fnSaveProgram                  },
  {"fnExportProgram",            fnExportProgram                },
  // Error raising / message display.
  {"fnRaiseError",               fnRaiseError                   },
  {"fnErrorMessage",             fnErrorMessage                 },
  // Curve fitting / linear regression (operate on accumulated sigma data).
  {"fnCurveFitting",             fnCurveFitting                 },
  {"fnCurveFittingReset",        fnCurveFittingReset            },
  {"fnCurveFittingLR",           fnCurveFittingLR               },
  {"fnProcessLR",                fnProcessLR                    },
  {"fnYIsFnx",                   fnYIsFnx                       },
  {"fnXIsFny",                   fnXIsFny                       },
  // Distributions: GEV, Pareto, Uniform (params in M/S/Q or M/N, input in X).
  {"fnGEVP",                     fnGEVP                         },
  {"fnGEVL",                     fnGEVL                         },
  {"fnGEVR",                     fnGEVR                         },
  {"fnGEVI",                     fnGEVI                         },
  {"fnParetoP",                  fnParetoP                      },
  {"fnParetoL",                  fnParetoL                      },
  {"fnParetoU",                  fnParetoU                      },
  {"fnParetoI",                  fnParetoI                      },
  {"fnPareto2P",                 fnPareto2P                     },
  {"fnPareto2L",                 fnPareto2L                     },
  {"fnPareto2U",                 fnPareto2U                     },
  {"fnPareto2I",                 fnPareto2I                     },
  {"fnUniformP",                 fnUniformP                     },
  {"fnUniformL",                 fnUniformL                     },
  {"fnUniformU",                 fnUniformU                     },
  {"fnUniformI",                 fnUniformI                     },
  // Comparisons (X vs Y) and angle conversions (operate on X).
  {"fnXLessThan",                fnXLessThan                    },
  {"fnXLessEqual",               fnXLessEqual                   },
  {"fnXGreaterThan",             fnXGreaterThan                 },
  {"fnXGreaterEqual",            fnXGreaterEqual                },
  {"fnXEqualsTo",                fnXEqualsTo                    },
  {"fnXNotEqual",                fnXNotEqual                    },
  {"fnXAlmostEqual",             fnXAlmostEqual                 },
  {"fnComparisonTiCov",          covComparisonTi,              1 },
  {"fnCheckValueTiCov",          covCheckValueTi,              1 },
  {"fnRealTypeCov",              covRealType,                  1 },
  // Store / recall (FARG = register number; operate on X, and Y/Z for 2/3 variants).
  {"fnStore",                    fnStore                        },
  {"fnRecall",                   fnRecall                       },
  {"fnStoreAdd",                 fnStoreAdd                     },
  {"fnStoreSub",                 fnStoreSub                     },
  {"fnStoreMult",                fnStoreMult                    },
  {"fnStoreDiv",                 fnStoreDiv                     },
  {"fnStoreMax",                 fnStoreMax                     },
  {"fnStoreMin",                 fnStoreMin                     },
  {"fnRecallAdd",                fnRecallAdd                    },
  {"fnRecallSub",                fnRecallSub                    },
  {"fnRecallMult",               fnRecallMult                   },
  {"fnRecallDiv",                fnRecallDiv                    },
  {"fnRecallMax",                fnRecallMax                    },
  {"fnRecallMin",                fnRecallMin                    },
  {"fnStoreConfig",              fnStoreConfig                  },
  {"fnRecallConfig",             fnRecallConfig                 },
  {"fn2Sto",                     fn2Sto                         },
  {"fn3Sto",                     fn3Sto                         },
  {"fn2Rcl",                     fn2Rcl                         },
  {"fn3Rcl",                     fn3Rcl                         },
  {"fnLastX",                    fnLastX                        },
  {"fnStoreStack",               fnStoreStack                   },
  {"fnRecallStack",              fnRecallStack                  },
  // Vector store / recall. These index the matrix themselves - STOVEL/RCLVEL from the linear element number in FARG,
  // Rnn>V / V>Rnn walking the whole matrix from the register in FARG - and park the walking index in the shadow row and
  // column, so they need no INDEX and leave I, J and the indexed matrix as they found them.
  {"fnStoreVElement",            fnStoreVElement                },
  {"fnRecallVElement",           fnRecallVElement               },
  {"fnStoreVector",              fnStoreVector                  },
  {"fnStoreVectorX",             fnStoreVectorX                 },
  {"fnRecallVector",             fnRecallVector                 },
  // Matrix creation and dimensions (FARG = register number where one is taken).
  {"fnNewMatrix",                fnNewMatrix                    },
  {"fnGetMatrixDimensions",      fnGetMatrixDimensions          },
  {"fnGetMatrixDimensions42",    fnGetMatrixDimensions42        },
  {"fnSetMatrixDimensionsGr",    fnSetMatrixDimensionsGr        },
  // M.GROW and M.WRAP are this one function, the flag arriving as the parameter: ON from M.GROW, OFF from M.WRAP.
  {"fnSetGrowMode",              fnSetGrowMode                  },
  // The two editor entries whose only corpus-reachable arm is the mode guard: both work in CM_MIM and refuse elsewhere, and the corpus is always elsewhere.
  {"fnOldMatrix",                fnOldMatrix                    },
  {"fnGoToElement",              fnGoToElement                  },
  // The row and column operations, reached without the editor driver so the corpus takes the arm each one runs outside CM_MIM. fnGoToRow and fnGoToColumn take
  // the line number in FARG.
  {"fnInsRow",                   fnInsRow                       },
  {"fnAddRow",                   fnAddRow                       },
  {"fnInsCol",                   fnInsCol                       },
  {"fnAddCol",                   fnAddCol                       },
  {"fnDelRow",                   fnDelRow                       },
  {"fnDelCol",                   fnDelCol                       },
  {"fnGoToRow",                  fnGoToRow                      },
  {"fnGoToColumn",               fnGoToColumn                   },
  // Value/type predicates and small math ops.
  {"fnCheckType",                fnCheckType                    },
  {"fnIse",                      fnIse                          },
  {"fnIsg",                      fnIsg                          },
  {"fnIsz",                      fnIsz                          },
  {"fnDse",                      fnDse                          },
  {"fnDsl",                      fnDsl                          },
  {"fnDsz",                      fnDsz                          },
  {"fnCheckNumber",              fnCheckNumber                  },
  {"fnCheckAngle",               fnCheckAngle                   },
  {"fnCheckMatrix",              fnCheckMatrix                  },
  {"fnCheckMatrixSquare",        fnCheckMatrixSquare            },
  {"fnCheckForZero",             fnCheckForZero                 },
  {"fnCheckNaN",                 fnCheckNaN                     },
  {"fnCheckInfinite",            fnCheckInfinite                },
  {"fnCheckSpecial",             fnCheckSpecial                 },
  {"fnCheckPlusZero",            fnCheckPlusZero                },
  {"fnCheckMinusZero",           fnCheckMinusZero               },
  {"fnGetType",                  fnGetType                      },
  {"fnCheckInteger",             fnCheckInteger                 },
  {"fnRdp",                      fnRdp                          },
  {"fnRsd",                      fnRsd                          },
  {"fnInc",                      fnInc                          },
  {"fnSdl",                      fnSdl                          },
  {"fnSdr",                      fnSdr                          },
  {"fnRandom",                   fnRandom                       },
  {"fnRandomI",                  fnRandomI                      },
  {"fnSeed",                     fnSeed                         },
  // Alpha register / string ops (build ALPHA with fnClearAlpha + fnXToAlpha).
  {"fnClearAlpha",               fnClearAlpha                   },
  {"fnXToAlpha",                 fnXToAlpha                     },
  {"fnXToAlphaOld",              fnXToAlphaOld                  },
  {"fnAlphaToX",                 fnAlphaToX                     },
  {"fnAlphaLeng",                fnAlphaLeng                    },
  {"fnAlphaPos",                 fnAlphaPos                     },
  {"fnAlphaIP",                  fnAlphaIP                      },
  {"fn42AlphaRecall",            fn42AlphaRecall                },
  {"fnAlphaRL",                  fnAlphaRL                      },
  {"fnAlphaRR",                  fnAlphaRR                      },
  {"fnAlphaSL",                  fnAlphaSL                      },
  {"fnAlphaSR",                  fnAlphaSR                      },
  {"fnAlphaLeft",                fnAlphaLeft                    },
  {"fnAlphaRight",               fnAlphaRight                   },
  {"fnAlphaMid",                 fnAlphaMid                     },
  {"fnAlphaUpper",               fnAlphaUpper                   },
  {"fnAlphaLower",               fnAlphaLower                   },
  {"fnAlphaRev",                 fnAlphaRev                     },
  {"fnAlphaTrim",                fnAlphaTrim                    },
  // HP-42S ALPHA ops on the alpha register (REGISTER_K): thin wrappers over the fnAlpha* family.
  {"fn42Cla",                    fn42Cla                        },
  {"fn42Xtoa",                   fn42Xtoa                       },
  {"fn42Atox",                   fn42Atox                       },
  {"fn42Aleng",                  fn42Aleng                      },
  {"fn42Posa",                   fn42Posa                       },
  {"fn42Aip",                    fn42Aip                        },
  {"fn42AlphaRotate",            fn42AlphaRotate                },
  {"fn42AlphaShift",             fn42AlphaShift                 },
  {"fn42Alpha",                  fn42Alpha                      },
  // Program engine: navigate to a global step (selects the current program) and clear the local variables of the current program (walks the loaded program steps;
  // needs res/testPgms/testPgms.bin staged in the CWD).
  {"fnGotoDot",                  fnGotoDot                      },
  {"fnClCVar",                   fnClCVar                       },
  // Backup serializer round-trip: save the whole calculator state to backup.cfg and restore it. Exercises both directions of saveRestoreBackup.c.
  // Resets the calculator, so its corpus test must run last.
  {"fnBackupRoundtrip",          covBackupRoundtrip,          1 },
  {"fnBackupDecimalCov",         covBackupDecimalRoundtrip,   1 },
  {"fnBackupMimCov",             covBackupMim,                1 },
  {"fnBackupTextNulCov",         covBackupTextNul,            1 },
  {"fnUtf8EncodeCov",            covUtf8Encode,               1 },
  {"fnKeyLabelRestoreCov",       covKeyLabelRestore,          1 },
  {"fnBackupBadRegionCount",     covBackupCorruptRegionCount, 1 },
  {"fnBackupBadTamFunction",     covBackupCorruptTamFunction, 1 },
  {"fnDataDecimalRoundtripCov",  covDataDecimalRoundtrip,      1 },
  {"fnDataShortIntSignCov",      covDataShortIntSign,          1 },
  {"covConvToSI",                covConvToSI,                 1 },
  {"covConvFromSI",              covConvFromSI,               1 },
  {"fnUnitOp",                   fnUnitOp                       },
  {"fnUnitPfx",                  fnUnitPfx                      },
  {"fnEngExpLeft",               fnEngExpLeft                   },
  {"fnEngExpRight",              fnEngExpRight                  },
  {"fnEngExpClear",              fnEngExpClear                  },
  {"fnMultiplySI",               fnMultiplySI                   },
  {"fnUBase",                    fnUBase                        },
  {"fnUBaseFrom",                fnUBaseFrom                    },
  {"fnUVal",                     fnUVal                         },
  {"fnUnitConvertYX",            fnUnitConvertYX                },
  {"fnToUnit",                   fnToUnit                       },
  {"fnUFact",                    fnUFact                        },
  {"fnUnitCompareTiCov",         covUnitCompareTi,            1 },
  {"fnUnitExprCov",              covUnitExpr,                 1 },
  {"fnNimUnitAttachCov",         covNimUnitAttach,            1 },
  {"fnUnitExactExponentCov",     covUnitExactExponent,        1 },
  {"fnUnitDigitsCov",            covUnitDigits,               1 },
  {"fnUnitEqualCov",             covUnitEqual,                1 },
  {"fnUnitEditRoundTripCov",     covUnitEditRoundTrip,        1 },
  {"fnUnitKeyCaptionCov",        covUnitKeyCaption,           1 },
  {"fnUnitSolveRefuseCov",       covUnitSolveRefuse,          1 },
  {"fnUnitAssignCov",            covUnitAssign,               1 },
  {"fnUnitAssignRoundtripCov",   covUnitAssignRoundtrip,      1 },
  {"fnUnitAssignNameCov",        covUnitAssignName,           1 },
  {"fnPlotReset",                fnPlotReset                    },
  {"fnEqSetCov",                 covEqSet,                    1 },
  {"fnEqClearCov",               covEqClear,                  1 },
  {"fnLoadGraphPgmsCov",         covLoadGraphPgms,            1 },
  {"fnRestoreIntBaseCov",        covRestoreShortIntBase,      1 },
  {"fnLoadNestedPgmsCov",        covLoadNestedPgms,           1 },
  {"fnLoadCsolvePgmsCov",        covLoadCsolvePgms,           1 },
  {"fnCsolveMenuCov",            covCsolveMenu,               1 },
  {"fnEngineFlagsCov",           covEngineFlags,              1 },
  {"fnSolveStackCov",            covSolveKeepsStack,          1 },
  {"fnPlotStackCov",             covPlotKeepsStack,           1 },
  {"fnLoadNestedFastPgmsCov",    covLoadNestedFastPgms,       1 },
  {"fnShowShortIntCov",          covShowShortInteger,         1 },
  {"fnBmpNameCov",               covBmpName,                  1 },
  {"fnHashBmpCov",               covHashBmp,                  1 },
  {"fnRealToDoubleCov",          covRealToDouble,             1 },
  {"fnResultConversionCov",      covResultConversion,         1 },
  {"fnAdjustResultCov",          covAdjustResult,             1 },
  {"fnTimerInputCov",            covTimerInput,                1 },
  {"fnStateRoundtrip",           covStateRoundtrip,           1 },
  {"fnShortIntWSRestoreCov",     covShortIntWordSizeRestore,  1 },
  {"fnRestoreItemNumCov",        covRestoreItemNumbers,       1 },
  {"fnLoadRamFullCov",           covLoadRamFull,              1 },
  {"fnLoadLocalsCov",            covLoadLocalsAfterRefusal,   1 },
  {"fnConfigRoundingCov",        covConfigRounding,           1 },
  {"fnEqCalcCov",                covEqCalc,                   1 },
  {"fnEqCheckCov",               covEqCheck,                  1 },
  {"fnExportLongLiteralCov",     covExportLongLiteral,        1 },
  {"fnVecToEqnRtCov",            covVecToEqnRoundTrip,        1 },
  {"fnDerivEqCov",               covDerivEq,                  1 },
  {"fnSolveRootCov",             covSolveRoot,                1 },
  {"fnCpxSolveRootCov",          covCpxSolveRoot,             1 },
  {"fnEqSolveDispatchCov",       covEqSolveDispatch,          1 },
  {"fnDataLongIntSignCov",       covDataLongIntSign,          1 },
  {"fnDataMatrixDimCov",         covDataMatrixDimension,      1 },
  {"fnStateMatrixDimCov",        covStateMatrixDimension,     1 },
  {"fnMimRowColCov",             covMimRowCol,                1 },
  {"fnPolarNimCloseCov",         covPolarNimClose,            1 },
  {"fnIndexedElementCov",        covIndexedElement,           1 },
  {"fnDerivErrCov",              covDerivErr,                 1 },
  {"fnSolveErrCov",              covSolveErr,                 1 },
  {"fnLoadPgmCov",               covLoadPgm,                  1 },
  {"fnLoadUndoErrPgmsCov",       covLoadUndoErrPgms,          1 },
  {"fnErrThenUndoCov",           covErrThenUndo,              1 },
  {"fnMvarPageNoPgmCov",         covMvarPageNoProgram,        1 },
  {"fnLoadPgmLongLabelCov",      covLoadPgmLongLabel,         1 },
  {"fnLoadStateLongLabelCov",    covLoadStateLongLabel,       1 },
  {"fnRestoreWeekRuleCov",       covRestoreWeekRule,          1 },
  {"fnIterationTiCov",           covIterationTi,              1 },
  {"fnNamedVarFoldCov",          covNamedVariableFold,        1 },
  {"fnStatsRegisterCov",         covStatsRegister,            1 },
  {"fnHistoElementCov",          covHistoElement,             1 },
  {"fnVarianceCentredCov",       covVarianceCentred,           1 },
  {"fnPolarDisplayCapCov",       covPolarDisplayCap,          1 },
  {"fnDecimalDisplayCov",        covDecimalDisplay,           1 },
  {"fnScreenFmaCov",             covScreenFma,                1 },
  {"fnPrinterNumberCov",         covPrinterNumber,            1 },
  {"fnScreenPolarCov",           covScreenPolar,              1 },
  {"fnExpFixedTagCov",           covExpFixedTag,              1 },
  {"fnExpFixedKeyCov",           covExpFixedKey,              1 },
  {"fnBinaryPrefixCov",          covBinaryPrefix,             1 },
  {"fnRegParamCov",              covRegParam,                 1 },
  {"fnIndirectRegParamCov",      covIndirectRegParam,         1 },
  {"fnDerivPgmCov",              covDerivPgm,                 1 },
  {"fnDerivMvarPgmCov",          covDerivMvarPgm,             1 },
  {"fnDerivAccPgm",              covDerivAccPgm,              1 },
  {"fnDerivUiCov",               covDerivUi,                  1 },
  {"fnSolvePgmCov",              covSolvePgm,                 1 },
  {"fnIntegrateCov",             covIntegrate,                1 },
  {"fnIntegrateCheckCov",        covIntegrateCheck,           1 },
  {"fnRmIterationCov",           covRmIteration,              1 },
  {"fnIntegrateErrCov",          covIntegrateErr,             1 },
  {"fnMvarKeyCov",               covMvarKey,                  1 },
  {"fnFigLabelCov",              covFigLabel,                 1 },
  {"fnMatEditScrollCov",         covMatrixEditorScroll,       1 },
  {"fnIntegratePgmCov",          covIntegratePgm,             1 },
  {"fnNamedVarCacheCov",         covNamedVariableCache,       1 },
  {"fnSumProdCov",               covSumProd,                  1 },
  {"fnAlgdepCov",                covAlgdep,                   1 },
  {"fnISumProdCov",              covISumProd,                 1 },
  {"fnProgramFlowCov",           covProgramFlow,              1 },
  {"fnTvmCov",                   covTvm,                      1 },
  {"fnTvmPmtCov",                covTvmPmt,                   1 },
  {"fnEffCov",                   covEff,                      1 },
  {"fnEffToICov",                covEffToI,                   1 },
  {"fnAmortCov",                 covAmort,                    1 },
  {"fnAmortNextCov",             covAmortNext,                1 },
  // Statistics (use FARG=1 with fnSigmaAddRem to accumulate a (Y,X) data point).
  {"fnSigmaAddRem",              fnSigmaAddRem                  },
  {"fnMeanX",                    fnMeanX                        },
  {"fnMeanXY",                   fnMeanXY                       },
  {"fnGeometricMeanXY",          fnGeometricMeanXY              },
  {"fnHarmonicMeanXY",           fnHarmonicMeanXY               },
  {"fnRMSMeanXY",                fnRMSMeanXY                    },
  {"fnWeightedMeanX",            fnWeightedMeanX                },
  {"fnMedianXY",                 fnMedianXY                     },
  {"fnSampleStdDev",             fnSampleStdDev                 },
  {"fnPopulationStdDev",         fnPopulationStdDev             },
  {"fnStandardError",            fnStandardError                },
  {"fnSampleCovariance",         fnSampleCovariance             },
  {"fnPopulationCovariance",     fnPopulationCovariance         },
  {"fnLowerQuartileXY",          fnLowerQuartileXY              },
  {"fnUpperQuartileXY",          fnUpperQuartileXY              },
  {"fnIQRXY",                    fnIQRXY                        },
  {"fnDeltaPercentXmean",        fnDeltaPercentXmean            },
  {"fnPcSigmaDeltaPcXmean",      fnPcSigmaDeltaPcXmean          },
  {"fnGeometricSampleStdDev",    fnGeometricSampleStdDev        },
  {"fnGeometricStandardError",   fnGeometricStandardError       },
  {"fnWeightedSampleStdDev",     fnWeightedSampleStdDev         },
  {"fnWeightedPopulationStdDev", fnWeightedPopulationStdDev     },
  {"fnWeightedStandardError",    fnWeightedStandardError        },
  {"fnPercentileXY",             fnPercentileXY                 },
  {"fnCoeffDetermination",       fnCoefficientDetermination     },
  {"fnMinExpStdDev",             fnMinExpStdDev,              1 },
  {"fnStatSa",                   fnStatSa                       },
  {"fnAmortP",                   fnAmortP                       },
  {"fnAmortInt",                 fnAmortInt                     },
  {"fnAmortPrn",                 fnAmortPrn                     },
  {"fnAmortBal",                 fnAmortBal                     },
  {"fn10Pow",                    fn10Pow                        },
  {"fn2Pow",                     fn2Pow                         },
  {"fnAdd",                      fnAdd                          },
  {"fnAim",                      fnAim                          },
  {"fnAgm",                      fnAgm                          },
  {"fnArccos",                   fnArccos                       },
  {"fnArccosh",                  fnArccosh                      },
  {"fnArcsin",                   fnArcsin                       },
  {"fnArcsinh",                  fnArcsinh                      },
  {"fnArctan",                   fnArctan                       },
  {"fnArctanh",                  fnArctanh                      },
  {"fnArg",                      fnArg                          },
  {"fnAsr",                      fnAsr                          },
  {"fnAtan2",                    fnAtan2                        },
  {"fnBatteryVoltage",           fnBatteryVoltage               },
  {"fnBesselJ",                  fnBesselJ                      },
  {"fnBesselY",                  fnBesselY                      },
  {"fnBinomialI",                fnBinomialI                    },
  {"fnBinomialL",                fnBinomialL                    },
  {"fnBinomialP",                fnBinomialP                    },
  {"fnBinomialR",                fnBinomialR                    },
  {"fnBn",                       fnBn                           },
  {"fnBnStar",                   fnBnStar                       },
  {"fnCauchyI",                  fnCauchyI                      },
  {"fnCauchyL",                  fnCauchyL                      },
  {"fnCauchyP",                  fnCauchyP                      },
  {"fnCauchyR",                  fnCauchyR                      },
  {"fnCb",                       fnCb                           },
  {"fnCeil",                     fnCeil                         },
  {"fnChangeSign",               fnChangeSign                   },
  {"fnChebyshevT",               fnChebyshevT                   },
  {"fnChebyshevU",               fnChebyshevU                   },
  {"fnChi2I",                    fnChi2I                        },
  {"fnChi2L",                    fnChi2L                        },
  {"fnChi2P",                    fnChi2P                        },
  {"fnChi2R",                    fnChi2R                        },
  {"fnClearRegisters",           fnClearRegisters               },
  {"fnClearStack",               fnClearStack                   },
  {"fnClFAll",                   fnClFAll                       },
  {"fnClSigma",                  fnClSigma                      },
  {"fnClX",                      fnClX                          },
  {"fnConjugate",                fnConjugate                    },
  {"fnConstant",                 fnConstant                     },
  {"fnCos",                      fnCos                          },
  {"fnCosh",                     fnCosh                         },
  {"fnCountBits",                fnCountBits                    },
  {"fnCross",                    fnCross                        },
  {"fnCube",                     fnCube                         },
  {"fnCubeRoot",                 fnCubeRoot                     },
  {"fnCvtDbRatio",               fnCvtDbRatio                   },
  {"fnCvtDegGrad",               fnCvtDegGrad                   },
  {"fnCvtDegRad",                fnCvtDegRad                    },
  {"fnCvtGradRad",               fnCvtGradRad                   },
  {"fnCvtHMSHR",                 fnCvtHMSHR                     },
  {"fnCvtRatioDb",               fnCvtRatioDb                   },
  {"fnCvtTemp",                  fnCvtTemp                      },
  {"fnCxToRe",                   fnCxToRe                       },
  {"fnCyx",                      fnCyx                          },
  {"fnDateTo",                   fnDateTo                       },
  {"fnDateToJulian",             fnDateToJulian                 },
  {"fnDateTimeToJulian",         fnDateTimeToJulian             },
  {"fnDay",                      fnDay                          },
  {"fnDblDivide",                fnDblDivide                    },
  {"fnDblDivideRemainder",       fnDblDivideRemainder           },
  {"fnDblMultiply",              fnDblMultiply                  },
  {"fnDec",                      fnDec                          },
  {"fnDecomp",                   fnDecomp                       },
  {"fnDeltaPercent",             fnDeltaPercent                 },
  {"fnDenMax",                   fnDenMax                       },
  {"fnDeterminant",              fnDeterminant                  },
  {"fnDisplayFormatTime",        fnDisplayFormatTime            },
  {"fnVectorDist",               fnVectorDist                   },
  {"fnSwapRows",                 fnSwapRows                     },
  {"fnSwapColumns",              fnSwapColumns                  },
  {"fnColumnMin",                fnColumnMin                    },
  {"fnColumnMax",                fnColumnMax                    },
  {"fnSetMatrixDimensions",      fnSetMatrixDimensions          },
  {"fnIndexMatrix",              fnIndexMatrix                  },
  {"fnDivide",                   fnDivide                       },
  {"fnDot",                      fnDot                          },
  {"fnDrop",                     fnDrop                         },
  {"fnDropY",                    fnDropY                        },
  {"fnConvertMxToStk",           fnConvertMxToStk               },
  {"fnConvertStkToMx",           fnConvertStkToMx               },
  {"fnEigenvalues",              fnEigenvalues                  },
  {"fnEigenvectors",             fnEigenvectors                 },
  {"fnExchangeStkToMx",          fnExchangeStkToMx              },
  {"fnEllipse",                  fnEllipse                      },
  {"fnEllipticE",                fnEllipticE                    },
  {"fnEllipticEphi",             fnEllipticEphi                 },
  {"fnEllipticFphi",             fnEllipticFphi                 },
  {"fnEllipticK",                fnEllipticK                    },
  {"fnEllipticPi",               fnEllipticPi                   },
  {"fnErf",                      fnErf                          },
  {"fnErfc",                     fnErfc                         },
  {"fnPNorm",                    fnPNorm                        },
  {"fnEulersFormula",            fnEulersFormula                },
  {"fnExp",                      fnExp                          },
  {"fnExpM1",                    fnExpM1                        },
  {"fnExpMod",                   fnExpMod                       },
  {"fnEML",                      fnEML                          },
  {"fnExponentialI",             fnExponentialI                 },
  {"fnExponentialL",             fnExponentialL                 },
  {"fnExponentialP",             fnExponentialP                 },
  {"fnExponentialR",             fnExponentialR                 },
  {"fnExpt",                     fnExpt                         },
  {"fnFactorial",                fnFactorial                    },
  {"fnFib",                      fnFib                          },
  {"fnFillStack",                fnFillStack                    },
  {"fnFloor",                    fnFloor                        },
  {"fnFp",                       fnFp                           },
  {"fnFreeFlashMemory",          fnFreeFlashMemory              },
  {"fnFreeMemory",               fnFreeMemory                   },
  {"fnF_I",                      fnF_I                          },
  {"fnF_L",                      fnF_L                          },
  {"fnF_P",                      fnF_P                          },
  {"fnF_R",                      fnF_R                          },
  {"fnGamma",                    fnGamma                        },
  {"fnGammaX",                   fnGammaX                       },
  {"fnGcd",                      fnGcd                          },
  {"fnGd",                       fnGd                           },
  {"fnGeometricI",               fnGeometricI                   },
  {"fnGeometricL",               fnGeometricL                   },
  {"fnGeometricP",               fnGeometricP                   },
  {"fnGeometricR",               fnGeometricR                   },
  {"fnGetIntegerSignMode",       fnGetIntegerSignMode           },
  {"fnGetLocR",                  fnGetLocR                      },
  {"fnGetRoundingMode",          fnGetRoundingMode              },
  {"fnGetSignificantDigits",     fnGetSignificantDigits         },
  {"fnGetStackSize",             fnGetStackSize                 },
  {"fnGetWordSize",              fnGetWordSize                  },
  {"fnHermite",                  fnHermite                      },
  {"fnHermiteP",                 fnHermiteP                     },
  {"fnHypergeometricI",          fnHypergeometricI              },
  {"fnHypergeometricL",          fnHypergeometricL              },
  {"fnHypergeometricP",          fnHypergeometricP              },
  {"fnHypergeometricR",          fnHypergeometricR              },
  {"fnIDiv",                     fnIDiv                         },
  {"fnIDivR",                    fnIDivR                        },
  {"fnImaginaryPart",            fnImaginaryPart                },
  {"fnInvert",                   fnInvert                       },
  {"fnInvertMatrix",             fnInvertMatrix                 },
  {"fnInvGd",                    fnInvGd                        },
  {"fnIp",                       fnIp                           },
  {"fnLint",                     fnLint                         },
  {"fnSint",                     fnSint                         },
  {"fnIsPrime",                  fnIsPrime                      },
  {"fnNextPrime",                fnNextPrime                    },
  {"fnPrimeFactors",             fnPrimeFactors                 },
  {"fnEvPFacts",                 fnEvPFacts                     },
  {"fnIxyz",                     fnIxyz                         },
  {"fnJacobiAmplitude",          fnJacobiAmplitude              },
  {"fnJacobiCn",                 fnJacobiCn                     },
  {"fnJacobiDn",                 fnJacobiDn                     },
  {"fnJacobiSn",                 fnJacobiSn                     },
  {"fnJacobiZeta",               fnJacobiZeta                   },
  {"fnJulianToDateTime",         fnJulianToDateTime             },
  {"fnKmletok100K",              fnKmletok100K                  },
  {"fnL100Tomgus",               fnL100Tomgus                   },
  {"fnL100Tomguk",               fnL100Tomguk                   },
  {"fnLaguerre",                 fnLaguerre                     },
  {"fnLaguerreAlpha",            fnLaguerreAlpha                },
  {"fnLcm",                      fnLcm                          },
  {"fnLegendre",                 fnLegendre                     },
  {"fnLINPOL",                   fnLINPOL                       },
  {"fnLn",                       fnLn                           },
  {"fnLnP1",                     fnLnP1                         },
  {"fnLnGamma",                  fnLnGamma                      },
  {"fnLog10",                    fnLog10                        },
  {"fnLog2",                     fnLog2                         },
  {"fnLogisticI",                fnLogisticI                    },
  {"fnLogisticL",                fnLogisticL                    },
  {"fnLogisticP",                fnLogisticP                    },
  {"fnLogisticR",                fnLogisticR                    },
  {"fnLogNormalI",               fnLogNormalI                   },
  {"fnLogNormalL",               fnLogNormalL                   },
  {"fnLogNormalP",               fnLogNormalP                   },
  {"fnLogNormalR",               fnLogNormalR                   },
  {"fnStdNormalI",               fnStdNormalI                   },
  {"fnStdNormalL",               fnStdNormalL                   },
  {"fnStdNormalP",               fnStdNormalP                   },
  {"fnStdNormalR",               fnStdNormalR                   },
  {"fnLogXY",                    fnLogXY                        },
  {"fnLnBeta",                   fnLnBeta                       },
  {"fnBeta",                     fnBeta                         },
  {"fnLj",                       fnLj                           },
  {"fnLogicalAnd",               fnLogicalAnd                   },
  {"fnLogicalNand",              fnLogicalNand                  },
  {"fnLogicalNor",               fnLogicalNor                   },
  {"fnLogicalNot",               fnLogicalNot                   },
  {"fnLogicalOr",                fnLogicalOr                    },
  {"fnLogicalXnor",              fnLogicalXnor                  },
  {"fnLogicalXor",               fnLogicalXor                   },
  {"fnLuDecomposition",          fnLuDecomposition              },
  {"fnM1Pow",                    fnM1Pow                        },
  {"fnMagnitude",                fnMagnitude                    },
  {"fnMant",                     fnMant                         },
  {"fnMaskl",                    fnMaskl                        },
  {"fnMaskr",                    fnMaskr                        },
  {"fnMatrixIdentity",           fnMatrixIdentity               },
  {"fnMatrixSquareRoot",         fnMatrixSquareRoot             },
  {"fnMax",                      fnMax                          },
  {"fnMgeuktok100M",             fnMgeuktok100M                 },
  {"fnMgeustok100M",             fnMgeustok100M                 },
  {"fnMin",                      fnMin                          },
  {"fnMirror",                   fnMirror                       },
  {"fnMod",                      fnMod                          },
  {"fnMonth",                    fnMonth                        },
  {"fnMulMod",                   fnMulMod                       },
  {"fnMultiply",                 fnMultiply                     },
  {"fnNegBinomialI",             fnNegBinomialI                 },
  {"fnNegBinomialL",             fnNegBinomialL                 },
  {"fnNegBinomialP",             fnNegBinomialP                 },
  {"fnNegBinomialR",             fnNegBinomialR                 },
  {"fnNeighb",                   fnNeighb                       },
  {"fnNop",                      fnNop                          },
  {"fnNormalI",                  fnNormalI                      },
  {"fnNormalL",                  fnNormalL                      },
  {"fnNormalP",                  fnNormalP                      },
  {"fnNormalR",                  fnNormalR                      },
  {"fnParallel",                 fnParallel                     },
  {"fnPi",                       fnPi                           },
  {"fnPercent",                  fnPercent                      },
  {"fnPercentMRR",               fnPercentMRR                   },
  {"fnPercentHPR",               fnPercentHPR                   },
  {"fnPercentAER",               fnPercentAER                   },
  {"fnPercentMG",                fnPercentMG                    },
  {"fnPercentT",                 fnPercentT                     },
  {"fnPercentPlusMG",            fnPercentPlusMG                },
  {"fnPercentSigma",             fnPercentSigma                 },
  {"fnPoissonI",                 fnPoissonI                     },
  {"fnPoissonL",                 fnPoissonL                     },
  {"fnPoissonP",                 fnPoissonP                     },
  {"fnPoissonR",                 fnPoissonR                     },
  {"fnPower",                    fnPower                        },
  {"fnPyx",                      fnPyx                          },
  {"fnQrDecomposition",          fnQrDecomposition              },
  {"fnRealPart",                 fnRealPart                     },
  {"fnRecallIJ",                 fnRecallIJ                     },
  {"fnReToCx",                   fnReToCx                       },
  {"fnRj",                       fnRj                           },
  {"fnRL",                       fnRl                           },
  {"fnRLC",                      fnRlc                          },
  {"fnRmd",                      fnRmd                          },
  {"fnRollDown",                 fnRollDown                     },
  {"fnRollUp",                   fnRollUp                       },
  {"fnRound",                    fnRound                        },
  {"fnRoundi",                   fnRoundi                       },
  {"fnRowColSum",                fnRowColSum                    },
  {"fnRR",                       fnRr                           },
  {"fnRRC",                      fnRrc                          },
  {"fnSign",                     fnSign                         },
  {"fnSin",                      fnSin                          },
  {"fnSinc",                     fnSinc                         },
  {"fnSincpi",                   fnSincpi                       },
  {"fnSinh",                     fnSinh                         },
  {"fnSl",                       fnSl                           },
  {"fnSlvc",                     fnSlvc                         },
  {"fnSlvp",                     fnSlvp                         },
  {"fnSlvq",                     fnSlvq                         },
  {"fnVecToEqn",                 fnVecToEqn                     },
  {"fnSquare",                   fnSquare                       },
  {"fnSr",                       fnSr                           },
  {"fnStoreIJ",                  fnStoreIJ                      },
  {"fnSqrt1Px2",                 fnSqrt1Px2                     },
  {"fnSquareRoot",               fnSquareRoot                   },
  {"fnSubtract",                 fnSubtract                     },
  {"fnSumXY",                    fnSumXY                        },
  {"fnSwapRealImaginary",        fnSwapRealImaginary            },
  {"fnSwapXY",                   fnSwapXY                       },
  {"fnTan",                      fnTan                          },
  {"fnTanh",                     fnTanh                         },
  {"fnToDate",                   fnToDate                       },
  {"fnHRtoTM",                   fnHRtoTM                       },
  {"fnHMStoTM",                  fnHMStoTM                      },
  {"fnToReal",                   fnToReal                       },
  {"fnToPolar2",                 fnToPolar2                     },
  {"fnToRect2",                  fnToRect2                      },
  {"fnTranspose",                fnTranspose                    },
  {"fnXXfn",                     fnXXfn                         },
  {"fnXXfn_RSD",                 fnXXfn_RSD                     },
  {"fnXXfn_RDP",                 fnXXfn_RDP                     },
  {"fnEffToI",                   fnEffToI                       },
  {"fnEff",                      fnEff                          },
  {"fnTvmVar",                   fnTvmVar                       },
  {"fnTvmVarIp",                 fnTvmVarIp                     },
  {"fnT_I",                      fnT_I                          },
  {"fnT_L",                      fnT_L                          },
  {"fnT_P",                      fnT_P                          },
  {"fnT_R",                      fnT_R                          },
  {"fnUlp",                      fnUlp                          },
  {"fnUnitConvert",              fnUnitConvert                  },
  {"fnUnitVector",               fnUnitVector                   },
  {"fnUnzip",                    fnUnzip                        },
  {"fnVectorAngle",              fnVectorAngle                  },
  {"fnWday",                     fnWday                         },
  {"fnWeibullI",                 fnWeibullI                     },
  {"fnWeibullL",                 fnWeibullL                     },
  {"fnWeibullP",                 fnWeibullP                     },
  {"fnWeibullR",                 fnWeibullR                     },
  {"fnWinverse",                 fnWinverse                     },
  {"fnWnegative",                fnWnegative                    },
  {"fnWpositive",                fnWpositive                    },
  {"fnXthRoot",                  fnXthRoot                      },
  {"fnXToDate",                  fnXToDate                      },
  {"fnXAlmostEqual",             fnXAlmostEqual                 },
  {"fnYear",                     fnYear                         },
  {"fnZeta",                     fnZeta                         },
  {"fnZip",                      fnZip                          },
  {"fnDeltaToStar",              fnDeltaToStar                  },
  {"fnStarToDelta",              fnStarToDelta                  },
  {"fnSymToAbc",                 fnSymToAbc                     },
  {"fnAbcToSym",                 fnAbcToSym                     },
  {"fnCopyXtoAbc",               fnCopyXtoAbc                   },
  {"fnTripleZfromVI",            fnTripleZfromVI                },
  {"fnTripleVfromIZ",            fnTripleVfromIZ                },
  {"fnTripleIfromVZ",            fnTripleIfromVZ                },
  {"fnTripleFlipPolar",          fnTripleFlipPolar              },
  // Bit set/flip on X and the bit-set/clear tests (FARG = bit number).
  {"fnSb",                       fnSb                           },
  {"fnBs",                       fnBs                           },
  {"fnBc",                       fnBc                           },
  {"fnFb",                       fnFb                           },
  // Flag test and test-and-modify (FARG = flag number).
  {"fnIsFlagSet",                fnIsFlagSet                    },
  {"fnIsFlagSetSet",             fnIsFlagSetSet                 },
  {"fnIsFlagSetClear",           fnIsFlagSetClear               },
  {"fnIsFlagSetFlip",            fnIsFlagSetFlip                },
  {"fnIsFlagClearSet",           fnIsFlagClearSet               },
  {"fnIsFlagClearClear",         fnIsFlagClearClear             },
  {"fnIsFlagClearFlip",          fnIsFlagClearFlip              },
  {"fnFlipFlag",                 fnFlipFlag                     },
  {"fnGetSystemFlag",            fnGetSystemFlag                },
  // Clear / delete all named variables (FARG = confirmation).
  {"fnClearAllVariables",        fnClearAllVariables            },
  {"fnDeleteAllVariables",       fnDeleteAllVariables           },
  // Register range management (range packed in X as s.NNDDD).
  {"fnRegSort",                  fnRegSort                      },
  {"fnRegSwap",                  fnRegSwap                      },
  {"fnRegCopy",                  fnRegCopy                      },
  {"fnRegClr",                   fnRegClr                       },
  // Statistics readouts (need accumulated sigma data; FARG selects the sum).
  {"fnXmin",                     fnXmin                         },
  {"fnXmax",                     fnXmax                         },
  {"fnRangeXY",                  fnRangeXY                      },
  {"fnStatSum",                  fnStatSum                      },
  // Histogram setup (fnConvertStatsToHisto arms it; FARG = ITM_X / ITM_Y).
  {"fnSetNBins",                 fnSetNBins                     },
  {"fnSetLoBin",                 fnSetLoBin                     },
  {"fnSetHiBin",                 fnSetHiBin                     },
  {"fnConvertStatsToHisto",      fnConvertStatsToHisto          },
  // Configuration: modes, display settings, getters (config.c).
  {"fnAngularMode",              fnAngularMode                  },
  {"fnIntegerMode",              fnIntegerMode                  },
  {"fnFractionType",             fnFractionType                 },
  {"fnRange",                    fnRange                        },
  {"fnHide",                     fnHide                         },
  {"fnClearAllFin",              fnClearAllFin                  },
  {"fnSetADM",                   fnSetADM                       },
  {"fnSetDMX",                   fnSetDMX                       },
  {"fnSetWordSize",              fnSetWordSize                  },
  {"fnSetISM",                   fnSetISM                       },
  {"fnSetNDEC",                  fnSetNDEC                      },
  {"fnSetBaseNr",                fnSetBaseNr                    },
  {"fnSetC47",                   fnSetC47                       },
  {"fnSetRJ",                    fnSetRJ                        },
  {"fnSetJM",                    fnSetJM                        },
  {"fnSetHP35",                  fnSetHP35                      },
  {"fnSetREALDF",                fnSetREALDF                    },
  {"fnSetFractionDigits",        fnSetFractionDigits            },
  {"fnSetSignificantDigits",     fnSetSignificantDigits         },
  {"fnSetRoundingMode",          fnSetRoundingMode              },
  {"fnGetADM",                   fnGetADM                       },
  {"fnGetDMX",                   fnGetDMX                       },
  {"fnGetRange",                 fnGetRange                     },
  {"fnGetHide",                  fnGetHide                      },
  {"fnGetNDEC",                  fnGetNDEC                      },
  {"fnGetREALDF",                fnGetREALDF                    },
  {"fnGetFractionDigits",        fnGetFractionDigits            },
  {"fnGetLastErr",               fnGetLastErr                   },
  {"fnMenuGapL",                 fnMenuGapL                     },
  {"fnMenuGapR",                 fnMenuGapR                     },
  {"fnMenuGapRX",                fnMenuGapRX                    },
  {"fnSettingsDispFormatGrpL",   fnSettingsDispFormatGrpL       },
  {"fnSettingsDispFormatGrpHex", fnSettingsDispFormatGrpHex     },
  {"fnSettingsDispFormatGrpBin", fnSettingsDispFormatGrpBin     },
  {"fnSettingsDispFormatGrpR",   fnSettingsDispFormatGrpR       },
  {"fnSettingsDispFormatGrp1L",  fnSettingsDispFormatGrp1L      },
  {"fnP_All_Regs",               fnP_All_Regs                   },
  {"fnDisplayFormatTime",        fnDisplayFormatTime            },
  {"fnClAll",                    fnClAll                        },
  {"fnWho",                      fnWho                          },

  {"fnExecute",                  runPgm                         },
  {"",                           NULL                           }
};
#if (defined __GNUC__ && __GNUC__ + (__GNUC_MINOR__ >= 6) > 4) || (defined __clang__ && __clang_major__ >= 3)
#pragma GCC diagnostic pop
#endif



void printRegisterToString(calcRegister_t regist, char *registerContent) { // registerContent takes REGISTER_TEXT_LENGTH bytes
  char str[UTF8_STRING_LENGTH];

  if(getRegisterDataType(regist) == dtReal34) {
    real34ToString(REGISTER_REAL34_DATA(regist), str);
    sprintf(registerContent, "real34 %s %s", str, getAngularModeName(getRegisterAngularMode(regist)));
  }

  else if(getRegisterDataType(regist) == dtComplex34) {    //This needs to change to use the standard complex to string function
    real34ToString(REGISTER_REAL34_DATA(regist), str);
    sprintf(registerContent, "complex34 %s ", str);

    real34ToString(REGISTER_IMAG34_DATA(regist), str);
    if(real34IsNegative(REGISTER_IMAG34_DATA(regist))) {
      strcat(registerContent, "- ix");
      strcat(registerContent, str + 1);
    }
    else {
      strcat(registerContent, "+ ix");
      strcat(registerContent, str);
    }
  }

  else if(getRegisterDataType(regist) == dtString) {
    stringToUtf8(REGISTER_STRING_DATA(regist), (uint8_t *)str);
    sprintf(registerContent, "string (%" PRIu32 " bytes) |%s|", TO_BYTES(getRegisterMaxDataLengthInBlocks(regist)), str);
  }

  else if(getRegisterDataType(regist) == dtShortInteger) {
    uint64_t value = *(REGISTER_SHORT_INTEGER_DATA(regist));
    sprintf(registerContent, "short integer %08x-%08x (base %u)", (unsigned int)(value>>32), (unsigned int)(value&0xffffffff), getRegisterTag(regist));
  }

  else if(getRegisterDataType(regist) == dtConfig) {
    strcpy(registerContent, "Configuration data");
  }

  else if(getRegisterDataType(regist) == dtLongInteger) {
    longInteger_t lgInt;
    char lgIntStr[3000];

    convertLongIntegerRegisterToLongInteger(regist, lgInt);
    longIntegerToAllocatedString(lgInt, lgIntStr, sizeof(lgIntStr));
    longIntegerFree(lgInt);
    sprintf(registerContent, "long integer (%" PRIu32 " bytes) %s", TO_BYTES(getRegisterMaxDataLengthInBlocks(regist)), lgIntStr);
  }

  else if(getRegisterDataType(regist) == dtTime) {
    real34ToString(REGISTER_REAL34_DATA(regist), str);
    sprintf(registerContent, "time %s", str);
  }

  else if(getRegisterDataType(regist) == dtDate) {
    real34ToString(REGISTER_REAL34_DATA(regist), str);
    sprintf(registerContent, "date %s", str);
  }

  else {
    sprintf(registerContent, "In printRegisterToString: data type %s not supported", getRegisterDataTypeName(regist, false, false));
  }
}



void runPgm(uint16_t unusedButMandatoryParameter) {
  if(label != INVALID_VARIABLE) {
    dynamicSoftmenu[0].numItems = 0;
    free(dynamicSoftmenu[0].menuContent); // release the dynamic menu buffer before dropping the pointer
    dynamicSoftmenu[0].menuContent = NULL;
    reallyRunFunction(ITM_XEQ, label);
  }
}



void covBackupRoundtrip(uint16_t which) {
  // Save the whole calculator state to backup.cfg and restore it, exercising both the serialize and deserialize halves of saveRestoreBackup.c.
  // restoreCalc() bails when the sample programs are loaded, so clear that flag first; it resets the calculator, so this must be the last test in the list.
  // With which set, RM 0 is selected between the save and the restore, as at power-on, so a restored RM has to reach the Real34 context itself.
  loadTestPrograms = false;
  saveCalc();
  if(which) {
    fnSetRoundingMode(RM_HALF_EVEN);
  }
  restoreCalc();
}

// An element edited in the matrix editor and not yet in its register survives the save and the restore, as it survives OFF on the calculator, and the restore
// takes the saved matrix instead of allocating another. Reports 1 when both hold.
void covBackupMim(uint16_t unusedButMandatoryParameter) {
  real34_t seven;

  loadTestPrograms = false;
  fnEditMatrix(NOPARAM);
  int32ToReal34(7, &seven);
  real34Copy(&seven, openMatrixMIMPointer.realMatrix.matrixElements);
  const uint32_t freeBefore = getFreeRamMemory();
  saveCalc();
  openMatrixMIMPointer.realMatrix.matrixElements = NULL;   // as at a new start of the simulator
  restoreCalc();

  const bool_t kept = calcMode == CM_MIM && getFreeRamMemory() == freeBefore && real34CompareEqual(openMatrixMIMPointer.realMatrix.matrixElements, &seven);
  mimFinalize();
  calcMode = CM_NORMAL;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(kept ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

// The name of the last state file and the three folders of the file chooser with no NUL in their bytes, as a backup.cfg written by hand, or for the folders by a build
// with a longer C47_PATH_MAX, gives them, are restored with a NUL. Reports 1 when each of the four has one.
void covBackupTextNul(uint16_t unusedButMandatoryParameter) {
  loadTestPrograms = false;
  memset(lastStateFileOpened, 'A', sizeof(lastStateFileOpened));
  memset(lastFolderData,      'A', C47_PATH_MAX);
  memset(lastFolderState,     'A', C47_PATH_MAX);
  memset(lastFolderPrograms,  'A', C47_PATH_MAX);
  saveCalc();
  restoreCalc();

  const bool_t terminated = memchr(lastStateFileOpened, 0, sizeof(lastStateFileOpened)) && memchr(lastFolderData, 0, C47_PATH_MAX)
                         && memchr(lastFolderState, 0, C47_PATH_MAX) && memchr(lastFolderPrograms, 0, C47_PATH_MAX);
  lastStateFileOpened[0] = lastFolderData[0] = lastFolderState[0] = lastFolderPrograms[0] = 0;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(terminated ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

static void covShadowBackupLine(const char *shadowLine);

/**
 * Exercise the decimal-valued fields in backup.cfg at the Real34 range limits
 * and with valid or invalid text.
 */
void covBackupDecimalRoundtrip(uint16_t which) {
  real34_t expectedLo;
  REAL_T_PTR(expectedLastY, 39);

  if(which == 5) {
    stringToReal34("-Infinity", &nBins);
    loadTestPrograms = false;
    saveCalc();
    restoreCalc();

    const bool_t restoredInfinity = real34IsInfinite(&nBins) && real34IsNegative(&nBins);
    reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    int32ToReal34(restoredInfinity ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
    return;
  }

  if(which != 0) {
    loadTestPrograms = false;
    saveCalc();
    switch(which) {
      case 1:
        covShadowBackupLine("SAVED_SIGMA_LASTY:real:not-a-number");
        break;
      case 2:
        covShadowBackupLine("nBins:real34:1E+9999");
        break;
      case 3:
        covShadowBackupLine("nBins:real34:1.0000000000000000000000000000000001");
        break;
      case 4:
        covShadowBackupLine("SAVED_SIGMA_LASTY:real:1.000000000000000000000000000000000000001");
        break;
      default:
        abortTest();
        return;
    }
    restoreCalc();

    const bool_t retainedDefault = which == 1 || which == 4 ? realIsZero(&SAVED_SIGMA_LASTY) : real34IsZero(&nBins);
    reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    int32ToReal34(retainedDefault ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
    return;
  }

  stringToReal34("9.999999999999999999999999999999999E6144", &loBinR);
  real34Copy(&loBinR, &expectedLo);
  stringToReal34("-0", &nBins);
  stringToReal34("NaN", &hiBinR);
  stringToReal("Infinity", &SAVED_SIGMA_LASTX, &ctxtReal39);
  stringToReal("1E-6176", &SAVED_SIGMA_LASTY, &ctxtReal39);
  realCopy(&SAVED_SIGMA_LASTY, expectedLastY);

  loadTestPrograms = false;
  saveCalc();
  restoreCalc();

  const bool_t restoredExactly = real34CompareEqual(&loBinR, &expectedLo) &&
                                 real34IsZero(&nBins) && real34IsNegative(&nBins) &&
                                 real34IsNaN(&hiBinR) &&
                                 realIsInfinite(&SAVED_SIGMA_LASTX) && !realIsNegative(&SAVED_SIGMA_LASTX) &&
                                 realCompareEqual(&SAVED_SIGMA_LASTY, expectedLastY);
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(restoredExactly ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

// Put one parameter line at the front of the backup file that saveCalc() has just written. restoreStateValue() takes the first line whose name matches and stops,
// so a line prepended here shadows the genuine one further down while the rest of the file - including the hexDump bodies, which are found by walking on from
// their own header line - stays byte for byte what the calculator wrote. That is the smallest way to hand the parser one corrupt field and nothing else.
static void covShadowBackupLine(const char *shadowLine) {
  const char *backupPath = _ioFileNameFromFilePath(ioPathBackup);   // not fileName: the suite has a global of that name
  FILE       *f          = fopen(backupPath, "rb");
  long        fileSize;
  size_t      bytesRead;
  char       *body;

  if(f == NULL) {
    return;
  }
  fseek(f, 0, SEEK_END);
  fileSize = ftell(f);
  fseek(f, 0, SEEK_SET);
  if(fileSize <= 0) {
    fclose(f);
    return;
  }
  body = malloc((size_t)fileSize);
  if(body == NULL) {
    fclose(f);
    return;
  }
  bytesRead = fread(body, 1, (size_t)fileSize, f);
  fclose(f);

  f = fopen(backupPath, "wb");
  if(f != NULL) {
    fprintf(f, "%s\n", shadowLine);
    fwrite(body, 1, bytesRead, f);
    fclose(f);
  }
  free(body);
}

void covBackupCorruptRegionCount(uint16_t which) {
  // Regression: a memory region count read from backup.cfg is checked before it is trusted. restoreCalc() multiplies the count by sizeof(freeMemoryRegion_t) to
  // get the byte count the hexDump reader fills freeMemoryRegions or allocatedMemoryRegions with, and freeList.c then walks the same table that many entries
  // deep. Neither table can pass its ceiling while the calculator runs, so a count outside 0..ceiling can only come from a corrupt file, and restoring it puts
  // the writes and the walks past the end of a fixed-size table.
  //
  // Save a genuine backup, shadow one count line with an out-of-range value (which: 0 free regions, 1 allocated regions), and restore. The case reports 1 only
  // if both counts are inside their tables afterwards, which they are when the loader refuses the file and leaves the reset calculator alone; without the check
  // the file's count is live and the case reports 0.
  //
  // restoreCalc() bails when the sample programs are loaded, so clear that flag first, as covBackupRoundtrip does.
  loadTestPrograms = false;
  saveCalc();
  covShadowBackupLine(which == 0 ? "numberOfFreeMemoryRegions:int32:100000" : "numberOfAllocatedMemoryRegions:int32:100000");
  restoreCalc();

  // Read the invariant off the globals before anything allocates: on a build without the check the tables are the file's, and the next allocation walks past them.
  const bool_t regionCountsAreInsideTheirTables = (numberOfFreeMemoryRegions      >= 0 && numberOfFreeMemoryRegions      <= MAX_FREE_REGIONS     ) &&
                                                  (numberOfAllocatedMemoryRegions >= 0 && numberOfAllocatedMemoryRegions <= MAX_ALLOCATED_REGIONS);

  fnReset(CONFIRMED); // back onto a region table the allocator owns before a register is allocated for the result

  longInteger_t li;
  longIntegerInit(li);
  uInt32ToLongInteger(regionCountsAreInsideTheirTables ? 1u : 0u, li);
  convertLongIntegerToLongIntegerRegister(li, REGISTER_X);
  longIntegerFree(li);
}

void covBackupCorruptTamFunction(uint16_t which) {
  // tam.function, the item of a pending entry such as STO __, is an index into indexOfItems[]. Save a genuine backup, shadow its line with LAST_ITEM (0), 30000 (1) or
  // -1 (2), all outside the table, or with LAST_ITEM - 1 (3), the last item, and restore. X is 1 when a number outside the table comes back as ITM_NULL and the last item
  // comes back unchanged. restoreCalc() returns at once when the sample programs are loaded, so that flag is cleared first.
  const int16_t item[] = {LAST_ITEM, 30000, -1, LAST_ITEM - 1};
  char shadowLine[40];
  bool_t correct;

  loadTestPrograms = false;
  saveCalc();
  sprintf(shadowLine, "tam.function:int16:%d", item[which]);
  covShadowBackupLine(shadowLine);
  restoreCalc();
  correct = (tam.function == (which == 3 ? LAST_ITEM - 1 : ITM_NULL));
  tam.function = ITM_NULL;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

/**
 * Round-trip a complex Real34 value through the human-readable register data
 * file and report whether both special-value and signed-zero components were
 * restored exactly.
 */
void covDataDecimalRoundtrip(uint16_t unusedButMandatoryParameter) {
  reallocateRegister(REGISTER_X, dtComplex34, 0, amNone);
  stringToReal34("Infinity", REGISTER_REAL34_DATA(REGISTER_X));
  stringToReal34("-0", REGISTER_IMAG34_DATA(REGISTER_X));

  fnSaveStackRegisters(0);
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(7, REGISTER_REAL34_DATA(REGISTER_X));
  fnLoadRegisters(0);

  const bool_t restoredExactly = getRegisterDataType(REGISTER_X) == dtComplex34 &&
                                 real34IsInfinite(REGISTER_REAL34_DATA(REGISTER_X)) &&
                                 real34IsPositive(REGISTER_REAL34_DATA(REGISTER_X)) &&
                                 real34IsZero(REGISTER_IMAG34_DATA(REGISTER_X)) &&
                                 real34IsNegative(REGISTER_IMAG34_DATA(REGISTER_X));
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(restoredExactly ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covDataShortIntSign(uint16_t unusedButMandatoryParameter) {
  // A short integer of a hand-written data file, with and without its sign. An export writes the sign, and a value without it, 255#10, 0xff#16 or the old form
  // 0xff 16, must load whole, not without its first character. X is 1 when R00 to R04 are 255 in base 10, then 255, -255, 255 and 255 in base 16.
  static const char * const value[] = {"255#10", "0xff#16", "-0xff#16", "+0xff#16", "0xff 16"};
  static const uint64_t expected[] = {255, 255, (uint64_t)-255, 255, 255};       // -255 in 2's complement, word size 64
  bool_t correct = true;
  FILE *f = fopen("c47regsTest.txt", "wb");

  if(f == NULL) {
    printf("\nCannot open c47regsTest.txt for writing\n");
    abortTest();
    return;
  }
  fprintf(f, "DATA_FILE_REVISION\n0\nGLOBAL_REGISTERS\n%u\n", (unsigned)nbrOfElements(value));
  for(uint16_t i = 0; i < nbrOfElements(value); i++) {
    fprintf(f, "R%03u\nShoI\n%s\n", (unsigned)i, value[i]);
    reallocateRegister(i, dtReal34, 0, amNone);                                     // a skipped entry leaves the real
    int32ToReal34(7, REGISTER_REAL34_DATA(i));
  }
  fclose(f);
  fnLoadRegisters(NOPARAM);

  for(uint16_t i = 0; i < nbrOfElements(value); i++) {
    correct = correct && getRegisterDataType(i) == dtShortInteger && *(REGISTER_SHORT_INTEGER_DATA(i)) == expected[i] && getRegisterShortIntegerBase(i) == (i == 0 ? 10u : 16u);
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

static void covStoTvm(int32_t value, uint16_t reg) {
  // Store an integer into a register through the calculator's own STO, which types the destination correctly. Seeds the reserved TVM registers and clobbers global
  // registers with a sentinel.
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(value, REGISTER_REAL34_DATA(REGISTER_X));
  reallyRunFunction(ITM_STO, reg);
}

static void covClobberRegs(void) {
  // Overwrite the seeded global registers R00..R08 with a sentinel so a following load must restore them from file for the round-trip assertion to mean anything (a
  // no-op load would leave the sentinel and fail the test). The sentinel is a real, so it also destroys the datatype of the mixed-type registers (R03 complex,
  // R04 string, R05 short integer, R06 time and R07 date) - the load must restore both the value and its type. R08 supplies the NaN case.
  for(uint16_t r = 0; r < 9; ++r) {
    covStoTvm(-99999, r);
  }
}

/**
 * Compare one exact Real34 midpoint operation with the selected neighbour.
 */
static bool_t covMidpointRoundsTo(const char *expectedText) {
  real34_t one, halfUlp, expected, result;

  stringToReal34("1", &one);
  stringToReal34("5e-34", &halfUlp);
  stringToReal34(expectedText, &expected);
  real34Add(&one, &halfUlp, &result);
  return real34CompareEqual(&result, &expected);
}

/**
 * Verify that the public rounding setter and configuration reset update both
 * the mode index and the Real34 context.
 */
void covConfigRounding(uint16_t which) {
  bool_t correct;

  if(which == 0) {
    static const bool_t roundsUp[] = { false, true, false, true, false, true, false };
    correct = true;
    for(uint16_t rm = 0; rm < nbrOfElements(roundsUp); ++rm) {
      fnSetRoundingMode(rm);
      const char *expected = roundsUp[rm] ? "1.000000000000000000000000000000001" : "1";
      correct = correct && roundingMode == rm && covMidpointRoundsTo(expected);
    }
  }
  else {
    fnRoundingMode(RM_HALF_UP);
    resetOtherConfigurationStuff(true);
    correct = roundingMode == RM_HALF_EVEN && covMidpointRoundsTo("1");
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covStateRoundtrip(uint16_t unusedButMandatoryParameter) {
  // Save the whole calculator state and load it straight back, driving both the serialize half (doSave) and the deserialize half (doLoad,
  // restoreOneSection) of saveRestoreCalcState.c. In the host build the DMCP power_check_screen() guard is compiled out, so doSave runs.
  // Loading rewrites the state from file, so this must run late in the list; the round-trip is lossless, so seeded registers survive it.
  //
  // Two save flavours and several load modes are exercised: the full state file (stateSave/stateLoad, c47state.bin) plus a manual save (manualSave,
  // c47.sav) read back one section at a time, covering the loadMode dispatch in restoreOneSection (registers, named variables, statistical sums, system state).
  //
  // The seeded registers R00..R08 are clobbered with a sentinel after each save and before the matching load, so the corpus assertion that they come back is proof that
  // the load actually reads and restores the file - a no-op load would leave the sentinel and fail the test, rather than passing on state that was simply never
  // changed.
  fnSave(SM_STATE_SAVE);
  fnRoundingMode(RM_HALF_EVEN);                                 // the load must recover the saved context selection as well as its index
  covClobberRegs();
  fnLoad(LM_STATE_LOAD);
  fnSave(SM_MANUAL_SAVE);
  covClobberRegs();
  fnLoad(LM_REGISTERS);
  fnLoad(LM_NAMED_VARIABLES);
  fnLoad(LM_SUMS);
  fnLoad(LM_SYSTEM_STATE);
  const bool_t roundingRestored = roundingMode == RM_HALF_UP && covMidpointRoundsTo("1.000000000000000000000000000000001");
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(roundingRestored ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covDataLongIntSign(uint16_t unusedButMandatoryParameter) {
  // A long integer of a hand-written data file, with and without its sign, and values that are not a long integer. +123, -123 and 123 must load as 123, -123 and
  // 123. +-123, 12.5 and + must be refused with ERROR_INVALID_INTEGER_INPUT, their register keeping its value, and the entry after each must load. X is 1 when R00
  // to R05 are as expected.
  static const char * const value[] = {"+-123", "+123", "12.5", "-123", "+", "123"};
  static const int32_t expected[] = {0, 123, 0, -123, 0, 123};                     // 0 where the value is refused
  bool_t correct;
  FILE *f = fopen("c47regsTest.txt", "wb");

  if(f == NULL) {
    printf("\nCannot open c47regsTest.txt for writing\n");
    abortTest();
    return;
  }
  fprintf(f, "DATA_FILE_REVISION\n0\nGLOBAL_REGISTERS\n%u\n", (unsigned)nbrOfElements(value));
  for(uint16_t i = 0; i < nbrOfElements(value); i++) {
    fprintf(f, "R%03u\nLonI\n%s\n", (unsigned)i, value[i]);
    reallocateRegister(i, dtReal34, 0, amNone);                                     // a refused entry leaves the real
    int32ToReal34(7, REGISTER_REAL34_DATA(i));
  }
  fclose(f);
  lastErrorCode = ERROR_NONE;
  fnLoadRegisters(NOPARAM);

  correct = (lastErrorCode == ERROR_INVALID_INTEGER_INPUT);
  for(uint16_t i = 0; i < nbrOfElements(value); i++) {
    if(expected[i] == 0) {
      real34_t seven;

      int32ToReal34(7, &seven);
      correct = correct && getRegisterDataType(i) == dtReal34 && real34CompareEqual(REGISTER_REAL34_DATA(i), &seven);
    }
    else if(getRegisterDataType(i) == dtLongInteger) {
      longInteger_t lgInt;

      convertLongIntegerRegisterToLongInteger(i, lgInt);
      correct = correct && longIntegerCompareInt(lgInt, expected[i]) == 0;
      longIntegerFree(lgInt);
    }
    else {
      correct = false;
    }
  }
  lastErrorCode = ERROR_NONE;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

static bool_t covRegisterIsInt(calcRegister_t regist, int32_t expected) {
  real34_t value;

  int32ToReal34(expected, &value);
  return getRegisterDataType(regist) == dtReal34 && real34CompareEqual(REGISTER_REAL34_DATA(regist), &value);
}

static void covSentinelRegisters(uint16_t count) {
  for(uint16_t r = 0; r < count; r++) {
    reallocateRegister(r, dtReal34, 0, amNone);
    int32ToReal34(7, REGISTER_REAL34_DATA(r));
  }
}

void covDataMatrixDimension(uint16_t unusedButMandatoryParameter) {
  // A matrix of a hand-written data file with a dimension outside 1 to 4095, the range of the 12-bit matrixRows and matrixColumns: 4096 x 1, 1 x 4096 and a
  // complex 4096 x 1, each with its 4096 elements, 0 x 5, 20000 x 20000, which is past the block count, a complex 0 x 3, 65537 x 1, whose low 16 bits are 1,
  // and 5 x 0. Each must be refused with ERROR_OUT_OF_RANGE, its register keeping its value, and the entry after each must load, as must the 2 x 2 matrix after
  // them. X is 1 when R00 to R17 are as expected.
  bool_t correct;
  FILE *f = fopen("c47regsTest.txt", "wb");

  if(f == NULL) {
    printf("\nCannot open c47regsTest.txt for writing\n");
    abortTest();
    return;
  }
  fprintf(f, "DATA_FILE_REVISION\n0\nGLOBAL_REGISTERS\n18\n");
  fprintf(f, "R000\nRema\n4096 1\n");
  for(uint16_t i = 0; i < 4096; i++) {
    fprintf(f, "0\n");
  }
  fprintf(f, "R001\nReal\n11\nR002\nRema\n1 4096\n");
  for(uint16_t i = 0; i < 4096; i++) {
    fprintf(f, "0\n");
  }
  fprintf(f, "R003\nReal\n13\nR004\nRema\n0 5\nR005\nReal\n15\nR006\nRema\n20000 20000\nR007\nReal\n17\nR008\nCxma\n4096 1\n");
  for(uint16_t i = 0; i < 4096; i++) {
    fprintf(f, "(0+i0)\n");
  }
  fprintf(f, "R009\nReal\n19\nR010\nCxma\n0 3\nR011\nReal\n21\nR012\nRema\n65537 1\nR013\nReal\n23\n");
  fprintf(f, "R014\nRema\n5 0\nR015\nReal\n25\nR016\nRema\n2 2\n1 2\n3 4\nR017\nReal\n27\n");
  fclose(f);
  covSentinelRegisters(18);
  lastErrorCode = ERROR_NONE;
  fnLoadRegisters(NOPARAM);

  correct = (lastErrorCode == ERROR_OUT_OF_RANGE);
  for(calcRegister_t r = 0; r < 16; r += 2) {
    correct = correct && covRegisterIsInt(r, 7) && covRegisterIsInt(r + 1, 11 + r);
  }
  correct = correct && covRegisterIsInt(17, 27) && getRegisterDataType(16) == dtReal34Matrix && REGISTER_MATRIX_HEADER(16)->matrixRows == 2
            && REGISTER_MATRIX_HEADER(16)->matrixColumns == 2;
  for(uint16_t i = 0; correct && i < 4; i++) {
    real34_t value;

    int32ToReal34(i + 1, &value);
    correct = real34CompareEqual(REGISTER_REAL34_MATRIX_ELEMENTS(16) + i, &value);
  }
  lastErrorCode = ERROR_NONE;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covStateMatrixDimension(uint16_t unusedButMandatoryParameter) {
  // A matrix of a state file with a dimension outside 1 to 4095: a manual save with R00 a 2 x 2 matrix and R01 13, its R00 edited to 4096 x 1 with 4096 elements,
  // one to a line. Loading the registers must refuse R00 with ERROR_OUT_OF_RANGE, R00 keeping its value, and must load R01. X is 1 when both are as expected.
  static const char saved[] = "R000\nRema\n2 2\n0\n0\n0\n0\n";
  bool_t correct = false;
  char *text = NULL, *at;
  long size;
  FILE *f;

  initMatrixRegister(0, 2, 2, false);
  reallocateRegister(1, dtReal34, 0, amNone);
  int32ToReal34(13, REGISTER_REAL34_DATA(1));
  fnSave(SM_MANUAL_SAVE);
  if((f = fopen("c47Test.sav", "rb")) != NULL) {
    fseek(f, 0, SEEK_END);
    size = ftell(f);
    rewind(f);
    if(size > 0 && (text = malloc(size + 1)) != NULL && fread(text, 1, size, f) == (size_t)size) {
      text[size] = 0;
    }
    fclose(f);
  }
  if(text == NULL || (at = strstr(text, saved)) == NULL || (f = fopen("c47Test.sav", "wb")) == NULL) {
    printf("\nCannot edit R000 of c47Test.sav\n");
    free(text);
    abortTest();
    return;
  }
  fwrite(text, 1, at - text, f);
  fprintf(f, "R000\nRema\n4096 1\n");
  for(uint16_t i = 0; i < 4096; i++) {
    fprintf(f, "0\n");
  }
  fputs(at + strlen(saved), f);
  fclose(f);
  free(text);

  covSentinelRegisters(2);
  lastErrorCode = ERROR_NONE;
  fnLoad(LM_REGISTERS);
  correct = (lastErrorCode == ERROR_OUT_OF_RANGE) && covRegisterIsInt(0, 7) && covRegisterIsInt(1, 13);
  lastErrorCode = ERROR_NONE;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covShortIntWordSizeRestore(uint16_t unusedButMandatoryParameter) {
  // Regression for the short-integer masks after a state restore. The state file
  // records shortIntegerWordSize but neither shortIntegerMask nor the sign bit,
  // and doLoad restores the word size by plain assignment. If the mask is not
  // rederived from the loaded word size, it keeps its pre-load value (-1 when a
  // file saved at a narrow word size is loaded into the 64-bit default), and
  // every later short-integer operation masks against the wrong width.
  //
  // Save an 8-bit state, move the live word size to 64 so shortIntegerMask
  // becomes -1, reload the 8-bit state, then store 300 as a short integer. The
  // store masks with shortIntegerMask: with a correct 8-bit mask that is
  // 300 & 0xff = 44; with the stale -1 mask it stays 300. The corpus asserts 44,
  // so the case fails unless the loader rederives the mask.
  fnSetWordSize(8);
  convertUInt64ToShortIntegerRegister(0, 200u, 10u, REGISTER_X); // a valid 8-bit seed to serialize
  fnSave(SM_STATE_SAVE);
  fnSetWordSize(64);                                             // shortIntegerMask := -1
  fnLoad(LM_STATE_LOAD);                                         // restores word size 8; the fix rederives the mask
  convertUInt64ToShortIntegerRegister(0, 300u, 10u, REGISTER_X); // masks with shortIntegerMask -> 44 or 300
}

void covRestoreItemNumbers(uint16_t which) {
  // A state file (0) or a config register (1) supplies the items of the user keyboard, the Norm key and the grouping items, and a state file also the items of the key
  // menus and of a user menu. Each is an index into indexOfItems[]: a number outside the table comes back as ITM_NULL, the radix mark as another item, and a number
  // inside it unchanged.
  static calcKey_t keys[37];
  static userMenuItem_t menu[18], alpha[18];
  const int16_t bad[] = {LAST_ITEM, 30000, -LAST_ITEM, -30000, INT16_MIN};
  const int16_t good = -(int16_t)(LAST_ITEM - 1);
  const int16_t norm = Norm_Key_00.func;
  const uint16_t left = gapItemLeft, right = gapItemRight, radix = gapItemRadix;
  const uint16_t user = numberOfUserMenus;
  bool_t correct = true;

  createMenu("COVITM");
  xcopy(keys, kbd_usr, sizeof(keys));
  xcopy(menu, userMenuItems, sizeof(menu));
  xcopy(alpha, userAlphaItems, sizeof(alpha));
  for(uint16_t i = 0; i < nbrOfElements(bad); i++) {
    kbd_usr[0].primary        = bad[i];
    kbd_usr[1].primaryTam     = bad[i];
    kbd_usr[2].primary        = good;
    kbd_usr[2].primaryTam     = keys[2].primaryTam;
    Norm_Key_00.func          = bad[i];
    gapItemLeft = gapItemRight = gapItemRadix = (uint16_t)bad[i];
    if(which == 0) {
      userMenuItems[3].item   = bad[i];
      userMenuItems[4].item   = good;
      userAlphaItems[5].item  = bad[i];
      userMenus[user].menuItem[6].item = bad[i];
      userMenus[user].menuItem[7].item = good;
      fnSave(SM_STATE_SAVE);
      fnLoad(LM_STATE_LOAD);
      correct = correct && userMenuItems[3].item == ITM_NULL && userMenuItems[4].item == good && userAlphaItems[5].item == ITM_NULL;
      correct = correct && userMenus[user].menuItem[6].item == ITM_NULL && userMenus[user].menuItem[7].item == good;
    }
    else {
      fnStoreConfig(0);
      xcopy(kbd_usr, keys, sizeof(keys));
      fnRecallConfig(0);
    }
    correct = correct && kbd_usr[0].primary == ITM_NULL && kbd_usr[1].primaryTam == ITM_NULL && kbd_usr[2].primary == good;
    correct = correct && Norm_Key_00.func == ITM_NULL;
    correct = correct && gapItemLeft == ITM_NULL && gapItemRight == ITM_NULL && gapItemRadix < LAST_ITEM && gapItemRadix != ITM_NULL;
  }
  fnDeleteMenu(user);
  xcopy(kbd_usr, keys, sizeof(keys));
  xcopy(userMenuItems, menu, sizeof(menu));
  xcopy(userAlphaItems, alpha, sizeof(alpha));
  Norm_Key_00.func = norm;
  gapItemLeft = left;
  gapItemRight = right;
  gapItemRadix = radix;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covLoadRamFull(uint16_t which) {
  // Load a state file while the pool has no room for the entry of R00, a 30x30 matrix over a 1x1 matrix (0), a string over a real (1) or a long integer over a real (2).
  // R00 must keep its value, and R01, the next entry in the file, must come back: that shows the file position is kept. X is 1 when both are true, RAM full is reported
  // and the load confirmation is not displayed.
  const size_t room = (which == 0 ? 5000 : 150);
  void *pool[8];
  size_t poolBlocks[8];
  int32_t poolAreas = 0;
  bool_t correct;
  real34_t expected;

  if(which == 0) {
    initMatrixRegister(0, 30, 30, false);
  }
  else if(which == 1) {
    reallocateRegister(0, dtString, TO_BLOCKS(1000), amNone);
    memset(REGISTER_STRING_DATA(0), 'a', 999);
    REGISTER_STRING_DATA(0)[999] = 0;
  }
  else {
    longInteger_t lgInt;

    memset(tmpString, '7', 1000);
    tmpString[1000] = 0;
    longIntegerInit(lgInt);
    stringToLongInteger(tmpString, 10, lgInt);
    convertLongIntegerToLongIntegerRegister(lgInt, 0);
    longIntegerFree(lgInt);
  }
  reallocateRegister(1, dtReal34, 0, amNone);
  int32ToReal34(7, REGISTER_REAL34_DATA(1));
  findOrAllocateNamedVariable("RAMFUL");
  fnSave(SM_STATE_SAVE);
  fnDeleteVariable(findNamedVariable("RAMFUL"));                // restoring a variable that does not exist clears lastErrorCode

  if(which == 0) {
    initMatrixRegister(0, 1, 1, false);
    int32ToReal34(5, REGISTER_REAL34_MATRIX_ELEMENTS(0));
  }
  else {
    reallocateRegister(0, dtReal34, 0, amNone);
    int32ToReal34(5, REGISTER_REAL34_DATA(0));
  }
  int32ToReal34(8, REGISTER_REAL34_DATA(1));

  while(poolAreas < 8 && TO_BLOCKS(getFreeRamMemory()) > room) {
    size_t largest = 0;

    for(int32_t i = 0; i < numberOfFreeMemoryRegions; ++i) {
      largest = max(largest, (size_t)freeMemoryRegions[i].sizeInBlocks);
    }
    poolBlocks[poolAreas] = min(largest, TO_BLOCKS(getFreeRamMemory()) - room);
    pool[poolAreas] = allocC47Blocks(poolBlocks[poolAreas]);
    poolAreas++;
  }

  fnLoad(LM_STATE_LOAD);

  int32ToReal34(5, &expected);
  if(which == 0) {
    correct = getRegisterDataType(0) == dtReal34Matrix && REGISTER_MATRIX_HEADER(0)->matrixRows == 1 && REGISTER_MATRIX_HEADER(0)->matrixColumns == 1
              && real34CompareEqual(REGISTER_REAL34_MATRIX_ELEMENTS(0), &expected);
  }
  else {
    correct = getRegisterDataType(0) == dtReal34 && real34CompareEqual(REGISTER_REAL34_DATA(0), &expected);
  }
  int32ToReal34(7, &expected);
  correct = correct && lastErrorCode == ERROR_RAM_FULL && temporaryInformation == TI_NO_INFO
            && getRegisterDataType(1) == dtReal34 && real34CompareEqual(REGISTER_REAL34_DATA(1), &expected);
  lastErrorCode = ERROR_NONE;

  while(poolAreas > 0) {
    poolAreas--;
    freeC47Blocks(pool[poolAreas], poolBlocks[poolAreas]);
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covLoadLocalsAfterRefusal(uint16_t which) {
  // Load R00, a long integer of more digits than a file takes, then R.00, from a data file (0), from a state file by LOADR (1) and by LOADST (2): R00 must keep its
  // value and R.00 must come back. A data file of 100 local registers, more than LocR allocates (3), must leave R.00 as it was. The state file begins with the four
  // header lines of one the calculator writes. X is 1 when all of it is true.
  static const char * const path[] = {"c47regsTest.txt", "c47Test.sav", "c47stateTest.bin", "c47regsTest.txt"};
  char header[4][32] = {"DATA_FILE_REVISION\n", "0\n", "", ""};
  bool_t correct;
  real34_t expected;
  FILE *f;

  if(which == 1 || which == 2) {
    fnSave(which == 1 ? SM_MANUAL_SAVE : SM_STATE_SAVE);
    f = fopen(path[which], "rb");
    for(uint16_t i = 0; f != NULL && i < 4; i++) {
      if(fgets(header[i], sizeof(header[i]), f) == NULL) {
        header[i][0] = 0;
      }
    }
    if(f != NULL) {
      fclose(f);
    }
  }
  f = fopen(path[which], "wb");
  if(f == NULL) {
    printf("\nCannot open %s for writing\n", path[which]);
    abortTest();
    return;
  }
  fprintf(f, "%s%s%s%sGLOBAL_REGISTERS\n1\nR000\nLonI\n", header[0], header[1], header[2], header[3]);
  for(uint16_t i = 0; i < MAX_LONG_INTEGER_DIGITS + 99; i++) {
    fputc('7', f);
  }
  fprintf(f, "\nLOCAL_REGISTERS\n%u\nR.00\nReal\n3\n", which == 3 ? 100u : 1u);
  fclose(f);

  reallocateRegister(0, dtReal34, 0, amNone);
  int32ToReal34(7, REGISTER_REAL34_DATA(0));
  allocateLocalRegisters(1);
  reallocateRegister(FIRST_LOCAL_REGISTER, dtReal34, 0, amNone);
  int32ToReal34(8, REGISTER_REAL34_DATA(FIRST_LOCAL_REGISTER));
  lastErrorCode = ERROR_NONE;
  if(which == 0 || which == 3) {
    fnLoadRegisters(NOPARAM);
  }
  else {
    fnLoad(which == 1 ? LM_REGISTERS : LM_STATE_LOAD);
  }

  int32ToReal34(7, &expected);
  correct = getRegisterDataType(0) == dtReal34 && real34CompareEqual(REGISTER_REAL34_DATA(0), &expected) && currentNumberOfLocalRegisters == 1;
  int32ToReal34(which == 3 ? 8 : 3, &expected);
  correct = correct && getRegisterDataType(FIRST_LOCAL_REGISTER) == dtReal34 && real34CompareEqual(REGISTER_REAL34_DATA(FIRST_LOCAL_REGISTER), &expected);
  allocateLocalRegisters(0);
  lastErrorCode = ERROR_NONE;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covEqCalc(uint16_t formulaIndex) {
  // Evaluate one of a table of formulas through the equation engine, selected by FARG. fnEqCalc() runs parseEquation() in EQUATION_PARSER_XEQ mode over the current
  // formula, driving the tokeniser, the operator-precedence parser, and the function dispatch in equation.c; the result lands in X.
  // A single formula slot is created and reused, so no formula accumulates in the pool.
  static const char * const covFormulae[] = {
    "2+3",                    // 0  addition
    "1+2" STD_CROSS "3",      // 1  precedence: x binds tighter than +
    "(1+2)" STD_CROSS "3",    // 2  parentheses override precedence
    "2^10",                   // 3  power
    "10-2-3",                 // 4  left-associative subtraction
    "2" STD_CROSS "(3+4)^2",  // 5  nested parentheses and power
    "100-2" STD_CROSS "3^2",  // 6  precedence across x and ^
    "COS(0)",                 // 7  function call -> 1
    "SIN(0)",                 // 8  function call -> 0
    "-5+3",                   // 9  unary minus
    "COS(SIN(0))",            // 10 nested function calls
    "TAN(0)",                 // 11 another function
    "LN(1)",                  // 12 natural log
    "((2+3)^2-1)",            // 13 deeper nesting
    "2^3^2",                  // 14 power associativity
    "A+2",                    // 15 named variable A (= X in)
    "A^2",                    // 16 named variable in a power
    "A" STD_CROSS "A+1",      // 17 variable used twice
    "2+3=5",                  // 18 equation that holds (residual 0)
    "3+4=10",                 // 19 equation residual (RHS-LHS = 10-7 = 3)
    "A+2",                    // 20 complex variable with a NaN imaginary component
    "ABS(A)",                 // 21 monadic dispatch retains a complex NaN input
    "A=2",                    // 22 equality retains a complex NaN left side
    "1=",                     // 23 equality requires a right operand
    "1 2",                    // 24 adjacent values cannot leave two numeric results
    "1E34+1-1E34",            // 25 every formula operation has Real34 result semantics
    "3!" STD_CROSS "2",       // 26 factorial as the first operator
    "3!+2",                   // 27 an operator after a factorial
    "3!!",                    // 28 a factorial of a factorial, 6! = 720
    "2^3!-4",                 // 29 a factorial binds tighter than ^, 64 - 4
    "MOD(10-3:4)",            // 30 an expression as the first argument, 7 mod 4
    "MOD((2+5):2^2)",         // 31 a parenthesis as the first argument
    "MOD(7:-4)",              // 32 a minus sign in the second argument, the sign of the divisor
    "MAX(1:2)+MIN(3:4)",      // 33 maximum and minimum, 2 + 3
    "A^2 ",                   // 34 a space at the end
    "2" STD_CROSS "MOD(MOD(9:5)+3:4)",// 35 one function in the argument of another, 2 (7 mod 4)
  };
  const uint16_t n = sizeof(covFormulae) / sizeof(covFormulae[0]);
  if(formulaIndex >= n) {
    return;
  }
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  // Store the corpus input (X) into the named variable A so a formula can reference it; this exercises the variable-resolution path in the parser.
  reallyRunFunction(ITM_STO, findOrAllocateNamedVariable("A"));
  setEquation(currentFormula, covFormulae[formulaIndex]);
  fnEqCalc(NOPARAM);
}

void covEqCheck(uint16_t which) {
  // Check one of a table of formulas with parseEquation() in EQUATION_PARSER_CHECK mode, as the equation editor does on ENTER. No function runs and no variable
  // is recalled: QQ is never defined, LN of the zero the check pushes for QQ is not computed, X is unchanged and lastErrorCode reports the syntax error.
  //   0  LN(QQ)       a monadic function, valid
  //   1  atan2(1:QQ)  a dyadic function, valid
  //   2  QQ+          a trailing operator with no operand, ERROR_SYNTAX_ERROR_IN_EQUATION
  static const char * const checkFormulae[] = {"LN(QQ)", "atan2(1:QQ)", "QQ+"};
  if(which >= sizeof(checkFormulae) / sizeof(checkFormulae[0])) {
    return;
  }
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  setEquation(currentFormula, checkFormulae[which]);
  parseEquation(currentFormula, EQUATION_PARSER_CHECK, tmpString, tmpString + AIM_BUFFER_LENGTH);
}

void covVecToEqnRoundTrip(uint16_t unusedButMandatoryParameter) {
  // Full loop for V->EQ: the coefficient vector in X becomes polynomial text (fnVecToEqn), the text is posted into the formula store by the true programmed
  // X.SWAP branch (an editor buffer only exists interactively, so programRunStop is forced to PGM_RUNNING around the call), and fnEqCalc evaluates the stored
  // formula at the eval point from Y, bound to the named variable x. Proves the rendered text re-parses through the equation engine, E notation included.
  const uint8_t savedRunStop = programRunStop;
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  fnVecToEqn(NOPARAM);                                           // X: vector -> polynomial text, L: the vector
  if(lastErrorCode != ERROR_NONE) {
    return;
  }
  programRunStop = PGM_RUNNING;
  fnXSWAP(0);                                                    // the programmed swap: the text goes into the store, the previous formula text lands in X
  programRunStop = savedRunStop;
  fnDrop(NOPARAM);                                               // drop the swapped-out text: the eval point from Y is in X now
  reallyRunFunction(ITM_STO, findOrAllocateNamedVariable("x"));
  fnEqCalc(NOPARAM);
}

void covDerivEq(uint16_t order) {
  // Differentiate the current formula f(X) at the point in X, through the equation derivative path (fn1stDerivEq / fn2ndDerivEq in differentiate.c,
  // which evaluate the formula via parseEquation each iteration). A formula in the named variable X is set once and reused; the eval point comes from X.
  // order 2 -> second derivative, else first. Result lands in X.
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  setEquation(currentFormula, "X^3");
  currentSolverVariable = findOrAllocateNamedVariable("X");
  reallyRunFunction(ITM_STO, currentSolverVariable);
  if(order == 2) {
    fn2ndDerivEq(NOPARAM);
  }
  else {
    fn1stDerivEq(NOPARAM);
  }
}

void covSolveRoot(uint16_t which) {
  // Find a root of a formula with the numeric root solver (fnSolve -> solver() in solve.c). The two guesses come from Y and X on the stack;
  // the solver evaluates the formula (equation.c) each iteration, leaving the result in X. Using a formula avoids a program fixture,
  // so SOLVER_STATUS_USES_FORMULA is set explicitly. which selects the equation used by the file-driven coverage cases.
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  static const char * const formulae[] = {
    "X^2-4",
    "X^2-4",
    "X^2+1",
    "1E-100*(X^2-2)",
    "X^2-1E-6000",
    "X^2-2E6000",
    "X",
    "(X-2.1)" STD_CROSS "EXP(44" STD_CROSS "(X-1))",
    "X^3",
    "X^3-4" STD_CROSS "X",
    "X^2",
    "LN(X^2)-1",
    "X+",
    "TAN(X)",
    "LN(X)",
    "LN(X)-1",
    STD_SQUARE_ROOT "(X)-2",
    STD_SQUARE_ROOT "(X)+1",
    "0" STD_CROSS "X+5",
    "X-1E200"
  };
  if(which >= sizeof(formulae) / sizeof(formulae[0])) {
    return;
  }
  setEquation(currentFormula, formulae[which]);
  const uint16_t var = findOrAllocateNamedVariable("X");
  currentSolverVariable = var;
  // Reset the solver status to exactly USES_FORMULA: a prior solver-driving test (e.g. the equation derivative) can leave other status bits set that change the
  // solver's convergence, so assign rather than OR.
  currentSolverStatus = SOLVER_STATUS_USES_FORMULA;
  fnSolve(var);
}

void covCpxSolveRoot(uint16_t which) {
  // Find a root of the current formula with the complex solver, fnEqSolvGraph(EQ_CPXSOLVE) -> complexSolver() in solver/graph.c. The guesses come from Y and X, the
  // root lands in X. which selects the formula, and every root is exact:
  //   0  X^2+4  roots +/-2i
  //   1  X^2-4  roots +/-2, reached through the complex solver
  //   2  X^3-1  roots 1, -1/2+/-(sqrt3/2)i
  //   3  X^2+1  roots +/-i
  //   4  X^4+4  roots +/-1+/-i, the only roots with a non-zero real part
  //   5  5      no root, ERROR_NO_ROOT_FOUND
  //   6  X+     a trailing operator with no operand, ERROR_SYNTAX_ERROR_IN_EQUATION
  static const char * const cpxFormulae[] = {"X^2+4", "X^2-4", "X^3-1", "X^2+1", "X^4+4", "5", "X+"};
  if(which >= sizeof(cpxFormulae) / sizeof(cpxFormulae[0])) {
    return;
  }
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  setEquation(currentFormula, cpxFormulae[which]);
  const uint16_t var = findOrAllocateNamedVariable("X");
  currentSolverVariable = var;
  currentSolverStatus = SOLVER_STATUS_USES_FORMULA;
  // complexSolver runs ITM_RAD and sets FLAG_CPXRES. The angular mode is the same after the solve as before, and undo restores the system flags.
  const angularMode_t savedAngularMode = currentAngularMode;
  fnEqSolvGraph(EQ_CPXSOLVE);
  if(currentAngularMode != savedAngularMode) {
    printf("\nThe complex solver changed the angular mode\n");
    abortTest();
  }
}

// Put back the cursor a case states in I and J. fnEditMatrix and fnIndexMatrix both home it to (1,1). Both accessors take the 1-based value the user sees.
static void covRestoreMatrixCursor(int16_t row, int16_t col) {
  setIRegisterAsInt(false, row);
  setJRegisterAsInt(false, col);
}

void covMimRowCol(uint16_t op) {
  // Run one row or column operation of the matrix editor on the matrix in X and leave the result there. Each runs in CM_MIM only and ends in mimEnter(true).
  // Read I and J before opening: ijIsShadowed() is calcMode == CM_MIM || ijShadowActive, so they address the registers here and the editor's shadow afterwards.
  //   0 M.INSR   insert a row at the cursor row      3 M.COL+1  append a column last
  //   1 M.ROW+1  append a row last                   4 M.DELR   delete the cursor row
  //   2 M.INSC   insert a column at the cursor       5 M.DELC   delete the cursor column
  const int16_t row = getIRegisterAsInt(false);
  const int16_t col = getJRegisterAsInt(false);

  fnEditMatrix(NOPARAM);
  if(calcMode != CM_MIM) {
    // Leave a refusal to the case, dropping any index an earlier file left: fnEditMatrix raises and stays out of CM_MIM, and the case asserts the code.
    matrixIndex = INVALID_VARIABLE;
    return;
  }
  covRestoreMatrixCursor(row, col);

  switch(op) {
    case 0:  fnInsRow(NOPARAM); break;
    case 1:  fnAddRow(NOPARAM); break;
    case 2:  fnInsCol(NOPARAM); break;
    case 3:  fnAddCol(NOPARAM); break;
    case 4:  fnDelRow(NOPARAM); break;
    default: fnDelCol(NOPARAM); break;
  }

  // Close the editor the way fnKeyExit does in its CM_MIM branch (src/c47/keyboard.c), so no matrix stays open. mimEnter commits a digit buffer no case types
  // into, and updateMatrixHeightCache is display state.
  mimFinalize();
  calcModeNormal();
}


/**
 * \brief Closes a polar numeric-entry pair from Y and X and returns the rectangular complex value in X.
 *
 * \param[in] returnZeroSigns Returns a two-bit component sign value when nonzero
 */
void covPolarNimClose(uint16_t returnZeroSigns) {
  char magnitudeString[64], thetaString[64];
  real34_t magnitude, theta;

  real34Copy(REGISTER_REAL34_DATA(REGISTER_Y), &magnitude);
  real34Copy(REGISTER_REAL34_DATA(REGISTER_X), &theta);
  real34ToString(&magnitude, magnitudeString);
  real34ToString(&theta, thetaString);

  strcpy(aimBuffer, magnitudeString);
  imaginaryMantissaSignLocation = strlen(aimBuffer);
  if(thetaString[0] == '-') {
    strcat(aimBuffer, "-i");
    strcat(aimBuffer, thetaString + 1);
  }
  else {
    strcat(aimBuffer, "+i");
    strcat(aimBuffer, thetaString);
  }
  nimRealPart = NP_REAL_FLOAT_PART;
  nimNumberPart = NP_COMPLEX_FLOAT_PART;
  temporaryFlagPolar = true;
  reallocateRegister(REGISTER_X, dtComplex34, 0, amNone);
  closeNimWithComplex(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_IMAG34_DATA(REGISTER_X));
  setComplexRegisterPolarMode(REGISTER_X, amNone);
  if(returnZeroSigns != 0) {
    const uint32_t signs = (real34IsNegative(REGISTER_REAL34_DATA(REGISTER_X)) ? 2 : 0) + (real34IsNegative(REGISTER_IMAG34_DATA(REGISTER_X)) ? 1 : 0);
    reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    uInt32ToReal34(signs, REGISTER_REAL34_DATA(REGISTER_X));
  }
}


void covIndexedElement(uint16_t op) {
  // Run one operation on the INDEXed matrix, the element value going to and coming from X. None of them indexes a matrix, so index R00 with fnIndexMatrix - the
  // handler behind INDEX - and put back the cursor it homes to (1,1).
  //   0 STOEL   store X at the cursor            4 M.GETM    recall the submatrix, Y rows by X columns    8 I-
  //   1 RCLEL   recall the cursor cell to X      5 M.PUTM    write the matrix in X in at the cursor       9 J+
  //   2 STOSEQ  store X, then step J             6 M.FIND  search X and move the cursor onto a hit     10 J-
  //   3 RCLSEQ  recall to X, then step J         7 I+
  const int16_t row = getIRegisterAsInt(false);
  const int16_t col = getJRegisterAsInt(false);

  fnIndexMatrix(FIRST_GLOBAL_REGISTER); // R00
  if(matrixIndex != FIRST_GLOBAL_REGISTER) {
    // Leave a refusal to the case, dropping the index it left in place: fnIndexMatrix raises and the case asserts the code.
    matrixIndex = INVALID_VARIABLE;
    return;
  }
  covRestoreMatrixCursor(row, col);

  switch(op) {
    case 0:  fnStoreElement(NOPARAM);     break;
    case 1:  fnRecallElement(NOPARAM);    break;
    case 2:  fnStoreElementPlus(NOPARAM); break;
    case 3:  fnRecallElementPlus(NOPARAM); break;
    case 4:  fnGetMatrix(NOPARAM);        break;
    case 5:  fnPutMatrix(NOPARAM);        break;
    case 6:  fnMatrixFind(NOPARAM);       break;
    case 7:  fnIncDecI(INC_FLAG);         break;
    case 8:  fnIncDecI(DEC_FLAG);         break;
    case 9:  fnIncDecJ(INC_FLAG);         break;
    default: fnIncDecJ(DEC_FLAG);         break;
  }

  // Drop the index: it outlives the function that set it, and the corpus carries it into the next file.
  matrixIndex = INVALID_VARIABLE;
}

void covEqSolveDispatch(uint16_t which) {
  // Drive the solve arms of fnEqSolvGraph (solver/graph.c) that EQ_CPXSOLVE does not reach. which selects the arm and the formula, and every root is exact:
  //   0  EQ_REALSOLVE     X^2-4, roots +/-2       guesses off the stack
  //   1  EQ_CPXSOLVE_LU   X^4+4, roots +/-1+/-i   guesses from LEST/UEST
  //   2  EQ_REALSOLVE_LU  X^2-4, roots +/-2       guesses from LEST/UEST
  //   3  EQ_REALSOLVE     5, no root              ERROR_FUNCTION_VALUES_LOOK_CONSTANT
  // The _LU arms read RESERVED_VARIABLE_LEST/UEST and ignore the stack, so the stack pair and the estimate pair reach different roots: -5 and -1 on the stack reach
  // -2 and -1-i, 1 and 5 in the estimates reach +2 and 1+i. A build reading the stack returns the wrong root.
  const bool_t isLu = (which == 1 || which == 2);
  if(which > 3) {
    return;
  }
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  setEquation(currentFormula, which == 1 ? "X^4+4" : (which == 3 ? "5" : "X^2-4"));
  const uint16_t var = findOrAllocateNamedVariable("X");
  currentSolverVariable = var;
  currentSolverStatus = SOLVER_STATUS_USES_FORMULA;

  if(isLu) {
    // Seed the estimates as the non-LU arm does at solver/graph.c:2802.
    real_t lower, upper;
    int32ToReal(1, &lower);
    int32ToReal(5, &upper);
    reallocateRegister(RESERVED_VARIABLE_LEST, dtReal34, 0, amNone);
    reallocateRegister(RESERVED_VARIABLE_UEST, dtReal34, 0, amNone);
    realToReal34(&lower, REGISTER_REAL34_DATA(RESERVED_VARIABLE_LEST));
    realToReal34(&upper, REGISTER_REAL34_DATA(RESERVED_VARIABLE_UEST));
  }

  const angularMode_t savedAngularMode = currentAngularMode;
  fnEqSolvGraph(which == 1 ? EQ_CPXSOLVE_LU : (which == 2 ? EQ_REALSOLVE_LU : EQ_REALSOLVE));
  currentAngularMode = savedAngularMode;
}

void covDerivErr(uint16_t which) {
  // Drive the error/dispatch branches of the program-based derivative entry (derivativeVariable in differentiate.c), which the formula path covDerivEq does not reach.
  // which=0: a stack register whose letter names no program label -> ERROR_LABEL_NOT_FOUND; otherwise an out-of-range parameter -> ERROR_OUT_OF_RANGE.
  if(which == 0) {
    fn1stDerivVar(REGISTER_T);               // letter 'T' names no program label
  }
  else {
    fn1stDerivVar(FIRST_RESERVED_VARIABLE);  // outside [FIRST_LABEL,LAST_LABEL], [X,T] and the named variables
  }
}

void covSolveErr(uint16_t which) {
  // Drive the error/dispatch branches of fnPgmSlv (solve.c), distinct from the formula solver covSolveRoot drives. which=0:
  // a stack register whose letter names no program label -> ERROR_LABEL_NOT_FOUND; otherwise an out-of-range parameter -> ERROR_OUT_OF_RANGE.
  if(which == 0) {
    fnPgmSlv(REGISTER_T);
  }
  else {
    fnPgmSlv(FIRST_NAMED_VARIABLE);
  }
}

static void covWriteAndLoadPgm(const uint8_t *pgm, size_t n) {
  // Write a program in the program-file format (PROGRAM_VERSION 1, one byte per line) and import it through the official loader fnLoadProgram,
  // which appends it safely and registers the global label. The file is the Test-suffixed name the test HAL maps ioPathLoadProgram to (c47programTest.bin),
  // never the real c47program.bin, so the suite cannot clobber a user's saved program.
  FILE *f = fopen("c47programTest.bin", "wb");
  if(f == NULL) {
    printf("\nCannot open c47programTest.bin for writing\n");
    abortTest();
    return;
  }
  fprintf(f, "PROGRAM_FILE_FORMAT\n0\nC47_program_file_version\n1\nPROGRAM\n%u\n", (unsigned)n);
  for(size_t i = 0; i < n; ++i) {
    fprintf(f, "%u\n", pgm[i]);
  }
  fclose(f);
  fnLoadProgram(NOPARAM);
}

void covUtf8Encode(uint16_t unusedButMandatoryParameter) {
  // One code point of each encoded length, the largest of them 0x7FFF. The bytes after the terminator must be unchanged.
  const uint32_t codePoint[] = {0x0041, 0x007F, 0x0080, 0x07FF, 0x0800, 0x7FFF};
  const uint8_t length[] = {1, 1, 2, 2, 3, 3};
  bool_t correct = true;

  for(uint16_t i = 0; i < nbrOfElements(codePoint); i++) {
    uint8_t utf8[8];

    memset(utf8, 0x5A, sizeof(utf8));
    codePointToUtf8(codePoint[i], utf8);
    correct = correct && utf8[length[i] - 1] != 0 && utf8[length[i]] == 0;
    for(uint16_t k = length[i] + 1; k < sizeof(utf8); k++) {
      correct = correct && utf8[k] == 0x5A;
    }
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covKeyLabelRestore(uint16_t unusedButMandatoryParameter) {
  // A state file supplies the label on a user key. A label of 15 bytes, 7 glyphs of two bytes and one of one byte, must come back with the 14 bytes of the longest label
  // the calculator accepts.
  const char label[] = STD_RIGHT_ARROW STD_RIGHT_ARROW STD_RIGHT_ARROW STD_RIGHT_ARROW STD_RIGHT_ARROW STD_RIGHT_ARROW STD_RIGHT_ARROW "A";
  bool_t correct;

  setUserKeyArgument(0, label);
  fnSave(SM_STATE_SAVE);
  fnLoad(LM_STATE_LOAD);
  correct = stringByteLength((char *)getUserKeyLabelString(0)) == MAX_LABEL_NAME_LENGTH;
  setUserKeyArgument(0, "");
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covIterationTi(uint16_t which) {
  // Run one iteration op on the counter in R00 and leave 1 in X when it
  // reports TI_TRUE (the decision a running program uses to skip the next
  // step), else 0. The counter mutation itself is asserted through R00.
  switch(which) {
    case 0: fnIsz(0); break;
    case 1: fnDsz(0); break;
    case 2: fnIsg(0); break;
    case 3: fnIse(0); break;
    case 4: fnDse(0); break;
    case 5: fnDsl(0); break;
    default: break;
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(temporaryInformation == TI_TRUE ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
  temporaryInformation = TI_NO_INFO;
}

#if defined(OPTION_UNIT_ALGEBRA)
void covUnitCompareTi(uint16_t unusedButMandatoryParameter) {
  // Run x<? against R00 and leave the answer state in X: 2 when TI_TRUE, 1 when TI_FALSE, 0 when
  // the comparison left no answer. A refused unit comparison must raise the type error alone;
  // TI_FALSE would take the Z register line on screen and hide the message.
  temporaryInformation = TI_NO_INFO;
  fnXLessThan(0);
  const int32_t answer = temporaryInformation == TI_TRUE ? 2 : temporaryInformation == TI_FALSE ? 1 : 0;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(answer, REGISTER_REAL34_DATA(REGISTER_X));
  temporaryInformation = TI_NO_INFO;
}

// Typed unit expressions: the ascii spelling, nonsense, and the glyphs the keys and the display put in the buffer. Shared by the
// UEXPR prompt and the unit typed after a number in NIM.
static const char *const unitTyped[] = {
  "mV",                                                                        //  0 the ascii spelling
  "flurbs",                                                                    //  1 nonsense
  STD_SUP_1 "/mm",                                                             //  2 the display's own reciprocal
  STD_mu "V",                                                                  //  3 the Greek letter, alpha-omega menu and the symbols' own
  STD_MICRO "V",                                                               //  4 the micro sign, ALPHAMATH menu
  "k" STD_OMEGA,                                                               //  5 ohm
  STD_DEGREE "C",                                                              //  6 degree
  "N" STD_DOT "m",                                                             //  7 the raised dot
  "kg" STD_CROSS "m" STD_DIVIDE "s" STD_SUP_2,                                 //  8 the operator keys and a superscript digit
  "m" STD_SUP_MINUS STD_SUP_1,                                                 //  9 a superscript minus
  "m" STD_SUP_0 STD_SUP_DOT STD_SUP_5,                                         // 10 the display's half exponent
  "m" STD_SUP_0 STD_SUP_COMMA STD_SUP_5,                                       // 11 the same under a comma radix
  "tr oz",                                                                     // 12 a space
  STD_A_RING,                                                                  // 13 the angstrom glyph
  STD_DEGREE,                                                                  // 14 the degree alone
  "s",                                                                         // 15 onto a unit value: the expression multiplies, as the key would
  "1/s",                                                                       // 16 and 1/s divides
  "",                                                                          // 17 nothing typed
  "Btu/(ft" STD_SUP_2 STD_CROSS "h" STD_CROSS STD_DEGREE "F)",                 // 18 the HP-48 manual's own example: the group divides by all three
  "(m/s)^2",                                                                   // 19 a group raised to a power
  "kg/(m" STD_CROSS "(s^2))",                                                  // 20 a group inside a group
  "(m^0.5)^0.5",                                                               // 21 off the half-unit grid
  "(m",                                                                        // 22 unbalanced
  "eV/kB",                                                                     // 23 the one symbol with its own slash
  "hpE",                                                                       // 24 the subscript spelled as the glyph is drawn
  "hp" STD_UK,                                                                 // 25 the UK mark itself
  "gal" STD_US,                                                                // 26 and the US mark
  "(((m)))",                                                                   // 27 the deepest nesting the reader takes
  "((((m))))",                                                                 // 28 one deeper
  "()",                                                                        // 29 an empty group
  "VAr",                                                                       // 30 the reactive power is var, lower case; every other case is refused
  "VAR",                                                                       // 31
  "Var",                                                                       // 32
  "VA",                                                                        // 33 apparent power spelled whole: V.A
  "kVA",                                                                       // 34 the prefix binds to the volt: kV.A
  "MVA",                                                                       // 35
  STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING
  STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING STD_A_RING,  // 36 the glyph with the longest spelling, past the ascii buffer
  "kg" STD_DOT "m" STD_SUP_2 "/s" STD_SUP_3 "/A/K/mol",                        // 37 longer than the names the prompt takes elsewhere
};

void covUnitExpr(uint16_t which) {
  if(which >= sizeof(unitTyped) / sizeof(unitTyped[0])) {
    return;
  }
  strcpy(aimBuffer, unitTyped[which]);
  fnUnitExpr(0);
  aimBuffer[0] = 0;
}

void covUnitExactExponent(uint16_t op) {
  // The same unit on both sides of + or - takes no scaling: a repeating factor would leave the round trip an ulp off, which the
  // harness's 30-digit compare cannot see. The result's decimal exponent can: 0 for an exact 0 or 62, -37 for the 1E-37 residue
  // or a 0E-37. X comes back as that exponent, a long integer.
  if(op == 0) {
    fnSubtract(0);
  }
  else {
    fnAdd(0);
  }
  if(getRegisterDataType(REGISTER_X) != dtUnitReal34 && getRegisterDataType(REGISTER_X) != dtReal34) {
    return;
  }
  int32_t exponent = real34GetExponent(REGISTER_REAL34_DATA(REGISTER_X));
  longInteger_t li;
  longIntegerInit(li);
  int32ToLongInteger(exponent, li);
  convertLongIntegerToLongIntegerRegister(li, REGISTER_X);
  longIntegerFree(li);
}

void covUnitDigits(uint16_t op) {
  // All 34 digits of a result, as a string in X: the harness compares two reals to 30 digits, which does not show the digits a subtraction cancelled.
  // 5 is 1/x as a program step that is refused, where no undo runs, and answers for LASTx. 6 is a refused root in the same way, and answers for Y.
  const uint8_t savedRunStop = programRunStop;
  real34_t      digits;
  char          text[80];

  switch(op) {
    case 0: fnUnitConvertYX(0); break;
    case 1: fnAdd(0);           break;
    case 2: fnMultiply(0);      break;
    case 3: reallyRunFunction(ITM_cos, NOPARAM); break;                        // through the item: SIN, COS and TAN take an angle unit by the function that is running
    case 4: reallyRunFunction(ITM_sin, NOPARAM); break;
    case 5: {
      programRunStop = PGM_RUNNING;
      fnInvert(0);
      programRunStop = savedRunStop;
      copySourceRegisterToDestRegister(REGISTER_L, REGISTER_X);
      break;
    }
    case 6: {
      programRunStop = PGM_RUNNING;
      fnXthRoot(0);
      programRunStop = savedRunStop;
      copySourceRegisterToDestRegister(REGISTER_Y, REGISTER_X);
      break;
    }
    default: return;
  }
  strcpy(text, "not a real");
  if(getRegisterDataType(REGISTER_X) == dtUnitReal34 || getRegisterDataType(REGISTER_X) == dtReal34) {
    real34Reduce(REGISTER_REAL34_DATA(REGISTER_X), &digits);
    real34ToString(&digits, text);
    if(getRegisterDataType(REGISTER_X) == dtUnitReal34) {
      strcat(text, " ");
      unitToAsciiString(REGISTER_UNIT_BLOB(REGISTER_X), text + strlen(text));
    }
  }
  reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(strlen(text) + 1), amNone);
  strcpy(REGISTER_STRING_DATA(REGISTER_X), text);
}

void covUnitEqual(uint16_t unusedButMandatoryParameter) {
  // x=? against R00, the answer in X: 2 when TI_TRUE, 1 when TI_FALSE, 0 when the comparison left no answer.
  temporaryInformation = TI_NO_INFO;
  fnXEqualsTo(0);
  const int32_t answer = temporaryInformation == TI_TRUE ? 2 : temporaryInformation == TI_FALSE ? 1 : 0;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(answer, REGISTER_REAL34_DATA(REGISTER_X));
  temporaryInformation = TI_NO_INFO;
}

void covUnitKeyCaption(uint16_t unusedButMandatoryParameter) {
  // The caption 42KEY takes from the alpha register K for key 1, as a string in X
  keyGto(1, 0);
  reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(strlen(programmableMenu.itemName[0]) + 1), amNone);
  strcpy(REGISTER_STRING_DATA(REGISTER_X), programmableMenu.itemName[0]);
  programmableMenu.itemName[0][0] = 0;
}

void covUnitEditRoundTrip(uint16_t which) {
  // EDIT on a unit value spells its blob with unitToAsciiString into the unit part and ENTER parses it back through unitParseTyped,
  // so every spelling a register can contain must come back as the same blob. Sweeps every row a register can contain (the powered
  // and the compound spellings decompose on entry and never reach one) to the powers 1, 2, -1, 3 and 0.5 with the prefixes none, k and u where the
  // row takes one, stored as unitPrefixApply stores them, then a handful of compounds. X comes back as the mismatch count (which 0)
  // or the number of spellings tried (which 1), a long integer. Every prefix is tried, not a sample: a prefixed spelling that is read
  // back as a row of another dimension is what unitPrefixForbidden exists to prevent, and a sample of three would miss it.
  static const int8_t exp2s[] = { 2, 4, -2, 6, 1 };
  static const char * const compounds[] = { "kg*m/s^2", "m/s", "1/s", "kg*m^2/s^3/A", "m^0.5", "kg*m^2/s^3/A/K/mol", "1/m^13", "uohm", "ftUS", "degC", "m*degF" };
  char ascii[UNIT_ASCII_MAX + 1];
  unitBlob_t blob, back;
  int32_t tried = 0, wrong = 0;
  for(uint8_t idx = 0; idx < numMasterUnits(); idx++) {
    uint8_t power;
    if(unitPowerSplit(idx, &power) != idx || unitCompoundOf(idx) != NULL) {
      continue;
    }
    for(uint8_t e = 0; e < sizeof(exp2s); e++) {
      for(uint8_t p = 0; p <= numUnitPrefixes(); p++) {                          // slot 0 is no prefix, then every one the table declares
        int8_t pfx = p == 0 ? 0 : unitPrefixExpOf((uint8_t)(p - 1));
        if(pfx != 0 && (!unitIsPrefixable(idx) || unitPrefixForbids(idx, pfx))) {
          continue;
        }
        unitBlobClear(&blob);
        blob.term[0].idx  = pfx == 0 ? idx : unitPrefixApply(idx, pfx, &pfx);
        blob.term[0].exp2 = exp2s[e];
        blob.term[0].pfx  = pfx;
        unitToAsciiString(&blob, ascii);
        tried++;
        if(!unitParseTyped(ascii, &back) || !unitBlobsEqual(&blob, &back)) {
          wrong++;
        }
      }
    }
  }
  for(uint8_t c = 0; c < sizeof(compounds) / sizeof(compounds[0]); c++) {
    if(!unitParseAscii(compounds[c], &blob)) {
      wrong++;
      continue;
    }
    unitToAsciiString(&blob, ascii);
    tried++;
    if(!unitParseTyped(ascii, &back) || !unitBlobsEqual(&blob, &back)) {
      wrong++;
    }
  }
  longInteger_t li;
  longIntegerInit(li);
  int32ToLongInteger(which == 0 ? wrong : tried, li);
  convertLongIntegerToLongIntegerRegister(li, REGISTER_X);
  longIntegerFree(li);
}

void covNimUnitAttach(uint16_t which) {
  // The unit typed after a number in NIM (123_mV): closeNim writes the plain real and hands the text after the underscore to
  // unitAttachTyped, which is what this drives. Entering a number is not an operation, so L must come out as it went in.
  if(which >= sizeof(unitTyped) / sizeof(unitTyped[0])) {
    return;
  }
  unitAttachTyped(unitTyped[which]);
}

void covUnitSolveRefuse(uint16_t unusedButMandatoryParameter) {
  // SOLVE must keep refusing a formula variable containing a unit value up front (solve.c pre-flight): with ->REAL stripping
  // on request, that whitelist is the only thing keeping the hunt off silently bared numbers. The unit value the
  // case put in X becomes the formula variable and the guesses are then plain, so if the whitelist ever loosens
  // the hunt RUNS and leaves a plain root with no error. On the refusal the error path undoes to the corpus's
  // In: state (adjustResult -> undo), which is what the case asserts alongside the error code. The formula is a
  // scratch slot, deleted afterwards so the pool and currentFormula stay as later batteries staged them.
  const uint16_t savedFormula = currentFormula;
  fnEqNew(NOPARAM);                                                              // its fnEqEdit tail enters EIM with alpha up: leave both at once
  calcMode = CM_NORMAL;
  clearSystemFlag(FLAG_ALPHA);
  aimBuffer[0] = 0;
  setEquation(currentFormula, "X^2-UVAR");
  copySourceRegisterToDestRegister(REGISTER_X, findOrAllocateNamedVariable("UVAR"));
  reallocateRegister(REGISTER_Y, dtReal34, 0, amNone);                           // plain guesses: only UVAR has the unit
  int32ToReal34(1, REGISTER_REAL34_DATA(REGISTER_Y));
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(3, REGISTER_REAL34_DATA(REGISTER_X));
  const uint16_t var = findOrAllocateNamedVariable("X");
  currentSolverVariable = var;
  currentSolverStatus = SOLVER_STATUS_USES_FORMULA;
  fnSolve(var);
  const uint8_t savedEC = lastErrorCode;
  deleteEquation(currentFormula);
  currentFormula = savedFormula;
  currentSolverStatus = 0;
  lastErrorCode = savedEC;
}

static void covUnitAssignPressSlot0(void) {
  // Press MyMenu F1 the way the keyboard does: the dynamic menu content is drawn first so dynmenuGetLabel
  // uses the same pool a user's press would.
  char data[2] = {'1', 0};
  showSoftmenu(-MNU_MyMenu);
  showSoftmenuCurrentPart();
  const int16_t pressed = determineFunctionKeyItem_C47(data, false, false);
  runFunction(pressed);
  popSoftmenu();
}

void covUnitAssign(uint16_t which) {
  // End to end over the assignment chain of a UNITS cell: capture the km cell of U:LENG in ASN exactly as the
  // keyboard does (the row selects the operation), store it in MyMenu slot 0, then press the slot and let the
  // corpus judge X. which 1: unshifted row multiplies; 2: the f row converts to; 3: the g row divides by;
  // 4: a dangling stored name must refuse with the invalid-unit error. The slot is restored afterwards.
  const userMenuItem_t saved = userMenuItems[0];
  if(which <= 3) {
    char data[2] = {'4', 0};                       // F4 of U:LENG page 1 is km
    calcMode = CM_ASSIGN;
    itemToBeAssigned = 0;
    showSoftmenu(-MNU_U_LENGTH);
    showSoftmenuCurrentPart();
    const int16_t captured = determineFunctionKeyItem_C47(data, which == 2, which == 3);
    popSoftmenu();
    calcMode = CM_NORMAL;
    if(captured < ASSIGN_UNITS) {
      printf("\nUNITS cell not captured: %d\n", captured);
      abortTest();
      return;
    }
    itemToBeAssigned = captured;
    assignToMyMenu(0);                             // what _assignToMenu does for MyMenu slot F1
    itemToBeAssigned = 0;
  }
  else {
    userMenuItems[0].item = ITM_UNITOP;            // a name from another firmware's table: no unit bears it
    stringCopy(userMenuItems[0].argumentName, STD_RIGHT_ARROW "xyzzy");
    cachedDynamicMenu = 0;
  }
  covUnitAssignPressSlot0();
  userMenuItems[0] = saved;
  cachedDynamicMenu = 0;
}

void covUnitAssignName(uint16_t which) {
  // The capture's name resolver: getItemCatalogName must render a captured UNITS cell as the label the cell itself
  // draws, one arm per shift row, and answer the empty string for an encode naming no table row. This is the resolver
  // executeFunction's verbose path hands every captured item to, compiled for the GTK simulator but not for t47, so
  // only a direct call asserts it. which 1..3 capture km's rows in ASN exactly as fnUnitAssignCov does; 4 probes the
  // junk encodes: an operation past the g row and a table row past the last unit.
  if(which <= 3) {
    char data[2] = {'4', 0};                       // F4 of U:LENG page 1 is km
    calcMode = CM_ASSIGN;
    itemToBeAssigned = 0;
    showSoftmenu(-MNU_U_LENGTH);
    showSoftmenuCurrentPart();
    const int16_t captured = determineFunctionKeyItem_C47(data, which == 2, which == 3);
    popSoftmenu();
    calcMode = CM_NORMAL;
    if(captured < ASSIGN_UNITS) {
      printf("\nUNITS cell not captured: %d\n", captured);
      abortTest();
      return;
    }
    const char *expect = (which == 1 ? "km" : which == 2 ? STD_RIGHT_ARROW "km" : "/km");
    const char *name = getItemCatalogName(captured);
    if(strcmp(name, expect) != 0) {
      printf("\ngetItemCatalogName on a captured UNITS cell answered the wrong label\n");
      abortTest();
    }
  }
  else if(which == 4) {
    if(getItemCatalogName((int16_t)(ASSIGN_UNITS + (3 << 8)))[0] != 0 || getItemCatalogName((int16_t)(ASSIGN_UNITS + 255))[0] != 0) {
      printf("\ngetItemCatalogName accepted a junk UNITS encode\n");
      abortTest();
    }
  }
  else {
    char data[2] = {'1', 0};                       // the prefix menu declines capture: a prefix is a modifier, not a unit
    calcMode = CM_ASSIGN;
    itemToBeAssigned = 0;
    showSoftmenu(-MNU_U_PREFIX);
    showSoftmenuCurrentPart();
    const int16_t captured = determineFunctionKeyItem_C47(data, false, false);
    popSoftmenu();
    calcMode = CM_NORMAL;
    if(captured >= ASSIGN_UNITS) {
      printf("\na prefix cell was captured as a unit\n");
      abortTest();
    }
  }
}

void covUnitAssignRoundtrip(uint16_t unusedButMandatoryParameter) {
  // The assignment survives a state file: assign the convert row of km to MyMenu slot 0, save, clobber the slot,
  // load, press. The press only converts if the <item> <name> line came back from the file.
  const userMenuItem_t saved = userMenuItems[0];
  userMenuItems[0].item = ITM_UNITOP;
  stringCopy(userMenuItems[0].argumentName, STD_RIGHT_ARROW "km");
  cachedDynamicMenu = 0;
  fnSave(SM_STATE_SAVE);
  userMenuItems[0].item            = ITM_NULL;
  userMenuItems[0].argumentName[0] = 0;
  cachedDynamicMenu = 0;
  fnLoad(LM_STATE_LOAD);
  covUnitAssignPressSlot0();
  userMenuItems[0] = saved;
  cachedDynamicMenu = 0;
}
#endif // OPTION_UNIT_ALGEBRA
/********************************************//**
 * \brief Converts the value in X through the public timer-recall route and
 * returns the resulting millisecond count in X.
 *
 * \param[in] unusedButMandatoryParameter uint16_t
 * \return void
 ***********************************************/
void covTimerInput(uint16_t unusedButMandatoryParameter) {
  uint32_t value;

  timerStartTime = TIMER_APP_STOPPED;
  timerValue = 0;
  fnRecallTimerApp(REGISTER_X);
  value = timerValue;
  timerValue = 0;

  if(lastErrorCode == ERROR_NONE) {
    reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    uInt32ToReal34(value, REGISTER_REAL34_DATA(REGISTER_X));
  }
}

/********************************************//**
 * \brief Expose value-predicate Boolean results in register X.
 *
 * \param[in] which uint16_t
 * \return void
 ***********************************************/
void covCheckValueTi(uint16_t which) {
  temporaryInformation = TI_FALSE;
  switch(which) {
    case  0: fnCheckNumber(NOPARAM); break;
    case  1: fnCheckAngle(NOPARAM); break;
    case  2: fnCheckMatrix(NOPARAM); break;
    case  3: fnCheckMatrixSquare(NOPARAM); break;
    case  4: fnCheckNaN(NOPARAM); break;
    case  5: fnCheckInfinite(NOPARAM); break;
    case  6: fnCheckSpecial(NOPARAM); break;
    case  7: fnCheckPlusZero(NOPARAM); break;
    case  8: fnCheckMinusZero(NOPARAM); break;
    case  9: fnCheckLessEqualMinusZero(NOPARAM); break;
    case 10: fnCheckGreaterEqualPlusZero(NOPARAM); break;
    case 11: fnCheckForZero(ITM_ISREZQ); break;
    case 12: fnCheckForZero(ITM_ISIMZQ); break;
    case 13: fnCheckForZero(ITM_ISRENZQ); break;
    case 14: fnCheckForZero(ITM_ISIMNZQ); break;
    case 15: fnCheckInteger(CHECK_INTEGER); break;
    case 16: fnCheckInteger(CHECK_INTEGER_EVEN); break;
    case 17: fnCheckInteger(CHECK_INTEGER_ODD); break;
    case 18: fnCheckInteger(CHECK_INTEGER_FP); break;
    case 19: fnCheckType(dtLongInteger); break;
    case 20: fnCheckType(dtReal34); break;
    case 21: fnCheckType(dtComplex34); break;
    case 22: fnCheckType(dtTime); break;
    case 23: fnCheckType(dtDate); break;
    case 24: fnCheckType(dtString); break;
    case 25: fnCheckType(dtReal34Matrix); break;
    case 26: fnCheckType(dtComplex34Matrix); break;
    case 27: fnCheckType(dtShortInteger); break;
    case 28: fnCheckIsVect2d(NOPARAM); break;
    case 29: fnCheckIsVect3d(NOPARAM); break;
    default: break;
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(temporaryInformation == TI_TRUE ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
  temporaryInformation = TI_NO_INFO;
}

/********************************************//**
 * \brief Check decimal-wrapper conversions, copies, signs, aliases, and storage boundaries.
 *
 * \param[in] which uint16_t
 * \return void
 ***********************************************/
void covRealType(uint16_t which) {
  realContext_t context = ctxtReal75;

  switch(which) {
    case 0: {
      static const struct {
        const char *source;
        uint32_t result;
        bool_t error;
      } cases[] = {
        {"-0",                                                 0,          false},
        {"4294967295.999999999999999999999999999999999999", 4294967295u, false},
        {"4294967296",                                         0,          true },
        {"-0.1",                                               0,          true },
        {"Infinity",                                           0,          true },
        {"NaN",                                                0,          true },
      };

      for(uint16_t i = 0; i < nbrOfElements(cases); i++) {
        real_t value;
        bool_t error = !cases[i].error;
        stringToReal(cases[i].source, &value, &context);
        if(realToUint32C47(&value, &error) != cases[i].result || error != cases[i].error) {
          abortTest();
          return;
        }
      }
      return;
    }

    case 1: {
      static const struct {
        const char *source;
        int32_t result;
        bool_t error;
      } cases[] = {
        {"-0",                                                  0,           false},
        {"2147483647.999999999999999999999999999999999999",  2147483647,  false},
        {"-2147483648.999999999999999999999999999999999999", INT32_MIN,   false},
        {"2147483648",                                         0,           true },
        {"-2147483649",                                        0,           true },
        {"-Infinity",                                          0,           true },
        {"NaN",                                                0,           true },
      };

      for(uint16_t i = 0; i < nbrOfElements(cases); i++) {
        real_t value;
        bool_t error = !cases[i].error;
        stringToReal(cases[i].source, &value, &context);
        if(realToInt32C47(&value, &error) != cases[i].result || error != cases[i].error) {
          abortTest();
          return;
        }
      }
      return;
    }

    case 2: {
      typedef union {
        uint64_t alignment;
        uint8_t bytes[sizeof(complex34_t) + 4];
      } copyStorage_t;
      copyStorage_t sourceStorage, destinationStorage;
      complex34_t *source = (complex34_t *)(sourceStorage.bytes + 4);
      complex34_t *destination = (complex34_t *)(destinationStorage.bytes + 4);

      if(((uintptr_t)source & 7u) != 4u || ((uintptr_t)destination & 7u) != 4u) {
        abortTest();
        return;
      }
      stringToReal34("-0", VARIABLE_REAL34_DATA(source));
      stringToReal34("sNaN123", VARIABLE_IMAG34_DATA(source));
      real34SetOne(VARIABLE_REAL34_DATA(destination));
      real34SetOne(VARIABLE_IMAG34_DATA(destination));
      real34Copy(VARIABLE_REAL34_DATA(source), VARIABLE_REAL34_DATA(destination));
      if(memcmp(VARIABLE_REAL34_DATA(source), VARIABLE_REAL34_DATA(destination), sizeof(real34_t)) != 0) {
        abortTest();
        return;
      }
      complex34Copy(source, destination);
      if(memcmp(source, destination, sizeof(complex34_t)) != 0) {
        abortTest();
      }
      return;
    }

    case 3: {
      real34_t value, original;
      complex34_t complex, complexOriginal;

      stringToReal34("NaN123", &value);
      if(!real34IsNaN(&value) || !real34IsPositive(&value)) {
        abortTest();
        return;
      }
      real34SetNegativeSign(&value);
      if(!real34IsNaN(&value) || !real34IsNegative(&value)) {
        abortTest();
        return;
      }
      real34Copy(&value, &original);
      real34ChangeSign(&value);
      real34ChangeSign(&value);
      if(memcmp(&value, &original, sizeof(real34_t)) != 0) {
        abortTest();
        return;
      }
      real34SetPositiveSign(&value);
      if(!real34IsNaN(&value) || !real34IsPositive(&value)) {
        abortTest();
        return;
      }

      stringToReal34("-0", VARIABLE_REAL34_DATA(&complex));
      stringToReal34("Infinity", VARIABLE_IMAG34_DATA(&complex));
      complex34Copy(&complex, &complexOriginal);
      complex34ChangeSign(&complex);
      complex34ChangeSign(&complex);
      if(memcmp(&complex, &complexOriginal, sizeof(complex34_t)) != 0) {
        abortTest();
      }
      return;
    }

    case 4: {
      real_t value, rounded;
      real34_t left, right, expected, packed;
      char result[96];

      stringToReal("1.23456", &value, &context);
      context.digits = 5;
      context.round = DEC_ROUND_DOWN;
      realAdd(&value, const_0, &rounded, &context);
      realToString(&rounded, result);
      if(strcmp(result, "1.2345") != 0) {
        abortTest();
        return;
      }
      context.round = DEC_ROUND_CEILING;
      realPlus(&value, &value, &context);
      realToString(&value, result);
      if(strcmp(result, "1.2346") != 0) {
        abortTest();
        return;
      }

      stringToReal34("1.25", &left);
      stringToReal34("2.5", &right);
      real34Add(&left, &right, &left);
      stringToReal34("3.75", &expected);
      if(!real34CompareEqual(&left, &expected)) {
        abortTest();
        return;
      }
      real34FMA(&left, const34_2, const34_1, &left);
      stringToReal34("8.5", &expected);
      if(!real34CompareEqual(&left, &expected)) {
        abortTest();
        return;
      }

      context = ctxtReal75;
      stringToReal("1.23456789012345678901234567890123455", &value, &context);
      realToReal34(&value, &packed);
      stringToReal34("1.234567890123456789012345678901235", &expected);
      if(!real34CompareEqual(&packed, &expected)) {
        abortTest();
        return;
      }
      stringToReal34("-0", &left);
      real34ToReal(&left, &value);
      realToReal34(&value, &packed);
      if(!real34IsZero(&packed) || !real34IsNegative(&packed)) {
        abortTest();
      }
      return;
    }

    case 5: {
      const angularMode_t savedAngularMode = currentAngularMode;
      const bool_t savedTemporaryFlagPolar = temporaryFlagPolar;

      fnEditMatrix(NOPARAM);
      if(calcMode != CM_MIM) {
        abortTest();
        return;
      }
      currentAngularMode = amDegree;
      temporaryFlagPolar = true;
      mimAddNumber(ITM_op_j_pol);
      mimEnter(true);
      currentAngularMode = savedAngularMode;
      temporaryFlagPolar = savedTemporaryFlagPolar;
      mimFinalize();
      calcModeNormal();
      return;
    }

    case 6: {
      REAL_T_PTR(value, 120);
      realContext_t extendedContext = ctxtReal75;
      bool_t error = false;

      extendedContext.digits = 120;
      stringToReal("9999999999999999999999999999999999999999"
                   "9999999999999999999999999999999999999999"
                   "9999999999999999999999999999999999999999", value, &extendedContext);
      if(realToUint32C47(value, &error) != 0 || !error) {
        abortTest();
        return;
      }

      error = true;
      stringToReal("1234567890.999999999999999999999999999999"
                   "9999999999999999999999999999999999999999"
                   "9999999999999999999999999999999999999999", value, &extendedContext);
      if(realToUint32C47(value, &error) != 1234567890u || error) {
        abortTest();
      }
      return;
    }

    default:
      abortTest();
  }
}

/********************************************//**
 * \brief Expose comparison and error-predicate Boolean results in register X.
 *
 * \param[in] which uint16_t
 * \return void
 ***********************************************/
void covComparisonTi(uint16_t which) {
  real_t x, r;
  bool_t result = false;

  if(which <= 5) {
    switch(which) {
      case 0:
        fnXEqualsTo(0);
        break;
      case 1:
        fnXNotEqual(0);
        break;
      case 2:
        fnXLessThan(0);
        break;
      case 3:
        fnXLessEqual(0);
        break;
      case 4:
        fnXGreaterThan(0);
        break;
      case 5:
        fnXGreaterEqual(0);
        break;
    }
    result = temporaryInformation == TI_TRUE;
  }
  else if(which == 6 || which == 7) {
    reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
    if(which == 6) {
      real34SetZero(REGISTER_REAL34_DATA(TEMP_REGISTER_1));
    }
    else {
      real34SetOne(REGISTER_REAL34_DATA(TEMP_REGISTER_1));
    }
    fnXEqualsTo(TEMP_REGISTER_1);
    result = temporaryInformation == TI_TRUE;
  }
  else if(which >= 16 && which <= 23) {
    fnIsConverged(which - 16);
    result = temporaryInformation == TI_TRUE;
  }
  else if(getRegisterAsAnyRealQuiet(REGISTER_X, &x) && getRegisterAsAnyRealQuiet(0, &r)) {
    switch(which) {
      case 32:
        result = realCompareGreaterThan(&x, &r);
        break;
      case 33:
        result = realCompareGreaterEqual(&x, &r);
        break;
      case 34:
        result = realCompareLessThan(&x, &r);
        break;
      case 35:
        result = realCompareLessEqual(&x, &r);
        break;
      case 36:
        result = realCompareAbsGreaterThan(&x, &r);
        break;
      case 37:
        result = realCompareAbsLessThan(&x, &r);
        break;
      case 38:
        result = realCompareEqual(&x, &r);
        break;
      case 39:
        result = realCompareAbsEqual(&x, &r);
        break;
      case 42:
        result = real34CompareGreaterThan(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_REAL34_DATA(0));
        break;
      case 43:
        result = real34CompareGreaterEqual(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_REAL34_DATA(0));
        break;
      case 44:
        result = real34CompareLessThan(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_REAL34_DATA(0));
        break;
      case 45:
        result = real34CompareLessEqual(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_REAL34_DATA(0));
        break;
      case 46:
        result = real34CompareAbsGreaterThan(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_REAL34_DATA(0));
        break;
      case 47:
        result = real34CompareAbsLessThan(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_REAL34_DATA(0));
        break;
      case 48:
        ctxtReal39.status = 0;
        result = !realCompareGreaterThan(&x, &r) && ctxtReal39.status == 0;
        break;
    }
  }

  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(result ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
  temporaryInformation = TI_NO_INFO;
}

void covNamedVariableFold(uint16_t unusedButMandatoryParameter) {
  // The calculator treats subscript and superscript letters in a name as the plain letter, so both spellings must reach the same variable. These tests check for
  // equivalence and non-equivalence, in both creation orders; the stored bytes are whichever spelling was created first.
  uint16_t before = numberOfNamedVariables;
  calcRegister_t sub = findOrAllocateNamedVariable(STD_SUB_a "q");   // subscript-a followed by q
  calcRegister_t plainFind = findNamedVariable("aq");
  calcRegister_t plainAlloc = findOrAllocateNamedVariable("aq");
  if(sub == INVALID_VARIABLE || plainFind != sub || plainAlloc != sub || numberOfNamedVariables != before + 1) {
    printf("\nfold-equivalent variable lookup broken: sub=%d find=%d alloc=%d vars %d->%d\n",
           (int)sub, (int)plainFind, (int)plainAlloc, (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // Plain spelling created first; the subscript spelling must find it.
  calcRegister_t plain = findOrAllocateNamedVariable("bk");
  calcRegister_t subFind = findNamedVariable(STD_SUB_b "k");
  calcRegister_t subAlloc = findOrAllocateNamedVariable(STD_SUB_b "k");
  if(plain == INVALID_VARIABLE || subFind != plain || subAlloc != plain || numberOfNamedVariables != before + 2) {
    printf("\nfold-cov 2 plain-created, sub probe: plain=%d find=%d alloc=%d vars %d->%d (all three must be one variable)\n",
           (int)plain, (int)subFind, (int)subAlloc, (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // A superscript letter is treated as the plain letter.
  calcRegister_t supVar = findOrAllocateNamedVariable("m" STD_SUP_p);
  if(supVar == INVALID_VARIABLE || findNamedVariable("mp") != supVar || findOrAllocateNamedVariable("mp") != supVar
      || numberOfNamedVariables != before + 3) {
    printf("\nfold-cov 3 superscript letter: supVar=%d find=%d vars %d->%d (probe of mp must hit supVar)\n",
           (int)supVar, (int)findNamedVariable("mp"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // Superscript 2 is a deliberate exception: x-squared and x2 stay distinct; superscript 3 is treated as plain 3.
  calcRegister_t xSq = findOrAllocateNamedVariable("x" STD_SUP_2);
  calcRegister_t x2 = findOrAllocateNamedVariable("x2");
  if(xSq == INVALID_VARIABLE || x2 == INVALID_VARIABLE || x2 == xSq || numberOfNamedVariables != before + 5) {
    printf("\nfold-cov 4 sup-2 excluded: xSq=%d x2=%d vars %d->%d (two distinct variables required)\n",
           (int)xSq, (int)x2, (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }
  calcRegister_t x3 = findOrAllocateNamedVariable("x3");
  if(x3 == INVALID_VARIABLE || findNamedVariable("x" STD_SUP_3) != x3 || numberOfNamedVariables != before + 6) {
    printf("\nfold-cov 5 sup-3 folds: x3=%d find=%d vars %d->%d (probe of x-sup-3 must hit x3)\n",
           (int)x3, (int)findNamedVariable("x" STD_SUP_3), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // A subscript digit is treated as the plain digit.
  calcRegister_t d1 = findOrAllocateNamedVariable("d" STD_SUB_1);
  if(d1 == INVALID_VARIABLE || findNamedVariable("d1") != d1 || numberOfNamedVariables != before + 7) {
    printf("\nfold-cov 6 subscript digit: d1=%d find=%d vars %d->%d (probe of d1 must hit the sub-1 form)\n",
           (int)d1, (int)findNamedVariable("d1"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // Subscript alpha is treated as alpha: a two-byte glyph converting to another two-byte glyph.
  calcRegister_t ga = findOrAllocateNamedVariable(STD_SUB_alpha "z");
  if(ga == INVALID_VARIABLE || findNamedVariable(STD_alpha "z") != ga || numberOfNamedVariables != before + 8) {
    printf("\nfold-cov 7 sub-alpha to alpha: ga=%d find=%d vars %d->%d (probe of alpha-z must hit ga)\n",
           (int)ga, (int)findNamedVariable(STD_alpha "z"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // A 7-glyph name still matches by either spelling; an 8-glyph probe matches nothing and allocates nothing.
  calcRegister_t seven = findOrAllocateNamedVariable("efghij" STD_SUB_9);
  if(seven == INVALID_VARIABLE || findNamedVariable("efghij9") != seven || numberOfNamedVariables != before + 9) {
    printf("\nfold-cov 8 7-glyph boundary: seven=%d find=%d vars %d->%d (probe of efghij9 must hit seven)\n",
           (int)seven, (int)findNamedVariable("efghij9"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }
  if(findNamedVariable("efghij99") != INVALID_VARIABLE || findOrAllocateNamedVariable("efghij99") != INVALID_VARIABLE
      || numberOfNamedVariables != before + 9) {
    printf("\nfold-cov 9 8-glyph name: find=%d vars %d->%d (must be INVALID_VARIABLE and allocate nothing)\n",
           (int)findNamedVariable("efghij99"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // A shared prefix is not a match; the subscript probe hits the 2-glyph name only.
  calcRegister_t pq = findOrAllocateNamedVariable("pq");
  calcRegister_t pqr = findOrAllocateNamedVariable("pqr");
  if(pq == INVALID_VARIABLE || pqr == INVALID_VARIABLE || pq == pqr
      || findNamedVariable(STD_SUB_p "q") != pq || findNamedVariable("pqr") != pqr || numberOfNamedVariables != before + 11) {
    printf("\nfold-cov 10 prefix: pq=%d pqr=%d subProbe=%d vars %d->%d (sub-p q must hit pq, never pqr)\n",
           (int)pq, (int)pqr, (int)findNamedVariable(STD_SUB_p "q"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // Upper and lower case stay distinct.
  if(findNamedVariable("AQ") != INVALID_VARIABLE) {
    printf("\nfold-cov 11 case: find(AQ)=%d (aq exists, AQ must stay INVALID_VARIABLE)\n", (int)findNamedVariable("AQ"));
    abortTest();
    return;
  }

  // Deleting a variable shifts the ones after it; lookups by either spelling must follow the shift.
  fnDeleteVariable(sub);
  calcRegister_t bkAfter = findNamedVariable("bk");
  if(findNamedVariable("aq") != INVALID_VARIABLE || bkAfter == INVALID_VARIABLE
      || findNamedVariable(STD_SUB_b "k") != bkAfter || numberOfNamedVariables != before + 10) {
    printf("\nfold-cov 12 after delete: find(aq)=%d bk=%d subProbe=%d vars %d->%d (aq gone, bk still found both ways)\n",
           (int)findNamedVariable("aq"), (int)bkAfter, (int)findNamedVariable(STD_SUB_b "k"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  const char *foldCovCleanup[] = {"bk", "mp", "x" STD_SUP_2, "x2", "x3", "d1", STD_alpha "z", "efghij9", "pq", "pqr"};
  for(unsigned int i = 0; i < nbrOfElements(foldCovCleanup); i++) {
    calcRegister_t regist = findNamedVariable(foldCovCleanup[i]);
    if(regist == INVALID_VARIABLE) {
      printf("\nfold-cov cleanup: %u not found\n", i);
      abortTest();
      return;
    }
    fnDeleteVariable(regist);
  }
  if(numberOfNamedVariables != before) {
    printf("\nfold-cov cleanup: vars %d->%d (must return to the start count)\n", (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }
}

void covStatsRegister(uint16_t unusedButMandatoryParameter) {
  // namedVariableIsStats(regist) must give the same answer as regist == findNamedVariable("STATS") for every register, without scanning the list.
  // A reserved variable index is also >= FIRST_NAMED_VARIABLE, so the bound check - not the sign of the index - must reject it.
  calcRegister_t createdStats = INVALID_VARIABLE;
  if(findNamedVariable("STATS") == INVALID_VARIABLE) {
    createdStats = findOrAllocateNamedVariable("STATS");
    if(createdStats == INVALID_VARIABLE) {
      printf("\nstats-cov: could not allocate STATS\n");
      abortTest();
      return;
    }
  }
  const calcRegister_t statsReg = findNamedVariable("STATS");

  const calcRegister_t probes[] = {REGISTER_X, FIRST_RESERVED_VARIABLE, LAST_RESERVED_VARIABLE, FIRST_NAMED_VARIABLE,
                                   (calcRegister_t)(FIRST_NAMED_VARIABLE + numberOfNamedVariables), statsReg};
  for(unsigned int i = 0; i < nbrOfElements(probes); i++) {
    const bool_t expected = (probes[i] != INVALID_VARIABLE) && (probes[i] == statsReg);
    if(namedVariableIsStats(probes[i]) != expected) {
      printf("\nstats-cov probe %u reg=%d isStats=%d expected=%d statsReg=%d\n",
             i, (int)probes[i], (int)namedVariableIsStats(probes[i]), (int)expected, (int)statsReg);
      abortTest();
      return;
    }
  }

  // A STATS created here is the stats matrix, and stops being it once deleted.
  if(createdStats != INVALID_VARIABLE) {
    fnDeleteVariable(createdStats);
    if(namedVariableIsStats(createdStats) || findNamedVariable("STATS") != INVALID_VARIABLE) {
      printf("\nstats-cov: STATS still reported after delete (reg=%d)\n", (int)createdStats);
      abortTest();
      return;
    }
  }
}

void covHistoElement(uint16_t element) {
  const calcRegister_t regHisto = findNamedVariable("HISTO");
  if(regHisto == INVALID_VARIABLE || getRegisterDataType(regHisto) != dtReal34Matrix) {
    displayCalcErrorMessage(ERROR_MATRIX_MISMATCH, ERR_REGISTER_LINE);
    return;
  }

  real34Matrix_t histo;
  linkToRealMatrixRegister(regHisto, &histo);
  if(element >= histo.header.matrixRows * histo.header.matrixColumns) {
    displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    return;
  }

  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  real34Copy(histo.matrixElements + element, REGISTER_REAL34_DATA(REGISTER_X));
}

void covVarianceCentred(uint16_t which) {
  const uint16_t rows = which == 0 ? 3200 : 30;
  calcRegister_t regStats;
  real34Matrix_t stats;
  real34_t base, factor, offset;
  real_t x, y, product;

  fnClSigma(NOPARAM);
  regStats = allocateNamedMatrix("STATS", rows, 2);
  if(regStats == INVALID_VARIABLE) {
    return;
  }
  linkToRealMatrixRegister(regStats, &stats);
  if(which == 0) {
    for(uint16_t i = 0; i < rows; ++i) {
      stringToReal34("999999999999999999999.9999999999998", stats.matrixElements + i * 2);
      stringToReal34("999999999999999999999.9999999999998", stats.matrixElements + i * 2 + 1);
    }
    stringToReal34("999999999999999999999.9999999999999", stats.matrixElements + (rows - 2) * 2);
    stringToReal34("999999999999999999999.9999999999999", stats.matrixElements + (rows - 1) * 2 + 1);
  }
  else if(which == 1) {
    for(uint16_t i = 0; i < rows; ++i) {
      uInt32ToReal34(i + 1, stats.matrixElements + i * 2);
      uInt32ToReal34((i + 1) * 2, stats.matrixElements + i * 2 + 1);
    }
    stringToReal34("60.00000000000000000000000000000001", stats.matrixElements + (rows - 1) * 2 + 1);
  }
  else if(which == 2) {
    stringToReal34("1e33", &base);
    for(uint16_t i = 0; i < rows; ++i) {
      uInt32ToReal34(i + 1, &offset);
      real34Add(&base, &offset, stats.matrixElements + i * 2);
      uInt32ToReal34((i + 1) * 2, &offset);
      real34Add(&base, &offset, stats.matrixElements + i * 2 + 1);
    }
    uInt32ToReal34(61, &offset);
    real34Add(&base, &offset, stats.matrixElements + (rows - 1) * 2 + 1);
  }
  else {
    stringToReal34("0.7399186288315937266742894445670843", &factor);
    stringToReal34("0.5864434650420650964750568648637454", &offset);
    real34Multiply(&factor, &offset, &base);
    for(uint16_t i = 0; i < 10; ++i) {
      real34SetZero(stats.matrixElements + i * 2);
      real34SetZero(stats.matrixElements + i * 2 + 1);
      real34SetOne(stats.matrixElements + (i + 10) * 2);
      real34Copy(&factor, stats.matrixElements + (i + 10) * 2 + 1);
      real34Copy(&offset, stats.matrixElements + (i + 20) * 2);
      real34Copy(&base, stats.matrixElements + (i + 20) * 2 + 1);
    }
  }
  initStatisticalSums();
  if(statisticalSumsPointer == NULL) {
    return;
  }
  uInt32ToReal(rows, SIGMA_N);
  for(uint16_t i = 0; i < rows; ++i) {
    real34ToReal(stats.matrixElements + i * 2, &x);
    real34ToReal(stats.matrixElements + i * 2 + 1, &y);
    realAdd(SIGMA_X, &x, SIGMA_X, &ctxtReal75);
    realAdd(SIGMA_Y, &y, SIGMA_Y, &ctxtReal75);
    realMultiply(&x, &x, &product, &ctxtReal75);
    realAdd(SIGMA_X2, &product, SIGMA_X2, &ctxtReal75);
    realMultiply(&y, &y, &product, &ctxtReal75);
    realAdd(SIGMA_Y2, &product, SIGMA_Y2, &ctxtReal75);
    realMultiply(&x, &y, &product, &ctxtReal75);
    realAdd(SIGMA_XY, &product, SIGMA_XY, &ctxtReal75);
  }
}

void covPolarDisplayCap(uint16_t unusedButMandatoryParameter) {
  // Gates POLAR_DISPLAY_COMPUTE_DIGITS, the fixed rect->polar compute width the polar stack display uses (complex34ToDisplayString2, MR !1615) instead of one scaled
  // by the operand exponent. Each adversarial probe (wide exponent spread, near-axis, near-45deg, tiny, huge, zero angle) compares the capped magnitude and angle to a
  // 75-digit reference at 17 figures, the count the polar line shows, so narrowing the cap fails here instead of silently changing the display. 17 is a literal on
  // purpose: derived from the cap it would narrow with it and let the regression through.
  static const char * const probes[][2] = {
    {"3", "4"}, {"1", "1"}, {"1e20", "1"}, {"1", "1e-20"}, {"-1e15", "1"},
    {"1", "-1e15"}, {"1.000000000000001", "1"}, {"1e300", "1e-300"},
    {"1e-30", "1e-30"}, {"123456.789", "987654.321"}, {"0.35", "99999"}, {"7", "0"},
  };
  for(unsigned int i = 0; i < nbrOfElements(probes); i++) {
    decContext cCap = ctxtReal39;
    cCap.digits = POLAR_DISPLAY_COMPUTE_DIGITS;
    decContext cRef = ctxtReal39;
    cRef.digits = 75;                             // full-precision reference
    decContext cDsp = ctxtReal39;
    cDsp.digits = 17;                             // figures the polar line shows
    real_t magCap, thCap, magRef, thRef, roundCap, roundRef;
    cplx_t z;
    stringToReal(probes[i][0], &z.Real, &cRef);
    stringToReal(probes[i][1], &z.Imag, &cRef);
    realRectangularToPolar(&z, &magCap, &thCap, &cCap);
    realRectangularToPolar(&z, &magRef, &thRef, &cRef);

    realPlus(&magCap, &roundCap, &cDsp);
    realPlus(&magRef, &roundRef, &cDsp);
    const bool_t magOk = realCompareEqual(&roundCap, &roundRef);
    realPlus(&thCap, &roundCap, &cDsp);
    realPlus(&thRef, &roundRef, &cDsp);
    const bool_t angOk = realCompareEqual(&roundCap, &roundRef);

    if(!magOk || !angOk) {
      char bc[240], br[240];
      realToString(magOk ? &thCap : &magCap, bc);
      realToString(magOk ? &thRef : &magRef, br);
      printf("\npolar-cap probe %u (%s, %s): magOk=%d angOk=%d cap=%s ref=%s\n",
             i, probes[i][0], probes[i][1], (int)magOk, (int)angOk, bc, br);
      abortTest();
      return;
    }
  }
}

void covDecimalDisplay(uint16_t which) {
  static const struct {
    bool_t dms;
    bool_t tdm24;
    const char *source;
    const char *expected;
  } probes[] = {
    {true,  true,  "Infinity",                                      " " STD_INFINITY STD_DEGREE},
    {true,  true,  "-Infinity",                                     "-" STD_INFINITY STD_DEGREE},
    {true,  true,  "NaN",                                           "NaN" STD_DEGREE},
    {true,  true,  "12.5",                                          NULL},
    {false, true,  "3599.9999999999999995",                         " 1:00:00"},
    {false, false, "43199.99999999999995",                          " 12:00:00p.m."},
    {false, true,  "Infinity",                                      "Infinity"},
    {false, true,  "-Infinity",                                     "-Infinity"},
    {false, true,  "NaN",                                           "NaN"},
  };

  if(which >= nbrOfElements(probes)) {
    abortTest();
    return;
  }

  const uint8_t savedDisplayFormat = displayFormat;
  const uint8_t savedDisplayFormatDigits = displayFormatDigits;
  const uint8_t savedTimeDisplayFormatDigits = timeDisplayFormatDigits;
  const bool_t savedTdm24 = getSystemFlag(FLAG_TDM24);
  char actual[200], expected[200];

  displayFormat = DF_ALL;
  displayFormatDigits = 0;
  timeDisplayFormatDigits = 0;
  forceSystemFlag(FLAG_TDM24, probes[which].tdm24);

  if(probes[which].dms) {
    real34_t angle;
    stringToReal34(probes[which].source, &angle);
    angle34ToDisplayString2(&angle, amDMS, actual, 34, !LIMITEXP, FRONTSPACE, NOIRFRAC);
    if(probes[which].expected == NULL) {
      char radix[4];
      if(RADIX34_MARK_STRING[1] != 1) {
        strcpy(radix, RADIX34_MARK_STRING);
      }
      else {
        radix[0] = RADIX34_MARK_STRING[0];
        radix[1] = 0;
      }
      sprintf(expected, " 12%s30%s 0%s00%s", STD_DEGREE, STD_RIGHT_SINGLE_QUOTE, radix, STD_RIGHT_DOUBLE_QUOTE);
    }
    else {
      strcpy(expected, probes[which].expected);
    }
  }
  else {
    reallocateRegister(REGISTER_X, dtTime, 0, amNone);
    stringToReal34(probes[which].source, REGISTER_REAL34_DATA(REGISTER_X));
    timeToDisplayString(REGISTER_X, actual, false);
    strcpy(expected, probes[which].expected);
  }

  displayFormat = savedDisplayFormat;
  displayFormatDigits = savedDisplayFormatDigits;
  timeDisplayFormatDigits = savedTimeDisplayFormatDigits;
  forceSystemFlag(FLAG_TDM24, savedTdm24);

  if(strcmp(actual, expected) != 0) {
    printf("\ndecimal-display probe %u: actual=|%s| expected=|%s|\n", which, actual, expected);
    abortTest();
  }
}

void covExpFixedTag(uint16_t which) {
  // The expFixed step is a dedicated tag nibble (bits 5-8), separate from the angle bits and the Polar bit. This checks the encoding round-trip and the off sentinel,
  // and that the step never reaches the angle bits or clears the Polar bit: the overloaded bit 4 it replaces printed a stray angle on a result (the "1.476 k degree" fault).
  static const struct {
    const char *value;
    int16_t     step;
    bool_t      complex;
  } probes[] = {
    {"123",     -8, false}, {"123",     -7, false}, {"123",     -1, false}, {"123",      0, false}, {"123",      7, false},
    {"1500000",  1, false}, {"1500000",  2, false}, {"1500000", -2, false},
    {"3",        3, true  }, {"3",       -3, true  }, {"3",        0, true  },
  };
  if(which >= nbrOfElements(probes)) {
    abortTest();
    return;
  }
  const int16_t step = probes[which].step;

  if(probes[which].complex) {
    reallocateRegister(REGISTER_X, dtComplex34, 0, amDegree);
    stringToReal34(probes[which].value, REGISTER_REAL34_DATA(REGISTER_X));
    setComplexRegisterPolarMode(REGISTER_X, amPolar);
    setRegisterExpStep(REGISTER_X, step);
    if(getComplexRegisterPolarMode(REGISTER_X) != amPolar || getComplexRegisterAngularMode(REGISTER_X) != amDegree || getRegisterExpStep(REGISTER_X) != step) {
      printf("\nexpFixed probe %u complex: polar=%u angle=%u step=%d\n", which, (unsigned)getComplexRegisterPolarMode(REGISTER_X), (unsigned)getComplexRegisterAngularMode(REGISTER_X), (int)getRegisterExpStep(REGISTER_X));
      abortTest();
      return;
    }
    setComplexRegisterAngularMode(REGISTER_X, amRadian);                                      // changing the angle keeps the step, as it keeps the Polar bit
    if(getRegisterExpStep(REGISTER_X) != step) {
      abortTest();
      return;
    }
  }
  else {
    reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    stringToReal34(probes[which].value, REGISTER_REAL34_DATA(REGISTER_X));
    setRegisterExpStep(REGISTER_X, step);
    if(getRegisterAngularMode(REGISTER_X) != amNone || getRegisterExpStep(REGISTER_X) != step || getRegisterExpFixed(REGISTER_X) != (step != EXP_STEP_OFF)) {
      printf("\nexpFixed probe %u real (%s step %d): angle=%u step=%d fixed=%d\n", which, probes[which].value, (int)step, (unsigned)getRegisterAngularMode(REGISTER_X), (int)getRegisterExpStep(REGISTER_X), (int)getRegisterExpFixed(REGISTER_X));
      abortTest();
      return;
    }
  }
}

void covExpFixedKey(uint16_t which) {
  // One press of ←ENG or ENG→ on a complex number. A step whose digits do not fit the line beside TE leaves the tag off, however far apart the two parts are, and a
  // Polar complex takes the step from its magnitude alone. The value is the same after every press.
  static const struct {
    const char *re;
    const char *im;
    bool_t      polar;
    bool_t      left;
    int16_t     step;
  } probes[] = {
    {"1.5", "2.5",            false, true,   1          }, {"1.5", "2.5",           false, false, -1          },
    {"1.5", "1.234567e-15",   false, true,  EXP_STEP_OFF}, {"1.5", "-1.234567e21",  false, true,  EXP_STEP_OFF},
    {"1.5", "1.234567e-34",   false, true,  EXP_STEP_OFF}, {"1.5", "1.234567e40",   false, false, EXP_STEP_OFF},
    {"1.5", "1.234567e-155",  false, true,  EXP_STEP_OFF}, {"1.5", "1.234567e155",  false, true,  EXP_STEP_OFF},
    {"1.5", "1.234567e-6000", false, false, EXP_STEP_OFF}, {"1.5", "1.234567e6000", false, true,  EXP_STEP_OFF},
    {"1.5", "1.234567e-60",   true,  true,   1          },
  };
  real34_t re, im;

  if(which >= nbrOfElements(probes)) {
    abortTest();
    return;
  }

  stringToReal34(probes[which].re, &re);
  stringToReal34(probes[which].im, &im);
  reallocateRegister(REGISTER_X, dtComplex34, 0, amNone);
  real34Copy(&re, REGISTER_REAL34_DATA(REGISTER_X));
  real34Copy(&im, REGISTER_IMAG34_DATA(REGISTER_X));
  if(probes[which].polar) {
    setComplexRegisterPolarMode(REGISTER_X, amPolar);
  }

  if(probes[which].left) {
    fnEngExpLeft(NOPARAM);
  }
  else {
    fnEngExpRight(NOPARAM);
  }

  if(getRegisterExpStep(REGISTER_X) != probes[which].step || !real34CompareEqual(REGISTER_REAL34_DATA(REGISTER_X), &re) || !real34CompareEqual(REGISTER_IMAG34_DATA(REGISTER_X), &im)) {
    printf("\nexpFixed key probe %u (%s, %s): step=%d expected=%d\n", which, probes[which].re, probes[which].im, (int)getRegisterExpStep(REGISTER_X), (int)probes[which].step);
    abortTest();
  }
}

void covBinaryPrefix(uint16_t which) {
  // Formatting a real under PFX with 1024ⁿ set leaves the real as it was, on the IRFRAC route, with a fixed exponent and on the plain route. ROUND then takes the
  // number shown: the value over 1024^step at 13 digits, the fixed view of PFX 3, times 1024^step. A step without a binary prefix shows the ten exponent.
  static const struct {
    const char *value;
    bool_t      irfrac;
    int16_t     step;
    const char *rounded;
  } probes[] = {
    {"1024.512", true, EXP_STEP_OFF, "1025.024"}, {"-2048.256", true, EXP_STEP_OFF, "-2048"},
    {"1500000", false, 3, "1499999.999999766167552"}, {"1500000", false, 1, "1500000"}, {"1500000", false, EXP_STEP_OFF, "1500512.256"},
    {"5", false, 1, "5"}, {"-1500000", false, 3, "-1499999.999999766167552"}, {"1500", false, -1, "1500"}, {"1500000", false, 6, "1500000"},
    {"2048.5", true, EXP_STEP_OFF, "2048.5"},
  };

  if(which >= nbrOfElements(probes)) {
    abortTest();
    return;
  }

  const uint8_t savedDisplayFormat = displayFormat;
  const uint8_t savedDisplayFormatDigits = displayFormatDigits;
  const bool_t saved2To10 = getSystemFlag(FLAG_2TO10);
  const bool_t savedIrfrac = getSystemFlag(FLAG_IRFRAC);
  const uint32_t savedDenMax = denMax;
  real34_t before;

  displayFormat = DF_UN;
  displayFormatDigits = 3;
  denMax = 64;                                                    // 1024.512 is no fraction, and 1000.5 is one
  forceSystemFlag(FLAG_2TO10, true);
  forceSystemFlag(FLAG_IRFRAC, probes[which].irfrac);

  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  stringToReal34(probes[which].value, REGISTER_REAL34_DATA(REGISTER_X));
  real34Copy(REGISTER_REAL34_DATA(REGISTER_X), &before);
  if(probes[which].step != EXP_STEP_OFF) {
    setRegisterExpStep(REGISTER_X, probes[which].step);
  }
  real34ToDisplayString(REGISTER_REAL34_DATA(REGISTER_X), getRegisterTag(REGISTER_X), tmpString, &numericFont, SCREEN_WIDTH, NUMBER_OF_DISPLAY_DIGITS, LIMITEXP, FRONTSPACE, FULLIRFRAC);
  const bool_t unchanged = real34CompareEqual(REGISTER_REAL34_DATA(REGISTER_X), &before);
  temporaryInformation = TI_NO_INFO;
  fnRound(0);

  displayFormat = savedDisplayFormat;
  displayFormatDigits = savedDisplayFormatDigits;
  forceSystemFlag(FLAG_2TO10, saved2To10);
  forceSystemFlag(FLAG_IRFRAC, savedIrfrac);
  denMax = savedDenMax;

  stringToReal34(probes[which].rounded, &before);
  if(!unchanged || !real34CompareEqual(REGISTER_REAL34_DATA(REGISTER_X), &before)) {
    char actual[60];
    real34ToString(REGISTER_REAL34_DATA(REGISTER_X), actual);
    printf("\nbinary-prefix probe %u: %s is %s after formatting, and ROUND gives %s\n", which, probes[which].value, unchanged ? "unchanged" : "changed", actual);
    abortTest();
  }
}

void covScreenFma(uint16_t unusedButMandatoryParameter) {
  real_t factor1, factor2, term;
  real34_t result;
  angularMode_t angle;

  if(!registerFMA(REGISTER_X, &factor1, &factor2, &term, &result, &angle, &ctxtReal34)) {
    abortTest();
    return;
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, angle);
  real34Copy(&result, REGISTER_REAL34_DATA(REGISTER_X));
}

void covPrinterNumber(uint16_t unusedButMandatoryParameter) {
  const dataType_t dataType = getRegisterDataType(REGISTER_X);
  if(dataType != dtReal34 && dataType != dtComplex34 && dataType != dtComplex34Matrix) {
    abortTest();
    return;
  }

  char formatted[160];
  const uint8_t savedDisplayFormat = displayFormat;
  const uint8_t savedDisplayFormatDigits = displayFormatDigits;
  const bool_t savedTemporaryFlagPolar = temporaryFlagPolar;
  const uint16_t savedTemporaryInformation = temporaryInformation;
  displayFormat = (unusedButMandatoryParameter >> 4) & 15;                           // FARG: 1 for polar, 2 for a real in 11 characters, 16 times the display format, 256 times its digits
  displayFormatDigits = unusedButMandatoryParameter >> 8;
  temporaryInformation = TI_NO_INFO;
  if(dataType == dtReal34) {
    printerReal34ToStringForTest(REGISTER_REAL34_DATA(REGISTER_X), formatted, (unusedButMandatoryParameter & 2) != 0 ? 11 : 17);
  }
  else if(dataType == dtComplex34) {
    printerComplex34ToStringForTest(REGISTER_REAL34_DATA(REGISTER_X), REGISTER_IMAG34_DATA(REGISTER_X),
                                   currentAngularMode, (unusedButMandatoryParameter & 1) != 0, formatted);
  }
  else {
    const complex34_t *element = REGISTER_COMPLEX34_MATRIX_ELEMENTS(REGISTER_X);
    printerComplex34ToStringForTest(VARIABLE_REAL34_DATA(element), VARIABLE_IMAG34_DATA(element),
                                   currentAngularMode, (unusedButMandatoryParameter & 1) != 0, formatted);
  }
  displayFormat = savedDisplayFormat;
  displayFormatDigits = savedDisplayFormatDigits;
  temporaryFlagPolar = savedTemporaryFlagPolar;
  temporaryInformation = savedTemporaryInformation;

  reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(stringByteLength(formatted) + 1), amNone);
  strcpy(REGISTER_STRING_DATA(REGISTER_X), formatted);
}

void covScreenPolar(uint16_t options) {
  const dataType_t dataType = getRegisterDataType(REGISTER_X);
  if(dataType != dtComplex34 && dataType != dtReal34Matrix) {
    abortTest();
    return;
  }

  const uint8_t savedDisplayFormat = displayFormat;
  const uint8_t savedDisplayFormatDigits = displayFormatDigits;
  const uint16_t savedTemporaryInformation = temporaryInformation;
  displayFormat = (options >> 4) & 15;                                               // FARG: 1 for the stack line, 16 times the display format, 256 times its digits
  displayFormatDigits = options >> 8;
  temporaryInformation = TI_NO_INFO;
  if(dataType == dtComplex34 && (options & 1)) {
    complex34ToDisplayString(REGISTER_COMPLEX34_DATA(REGISTER_X), tmpString, &numericFont, SCREEN_WIDTH, NUMBER_OF_DISPLAY_DIGITS, LIMITEXP, FRONTSPACE, FULLIRFRAC, currentAngularMode, true, EXP_STEP_OFF);
  }
  else if(dataType == dtComplex34) {                                                 // the format of the register browser
    complex34ToDisplayString(REGISTER_COMPLEX34_DATA(REGISTER_X), tmpString, &standardFont, SCREEN_WIDTH, 34, !LIMITEXP, !FRONTSPACE, LIMITIRFRAC, currentAngularMode, true, EXP_STEP_OFF);
  }
  else {
    setVectorRegisterPolarMode(REGISTER_X, amPolar);
    setVectorRegisterAngularMode(REGISTER_X, currentAngularMode);
    vectorToDisplayString(REGISTER_X, tmpString);
  }
  displayFormat = savedDisplayFormat;
  displayFormatDigits = savedDisplayFormatDigits;
  temporaryInformation = savedTemporaryInformation;

  reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(stringByteLength(tmpString) + 1), amNone);
  strcpy(REGISTER_STRING_DATA(REGISTER_X), tmpString);
}

void covRegParam(uint16_t options) {
  const uint8_t savedLocalCount = currentNumberOfLocalRegisters;
  bool_t negative = false;
  uint16_t start = 0, number = 0, destination = 0;

  currentNumberOfLocalRegisters = options >> 2;
  const uint8_t error = getRegParam((options & 1) ? &negative : NULL, &start, &number, (options & 2) ? &destination : NULL);
  currentNumberOfLocalRegisters = savedLocalCount;

  reallocateRegister(REGISTER_T, dtReal34, 0, amNone);
  reallocateRegister(REGISTER_Z, dtReal34, 0, amNone);
  reallocateRegister(REGISTER_Y, dtReal34, 0, amNone);
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  uInt32ToReal34(negative, REGISTER_REAL34_DATA(REGISTER_T));
  uInt32ToReal34(start, REGISTER_REAL34_DATA(REGISTER_Z));
  uInt32ToReal34(number, REGISTER_REAL34_DATA(REGISTER_Y));
  uInt32ToReal34(destination, REGISTER_REAL34_DATA(REGISTER_X));
  lastErrorCode = error;
}

void covIndirectRegParam(uint16_t localCount) {
  const uint8_t savedLocalCount = currentNumberOfLocalRegisters;

  currentNumberOfLocalRegisters = localCount;
  const int16_t result = indirectAddressing(REGISTER_X, INDPM_REGISTER, 0, 99, false);
  const uint8_t error = lastErrorCode;
  currentNumberOfLocalRegisters = savedLocalCount;

  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(result, REGISTER_REAL34_DATA(REGISTER_X));
  lastErrorCode = error;
}

void covRestoreWeekRule(uint16_t unusedButMandatoryParameter) {
  // A state file supplies the two days of the week rule, which index nameOfWday_en[] when the rule is displayed. A day outside 1 to 7 must come back as the ISO day
  // (1 or 4), a day inside it unchanged. Each pair is saved as it is in memory, so the file contains the value under test.
  const uint8_t rule[][2] = { {7, 6}, {0, 0}, {8, 8}, {200, 9}, {255, 255} };
  const uint8_t expected[][2] = { {7, 6}, {1, 4}, {1, 4}, {1, 4}, {1, 4} };
  const uint8_t savedDay = firstDayOfWeek, savedYearDay = firstWeekOfYearDay;
  bool_t correct = true;

  for(uint16_t i = 0; i < nbrOfElements(rule); i++) {
    firstDayOfWeek     = rule[i][0];
    firstWeekOfYearDay = rule[i][1];
    fnSave(SM_STATE_SAVE);
    fnLoad(LM_STATE_LOAD);
    correct = correct && firstDayOfWeek == expected[i][0] && firstWeekOfYearDay == expected[i][1];
  }
  firstDayOfWeek     = savedDay;
  firstWeekOfYearDay = savedYearDay;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covLoadPgm(uint16_t unusedButMandatoryParameter) {
  // Build and import seven labelled RPN programs: S = X^2 - 4 (root at X=2, derivative 2X) for the solver / differentiator / integrator / real summation,
  // T = X^2 (which returns a long integer for a long-integer counter) for the indexed summation, and M = X^2 behind a leading MVAR "A" so the interactive
  // integrator accepts it (fnIntegrateErrCov FARG=3). U, W and QV exercise a cancellation-sensitive sum, a range-sensitive product and mixed real/complex terms.
  // All reach the execProgram branches the formula corpus cannot.
  // Bytes: LBL name / [MVAR name] / X^2 / [literal 4 / SUB] / END.
  static const uint8_t pgmS[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'S',            // LBL "S"
    ITM_SQUARE,                                        // X^2
    ITM_LITERAL, STRING_REAL34, 1, '4',                // 4
    ITM_SUB,                                           // X^2 - 4
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff), // END
  };
  static const uint8_t pgmT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'T',            // LBL "T"
    ITM_SQUARE,                                        // X^2
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff), // END
  };
  static const uint8_t pgmM[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'M',            // LBL "M"
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'A', // MVAR "A"
    ITM_SQUARE,                                        // X^2
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff), // END
  };
  static const uint8_t pgmU[] = {                       // U: 1E100*(2-X) + 1-(X-2)^2, giving 1E100, 1, -1E100 at X=1,2,3
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'U',
    ITM_LITERAL, STRING_REAL34, 1, '2',
    ITM_SUB,
    ITM_CHS,
    ITM_LITERAL, STRING_REAL34, 5, '1', 'E', '1', '0', '0',
    ITM_MULT,
    ITM_XexY,
    ITM_LITERAL, STRING_REAL34, 1, '2',
    ITM_SUB,
    ITM_SQUARE,
    ITM_LITERAL, STRING_REAL34, 1, '1',
    ITM_SUB,
    ITM_CHS,
    ITM_ADD,
    ITM_RTN,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmW[] = {                       // W: 1E-6000 for negative X, 1E6000 otherwise
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'W',
    (uint8_t)((ITM_XLEM0 >> 8) | 0x80), (uint8_t)(ITM_XLEM0 & 0xff),
    ITM_GTO, STRING_LABEL_VARIABLE, 2, 'W', 'S',
    ITM_LITERAL, STRING_REAL34, 6, '1', 'E', '6', '0', '0', '0',
    ITM_RTN,
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'W', 'S',
    ITM_LITERAL, STRING_REAL34, 7, '1', 'E', '-', '6', '0', '0', '0',
    ITM_RTN,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmV[] = {                       // QV: 3+4i at X=1, then the real value 2
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'Q', 'V',
    ITM_LITERAL, STRING_REAL34, 1, '1',
    ITM_SUB,
    ITM_XEQUP0,
    ITM_GTO, STRING_LABEL_VARIABLE, 3, 'Q', 'V', 'C',
    ITM_LITERAL, STRING_REAL34, 1, '2',
    ITM_RTN,
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'Q', 'V', 'C',
    ITM_LITERAL, STRING_REAL34, 1, '3',
    ITM_LITERAL, STRING_REAL34, 1, '4',
    (uint8_t)((ITM_CC >> 8) | 0x80), (uint8_t)(ITM_CC & 0xff),
    ITM_RTN,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmC[] = {                       // WC: W's two factors converted to complex values on the real axis
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'W', 'C',
    (uint8_t)((ITM_XLEM0 >> 8) | 0x80), (uint8_t)(ITM_XLEM0 & 0xff),
    ITM_GTO, STRING_LABEL_VARIABLE, 3, 'W', 'C', 'S',
    ITM_LITERAL, STRING_REAL34, 6, '1', 'E', '6', '0', '0', '0',
    ITM_LITERAL, STRING_REAL34, 1, '0',
    (uint8_t)((ITM_REtoCX >> 8) | 0x80), (uint8_t)(ITM_REtoCX & 0xff),
    ITM_RTN,
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'W', 'C', 'S',
    ITM_LITERAL, STRING_REAL34, 7, '1', 'E', '-', '6', '0', '0', '0',
    ITM_LITERAL, STRING_REAL34, 1, '0',
    (uint8_t)((ITM_REtoCX >> 8) | 0x80), (uint8_t)(ITM_REtoCX & 0xff),
    ITM_RTN,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  covWriteAndLoadPgm(pgmS, sizeof(pgmS));
  covWriteAndLoadPgm(pgmT, sizeof(pgmT));
  covWriteAndLoadPgm(pgmU, sizeof(pgmU));
  covWriteAndLoadPgm(pgmW, sizeof(pgmW));
  covWriteAndLoadPgm(pgmV, sizeof(pgmV));
  covWriteAndLoadPgm(pgmC, sizeof(pgmC));
  covWriteAndLoadPgm(pgmM, sizeof(pgmM));
}

void covNamedVariableCache(uint16_t unusedButMandatoryParameter) {
  // findNamedVariable() keeps the indices of its last two scan hits and trusts one only after re-matching its stored name, so a lookup stays correct across
  // creates, deletes that compact the list, and re-creates, with the cache warm at every step. Identity is asserted through a value stored in each variable.
  uint16_t before = numberOfNamedVariables;
  calcRegister_t cva = findOrAllocateNamedVariable("cva");
  calcRegister_t cvb = findOrAllocateNamedVariable("cvb");
  calcRegister_t cvc = findOrAllocateNamedVariable("cvc");
  if(cva == INVALID_VARIABLE || cvb == INVALID_VARIABLE || cvc == INVALID_VARIABLE || numberOfNamedVariables != before + 3) {
    printf("\ncache-cov 1 create: cva=%d cvb=%d cvc=%d vars %d->%d\n", (int)cva, (int)cvb, (int)cvc, (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }
  int32ToReal34(101, REGISTER_REAL34_DATA(cva));
  int32ToReal34(102, REGISTER_REAL34_DATA(cvb));
  int32ToReal34(103, REGISTER_REAL34_DATA(cvc));

  // Repeated and alternating lookups return the same register every time; a third name in rotation must not disturb the other two.
  for(int i = 0; i < 4; i++) {
    if(findNamedVariable("cva") != cva || findNamedVariable("cvb") != cvb || findNamedVariable("cvc") != cvc || findNamedVariable("cva") != cva) {
      printf("\ncache-cov 2 rotation %d: find returned a different register for an unchanged name\n", i);
      abortTest();
      return;
    }
  }

  // Delete the middle variable with lookups warm on all three: the deleted name must miss, the survivors must follow the compaction, values prove identity.
  fnDeleteVariable(cvb);
  calcRegister_t cvaAfter = findNamedVariable("cva");
  calcRegister_t cvcAfter = findNamedVariable("cvc");
  if(findNamedVariable("cvb") != INVALID_VARIABLE || cvaAfter == INVALID_VARIABLE || cvcAfter == INVALID_VARIABLE
      || real34ToInt32(REGISTER_REAL34_DATA(cvaAfter)) != 101 || real34ToInt32(REGISTER_REAL34_DATA(cvcAfter)) != 103
      || numberOfNamedVariables != before + 2) {
    printf("\ncache-cov 3 after delete: cvb=%d cva=%d cvc=%d vars %d->%d (cvb gone, survivors keep their values)\n",
           (int)findNamedVariable("cvb"), (int)cvaAfter, (int)cvcAfter, (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // Re-create the deleted name: a fresh register, zeroed, and the survivors still resolve to their own values.
  calcRegister_t cvbNew = findOrAllocateNamedVariable("cvb");
  if(cvbNew == INVALID_VARIABLE || real34ToInt32(REGISTER_REAL34_DATA(cvbNew)) != 0
      || findNamedVariable("cva") != cvaAfter || findNamedVariable("cvc") != cvcAfter || numberOfNamedVariables != before + 3) {
    printf("\ncache-cov 4 re-create: cvbNew=%d cva=%d cvc=%d vars %d->%d (cvb zeroed, survivors unchanged)\n",
           (int)cvbNew, (int)findNamedVariable("cva"), (int)findNamedVariable("cvc"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // A folded spelling and the stored spelling alternate onto the same variable.
  calcRegister_t sub = findOrAllocateNamedVariable(STD_SUB_c "vd");
  if(sub == INVALID_VARIABLE || findNamedVariable("cvd") != sub || findNamedVariable(STD_SUB_c "vd") != sub || findNamedVariable("cvd") != sub) {
    printf("\ncache-cov 5 folded alternation: sub=%d plain=%d (both spellings must reach one variable)\n", (int)sub, (int)findNamedVariable("cvd"));
    abortTest();
    return;
  }

  // Delete the tail variable with the cache warm on it: its name must miss, and the survivors must be unaffected.
  fnDeleteVariable(sub);
  if(findNamedVariable("cvd") != INVALID_VARIABLE || findNamedVariable(STD_SUB_c "vd") != INVALID_VARIABLE
      || findNamedVariable("cva") != cvaAfter || findNamedVariable("cvc") != cvcAfter || findNamedVariable("cvb") != cvbNew
      || numberOfNamedVariables != before + 3) {
    printf("\ncache-cov 6 delete tail: find(cvd)=%d find(sub-c vd)=%d vars %d->%d (both spellings of the deleted tail must miss)\n",
           (int)findNamedVariable("cvd"), (int)findNamedVariable(STD_SUB_c "vd"), (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }

  // Re-use of the freed index by a different name: the deleted name must still miss, and the new name must own that index alone.
  calcRegister_t cve = findOrAllocateNamedVariable("cve");
  int32ToReal34(105, REGISTER_REAL34_DATA(cve));
  if(cve != sub || findNamedVariable("cvd") != INVALID_VARIABLE || findNamedVariable("cve") != cve
      || real34ToInt32(REGISTER_REAL34_DATA(findNamedVariable("cve"))) != 105) {
    printf("\ncache-cov 7 index re-use: cve=%d (freed index %d), find(cvd)=%d find(cve)=%d (cvd must not answer with cve's register)\n",
           (int)cve, (int)sub, (int)findNamedVariable("cvd"), (int)findNamedVariable("cve"));
    abortTest();
    return;
  }

  const char *cacheCovCleanup[] = {"cva", "cvb", "cvc", "cve"};
  for(unsigned int i = 0; i < nbrOfElements(cacheCovCleanup); i++) {
    calcRegister_t regist = findNamedVariable(cacheCovCleanup[i]);
    if(regist == INVALID_VARIABLE) {
      printf("\ncache-cov cleanup: %u not found\n", i);
      abortTest();
      return;
    }
    fnDeleteVariable(regist);
  }
  if(numberOfNamedVariables != before) {
    printf("\ncache-cov cleanup: vars %d->%d (must return to the start count)\n", (int)before, (int)numberOfNamedVariables);
    abortTest();
    return;
  }
}

void covExportLongLiteral(uint16_t unusedButMandatoryParameter) {
  // XPORTP decodes each step into tmpString and writes it to the listing as RTF. The steps are the longest a program can contain: an integer of 255 digits, 763 bytes with a
  // 2 byte separator after every digit, a real with an exponent of 253 digits and a text of 127 superscript letters, 20 bytes each as RTF. The listing must be written
  // without an error, and the bytes after the 2560 of tmpString must be unchanged.
  static uint8_t pgm[8 + 3 + 255 + 2] = { ITM_LBL, STRING_LABEL_VARIABLE, 5, 'X', 'P', 'L', 'I', 'T', ITM_LITERAL };
  const uint8_t type[] = {STRING_LONG_INTEGER, STRING_REAL34, STRING_LABEL_VARIABLE};
  const uint8_t length[] = {255, 255, 254};
  const uint16_t literalAt = 11, guardLength = 4096;
  const uint8_t savedGrouping = grpGroupingLeft;
  const uint16_t savedGap = gapItemLeft;
  char *savedTmpString = tmpString;
  bool_t correct = true;

  tmpString = malloc(TMP_STR_LENGTH + guardLength);
  memset(tmpString + TMP_STR_LENGTH, 0x5A, guardLength);
  for(uint16_t i = 0; i < nbrOfElements(type); i++) {
    pgm[literalAt - 2] = type[i];
    pgm[literalAt - 1] = length[i];
    memset(pgm + literalAt, i == 0 ? '7' : '5', length[i]);
    if(type[i] == STRING_REAL34) {
      pgm[literalAt]     = '1';
      pgm[literalAt + 1] = 'e';
    }
    for(uint16_t k = 0; type[i] == STRING_LABEL_VARIABLE && k < length[i]; k += 2) {
      xcopy(pgm + literalAt + k, STD_SUP_a, 2);
    }
    pgm[literalAt + length[i]]     = (uint8_t)((ITM_END >> 8) | 0x80);
    pgm[literalAt + length[i] + 1] = (uint8_t)(ITM_END & 0xff);
    covWriteAndLoadPgm(pgm, literalAt + length[i] + 2);
    for(uint8_t width = 1; width <= 2; width++) {
      const calcRegister_t label = findNamedLabel("XPLIT", GLOBAL_LABELS);

      grpGroupingLeft = width;
      gapItemLeft = ITM_SPACE_PUNCTUATION;
      lastErrorCode = ERROR_NONE;
      fnExportProgram(label);
      correct = correct && label != INVALID_VARIABLE && lastErrorCode == ERROR_NONE;
    }
    fnClPAll(CONFIRMED);
  }
  for(uint16_t k = 0; k < guardLength; k++) {
    correct = correct && (uint8_t)tmpString[TMP_STR_LENGTH + k] == 0x5A;
  }
  free(tmpString);
  tmpString = savedTmpString;
  grpGroupingLeft = savedGrouping;
  gapItemLeft = savedGap;
  lastErrorCode = ERROR_NONE;
  temporaryInformation = TI_NO_INFO;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
}

void covLoadPgmLongLabel(uint16_t unusedButMandatoryParameter) {
  // A program file can claim a label name longer than the calculator can produce (TAM caps a name at 7 glyphs
  // of at most 2 bytes, MAX_LABEL_NAME_LENGTH in defines.h); fnLoadProgram screens the file in a first pass,
  // before loading anything, and refuses it with ERROR_INVALID_CORRUPTED_DATA. Load a file whose global label
  // name claims 20 bytes and one whose named local label claims 20 bytes: both must be refused with the error
  // set, no label registered, and program memory untouched (the screen runs before the load, so there is
  // nothing to roll back). Then check the screen's step walk does not false-positive: a program with a
  // legitimate 20-byte alpha string literal must load, and so must a full-length 14-byte label name.
  static const uint8_t pgmBadGlobal[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 20, 'A','B','C','D','E','F','G','H','I','J','K','L','M','N','O','P','Q','R','S','T',
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmBadLocal[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'V',
    ITM_LBL, LOCAL_LABEL_VARIABLE, 20, 'a','b','c','d','e','f','g','h','i','j','k','l','m','n','o','p','q','r','s','t',
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmStrLiteral[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'U',
    ITM_LITERAL, STRING_LABEL_VARIABLE, 20, 'a','b','c','d','e','f','g','h','i','j','k','l','m','n','o','p','q','r','s','t',
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  // Bypass regression: the screen must refuse a non-item opcode (here
  // LAST_ITEM itself) rather than quit silently, because the in-memory
  // walker decodes it as a zero-parameter step and would register the
  // overlong label hidden behind it.
  static const uint8_t pgmBadOpcode[] = {
    (uint8_t)((LAST_ITEM >> 8) | 0x80), (uint8_t)(LAST_ITEM & 0xff),
    ITM_LBL, STRING_LABEL_VARIABLE, 20, 'A','B','C','D','E','F','G','H','I','J','K','L','M','N','O','P','Q','R','S','T',
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmMaxName[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 14, 'W','X','Y','Z','W','X','Y','Z','W','X','Y','Z','W','X',
    ITM_LITERAL, 1 /* BINARY_SHORT_INTEGER */, 2, 0,0,0,0,0,0,0,0, // fixed-tail literal through the screen
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  uint16_t labelsBefore = numberOfLabels;
  uint8_t *firstFreeBefore = firstFreeProgramByte;

  temporaryInformation = TI_NO_INFO;
  covWriteAndLoadPgm(pgmBadGlobal, sizeof(pgmBadGlobal));
  if(lastErrorCode != ERROR_INVALID_CORRUPTED_DATA || temporaryInformation == TI_PROGRAM_LOADED
      || numberOfLabels != labelsBefore || firstFreeProgramByte != firstFreeBefore) {
    printf("\nfnLoadProgram did not cleanly refuse a program file with a 20-byte global label name\n");
    abortTest();
    return;
  }
  lastErrorCode = ERROR_NONE;

  temporaryInformation = TI_NO_INFO;
  covWriteAndLoadPgm(pgmBadLocal, sizeof(pgmBadLocal));
  if(lastErrorCode != ERROR_INVALID_CORRUPTED_DATA || temporaryInformation == TI_PROGRAM_LOADED
      || numberOfLabels != labelsBefore || firstFreeProgramByte != firstFreeBefore) {
    printf("\nfnLoadProgram did not cleanly refuse a program file with a 20-byte local label name\n");
    abortTest();
    return;
  }
  lastErrorCode = ERROR_NONE;

  temporaryInformation = TI_NO_INFO;
  covWriteAndLoadPgm(pgmBadOpcode, sizeof(pgmBadOpcode));
  if(lastErrorCode != ERROR_INVALID_CORRUPTED_DATA || temporaryInformation == TI_PROGRAM_LOADED
      || numberOfLabels != labelsBefore || firstFreeProgramByte != firstFreeBefore) {
    printf("\nfnLoadProgram did not refuse a file hiding an overlong label behind a non-item opcode\n");
    abortTest();
    return;
  }
  lastErrorCode = ERROR_NONE;

  temporaryInformation = TI_NO_INFO;
  covWriteAndLoadPgm(pgmStrLiteral, sizeof(pgmStrLiteral));
  if(temporaryInformation != TI_PROGRAM_LOADED || lastErrorCode != ERROR_NONE || numberOfLabels != labelsBefore + 1) {
    printf("\nfnLoadProgram refused a program with a legitimate 20-byte alpha string literal\n");
    abortTest();
    return;
  }

  temporaryInformation = TI_NO_INFO;
  covWriteAndLoadPgm(pgmMaxName, sizeof(pgmMaxName));
  if(temporaryInformation != TI_PROGRAM_LOADED || lastErrorCode != ERROR_NONE || numberOfLabels != labelsBefore + 2) {
    printf("\nfnLoadProgram refused a program file with a legitimate 14-byte label name\n");
    abortTest();
    return;
  }

  // A file whose declared byte count cannot possibly fit is refused before any reservation.
  temporaryInformation = TI_NO_INFO;
  FILE *f = fopen("c47programTest.bin", "wb");
  if(f == NULL) {
    abortTest();
    return;
  }
  fprintf(f, "PROGRAM_FILE_FORMAT\n0\nC47_program_file_version\n1\nPROGRAM\n100000000\n");
  fclose(f);
  fnLoadProgram(NOPARAM);
  if(lastErrorCode != ERROR_RAM_FULL || temporaryInformation == TI_PROGRAM_LOADED || numberOfLabels != labelsBefore + 2) {
    printf("\nfnLoadProgram did not refuse an impossibly large program file (EC=%d)\n", (int)lastErrorCode);
    abortTest();
    return;
  }
  lastErrorCode = ERROR_NONE;
}

void covLoadStateLongLabel(uint16_t unusedButMandatoryParameter) {
  // The state loaders (LOAD, LOADP, LOADST) apply the PROGRAMS section in
  // place, so doLoad screens program memory after the restore and, on an
  // over-long label name, clears the program area and raises
  // ERROR_INVALID_CORRUPTED_DATA. Build the corrupt state file honestly: load
  // a valid program with a full-length name, bump its length byte in program
  // memory past the limit, save the state, clear programs, and load the state
  // back. The load must end with the error set and an empty program area.
  // The six ITM_NULL padding steps keep the corrupted step decodable: the
  // inflated length swallows exactly the padding, so the walk lands on the
  // RTN and the overlong label registers instead of truncating the scan -
  // the dangerous case the screen exists for.
  static const uint8_t pgmVictim[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 14, 'S','T','A','T','E','B','A','D','L','B','L','X','Y','Z',
    0, 0, 0, 0, 0, 0,
    ITM_RTN,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  covWriteAndLoadPgm(pgmVictim, sizeof(pgmVictim));
  // The loader appended the victim, so its bytes end at firstFreeProgramByte;
  // the label's claimed-length byte is at offset 2 of the program.
  uint8_t *lengthByte = firstFreeProgramByte - sizeof(pgmVictim) + 2;
  if(temporaryInformation != TI_PROGRAM_LOADED || *lengthByte != 14) {
    printf("\ncovLoadStateLongLabel could not stage its victim program\n");
    abortTest();
    return;
  }
  *lengthByte = 20; // corrupt the claimed name length in program memory

  fnSave(SM_MANUAL_SAVE);
  fnClPAll(CONFIRMED);
  lastErrorCode = ERROR_NONE;

  fnLoad(LM_PROGRAMS);
  if(lastErrorCode != ERROR_INVALID_CORRUPTED_DATA || numberOfLabels != 0) {
    printf("\nfnLoad(LM_PROGRAMS) did not refuse a state file with a corrupt label name (EC=%u, labels=%u)\n",
           lastErrorCode, numberOfLabels);
    abortTest();
    return;
  }
  lastErrorCode = ERROR_NONE;
}

void covProgramFlow(uint16_t which) {
  // Drive the program flow-control engine (lblGtoXeq.c) and program clearing
  // (manage.c): a cross-program subroutine call and return, a forward GTO over a
  // dead step, an unresolved XEQ, clearing one program and all programs, a
  // step-number goto, the top-routine check, and a literal of each string-encoded
  // type. Named global labels are encoded like covLoadPgm; each program ends with
  // END.
  static const uint8_t pgmQ[] = {                          // Q: X -> X + 10, return
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'Q',
    ITM_LITERAL, STRING_REAL34, 2, '1', '0',
    ITM_ADD,
    ITM_RTN,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmP[] = {                          // P: 5, XEQ Q -> 15
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'P',
    ITM_LITERAL, STRING_REAL34, 1, '5',
    ITM_XEQ, STRING_LABEL_VARIABLE, 1, 'Q',
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmG[] = {                          // G: 7, GTO H, (dead 999), H: 3, + -> 10
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'G',
    ITM_LITERAL, STRING_REAL34, 1, '7',
    ITM_GTO, STRING_LABEL_VARIABLE, 1, 'H',
    ITM_LITERAL, STRING_REAL34, 3, '9', '9', '9',
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'H',
    ITM_LITERAL, STRING_REAL34, 1, '3',
    ITM_ADD,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmE[] = {                          // E: XEQ Z (undefined) -> label not found
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'E',
    ITM_XEQ, STRING_LABEL_VARIABLE, 1, 'Z',
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmC[] = {                          // C: trivial program to clear
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'C',
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  static const uint8_t pgmF[] = {                          // F: FORTOP compares squared complex magnitudes that differ at coefficient position 69
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'F',
    ITM_LITERAL, STRING_REAL34, 1, '0',                    // R01 counts body executions
    ITM_STO, 1,
    ITM_LITERAL, STRING_COMPLEX34, 8, '1', '+', 'i', '1', 'e', '-', '3', '4', // start: |z|^2 = 1 + 1E-68
    ITM_LITERAL, STRING_COMPLEX34, 4, '1', '+', 'i', '0',                    // end:   |z|^2 = 1
    ITM_LITERAL, STRING_COMPLEX34, 4, '1', '+', 'i', '0',                    // step
    (uint8_t)((ITM_FORTOP >> 8) | 0x80), (uint8_t)(ITM_FORTOP & 0xff), 0,
    ITM_LITERAL, STRING_REAL34, 1, '1',
    ITM_STOADD, 1,
    (uint8_t)((ITM_NEXT >> 8) | 0x80), (uint8_t)(ITM_NEXT & 0xff), 0,
    ITM_RCL, 1,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };

  // Start from an empty program memory (this also drives fnClPAll in manage.c) so
  // the freshly loaded labels are unambiguous and the missing-label lookup in
  // case 2 cannot resolve to a sample program.
  fnClPAll(CONFIRMED);
  dynamicMenuItem = -1; // fnGoto and goToGlobalStep divert to a dynamic-menu label when this is >= 0

  switch(which) {
    case 0: { // cross-program subroutine call (XEQ) and return (RTN): 5 + 10 = 15
      covWriteAndLoadPgm(pgmQ, sizeof(pgmQ));
      covWriteAndLoadPgm(pgmP, sizeof(pgmP));
      fnExecute(findNamedLabel("P", GLOBAL_LABELS));
      break;
    }
    case 1: { // forward GTO past the dead 999 step into H: 7 + 3 = 10
      covWriteAndLoadPgm(pgmG, sizeof(pgmG));
      fnExecute(findNamedLabel("G", GLOBAL_LABELS));
      break;
    }
    case 2: { // XEQ of an undefined label leaves ERROR_LABEL_NOT_FOUND
      covWriteAndLoadPgm(pgmE, sizeof(pgmE));
      fnExecute(findNamedLabel("E", GLOBAL_LABELS));
      break;
    }
    case 3: { // clear a single loaded program by its global label (manage.c fnClP)
      covWriteAndLoadPgm(pgmC, sizeof(pgmC));
      fnClP(findNamedLabel("C", GLOBAL_LABELS));
      break;
    }
    case 4: { // go to a program step by number, driving goToGlobalStep (fnGotoDot)
      covWriteAndLoadPgm(pgmG, sizeof(pgmG));
      fnGotoDot(2);
      break;
    }
    case 5: { // fnIsTopRoutine reports TI_TRUE at the top level; leave 1/0 in X
      fnIsTopRoutine(NOPARAM);
      reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
      int32ToReal34(temporaryInformation == TI_TRUE ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
      break;
    }
    case 6: { // push a literal of each string-encoded type, driving _putLiteral;
              // the last literal (long integer 42) is left in X
      static const uint8_t pgmL[] = {
        ITM_LBL, STRING_LABEL_VARIABLE, 1, 'L',
        ITM_LITERAL, STRING_LONG_INTEGER, 3, '1', '2', '3',
        ITM_LITERAL, STRING_REAL34, 3, '3', '.', '5',
        ITM_LITERAL, STRING_COMPLEX34, 4, '3', '+', 'i', '4',
        ITM_LITERAL, STRING_ANGLE_DEGREE, 2, '4', '5',
        ITM_LITERAL, STRING_ANGLE_RADIAN, 1, '1',
        ITM_LITERAL, STRING_ANGLE_GRAD, 2, '5', '0',
        ITM_LITERAL, STRING_ANGLE_MULTPI, 3, '0', '.', '5',
        ITM_LITERAL, STRING_ANGLE_DMS, 3, '1', '.', '3',
        ITM_LITERAL, STRING_DATE, 7, '2', '4', '5', '1', '5', '4', '5',
        ITM_LITERAL, STRING_TIME, 3, '1', '.', '3',
        ITM_LITERAL, STRING_LABEL_VARIABLE, 2, 'h', 'i',
        ITM_LITERAL, STRING_SHORT_INTEGER, 16, 2, 'F', 'F',
        ITM_LITERAL, STRING_LONG_INTEGER, 2, '4', '2',
        (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
      };
      covWriteAndLoadPgm(pgmL, sizeof(pgmL));
      fnExecute(findNamedLabel("L", GLOBAL_LABELS));
      break;
    }
    case 7: { // the exact start radius exceeds the end radius by 1E-68, so a top-tested row executes no body pass
      covWriteAndLoadPgm(pgmF, sizeof(pgmF));
      fnExecute(findNamedLabel("F", GLOBAL_LABELS));
      break;
    }
  #if defined(OPTION_UNIT_ALGEBRA)
    case 8:   // a unit literal, the number typed with its unit in program entry: 50_m lands 50 m as the NIM entry lands it
    case 9:   // its exponent form, 1.5e-3_km
    case 10: { // a unit that is not one: the number lands plain under error 77, the program stops
      static const uint8_t pgmU8[] = { ITM_LBL, STRING_LABEL_VARIABLE, 1, 'U', ITM_LITERAL, STRING_UNIT_REAL34, 4, '5', '0', '_', 'm',
                                       (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff) };
      static const uint8_t pgmU9[] = { ITM_LBL, STRING_LABEL_VARIABLE, 1, 'U', ITM_LITERAL, STRING_UNIT_REAL34, 9, '1', '.', '5', 'e', '-', '3', '_', 'k', 'm',
                                       (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff) };
      static const uint8_t pgmU10[] = { ITM_LBL, STRING_LABEL_VARIABLE, 1, 'U', ITM_LITERAL, STRING_UNIT_REAL34, 6, '1', '.', '5', '_', 'z', 'z',
                                       (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff) };
      covWriteAndLoadPgm(which == 8 ? pgmU8 : which == 9 ? pgmU9 : pgmU10, which == 8 ? sizeof(pgmU8) : which == 9 ? sizeof(pgmU9) : sizeof(pgmU10));
      fnExecute(findNamedLabel("U", GLOBAL_LABELS));
      break;
    }
  #endif // OPTION_UNIT_ALGEBRA
    default: break;
  }
  programRunStop = PGM_STOPPED; // leave the run state idle for the next test
  calcMode = CM_NORMAL;
}

void covDerivPgm(uint16_t order) {
  // Program-based derivative: differentiate the loaded program S (f(X)=X^2-4) at the point in X through derivativeVariable -> calcDeriv -> execProgram
  // (differentiate.c) - the program branch covDerivEq (formula) does not reach. PGMDRV names the program and the operand names the variable, as a program step
  // does. f'(X)=2X, so the first derivative at X=3 is 6.
  const calcRegister_t label = findNamedLabel("S", GLOBAL_LABELS);
  if(label == INVALID_VARIABLE) {
    printf("\nUnknown global label: S\n");
    abortTest();
    return;
  }
  currentSolverStatus &= ~SOLVER_STATUS_USES_FORMULA;
  fnPgmDrv(label);
  const calcRegister_t variable = findOrAllocateNamedVariable("zs");
  if(order == 2) {
    fn2ndDerivVar(variable);
  }
  else {
    fn1stDerivVar(variable);
  }
}

static void covSeedMvarVariable(const char *name, int32_t value) {
  const calcRegister_t regist = findOrAllocateNamedVariable(name);

  if(regist == INVALID_VARIABLE) {
    printf("\nCannot allocate named variable %s\n", name);
    abortTest();
    return;
  }
  reallocateRegister(regist, dtReal34, 0, amNone);
  int32ToReal34(value, REGISTER_REAL34_DATA(regist));
}

void covDerivMvarPgm(uint16_t which) {
  // Program MD declares MVAR x and MVAR p and recalls both from named storage, so its stencil samples only move when the differentiator stores each point in the
  // variable it differentiates with respect to. Program S of covDerivPgm takes its argument off the stack instead and cannot reach that path. The name is MD and
  // not M because covLoadPgm has already loaded an M, X squared behind an MVAR A, and findNamedLabel hands back the first of two same-named programs.
  // Bytes: LBL name / MVAR name / RCL name / ENTER / MULT / SUB / literal / END.
  static const uint8_t pgmM[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'M', 'D',                  // LBL "MD"
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR "x"
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'p',   // MVAR "p"
    ITM_RCL, REGISTER_Y_IN_KS_CODE,                               // RCL Y, then drop it: recalling a stack register writes TEMP_REGISTER_1 (recall.c), so a
    ITM_DROP,                                                     // sampled variable parked there would come back holding this instead of its own value
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',                       // RCL "x"
    ITM_ENTER,                                                    // x x
    ITM_MULT,                                                     // x^2
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',                       // RCL "x"
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'p',                       // RCL "p"
    ITM_MULT,                                                     // p*x
    ITM_SUB,                                                      // x^2 - p*x
    ITM_LITERAL, STRING_REAL34, 1, '2',                           // 2
    ITM_SUB,                                                      // x^2 - p*x - 2
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),  // END
  };
  // D1 and D2 differentiate MD as a program step, which is the path a running program takes: PGMDRV names the program, the operand names the variable and the
  // point comes off the stack. No menu can be opened there.
  static const uint8_t pgmD1[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'D', '1',                  // LBL "D1"
    (uint8_t)((ITM_PGMDRV >> 8) | 0x80), (uint8_t)(ITM_PGMDRV & 0xff), STRING_LABEL_VARIABLE, 2, 'M', 'D',  // PGMDRV "MD"
    (uint8_t)((ITM_F1DRV >> 8) | 0x80), (uint8_t)(ITM_F1DRV & 0xff), STRING_LABEL_VARIABLE, 1, 'x',         // f' "x"
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),  // END
  };
  static const uint8_t pgmD2[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'D', '2',                  // LBL "D2"
    (uint8_t)((ITM_PGMDRV >> 8) | 0x80), (uint8_t)(ITM_PGMDRV & 0xff), STRING_LABEL_VARIABLE, 2, 'M', 'D',  // PGMDRV "MD"
    (uint8_t)((ITM_F2DRV >> 8) | 0x80), (uint8_t)(ITM_F2DRV & 0xff), STRING_LABEL_VARIABLE, 1, 'x',         // f" "x"
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),  // END
  };
  calcRegister_t label;

  if(which == 0) {
    covWriteAndLoadPgm(pgmM, sizeof(pgmM));
    covWriteAndLoadPgm(pgmD1, sizeof(pgmD1));
    covWriteAndLoadPgm(pgmD2, sizeof(pgmD2));
    covSeedMvarVariable("x", 5);
    covSeedMvarVariable("p", 0);
    return;
  }
  if(which == 6 || which == 7) {   // read an input back to prove sampling restored it
    reallyRunFunction(ITM_RCL, findOrAllocateNamedVariable(which == 6 ? "x" : "p"));
    return;
  }
  if(which == 9) {   // reseed x as a long integer: restoring through a real34 would silently retype it
    longInteger_t li;

    longIntegerInit(li);
    uInt32ToLongInteger(5, li);
    convertLongIntegerToLongIntegerRegister(li, findOrAllocateNamedVariable("x"));
    longIntegerFree(li);
    return;
  }

  label = findNamedLabel("MD", GLOBAL_LABELS);
  if(label == INVALID_VARIABLE) {
    printf("\nUnknown global label: MD\n");
    abortTest();
    return;
  }
  if(which == 3) {
    covSeedMvarVariable("p", 1);   // p leaves zero, so a wrong reading of p stops canceling and shows up in the derivative
  }
  currentSolverStatus &= ~SOLVER_STATUS_USES_FORMULA;
  currentSolverProgram = label - FIRST_LABEL;
  switch(which) {
    case 4:  currentSolverVariable = findOrAllocateNamedVariable("p");    break;
    default: currentSolverVariable = findOrAllocateNamedVariable("x");    break;
  }

  if(which == 12) {   // the menu route with nothing keyed in: the variable stands as it is, so the point is the value it holds and its type is what the sampling
    fn1stDerivEq(NOPARAM);   // has to put back
    return;
  }

  if(which >= 5) {   // as a program step: the point comes off the stack and the variable is only borrowed for the sampling
    fnExecute(findNamedLabel(which == 11 ? "D2" : "D1", GLOBAL_LABELS));
    programRunStop = PGM_STOPPED;
    calcMode = CM_NORMAL;
    return;
  }

  // Through the MVAR menu: its variable key stores the point in the variable and selects it, then the last softkey runs the derivative on the selected program.
  reallyRunFunction(ITM_STO, currentSolverVariable);
  if(which == 2) {
    fn2ndDerivEq(NOPARAM);
  }
  else {
    fn1stDerivEq(NOPARAM);
  }
}

void covDerivAccPgm(uint16_t unusedButMandatoryParameter) {
  // Load the fixtures the derivative accuracy tests differentiate. Ten functions, each reading its argument off the stack, and for most of them a first and a
  // second derivative wrapper, so every case is an ordinary program run: Func fnExecute with PGM="Xa" and the point in X. The functions are chosen for what they
  // do to the step: e^x is the smooth reference, ln and 1/x have exact rational derivatives at the points used, arcsin is taken beside the end of its domain
  // where a wide stencil samples outside it, tan is taken near its pole, sin is taken 159 periods out where a step relative to x spans many of them, and the
  // last is e^x lifted by 1E20, where the offset takes 21 of the 34 digits of every sample before they are differenced.
  // Each wrapper is the programmed form of the derivative: park the point the caller left in X in the variable zz, name the function with PGMDRV, then take the
  // derivative with respect to zz. Bytes: LBL name / function / RTN for each function, then LBL name / STO zz / PGMDRV name / f' zz / RTN, and one END for the file.
  #define LBL2(a, b)   ITM_LBL, STRING_LABEL_VARIABLE, 2, (a), (b)
  #define PGMD(a, b)   ITM_STO, STRING_LABEL_VARIABLE, 2, 'z', 'z',                                                                                                  \
                       (uint8_t)((ITM_PGMDRV >> 8) | 0x80), (uint8_t)(ITM_PGMDRV & 0xff), STRING_LABEL_VARIABLE, 2, (a), (b)
  #define DER1(a, b)   PGMD((a), (b)), (uint8_t)((ITM_F1DRV >> 8) | 0x80), (uint8_t)(ITM_F1DRV & 0xff), STRING_LABEL_VARIABLE, 2, 'z', 'z'
  #define DER2(a, b)   PGMD((a), (b)), (uint8_t)((ITM_F2DRV >> 8) | 0x80), (uint8_t)(ITM_F2DRV & 0xff), STRING_LABEL_VARIABLE, 2, 'z', 'z'
  static const uint8_t pgmK[] = {
    LBL2('K', 'a'), ITM_EXP,    ITM_RTN,                                        // e^x
    LBL2('K', 'b'), ITM_LN,     ITM_RTN,                                        // ln x
    LBL2('K', 'c'), ITM_1ONX,   ITM_RTN,                                        // 1/x
    LBL2('K', 'd'), ITM_arcsin, ITM_RTN,                                        // arcsin x
    LBL2('K', 'e'), ITM_tan,    ITM_RTN,                                        // tan x
    LBL2('K', 'f'), ITM_sin,    ITM_RTN,                                        // sin x
    LBL2('K', 'g'), ITM_EXP, ITM_LITERAL, STRING_REAL34, 4, '1', 'E', '2', '0', ITM_ADD, ITM_RTN,   // e^x + 1E20
    LBL2('K', 'h'), ITM_SQUAREROOTX, ITM_SQUARE, ITM_RTN,                       // sqrt(x)^2, defined only for x >= 0
    LBL2('K', 'i'), ITM_SQUAREROOTX, ITM_SQUARE, ITM_LITERAL, STRING_REAL34, 4, '1', 'E', '2', '0', ITM_ADD, ITM_RTN,
    LBL2('K', 'j'), ITM_SQUAREROOTX, ITM_SQUARE, ITM_LITERAL, STRING_REAL34, 35,
                    '1', '.', '2', '3', '4', '5', '6', '7', '8', '9', '0', '1', '2', '3', '4', '5', '6', '7',
                    '8', '9', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '1', '2', '3', '4', ITM_MULT, ITM_RTN,
    LBL2('K', 'm'), (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 2, 'z', 'z',                                              \
                    ITM_RCL, STRING_LABEL_VARIABLE, 2, 'z', 'z', ITM_ENTER, ITM_MULT, ITM_RTN,   // zz squared behind MVAR zz, the one fixture that declares one
    LBL2('X', 'a'), DER1('K', 'a'), ITM_RTN,
    LBL2('X', 'b'), DER1('K', 'b'), ITM_RTN,
    LBL2('X', 'c'), DER1('K', 'c'), ITM_RTN,
    LBL2('X', 'd'), DER1('K', 'd'), ITM_RTN,
    LBL2('X', 'e'), DER1('K', 'e'), ITM_RTN,
    LBL2('X', 'f'), DER1('K', 'f'), ITM_RTN,
    LBL2('X', 'g'), DER1('K', 'g'), ITM_RTN,
    LBL2('X', 'h'), DER1('K', 'h'), ITM_RTN,
    LBL2('X', 'i'), DER1('K', 'i'), ITM_RTN,
    LBL2('X', 'j'), DER1('K', 'j'), ITM_RTN,
    LBL2('Y', 'a'), DER2('K', 'a'), ITM_RTN,
    LBL2('Y', 'b'), DER2('K', 'b'), ITM_RTN,
    LBL2('Y', 'c'), DER2('K', 'c'), ITM_RTN,
    LBL2('Y', 'd'), DER2('K', 'd'), ITM_RTN,
    LBL2('Y', 'e'), DER2('K', 'e'), ITM_RTN,
    LBL2('Y', 'f'), DER2('K', 'f'), ITM_RTN,
    LBL2('Y', 'g'), DER2('K', 'g'), ITM_RTN,
    LBL2('Y', 'i'), DER2('K', 'i'), ITM_RTN,
    LBL2('Z', 'f'), DER2('K', 'f'), ITM_LITERAL, STRING_REAL34, 4, '1', 'E', '4', '0', ITM_MULT, ITM_RTN,
    LBL2('X', 'm'), DER1('K', 'm'), ITM_RTN,
    LBL2('Y', 'm'), DER2('K', 'm'), ITM_RTN,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  #undef LBL2
  #undef PGMD
  #undef DER1
  #undef DER2

  covWriteAndLoadPgm(pgmK, sizeof(pgmK));
}

void covDerivUi(uint16_t which) {
  // The keyboard route of the new f' and f": the operand is a program, which is named for the derivative and opens the MVAR menu on it. A program step cannot reach
  // this, so it is driven here the way a key press would. which 1 and 2 are the two shapes of program, one that declares an MVAR and one that reads the stack; 3 is
  // the action key the menu carries, which is what finishes either of them.
  const calcRegister_t label = findNamedLabel(which == 2 ? "Ka" : "Km", GLOBAL_LABELS);

  if(which == 3) {
    fn1stDerivEq(NOPARAM);
    return;
  }
  if(label == INVALID_VARIABLE) {
    printf("\nUnknown global label: %s\n", which == 2 ? "Ka" : "Km");
    abortTest();
    return;
  }
  // A key press starts from an idle calculator. An earlier corpus can leave the solver status or either engine flag set, and the menu declines to open under any of
  // them, which would leave the action key pointed at whatever program ran last. Assign rather than clear a bit, as covSolveRoot does for the same reason.
  currentSolverStatus = 0;
  clearSystemFlag(FLAG_SOLVING);
  clearSystemFlag(FLAG_INTING);
  fn1stDerivVar(label);
  // The menu is open. Its variable key is what selects and stores the point, and no corpus can press it, so it is done here: the declaration for a program that has
  // one, and nothing at all for a program that has none, which is the empty menu the action key then has to refuse.
  if(which == 2) {
    currentSolverVariable = INVALID_VARIABLE;
  }
  else {
    currentSolverVariable = findOrAllocateNamedVariable("zz");
    reallyRunFunction(ITM_STO, currentSolverVariable);
  }
}

void covSolvePgm(uint16_t unusedButMandatoryParameter) {
  // Program-based root solve: find a root of the loaded program S (f(X)=X^2-4) with fnSolve -> solver() over the program (execProgram each iteration in solve.c) - the
  // program branch covSolveRoot (formula) does not reach. The two guesses come from Y and X on the stack; the positive root is 2. fnPgmSlv selects the program,
  // then fnSolve over a named variable runs the iteration (the program reads the trial value the solver leaves in X).
  const calcRegister_t label = findNamedLabel("S", GLOBAL_LABELS);
  if(label == INVALID_VARIABLE) {
    printf("\nUnknown global label: S\n");
    abortTest();
    return;
  }
  // Clear the whole solver status first: a prior TVM or interactive solve can leave bits set (e.g. SOLVER_STATUS_TVM_APPLICATION) that send _executeSolver down the
  // wrong evaluation path, so assign rather than clear a single bit.
  currentSolverStatus = 0;
  fnPgmSlv(label);
  fnSolve(findOrAllocateNamedVariable("X"));
}

void covMvarPageNoProgram(uint16_t unusedButMandatoryParameter) {
  // Build the MVAR page with no model selected: no VARMNU label, no formula, and currentSolverProgram at the 0xffff doFnReset leaves. _dynmenuConstructMVarsFromPgm
  // (softmenus.c) bounds the label index against numberOfLabels, so the page holds no variables, which is the count this puts in X. Program S is loaded by this
  // point in the corpus, so the label block has program material after it and an unbounded index reads a page rather than zeros.
  int16_t m;

  currentMvarLabel     = INVALID_VARIABLE;
  currentSolverStatus  = 0;         // not a formula model: the program branch is the one taken
  currentSolverProgram = 0xffffu;   // the value doFnReset leaves when no PGMSLV has named a label

  fnOpenMenu(MNU_MVAR);

  for(m = 0; m < NUMBER_OF_DYNAMIC_SOFTMENUS && softmenu[m].menuItem != -MNU_MVAR; m++) {}
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(m < NUMBER_OF_DYNAMIC_SOFTMENUS ? (int32_t)dynamicSoftmenu[m].numItems : -1, REGISTER_REAL34_DATA(REGISTER_X));   // -1: MVAR outside the dynamic block
  popSoftmenu();
}

void covIntegrate(uint16_t which) {
  // Integrate the current formula f(X) over [Y, X] with fnIntegrateYX (integrate.c -> the double-exponential integrator,
  // evaluating the formula via parseEquation each iteration). which selects the integrand; the lower limit comes from Y and the upper from X on the stack;
  // the result lands in X. A formula avoids a program fixture, so SOLVER_STATUS_USES_FORMULA is set explicitly.
  static const char * const covIntegrand[] = {
    "X",                              // 0  integral of X     over [0,2] = 2
    "X" STD_CROSS "X",                // 1  integral of X*X   over [0,3] = 9
    "X+1",                            // 2  integral of X+1   over [0,2] = 4
    "X" STD_CROSS "X" STD_CROSS "X",  // 3  integral of X^3   over [0,2] = 4
    "2" STD_CROSS "X",                // 4  integral of 2*X   over [0,3] = 9
    "EXP(-X)",                        // 5  integral over [0,+inf] = 1
    "EXP(X)",                         // 6  integral over [-inf,0] = 1
    "EXP(-X^2)",                      // 7  integral over [-inf,+inf] = sqrt(pi)
    "X^(-0.5)",                       // 8  endpoint singularity over [0,1], integral = 2
    "LN(X)",                          // 9  endpoint singularity over [0,1], integral = -1
    "1",                              // 10 interval width
    "X",                              // 11 odd cancellation over a symmetric interval
    "EXP(-X^2)",                      // 12 reduced-context whole-line Gaussian
    "EXP(-X^2)",                      // 13 adjacent reduced-context whole-line Gaussian
    "(1+1E4" STD_CROSS "X)" STD_CROSS "EXP(-X^2)", // 14 conditioned whole-line Gaussian
    "1",                              // 15 finite constant at full accuracy
    "EXP(-X^2)",                      // 16 negative requested accuracy
    "X",                              // 17 NaN requested accuracy
    "EXP(X)",                         // 18 low-accuracy exponential
    "1/(1+X)",                        // 19 low-accuracy logarithm integral
    "EXP(-10" STD_CROSS "X)",         // 20 low-accuracy decaying exponential
    "1+i",                           // 21 nonreal integrand
    "EXP(-X^2)",                      // 22 infinite requested accuracy
    "EXP(-X/1E-6000)",                // 23 narrow semi-infinite exponential
    "EXP(X/1E-6000)",                 // 24 narrow left semi-infinite exponential
    "EXP(-X/1E6000)",                 // 25 broad semi-infinite exponential
  };
  const uint16_t n = sizeof(covIntegrand) / sizeof(covIntegrand[0]);
  if(which >= n) {
    return;
  }
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  setEquation(currentFormula, covIntegrand[which]);
  const uint16_t var = findOrAllocateNamedVariable("X");
  currentSolverVariable = var;
  currentSolverStatus = SOLVER_STATUS_USES_FORMULA;
  // Accuracy: zero the ACC reserved variable, which the integrator reads as the default 1e-32 tolerance. This does not touch X/Y,
  // which carry the limits that fnIntegrateYX reads (upper from X, lower from Y).
  reallocateRegister(RESERVED_VARIABLE_ACC, dtReal34, 0, amNone);
  if(which == 17) {
    stringToReal34("NaN", REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  }
  else if(which == 22) {
    stringToReal34("Infinity", REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  }
  else if(which == 13) {
    stringToReal34("3e-6", REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  }
  else if(which == 10 || which == 12) {
    stringToReal34("1e-6", REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  }
  else if(which == 16) {
    stringToReal34("-1e-6", REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  }
  else if((which >= 18 && which <= 20) || (which >= 23 && which <= 25)) {
    stringToReal34("1e-6", REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  }
  else {
    int32ToReal34(0, REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  }
  fnIntegrateYX(var);
}

void covIntegrateCheck(uint16_t which) {
  static const uint16_t integrand[] = {12, 10, 15, 16, 13, 18, 19, 20, 23, 24, 25};
  real_t value, reference, difference, bound;
  bool_t isAccurate;

  if(which >= sizeof(integrand) / sizeof(integrand[0])) {
    return;
  }
  covIntegrate(integrand[which]);
  if(lastErrorCode != ERROR_NONE || getRegisterDataType(REGISTER_X) != dtReal34) {
    return;
  }
  real34ToReal(REGISTER_REAL34_DATA(REGISTER_X), &value);
  if(which == 1) {
    stringToReal("1e-1000", &reference, &ctxtReal39);
  }
  else if(which == 2) {
    realSetOne(&reference);
  }
  else if(which == 5) {
    stringToReal("1.718281828459045235360287471352663", &reference, &ctxtReal39);
  }
  else if(which == 6) {
    stringToReal("0.6931471805599453094172321214581766", &reference, &ctxtReal39);
  }
  else if(which == 7) {
    stringToReal("0.09999546000702375151484644084844394", &reference, &ctxtReal39);
  }
  else if(which == 8 || which == 9) {
    stringToReal("1e-6000", &reference, &ctxtReal39);
  }
  else if(which == 10) {
    stringToReal("1e6000", &reference, &ctxtReal39);
  }
  else {
    realCopy(const39_rtpi, &reference);
  }
  realSubtract(&value, &reference, &difference, &ctxtReal39);
  realSetPositiveSign(&difference);
  if(which == 2) {
    isAccurate = realIsZero(&difference);
  }
  else {
    realMultiply(realCopyAbs(&reference, &bound), const_1e_6, &bound, &ctxtReal39);
    if(which == 4) {
      realMultiply(&bound, const_3, &bound, &ctxtReal39);
    }
    isAccurate = realCompareLessEqual(&difference, &bound);
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(isAccurate, REGISTER_REAL34_DATA(REGISTER_X));
}

void covIntegrateErr(uint16_t which) {
  // Drive the dispatch branches of the integrator (_fnIntegrate / fnPgmInt in integrate.c). which=0: a stack register whose letter names no program label ->
  // ERROR_LABEL_NOT_FOUND; which=1: a named variable with no program specified -> ERROR_NO_PROGRAM_SPECIFIED; which=2 and 3: interactive selection of the loaded
  // programs T (no MVAR, empty menu) and M (leading MVAR), each opening the MVAR menu the selection leads to so the list terminator write is covered (#500, #579).
  // 2 and 3 need the programs staged, so they run from pgm_solve_cov; 0 needs the letter T to name no label, so it runs from integrate_cov.
  if(which == 0) {
    fnIntegrate(REGISTER_T);
  }
  else if(which == 1) {
    currentSolverStatus = 0;
    currentSolverProgram = 9999;   // >= numberOfLabels: no program specified
    fnIntegrate(FIRST_NAMED_VARIABLE);
  }
  else {
    const char *name = which == 2 ? "T" : "M";
    const calcRegister_t label = findNamedLabel(name, GLOBAL_LABELS);
    if(label == INVALID_VARIABLE) {
      printf("\nUnknown global label: %s\n", name);
      abortTest();
      return;
    }
    currentSolverStatus = 0;
    currentMvarLabel = INVALID_VARIABLE;   // take the menu from currentSolverProgram, as the interactive selection does
    fnIntegrate(label);
    showSoftmenu(-MNU_MVAR);
    popSoftmenu();
    currentSolverStatus = 0;   // disarm the interactive integrator a successful selection leaves armed
  }
}

static int16_t covMvarKeyClass(uint16_t key) {
  // Decode one unshifted MVAR softkey (1..6) exactly as the keyboard does and classify it: 1 selects the menu variable, 2 opens the integral TOOL menu,
  // 3 is integral y to x, 0 is no operation, 9 is anything else. Classifying keeps the corpus off the item numbers, which move as items are added.
  char data[2] = {(char)('0' + key), 0};
  const int16_t item = determineFunctionKeyItem_C47(data, false, false);
  switch(item) {
    case ITM_Sfdx_VAR:     return 1;
    case -MNU_Sf_TOOL:     return 2;
    case ITM_INTEGRAL_YX:  return 3;
    case ITM_NOP:          return 0;
    default:               return 9;
  }
}

void covMvarKey(uint16_t which) {
  // Classify one softkey of the integrator's MVAR menu into X. which 1..6: the menu of a 6-MVAR program armed by the interactive integrator, where every key selects
  // its variable. which 11..16: the same keys over the formula A+B+C, where parseEquation reserves items 4 and 5 for the TOOL and integral-y-to-x action keys and pads
  // the slots between with empty names. which 21: over the menu of A+B+C the exponent menu opens and closes during number entry, and X is 1 where the entry continues.
  static const uint8_t pgmV[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'V',            // LBL "V"
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'A', // MVAR "A"
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'B',
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'C',
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'D',
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'E',
    (uint8_t)((ITM_MVAR >> 8) | 0x80), (uint8_t)(ITM_MVAR & 0xff), STRING_LABEL_VARIABLE, 1, 'F',
    ITM_SQUARE,                                        // X^2
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff), // END
  };
  int16_t keyClass;

  currentSolverStatus = 0;
  currentMvarLabel = INVALID_VARIABLE;
  if(which <= 6) {
    if(findNamedLabel("V", GLOBAL_LABELS) == INVALID_VARIABLE) {
      covWriteAndLoadPgm(pgmV, sizeof(pgmV));
    }
    const calcRegister_t label = findNamedLabel("V", GLOBAL_LABELS);
    if(label == INVALID_VARIABLE) {
      printf("\nUnknown global label: V\n");
      abortTest();
      return;
    }
    fnIntegrate(label);            // interactive selection, as Integral f d makes it
    showSoftmenu(-MNU_MVAR);
    showSoftmenuCurrentPart();     // the draw that fills the menu content, as a screen refresh does
    keyClass = covMvarKeyClass(which);
  }
  else {
    if(numberOfFormulae == 0) {
      fnEqNew(NOPARAM);
    }
    setEquation(currentFormula, "A+B+C");
    showSoftmenu(-MNU_Sf);         // the formula integrator opens its MVAR menu through here
    showSoftmenuCurrentPart();
    if(which == 21) {
      const uint8_t savedCalcMode = calcMode;
      const int16_t variableMenu = currentMenu();
      calcMode = CM_NIM;
      strcpy(aimBuffer, "+1");
      showSoftmenu(-MNU_EEXPFX);
      popSoftmenu();
      keyClass = (calcMode == CM_NIM && currentMenu() == variableMenu) ? 1 : 0;
      calcMode = savedCalcMode;
      aimBuffer[0] = 0;
    }
    else {
      keyClass = covMvarKeyClass(which - 10);
    }
  }
  popSoftmenu();
  currentSolverStatus = 0;
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(keyClass, REGISTER_REAL34_DATA(REGISTER_X));
}

void covFigLabel(uint16_t which) {
  // figlabel() on the inputs of its longest labels: I+ with an I of 10000 (1), a showText of 14 letters (2), a label of 8 bytes with a value of -9999 (3), a label of 15
  // bytes with a negative value (4), and a label whose three 100k compressConversionName() writes as 7 bytes each (5). X is the byte length of the label.
  static const char *const label[]    = {"I+", "", "ABCDEFGH", "ABCDEFGHIJKLMNO", "100k100k100k"};
  static const char *const showText[] = {STD_SPACE_3_PER_EM STD_SPACE_3_PER_EM "10000", "ABCDEFGHIJKLMN", "", "", "AB"};
  static const int16_t     value[]    = {NOVAL, NOVAL, -9999, -1, NOVAL};

  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(stringByteLength(figlabel(label[which - 1], showText[which - 1], value[which - 1])), REGISTER_REAL34_DATA(REGISTER_X));
}

extern uint16_t scrollColumn;
extern uint16_t scrollRow;

static uint16_t covMatrixEditorColumns(void) {
  // showRealMatrix() displays a column vector transposed.
  const uint16_t rows = openMatrixMIMPointer.header.matrixRows;
  const uint16_t cols = openMatrixMIMPointer.header.matrixColumns;
  return (cols == 1 && rows > 1) ? rows : cols;
}

/**
 * Displays the editor on a copy of the elements followed by MATRIX_MAX_ROWS - MATRIX_MAX_ROWS_ON_STACK rows, zero and then wide, and compares the two screens.
 */
static bool_t covMatrixEditorScreenUnchangedPastLastRow(void) {
  const uint32_t realsPerElement = (getRegisterDataType(matrixIndex) == dtReal34Matrix) ? 1 : 2;
  const uint32_t reals = openMatrixMIMPointer.header.matrixRows * openMatrixMIMPointer.header.matrixColumns * realsPerElement;
  const uint32_t pastEnd = (MATRIX_MAX_ROWS - MATRIX_MAX_ROWS_ON_STACK) * openMatrixMIMPointer.header.matrixColumns * realsPerElement;
  const size_t frameSize = SCREEN_HEIGHT * (SCREEN_WIDTH / 8 + 2);
  real34_t *elements = openMatrixMIMPointer.realMatrix.matrixElements;
  real34_t *copy = allocC47Blocks((reals + pastEnd) * REAL34_SIZE_IN_BLOCKS);
  uint8_t *frame = malloc(frameSize);
  real34_t wide;
  bool_t same;

  stringToReal34("1.234567890123456E+300", &wide);
  memcpy(copy, elements, reals * REAL34_SIZE_IN_BYTES);
  for(uint32_t i = 0; i < pastEnd; i++) {
    real34SetZero(copy + reals + i);
  }
  openMatrixMIMPointer.realMatrix.matrixElements = copy;
  lcd_fill_rect(0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, 0);
  showMatrixEditor();
  memcpy(frame, lcd_buffer, frameSize);

  for(uint32_t i = 0; i < pastEnd; i++) {
    real34Copy(&wide, copy + reals + i);
  }
  lcd_fill_rect(0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, 0);
  showMatrixEditor();
  same = (memcmp(frame, lcd_buffer, frameSize) == 0);

  openMatrixMIMPointer.realMatrix.matrixElements = elements;
  freeC47Blocks(copy, (reals + pastEnd) * REAL34_SIZE_IN_BLOCKS);
  free(frame);
  return same;
}

void covMatrixEditorScroll(uint16_t which) {
  // which is SNN: NN down-arrow presses, S what is reported - 0 scrolled, 1 the offset
  // after M.COL+1 widens to two columns, 2 whether it is past the widened matrix, 3 the
  // offset when widened to the offset itself, 4 whether that made the two equal.
  // 5 whether the screen stays the same across values past the last row, 6 the row offset after two up-arrow presses and DELR.
  const uint16_t select  = which / 100;
  const uint16_t presses = which % 100;
  uint16_t offset;
  int32_t reported;

  if(select > 6 || presses > 20 || (getRegisterDataType(REGISTER_X) != dtReal34Matrix && getRegisterDataType(REGISTER_X) != dtComplex34Matrix)) {
    printf("\nUnknown matrix editor scroll selector: %u\n", which);
    abortTest();
    return;
  }

  fnEditMatrix(REGISTER_X);
  if(calcMode != CM_MIM) {
    printf("\nThe matrix editor did not open\n");
    abortTest();
    return;
  }

  for(uint16_t i = 0; i < presses; i++) {
    addItemToBuffer(ITM_DOWN_ARROW);
  }
  offset = scrollColumn;

  if(select == 0) {
    reported = (offset > 0) ? 1 : 0;
  }
  else if(select == 5) {
    reported = covMatrixEditorScreenUnchangedPastLastRow() ? 1 : 0;
  }
  else if(select == 6) {
    addItemToBuffer(ITM_UP_ARROW);
    addItemToBuffer(ITM_UP_ARROW);
    fnDelRow(NOPARAM);
    showMatrixEditor();
    reported = scrollRow;
  }
  else if(select >= 3 && offset < 2) {
    printf("\nThe presses left an offset of %u, which no reshape can make the column count equal\n", offset);
    abortTest();
    return;
  }
  else {
    const uint16_t widenTo = (select >= 3) ? offset : 2;
    for(uint16_t c = 1; c < widenTo; c++) {
      fnAddCol(NOPARAM);
    }
    if(select == 1 || select == 3) {
      showMatrixEditor();
      reported = scrollColumn;
    }
    else if(select == 2) {
      reported = (scrollColumn > covMatrixEditorColumns()) ? 1 : 0;
    }
    else {
      reported = (scrollColumn == covMatrixEditorColumns()) ? 1 : 0;
    }
  }

  mimEnter(true);
  mimFinalize();
  calcModeNormal();
  popSoftmenu();
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(reported, REGISTER_REAL34_DATA(REGISTER_X));
}

void covIntegratePgm(uint16_t which) {
  // Program-based integral: integrate the loaded program S (f(X)=X^2-4) over [Y,X] through fnPgmInt -> the integrator's execProgram branch (integrate.c),
  // distinct from the formula path covIntegrate drives. Integral of X^2-4 over [0,3] is [X^3/3 - 4X] = 9 - 12 = -3. Requires the sample programs staged,
  // so its corpus runs after programs.txt.
  // which = 1 loads and integrates L instead, a long integer wider than the integrator's 39-digit buffers.
  static const uint8_t pgmL[] = {                       // L: 2^200 from long-integer literals, for every X
    ITM_LBL, STRING_LABEL_VARIABLE, 1, 'L',
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',
    ITM_LITERAL, STRING_LONG_INTEGER, 3, '2', '0', '0',
    ITM_YX,
    (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
  };
  if(which == 1) {
    covWriteAndLoadPgm(pgmL, sizeof(pgmL));
  }
  const char *name = which == 1 ? "L" : "S";
  const calcRegister_t label = findNamedLabel(name, GLOBAL_LABELS);
  if(label == INVALID_VARIABLE) {
    printf("\nUnknown global label: %s\n", name);
    abortTest();
    return;
  }
  currentSolverStatus = 0;
  fnPgmInt(label);
  reallocateRegister(RESERVED_VARIABLE_ACC, dtReal34, 0, amNone);
  int32ToReal34(0, REGISTER_REAL34_DATA(RESERVED_VARIABLE_ACC));
  fnIntegrateYX(findOrAllocateNamedVariable("X"));
}

void covSumProd(uint16_t which) {
  // Program-based summation / product (sumprod.c). fnProgrammableSum / fnProgrammableProduct run the loaded program S (f(n)=n^2-4) for the counter n = Z, Z+X, ...
  // up to Y (from=Z, to=Y, step=X on the stack), accumulating the sum or product of f(n). For n=3,4,5: sum = 5+12+21 = 38, product = 5*12*21 = 1260.
  // Requires the sample programs staged, so its corpus runs after programs.
  const char *name = which == 2 ? "U" : which == 3 ? "W" : which == 4 ? "QV" : which == 7 ? "WC" : "S";
  const calcRegister_t label = findNamedLabel(name, GLOBAL_LABELS);
  if(label == INVALID_VARIABLE) {
    printf("\nUnknown global label: %s\n", name);
    abortTest();
    return;
  }
  currentSolverStatus = 0;
  if(which == 1 || which == 3 || which == 7) {
    fnProgrammableProduct(label);
  }
  else {
    fnProgrammableSum(label);
  }
}

#if defined(OPTION_ALGDEP)
  // Algebraic number identification (algdep.c). The corpus supplies the value in X and FARG selects the form under test, so the fixture stays independent of the
  // keyboard and menu wiring. Driving fnAlgdep directly also means the TM_VALUE degree bound is exercised by the command rows, not silently bypassed here.
  //   0  x->POLY to degree 6,  coefficient vector left in X
  //   1  x->POLY to degree 6,  the rendered polynomial left in X as a string
  //   2  V->SUM=0 over the vector already in X
  //   3  x->POLY to degree 10, for the cases that need the full sweep
  //   4  x->POLY to degree 2,  so a lower bound provably refuses what degree 6 finds
  void covAlgdep(uint16_t which) {
    switch(which) {
      case 1: {
        fnAlgdep(6);
        if(lastErrorCode == ERROR_NONE) {
          const char *poly = algdepPolynomialString();
          int32_t     len  = (int32_t)stringByteLength(poly);
          reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(len + 1), amNone);
          xcopy(REGISTER_STRING_DATA(REGISTER_X), poly, len + 1);
        }
        break;
      }
      case 2:  fnLindep(NOPARAM); break;
      case 3:  fnAlgdep(10);  break;
      case 4:  fnAlgdep(2);   break;
      default: fnAlgdep(6);   break;
    }
  }
#endif // OPTION_ALGDEP


void covISumProd(uint16_t which) {
  // Program-based indexed (long-integer) summation / product (isumprod.c). fnProgrammableiSum / fnProgrammableiProduct run the loaded program T (f(n)=n^2,
  // which returns a long integer for a long-integer counter) for n = Z, Z+X, ... up to Y (from=Z, to=Y, step=X, all long integers on the stack),
  // accumulating a long-integer sum or product. For n=1,3,5 (from=1, to=5, step=2): sum = 1+9+25 = 35, product = 1*9*25 = 225. Requires the sample programs staged,
  // so its corpus runs after programs.
  const calcRegister_t label = findNamedLabel("T", GLOBAL_LABELS);
  if(label == INVALID_VARIABLE) {
    printf("\nUnknown global label: T\n");
    abortTest();
    return;
  }
  currentSolverStatus = 0;
  if(which == 1) {
    fnProgrammableiProduct(label);
  }
  else {
    fnProgrammableiSum(label);
  }
}


static void covSolveTvmTarget(uint16_t target) {
  // Clobber the target with a deliberately-wrong value (50) so a no-op fnTvmVar would leave 50 and fail rather than pass on the pre-seeded answer, solve for it,
  // and copy the result into X for the corpus to assert.
  covStoTvm(50, target);
  fnTvmVar(target);
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  real34Copy(REGISTER_REAL34_DATA(target), REGISTER_REAL34_DATA(REGISTER_X));
}

void covTvm(uint16_t which) {
  // Solve one time-value-of-money variable from the others with fnTvmVar (tvm.c). In the testSuite build the internal `testing` flag is true,
  // so fnTvmVar executes the solve directly instead of waiting on the MVAR menu. A consistent END-mode problem with round numbers - N=3,
  // I%/yr=100 (periodic rate 100%), PV=-1000, PMT=0, FV=8000, one payment and compounding period per year - so every solved variable is exact: FV=-PV(1+i)^N=8000,
  // PV=-1000, N=3, I%=100, PMT=0. FARG selects the target (0=FV, 1=PV, 2=PMT, 3=N, 4=I%); the result is copied from its reserved register into X for the corpus to
  // assert.
  setSystemFlag(FLAG_ENDPMT);
  covStoTvm(3,     RESERVED_VARIABLE_NPPER);
  covStoTvm(100,   RESERVED_VARIABLE_IPONA);
  covStoTvm(-1000, RESERVED_VARIABLE_PV);
  covStoTvm(0,     RESERVED_VARIABLE_PMT);
  covStoTvm(8000,  RESERVED_VARIABLE_FV);
  covStoTvm(1,     RESERVED_VARIABLE_PPERONA);
  covStoTvm(1,     RESERVED_VARIABLE_CPERONA);
  currentSolverStatus = 0;
  uint16_t target;
  switch(which) {
    case 1:  target = RESERVED_VARIABLE_PV;    break;
    case 2:  target = RESERVED_VARIABLE_PMT;   break;
    case 3:  target = RESERVED_VARIABLE_NPPER; break;
    case 4:  target = RESERVED_VARIABLE_IPONA; break;
    default: target = RESERVED_VARIABLE_FV;    break;
  }
  // The closed-form variables (FV/PV/PMT/N) ignore the wrong seed and simply overwrite it; the iterative I% solve takes the seeded 50 as its starting guess,
  // a wrong start inside the convergence basin, so that case proves the solver moves from a wrong start to 100.
  covSolveTvmTarget(target);
}

void covRmIteration(uint16_t which) {
  // An iteration takes no mode from RM, and the RM of the caller is in force again after it. which selects:
  //   0  SOLVE of the formula 3X-2 from the guesses in Y and X, root 2/3
  //   1  TVM I%/a for N=360, PV=100000, PMT=-700, FV=0, one payment and compounding period a year
  //   2  the RM step ⌈x⌉ of a running program with the DRM menu on show: RM is set and DRM is left alone
  if(which == 2) {
    const uint8_t savedRunStop = programRunStop;
    showSoftmenu(-MNU_DRM);
    programRunStop = PGM_RUNNING;
    fnSetRoundingMode(RM_CEIL);
    programRunStop = savedRunStop;
    popSoftmenu();
  }
  else if(which == 0) {
    if(numberOfFormulae == 0) {
      fnEqNew(NOPARAM);
    }
    setEquation(currentFormula, "3" STD_CROSS "X-2");
    const uint16_t var = findOrAllocateNamedVariable("X");
    currentSolverVariable = var;
    currentSolverStatus = SOLVER_STATUS_USES_FORMULA;
    fnSolve(var);
  }
  else {
    setSystemFlag(FLAG_ENDPMT);
    covStoTvm(360,    RESERVED_VARIABLE_NPPER);
    covStoTvm(100000, RESERVED_VARIABLE_PV);
    covStoTvm(-700,   RESERVED_VARIABLE_PMT);
    covStoTvm(0,      RESERVED_VARIABLE_FV);
    covStoTvm(1,      RESERVED_VARIABLE_PPERONA);
    covStoTvm(1,      RESERVED_VARIABLE_CPERONA);
    covStoTvm(1,      RESERVED_VARIABLE_IPONA);
    currentSolverStatus = 0;
    fnTvmVar(RESERVED_VARIABLE_IPONA);
    reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    real34Copy(REGISTER_REAL34_DATA(RESERVED_VARIABLE_IPONA), REGISTER_REAL34_DATA(REGISTER_X));
  }
}

void covTvmPmt(uint16_t which) {
  // TVM with a non-zero payment (annuity), driving the annuity-factor and payment-timing branches of calculateFV / calculatePV / calculatePMT. Consistent problem: N=3,
  // I%/yr=100 (periodic rate 100%), PV=0, PMT=-100. In END mode this is an ordinary annuity, FV = -PMT*((1+i)^N-1)/i = 700;
  // with FARG >= 10 the driver clears FLAG_ENDPMT (BEGIN mode, annuity due), where the payment-timing factor (1+i) lifts the future value to FV = 700*(1+i) = 1400 and
  // covers the p=1 branch. FARG selects the target (0/10=FV, 1/11=PV, 2/12=PMT); the result is asserted in X.
  const bool_t begin = which >= 10;
  const uint16_t sel = begin ? (uint16_t)(which - 10) : which;
  if(begin) {
    clearSystemFlag(FLAG_ENDPMT);
  }
  else {
    setSystemFlag(FLAG_ENDPMT);
  }
  covStoTvm(3,    RESERVED_VARIABLE_NPPER);
  covStoTvm(100,  RESERVED_VARIABLE_IPONA);
  covStoTvm(0,    RESERVED_VARIABLE_PV);
  covStoTvm(-100, RESERVED_VARIABLE_PMT);
  covStoTvm(begin ? 1400 : 700, RESERVED_VARIABLE_FV);
  covStoTvm(1,    RESERVED_VARIABLE_PPERONA);
  covStoTvm(1,    RESERVED_VARIABLE_CPERONA);
  currentSolverStatus = 0;
  uint16_t target;
  switch(sel) {
    case 1:  target = RESERVED_VARIABLE_PV;  break;
    case 2:  target = RESERVED_VARIABLE_PMT; break;
    default: target = RESERVED_VARIABLE_FV;  break;
  }
  // All three targets here are closed-form, so the wrong seed is overwritten.
  covSolveTvmTarget(target);
  setSystemFlag(FLAG_ENDPMT);  // restore the default payment-timing mode (test isolation)
}

void covEff(uint16_t unusedButMandatoryParameter) {
  // Effective annual interest rate: fnEff computes 100*((iA/(100*cperA)+1)^cperA - 1) from the nominal rate and the compounding frequency, leaving it in X.
  // Nominal 100%/yr compounded 2/yr -> effective 100*((1+0.5)^2-1) = 125%.
  covStoTvm(100, RESERVED_VARIABLE_IPONA);
  covStoTvm(2,   RESERVED_VARIABLE_CPERONA);
  fnEff(NOPARAM);
}

void covEffToI(uint16_t unusedButMandatoryParameter) {
  // Inverse of fnEff: the nominal annual rate from the effective rate (read from X) and the compounding frequency (CPER/a).
  // fnEffToI computes iA = 100*cperA*((EFF/100+1)^(1/cperA)-1); EFF=125% compounded 2/yr gives ((1.25+1)^(1/2)-1)*100*2 = (1.5-1)*200 = 100% nominal - the exact
  // inverse of the covEff case (100% nominal, 2/yr -> 125% effective).
  covStoTvm(2, RESERVED_VARIABLE_CPERONA);
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(125, REGISTER_REAL34_DATA(REGISTER_X));
  fnEffToI(NOPARAM);
}

// Common loan state for the amortisation drivers: PV=1000, I%/yr=100 (periodic rate 100%), PMT=-1200, END mode, one payment and compounding period per year. Period 1:
// interest 1000, principal 200, balance 800; period 2 (start 800): interest 800, principal 400, balance 400.
static void covSeedAmortLoan(void) {
  setSystemFlag(FLAG_ENDPMT);
  covStoTvm(3,     RESERVED_VARIABLE_NPPER);
  covStoTvm(100,   RESERVED_VARIABLE_IPONA);
  covStoTvm(1000,  RESERVED_VARIABLE_PV);
  covStoTvm(-1200, RESERVED_VARIABLE_PMT);
  covStoTvm(1,     RESERVED_VARIABLE_PPERONA);
  covStoTvm(1,     RESERVED_VARIABLE_CPERONA);
}

static void covRunAmort(uint16_t sel) {
  if(sel == 1) {
    fnAmortPrn(NOPARAM);
  }
  else if(sel == 2) {
    fnAmortInt(NOPARAM);
  }
  else {
    fnAmortBal(NOPARAM);
  }
}

void covAmort(uint16_t which) {
  // Amortisation schedule for the shared loan. FARG encodes two axes: band = FARG/10 selects the mode (0 = single-period analytical,
  // 1 = HP12C period-by- period balance path amortBalAt_HP12C, 2 = multi-period analytical range [1,2]); sel = FARG%10 selects the figure (0 = BAL, 1 = PRN, 2 = INT).
  // The result is left in X. The periodic rate 1.00 is exact, so the HP12C rounded schedule matches the analytical one.
  // For the range [1,2] the interest and principal accumulate over both periods (INT=1000+800=1800, PRN=200+400=600) and BAL is the balance after period 2 (=400),
  // driving the multi-period accumulation loop the single-period cases skip.
  const uint16_t band = which / 10;
  const uint16_t sel  = which % 10;
  covSeedAmortLoan();
  if(band == 1) {
    setSystemFlag(FLAG_AMORT_HP12C);
  }
  else {
    clearSystemFlag(FLAG_AMORT_HP12C);
  }
  amortP1 = 1;
  amortP2 = (band == 2) ? 2 : 1;
  covRunAmort(sel);
  clearSystemFlag(FLAG_AMORT_HP12C);  // restore the default amortisation mode (test isolation)
  amortP1 = 1;
  amortP2 = 1;                        // restore the default amortisation range (test isolation)
}

void covAmortNext(uint16_t which) {
  // Advance the amortisation range with fnAmortNext, then read period 2. From the [1,1] range fnAmortNext moves it to [2,2] (amortP1=amortP2=2);
  // period 2 has interest 800, principal 400 and balance 400. FARG selects the figure (0=BAL, 1=PRN, 2=INT).
  covSeedAmortLoan();
  clearSystemFlag(FLAG_AMORT_HP12C);
  amortP1 = 1;
  amortP2 = 1;
  fnAmortNext(NOPARAM);
  covRunAmort(which);
  amortP1 = 1;
  amortP2 = 1;                        // restore the default amortisation range (test isolation)
}



// Wrappers exposing the SI round-trip halves (custom conversion pairs) to generated tests in conversionsSI.txt; the param is the convertPairs[] item number
void covConvToSI(uint16_t itemNr) {
  runConversionToSI((int16_t)itemNr);
}

void covConvFromSI(uint16_t itemNr) {
  runConversionFromSI((int16_t)itemNr);
}

// SHA-256 (FIPS 180-4), self-contained, to hash the SNAP bitmap.
typedef struct { uint32_t s[8]; uint64_t len; uint8_t buf[64]; uint32_t n; } sha256Ctx;

static uint32_t sha256Ror(uint32_t x, int r) { return (x >> r) | (x << (32 - r)); }

static void sha256Block(sha256Ctx *c, const uint8_t *p) {
  static const uint32_t K[64] = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
  uint32_t w[64], a, b, cc, d, e, f, g, h, t1, t2;
  for(int i = 0; i < 16; i++) {
    w[i] = ((uint32_t)p[i*4] << 24) | ((uint32_t)p[i*4+1] << 16) | ((uint32_t)p[i*4+2] << 8) | p[i*4+3];
  }
  for(int i = 16; i < 64; i++) {
    uint32_t s0 = sha256Ror(w[i-15], 7) ^ sha256Ror(w[i-15], 18) ^ (w[i-15] >> 3);
    uint32_t s1 = sha256Ror(w[i-2], 17) ^ sha256Ror(w[i-2], 19) ^ (w[i-2] >> 10);
    w[i] = w[i-16] + s0 + w[i-7] + s1;
  }
  a=c->s[0]; b=c->s[1]; cc=c->s[2]; d=c->s[3]; e=c->s[4]; f=c->s[5]; g=c->s[6]; h=c->s[7];
  for(int i = 0; i < 64; i++) {
    uint32_t S1 = sha256Ror(e, 6) ^ sha256Ror(e, 11) ^ sha256Ror(e, 25);
    uint32_t ch = (e & f) ^ (~e & g);
    t1 = h + S1 + ch + K[i] + w[i];
    uint32_t S0 = sha256Ror(a, 2) ^ sha256Ror(a, 13) ^ sha256Ror(a, 22);
    uint32_t maj = (a & b) ^ (a & cc) ^ (b & cc);
    t2 = S0 + maj;
    h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
  }
  c->s[0]+=a; c->s[1]+=b; c->s[2]+=cc; c->s[3]+=d; c->s[4]+=e; c->s[5]+=f; c->s[6]+=g; c->s[7]+=h;
}

static void sha256Init(sha256Ctx *c) {
  c->s[0]=0x6a09e667; c->s[1]=0xbb67ae85; c->s[2]=0x3c6ef372; c->s[3]=0xa54ff53a;
  c->s[4]=0x510e527f; c->s[5]=0x9b05688c; c->s[6]=0x1f83d9ab; c->s[7]=0x5be0cd19;
  c->len = 0; c->n = 0;
}

static void sha256Update(sha256Ctx *c, const uint8_t *p, size_t len) {
  c->len += len;
  while(len) {
    uint32_t k = 64 - c->n;
    if(k > len) { k = (uint32_t)len; }
    memcpy(c->buf + c->n, p, k);
    c->n += k; p += k; len -= k;
    if(c->n == 64) { sha256Block(c, c->buf); c->n = 0; }
  }
}

static void sha256Final(sha256Ctx *c, char outHex[65]) {
  uint64_t bits = c->len * 8; // message length captured before padding
  uint8_t pad = 0x80, zero = 0;
  sha256Update(c, &pad, 1);
  while(c->n != 56) { sha256Update(c, &zero, 1); }
  uint8_t lenb[8];
  for(int i = 0; i < 8; i++) { lenb[i] = (uint8_t)(bits >> (56 - i*8)); }
  sha256Update(c, lenb, 8);
  for(int i = 0; i < 8; i++) { sprintf(outHex + i*8, "%08X", c->s[i]); }
  outHex[64] = 0;
}

// Plot-regression drivers (graphs_cov.txt). Each graph is rendered by XEQ of a small RPN program ending in SNAP (G1..G6, staged by covLoadGraphPgms), i.e.
// in the real programmed UI context, and pinned by a SHA-256 of the SNAP screen capture:
//   EQN Draw_y^x: G1 - X.SWAP the formula in from the X string, then Draw it;
//   ADV PLTf    : G2 - program plot (PGMPLT ->00 via R00, then PLTf 'x');
//   PLOT PLSTAT : G3 - statistics plot from the seeded sums;
//   REGR SCATR  : G4 - scatter plot from the same seeded sums;
//   REGR ASSESS : G5 - BestF 1 selects the linear model in-program, then ASSESS (PLOT_LR) lays out the assessment (a0/a1/r^2/fit line);
//   REGR HISTO  : G6 - HISTOX builds the HISTO matrix (auto bins) from the sums, then HPLOT draws the histogram;
//   REGR CENTRL : G7 - CENTRL (PLOT_ORTHOF) draws the centroid/orthogonal-fit plot;
//   REGR HNORM  : G8 - HISTOX builds the HISTO matrix, then HNORM draws the histogram with the normal (Gauss) fit overlay;
//   REGR ASSESS : G9 - BestF 8 selects the power model in-program, then ASSESS draws that assessment (programmed model selection).
// Every plot program renders self-contained: fnPlotStat starts the requested plot regardless of the plot on screen (an explicit request
// resets lastPlotMode and, for HPLOT, the leftover fit selection; HNORM's sums takeover is restored at the next plot), so the G programs
// can run in any order. G5 pins its fit model in-program because the chosen model (lrChosen, set by CENTRL) is persistent user state.
// covBmpName numbers the bitmap (c47plotTest<N>.bmp) so every graph stays on disk; covHashBmp pins its SHA-256.
void covEqSet(uint16_t which) {
  // Stage the fallback formula G1 swaps out; also allocates the formula slot and the solver variable. The plot range comes from the stack on the XEQ line.
  if(numberOfFormulae == 0) {
    fnEqNew(NOPARAM);
  }
  setEquation(currentFormula, which == 1 ? "SIN(X)" : "X^2");
  currentSolverVariable = findOrAllocateNamedVariable("X");
}

void covEqClear(uint16_t unusedButMandatoryParameter) {
  // Delete every formula so a following program plot runs from a true no-equation state (numberOfFormulae 0, allFormulae NULL). A program plot needs no formula,
  // so this exposes it to the no-equation guard in fnEqSolvGraph, which G2 masks by inheriting a formula from the equation plot before it. See graphs_cov.txt G2b.
  while(numberOfFormulae > 0) {
    deleteEquation(0);
  }
}

// Two-byte program opcode: the high bit on the first byte marks that a second opcode byte follows (the decoder's (op & 0x80) convention).
#define OP2(itm) (uint8_t)(((itm) >> 8) | 0x80), (uint8_t)((itm) & 0xff)

void covLoadUndoErrPgms(uint16_t unusedButMandatoryParameter) {
  // Error-handling programs for undo_on_error.txt, each built to stop on an error so the case reads the stack the run leaves. The flags come from the case, not
  // the program. A trailing 9 is the marker a run reaches only when the error is ignored (IGN1ER), so its presence in X tells a carry-on from a stop.
  static const uint8_t pgmES[] = {                                                  // ES: one type error, the same whatever SPCRES and CPXRES are
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'E', 'S',
    ITM_LITERAL, STRING_REAL34, 2, '5', '5', ITM_FILL,                              // 55 FILL
    ITM_LITERAL, STRING_REAL34, 1, '7',                                             // 7
    ITM_LITERAL, STRING_LABEL_VARIABLE, 2, 'X', 'Y',                                // "XY"
    ITM_DIV,                                                                        // 7 / "XY" raises a data type error
    ITM_LITERAL, STRING_REAL34, 1, '9',                                             // 9 marker
    OP2(ITM_END),
  };
  static const uint8_t pgmED1[] = {                                                 // ED1: 1/0 then ->I; SPCRES decides whether 1/0 is absorbed to Infinity or is the first error
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'E', 'D', '1',
    ITM_LITERAL, STRING_REAL34, 2, '5', '5', ITM_FILL,
    ITM_LITERAL, STRING_REAL34, 1, '1',
    ITM_LITERAL, STRING_REAL34, 1, '2',
    ITM_ADD,                                                                        // 3
    ITM_LITERAL, STRING_REAL34, 1, '0',
    ITM_1ONX,                                                                       // 1/0
    OP2(ITM_RI),                                                                    // ->I, errors on Infinity
    ITM_LITERAL, STRING_REAL34, 1, '9',
    OP2(ITM_END),
  };
  static const uint8_t pgmED2[] = {                                                 // ED2: sqrt(-1) then a type error; CPXRES decides whether sqrt(-1) is absorbed to a complex or is the first error
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'E', 'D', '2',
    ITM_LITERAL, STRING_REAL34, 2, '5', '5', ITM_FILL,
    ITM_LITERAL, STRING_REAL34, 1, '1',
    ITM_LITERAL, STRING_REAL34, 1, '2',
    ITM_ADD,                                                                        // 3
    ITM_LITERAL, STRING_REAL34, 1, '1',
    ITM_CHS,                                                                        // -1
    ITM_SQUAREROOTX,                                                                // sqrt(-1)
    ITM_LITERAL, STRING_LABEL_VARIABLE, 2, 'X', 'Y',
    ITM_DIV,                                                                        // "XY" over the complex raises a data type error
    ITM_LITERAL, STRING_REAL34, 1, '9',
    OP2(ITM_END),
  };
  static const uint8_t pgmEF1[] = {                                                 // EF1: the error is the first step, the stack comes from the case
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'E', 'F', '1',
    ITM_DIV,
    OP2(ITM_END),
  };
  static const uint8_t pgmENS[] = {                                                 // ENS: the error happens one subroutine level down
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'E', 'N', 'S',
    ITM_LITERAL, STRING_REAL34, 2, '5', '5', ITM_FILL,
    ITM_XEQ, STRING_LABEL_VARIABLE, 3, 'E', 'N', 'B',
    ITM_LITERAL, STRING_REAL34, 1, '9',
    OP2(ITM_END),
  };
  static const uint8_t pgmENB[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'E', 'N', 'B',
    ITM_LITERAL, STRING_REAL34, 1, '7',
    ITM_LITERAL, STRING_LABEL_VARIABLE, 2, 'X', 'Y',
    ITM_DIV,                                                                        // 7 / "XY" raises the error in the subroutine
    OP2(ITM_END),
  };
  static const uint8_t pgmEDD[] = {                                                 // EDD: two real errors; IGN1ER ignores the first, the second still stops
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'E', 'D', 'D',
    ITM_LITERAL, STRING_REAL34, 2, '5', '5', ITM_FILL,
    ITM_LITERAL, STRING_REAL34, 1, '7',
    ITM_LITERAL, STRING_LABEL_VARIABLE, 2, 'X', 'Y',
    ITM_DIV,                                                                        // first error
    ITM_LITERAL, STRING_REAL34, 1, '3',
    ITM_LITERAL, STRING_LABEL_VARIABLE, 2, 'A', 'B',
    ITM_DIV,                                                                        // second error
    ITM_LITERAL, STRING_REAL34, 1, '9',
    OP2(ITM_END),
  };
  covWriteAndLoadPgm(pgmES,  sizeof(pgmES));
  covWriteAndLoadPgm(pgmED1, sizeof(pgmED1));
  covWriteAndLoadPgm(pgmED2, sizeof(pgmED2));
  covWriteAndLoadPgm(pgmEF1, sizeof(pgmEF1));
  covWriteAndLoadPgm(pgmENS, sizeof(pgmENS));
  static const uint8_t pgmOK[] = {                                                  // OK: a clean RTN, run last to leave lastErrorCode clear for the next corpus file
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'O', 'K',
    ITM_RTN,
    OP2(ITM_END),
  };
  covWriteAndLoadPgm(pgmENB, sizeof(pgmENB));
  covWriteAndLoadPgm(pgmEDD, sizeof(pgmEDD));
  covWriteAndLoadPgm(pgmOK,  sizeof(pgmOK));
}

void covErrThenUndo(uint16_t unusedButMandatoryParameter) {
  // A program stopped by an error clears the launcher's undo snapshot, so a following UNDO must not pull the stack off the error state. Run ES (one error) then UNDO,
  // and the stack stays the error state ES leaves. On the broken build the snapshot survived, so UNDO restored the pre-run stack instead.
  calcRegister_t lbl = findNamedLabel("ES", GLOBAL_LABELS);
  if(lbl != INVALID_VARIABLE) {
    reallyRunFunction(ITM_XEQ, lbl);
    fnUndo(NOPARAM);
  }
}

static void covSetRegisterReal(calcRegister_t regist, int32_t value) {
  reallocateRegister(regist, dtReal34, 0, amNone);
  int32ToReal34(value, REGISTER_REAL34_DATA(regist));
}

static bool_t covRegisterIsReal(calcRegister_t regist, int32_t value) {
  real34_t expected;

  int32ToReal34(value, &expected);
  return getRegisterDataType(regist) == dtReal34 && real34CompareEqual(REGISTER_REAL34_DATA(regist), &expected);
}

static bool_t covRegisterIsShortInt(calcRegister_t regist, uint64_t value, uint32_t base) {
  return getRegisterDataType(regist) == dtShortInteger && *(REGISTER_SHORT_INTEGER_DATA(regist)) == value && getRegisterShortIntegerBase(regist) == base;
}

static void covLoadDataFileShortInt(const char *regist, const char *base) {
  // The named variable after the register is a new one, which clears lastErrorCode.
  FILE *f = fopen("c47regsTest.txt", "wb");
  if(f == NULL) {
    printf("\nCannot open c47regsTest.txt for writing\n");
    abortTest();
    return;
  }
  fprintf(f, "DATA_FILE_REVISION\n0\nGLOBAL_REGISTERS\n1\n%s\nShoI\n+0xff%s\nNAMED_VARIABLES\n1\nSIBV\nReal\n3\n", regist, base);
  fclose(f);
  fnDeleteVariable(findNamedVariable("SIBV"));
  lastErrorCode = ERROR_NONE;
  fnLoadRegisters(NOPARAM);
}

void covRestoreShortIntBase(uint16_t which) {
  // The base of a short integer a file supplies: a register in a state file (0) and in a data file (1), a binary and a text literal in a program file (2), the integer
  // entry in a state file and in a config register (3), a register and the integer entry in backup.cfg (4). A number of a base outside 2 to 16, which fnChangeBase
  // refuses, must be refused with the error of closeNIM: the register or X keeps its value, or is cleared where backup.cfg restores the registers as they are. What
  // follows it in the file must be loaded, the program must stop on the literal, and the listing must show no base for it. The base of the integer entry must be 0, no
  // base. X is 1 when all of it is as expected.
  static const uint32_t base[]  = {0, 1, 2, 16, 17, 200};
  static const bool_t   valid[] = {false, false, true, true, false, false};
  static const char * const fileBase[] = {"", "#0", "#1", "#2", "#16", "#17", "#528", " 10", " 200"};
  static const uint32_t fileBaseValue[] = {0, 0, 0, 2, 16, 0, 0, 10, 0};  // 0 where the base is refused; 528 is 16 in the 9 bits of the register tag
  bool_t correct = true;

  for(uint16_t i = 0; i < nbrOfElements(base) && which != 1; i++) {
    const uint8_t expectedError = valid[i] ? ERROR_NONE : ERROR_INVALID_INTEGER_INPUT;
    const uint32_t entryBase = valid[i] ? base[i] : 0;
    const uint8_t pgm[] = {
      ITM_LBL, STRING_LABEL_VARIABLE, 3, 'S', 'I', (uint8_t)('A' + i),
      ITM_LITERAL, BINARY_SHORT_INTEGER, (uint8_t)base[i], 255, 0, 0, 0, 0, 0, 0, 0,
      (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
      ITM_LBL, STRING_LABEL_VARIABLE, 3, 'S', 'J', (uint8_t)('A' + i),
      ITM_LITERAL, STRING_SHORT_INTEGER, (uint8_t)base[i], 1, '1',
      (uint8_t)((ITM_END >> 8) | 0x80), (uint8_t)(ITM_END & 0xff),
    };
    const char label[2][4] = {{'S', 'I', (char)('A' + i), 0}, {'S', 'J', (char)('A' + i), 0}};

    lastErrorCode = ERROR_NONE;
    switch(which) {
      case 0: {
        convertUInt64ToShortIntegerRegister(0, 255, base[i], 0);
        allocateLocalRegisters(1);
        covSetRegisterReal(FIRST_LOCAL_REGISTER, 3);
        fnSave(SM_STATE_SAVE);
        covSetRegisterReal(0, 7);
        covSetRegisterReal(FIRST_LOCAL_REGISTER, 4);
        fnLoad(LM_STATE_LOAD);
        correct = correct && lastErrorCode == expectedError && temporaryInformation == (valid[i] ? TI_STATEFILE_RESTORED : TI_NO_INFO);
        correct = correct && (valid[i] ? covRegisterIsShortInt(0, 255, base[i]) : covRegisterIsReal(0, 7)) && covRegisterIsReal(FIRST_LOCAL_REGISTER, 3);
        break;
      }

      case 2: {
        covWriteAndLoadPgm(pgm, sizeof(pgm));
        for(uint16_t text = 0; text < 2; text++) {
          const calcRegister_t lbl = findNamedLabel(label[text], GLOBAL_LABELS);

          lastErrorCode = ERROR_NONE;
          covSetRegisterReal(REGISTER_X, 7);
          fnExecute(lbl);
          correct = correct && lastErrorCode == expectedError && (valid[i] || *currentStep == ITM_LITERAL);
          correct = correct && (valid[i] ? covRegisterIsShortInt(REGISTER_X, text ? 1 : 255, base[i]) : covRegisterIsReal(REGISTER_X, 7));
          decodeOneStep(labelList[lbl - FIRST_LABEL].instructionPointer);
          correct = correct && (strstr(tmpString, "??") == NULL) == valid[i];
          correct = correct && (text ? decodedIntegerBase == entryBase : getRegisterShortIntegerBase(TEMP_REGISTER_1) == (valid[i] ? base[i] : 10));
        }
        break;
      }

      case 3: {
        lastIntegerBase = base[i];
        fnSave(SM_STATE_SAVE);
        fnLoad(LM_STATE_LOAD);
        correct = correct && lastIntegerBase == entryBase;
        lastIntegerBase = base[i];
        fnStoreConfig(0);
        lastIntegerBase = 0;
        fnRecallConfig(0);
        correct = correct && lastIntegerBase == entryBase;
        break;
      }

      default: {
        convertUInt64ToShortIntegerRegister(0, 255, base[i], 0);
        lastIntegerBase = base[i];
        loadTestPrograms = false;
        saveCalc();
        covSetRegisterReal(0, 7);
        restoreCalc();
        correct = correct && lastErrorCode == expectedError && (valid[i] ? covRegisterIsShortInt(0, 255, base[i]) : covRegisterIsReal(0, 0));
        correct = correct && lastIntegerBase == entryBase;
      }
    }
  }

  for(uint16_t i = 0; i < nbrOfElements(fileBase) && which == 1; i++) {
    covSetRegisterReal(0, 7);
    covLoadDataFileShortInt("R000", fileBase[i]);
    correct = correct && lastErrorCode == (fileBaseValue[i] != 0 ? ERROR_NONE : ERROR_INVALID_INTEGER_INPUT) && temporaryInformation == (fileBaseValue[i] != 0 ? TI_DATA_LOADED : TI_NO_INFO);
    correct = correct && (fileBaseValue[i] != 0 ? covRegisterIsShortInt(0, 255, fileBaseValue[i]) : covRegisterIsReal(0, 7)) && covRegisterIsReal(findNamedVariable("SIBV"), 3);

    // X is lifted before the file is read, so a refused X must not show the bytes of the block it took
    for(calcRegister_t regist = REGISTER_X; regist <= getStackTop(); regist++) {
      covSetRegisterReal(regist, 5);
    }
    setSystemFlag(FLAG_ASLIFT);
    covLoadDataFileShortInt("RX", fileBase[i]);
    correct = correct && (fileBaseValue[i] != 0 ? covRegisterIsShortInt(REGISTER_X, 255, fileBaseValue[i]) : covRegisterIsReal(REGISTER_X, 0)) && covRegisterIsReal(REGISTER_Y, 5);
  }

  fnReset(CONFIRMED);
  lastErrorCode = ERROR_NONE;
  covSetRegisterReal(REGISTER_X, correct ? 1 : 0);
}

void covLoadGraphPgms(uint16_t unusedButMandatoryParameter) {
  // Build and import the graph programs through the official loader like program S (covLoadPgm). G2..G4 match the numbered bitmaps they snap.
  static const uint8_t pgmG1[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '1',    // LBL "G1"
    OP2(ITM_XSWAP),                                 // X.SWAP (formula <-> X string)
    ITM_DROP,                                       // DROP the old formula text
    OP2(ITM_DRAW),                                  // Draw y^x
    OP2(ITM_PLTFCNS),                               // PLTFCNS (plot menu up, as interactive Draw shows it)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmG2[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '2',    // LBL "G2"
    OP2(ITM_PGMPLT), INDIRECT_REGISTER, 0,          // PGMPLT ->00
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'x',   // PLTf 'x'
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmG3[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '3',    // LBL "G3"
    OP2(ITM_PLOT_STAT),                             // PLSTAT
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmG4[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '4',    // LBL "G4"
    OP2(ITM_PLOT_SCATR),                            // SCATR
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  // G5 (REGR ASSESS): ASSESS (PLOT_LR) lays out the linear-regression assessment
  // (fit coefficients a0/a1, r-squared, and the fit line) from the seeded "STATS"
  // sums. BestF 1 selects the linear model in-program (the power-on default), so
  // the pinned render is immune to a fit model chosen by an earlier plot (CENTRL
  // sets the orthogonal model) - and doubles as the programmed-model-selection
  // demonstration: BestF <mask> then ASSESS assesses that model.
  static const uint8_t pgmG5[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '5',    // LBL "G5"
    OP2(ITM_BESTF), 0, CF_LINEAR_FITTING,           // BestF 1 (linear model; big-endian 16-bit value)
    OP2(ITM_PLOT_ASSESS),                           // ASSESS (PLOT_LR)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  // G6 (REGR HISTO): HISTOX builds the "HISTO" matrix from the seeded "STATS"
  // sums (bins auto-default to ceil(sqrt(N)) - no interactive entry), then HPLOT
  // renders the histogram. Programming the HISTOX build is the step that makes
  // the previously "interactive only" histogram reachable headlessly.
  static const uint8_t pgmG6[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '6',    // LBL "G6"
    OP2(ITM_HISTOX),                                // HISTOX (build HISTO matrix from STATS X)
    OP2(ITM_HPLOT),                                 // HPLOT  (draw the histogram)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  // G7 (REGR CENTRL): the centroid/orthogonal-fit plot (PLOT_ORTHOF) from the
  // seeded "STATS" sums; selects the orthogonal model itself, no setup needed.
  static const uint8_t pgmG7[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '7',    // LBL "G7"
    OP2(ITM_PLOT_CENTRL),                           // CENTRL (PLOT_ORTHOF)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  // G8 (REGR HNORM): HISTOX builds the "HISTO" matrix, then HNORM draws the
  // histogram with the normal (Gauss) fit overlay. HNORM retargets the sums at
  // the HISTO matrix; fnPlotStat/HISTOX restore them at the next plot, so G8
  // stays order-independent like the rest.
  static const uint8_t pgmG8[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '8',    // LBL "G8"
    OP2(ITM_HISTOX),                                // HISTOX (build HISTO matrix from STATS X)
    OP2(ITM_HNORM),                                 // HNORM  (histogram + normal fit)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  // G9 (REGR ASSESS, power model): the same programmed model-selection pattern as
  // G5 with the power fit - proves a program can select any model and assess it.
  static const uint8_t pgmG9[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'G', '9',    // LBL "G9"
    OP2(ITM_BESTF), 0, CF_POWER_FITTING,            // BestF 8 (power model y = a0*x^a1)
    OP2(ITM_PLOT_ASSESS),                           // ASSESS (PLOT_LR)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  covWriteAndLoadPgm(pgmG1, sizeof(pgmG1));
  covWriteAndLoadPgm(pgmG2, sizeof(pgmG2));
  covWriteAndLoadPgm(pgmG3, sizeof(pgmG3));
  covWriteAndLoadPgm(pgmG4, sizeof(pgmG4));
  covWriteAndLoadPgm(pgmG5, sizeof(pgmG5));
  covWriteAndLoadPgm(pgmG6, sizeof(pgmG6));
  covWriteAndLoadPgm(pgmG7, sizeof(pgmG7));
  covWriteAndLoadPgm(pgmG8, sizeof(pgmG8));
  covWriteAndLoadPgm(pgmG9, sizeof(pgmG9));
}

// In-suite pin for realToDouble() (fnRealToDouble in registerValueConversions.c), the graph engine's real_t to double conversion. Up to 19 coefficient
// digits go into a uint64_t and one exact power of ten scales them, so a real of 15 digits or fewer whose scaling exponent stays within +-22 is a
// single rounding and must match the host's correctly rounded strtod of the same decimal bit for bit; that host path, decNumberToString then strtod,
// is what the device ran before. Past the envelope the pin is a ulp distance: 1 for 16 to 19 digits, 2 for a truncated coefficient, 7 on the 10^22
// stepping path, the bounds a 21 M-vector fuzz against MPFR established. The count of failing vectors lands in X.
static uint64_t _dblBits(double d) {
  uint64_t u;
  memcpy(&u, &d, sizeof(u));
  return u;
}

static int64_t _dblOrdered(double d) {
  uint64_t u = _dblBits(d);
  return (u & 0x8000000000000000ULL) ? (int64_t)(0x8000000000000000ULL - u) : (int64_t)u;
}

static bool_t _ulpWithin(double a, double b, int64_t n) {
  int64_t d = _dblOrdered(a) - _dblOrdered(b);
  return (d < 0 ? -d : d) <= n;
}

static double _realToDoubleOf(const char *str, double *host) {    // the conversion under test, and the host reference for the same decimal
  real_t r;
  char buf[128];
  double d;
  stringToReal(str, &r, &ctxtReal39);
  decNumberToString((decNumber *)&r, buf);
  *host = strtod(buf, NULL);
  realToDouble(&r, &d);
  return d;
}

void covRealToDouble(uint16_t unusedButMandatoryParameter) {
  static const struct { const char *str; int64_t ulp; } vec[] = {
    // 15 digits or fewer, scaling exponent within +-22: a single rounding, bit-identical to host strtod
    {"1",                                       0 },
    {"-1",                                      0 },
    {"3.5",                                     0 },
    {"0.1",                                     0 },
    {"50.000838",                               0 },
    {"3.14159265358979",                        0 },
    {"-2.5E10",                                 0 },
    {"6.674E-11",                               0 },
    {"1E22",                                    0 },  // the last exact power in the table
    {"1E-22",                                   0 },
    {"123456789012345",                         0 },
    {"1.23456789012345E-8",                     0 },
    // 16 to 19 digits: every digit reaches the uint64_t, the first rounding is the conversion off it
    {"9007199254740993",                        1 },  // 2^53 + 1
    {"3.1415926535897931",                      1 },
    {"1234567890123456789",                     1 },
    // longer coefficients are truncated to 17..19 digits
    {"2.718281828459045235360287471352662",     2 },  // 34 digits, a graph range register's worth
    {"1.2345678901234567890123456789012345678", 2 },  // 38 digits
    // the 10^22 stepping path
    {"1E300",                                   7 },
    {"2.5E-300",                                7 },
    {"1.7976931348623157E308",                  7 },  // DBL_MAX
    {"2.2250738585072014E-308",                 7 },  // DBL_MIN
    {"4.9E-324",                                7 },  // the subnormal floor
  };
  static const struct { const char *str; bool_t inf; bool_t neg; } edge[] = {   // specials, signed zeros and the real_t exponent range
    {"NaN",       false, false },
    {"Infinity",  true,  false },
    {"-Infinity", true,  true  },
    {"0",         false, false },
    {"-0",        false, true  },
    {"1E6144",    true,  false },
    {"-1E6144",   true,  true  },
    {"1E-6143",   false, false },
    {"-1E-6143",  false, true  },
  };
  uint32_t fails = 0;

  for(uint32_t i = 0; i < sizeof(vec) / sizeof(vec[0]); i++) {
    double host;
    double got = _realToDoubleOf(vec[i].str, &host);
    if(vec[i].ulp == 0 ? _dblBits(got) != _dblBits(host) : !_ulpWithin(got, host, vec[i].ulp)) {
      printf("\nrealToDouble(%s) = %.17e, host strtod %.17e, allowed %lld ulp\n", vec[i].str, got, host, (long long)vec[i].ulp);
      fails++;
    }
  }
  for(uint32_t i = 0; i < sizeof(edge) / sizeof(edge[0]); i++) {
    real_t r;
    double d;
    stringToReal(edge[i].str, &r, &ctxtReal39);
    realToDouble(&r, &d);
    if(i == 0 ? !isnan(d) : ((isinf(d) != 0) != edge[i].inf || (!isinf(d) && d != 0) || (signbit(d) != 0) != edge[i].neg)) {   // glibc's isinf is -1 for -inf
      printf("\nrealToDouble(%s) = %.17e\n", edge[i].str, d);
      fails++;
    }
  }

  longInteger_t li;
  longIntegerInit(li);
  uInt32ToLongInteger(fails, li);
  convertLongIntegerToLongIntegerRegister(li, REGISTER_X);
  longIntegerFree(li);
}

/**
 * Exercises the wide-real to Real34 result boundary.
 */
void covResultConversion(uint16_t which) {
  real_t real, imaginary;

  switch(which) {
    case 0:
      stringToReal("5.0000000000000000000000000000000000000001E-6177", &real, &ctxtReal75);
      convertRealToResultRegister(&real, REGISTER_X, amNone);
      break;
    case 1:
      stringToReal("-5.0000000000000000000000000000000000000001E-6177", &real, &ctxtReal75);
      convertRealToResultRegister(&real, REGISTER_X, amNone);
      break;
    case 2:
      stringToReal("4.9999999999999999999999999999999999999999E-6177", &real, &ctxtReal75);
      convertRealToResultRegister(&real, REGISTER_X, amNone);
      break;
    case 3:
      stringToReal("5.0000000000000000000000000000000000000001E-6177", &real, &ctxtReal75);
      stringToReal("-5.0000000000000000000000000000000000000001E-6177", &imaginary, &ctxtReal75);
      convertComplexPartsToResultRegister(&real, &imaginary, REGISTER_X);
      break;
    case 4:
      stringToReal("Infinity", &real, &ctxtReal75);
      stringToReal("-0", &imaginary, &ctxtReal75);
      convertComplexPartsToResultRegister(&real, &imaginary, REGISTER_X);
      break;
    default:
      stringToReal("1.2345000000000000000000000000000000000001", &real, &ctxtReal75);
      convertRealToResultRegister(&real, REGISTER_X, amNone);
      break;
  }
}

/**
 * Applies the common result policy to an input supplied by the corpus.
 */
void covAdjustResult(uint16_t which) {
  calcRegister_t result = which == 0 ? REGISTER_X : REGISTER_Y;
  if(saveLastX()) {
    adjustResult(result, false, false, result, -1, -1);
  }
}

// The on-disk name of graph <which>'s bitmap. covBmpName points the SNAP capture at it and covHashBmp reads it back; one builder keeps the two from drifting.
static void covPlotBmpName(char *out, uint16_t which) {
  sprintf(out, "c47plotTest%u.bmp", which);
}

void covBmpName(uint16_t which) {
  // Point the next SNAP capture at c47plotTest<FARG>.bmp; the override is consumed by one capture, so this runs before each XEQ of a graph program.
  covPlotBmpName(_ioFileNameOverride, which);
  // Delete any stale copy first: a graph program that errors before its SNAP leaves no file, so covHashBmp fails instead of hashing an old bitmap - a false pass.
  remove(_ioFileNameOverride);
}

void covHashBmp(uint16_t which) {
  // SHA-256 the numbered Test bitmap the graph program's SNAP just wrote; the 64-digit hex lands in X for the corpus to compare against the reference.
  char bmpName[24];
  covPlotBmpName(bmpName, which);
  FILE *bmp = fopen(bmpName, "rb");
  if(bmp == NULL) {
    printf("\nCannot open %s\n", bmpName);
    abortTest();
    return;
  }
  sha256Ctx ctx;
  sha256Init(&ctx);
  uint8_t buf[4096];
  size_t got;
  while((got = fread(buf, 1, sizeof(buf), bmp)) > 0) {
    sha256Update(&ctx, buf, got);
  }
  fclose(bmp);
  char hex[65];
  sha256Final(&ctx, hex);
  reallocateRegister(REGISTER_X, dtString, TO_BLOCKS(stringByteLength(hex) + 1), amNone);
  strcpy(REGISTER_STRING_DATA(REGISTER_X), hex);
  calcMode = CM_NORMAL; // leave the graph view so a reordered corpus is unaffected
}

// Nested SOLVE/INT/PLOT drivers (nested_cov.txt). The programs are the AN0022 nested examples (docs/appnotes/sources/AN0022/func.txt) without the
// appnote's presentation steps (title STO A, SNAP, PAUSE); the numeric outers leave their result in X for the corpus to assert, the plot outers end
// in SNAP for the c47plotTest11..14.bmp hash gates. Inner building blocks:
//   FX: f(x) = x^2 - p*x - 2 (x the solve variable, p a parameter);  RT: root of f from guesses 0/8 (PGMSLV FX, SOLVE x);
//   HT: h(t) = t;  IT: INT(0..x) t dt = x^2/2;  IY: INT(0..y) IT dx = y^3/6;  IG: INT(0..8) f dx;  IU: INT(0..u) f dx;
//   SI: INT(0..x) t dt - 2;  EQ: RT(p) - 2;  F2: x^2 - 2;  FP: 4/(1+x^2).
// Numeric outers: DBLINT = INT(0..2) IT dx = 4/3;  TRPINT = INT(0..2) IY dy = 2/3 (levels coupled through the limits);  SLVINT: SI(x)=0 -> x=2;
// SLVSLV: EQ(p)=0 -> p=1 (solver inside solver);  SLVF2: x^2-2=0 -> sqrt(2);  INTPI = INT(0..1) 4/(1+x^2) dx = pi.
// Plot outers: PLTROOT plots RT over p (root locus), PLTINTG plots IG over p (linear), PLTINT3 plots IU over u (cubic; p stored 0 in-program so the
// render is immune to the p SLVSLV or a PLTf sweep leaves behind), PLTDBL plots IY over y (cubic). All plots run from the no-formula state
// fnEqClearCov sets, so they gate the PGMPLT no-formula path.
void covShowShortInteger(uint16_t unusedButMandatoryParameter) {
  // SHOW of a short integer builds its digits in tmpString. Bytes 2401 to 2559 are not part of any line it fills, and SHOW_reset() clears 2400 and 2520 as line
  // starts, so a marker written there must be unchanged after SHOW has built the page for each base.
  const uint8_t base[] = {2, 4, 8, 10, 16};
  bool_t correct = true;

  for(uint16_t i = 0; i < nbrOfElements(base); i++) {
    convertUInt64ToShortIntegerRegister(0, UINT64_MAX, base[i], REGISTER_X);
    memset(tmpString + 2400, 0x5A, 160);
    fnC47Show(NOPARAM);
    for(uint16_t k = 1; k < 160; k++) {
      correct = correct && (k == 120 || (uint8_t)tmpString[2400 + k] == 0x5A);
    }
  }
  reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
  int32ToReal34(correct ? 1 : 0, REGISTER_REAL34_DATA(REGISTER_X));
  temporaryInformation = TI_NO_INFO;
}

void covLoadNestedPgms(uint16_t unusedButMandatoryParameter) {
  static const uint8_t pgmFX[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'F', 'X',    // LBL "FX"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'p',   // MVAR 'p'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_ENTER,                                      // ENTER
    ITM_MULT,                                       // x^2
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'p',         // RCL 'p'
    ITM_MULT,                                       // p*x
    ITM_SUB,                                        // x^2 - p*x
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // x^2 - p*x - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmRT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'R', 'T',    // LBL "RT"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'F', 'X', // PGMSLV 'FX'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '8',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'x',  // SOLVE 'x'
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmHT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'H', 'T',    // LBL "HT"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 't',   // MVAR 't'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 't',         // h(t) = t
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'T',    // LBL "IT"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'H', 'T', // PGMINT 'HT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // upper limit x
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 't', // INT(0..x) t dt
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIY[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'Y',    // LBL "IY"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'y',   // MVAR 'y'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'I', 'T', // PGMINT 'IT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'y',         // upper limit y
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..y) IT dx
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIG[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'G',    // LBL "IG"
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'F', 'X', // PGMINT 'FX'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '8',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..8) f dx
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIU[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'U',    // LBL "IU"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'u',   // MVAR 'u'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'F', 'X', // PGMINT 'FX'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'u',         // upper limit u
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..u) f dx
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSI[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'S', 'I',    // LBL "SI"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'H', 'T', // PGMINT 'HT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // upper limit x
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 't', // INT(0..x) t dt = x^2/2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // x^2/2 - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmEQ[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'E', 'Q',    // LBL "EQ"
    ITM_XEQ, STRING_LABEL_VARIABLE, 2, 'R', 'T',    // XEQ 'RT' (inner solve -> root in X)
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // root - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmF2[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'F', '2',    // LBL "F2"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_ENTER,                                      // ENTER
    ITM_MULT,                                       // x^2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // x^2 - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmFP[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'F', 'P',    // LBL "FP"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '4',       // 4
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_ENTER,                                      // ENTER
    ITM_MULT,                                       // x^2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',       // 1
    ITM_ADD,                                        // 1 + x^2
    ITM_DIV,                                        // 4 / (1 + x^2)
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmDBLINT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'D', 'B', 'L', 'I', 'N', 'T', // LBL "DBLINT"
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'I', 'T', // PGMINT 'IT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..2) (x^2/2) dx = 4/3
    OP2(ITM_END),                                   // END
  };
  // TRPINT and PLTDBL set ACC 1e-8 for their run and restore the 0 default before returning: three coupled integrator levels at the
  // full-precision default take ~10 minutes (measured 2026-07-22), far past the suite timeout; at 1e-8 TRPINT runs in ~5 s. DBLINT
  // stays at the full-precision default, so the 34-digit nested-integrator path keeps a gate.
  static const uint8_t pgmTRPINT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'T', 'R', 'P', 'I', 'N', 'T', // LBL "TRPINT"
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '8', // 1e-8
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC' (integrator convergence target)
    ITM_DROP,                                       // DROP the 1e-8
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'I', 'Y', // PGMINT 'IY'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'y', // INT(0..2) (y^3/6) dy = 2/3
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // 0
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC' (restore the full-precision default)
    ITM_DROP,                                       // DROP the 0, result back in X
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSLVINT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'S', 'L', 'V', 'I', 'N', 'T', // LBL "SLVINT"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'S', 'I', // PGMSLV 'SI'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'x',  // SOLVE 'x' -> x = 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSLVSLV[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'S', 'L', 'V', 'S', 'L', 'V', // LBL "SLVSLV"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'E', 'Q', // PGMSLV 'EQ'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'p',  // SOLVE 'p' -> p = 1
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSLVF2[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 5, 'S', 'L', 'V', 'F', '2', // LBL "SLVF2"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'F', '2', // PGMSLV 'F2'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'x',  // SOLVE 'x' -> sqrt(2)
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmINTPI[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 5, 'I', 'N', 'T', 'P', 'I', // LBL "INTPI"
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'F', 'P', // PGMINT 'FP'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..1) 4/(1+x^2) dx = pi
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTROOT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 7, 'P', 'L', 'T', 'R', 'O', 'O', 'T', // LBL "PLTROOT"
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'R', 'T', // PGMPLT 'RT'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'p',   // PLTf 'p' (root locus over p)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTINTG[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 7, 'P', 'L', 'T', 'I', 'N', 'T', 'G', // LBL "PLTINTG"
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'I', 'G', // PGMPLT 'IG'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'p',   // PLTf 'p' (linear in p)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTINT3[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 7, 'P', 'L', 'T', 'I', 'N', 'T', '3', // LBL "PLTINT3"
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // 0
    ITM_STO, STRING_LABEL_VARIABLE, 1, 'p',         // STO 'p' (clamp the FX parameter at 0 for a clean cubic)
    ITM_DROP,                                       // DROP the 0
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'I', 'U', // PGMPLT 'IU'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'u',   // PLTf 'u' (cubic in u)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTDBL[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'P', 'L', 'T', 'D', 'B', 'L', // LBL "PLTDBL"
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '8', // 1e-8
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC' (a double integral per plotted sample; see the TRPINT note)
    ITM_DROP,                                       // DROP the 1e-8
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'I', 'Y', // PGMPLT 'IY'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'y',   // PLTf 'y' (cubic in y)
    OP2(ITM_SNAP),                                  // SNAP
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // 0
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC' (restore the full-precision default; after SNAP so the capture is untouched)
    ITM_DROP,                                       // DROP the 0
    OP2(ITM_END),                                   // END
  };
  covWriteAndLoadPgm(pgmFX, sizeof(pgmFX));
  covWriteAndLoadPgm(pgmRT, sizeof(pgmRT));
  covWriteAndLoadPgm(pgmHT, sizeof(pgmHT));
  covWriteAndLoadPgm(pgmIT, sizeof(pgmIT));
  covWriteAndLoadPgm(pgmIY, sizeof(pgmIY));
  covWriteAndLoadPgm(pgmIG, sizeof(pgmIG));
  covWriteAndLoadPgm(pgmIU, sizeof(pgmIU));
  covWriteAndLoadPgm(pgmSI, sizeof(pgmSI));
  covWriteAndLoadPgm(pgmEQ, sizeof(pgmEQ));
  covWriteAndLoadPgm(pgmF2, sizeof(pgmF2));
  covWriteAndLoadPgm(pgmFP, sizeof(pgmFP));
  covWriteAndLoadPgm(pgmDBLINT, sizeof(pgmDBLINT));
  covWriteAndLoadPgm(pgmTRPINT, sizeof(pgmTRPINT));
  covWriteAndLoadPgm(pgmSLVINT, sizeof(pgmSLVINT));
  covWriteAndLoadPgm(pgmSLVSLV, sizeof(pgmSLVSLV));
  covWriteAndLoadPgm(pgmSLVF2, sizeof(pgmSLVF2));
  covWriteAndLoadPgm(pgmINTPI, sizeof(pgmINTPI));
  covWriteAndLoadPgm(pgmPLTROOT, sizeof(pgmPLTROOT));
  covWriteAndLoadPgm(pgmPLTINTG, sizeof(pgmPLTINTG));
  covWriteAndLoadPgm(pgmPLTINT3, sizeof(pgmPLTINT3));
  covWriteAndLoadPgm(pgmPLTDBL, sizeof(pgmPLTDBL));
}

void covLoadCsolvePgms(uint16_t unusedButMandatoryParameter) {
  // Programs for csolve_cov.txt. CF<x> is a function of z, and CD<x> selects it with PGMSLV, runs CSOLVE 'z' and then stores to R01, a step an error leaves out. CFN
  // declares z after p. CDG solves CMG, a real function with a CSOLVE inside, and CDH runs CSOLVE and then SOLVE on the two variables of one program.
  // CDT solves CFT, a real function that runs the FV key. FXC, RTC and PLTRTC are the plot of a CSOLVE of AN0022, without the title and the PAUSE.
  static const uint8_t pgmCF4[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', '4',                 // LBL "CF4"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_ENTER,                                                        // ENTER
    ITM_MULT,                                                         // z^2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '4',                         // 4
    ITM_ADD,                                                          // z^2 + 4
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCF2[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', '2',                 // LBL "CF2"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_ENTER,                                                        // ENTER
    ITM_MULT,                                                         // z^2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    ITM_SUB,                                                          // z^2 - 2
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFE[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'E',                 // LBL "CFE"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_EXP,                                                          // e^z
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_MULT,                                                         // z e^z
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_ADD,                                                          // z e^z + 1
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFS[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'S',                 // LBL "CFS"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_sin,                                                          // sin z
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    ITM_SUB,                                                          // sin z - 2
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFK[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'K',                 // LBL "CFK"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',                         // 5
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFN[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'N',                 // LBL "CFN"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'p',                     // MVAR 'p'
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_ENTER,                                                        // ENTER
    ITM_MULT,                                                         // z^2
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'p',                           // RCL 'p'
    ITM_ADD,                                                          // z^2 + p
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFP[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'P',                 // LBL "CFP"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'p',                     // MVAR 'p'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_ENTER,                                                        // ENTER
    ITM_MULT,                                                         // z^2
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'p',                           // RCL 'p'
    ITM_ADD,                                                          // z^2 + p
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCHT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'H', 'T',                 // LBL "CHT"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 't',                     // MVAR 't'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 't',                           // RCL 't'
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFI[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'I',                 // LBL "CFI"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_ENTER,                                                        // ENTER
    ITM_MULT,                                                         // z^2
    ITM_STO, STRING_LABEL_VARIABLE, 1, 'q',                           // STO 'q'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 3, 'C', 'H', 'T',         // PGMINT 'CHT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',                         // 0
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 't',              // INT(0..2) t dt = 2, variable 't'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'q',                           // RCL 'q'
    ITM_ADD,                                                          // z^2 + 2
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFC[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'C',                 // LBL "CFC"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'z',                           // RCL 'z'
    ITM_ENTER,                                                        // ENTER
    ITM_MULT,                                                         // z^2
    ITM_STO, STRING_LABEL_VARIABLE, 1, 'q',                           // STO 'q'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',                         // 5
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', '2',         // PGMSLV 'CF2'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'q',                           // RCL 'q'
    ITM_ADD,                                                          // z^2 + sqrt(2)
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFR[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'R',                 // LBL "CFR"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'z',                     // MVAR 'z'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',                         // 5
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'R',         // PGMSLV 'CFR', this program
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z', refused at the first level past the limit
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCMG[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'M', 'G',                 // LBL "CMG"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'p',                     // MVAR 'p'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',                         // 5
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'P',         // PGMSLV 'CFP'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_MAGNITUDE,                                                    // |z| = sqrt(p)
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '3',                         // 3
    ITM_SUB,                                                          // sqrt(p) - 3
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'T',                 // LBL "CFT"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'm',                     // MVAR 'm'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'm',                           // RCL 'm'
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'P', 'M', 'T',                 // STO 'PMT'
    OP2(VAR_FV),                                                      // FV, solved: -(1000 1.05^10 + m (1.05^10 - 1) / 0.05)
    ITM_LITERAL, STRING_LONG_INTEGER, 4, '2', '0', '0', '0',          // 2000
    ITM_ADD,                                                          // FV + 2000
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFU[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'U',                 // LBL "CFU", the number in X
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCFJ[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'F', 'J',                 // LBL "CFJ"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'm',                     // MVAR 'm'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '3',                         // 3
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    OP2(ITM_SIGMAn), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'U',         // the sum of CFU from 1 to 3, 6
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'm',                           // RCL 'm'
    ITM_MULT,                                                         // 6 m
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCGV[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'G', 'V',                 // LBL "CGV"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'm',                     // MVAR 'm'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '3',                         // 3
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'G', 'V',         // PGMSLV 'CGV', this program
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'm',                    // SOLVE 'm', refused at the first level past the limit
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDV[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'V',                 // LBL "CDV"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'G', 'V',         // PGMSLV 'CGV'
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'm',                    // SOLVE 'm'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCGW[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'G', 'W',                 // LBL "CGW"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 't',                     // MVAR 't'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 3, 'C', 'G', 'W',         // PGMINT 'CGW', this program
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',                         // 0
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 't',              // the integral from 0 to 2, refused at the first level past the limit
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDW[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'W',                 // LBL "CDW"
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 3, 'C', 'G', 'W',         // PGMINT 'CGW'
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 't',              // the integral, variable 't'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCGN[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'G', 'N',                 // LBL "CGN"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'n',                     // MVAR 'n'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'n',                           // RCL 'n'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    ITM_MULT,                                                         // 2 n
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCGO[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'G', 'O',                 // LBL "CGO"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'm',                     // MVAR 'm'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'm',                           // RCL 'm', on the stack below the derivative
    OP2(ITM_PGMDRV), STRING_LABEL_VARIABLE, 3, 'C', 'G', 'N',         // PGMDRV 'CGN'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '3',                         // 3
    OP2(ITM_F1DRV), STRING_LABEL_VARIABLE, 1, 'n',                    // f' of CGN at 3, 2
    ITM_MULT,                                                         // 2 m
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '4',                         // 4
    ITM_SUB,                                                          // 2 m - 4
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCGM[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'G', 'M',                 // LBL "CGM"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'm',                     // MVAR 'm'
    OP2(ITM_PGMDRV), STRING_LABEL_VARIABLE, 3, 'C', 'G', 'N',         // PGMDRV 'CGN'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '3',                         // 3
    OP2(ITM_F1DRV), STRING_LABEL_VARIABLE, 1, 'n',                    // f' of CGN at 3, 2
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'm',                           // RCL 'm'
    ITM_MULT,                                                         // 2 m
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '4',                         // 4
    ITM_SUB,                                                          // 2 m - 4
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCD4[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', '4',                 // LBL "CD4"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', '4',         // PGMSLV 'CF4'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDE[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'E',                 // LBL "CDE"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'E',         // PGMSLV 'CFE'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDS[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'S',                 // LBL "CDS"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'S',         // PGMSLV 'CFS'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDK[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'K',                 // LBL "CDK"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'K',         // PGMSLV 'CFK'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01, skipped after an error
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '7', '7',                    // 77
    ITM_STO, 2,                                                       // STO 02
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDN[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'N',                 // LBL "CDN"
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '9',                         // 9
    ITM_STO, STRING_LABEL_VARIABLE, 1, 'p',                           // STO 'p'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',                         // 5
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'N',         // PGMSLV 'CFN'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDI[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'I',                 // LBL "CDI"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'I',         // PGMSLV 'CFI'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDC[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'C',                 // LBL "CDC"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'C',         // PGMSLV 'CFC'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDR[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'R',                 // LBL "CDR"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'R',         // PGMSLV 'CFR'
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'T',                 // LBL "CDT"
    OP2(ITM_ENDP),                                                    // End mode
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '1', '0',                    // 10
    ITM_STO, STRING_LABEL_VARIABLE, 5, 'N', 'P', 'P', 'E', 'R',       // STO 'NPPER'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',                         // 5
    ITM_STO, STRING_LABEL_VARIABLE, 4, 'I', '%', '/', 'a',            // STO 'I%/a'
    ITM_LITERAL, STRING_LONG_INTEGER, 4, '1', '0', '0', '0',          // 1000
    ITM_STO, STRING_LABEL_VARIABLE, 2, 'P', 'V',                      // STO 'PV'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_STO, STRING_LABEL_VARIABLE, 6, 'P', 'P', 'E', 'R', '/', 'a',  // STO 'PPER/a'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_STO, STRING_LABEL_VARIABLE, 6, 'C', 'P', 'E', 'R', '/', 'a',  // STO 'CPER/a'
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'T',         // PGMSLV 'CFT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',                         // 0
    ITM_LITERAL, STRING_LONG_INTEGER, 3, '1', '0', '0',               // 100
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'm',                    // SOLVE 'm'
    ITM_STO, 1,                                                       // STO 01
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDJ[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'J',                 // LBL "CDJ"
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'J',         // PGMINT 'CFJ'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',                         // 0
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'm',              // the integral of 6 m from 0 to 2
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDG[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'G',                 // LBL "CDG"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'M', 'G',         // PGMSLV 'CMG'
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'p',                    // SOLVE 'p'
    ITM_STO, 1,                                                       // STO 01, not run after an error
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmCDH[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'C', 'D', 'H',                 // LBL "CDH"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'C', 'F', 'P',         // PGMSLV 'CFP'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '4',                         // 4
    ITM_STO, STRING_LABEL_VARIABLE, 1, 'p',                           // STO 'p'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',                         // 5
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'z',                   // CSOLVE 'z'
    ITM_STO, 1,                                                       // STO 01
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '3',                         // 3
    ITM_STO, STRING_LABEL_VARIABLE, 1, 'z',                           // STO 'z'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',                         // 0
    ITM_LITERAL, STRING_LONG_INTEGER, 3, '-', '2', '0',               // -20
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'p',                    // SOLVE 'p'
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmFXC[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'F', 'X', 'C',                 // LBL "FXC"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',                     // MVAR 'x'
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'p',                     // MVAR 'p'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',                           // RCL 'x'
    ITM_ENTER,                                                        // ENTER
    ITM_MULT,                                                         // x^2
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',                           // RCL 'x'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'p',                           // RCL 'p'
    ITM_MULT,                                                         // p x
    ITM_SUB,                                                          // x^2 - p x
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    ITM_ADD,                                                          // x^2 - p x + 2
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmRTC[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 3, 'R', 'T', 'C',                 // LBL "RTC"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 3, 'F', 'X', 'C',         // PGMSLV 'FXC'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',                         // 1
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',                         // 2
    OP2(ITM_CSOLVE), STRING_LABEL_VARIABLE, 1, 'x',                   // CSOLVE 'x'
    OP2(ITM_IM),                                                      // Im
    ITM_MAGNITUDE,                                                    // |Im x| = sqrt(8 - p^2) / 2
    OP2(ITM_END),                                                     // END
  };
  static const uint8_t pgmPLTRTC[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'P', 'L', 'T', 'R', 'T', 'C',  // LBL "PLTRTC"
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 3, 'R', 'T', 'C',         // PGMPLT 'RTC'
    ITM_LITERAL, STRING_REAL34, 4, '-', '2', '.', '5',                // -2.5
    ITM_LITERAL, STRING_REAL34, 3, '2', '.', '5',                     // 2.5
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'p',                     // PLTf 'p'
    OP2(ITM_SNAP),                                                    // SNAP
    OP2(ITM_END),                                                     // END
  };
  covWriteAndLoadPgm(pgmCF4, sizeof(pgmCF4));
  covWriteAndLoadPgm(pgmCF2, sizeof(pgmCF2));
  covWriteAndLoadPgm(pgmCFE, sizeof(pgmCFE));
  covWriteAndLoadPgm(pgmCFS, sizeof(pgmCFS));
  covWriteAndLoadPgm(pgmCFK, sizeof(pgmCFK));
  covWriteAndLoadPgm(pgmCFN, sizeof(pgmCFN));
  covWriteAndLoadPgm(pgmCFP, sizeof(pgmCFP));
  covWriteAndLoadPgm(pgmCHT, sizeof(pgmCHT));
  covWriteAndLoadPgm(pgmCFI, sizeof(pgmCFI));
  covWriteAndLoadPgm(pgmCFC, sizeof(pgmCFC));
  covWriteAndLoadPgm(pgmCFR, sizeof(pgmCFR));
  covWriteAndLoadPgm(pgmCMG, sizeof(pgmCMG));
  covWriteAndLoadPgm(pgmCFT, sizeof(pgmCFT));
  covWriteAndLoadPgm(pgmCFU, sizeof(pgmCFU));
  covWriteAndLoadPgm(pgmCFJ, sizeof(pgmCFJ));
  covWriteAndLoadPgm(pgmCGV, sizeof(pgmCGV));
  covWriteAndLoadPgm(pgmCDV, sizeof(pgmCDV));
  covWriteAndLoadPgm(pgmCGW, sizeof(pgmCGW));
  covWriteAndLoadPgm(pgmCDW, sizeof(pgmCDW));
  covWriteAndLoadPgm(pgmCGN, sizeof(pgmCGN));
  covWriteAndLoadPgm(pgmCGM, sizeof(pgmCGM));
  covWriteAndLoadPgm(pgmCGO, sizeof(pgmCGO));
  covWriteAndLoadPgm(pgmCD4, sizeof(pgmCD4));
  covWriteAndLoadPgm(pgmCDE, sizeof(pgmCDE));
  covWriteAndLoadPgm(pgmCDS, sizeof(pgmCDS));
  covWriteAndLoadPgm(pgmCDK, sizeof(pgmCDK));
  covWriteAndLoadPgm(pgmCDN, sizeof(pgmCDN));
  covWriteAndLoadPgm(pgmCDI, sizeof(pgmCDI));
  covWriteAndLoadPgm(pgmCDC, sizeof(pgmCDC));
  covWriteAndLoadPgm(pgmCDR, sizeof(pgmCDR));
  covWriteAndLoadPgm(pgmCDT, sizeof(pgmCDT));
  covWriteAndLoadPgm(pgmCDJ, sizeof(pgmCDJ));
  covWriteAndLoadPgm(pgmCDG, sizeof(pgmCDG));
  covWriteAndLoadPgm(pgmCDH, sizeof(pgmCDH));
  covWriteAndLoadPgm(pgmFXC, sizeof(pgmFXC));
  covWriteAndLoadPgm(pgmRTC, sizeof(pgmRTC));
  covWriteAndLoadPgm(pgmPLTRTC, sizeof(pgmPLTRTC));
}

// CSOLVE with a program label, as from the keyboard, leaves SOLVER_STATUS_COMPLEX set for the MVAR menu. CDH then runs CSOLVE and SOLVE with that status, so a bit that
// also selects another objective of SOLVE gives a wrong root.
void covCsolveMenu(uint16_t unusedButMandatoryParameter) {
  fnCSolve(findNamedLabel("CF4", GLOBAL_LABELS));
  fnExecute(findNamedLabel("CDH", GLOBAL_LABELS));
  currentSolverStatus = 0;
}


// The integral (which = 0) and the derivative (which = 1) of CFJ, a function that runs a sum. A sum sets and clears FLAG_SOLVING. Both engine flags are clear at the end.
void covEngineFlags(uint16_t which) {
  if(which == 0) {
    fnExecute(findNamedLabel("CDJ", GLOBAL_LABELS));
  }
  else {
    currentSolverStatus = 0;
    fnPgmDrv(findNamedLabel("CFJ", GLOBAL_LABELS));
    fn1stDerivVar(findOrAllocateNamedVariable("m"));
  }
  if(getSystemFlag(FLAG_SOLVING) || getSystemFlag(FLAG_INTING)) {
    printf("\nAn engine flag is set after the engine\n");
    abortTest();
  }
}

// SOLVE of CGM (which = 0) and CSOLVE of CGO (which = 1), both 2 m - 4, functions that run a derivative. CGO has m on the stack below the derivative. The guesses are in Y
// and X. The stack above them is the same after the solve.
void covSolveKeepsStack(uint16_t which) {
  currentSolverStatus = 0;
  if(which == 0) {
    fnPgmSlv(findNamedLabel("CGM", GLOBAL_LABELS));
    fnSolve(findOrAllocateNamedVariable("m"));
  }
  else {
    fnPgmSlv(findNamedLabel("CGO", GLOBAL_LABELS));
    fnCSolve(findOrAllocateNamedVariable("m"));
  }
}

// PLTf of CF4, z^2 + 4, a function with an ENTER, which saves the stack for UNDO. The limits are in Y and X. The stack is the same after the plot.
void covPlotKeepsStack(uint16_t unusedButMandatoryParameter) {
  currentSolverStatus = 0;
  fnPgmSlv(findNamedLabel("CF4", GLOBAL_LABELS));
  fnMvarPlot(findOrAllocateNamedVariable("z"));
  calcMode = CM_NORMAL;
}

// Reduced-accuracy copies of the nested drivers for nested_fast_cov.txt. Same helper programs and same outer structure as covLoadNestedPgms; each driver first
// sets SDIGS 3 (solver convergence) and stores 1e-3 into ACC (integrator convergence), so every engine stops at about three digits. The run is a smoke of the
// nesting paths, not a 34-digit gate: nested_cov.txt keeps the full-precision gate.
void covLoadNestedFastPgms(uint16_t unusedButMandatoryParameter) {
  static const uint8_t pgmFX[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'F', 'X',    // LBL "FX"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'p',   // MVAR 'p'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_ENTER,                                      // ENTER
    ITM_MULT,                                       // x^2
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'p',         // RCL 'p'
    ITM_MULT,                                       // p*x
    ITM_SUB,                                        // x^2 - p*x
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // x^2 - p*x - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmRT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'R', 'T',    // LBL "RT"
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'F', 'X', // PGMSLV 'FX'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '8',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'x',  // SOLVE 'x'
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmHT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'H', 'T',    // LBL "HT"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 't',   // MVAR 't'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 't',         // h(t) = t
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'T',    // LBL "IT"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'H', 'T', // PGMINT 'HT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // upper limit x
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 't', // INT(0..x) t dt
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIY[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'Y',    // LBL "IY"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'y',   // MVAR 'y'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'I', 'T', // PGMINT 'IT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'y',         // upper limit y
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..y) IT dx
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIG[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'G',    // LBL "IG"
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'F', 'X', // PGMINT 'FX'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '8',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..8) f dx
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmIU[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'I', 'U',    // LBL "IU"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'u',   // MVAR 'u'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'F', 'X', // PGMINT 'FX'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'u',         // upper limit u
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..u) f dx
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSI[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'S', 'I',    // LBL "SI"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'H', 'T', // PGMINT 'HT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // upper limit x
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 't', // INT(0..x) t dt = x^2/2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // x^2/2 - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmEQ[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'E', 'Q',    // LBL "EQ"
    ITM_XEQ, STRING_LABEL_VARIABLE, 2, 'R', 'T',    // XEQ 'RT' (inner solve -> root in X)
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // root - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmF2[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'F', '2',    // LBL "F2"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_ENTER,                                      // ENTER
    ITM_MULT,                                       // x^2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // 2
    ITM_SUB,                                        // x^2 - 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmFP[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 2, 'F', 'P',    // LBL "FP"
    OP2(ITM_MVAR), STRING_LABEL_VARIABLE, 1, 'x',   // MVAR 'x'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '4',       // 4
    ITM_RCL, STRING_LABEL_VARIABLE, 1, 'x',         // RCL 'x'
    ITM_ENTER,                                      // ENTER
    ITM_MULT,                                       // x^2
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',       // 1
    ITM_ADD,                                        // 1 + x^2
    ITM_DIV,                                        // 4 / (1 + x^2)
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmDBLINT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'D', 'B', 'L', 'I', 'N', 'T', // LBL "DBLINT"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '3', // 1e-3
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC'
    ITM_DROP,                                       // DROP the 1e-3
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'I', 'T', // PGMINT 'IT'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..2) (x^2/2) dx = 4/3
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmTRPINT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'T', 'R', 'P', 'I', 'N', 'T', // LBL "TRPINT"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '3', // 1e-3
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC'
    ITM_DROP,                                       // DROP the 1e-3
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'I', 'Y', // PGMINT 'IY'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'y', // INT(0..2) (y^3/6) dy = 2/3
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // 0
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC' (restore the 0 default)
    ITM_DROP,                                       // DROP the 0, result back in X
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSLVINT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'S', 'L', 'V', 'I', 'N', 'T', // LBL "SLVINT"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '3', // 1e-3
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC'
    ITM_DROP,                                       // DROP the 1e-3
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'S', 'I', // PGMSLV 'SI'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'x',  // SOLVE 'x' -> x = 2
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSLVSLV[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'S', 'L', 'V', 'S', 'L', 'V', // LBL "SLVSLV"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'E', 'Q', // PGMSLV 'EQ'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'p',  // SOLVE 'p' -> p = 1
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmSLVF2[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 5, 'S', 'L', 'V', 'F', '2', // LBL "SLVF2"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    OP2(ITM_PGMSLV), STRING_LABEL_VARIABLE, 2, 'F', '2', // PGMSLV 'F2'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // guess lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '2',       // guess hi
    OP2(ITM_SOLVE), STRING_LABEL_VARIABLE, 1, 'x',  // SOLVE 'x' -> sqrt(2)
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmINTPI[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 5, 'I', 'N', 'T', 'P', 'I', // LBL "INTPI"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '3', // 1e-3
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC'
    ITM_DROP,                                       // DROP the 1e-3
    OP2(ITM_PGMINT), STRING_LABEL_VARIABLE, 2, 'F', 'P', // PGMINT 'FP'
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // lower limit
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '1',       // upper limit
    OP2(ITM_INTEGRAL_YX), STRING_LABEL_VARIABLE, 1, 'x', // INT(0..1) 4/(1+x^2) dx = pi
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTROOT[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 7, 'P', 'L', 'T', 'R', 'O', 'O', 'T', // LBL "PLTROOT"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'R', 'T', // PGMPLT 'RT'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'p',   // PLTf 'p' (root locus over p)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTINTG[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 7, 'P', 'L', 'T', 'I', 'N', 'T', 'G', // LBL "PLTINTG"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '3', // 1e-3
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC'
    ITM_DROP,                                       // DROP the 1e-3
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'I', 'G', // PGMPLT 'IG'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'p',   // PLTf 'p' (linear in p)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTINT3[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 7, 'P', 'L', 'T', 'I', 'N', 'T', '3', // LBL "PLTINT3"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '3', // 1e-3
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC'
    ITM_DROP,                                       // DROP the 1e-3
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // 0
    ITM_STO, STRING_LABEL_VARIABLE, 1, 'p',         // STO 'p' (clamp the FX parameter at 0 for a clean cubic)
    ITM_DROP,                                       // DROP the 0
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'I', 'U', // PGMPLT 'IU'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'u',   // PLTf 'u' (cubic in u)
    OP2(ITM_SNAP),                                  // SNAP
    OP2(ITM_END),                                   // END
  };
  static const uint8_t pgmPLTDBL[] = {
    ITM_LBL, STRING_LABEL_VARIABLE, 6, 'P', 'L', 'T', 'D', 'B', 'L', // LBL "PLTDBL"
    OP2(ITM_SETSIG2), 3,                            // SDIGS 3
    ITM_LITERAL, STRING_REAL34, 4, '1', 'e', '-', '3', // 1e-3
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC' (a double integral per plotted sample; see the TRPINT note)
    ITM_DROP,                                       // DROP the 1e-3
    OP2(ITM_PGMPLT), STRING_LABEL_VARIABLE, 2, 'I', 'Y', // PGMPLT 'IY'
    ITM_LITERAL, STRING_LONG_INTEGER, 2, '-', '5',  // plot range lo
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '5',       // plot range hi
    OP2(ITM_PLTf), STRING_LABEL_VARIABLE, 1, 'y',   // PLTf 'y' (cubic in y)
    OP2(ITM_SNAP),                                  // SNAP
    ITM_LITERAL, STRING_LONG_INTEGER, 1, '0',       // 0
    ITM_STO, STRING_LABEL_VARIABLE, 3, 'A', 'C', 'C', // STO 'ACC' (restore the 0 default; after SNAP so the capture is untouched)
    ITM_DROP,                                       // DROP the 0
    OP2(ITM_END),                                   // END
  };
  covWriteAndLoadPgm(pgmFX, sizeof(pgmFX));
  covWriteAndLoadPgm(pgmRT, sizeof(pgmRT));
  covWriteAndLoadPgm(pgmHT, sizeof(pgmHT));
  covWriteAndLoadPgm(pgmIT, sizeof(pgmIT));
  covWriteAndLoadPgm(pgmIY, sizeof(pgmIY));
  covWriteAndLoadPgm(pgmIG, sizeof(pgmIG));
  covWriteAndLoadPgm(pgmIU, sizeof(pgmIU));
  covWriteAndLoadPgm(pgmSI, sizeof(pgmSI));
  covWriteAndLoadPgm(pgmEQ, sizeof(pgmEQ));
  covWriteAndLoadPgm(pgmF2, sizeof(pgmF2));
  covWriteAndLoadPgm(pgmFP, sizeof(pgmFP));
  covWriteAndLoadPgm(pgmDBLINT, sizeof(pgmDBLINT));
  covWriteAndLoadPgm(pgmTRPINT, sizeof(pgmTRPINT));
  covWriteAndLoadPgm(pgmSLVINT, sizeof(pgmSLVINT));
  covWriteAndLoadPgm(pgmSLVSLV, sizeof(pgmSLVSLV));
  covWriteAndLoadPgm(pgmSLVF2, sizeof(pgmSLVF2));
  covWriteAndLoadPgm(pgmINTPI, sizeof(pgmINTPI));
  covWriteAndLoadPgm(pgmPLTROOT, sizeof(pgmPLTROOT));
  covWriteAndLoadPgm(pgmPLTINTG, sizeof(pgmPLTINTG));
  covWriteAndLoadPgm(pgmPLTINT3, sizeof(pgmPLTINT3));
  covWriteAndLoadPgm(pgmPLTDBL, sizeof(pgmPLTDBL));
}



char *endOfString(char *string) { // string must point on the 1st "
  string++;
  while(*string != '"' && *string != 0) {
    if(*string == '\\' && *(string + 1) == 'x') {
      string += 3;
    }
    else if(*string == '\\') {
      string++;
    }

    string++;
  }

  if(*string == '"') {
    string++;
  }
  else {
    printf("Unterminated string\n");
    abortTest();
  }

  return string; // pointer to the 1st char after the ending "
}



void strToShortInteger(char *nimBuffer, calcRegister_t regist) {
  if(!nimShortInteger(nimBuffer, regist)) {
    printf("\nError while initializing a short integer: the digits, the base or the word size refuse it!\n");
    abortTest();
  }
}



char hexToChar(const char *string) {
    // the itialisation to zero prevents a 'variable used is not initialized' warning on Mac:
    char ch=0;

  if(   (('0' <= string[0] && string[0] <= '9') || ('A' <= string[0] && string[0] <= 'F') || ('a' <= string[0] && string[0] <= 'f'))
     && (('0' <= string[1] && string[1] <= '9') || ('A' <= string[1] && string[1] <= 'F') || ('a' <= string[1] && string[1] <= 'f'))) {
    if('0' <= string[0] && string[0] <= '9') {
      ch = string[0] - '0';
    }
    else if('a' <= string[0] && string[0] <= 'f') {
      ch = string[0] - 'a' + 10;
    }
    else {
      ch = string[0] - 'A' + 10;
    }

    if('0' <= string[1] && string[1] <= '9') {
      ch = ch*16 + string[1] - '0';
    }
    else if('a' <= string[1] && string[1] <= 'f') {
      ch = ch*16 + string[1] - 'a' + 10;
    }
    else {
      ch = ch*16 + string[1] - 'A' + 10;
    }
  }
  else {
    printf("\nMalformed parameter setting. The hexadecimal char \\x%c%c is erroneous.\n", string[0], string[1]);
    abortTest();
  }

  return ch;
}



void getString(char *str) {
  int32_t i, j, lg;

  lg = stringByteLength(str);

  str[lg - 1] = 0; // The ending "
  lg--;

  for(i=0; i<lg; i++) {
    if(str[i] == '\\' && (str[i + 1] == '\\' || str[i + 1] == '"')) {
      for(j=i+1; j<=lg; j++) {
        str[j - 1] = str[j];
      }
      lg--;
    }

    else if(str[i] == '\\' && str[i + 1] == 'x') {
      str[i] = hexToChar(str + i + 2);
      for(j=i+4; j<=lg; j++) {
        str[j - 3] = str[j];
      }
      lg -= 3;
    }
  }
}



void setParameter(char *p) {
  calcRegister_t regist = 0;
  char l[1400], r[1400], real[1400], imag[1400], angMod[1400]; //, letter;
  int32_t i;
  angularMode_t am = amDegree;

  //printf("  setting %s\n", p);

  i = 0;
  while(p[i] != '=' && p[i] != 0) {
    i++;
  }
  if(p[i] == 0) {
    printf("\nMalformed parameter setting. Missing equal sign, remember that no space is allowed around the equal sign.\n");
    abortTest();
    return;
  }

  p[i] = 0;
  if((size_t)i >= sizeof(l) || strlen(p + i + 1) >= sizeof(r)) {
    printf("\nParameter setting is too long for the parser buffers.\n");
    abortTest();
    return;
  }
  strcpy(l, p);
  strcpy(r, p + i + 1);

  if(r[0] == 0) {
    printf("\nMalformed parameter setting. Missing value after equal sign, remember that no space is allowed around the equal sign.\n");
    abortTest();
  }

  //Setting a flag
  if(!strncmp(l, "FL_", 3)) {
    if(r[0] != '0' && r[0] != '1' && r[1] != 0) {
      printf("\nMalformed flag setting. The rvalue must be 0 or 1\n");
      abortTest();
    }

    //Lettered flag
    if(l[3] >= 'A' && l[4] == 0) {
      if(strstr(regNames, l + 3) != NULL) {
        uint16_t flg;

        flg = l[3] == 'T' ? 103 :
              l[3] == 'L' ? 108 :
              l[3] <= 'D' ? l[3] + 39 :
              l[3] <= 'K' ? l[3] + 36 :
                            l[3] + 12;

        if(r[0] == '1') {
          fnSetFlag(flg);
          //printf("  Flag %c set\n", l[1]);
        }
        else {
          fnClearFlag(flg);
          //printf("  Flag %c cleared\n", l[1]);
        }
      }
      else {
        printf("\nMalformed flag setting. After FL_ there shall be a number from 0 to 111, a lettered, or a system flag.\n");
        abortTest();
      }
    }

    //Numbered flag
    else if(   (l[3] >= '0' && l[3] <= '9' && l[4] == 0)
            || (l[3] >= '0' && l[3] <= '9' && l[4] >= '0' && l[4] <= '9' && l[5] == 0)
            || (l[3] >= '0' && l[3] <= '9' && l[4] >= '0' && l[4] <= '9' && l[5] >= '0' && l[5] <= '9' && l[6] == 0)) {
      uint16_t flg = atoi(l + 3);
      if(flg <= 111) {
        if(r[0] == '1') {
          fnSetFlag(flg);
          //printf("  Flag %d set\n", flg);
        }
        else {
          fnClearFlag(flg);
          //printf("  Flag %d cleared\n", flg);
        }
      }
      else {
        printf("\nMalformed flag setting. After FL_ there shall be a number from 0 to 111, a lettered, or a system flag.\n");
        abortTest();
      }
    }

    //System flag
    else {
      if(!strcmp(l+3, "UCNST")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_UCNST);
        }
        else {
          setSystemFlag(FLAG_UCNST);
        }
      }
      else if(!strcmp(l+3, "UCOMB")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_UCOMB);
        }
        else {
          setSystemFlag(FLAG_UCOMB);
        }
      }
      else if(!strcmp(l+3, "SPCRES")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_SPCRES);
        }
        else {
          setSystemFlag(FLAG_SPCRES);
        }
      }
      else if(!strcmp(l+3, "PLINE")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_PLINE);
        }
        else {
          setSystemFlag(FLAG_PLINE);
        }
      }
      else if(!strcmp(l+3, "SCALE")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_SCALE);
        }
        else {
          setSystemFlag(FLAG_SCALE);
        }
      }
      else if(!strcmp(l+3, "CPXRES")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_CPXRES);
        }
        else {
          setSystemFlag(FLAG_CPXRES);
        }
      }
      else if(!strcmp(l+3, "IGN1ER")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_IGN1ER);
        }
        else {
          setSystemFlag(FLAG_IGN1ER);
        }
      }
      else if(!strcmp(l+3, "CARRY")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_CARRY);
        }
        else {
          setSystemFlag(FLAG_CARRY);
        }
      }
      else if(!strcmp(l+3, "OVERFL")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_OVERFLOW);
        }
        else {
          setSystemFlag(FLAG_OVERFLOW);
        }
      }
      else if(!strcmp(l+3, "ASLIFT")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_ASLIFT);
        }
        else {
          setSystemFlag(FLAG_ASLIFT);
        }
      }
      else if(!strcmp(l+3, "YMD")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_YMD);
        }
        else {
          setSystemFlag(FLAG_YMD);
        }
      }
      else if(!strcmp(l+3, "MDY")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_MDY);}
        else {
          setSystemFlag(FLAG_MDY);
        }
      }
      else if(!strcmp(l+3, "DMY")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_DMY);
        }
        else {
          setSystemFlag(FLAG_DMY);
        }
      }
      else if(!strcmp(l+3, "TDM24")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_TDM24);
        }
        else {
          setSystemFlag(FLAG_TDM24);
        }
      }
      else if(!strcmp(l+3, "ENDPMT")) {
        if(r[0] == '0') {
          clearSystemFlag(FLAG_ENDPMT);
        }
        else {
          setSystemFlag(FLAG_ENDPMT);
        }
      }
      // A system flag by its number in hex, FL_0x803D for FLAG_2TO10: for a flag whose catalogue name is a glyph the corpus text cannot match
      else if(l[3] == '0' && l[4] == 'X' && l[5] != 0) {
        char *end;
        long flg = strtol(l + 3, &end, 16);
        if(*end != 0 || flg < 0x8000 || flg > 0xFFFF) {
          printf("\nMalformed system flag number. After FL_0x there shall be the hexadecimal number of a system flag, 8000 to FFFF.\n");
          abortTest();
        }
        else if(r[0] == '0') {
          clearSystemFlag((uint16_t)flg);
        }
        else {
          setSystemFlag((uint16_t)flg);
        }
      }
      // Generic fallback: resolve any system flag by its CAT_SYFL catalog name (e.g. TRL0, ENGOVR, FRACT), as dslParseFlagArg does
      else {
        bool_t found = false;
        for(int16_t i = 0; i < LAST_ITEM; i++) {
          if((indexOfItems[i].status & CAT_STATUS) == CAT_SYFL && compareString(l + 3, (char *)indexOfItems[i].itemCatalogName, CMP_NAME) == 0) {
            if(r[0] == '0') {
              clearSystemFlag(indexOfItems[i].param);
            }
            else {
              setSystemFlag(indexOfItems[i].param);
            }
            found = true;
            break;
          }
        }
        if(!found) {
          printf("\nMalformed flag setting. After FL_ there shall be a number from 0 to 111, a lettered, or a system flag name.\n");
          abortTest();
        }
      }
    }
  }

  else if(strcmp(l, "FARG") == 0) {
    functionParameter = atoi(r);
  }

  //Setting integer mode
  else if(strcmp(l, "IM") == 0) {
    if(strcmp(r, "1COMPL") == 0) {
      shortIntegerMode = SIM_1COMPL;
      //printf("  Set integer mode to 1COMPL\n");
    }
    else if(strcmp(r, "2COMPL") == 0) {
      shortIntegerMode = SIM_2COMPL;
      //printf("  Set integer mode to 2COMPL\n");
    }
    else if(strcmp(r, "UNSIGN") == 0) {
      shortIntegerMode = SIM_UNSIGN;
      //printf("  Set integer mode to UNSIGN\n");
    }
    else if(strcmp(r, "SIGNMT") == 0) {
      shortIntegerMode = SIM_SIGNMT;
      //printf("  Set integer mode to SIGNMT\n");
    }
    else {
      printf("\nMalformed integer mode setting. The rvalue must be 1COMPL, 2COMPL, UNSIGN or SIGNMT.\n");
      abortTest();
    }
  }

  //Setting Complex mode
  else if(strcmp(l, "CM") == 0) {
    if(strcmp(r, "RECT") == 0) {
      clearSystemFlag(FLAG_POLAR);
      //printf("  Set complex mode to RECT\n");
    }
    else if(strcmp(r, "POLAR") == 0) {
      setSystemFlag(FLAG_POLAR);
      //printf("  Set complex mode to POLAR\n");
    }
    else {
      printf("\nMalformed complex mode setting. The rvalue must be RECT or POLAR.\n");
      abortTest();
    }
  }

  //Setting angular mode
  else if(strcmp(l, "AM") == 0) {
    if(strcmp(r, "DEG") == 0) {
      currentAngularMode = amDegree;
      //printf("  Set angular mode to DEG\n");
    }
    else if(strcmp(r, "DMS") == 0) {
      currentAngularMode = amDMS;
      //printf("  Set angular mode to DMS\n");
    }
    else if(strcmp(r, "RAD") == 0) {
      currentAngularMode = amRadian;
      //printf("  Set angular mode to RAD\n");
    }
    else if(strcmp(r, "MULTPI") == 0) {
      currentAngularMode = amMultPi;
      //printf("  Set angular mode to MULTPI\n");
    }
    else if(strcmp(r, "GRAD") == 0) {
      currentAngularMode = amGrad;
      //printf("  Set angular mode to GRAD\n");
    }
    else {
      printf("\nMalformed angular mode setting. The rvalue must be DEG, DMS, GRAD, RAD or MULTPI.\n");
      abortTest();
    }
  }

  //Setting stack size
  else if(strcmp(l, "SS") == 0) {
    if(strcmp(r, "4") == 0) {
      clearSystemFlag(FLAG_SSIZE8);
      //printf("  Set stack size to 4\n");
    }
    else if(strcmp(r, "8") == 0) {
      setSystemFlag(FLAG_SSIZE8);
      //printf("  Set stack size to 8\n");
    }
    else {
      printf("\nMalformed stack size setting. The rvalue must be 4 or 8.\n");
      abortTest();
    }
  }

  //Setting word size
  else if(strcmp(l, "WS") == 0) {
    if(   (r[0] >= '0' && r[0] <= '9' && r[1] == 0)
       || (r[0] >= '0' && r[0] <= '9' && r[1] >= '0' && r[1] <= '9' && r[2] == 0)) {
      uint16_t ws = atoi(r);

      if(ws == 0) {
        ws = 64;
      }
      if(ws <= 64) {
        fnSetWordSize(ws);
        //printf("  Set word size to %d bit\n", ws);
      }
      else {
        printf("\nMalformed word size setting. The rvalue must be from 0 to 64 (0 is the same as 64).\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed word size setting. The rvalue must be a number from 0 to 64 (0 is the same as 64).\n");
      abortTest();
    }
  }

  //Setting gap
  else if(strcmp(l, "GAP") == 0) {
    if(   (r[0] >= '0' && r[0] <= '9' && r[1] == 0)
       || (r[0] >= '0' && r[0] <= '9' && r[1] >= '0' && r[1] <= '9' && r[2] == 0)) {
      uint16_t gap = atoi(r);

      if(gap <= 15) {

        grpGroupingLeft = gap;
        grpGroupingRight = gap;
        //printf("  Set grouping gap to %d\n", gap);
      }
      else {
        printf("\nMalformed grouping gap setting. The rvalue must be from 0 to 15.\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed grouping gap setting. The rvalue must be a number from 0 to 15.\n");
      abortTest();
    }
  }

  //Setting display format, e.g. DSP=FIX2, DSP=SCI4, DSP=ENG3, DSP=ALL3, DSP=SIG5, DSP=UN3
  else if(strcmp(l, "DSP") == 0) {
    int16_t p = 0;
    while(r[p] != 0 && !(r[p] >= '0' && r[p] <= '9')) {   //length of the alphabetic prefix (FIX..UNIT)
      p++;
    }
    uint16_t n = atoi(r + p);
    if(!strncmp(r, "FIX", 3)) {
      fnDisplayFormatFix(n);
    }
    else if(!strncmp(r, "SCI", 3)) {
      fnDisplayFormatSci(n);
    }
    else if(!strncmp(r, "ENG", 3)) {
      fnDisplayFormatEng(n);
    }
    else if(!strncmp(r, "ALL", 3)) {
      fnDisplayFormatAll(n);
    }
    else if(!strncmp(r, "SIG", 3)) {
      fnDisplayFormatSigFig(n);
    }
    else if(!strncmp(r, "UN", 2)) {                        //UN or UNIT
      fnDisplayFormatUnit(n);
    }
    else {
      printf("\nMalformed display format setting. The rvalue must be FIX, SCI, ENG, ALL, SIG or UN followed by a digit count.\n");
      abortTest();
    }
  }

  //Setting J/G
  else if(strcmp(l, "JG") == 0) {
    if(                 (r[0] >= '0' && r[0] <= '9' &&
        ((r[1] == 0) || (r[1] >= '0' && r[1] <= '9' &&
        ((r[2] == 0) || (r[2] >= '0' && r[2] <= '9' &&
        ((r[3] == 0) || (r[3] >= '0' && r[3] <= '9' &&
        ((r[4] == 0) || (r[4] >= '0' && r[4] <= '9' &&
        ((r[5] == 0) || (r[5] >= '0' && r[5] <= '9' &&
        ((r[6] == 0) || (r[6] >= '0' && r[6] <= '9' &&
        ((r[7] == 0) || (r[7] >= '0' && r[7] <= '9' &&
        ((r[8] == 0) || (r[8] >= '0' && r[8] <= '9' &&
        ((r[9] == 0) ))))))))))))))))))) {
      firstGregorianDay = atoi(r);
    }
    else {
      printf("\nMalformed J/G setting. The rvalue must be a number.\n");
      abortTest();
    }
  }

  //Setting significant digits
  else if(strcmp(l, "SD") == 0) {
    if(   (r[0] >= '0' && r[0] <= '9' && r[1] == 0)
       || (r[0] >= '0' && r[0] <= '9' && r[1] >= '0' && r[1] <= '9' && r[2] == 0)) {
      uint16_t sd = atoi(r);

      if(sd <= 34) {
        significantDigits = sd;
        //printf("  Set significant digits to %d\n", sd);
      }
      else {
        printf("\nMalformed significant digits setting. The rvalue must be from 0 to 34 (0 is the same as 34).\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed significant digits setting. The rvalue must be a number from 0 to 34 (0 is the same as 34).\n");
      abortTest();
    }
  }

  //Setting rounding mode
  else if(strcmp(l, "RMODE") == 0) {
    if(isdigit(r[0]) && r[1] == 0) {
      uint16_t rm = atoi(r);

      if(rm <= 6) {
        fnRoundingMode(rm);
        //printf("  Set rounding mode to %d (%s)\n", rm, getRoundingModeName(rm));
        //printf("  Set rounding mode to %d\n", rm);
      }
      else {
        printf("\nMalformed rounding mode setting. The rvalue must be a number from 0 to 6.\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed rounding mode setting. The rvalue must be a number from 0 to 6.\n");
      abortTest();
    }
  }

  //Setting display rounding mode
  else if(strcmp(l, "DRM") == 0) {
    if(r[0] >= '0' && r[0] <= '6' && r[1] == 0) {
      displayRoundingMode = r[0] - '0';
    }
    else {
      printf("\nMalformed display rounding mode setting. The rvalue must be a number from 0 to 6.\n");
      abortTest();
    }
  }


  //Setting a variable
  else if(l[0] == 'V') {

    //Variable V256-V3000
    if(   (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] >= '0' && l[3] <= '9' && l[4] == 0)
       || (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] >= '0' && l[3] <= '9' && l[4] >= '0' && l[4] <= '9' && l[5] == 0)) {
      regist = atoi(l + 1);
      if(regist < 256 || regist > 3000) {
        printf("\nMalformed variable setting. The number after V shall be from 256 to 3000.\n");
        abortTest();
      }
    }

    else {
      printf("\nMalformed variable setting. After V there should be a number from 256 to 3000.\n");
      abortTest();
    }
    goto var1;
  }


  //Setting a register
  else if(l[0] == 'R') {

    //Lettered register
    if(l[1] >= 'A' && l[2] == 0) {
      const char *p = strchr(regNames, l[1]);
      if(p != NULL) {
        regist = REGISTER_X + (p - regNames);
      }
      else {
        printf("\nMalformed lettered register setting. The letter after R is not a lettered register (%s).\n", regNames);
        abortTest();
      }
    }

    //Numbered register
    else if(   (l[1] >= '0' && l[1] <= '9' && l[2] == 0)
            || (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] == 0)
            || (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] >= '0' && l[3] <= '9' && l[4] == 0)) {
      regist = atoi(l + 1);
      if(regist > LAST_SPARE_REGISTER || regist < 0) {
        printf("\nMalformed numbered register setting. Th number after R shall be a number from 0 to %d.\n", LAST_GLOBAL_REGISTER);
        abortTest();
      }
      //letter = 0;
    }

    else {
      printf("\nMalformed register setting. After R there should be a number from 0 to %d or a lettered register.\n", LAST_GLOBAL_REGISTER);
      abortTest();
    }
var1:
    // find the : separating the data type and the value
    i = 0;
    while(r[i] != ':' && r[i] != 0) {
      i++;
    }
    if(r[i] == 0) {
      printf("\nMalformed register value. Missing colon between data type and value.\n");
      abortTest();
    }

    // separating the data type and the value
    r[i] = 0;
    strcpy(l, r);
    xcopy(r, r + i + 1, strlen(r + i + 1) + 1);

    if(strcmp(l, "LONI") == 0) {
      longInteger_t lgInt;

      // remove beginning and ending " and removing leading spaces
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      r[strlen(r) - 1] = 0;

      longIntegerInit(lgInt);
      stringToLongInteger(r, 10, lgInt);
      convertLongIntegerToLongIntegerRegister(lgInt, regist);
      longIntegerFree(lgInt);
    }
    else if(strcmp(l, "REAL") == 0) {
      // find the : separating the real value from the angular mode
      i = 0;
      while(r[i] != ':' && r[i] != 0) {
        i++;
      }
      if(r[i] == 0) {
        strcat(r, ":NONE");
      }

      // separate real value and angular mode; for a tagged value the closing
      // quote of the register string ends up on the mode, strip it there
      r[i] = 0;
      strcpy(angMod, r + i + 1);
      if(angMod[0] != 0 && angMod[strlen(angMod) - 1] == '"') {
        angMod[strlen(angMod) - 1] = 0;
      }

      if(strcmp(angMod, "DEG"   ) == 0) {
        am = amDegree;
      }
      else if(strcmp(angMod, "DMS"   ) == 0) {
        am = amDMS;
      }
      else if(strcmp(angMod, "RAD"   ) == 0) {
        am = amRadian;
      }
      else if(strcmp(angMod, "MULTPI") == 0) {
        am = amMultPi;
      }
      else if(strcmp(angMod, "GRAD"  ) == 0) {
        am = amGrad;
      }
      else if(strcmp(angMod, "NONE"  ) == 0) {
        am = amNone;
      }
      #if defined(OPTION_UNIT_ALGEBRA)
      else if(strncmp(angMod, "U{", 2) == 0) {                   // Real:"0.9144:U{m/s^2}" sets a unit value
        am = amNone;
      }
      #endif // OPTION_UNIT_ALGEBRA
      else {
        printf("\nMalformed register real%d angular mode. Unknown angular mode after real value.\n", strcmp(l, "RE16") == 0 ? 16 : 34);
        abortTest();
      }

      // remove beginning and ending " and removing leading spaces; a tagged
      // value has already lost its closing quote to the mode split above
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }

      // replace , with .
      for(i=0; i<(int)strlen(r); i++) {
        if(r[i] == ',') {
          r[i] = '.';
        }
      }

      #if defined(OPTION_UNIT_ALGEBRA)
      if(strncmp(angMod, "U{", 2) == 0) {
        unitBlob_t blob;
        char *closing = strchr(angMod, '}');
        if(closing == NULL) {
          printf("\nMalformed unit expression: missing closing brace.\n");
          abortTest();
        }
        else {
          *closing = 0;
          if(!unitParseAscii(angMod + 2, &blob)) {
            printf("\nMalformed unit expression '%s'.\n", angMod + 2);
            abortTest();
          }
          else {
            real34_t v34;
            stringToReal34(r, &v34);
            unitMaterialize(regist, &v34, &blob);                                // U{deg} is restored as the tagged angle, as the state file's is
          }
        }
        return;
      }
      #endif // OPTION_UNIT_ALGEBRA

      reallocateRegister(regist, dtReal34, 0, am);
      stringToReal34(r, REGISTER_REAL34_DATA(regist));
    }
    else if(strcmp(l, "STRI") == 0) {
      getString(r + 1);
      reallocateRegister(regist, dtString, TO_BLOCKS(stringByteLength(r + 1) + 1), amNone);
      strcpy(REGISTER_STRING_DATA(regist), r + 1);
    }
    else if(strcmp(l, "SHOI") == 0) {
      // find the # separating the value from the base
      i = 0;
      while(r[i] != '#' && r[i] != 0) {
        i++;
      }
      if(r[i] == 0) {
        printf("\nMalformed register short integer value. Missing # between value and base.\n");
        abortTest();
      }

      // remove beginning and ending " and removing leading spaces
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      r[strlen(r) - 1] = 0;

      // Convert string to upper case
      for(i=0; r[i]!=0; i++) {
        if('a' <= r[i] && r[i] <= 'z') {
          r[i] -= 32;
        }
      }

      strToShortInteger(r, regist);
    }
    else if(strcmp(l, "CPLX") == 0) {
      bool_t polarLiteral;
      am = parseComplexLiteral(r, real, imag, angMod, &polarLiteral);
      reallocateRegister(regist, dtComplex34, 0, am);
      stringToReal34(real, REGISTER_REAL34_DATA(regist));
      stringToReal34(imag, REGISTER_IMAG34_DATA(regist));
    }
    else if(strcmp(l, "TIME") == 0) {
      int32_t k = 0;
      bool_t isHms = false;

      // find the : separating hours and minutes
      i = 0;
      while(r[i] != ':' && r[i] != 0) {
        i++;
      }
      if(r[i] == ':') { // Input by HMS
        isHms = true;
        k = i;
        r[i] = '.';
        do {
          ++k;
          if((r[k] != ':') && (r[k] != '.') && (r[k] != ',')) {
            r[++i] = r[k];
          }
        } while(r[k] != 0);
      }
      am = amNone;

      // remove beginning and ending " and removing leading spaces; a tagged
      // value has already lost its closing quote to the mode split above
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }

      // replace , with .
      for(i=0; i<(int)strlen(r); i++) {
        if(r[i] == ',') {
          r[i] = '.';
        }
      }

      reallocateRegister(regist, dtTime, 0, amNone);
      stringToReal34(r, REGISTER_REAL34_DATA(regist));
      if(isHms) {
        hmmssInRegisterToSeconds(regist);
      }
    }
    else if(strcmp(l, "DATE") == 0) {
      // remove beginning and ending " and removing leading spaces; a tagged
      // value has already lost its closing quote to the mode split above
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }

      // replace , with .
      for(i=0; i<(int)strlen(r); i++) {
        if(r[i] == ',') {
          r[i] = '.';
        }
      }

      reallocateRegister(regist, dtReal34, 0, amNone);
      stringToReal34(r, REGISTER_REAL34_DATA(regist));
      convertReal34RegisterToDateRegister(regist, regist, false);  //no !YYsystem needed here
    }
    else if(strcmp(l, "REMA") == 0) {
      // remove beginning and ending " and removing leading spaces
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      r[strlen(r) - 1] = 0;

      // 'M'
      if(r[0] == 'M') {
        int rows, cols;
        xcopy(r, r + 1, strlen(r));
        while(r[0] == ' ') {
          xcopy(r, r + 1, strlen(r));
        }
        // rows
        i = 0;
        while(r[i] != ',' && r[i] != 0) {
          i++;
        }
        if(r[i] == ',') {
          r[i] = 0;
          rows = atoi(r);
          xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
          while(r[0] == ' ') {
            xcopy(r, r + 1, strlen(r));
          }
          // cols
          i = 0;
          while(r[i] != '[' && r[i] != 0) {
            i++;
          }
          if(r[i] == '[') {
            r[i] = 0;
            cols = atoi(r);
            xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
            while(r[0] == ' ') {
              xcopy(r, r + 1, strlen(r));
            }
            lastErrorCode = 0;
            initMatrixRegister(regist, rows, cols, false);
            // elements
            for(int element = 0; element < rows * cols; ++element) {
              i = 0;
              while(r[i] != ',' && r[i] != ']' && r[i] != 0) {
                i++;
              }
              bool_t lastElement = (r[i] != ',');
              r[i] = 0;
              stringToReal34(r, REGISTER_REAL34_MATRIX_ELEMENTS(regist) + element);
              if(lastElement) {
                if(element < (rows * cols - 1)) {
                  printf("\nmalformed register value. Not enough elements\n");
                  abortTest();
                }
                break;
              }
              if(element >= (rows * cols - 1)) {
                printf("\nmalformed register value. Too many elements\n");
                abortTest();
                break;
              }
              xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
              while(r[0] == ' ') {
                xcopy(r, r + 1, strlen(r));
              }
            }
          }
          else {
            printf("\nmalformed register value. Missing left bracket after number of columns\n");
            abortTest();
          }
        }
        else {
          printf("\nmalformed register value. Missing comma between number of rows and of columns\n");
          abortTest();
        }
      }
      else {
        printf("\nmalformed register value. Value does not begin with 'M'\n");
        abortTest();
      }
    }
    else if(strcmp(l, "CXMA") == 0) {
      // an optional :∠DEG after the closing quote tags the whole matrix polar in that angular mode, the state →POLAR leaves on a complex matrix
      am = amNone;
      i = 0;
      while(r[i] != ':' && r[i] != 0) {
        i++;
      }
      if(r[i] == ':' && strncmp(r + i + 1, "\xe2\x88\xa0", 3) == 0) {
        r[i] = 0;
        strcpy(angMod, r + i + 4);
        if(strcmp(angMod, "DEG"   ) == 0) {
          am = amDegree | amPolar;
        }
        else if(strcmp(angMod, "DMS"   ) == 0) {
          am = amDMS | amPolar;
        }
        else if(strcmp(angMod, "RAD"   ) == 0) {
          am = amRadian | amPolar;
        }
        else if(strcmp(angMod, "MULTPI") == 0) {
          am = amMultPi | amPolar;
        }
        else if(strcmp(angMod, "GRAD"  ) == 0) {
          am = amGrad | amPolar;
        }
        else {
          printf("\nMalformed register complex34 matrix angular mode. Unknown angular mode after the matrix.\n");
          abortTest();
        }
      }

      // remove beginning and ending " and removing leading spaces; the closing quote stays on the value when a tag follows it
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }

      // 'M'
      if(r[0] == 'M') {
        int rows, cols;
        xcopy(r, r + 1, strlen(r));
        while(r[0] == ' ') {
          xcopy(r, r + 1, strlen(r));
        }
        // rows
        i = 0;
        while(r[i] != ',' && r[i] != 0) {
          i++;
        }
        if(r[i] == ',') {
          r[i] = 0;
          rows = atoi(r);
          xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
          while(r[0] == ' ') {
            xcopy(r, r + 1, strlen(r));
          }
          // cols
          i = 0;
          while(r[i] != '[' && r[i] != 0) {
            i++;
          }
          if(r[i] == '[') {
            r[i] = 0;
            cols = atoi(r);
            xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
            while(r[0] == ' ') {
              xcopy(r, r + 1, strlen(r));
            }
            lastErrorCode = 0;
            initMatrixRegister(regist, rows, cols, true);
            // elements
            for(int element = 0; element < rows * cols; ++element) {
              bool_t lastElement = false;
              // real part
              i = 0;
              while(r[i] != 'i' && r[i] != ',' && r[i] != ']' && r[i] != 0) {
                i++;
              }
              bool_t imagFollows = (r[i] == 'i');
              lastElement = (r[i] != 'i' && r[i] != ',');
              r[i] = 0;
              stringToReal34(r, VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element));
              // imaginary part
              if(imagFollows) {
                xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
                while(r[0] == ' ') {
                  xcopy(r, r + 1, strlen(r));
                }
                i = 0;
                while(r[i] != ',' && r[i] != ']' && r[i] != 0) {
                  i++;
                }
                lastElement = (r[i] != ',');
                r[i] = 0;
                stringToReal34(r, VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element));
              }
              if(lastElement) {
                if(element < (rows * cols - 1)) {
                  printf("\nmalformed register value. Not enough elements\n");
                  abortTest();
                }
                break;
              }
              if(element >= (rows * cols - 1)) {
                printf("\nmalformed register value. Too many elements\n");
                abortTest();
                break;
              }
              xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
              while(r[0] == ' ') {
                xcopy(r, r + 1, strlen(r));
              }
            }
            if(am != amNone) {
              setRegisterTag(regist, am);
            }
          }
          else {
            printf("\nmalformed register value. Missing left bracket after number of columns\n");
            abortTest();
          }
        }
        else {
          printf("\nmalformed register value. Missing comma between number of rows and of columns\n");
          abortTest();
        }
      }
      else {
        printf("\nmalformed register value. Value does not begin with 'M'\n");
        abortTest();
      }
    }
    else {
      printf("\nmalformed register value. Unknown data type %s for register %s\n", l, p+1);
      abortTest();
    }

    //if(letter == 0) {
    //  printf("  R%d = ", regist);
    //}
    //else {
    //  printf("  R%c = ", letter);
    //}

    //printRegisterToConsole(regist, 0);
    //printf("\n");
  }

  //Setting a program to run
  else if(strcmp(l, "PGM") == 0) {
    r[strlen(r) - 1] = 0;
    label = findNamedLabel(r + 1, GLOBAL_LABELS);
    if(label == INVALID_VARIABLE) {
      printf("\nUnknown global label: %s\n", r+1);
      abortTest();
    }
  }

  else {
    printf("\nUnknown setting %s.\n", l);
    abortTest();
  }
}



void inParameters(char *token) {
  char parameter[2000];
  int32_t lg;

  strReplace(token, "inf", "9e9999");

  while(*token == ' ') {
    token++;
  }
  while(*token != 0) {
    int32_t index = 0;
    while(*token != ' ' && *token != 0) {
      if(*token == '"') { // Inside a string
        lg = endOfString(token) - token;
        if(index + lg >= (int)sizeof(parameter)) {
          printf("\nParameter token is too long for the %d-byte parser buffer.\n", (int)sizeof(parameter));
          abortTest();
          return;
        }
        strncpy(parameter + index, token, lg--);
        index += lg;
        token += lg;
      }
      if(index >= (int)sizeof(parameter) - 1) {
        printf("\nParameter token is too long for the %d-byte parser buffer.\n", (int)sizeof(parameter));
        abortTest();
        return;
      }
      parameter[index++] = *(token++);
    }
    parameter[index] = 0;

    setParameter(parameter);

    while(*token == ' ') {
      token++;
    }
  }
}



// A complex literal is either "re i im", rectangular and untagged, or "magnitude ∠ angle" (ang also accepted) with the angular mode after the
// closing quote, "3 ∠ 60":DEG. The polar form is converted the way the NIM close does in bufferize.c and tagged mode | amPolar. r arrives as
// the quoted value with the optional :MODE after it and leaves as the real part text; real and imag leave as rectangular text.
static uint32_t parseComplexLiteral(char *r, char *real, char *imag, char *angMod, bool_t *polarLiteral) {
  uint32_t am = amNone;
  int32_t i, separatorLength = 1;

  *polarLiteral = false;
  i = 0;
  while(r[i] != ':' && r[i] != 0) {
    i++;
  }
  if(r[i] == ':') {
    r[i] = 0;
    strcpy(angMod, r + i + 1);
    if(strcmp(angMod, "DEG"   ) == 0) {
      am = amDegree;
    }
    else if(strcmp(angMod, "DMS"   ) == 0) {
      am = amDMS;
    }
    else if(strcmp(angMod, "RAD"   ) == 0) {
      am = amRadian;
    }
    else if(strcmp(angMod, "MULTPI") == 0) {
      am = amMultPi;
    }
    else if(strcmp(angMod, "GRAD"  ) == 0) {
      am = amGrad;
    }
    else {
      printf("\nMalformed register complex34 angular mode. Unknown angular mode after complex value.\n");
      abortTest();
    }
  }

  // remove beginning and ending " and removing leading spaces; the closing quote stays on the value when a tag follows it
  xcopy(r, r + 1, strlen(r));
  while(r[0] == ' ') {
    xcopy(r, r + 1, strlen(r));
  }
  if(r[0] != 0 && r[strlen(r) - 1] == '"') {
    r[strlen(r) - 1] = 0;
  }

  // find the ∠ or ang separating magnitude and angle, else the i separating the real and imagynary part
  i = 0;
  while(strncmp(r + i, "\xe2\x88\xa0", 3) != 0 && strncmp(r + i, "ang", 3) != 0 && r[i] != 0) {
    i++;
  }
  if(r[i] != 0) {
    *polarLiteral = true;
    separatorLength = 3;
  }
  else {
    i = 0;
    while(r[i] != 'i' && r[i] != 0) {
      i++;
    }
  }
  if(r[i] == 0) {
    printf("\nMalformed register complex34 value. Missing i between real and imaginary part.\n");
    abortTest();
  }
  if(*polarLiteral != (am != amNone)) {
    printf("\nMalformed register complex34 value. A polar literal takes an angular mode after the closing quote and a rectangular one takes none.\n");
    abortTest();
  }

  // separate real and imaginary part
  r[i] = 0;
  strcpy(real, r);
  strcpy(imag, r + i + separatorLength);

  // remove leading spaces
  while(imag[0] == ' ') {
    xcopy(imag, imag + 1, strlen(imag));
  }

  // removing trailing spaces from real part
  while(real[strlen(real) - 1] == ' ') {
    real[strlen(real) - 1] = 0;
  }

  // removing trailing spaces from imaginary part
  while(imag[strlen(imag) - 1] == ' ') {
    imag[strlen(imag) - 1] = 0;
  }

  // replace , with . in the real part
  for(i=0; i<(int)strlen(real); i++) {
    if(real[i] == ',') {
      real[i] = '.';
    }
  }

  // replace , with . in the imaginary part
  for(i=0; i<(int)strlen(imag); i++) {
    if(imag[i] == ',') {
      imag[i] = '.';
    }
  }

  if(*polarLiteral) {
    cplx_t z;
    real34_t re34, im34;
    stringToReal34(real, &re34);
    stringToReal34(imag, &im34);
    real34ToReal(&re34, &z.Mag);
    real34ToReal(&im34, &z.Arg);
    convertAngleFromTo(&z.Arg, am, amRadian, &ctxtReal39);
    if(realCompareLessThan(&z.Mag, const_0)) {
      realSetPositiveSign(&z.Mag);
      realAdd(&z.Arg, const39_pi, &z.Arg, &ctxtReal39);
    }
    realPolarToRectangular(&z.Mag, &z.Arg, &z, &ctxtReal39);                     // theta in radian
    realToReal34(&z.Real, &re34);
    realToReal34(&z.Imag, &im34);
    real34ToString(&re34, real);
    real34ToString(&im34, imag);
    strcpy(r, real);
    am |= amPolar;
  }
  return am;
}


void checkRegisterType(calcRegister_t regist, char letter, uint32_t expectedDataType, uint32_t expectedTag) {
  if(getRegisterDataType(regist) != expectedDataType) {
    if(letter == 0) {
      printf("\nRegister %d should be %s but it is %s!\n", regist, getDataTypeName(expectedDataType, true, false), getDataTypeName(getRegisterDataType(regist), true, false));
      printf("R%d = ", regist);
    }
    else {
      printf("\nRegister %c should be %s but it is %s!\n", letter, getDataTypeName(expectedDataType, true, false), getDataTypeName(getRegisterDataType(regist), true, false));
      printf("R%c = ", letter);
    }
    printRegisterToConsole(regist, "", "\n");
    abortTest();
  }

  if(getRegisterTag(regist) != expectedTag) {
    if(getRegisterDataType(regist) == dtShortInteger) {
      if(letter == 0) {
        printf("\nRegister %d is a short integer base %u but it should be base %u!\n", regist, expectedTag, getRegisterShortIntegerBase(regist));
        printf("R%d = ", regist);
      }
      else {
        printf("\nRegister %c is a short integer base %u but it should be base %u!\n", letter, expectedTag, getRegisterShortIntegerBase(regist));
        printf("R%c = ", letter);
      }
      printRegisterToConsole(regist, "", "\n");
      abortTest();
    }
    else if(getRegisterDataType(regist) == dtReal34) {
      if(letter == 0) {
        printf("\nRegister %d should be a real tagged %s but it is tagged %s!\n", regist, getAngularModeName(expectedTag), getAngularModeName(getRegisterAngularMode(regist)));
        printf("R%d = ", regist);
      }
      else {
        printf("\nRegister %c should be a real tagged %s but it is tagged %s!\n", letter, getAngularModeName(expectedTag), getAngularModeName(getRegisterAngularMode(regist)));
        printf("R%c = ", letter);
      }
      printRegisterToConsole(regist, "", "\n");
      abortTest();
    }
    else if(getRegisterDataType(regist) == dtLongInteger) {
      if(letter == 0) {
        printf("\nRegister %d should be a long integer tagged %u but it is tagged %u!\n", regist, expectedTag, getRegisterLongIntegerSign(regist));
        printf("R%d = ", regist);
      }
      else {
        printf("\nRegister %c should be a long integer tagged %u but it is tagged %u!\n", letter, expectedTag, getRegisterLongIntegerSign(regist));
        printf("R%c = ", letter);
      }
      printRegisterToConsole(regist, "", "\n");
      abortTest();
    }
  }
}



// A wide value into a real34 the one way the firmware rounds a result: to the significant digit count convertRealToReal34ResultRegister uses, registerValueConversions.c, keeping
// the finite value where an SDIGS rounding overflows the Real34 exponent ceiling, as adjustRealRegister does. Both the Out: reference and the register value under test take this
// route, so the two are compared at the same working precision the calculator produced them at.
static void referenceWideToReal34(const real_t *wide, real34_t *out) {
  real_t rounded;
  roundToSignificantDigits(wide, &rounded, significantDigits == 0 ? 34 : significantDigits, &ctxtReal75);
  realToReal34(&rounded, out);
  if(real34IsInfinite(out)) {
    realToReal34(wide, out);
  }
}


// An Out: reference value into a real34, rounded the one way the firmware rounds a result, so a reference carried to more than 34 digits lands on the same 34 the calculator
// produces. The string is read at the 75 digit context and rounded to the significant digit count convertRealToReal34ResultRegister uses, registerValueConversions.c. A
// reference already at 34 digits is unchanged, so the existing files read exactly as before.
void expectedReferenceToReal34(const char *text, real34_t *out) {
  real_t wide;
  stringToReal(text, &wide, &ctxtReal75);
  referenceWideToReal34(&wide, out);
}


int relativeErrorReal34(real34_t *expectedValue34, real34_t *value34, char *numberPart, calcRegister_t regist, char letter) {
  real_t expectedValue, value, relativeError, valueWide;
  real34_t value34Rounded;

  // The register under test takes the same rounding as the reference, so a value and a reference that agree to the significant digits in force compare equal.
  real34ToReal(value34, &valueWide);
  referenceWideToReal34(&valueWide, &value34Rounded);
  if(real34CompareEqual(expectedValue34, &value34Rounded)) {                                                            // equal at the working precision is a pass; the relative error below reads an exact zero as -1 correct digits
    return RE_ACCURATE;
  }
  real34ToReal(expectedValue34, &expectedValue);
  real34ToReal(&value34Rounded, &value);

  realSubtract(&expectedValue, &value, &relativeError, &ctxtReal39);

  if(!realIsZero(&expectedValue)) {
    realDivide(&relativeError, &expectedValue, &relativeError, &ctxtReal39);
  }
  else {
    realCopy(&value, &relativeError);
  }
  realSetPositiveSign(&relativeError);

  correctSignificantDigits = -relativeError.exponent - relativeError.digits;
  if(reportAccuracy) {
    printf("ACCURACY %s:%d %s %d\n", fileName, lineNumber, numberPart, correctSignificantDigits);
  }
  ctxtReal39.digits = 2;
  realPlus(&relativeError, &relativeError, &ctxtReal39);
  ctxtReal39.digits = 39;
  if(correctSignificantDigits < requiredSignificantDigits) {
    realToString(&relativeError, realString);
    if(letter == 0) {
      printf("\nThere are only %d correct significant digits in the %s part of register %d! Relative error is %s\n", correctSignificantDigits, numberPart, regist, realString);
      printf("R%d = ", regist);
      printReal34ToConsole(&value34Rounded, "", "\n");
    }
    else {
      printf("\nThere are only %d correct significant digits in the %s part of register %c! Relative error is %s\n", correctSignificantDigits, numberPart, letter, realString);
      printf("%c = ", letter);
      printReal34ToConsole(&value34Rounded, "", "\n");
    }
    printf("%s\n", lastInParameters);
    printf("%s\n", line);
    printf("in file %s line %d\n", fileName, lineNumber);
    puts(registerExpectedAndValue);
  }

  return (correctSignificantDigits < requiredSignificantDigits) ? RE_INACCURATE : RE_ACCURATE;
}



void wrongElementValue(calcRegister_t regist, char letter, int row, int col, char *expectedValue) {
  if(letter == 0) {
    printf("\nRegister %d value should be ", regist);
  }
  else {
    printf("\nRegister %c value should be ", letter);
  }
  if(row > 0 && col > 0) {
    printf("%s for element (%d, %d)\nbut it is ", expectedValue, row, col);
  }
  else {
    printf("%s\nbut it is ", expectedValue);
  }
  switch(getRegisterDataType(regist)) {
    case dtReal34Matrix:
      if(row > 0 && col > 0) {
        char str[300];
        int cols = REGISTER_MATRIX_HEADER(regist)->matrixColumns;
        real34ToString(REGISTER_REAL34_MATRIX_ELEMENTS(regist) + (row - 1) * cols + (col - 1), str);
        printf("%s\n", str);
      }
      else {
        printf("a real matrix\n");
      }
      break;

    case dtComplex34Matrix:
      if(row > 0 && col > 0) {
        char str[300];
        int cols = REGISTER_MATRIX_HEADER(regist)->matrixColumns;
        real34ToString(VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + (row - 1) * cols + (col - 1)), str);
        printf("%s", str);
        real34ToString(VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + (row - 1) * cols + (col - 1)), str);
        printf(" %c ix %s\n", str[0] == '-' ? '-' : '+', str + (str[0] == '-' ? 1 : 0));
      }
      else {
        printf("a complex matrix\n");
      }
      break;

    default:
      printRegisterToConsole(regist, "", "\n");
  }
  abortTest();
}



void wrongRegisterValue(calcRegister_t regist, char letter, char *expectedValue) {
  wrongElementValue(regist, letter, 0, 0, expectedValue);
}



void wrongRegisterMatrixSize(calcRegister_t regist, char letter, int expectedRows, int expectedCols) {
  if(letter == 0) {
    printf("\nRegister %d value should be of ", regist);
  }
  else {
    printf("\nRegister %c value should be of ", letter);
  }
  printf("%dx%d size\nbut it is of ", expectedRows, expectedCols);
  printf("%dx%d", REGISTER_MATRIX_HEADER(regist)->matrixRows, REGISTER_MATRIX_HEADER(regist)->matrixColumns);
  printf("\nwrong size of matrix\n");
  abortTest();
}



void expectedAndShouldBeValueForElement(calcRegister_t regist, char letter, int row, int col, char *expectedValue, char *expectedAndValue) {
  char str[REGISTER_TEXT_LENGTH];

  if(letter == 0) {
    sprintf(expectedAndValue, "\nRegister %d value should be ", regist);
  }
  else {
    sprintf(expectedAndValue, "\nRegister %c value should be ", letter);
  }
  strcat(expectedAndValue, expectedValue);
  if(row > 0 && col > 0) {
    sprintf(expectedAndValue + strlen(expectedAndValue), " for element (%d, %d)", row, col);
  }
  strcat(expectedAndValue, "\nbut it is ");
  switch(getRegisterDataType(regist)) {
    case dtReal34Matrix:
      if(row > 0 && col > 0) {
        int cols = REGISTER_MATRIX_HEADER(regist)->matrixColumns;
        real34ToString(REGISTER_REAL34_MATRIX_ELEMENTS(regist) + (row - 1) * cols + (col - 1), str);
      }
      else {
        strcpy(str, "a real matrix");
      }
      break;

    case dtComplex34Matrix:
      if(row > 0 && col > 0) {
        int cols = REGISTER_MATRIX_HEADER(regist)->matrixColumns;
        const real34_t *re34 = VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + (row - 1) * cols + (col - 1));
        const real34_t *im34 = VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + (row - 1) * cols + (col - 1));
        real34ToString(re34, str);
        strcat(expectedAndValue, str);
        if(real34IsNegative(im34)) {
          strcat(expectedAndValue, " -ix");
          real34ToString(im34, str);
          str[0] = ' ';
        }
        else {
          strcat(expectedAndValue, " +ix ");
          real34ToString(im34, str);
        }
      }
      else {
        strcpy(str, "a complex matrix");
      }
      break;
    default:
      printRegisterToString(regist, str);
  }
  strcat(expectedAndValue, str);
  strcat(expectedAndValue, "\n");
}



void expectedAndShouldBeValue(calcRegister_t regist, char letter, char *expectedValue, char *expectedAndValue) {
  expectedAndShouldBeValueForElement(regist, letter, 0, 0, expectedValue, expectedAndValue);
}



bool_t real34AreEqual(real34_t *a, real34_t *b) {
  if( real34IsNaN(a) &&  real34IsNaN(b)) {
    return true;
  }
  if( real34IsNaN(a) && !real34IsNaN(b)) {
    return false;
  }
  if(!real34IsNaN(a) &&  real34IsNaN(b)) {
    return false;
  }

  if( real34IsInfinite(a) && !real34IsInfinite(b)) {
    return false;
  }
  if(!real34IsInfinite(a) &&  real34IsInfinite(b)) {
    return false;
  }
  if( real34IsInfinite(a) &&  real34IsInfinite(b)) {
    if(real34IsPositive(a) && real34IsPositive(b)) {
      return true;
    }
    if(real34IsNegative(a) && real34IsNegative(b)) {
      return true;
    }
    return false;
  }
  if(real34IsZero(a) && real34IsZero(b)) {
    return real34IsNegative(a) == real34IsNegative(b);
  }

  return real34CompareEqual(a, b);
}



// A number as shown, reduced to sign, digits and radix, E for the product sign and the exponent's superscript digits and minus; every other glyph and
// ASCII byte (a group separator, a space, the Z: prefix) dropped
static void compactNumberText(const char *shown, char *compact) {
  const uint16_t product    = (uint16_t)(((uint8_t)PRODUCT_SIGN[0]  << 8) | (uint8_t)PRODUCT_SIGN[1]);
  const uint16_t superZero  = (uint16_t)(((uint8_t)STD_SUP_0[0]     << 8) | (uint8_t)STD_SUP_0[1]);
  const uint16_t superNine  = (uint16_t)(((uint8_t)STD_SUP_9[0]     << 8) | (uint8_t)STD_SUP_9[1]);
  const uint16_t superMinus = (uint16_t)(((uint8_t)STD_SUP_MINUS[0] << 8) | (uint8_t)STD_SUP_MINUS[1]);
  int32_t n = 0;
  bool_t inExponent = false;
  for(int32_t k = 0; shown[k] != 0 && n < 990; k++) {
    uint8_t b = (uint8_t)shown[k];
    if(b & 0x80) {
      uint16_t glyph = (uint16_t)((b << 8) | (uint8_t)shown[k + 1]);
      k++;
      if(glyph == product) {
        compact[n++] = 'E';
        inExponent = true;
      }
      else if(inExponent && glyph >= superZero && glyph <= superNine) {
        compact[n++] = '0' + (glyph - superZero);
      }
      else if(inExponent && glyph == superMinus) {
        compact[n++] = '-';
      }
    }
    else if((b >= '0' && b <= '9') || b == '.' || b == '-') {
      compact[n++] = b;
    }
  }
  compact[n] = 0;
}



#if defined(OPTION_XFN_1000)
  // One register of an XFN triple as a real of up to 1071 digits: a long integer through its decimal text, a real34 as it is
  static bool_t xfnRegisterAsReal(calcRegister_t regist, real_t *value, realContext_t *c) {
    if(getRegisterDataType(regist) == dtLongInteger) {
      longInteger_t lgInt;
      char *text = malloc(2200);
      convertLongIntegerRegisterToLongInteger(regist, lgInt);
      longIntegerToString(lgInt, 10, text);
      longIntegerFree(lgInt);
      stringToReal(text, value, c);
      free(text);
      return true;
    }
    if(getRegisterDataType(regist) == dtReal34) {
      real34ToReal(REGISTER_REAL34_DATA(regist), value);
      return true;
    }
    return false;
  }
#endif // OPTION_XFN_1000



void checkExpectedOutParameter(char *p) {
  calcRegister_t regist = 0;
  char l[2000], r[2000], real[2000], imag[2000], angMod[2000], letter = 0;
  int32_t i;
  angularMode_t am = amDegree;
  real34_t expectedReal34, expectedImag34;

  //printf("  Checking %s\n", p);

  i = 0;
  while(p[i] != '=' && p[i] != 0) {
    i++;
  }
  if(p[i] == 0) {
    printf("\nMalformed out parameter. Missing equal sign, remember that no space is allowed around the equal sign.\n");
    abortTest();
    return;
  }

  p[i] = 0;
  if((size_t)i >= sizeof(l) || strlen(p + i + 1) >= sizeof(r)) {
    printf("\nParameter setting is too long for the parser buffers.\n");
    abortTest();
    return;
  }
  strcpy(l, p);
  strcpy(r, p + i + 1);

  if(r[0] == 0) {
    printf("\nMalformed out parameter. Missing value after equal sign, remember that no space is allowed around the equal sign.\n");
    abortTest();
  }

  //Checking a flag
  if(!strncmp(l, "FL_", 3)) {
    if(r[0] != '0' && r[0] != '1' && r[1] != 0) {
      printf("\nMalformed flag checking. The rvalue must be 0 or 1.\n");
      abortTest();
    }

    //Lettered flag
    if(l[3] >= 'A' && l[4] == 0) {
      if(strstr(regNames, l + 3) != NULL) {
        uint16_t flg;

        flg = l[3] == 'T' ? 103 :
              l[3] == 'L' ? 108 :
              l[3] <= 'D' ? l[3] + 39 :
              l[3] <= 'K' ? l[3] + 36 :
                            l[3] + 12;

        if(r[0] == '1') {
          if(!getFlag(flg)) {
            printf("\nFlag %c should be set but it is clear!\n", l[1]);
            abortTest();
          }
        }
        else {
          if(getFlag(flg)) {
            printf("\nFlag %c should be clear but it is set!\n", l[1]);
            abortTest();
          }
        }
      }
      else {
        printf("\nMalformed flag checking. After FL_ there shall be a number from 0 to 111, a lettered, or a system flag.\n");
        abortTest();
      }
    }

    //Numbered flag
    else if(   (l[3] >= '0' && l[3] <= '9' && l[4] == 0)
            || (l[3] >= '0' && l[3] <= '9' && l[4] >= '0' && l[4] <= '9' && l[5] == 0)
            || (l[3] >= '0' && l[3] <= '9' && l[4] >= '0' && l[4] <= '9' && l[5] >= '0' && l[5] <= '9' && l[6] == 0)) {
      uint16_t flg = atoi(l + 3);
      if(flg <= 111) {
        if(r[0] == '1' && !getFlag(flg)) {
          printf("\nFlag %d should be set but it is clear!\n", flg);
          abortTest();
        }
        else if(r[0] == '0' && getFlag(flg)) {
          printf("\nFlag %d should be clear but it is set!\n", flg);
          abortTest();
        }
      }
      else {
        printf("\nMalformed flag checking in line. After FL_ there shall be a number from 0 to 111, a lettered, or a system flag.\n");
        abortTest();
      }
    }

    //System flag
    else {
      if(!strcmp(l+3, "UCOMB")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_UCOMB)) {
          printf("\nSystem flag UCOMB should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_UCOMB)) {
          printf("\nSystem flag UCOMB should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "UCNST")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_UCNST)) {
          printf("\nSystem flag UCNST should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_UCNST)) {
          printf("\nSystem flag UCNST should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "SPCRES")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_SPCRES)) {
          printf("\nSystem flag SPCRES should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_SPCRES)) {
          printf("\nSystem flag SPCRES should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "CPXRES")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_CPXRES)) {
          printf("\nSystem flag CPXRES should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_CPXRES)) {
          printf("\nSystem flag CPXRES should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "IGN1ER")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_IGN1ER)) {
          printf("\nSystem flag IGN1ER should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_IGN1ER)) {
          printf("\nSystem flag IGN1ER should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "CARRY")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_CARRY)) {
          printf("\nSystem flag CARRY should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_CARRY)) {
          printf("\nSystem flag CARRY should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "OVERFL")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_OVERFLOW)) {
          printf("\nSystem flag OVERFL should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_OVERFLOW)) {
          printf("\nSystem flag OVERFL should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "ASLIFT")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_ASLIFT)) {
          printf("\nSystem flag ASLIFT should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_ASLIFT)) {
          printf("\nSystem flag ASLIFT should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "YMD")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_YMD)) {
          printf("\nSystem flag YMD should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_YMD)) {
          printf("\nSystem flag YMD should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "MDY")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_MDY)) {
          printf("\nSystem flag MDY should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_MDY)) {
          printf("\nSystem flag MDY should be clear but it is set!\n");
          abortTest();
        }
      }
      else if(!strcmp(l+3, "DMY")) {
        if(r[0] == '1' && !getSystemFlag(FLAG_DMY)) {
          printf("\nSystem flag DMY should be set but it is clear!\n");
          abortTest();
        }
        else if(r[0] == '0' && getSystemFlag(FLAG_DMY)) {
          printf("\nSystem flag DMY should be clear but it is set!\n");
          abortTest();
        }
      }
      else {
        printf("\nMalformed numbered flag checking. After FL_ there shall be a number from 0 to 111, a lettered, or a system flag.\n");
        abortTest();
      }
    }
  }

  //Checking integer mode
  else if(strcmp(l, "IM") == 0) {
    if(strcmp(r, "1COMPL") == 0) {
      if(shortIntegerMode != SIM_1COMPL) {
        printf("\nInteger mode should be 1COMPL but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "2COMPL") == 0) {
      if(shortIntegerMode != SIM_2COMPL) {
        printf("\nInteger mode should be 2COMPL but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "UNSIGN") == 0) {
      if(shortIntegerMode != SIM_UNSIGN) {
        printf("\nInteger mode should be UNSIGN but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "SIGNMT") == 0) {
      if(shortIntegerMode != SIM_SIGNMT) {
        printf("\nInteger mode should be SIGNMT but it is not!\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed integer mode checking. The rvalue must be 1COMPL, 2COMPL, UNSIGN or SIGNMT.\n");
      abortTest();
    }
  }

  //Checking complex mode
  else if(strcmp(l, "CM") == 0) {
    if(strcmp(r, "RECT") == 0) {
      if(getSystemFlag(FLAG_POLAR)) {
        printf("\ncomplex mode should be RECT but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "POLAR") == 0) {
      if(!getSystemFlag(FLAG_POLAR)) {
        printf("\ncomplex mode should be POLAR but it is not!\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed complex mode checking. The rvalue must be RECT or POLAR.\n");
      abortTest();
    }
  }

  //Checking angular mode
  else if(strcmp(l, "AM") == 0) {
    if(strcmp(r, "DEG") == 0) {
      if(currentAngularMode != amDegree) {
        printf("\nAngular mode should be DEGREE but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "DMS") == 0) {
      if(currentAngularMode != amDMS) {
        printf("\nAngular mode should be DMS but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "RAD") == 0) {
      if(currentAngularMode != amRadian) {
        printf("\nAngular mode should be RAD but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "MULTPI") == 0) {
      if(currentAngularMode != amMultPi) {
        printf("\nAngular mode should be MULTPI but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "GRAD") == 0) {
      if(currentAngularMode != amGrad) {
        printf("\nAngular mode should be GRAD but it is not!\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed angular mode checking. The rvalue must be DEG, DMS, GRAD, RAD or MULTPI.\n");
      abortTest();
    }
  }

  //Checking stack size
  else if(strcmp(l, "SS") == 0) {
    if(strcmp(r, "4") == 0) {
      if(getSystemFlag(FLAG_SSIZE8)) {
        printf("\nStack size should be 4 but it is not!\n");
        abortTest();
      }
    }
    else if(strcmp(r, "8") == 0) {
      if(!getSystemFlag(FLAG_SSIZE8)) {
        printf("\nStack size should be 8 but it is not!\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed stack size checking. The rvalue must be 4 or 8.\n");
      abortTest();
    }
  }

  //Checking word size
  else if(strcmp(l, "WS") == 0) {
    if(   (r[0] >= '0' && r[0] <= '9' && r[1] == 0)
       || (r[0] >= '0' && r[0] <= '9' && r[1] >= '0' && r[1] <= '9' && r[2] == 0)) {
      uint16_t ws = atoi(r);

      if(ws == 0) {
        ws = 64;
      }
      if(ws <= 64) {
        if(shortIntegerWordSize != ws) {
          printf("\nShort integer word size should be %u but it is %u!\n", ws, shortIntegerWordSize);
          abortTest();
        }
      }
      else {
        printf("\nMalformed word size checking. The rvalue must be from 0 to 64 (0 is the same as 64).\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed word size checking. The rvalue must be a number from 0 to 64 (0 is the same as 64).\n");
      abortTest();
    }
  }

  //Checking J/G
  else if(strcmp(l, "JG") == 0) {
    if(                 (r[0] >= '0' && r[0] <= '9' &&
        ((r[1] == 0) || (r[1] >= '0' && r[1] <= '9' &&
        ((r[2] == 0) || (r[2] >= '0' && r[2] <= '9' &&
        ((r[3] == 0) || (r[3] >= '0' && r[3] <= '9' &&
        ((r[4] == 0) || (r[4] >= '0' && r[4] <= '9' &&
        ((r[5] == 0) || (r[5] >= '0' && r[5] <= '9' &&
        ((r[6] == 0) || (r[6] >= '0' && r[6] <= '9' &&
        ((r[7] == 0) || (r[7] >= '0' && r[7] <= '9' &&
        ((r[8] == 0) || (r[8] >= '0' && r[8] <= '9' &&
        ((r[9] == 0) ))))))))))))))))))) {
      uint32_t jg = atoi(r);
      if(firstGregorianDay != jg) {
        printf("\nJ/G should be %u but it is %u!\n", jg, firstGregorianDay);
        abortTest();
      }
      firstGregorianDay = atoi(r);
    }
    else {
      printf("\nMalformed J/G setting. The rvalue must be a number.\n");
      abortTest();
    }
  }

  //Checking significant digits
  else if(strcmp(l, "SD") == 0) {
    if(   (r[0] >= '0' && r[0] <= '9' && r[1] == 0)
       || (r[0] >= '0' && r[0] <= '9' && r[1] >= '0' && r[1] <= '9' && r[2] == 0)) {
      uint16_t sd = atoi(r);

      if(sd <= 34) {
        if(significantDigits != sd) {
          printf("\nNumber of significant digits should be %u but it is %u!\n", sd, significantDigits);
          abortTest();
        }
      }
      else {
        printf("\nMalformed significant digits checking. The rvalue must be from 0 to 34 (0 is the same as 34).\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed significant digits checking. The rvalue must be a number from 0 to 34 (0 is the same as 34).\n");
      abortTest();
    }
  }

  //Checking rounding mode
  else if(strcmp(l, "RMODE") == 0) {
    if(r[0] >= '0' && r[0] <= '9' && r[1] == 0) {
      uint16_t rm = atoi(r);

      if(rm <= 6) {
        if(roundingMode != rm) {
          printf("\nRounding mode should be %u but it is %u!\n", rm, roundingMode);
          abortTest();
        }
      }
      else {
        printf("\nMalformed rounding mode checking. The rvalue must be a number from 0 to 6.\n");
        abortTest();
      }
    }
    else {
      printf("\nMalformed rounding mode checking. The rvalue must be a number from 0 to 6.\n");
      abortTest();
    }
  }

  //Checking display rounding mode
  else if(strcmp(l, "DRM") == 0) {
    if(r[0] >= '0' && r[0] <= '6' && r[1] == 0) {
      if(displayRoundingMode != r[0] - '0') {
        printf("\nDisplay rounding mode should be %c but it is %u!\n", r[0], displayRoundingMode);
        abortTest();
      }
    }
    else {
      printf("\nMalformed display rounding mode checking. The rvalue must be a number from 0 to 6.\n");
      abortTest();
    }
  }

  //Checking the exact text of the real in X: every digit, trailing zeros included, and the exponent
  else if(strcmp(l, "RXT") == 0) {
    char text[64];
    if(getRegisterDataType(REGISTER_X) != dtReal34) {
      printf("\nRegister X should be a real34 for RXT but it is not!\n");
      abortTest();
    }
    real34ToString(REGISTER_REAL34_DATA(REGISTER_X), text);
    if(strcmp(text, r) != 0) {
      printf("\nRegister X should be %s but it is %s!\n", r, text);
      abortTest();
    }
  }

  //Checking the exact text of every real34 part of X, comma separated: a real, the real then the imaginary part of a complex, the elements of a matrix row by row
  else if(strcmp(l, "RXTP") == 0) {
    char text[2000];
    int32_t parts = 0, length = 0;
    const real34_t *part = NULL;
    switch(getRegisterDataType(REGISTER_X)) {
      case dtReal34:
      case dtTime: {
        parts = 1;
        part = REGISTER_REAL34_DATA(REGISTER_X);
        break;
      }
      case dtComplex34: {
        parts = 2;
        part = REGISTER_REAL34_DATA(REGISTER_X);
        break;
      }
      case dtReal34Matrix: {
        parts = REGISTER_MATRIX_HEADER(REGISTER_X)->matrixRows * REGISTER_MATRIX_HEADER(REGISTER_X)->matrixColumns;
        part = REGISTER_REAL34_MATRIX_ELEMENTS(REGISTER_X);
        break;
      }
      case dtComplex34Matrix: {
        parts = 2 * REGISTER_MATRIX_HEADER(REGISTER_X)->matrixRows * REGISTER_MATRIX_HEADER(REGISTER_X)->matrixColumns;
        part = (const real34_t *)REGISTER_COMPLEX34_MATRIX_ELEMENTS(REGISTER_X);
        break;
      }
      default: {
        printf("\nRegister X should be a real, a time, a complex or a matrix for RXTP but it is not!\n");
        abortTest();
        break;
      }
    }
    text[0] = 0;
    for(int32_t n = 0; n < parts; n++) {
      if(length > (int32_t)sizeof(text) - 64) {
        printf("\nRegister X has too many parts for RXTP!\n");
        abortTest();
        break;
      }
      if(n > 0) {
        text[length++] = ',';
      }
      real34ToString(part + n, text + length);
      length += strlen(text + length);
    }
    if(getRegisterDataType(REGISTER_X) == dtTime) {                                       // a time is its seconds value; the stored exponent is not part of it, so the value is compared, not the text form
      real34_t expected34, cmp;
      stringToReal34(r, &expected34);
      real34Compare(REGISTER_REAL34_DATA(REGISTER_X), &expected34, &cmp);
      if(!real34IsZero(&cmp)) {
        printf("\nRegister X time should be %s but it is %s!\n", r, text);
        abortTest();
      }
    }
    else if(strcmp(text, r) != 0) {
      printf("\nRegister X parts should be %s but they are %s!\n", r, text);
      abortTest();
    }
  }

  #if defined(OPTION_XFN_1000)
    //Checking the value of the XFN triple X x Y + Z, computed at 1071 digits, against the decimal given: equal in value, every digit
    else if(strcmp(l, "XFNV") == 0) {
      REAL_T_ALLOC(xfnValue, 1071);
      REAL_T_ALLOC(xfnTerm,  1071);
      REAL_T_ALLOC(xfnWant,  1071);
      realContext_t c = ctxtReal75;
      c.digits = 1071;
      if(!xfnRegisterAsReal(REGISTER_X, xfnValue, &c) || !xfnRegisterAsReal(REGISTER_Y, xfnTerm, &c)) {
        printf("\nRegisters X and Y should be an XFN triple for XFNV but they are not!\n");
        abortTest();
      }
      else {
        realMultiply(xfnValue, xfnTerm, xfnValue, &c);
        if(!xfnRegisterAsReal(REGISTER_Z, xfnTerm, &c)) {
          printf("\nRegister Z should be a real or a long integer for XFNV but it is not!\n");
          abortTest();
        }
        else {
          realAdd(xfnValue, xfnTerm, xfnValue, &c);
          stringToReal(r, xfnWant, &c);
          realSubtract(xfnValue, xfnWant, xfnTerm, &c);
          if(!realIsZero(xfnTerm)) {
            char *text = malloc(2200);
            realToString(xfnValue, text);
            printf("\nX x Y + Z should be %s but it is %s!\n", r, text);
            free(text);
            abortTest();
          }
        }
      }
      REAL_T_FREE(xfnWant,  1071);
      REAL_T_FREE(xfnTerm,  1071);
      REAL_T_FREE(xfnValue, 1071);
    }

    //Checking the 34-digit value the XFN view shows, the X x Y + Z line over the stack on the XFCNS menu: registerFMA, the call the view line makes
    else if(strcmp(l, "XFNW") == 0) {
      real_t product, term, addend;
      real34_t viewValue;
      angularMode_t viewAngle;
      char text[64];
      if(!isXFNregisterValid3r(REGISTER_X) || !registerFMA(REGISTER_X, &product, &term, &addend, &viewValue, &viewAngle, &ctxtReal34)) {
        printf("\nRegisters X, Y and Z should be an XFN triple for XFNW but they are not!\n");
        abortTest();
      }
      else {
        real34ToString(&viewValue, text);
        if(strcmp(text, r) != 0) {
          printf("\nThe XFN view should show %s but it shows %s!\n", r, text);
          abortTest();
        }
      }
    }

    //Checking the plain XFN string, every digit of X x Y + Z as the print and the TSV and .d47 export write it
    else if(strcmp(l, "XFNP") == 0) {
      char *text = malloc(2200);
      text[0] = 0;
      if(!registerFMAOutputPlainString(REGISTER_X, "", text) || strcmp(text, r) != 0) {
        printf("\nThe plain XFN string should be %s but it is %s!\n", r, text);
        abortTest();
      }
      free(text);
    }

    //Checking the XFN string the SHOW screen takes, reduced to its digits, the radix and the exponent: 1.23E-4 for 1.23 x10^-4, grouping dropped
    else if(strcmp(l, "XFNS") == 0) {
      char *text = malloc(6000);
      char *compact = malloc(2200);
      int32_t n = 0;
      bool_t inExponent = false;
      const uint16_t product    = (uint16_t)(((uint8_t)PRODUCT_SIGN[0]  << 8) | (uint8_t)PRODUCT_SIGN[1]);
      const uint16_t superZero  = (uint16_t)(((uint8_t)STD_SUP_0[0]     << 8) | (uint8_t)STD_SUP_0[1]);
      const uint16_t superNine  = (uint16_t)(((uint8_t)STD_SUP_9[0]     << 8) | (uint8_t)STD_SUP_9[1]);
      const uint16_t superMinus = (uint16_t)(((uint8_t)STD_SUP_MINUS[0] << 8) | (uint8_t)STD_SUP_MINUS[1]);
      text[0] = 0;
      if(!registerFMAOutputString(REGISTER_X, "", text)) {
        printf("\nRegisters X, Y and Z should be an XFN triple for XFNS but they are not!\n");
        abortTest();
      }
      else {
        for(int32_t k = 0; text[k] != 0 && n < 2190; k++) {
          uint8_t b = (uint8_t)text[k];
          if(b & 0x80) {
            uint16_t glyph = (uint16_t)((b << 8) | (uint8_t)text[k + 1]);
            k++;
            if(glyph == product) {
              compact[n++] = 'E';
              inExponent = true;
            }
            else if(inExponent && glyph >= superZero && glyph <= superNine) {
              compact[n++] = '0' + (glyph - superZero);
            }
            else if(inExponent && glyph == superMinus) {
              compact[n++] = '-';
            }
          }
          else if((b >= '0' && b <= '9') || b == '.' || b == '-') {
            compact[n++] = b;
          }
        }
        compact[n] = 0;
        if(strcmp(compact, r) != 0) {
          printf("\nThe XFN SHOW string should be %s but it is %s!\n", r, compact);
          abortTest();
        }
      }
      free(compact);
      free(text);
    }
  #endif // OPTION_XFN_1000

  //Checking the number the printer route sent since the last In: line: the bytes 0-9 . - E kept, every other byte (tabs, spaces, control codes) dropped
  else if(strcmp(l, "PRX") == 0) {
    char printed[4096];
    int32_t n = 0;
    for(int32_t k = 0; k < printedLength; k++) {
      if(strchr("0123456789.-E", printedBytes[k]) != NULL && printedBytes[k] != 0) {
        printed[n++] = printedBytes[k];
      }
    }
    printed[n] = 0;
    if(strcmp(printed, r) != 0) {
      printf("\nThe printer should have printed %s but it printed %s!\n", r, printed);
      abortTest();
    }
  }

  //Checking the text the printer route sent since the last In: line: every printable byte except the space. The rvalue is in quotes
  else if(strcmp(l, "PRT") == 0) {
    char printed[4096];
    int32_t n = 0;
    printed[n++] = '"';
    for(int32_t k = 0; k < printedLength && n < 4090; k++) {
      if(printedBytes[k] > ' ' && printedBytes[k] < 0x7f) {
        printed[n++] = printedBytes[k];
      }
    }
    printed[n++] = '"';
    printed[n] = 0;
    if(strcmp(printed, r) != 0) {
      printf("\nThe printer should have printed %s but it printed %s!\n", r, printed);
      abortTest();
    }
  }

  //Checking the text of X as the TSV row and the clipboard write it: copyRegisterToClipboardString2, utf8ToString and stringToASCII, the steps of
  //stackregister_csv_out. The rvalue is in quotes, \" for a quote and \\ for a backslash
  else if(strcmp(l, "TSX") == 0) {
    char *row = malloc(TMP_STR_LENGTH);
    char *text = malloc(TMP_STR_LENGTH);
    int32_t n = 0;
    const bool_t quoted = (r[0] == '"');
    copyRegisterToClipboardString2(REGISTER_X, row);
    utf8ToString((uint8_t *)row, text);
    stringToASCII(text, row);
    for(int32_t k = (quoted ? 1 : 0); r[k] != 0 && !(quoted && r[k] == '"' && r[k + 1] == 0); k++) {
      if(r[k] == '\\' && r[k + 1] != 0) {
        k++;
      }
      r[n++] = r[k];
    }
    r[n] = 0;
    if(strcmp(row, r) != 0) {
      printf("\nThe TSV row of X should be %s but it is %s!\n", r, row);
      abortTest();
    }
    free(text);
    free(row);
  }

  //Checking the text the X line shows for a long integer (DLX), the text a long integer appends to a string in X (DLA), or the last cell the matrix
  //editor draws for the matrix in X (MEC), compacted: sign, digits and radix, E for the product sign, the exponent's superscript digits and minus
  else if(strcmp(l, "DLX") == 0 || strcmp(l, "DLA") == 0 || strcmp(l, "MEC") == 0) {
    char *shown = malloc(TMP_STR_LENGTH);
    char compact[1000];
    shown[0] = 0;
    if(strcmp(l, "DLX") == 0 && getRegisterDataType(REGISTER_X) == dtLongInteger) {
      uint8_t savedTemporaryInformation = temporaryInformation;
      temporaryInformation = TI_NO_INFO;  // a pending TI, such as TI_VERSION after the reset, replaces the X line
      tmpString[0] = 0;
      refreshRegisterLine(REGISTER_X);
      temporaryInformation = savedTemporaryInformation;
      strcpy(shown, tmpString);
    }
    else if(strcmp(l, "DLA") == 0 && getRegisterDataType(REGISTER_X) == dtString) {
      strcpy(shown, REGISTER_STRING_DATA(REGISTER_X));
    }
    else if(strcmp(l, "MEC") == 0 && getRegisterDataType(REGISTER_X) == dtReal34Matrix) {
      fnEditMatrix(REGISTER_X);
      if(calcMode == CM_MIM) {
        showMatrixEditor();
        tmpString[0] = 0;
        showRealMatrix(&openMatrixMIMPointer.realMatrix, 0, !regXp, NULL);  // the call showMatrixEditor draws the cells with; tmpString keeps the last cell
        strcpy(shown, tmpString);
        mimEnter(true);
        mimFinalize();
        calcModeNormal();
        popSoftmenu();
      }
    }
    if(shown[0] == 0) {
      printf("\nRegister X gives no text for %s: a long integer for DLX, a string for DLA, a real matrix in the editor for MEC!\n", l);
      abortTest();
    }
    else {
      compactNumberText(shown, compact);
      if(strcmp(l, "MEC") == 0) {  // a cell is checked by value and digits, as RXT has it: 3.15E0 is 3.15, 300.E-6 is 0.000300
        real34_t cell;
        stringToReal34(compact, &cell);
        real34ToString(&cell, compact);
      }
      if(r[0] == '"') {
        xcopy(r, r + 1, strlen(r));
        if(r[0] != 0 && r[strlen(r) - 1] == '"') {
          r[strlen(r) - 1] = 0;
        }
      }
      if(strcmp(compact, r) != 0) {
        printf("\nThe %s text should be %s but it is %s!\n", l, r, compact);
        abortTest();
      }
    }
    free(shown);
  }

  //Checking the text the X line shows for a real, angles included, or a time, compacted: ASCII kept, spaces dropped, degree D, minute M, second S, other glyphs dropped
  //DSX300 checks a D.MS angle on a line where a label leaves 300 pixels
  else if(strncmp(l, "DSX", 3) == 0) {
    const int16_t lineWidth = (l[3] == 0 ? SCREEN_WIDTH : atoi(l + 3));
    char shown[1000], compact[1000];
    int32_t n = 0;
    shown[0] = 0;
    if(getRegisterDataType(REGISTER_X) == dtReal34) {
      if(getRegisterAngularMode(REGISTER_X) == amDMS) {
        const font_t *font = dmsToScreenLine(REGISTER_X, shown, lineWidth);
        if(stringWidth(shown, font, true, true) > lineWidth) {   // wider than the line: no text matches
          shown[0] = 0;
        }
      }
      else {
        real34ToDisplayString(REGISTER_REAL34_DATA(REGISTER_X), getRegisterAngularMode(REGISTER_X), shown, &numericFont, SCREEN_WIDTH, NUMBER_OF_DISPLAY_DIGITS, LIMITEXP, FRONTSPACE, FULLIRFRAC);
      }
    }
    else if(getRegisterDataType(REGISTER_X) == dtTime) {
      timeToDisplayString(REGISTER_X, shown, false);
    }
    else {
      printf("\nRegister X should be a real or a time for DSX but it is not!\n");
      abortTest();
    }
    for(int32_t k = 0; shown[k] != 0; k++) {
      if(shown[k] & 0x80) {
        if(shown[k] == STD_DEGREE[0] && shown[k + 1] == STD_DEGREE[1]) {
          compact[n++] = 'D';
        }
        else if(shown[k] == STD_RIGHT_SINGLE_QUOTE[0] && shown[k + 1] == STD_RIGHT_SINGLE_QUOTE[1]) {
          compact[n++] = 'M';
        }
        else if(shown[k] == STD_RIGHT_DOUBLE_QUOTE[0] && shown[k + 1] == STD_RIGHT_DOUBLE_QUOTE[1]) {
          compact[n++] = 'S';
        }
        k++;
      }
      else if(shown[k] != ' ') {
        compact[n++] = shown[k];
      }
    }
    compact[n] = 0;
    if(r[0] == '"') {
      xcopy(r, r + 1, strlen(r));
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }
    }
    if(strcmp(compact, r) != 0) {
      printf("\nThe X line should show %s but it shows %s!\n", r, compact);
      abortTest();
    }
  }

  //Checking the real a stack line shows: DVX, DVY, DVZ or DVT renders that line with displayValueX captured, as ROUND does for X, and checks the text of the real
  else if(l[0] == 'D' && l[1] == 'V' && l[2] != 0 && l[3] == 0 && strchr("XYZT", l[2]) != NULL) {
    const char *lines = "XYZT";
    calcRegister_t shown = REGISTER_X + (calcRegister_t)(strchr(lines, l[2]) - lines);
    char text[64];
    real34_t value;
    if(getRegisterDataType(shown) != dtReal34) {
      printf("\nRegister %c should be a real34 for %s but it is not!\n", l[2], l);
      abortTest();
    }
    else {
      uint8_t savedTemporaryInformation = temporaryInformation;
      temporaryInformation = TI_NO_INFO;  // a pending TI, such as TI_VERSION after the reset, replaces the X line
      updateDisplayValueX = true;
      displayValueX[0] = 0;
      refreshRegisterLine(shown);
      updateDisplayValueX = false;
      temporaryInformation = savedTemporaryInformation;
      stringToReal34(displayValueX, &value);
      real34ToString(&value, text);
      if(strcmp(text, r) != 0) {
        printf("\nThe %c line should show %s but it shows %s (display value %s)!\n", l[2], r, text, displayValueX);
        abortTest();
      }
    }
  }

  //Checking error code
  else if(strcmp(l, "EC") == 0) {
    if(   (r[0] >= '0' && r[0] <= '9' && r[1] == 0)
       || (r[0] >= '0' && r[0] <= '9' && r[1] >= '0' && r[1] <= '9' && r[2] == 0)
       || (r[0] >= '0' && r[0] <= '9' && r[1] >= '0' && r[1] <= '9' && r[2] >= '0' && r[2] <= '9' && r[3] == 0)) {
      uint16_t ec = atoi(r);

      if(ec < NUMBER_OF_ERROR_CODES) {
        if(lastErrorCode != ec) {
          printf("\nLast error code should be %u (%s) but it is %u (%s)!\n", ec, errorMessageOf(ec), lastErrorCode, errorMessageOf(lastErrorCode));
          abortTest();
        }
      }
      else {
        printf("\nMalformed error code checking. The rvalue must be a number from 0 to %u.\n", NUMBER_OF_ERROR_CODES - 1);
        abortTest();
      }
    }
    else {
      printf("\nMalformed error code checking. The rvalue must be a number from 0 to %u.\n", NUMBER_OF_ERROR_CODES - 1);
      abortTest();
    }
  }


  //Setting a variable
  else if(l[0] == 'V') {

    //Variable V256-V3000
    if(   (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] >= '0' && l[3] <= '9' && l[4] == 0)
       || (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] >= '0' && l[3] <= '9' && l[4] >= '0' && l[4] <= '9' && l[5] == 0)) {
      regist = atoi(l + 1);
      if(regist < 256 || regist > 3000) {
        printf("\nMalformed variable setting. The number after V shall be from 256 to 3000.\n");
        abortTest();
      }
    }

    else {
      printf("\nMalformed variable setting. After V there should be a number from 256 to 3000.\n");
      abortTest();
    }
    goto var2;
  }


  //Checking a register
  else if(l[0] == 'R') {

    //Lettered register
    if(l[1] >= 'A' && l[2] == 0) {
      const char *p = strchr(regNames, l[1]);
      if(p != NULL) {
        letter = l[1];
        regist = REGISTER_X + (p - regNames);
      }
      else {
        printf("\nMalformed lettered register setting. The letter after R is not a lettered register (%s).\n", regNames);
        abortTest();
      }
    }

    //Numbered register
    else if(   (l[1] >= '0' && l[1] <= '9' && l[2] == 0)
            || (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] == 0)
            || (l[1] >= '0' && l[1] <= '9' && l[2] >= '0' && l[2] <= '9' && l[3] >= '0' && l[3] <= '9' && l[4] == 0)) {
      regist = atoi(l + 1);
      if(regist > LAST_SPARE_REGISTER || regist < 0) {
        printf("\nMalformed numbered register checking. The number after R shall be a number from 0 to 111.\n");
        abortTest();
      }
      letter = 0;
    }

    else {
      printf("\nMalformed register checking. After R there shall be a number from 0 to %d or a lettered register.\n", LAST_GLOBAL_REGISTER);
      abortTest();
    }
var2:
    // find the : separating the data type and the value
    i = 0;
    while(r[i] != ':' && r[i] != 0) {
      i++;
    }
    if(r[i] == 0) {
      printf("\nMalformed register value. Missing colon between data type and value.\n");
      abortTest();
    }

    // separating the data type and the value
    r[i] = 0;
    strcpy(l, r);
    xcopy(r, r + i + 1, strlen(r + i + 1) + 1);

    if(strcmp(l, "LONI") == 0) {
      longInteger_t expectedLongInteger, registerLongInteger;

      // remove beginning and ending " and removing leading spaces
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      r[strlen(r) - 1] = 0;

      longIntegerInit(expectedLongInteger);
      stringToLongInteger(r, 10, expectedLongInteger);
      checkRegisterType(regist, letter, dtLongInteger, longIntegerSignTag(expectedLongInteger));
      convertLongIntegerRegisterToLongInteger(regist, registerLongInteger);
      if(longIntegerCompare(expectedLongInteger, registerLongInteger) != 0) {
        wrongRegisterValue(regist, letter, r);
      }

      longIntegerFree(expectedLongInteger);
      longIntegerFree(registerLongInteger);
    }
    else if(strcmp(l, "REAL") == 0) {
      // find the : separating the real value from the angular mode
      i = 0;
      while(r[i] != ':' && r[i] != 0) {
        i++;
      }
      if(r[i] == 0) {
        strcat(r, ":NONE");
      }

      // separate real value and angular mode; for a tagged value the closing
      // quote of the register string ends up on the mode, strip it there
      r[i] = 0;
      strcpy(angMod, r + i + 1);
      if(angMod[0] != 0 && angMod[strlen(angMod) - 1] == '"') {
        angMod[strlen(angMod) - 1] = 0;
      }

           if(strcmp(angMod, "DEG"   ) == 0) am = amDegree;
      else if(strcmp(angMod, "DMS"   ) == 0) am = amDMS;
      else if(strcmp(angMod, "RAD"   ) == 0) am = amRadian;
      else if(strcmp(angMod, "MULTPI") == 0) am = amMultPi;
      else if(strcmp(angMod, "GRAD"  ) == 0) am = amGrad;
      else if(strcmp(angMod, "NONE"  ) == 0) am = amNone;
      #if defined(OPTION_UNIT_ALGEBRA)
      else if(strncmp(angMod, "U{", 2) == 0) {                   // Real:"0.9144:U{m/s^2}" is a unit value
        am = amNone;
      }
      #endif // OPTION_UNIT_ALGEBRA
      else {
        printf("\nMalformed register real%d angular mode. Unknown angular mode after real value.\n", strcmp(l, "RE16") == 0 ? 16 : 34);
        abortTest();
      }


      // remove beginning and ending " and removing leading spaces; a tagged
      // value has already lost its closing quote to the mode split above
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }

      // replace , with .
      for(i=0; i<(int)strlen(r); i++) {
        if(r[i] == ',') {
          r[i] = '.';
        }
      }

      #if defined(OPTION_UNIT_ALGEBRA)
      if(strncmp(angMod, "U{", 2) == 0) {
        unitBlob_t expectedBlob;
        char *closing = strchr(angMod, '}');
        if(closing == NULL || (*closing = 0, !unitParseAscii(angMod + 2, &expectedBlob))) {
          printf("\nMalformed expected unit expression.\n");
          abortTest();
        }
        else {
          checkRegisterType(regist, letter, dtUnitReal34, amNone);
          if(getRegisterDataType(regist) == dtUnitReal34 && !unitBlobsEqual(REGISTER_UNIT_BLOB(regist), &expectedBlob)) {
            char haveUnit[128], wantUnit[128];
            unitToAsciiString(REGISTER_UNIT_BLOB(regist), haveUnit);
            unitToAsciiString(&expectedBlob, wantUnit);
            printf("\nThe unit expression should be U{%s} but it is U{%s}!\n", wantUnit, haveUnit);
            abortTest();
          }
          stringToReal34(r, &expectedReal34);
          if(!real34AreEqual(REGISTER_REAL34_DATA(regist), &expectedReal34)) {
            expectedAndShouldBeValue(regist, letter, r, registerExpectedAndValue);
            if(relativeErrorReal34(&expectedReal34, REGISTER_REAL34_DATA(regist), "real", regist, letter) == RE_INACCURATE) {
              wrongRegisterValue(regist, letter, r);
            }
          }
        }
      }
      else {
      #endif // OPTION_UNIT_ALGEBRA

      checkRegisterType(regist, letter, dtReal34, am);
      expectedReferenceToReal34(r, &expectedReal34);
      if(!real34AreEqual(REGISTER_REAL34_DATA(regist), &expectedReal34)) {
        expectedAndShouldBeValue(regist, letter, r, registerExpectedAndValue);
        if(relativeErrorReal34(&expectedReal34, REGISTER_REAL34_DATA(regist), "real", regist, letter) == RE_INACCURATE) {
          wrongRegisterValue(regist, letter, r);
        }
      }

      #if defined(OPTION_UNIT_ALGEBRA)
      }
      #endif // OPTION_UNIT_ALGEBRA
    }
    else if(strcmp(l, "STRI") == 0) {
      checkRegisterType(regist, letter, dtString, amNone);
      getString(r + 1);

      char *expected, *is;
      if(stringByteLength(r + 1) != stringByteLength(REGISTER_STRING_DATA(regist))) {
        char stringUtf8[UTF8_STRING_LENGTH];
        stringToUtf8(REGISTER_STRING_DATA(regist), (uint8_t *)stringUtf8);
        printf("\nThe 2 strings are not of the same size.\nRegister string: %s\n", stringUtf8);
        for(i=0, is=REGISTER_STRING_DATA(regist); i<=stringByteLength(REGISTER_STRING_DATA(regist)); i++, is++) {
          printf("%02x ", (unsigned char)*is);
        }
        stringToUtf8(r+1, (uint8_t *)stringUtf8);
        printf("\nExpected string: %s\n", stringUtf8);
        for(i=1; i<=stringByteLength(r); i++) {
          printf("%02x ", (unsigned char)r[i]);
        }
        printf("\n");
        abortTest();
      }

      for(i=stringByteLength(r + 1), expected=r + 1, is=REGISTER_STRING_DATA(regist); i>0; i--, expected++, is++) {
        //printf("%c %02x   %c %02x\n", *expected, (unsigned char)*expected, *is, (unsigned char)*is);
        if(*expected != *is) {
          printf("\nThe 2 strings are different.\nRegister string: ");
          for(i=0, is=REGISTER_STRING_DATA(regist); i<=stringByteLength(REGISTER_STRING_DATA(regist)); i++, is++) {
            printf("%02x ", (unsigned char)*is);
          }
          printf("\nExpected string: ");
          for(i=1; i<=stringByteLength(r); i++) {
            printf("%02x ", (unsigned char)r[i]);
          }
          printf("\n");
          abortTest();
          break;
        }
      }
    }
    else if(strcmp(l, "SHOI") == 0) {
      // find the # separating the value from the base
      i = 0;
      while(r[i] != '#' && r[i] != 0) {
        i++;
      }
      if(r[i] == 0) {
        printf("\nMalformed register short integer value. Missing # between value and base.\n");
        abortTest();
      }

      // remove beginning and ending " and removing leading spaces
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      r[strlen(r) - 1] = 0;

      // Convert string to upper case
      for(i=0; r[i]!=0; i++) {
        if('a' <= r[i] && r[i] <= 'z') {
          r[i] -= 32;
        }
      }

      strToShortInteger(r, TEMP_REGISTER_1);
      checkRegisterType(regist, letter, dtShortInteger, getRegisterTag(TEMP_REGISTER_1));
      if(*REGISTER_SHORT_INTEGER_DATA(TEMP_REGISTER_1) != *REGISTER_SHORT_INTEGER_DATA(regist)) {
        wrongRegisterValue(regist, letter, r);
      }
    }
    else if(strcmp(l, "CPLX") == 0) {
      bool_t polarLiteral;
      uint32_t expectedTag = parseComplexLiteral(r, real, imag, angMod, &polarLiteral);
      checkRegisterType(regist, letter, dtComplex34, amNone);
      if(polarLiteral && getRegisterTag(regist) != expectedTag) {               // only a polar literal asserts the tag, an untagged one never did
        if(letter == 0) {
          printf("\nRegister %d should be a complex tagged polar %s but its tag is %u!\n", regist, angMod, getRegisterTag(regist));
          printf("R%d = ", regist);
        }
        else {
          printf("\nRegister %c should be a complex tagged polar %s but its tag is %u!\n", letter, angMod, getRegisterTag(regist));
          printf("R%c = ", letter);
        }
        printRegisterToConsole(regist, "", "\n");
        abortTest();
      }

      expectedReferenceToReal34(real, &expectedReal34);
      expectedReferenceToReal34(imag, &expectedImag34);
      if(!real34AreEqual(REGISTER_REAL34_DATA(regist), &expectedReal34)) {
        if(imag[0] == '-') {
          strcat(r, " -ix ");
          strcat(r, imag + 1);
        }
        else {
          strcat(r, " +ix ");
          strcat(r, imag);
        }
        expectedAndShouldBeValue(regist, letter, r, registerExpectedAndValue);
        if(relativeErrorReal34(&expectedReal34, REGISTER_REAL34_DATA(regist), "real", regist, letter) == RE_INACCURATE) {
          wrongRegisterValue(regist, letter, r);
        }
      }
      else if(!real34AreEqual(REGISTER_IMAG34_DATA(regist), &expectedImag34)) {
        if(imag[0] == '-') {
          strcat(r, " -ix ");
          strcat(r, imag + 1);
        }
        else {
          strcat(r, " +ix ");
          strcat(r, imag);
        }
        expectedAndShouldBeValue(regist, letter, r, registerExpectedAndValue);
        if(relativeErrorReal34(&expectedImag34, REGISTER_IMAG34_DATA(regist), "imaginary", regist, letter) == RE_INACCURATE) {
          wrongRegisterValue(regist, letter, r);
        }
      }
    }
    else if(strcmp(l, "TIME") == 0) {
      int32_t k = 0;
      bool_t isHms = false;

      // find the : separating hours and minutes
      i = 0;
      while(r[i] != ':' && r[i] != 0) {
        i++;
      }
      if(r[i] == ':') { // Input by HMS
        isHms = true;
        k = i;
        r[i] = '.';
        do {
          ++k;
          if((r[k] != ':') && (r[k] != '.') && (r[k] != ',')) {
            r[++i] = r[k];
          }
        } while(r[k] != 0);
      }
      am = amNone;

      // remove beginning and ending " and removing leading spaces; a tagged
      // value has already lost its closing quote to the mode split above
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }

      // replace , with .
      for(i=0; i<(int)strlen(r); i++) {
        if(r[i] == ',') {
          r[i] = '.';
        }
      }

      checkRegisterType(regist, letter, dtTime, amNone);
      stringToReal34(r, &expectedReal34);
      if(isHms) {
        hmmssToSeconds(&expectedReal34, &expectedReal34);
      }
      if(!real34AreEqual(REGISTER_REAL34_DATA(regist), &expectedReal34)) {
        expectedAndShouldBeValue(regist, letter, r, registerExpectedAndValue);
        if(relativeErrorReal34(&expectedReal34, REGISTER_REAL34_DATA(regist), "time", regist, letter) == RE_INACCURATE) {
          wrongRegisterValue(regist, letter, r);
        }
      }
    }
    else if(strcmp(l, "DATE") == 0) {
      // remove beginning and ending " and removing leading spaces; a tagged
      // value has already lost its closing quote to the mode split above
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      if(r[0] != 0 && r[strlen(r) - 1] == '"') {
        r[strlen(r) - 1] = 0;
      }

      // replace , with .
      for(i=0; i<(int)strlen(r); i++) {
        if(r[i] == ',') {
          r[i] = '.';
        }
      }

      checkRegisterType(regist, letter, dtDate, amNone);
      reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
      stringToReal34(r, REGISTER_REAL34_DATA(TEMP_REGISTER_1));
      convertReal34RegisterToDateRegister(TEMP_REGISTER_1, TEMP_REGISTER_1, false);  //no !YYsystem needed here
      real34Copy(REGISTER_REAL34_DATA(TEMP_REGISTER_1), &expectedReal34);
      if(!real34AreEqual(REGISTER_REAL34_DATA(regist), &expectedReal34)) {
        expectedAndShouldBeValue(regist, letter, r, registerExpectedAndValue);
        if(relativeErrorReal34(&expectedReal34, REGISTER_REAL34_DATA(regist), "date", regist, letter) == RE_INACCURATE) {
          wrongRegisterValue(regist, letter, r);
        }
      }
    }
    else if(strcmp(l, "REMA") == 0) {
      // remove beginning and ending " and removing leading spaces
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      r[strlen(r) - 1] = 0;

      // 'M'
      if(r[0] == 'M') {
        int rows, cols;
        xcopy(r, r + 1, strlen(r));
        while(r[0] == ' ') {
          xcopy(r, r + 1, strlen(r));
        }
        // rows
        i = 0;
        while(r[i] != ',' && r[i] != 0) {
          i++;
        }
        if(r[i] == ',') {
          r[i] = 0;
          rows = atoi(r);
          xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
          while(r[0] == ' ') {
            xcopy(r, r + 1, strlen(r));
          }
          // cols
          i = 0;
          while(r[i] != '[' && r[i] != 0) {
            i++;
          }
          if(r[i] == '[') {
            real34_t *x1 = NULL;
            bool_t isCheckingEigenvectors;
            r[i] = 0;
            cols = atoi(r);
            isCheckingEigenvectors = (funcType == FUNC_TO_TEST) && (funcToTest == fnEigenvectors) && (regist == REGISTER_X) && (rows == cols);
            xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
            if(isCheckingEigenvectors) {
              x1 = malloc(REAL34_SIZE_IN_BYTES * cols);
              for(int col = 0; col < cols; ++col) {
                real34SetZero(x1 + col);
              }
            }
            while(r[0] == ' ') {
              xcopy(r, r + 1, strlen(r));
            }
            checkRegisterType(regist, letter, dtReal34Matrix, amNone);
            if(getRegisterDataType(regist) != dtReal34Matrix) {
              // nothing to do
            }
            else if((REGISTER_MATRIX_HEADER(regist)->matrixRows != rows) || (REGISTER_MATRIX_HEADER(regist)->matrixColumns != cols)) {
              wrongRegisterMatrixSize(regist, letter, rows, cols);
            }
            else {
              // elements
              for(int element = 0; element < rows * cols; ++element) {
                char valTxt[300];
                i = 0;
                while(r[i] != ',' && r[i] != ']' && r[i] != 0) {
                  i++;
                }
                bool_t lastElement = (r[i] != ',');
                r[i] = 0;
                if(isCheckingEigenvectors && real34IsZero(x1 + element % cols)) {
                  stringToReal34(r, &expectedReal34);
                  if(!real34IsZero(&expectedReal34)) {
                    real34Divide(&expectedReal34, REGISTER_REAL34_MATRIX_ELEMENTS(regist) + element, x1 + element % cols);
                  }
                }
                else if(strcmp(r, "any") != 0 && strcmp(r, "?") != 0) {
                  stringToReal34(r, &expectedReal34);
                  if(isCheckingEigenvectors) {
                    real34Multiply(&expectedReal34, x1 + element % cols, &expectedReal34);
                    real34ToString(&expectedReal34, valTxt);
                  }
                  if(!real34AreEqual(REGISTER_REAL34_MATRIX_ELEMENTS(regist) + element, &expectedReal34)) {
                    expectedAndShouldBeValueForElement(regist, letter, element / cols + 1, element % cols + 1, isCheckingEigenvectors ? valTxt : r, registerExpectedAndValue);
                    if(relativeErrorReal34(&expectedReal34, REGISTER_REAL34_MATRIX_ELEMENTS(regist) + element, "real", regist, letter) == RE_INACCURATE) {
                      wrongElementValue(regist, letter, element / cols + 1, element % cols + 1, isCheckingEigenvectors ? valTxt : r);
                    }
                  }
                }
                if(lastElement) {
                  if(element < (rows * cols - 1)) {
                    printf("\nmalformed register value. Not enough elements\n");
                    abortTest();
                  }
                  break;
                }
                if(element >= (rows * cols - 1)) {
                  printf("\nmalformed register value. Too many elements\n");
                  abortTest();
                  break;
                }
                xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
                while(r[0] == ' ') {
                  xcopy(r, r + 1, strlen(r));
                }
              }
            }
            if(isCheckingEigenvectors) {
              free(x1);
            }
          }
          else {
            printf("\nmalformed register value. Missing left bracket after number of columns\n");
            abortTest();
          }
        }
        else {
          printf("\nmalformed register value. Missing comma between number of rows and of columns\n");
          abortTest();
        }
      }
      else {
        printf("\nmalformed register value. Value does not begin with 'M'\n");
        abortTest();
      }
    }
    else if(strcmp(l, "CXMA") == 0) {
      // remove beginning and ending " and removing leading spaces
      xcopy(r, r + 1, strlen(r));
      while(r[0] == ' ') {
        xcopy(r, r + 1, strlen(r));
      }
      r[strlen(r) - 1] = 0;

      // 'M'
      if(r[0] == 'M') {
        int rows, cols;
        xcopy(r, r + 1, strlen(r));
        while(r[0] == ' ') {
          xcopy(r, r + 1, strlen(r));
        }
        // rows
        i = 0;
        while(r[i] != ',' && r[i] != 0) {
          i++;
        }
        if(r[i] == ',') {
          r[i] = 0;
          rows = atoi(r);
          xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
          while(r[0] == ' ') {
            xcopy(r, r + 1, strlen(r));
          }
          // cols
          i = 0;
          while(r[i] != '[' && r[i] != 0) {
            i++;
          }
          if(r[i] == '[') {
            cplx_t *x1 = NULL;
            bool_t isCheckingEigenvectors;
            bool_t *xf1 = NULL;
            r[i] = 0;
            cols = atoi(r);
            isCheckingEigenvectors = (funcType == FUNC_TO_TEST) && (funcToTest == fnEigenvectors) && (regist == REGISTER_X) && (rows == cols);
            xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
            if(isCheckingEigenvectors) {
              x1 = malloc(sizeof(cplx_t) * cols);
              xf1 = malloc(sizeof(bool_t) * cols);
              for(int col = 0; col < cols; ++col) {
                realSetZero(&x1[col].Real);
                realSetZero(&x1[col].Imag);
                xf1[col] = false;
              }
            }
            while(r[0] == ' ') {
              xcopy(r, r + 1, strlen(r));
            }
            checkRegisterType(regist, letter, dtComplex34Matrix, amNone);
            if(getRegisterDataType(regist) != dtComplex34Matrix) {
              // nothing to do
            }
            else if((REGISTER_MATRIX_HEADER(regist)->matrixRows != rows) || (REGISTER_MATRIX_HEADER(regist)->matrixColumns != cols)) {
              wrongRegisterMatrixSize(regist, letter, rows, cols);
            }
            else {
              // elements
              for(int element = 0; element < rows * cols; ++element) {
                bool_t lastElement = false;
                if(isCheckingEigenvectors && element < cols) {
                  cplx_t x;
                  for(int row = 0; row < rows; ++row) {
                    real34ToReal(VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element + row * cols), &x.Real);
                    real34ToReal(VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element + row * cols), &x.Imag);
                    mulComplexComplex(&x, &x, &x, &ctxtReal39);
                    realAdd(&x.Real, &x1[element % cols].Real, &x1[element % cols].Real, &ctxtReal39);
                    realAdd(&x.Imag, &x1[element % cols].Imag, &x1[element % cols].Imag, &ctxtReal39);
                  }
                  sqrtComplex(&x1[element % cols], &x1[element % cols], &ctxtReal39);
                }
                // real part
                i = 0;
                while(r[i] != 'i' && r[i] != ',' && r[i] != ']' && r[i] != 0) {
                  i++;
                }
                bool_t imagFollows = (r[i] == 'i');
                lastElement = (r[i] != 'i' && r[i] != ',');
                r[i] = 0;
                strcpy(real, r);

                // removing trailing spaces from real part
                while(real[strlen(real) - 1] == ' ') {
                  real[strlen(real) - 1] = 0;
                }

                if((strcmp(real, "any") != 0 && strcmp(real, "?") != 0) || imagFollows) {
                  real_t expectedReal, expectedImag;
                  stringToReal34(real, &expectedReal34);
                  stringToReal(real, &expectedReal, &ctxtReal39);
                  // imaginary part
                  if(imagFollows) {
                    xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
                    while(r[0] == ' ') {
                      xcopy(r, r + 1, strlen(r));
                    }
                    i = 0;
                    while(r[i] != ',' && r[i] != ']' && r[i] != 0) {
                      i++;
                    }
                    lastElement = (r[i] != ',');
                    r[i] = 0;
                    strcpy(imag, r);

                    // removing trailing spaces from imaginary part
                    while(imag[strlen(imag) - 1] == ' ') {
                      imag[strlen(imag) - 1] = 0;
                    }

                    stringToReal34(imag, &expectedImag34);
                    stringToReal(imag, &expectedImag, &ctxtReal39);
                  }
                  else {
                    strcpy(imag, "0");
                    real34SetZero(&expectedImag34);
                    realSetZero(&expectedImag);
                  }

                  if(isCheckingEigenvectors && (!realIsZero(&x1[element % cols].Real) || !realIsZero(&x1[element % cols].Imag))) {
                    real_t tmpe;
                    cplx_t e;

                    real34ToReal(VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element), &e.Real);
                    real34ToReal(VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element), &e.Imag);

                    // check for possible real or pure imaginary
                    C47_WP34S_Atan2(&e.Imag, &e.Real, &tmpe, &ctxtReal39); // arctangent: check for possible pure imaginary
                    realSetPositiveSign(&tmpe);
                    if(WP34S_RelativeError(&tmpe, const39_piOn2, -32, &ctxtReal39)) {
                      realSetZero(&e.Real); // possible pure imaginary
                    }
                    C47_WP34S_Atan2(&e.Real, &e.Imag, &tmpe, &ctxtReal39); // arccotangent: check for possible real
                    realSetPositiveSign(&tmpe);
                    if(WP34S_RelativeError(&tmpe, const39_piOn2, -32, &ctxtReal39)) {
                      realSetZero(&e.Imag); // possible real
                    }

                    realToReal34(&e.Real, VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element));
                    realToReal34(&e.Imag, VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element));

                    realCopy(&expectedReal, &e.Real);
                    realCopy(&expectedImag, &e.Imag);
                    mulComplexComplex(&e, &x1[element % cols], &e, &ctxtReal39);

                    // check for possible real or pure imaginary
                    C47_WP34S_Atan2(&e.Imag, &e.Real, &tmpe, &ctxtReal39); // arctangent: check for possible pure imaginary
                    realSetPositiveSign(&tmpe);
                    if(WP34S_RelativeError(&tmpe, const39_piOn2, -32, &ctxtReal39)) {
                      realSetZero(&e.Real); // possible pure imaginary
                    }
                    C47_WP34S_Atan2(&e.Real, &e.Imag, &tmpe, &ctxtReal39); // arccotangent: check for possible real
                    realSetPositiveSign(&tmpe);
                    if(WP34S_RelativeError(&tmpe, const39_piOn2, -32, &ctxtReal39)) {
                      realSetZero(&e.Imag); // possible real
                    }

                    if(!(xf1[element % cols])) {
                      const real34_t *rr = VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element);
                      const real34_t *ii = VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element);
                      if(!real34IsZero(rr)) {
                        if((real34IsPositive(rr) && realIsNegative(&e.Real)) || (real34IsNegative(rr) && realIsPositive(&e.Real))) {
                          realChangeSign(&x1[element % cols].Real);
                          realChangeSign(&x1[element % cols].Imag);
                          realChangeSign(&e.Real);
                          realChangeSign(&e.Imag);
                        }
                        xf1[element % cols] = true;
                      }
                      else if(!real34IsZero(ii)) {
                        if((real34IsPositive(ii) && realIsNegative(&e.Imag)) || (real34IsNegative(ii) && realIsPositive(&e.Imag))) {
                          realChangeSign(&x1[element % cols].Imag);
                          realChangeSign(&e.Imag);
                        }
                        xf1[element % cols] = true;
                      }
                    }

                    realToReal34(&e.Real, &expectedReal34);
                    realToReal34(&e.Imag, &expectedImag34);
                    realToString(&e.Real, real);
                    realToString(&e.Imag, imag);
                  }

                  if(!real34AreEqual(VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element), &expectedReal34)) {
                    char str[4006]; // large enough for "%s %cix %s" with real[2000] and imag[2000]
                    sprintf(str, "%s %cix %s", real, imag[0] == '-' ? '-' : '+', imag + (imag[0] == '-' ? 1 : 0));
                    expectedAndShouldBeValueForElement(regist, letter, element / cols + 1, element % cols + 1, str, registerExpectedAndValue);
                    if(relativeErrorReal34(&expectedReal34, VARIABLE_REAL34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element), "real", regist, letter) == RE_INACCURATE) {
                      wrongElementValue(regist, letter, element / cols + 1, element % cols + 1, str);
                    }
                  }
                  else if(!real34AreEqual(VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element), &expectedImag34)) {
                    char str[4006]; // large enough for "%s %cix %s" with real[2000] and imag[2000]
                    sprintf(str, "%s %cix %s", real, imag[0] == '-' ? '-' : '+', imag + (imag[0] == '-' ? 1 : 0));
                    expectedAndShouldBeValueForElement(regist, letter, element / cols + 1, element % cols + 1, str, registerExpectedAndValue);
                    if(relativeErrorReal34(&expectedImag34, VARIABLE_IMAG34_DATA(REGISTER_COMPLEX34_MATRIX_ELEMENTS(regist) + element), "imaginary", regist, letter) == RE_INACCURATE) {
                      wrongElementValue(regist, letter, element / cols + 1, element % cols + 1, str);
                    }
                  }
                }

                if(lastElement) {
                  if(element < (rows * cols - 1)) {
                    printf("\nmalformed register value. Not enough elements\n");
                    abortTest();
                  }
                  break;
                }
                if(element >= (rows * cols - 1)) {
                  printf("\nmalformed register value. Too many elements\n");
                  abortTest();
                  break;
                }
                xcopy(r, r + i + 1, strlen(r + i + 1) + 1);
                while(r[0] == ' ') {
                  xcopy(r, r + 1, strlen(r));
                }
              }
            }
            if(isCheckingEigenvectors) {
              free(x1);
              free(xf1);
            }
          }
          else {
            printf("\nmalformed register value. Missing left bracket after number of columns\n");
            abortTest();
          }
        }
        else {
          printf("\nmalformed register value. Missing comma between number of rows and of columns\n");
          abortTest();
        }
      }
      else {
        printf("\nmalformed register value. Value does not begin with 'M'\n");
        abortTest();
      }
    }
    else {
      printf("\nmalformed register value. Unknown data type %s for register %s\n", l, p+1);
      abortTest();
    }
  }

  else {
    printf("\nUnknown checking %s\n", l);
    abortTest();
  }
}



// The options that change how many digits a correct result reaches, rather than whether
// the function exists at all. A lowered floor names the one that causes it, so the build
// decides whether the floor applies and the sim keeps its full-precision gate. Keep this
// list to options that trade accuracy for flash; anything that removes a function belongs
// nowhere near it.
// The options that change how many digits a correct result reaches, rather than whether
// the function exists at all. A lowered floor names the one that causes it, so the build
// decides whether the floor applies and a full-precision build keeps its full gate.
// Keep these to options that trade accuracy for flash; an option that removes a function
// belongs nowhere near this list.
//
// Two lists, not one flag per row: the first validates the name an Out: line gave, so a
// typo is a failed case rather than a silently relaxed one; the second is what this build
// actually compiled.
static const char *const accuracyOptionNames[] = {
  "OPTION_CUBIC_159",
  "OPTION_SQUARE_159",
  "OPTION_EIGEN_159",
  "OPTION_XFN_1000",
  "OPTION_TVM_FORMULAS",
  "OPTION_TVM_NEWTON",
  NULL
};

static const char *const accuracyOptionsCompiledIn[] = {
#if defined(OPTION_CUBIC_159)
  "OPTION_CUBIC_159",
#endif
#if defined(OPTION_SQUARE_159)
  "OPTION_SQUARE_159",
#endif
#if defined(OPTION_EIGEN_159)
  "OPTION_EIGEN_159",
#endif
#if defined(OPTION_XFN_1000)
  "OPTION_XFN_1000",
#endif
#if defined(OPTION_TVM_FORMULAS)
  "OPTION_TVM_FORMULAS",
#endif
#if defined(OPTION_TVM_NEWTON)
  "OPTION_TVM_NEWTON",
#endif
  NULL
};



static bool_t optionIsCompiledIn(const char *name, size_t lg) {
  for(int32_t i=0; accuracyOptionsCompiledIn[i] != NULL; i++) {
    if(strlen(accuracyOptionsCompiledIn[i]) == lg && strncmp(accuracyOptionsCompiledIn[i], name, lg) == 0) {
      return true;
    }
  }
  return false;
}



// An Out: line may carry ACC=<n>, the correct-significant-digit floor for that line, or
// ACC=<n>:<OPTION_NAME>, which lowers the floor to n only in a build that does not
// compile that option in. The floor has to be in force before any comparison runs, so it
// is scanned out of the whole line rather than picked up in token order.
static void outAccuracyFloor(const char *outLine) {
  const char *acc = strstr(outLine, "ACC=");

  requiredSignificantDigits = fileSignificantDigits;
  while(acc != NULL) {
    if(acc == outLine || *(acc - 1) == ' ') { // a token of its own, not the tail of another name
      const char *colon = strchr(acc + 4, ':');
      const char *end   = strchr(acc + 4, ' ');

      if(colon == NULL || (end != NULL && colon > end)) { // ACC=<n>, unconditional
        requiredSignificantDigits = atoi(acc + 4);
        return;
      }

      for(int32_t i=0; accuracyOptionNames[i] != NULL; i++) {
        size_t lg = strlen(accuracyOptionNames[i]);
        if(strncmp(colon + 1, accuracyOptionNames[i], lg) == 0 && (colon[1 + lg] == ' ' || colon[1 + lg] == 0)) {
          if(!optionIsCompiledIn(colon + 1, lg)) {
            requiredSignificantDigits = atoi(acc + 4);
          }
          return;
        }
      }

      printf("\nACC= names %s, which is not one of the options in accuracyOptionNames[]\n", colon + 1);
      abortTest();
      return;
    }
    acc = strstr(acc + 4, "ACC=");
  }
}



void outParameters(char *token) {
  char parameter[2000];
  int32_t lg;

  strReplace(token, "inf", "9e9999");

  while(*token == ' ') {
    token++;
  }
  while(*token != 0) {
    int32_t index = 0;
    while(*token != ' ' && *token != 0) {
      if(*token == '"') { // Inside a string
        lg = endOfString(token) - token;
        if(index + lg >= (int)sizeof(parameter)) {
          printf("\nParameter token is too long for the %d-byte parser buffer.\n", (int)sizeof(parameter));
          abortTest();
          return;
        }
        strncpy(parameter + index, token, lg--);
        index += lg;
        token += lg;
      }
      if(index >= (int)sizeof(parameter) - 1) {
        printf("\nParameter token is too long for the %d-byte parser buffer.\n", (int)sizeof(parameter));
        abortTest();
        return;
      }
      parameter[index++] = *(token++);
    }
    parameter[index] = 0;

    //printf("  Check %s\n", parameter);
    if(strncmp(parameter, "ACC=", 4) != 0) { // consumed by outAccuracyFloor() before any comparison ran
      checkExpectedOutParameter(parameter);
    }

    while(*token == ' ') {
      token++;
    }
  }
}



static void checkGmpMemFreed(void) {
  if(gmpMemInBytes != 0) {
    char tmpMsg[1000];
    sprintf(tmpMsg, "\ngmpMemInBytes should be 0 but it is %" PRIu64 "! Check to ensure allocated long integers have been freed.", (uint64_t)gmpMemInBytes);
    errorf(tmpMsg);
    fflush(stderr);
    exit(-1);
  }
}



void callFunction(void) {
  lastErrorCode = 0;

  switch(funcType) {
    case FUNC_TO_TEST:
      if((indexOfItems[functionIndex].status & US_STATUS) == US_ENABLED) {
        saveForUndo();
      }
      else if((indexOfItems[functionIndex].status & US_STATUS) == US_CANCEL) {
        thereIsSomethingToUndo = false;
      }

      funcToTest(functionParameter);
      checkGmpMemFreed();
      break;

    case FUNC_ITEM:
      // Real dispatch chain: reallyRunFunction does undo and stack lift itself, so the mimicry below is skipped
      reallyRunFunction(functionIndex, indexOfItems[functionIndex].param);
      checkGmpMemFreed();
      break;

    default: ;
  }

  if(funcType != FUNC_ITEM && lastErrorCode == 0) {
    if(functionIndex < LAST_ITEM) {
      if((indexOfItems[functionIndex].status & SLS_STATUS) == SLS_DISABLED) {
        clearSystemFlag(FLAG_ASLIFT);
      }
      else if((indexOfItems[functionIndex].status & SLS_STATUS) == SLS_ENABLED) {
        setSystemFlag(FLAG_ASLIFT);
      }
    }
  }
}



// Count a rejection that no Out: line consumed, before the next setup line overwrites it or the file ends; both flags clear here, so the next block starts clean.
static void countUnreportedSetupFailure(void) {
  if(caseSetupFailed && !caseSetupReported) {
    numTestsTotal++;
    successfulTests++;
    noFailForNow = true;
    abortTest();
  }
  caseSetupFailed   = false;
  caseSetupReported = false;
}



void functionToCall(char *functionName) {
  int32_t function;

  countUnreportedSetupFailure();
  functionParameter = NOPARAM;
  // Default to NOP so a failed Func: does not rerun the previous block's function.
  functionIndex = ITM_NOP;
  funcToTest    = fnNop;
  funcType      = FUNC_TO_TEST;

  char *openParenthesis = strchr(functionName, '(');
  char *closeParenthesis = strchr(functionName, ')');
  if((openParenthesis && !closeParenthesis) || (!openParenthesis && closeParenthesis)) {
    printf("\nParameter parenthesis do not match!\n");
    caseSetupFailed = true;
    return;
  }
  else if(openParenthesis && closeParenthesis) {
    *closeParenthesis = 0;
    *(openParenthesis++) = 0;
    functionParameter = atoi(openParenthesis);
  }

  function = 0;
  while(funcTestNoParam[function].name[0] != 0 && strcmp(funcTestNoParam[function].name, functionName) != 0) {
    function++;
  }

  if(funcTestNoParam[function].name[0] != 0) {
    funcToTest = funcTestNoParam[function].func;
    funcType = FUNC_TO_TEST;

    if(funcToTest == runPgm) {
      functionIndex = ITM_XEQ;
    }
    else if(funcTestNoParam[function].coverageDriver) {
      functionIndex = ITM_NOP; // testSuite-local coverage drivers, not catalog items
    }
    else {
      for(functionIndex=1; functionIndex<=LAST_ITEM; functionIndex++) {
        if(indexOfItems[functionIndex].func == funcToTest) {
          break;
        }
      }
    }

    if(functionIndex >= LAST_ITEM) {
      printf("\nThe function %s must be somewhere in the indexOfItems array!\n", functionName);
      caseSetupFailed = true;
      return;
    }

    //printf("%s=%d\n", functionName, functionIndex);
    caseSetupFailed = false;
    return;
  }

  printf("\nCannot find the function to test: check spelling of the function name and remember the name is case sensitive\n");
  caseSetupFailed = true;
}



// ITM_ name table for the Item: directive, lazily parsed from items.h in the source tree so it cannot go stale
typedef struct {
  char    name[64];
  int32_t number;
} itemName_t;

static itemName_t *itemNameTable = NULL;
static int32_t     itemNameCount = 0;

static void loadItemNameTable(void) {
  char  itemsHPath[2100], buffer[1000];
  FILE *itemsH;

  snprintf(itemsHPath, sizeof(itemsHPath), "%s/../../c47/items.h", filePath);
  itemsH = fopen(itemsHPath, "rb");
  if(itemsH == NULL) {
    printf("Cannot open file %s to resolve ITM_ names!\n", itemsHPath);
    exit(-1);
  }

  while(fgets(buffer, sizeof(buffer), itemsH) != NULL) {
    itemName_t entry;
    memcpy(entry.name, "ITM_", 4);
    if(sscanf(buffer, " #define ITM_%59s %d", entry.name + 4, &entry.number) == 2) {
      if((itemNameCount % 500) == 0) {
        itemNameTable = realloc(itemNameTable, (itemNameCount + 500) * sizeof(itemName_t));
        if(itemNameTable == NULL) {
          printf("Out of memory building the ITM_ name table!\n");
          exit(-1);
        }
      }
      itemNameTable[itemNameCount++] = entry;
    }
  }

  fclose(itemsH);
}



static int32_t lookupItemName(const char *name) {
  if(itemNameTable == NULL) {
    loadItemNameTable();
  }

  for(int32_t i=0; i<itemNameCount; i++) {
    if(strcmp(itemNameTable[i].name, name) == 0) {
      return itemNameTable[i].number;
    }
  }

  return -1;
}



void itemToCall(char *itemSpec) {
  int32_t itemNr;

  countUnreportedSetupFailure();
  // Default to a NOP so a following Out: after a failed Item: does not rerun the previous function
  functionIndex = ITM_NOP;
  funcToTest    = fnNop;
  funcType      = FUNC_TO_TEST;

  if(strncmp(itemSpec, "ITM_", 4) == 0) {
    itemNr = lookupItemName(itemSpec);
    if(itemNr < 0) {
      printf("\nCannot find %s in items.h: check spelling of the item name and remember the name is case sensitive\n", itemSpec);
      caseSetupFailed = true;
      return;
    }
  }
  else if('0' <= itemSpec[0] && itemSpec[0] <= '9') {
    char *end;
    itemNr = (int32_t)strtol(itemSpec, &end, 10);
    if(*end != 0) {
      printf("\nItem number has trailing characters: %s\n", itemSpec);
      caseSetupFailed = true;
      return;
    }
  }
  else {
    printf("\nItem must be an ITM_ name or an item number: %s\n", itemSpec);
    caseSetupFailed = true;
    return;
  }

  if(itemNr <= 0 || itemNr >= LAST_ITEM) {
    printf("\nItem number %d is out of range (1..%d)\n", itemNr, LAST_ITEM - 1);
    caseSetupFailed = true;
    return;
  }

  if(indexOfItems[itemNr].func == itemToBeCoded) {
    printf("\nItem %d (%s) is not an implemented function\n", itemNr, itemSpec);
    caseSetupFailed = true;
    return;
  }

  // A TAM item's param is a TM_* marker, not a value; passed through it reaches the function as a register index and reads out of range. Reject as the DSL does.
  if(TM_VALUE <= indexOfItems[itemNr].param && indexOfItems[itemNr].param <= TM_CMP) {
    printf("\nItem %d (%s) takes a TAM parameter, which Item: cannot supply: drive it with Func: and In: FARG=n\n", itemNr, itemSpec);
    caseSetupFailed = true;
    return;
  }

  functionIndex   = itemNr;
  funcType        = FUNC_ITEM;
  caseSetupFailed = false;
}



void abortTest(void) {
  if(noFailForNow) {
    noFailForNow = false;
    failedTests++;
    successfulTests--;
  }
  printf("\n%s\n", lastInParameters);
  printf("%s\n", line);
  printf("in file %s line %d\n-------------------------------------------------------------------------------------------------------------------------------------\n", fileName, lineNumber);
  //exit(-1);
}



void standardizeLine(void) {
  char *location;

  // trim comments
  location = strstr(line, ";");
  if(location != NULL) {
    *location = 0;
  }

  // trim ending LF
  location = strstr(line, "\n");
  if(location != NULL) {
    *location = 0;
  }

  // trim ending CR
  location = strstr(line, "\r");
  if(location != NULL) {
    *location = 0;
  }

  // trim ending LF
  location = strstr(line, "\n");
  if(location != NULL) {
    *location = 0;
  }

  // Change tabs in spaces
  for(int i=strlen(line)-1; i>0; i--) {
    if(line[i] == '\t') {
      line[i] = ' ';
    }
  }

  // Trim ending spaces
  for(int i=strlen(line)-1; i>0; i--) {
    if(line[i] == ' ') {
      line[i] = 0;
    }
    else {
      break;
    }
  }

  // Trim beginning spaces
  while(line[0] == ' ') {
    xcopy(line, line + 1, strlen(line));
  }

  // 2 spaces ==> 1 space
  for(uint32_t i=0; i<strlen(line); i++) {
    if(line[i] == '"') {
      i = endOfString(line + i) - line;
    }
    if(line[i] == ' ' && line[i + 1] == ' ') {
      xcopy(line + i, line + i + 1, strlen(line + i) - 1);
      line[strlen(line) - 1] = 0;
      i--;
    }
  }
}


static bool_t timerOperation = false;
static bool_t timedFunction = false;
static time_t startTime = 0;  // module-level static variable
void startTimer(void) {
  startTime = time(NULL);
}

void stopTimerAndPrint(void) {
  if(startTime == 0) {
    printf("Timer was not started.\n");
    return;
  }
  time_t endTime = time(NULL);
  double elapsed = difftime(endTime, startTime);
  if(elapsed > 1) {
    printf("\n -- Processing time > 1 second: %d s\n", (int)elapsed);
  }
}



void processLine(void) {
  // convert to upper case
  int32_t lg = strlen(line);
  for(int i=0; i<lg; i++) {
    if(line[i] == '"') {
      i = endOfString(line + i) - line;
    }

    if('a' <= line[i] && line[i] <= 'z') {
      line[i] -= 32;
    }
    if(i >= 5 && (strncmp(line, "FUNC: ", 6) == 0 || strncmp(line, "DESC: ", 6) == 0 || strncmp(line, "ITEM: ", 6) == 0)) {
      break;
    }
    if(i >= 12 && (strncmp(line, "DESC_PREFIX: ", 13) == 0 || strncmp(line, "DESC_SUFFIX: ", 13) == 0)) {
      break;
    }
  }


  if(strncmp(line, "TIMER: ", 7) == 0) {
    printf("%s", line);
    timedFunction = true;
  }

  else if(strncmp(line, "TIMERON:", 8) == 0) {
    timerOperation = true;
  }

  else if(strncmp(line, "TIMEROFF:", 9) == 0) {
    timerOperation = false;
  }

  else if(strncmp(line, "IN: ", 4) == 0) {
    //printf("%s\n", line);
    strcpy(lastInParameters, line);
    printedLength = 0;
    printedBytes[0] = 0;
    inParameters(line + 4);
  }

  else if(strncmp(line, "DESC: ", 6) == 0) {
    //printf("%s\n", line);
    strcpy(testCaseName, line + 6);
  }

  else if(strncmp(line, "DESC_PREFIX: ", 13) == 0) {
    //printf("%s\n", line);
    strcpy(testCasePrefix, line + 13);
  }

  else if(strncmp(line, "DESC_SUFFIX: ", 13) == 0) {
    //printf("%s\n", line);
    strcpy(testCaseSuffix, line + 13);
  }

  else if(strncmp(line, "ACC: ", 5) == 0 || strncmp(line, "Acc: ", 5) == 0) {
    // The floor for every case that follows in this file, until the next Acc: line.
    fileSignificantDigits = atoi(line + 5);
  }

  else if(strncmp(line, "FUNC: ", 6) == 0) {
    //printf("%s\n", line);
    functionToCall(line + 6);
  }

  else if(strncmp(line, "ITEM: ", 6) == 0) {
    //printf("%s\n", line);
    itemToCall(line + 6);
  }

  else if(strncmp(line, "OUT: ", 5) == 0) {
    //printf("%s\n", line);
    if(timedFunction && timerOperation) {
      startTimer();
    }
    callFunction();
    if(timedFunction && timerOperation) {
      timedFunction = true;
      stopTimerAndPrint();
    }

    if((numTestsFile++ % 10) == 0 && !timedFunction &&!timerOperation) {
      printf(".");
    }

    numTestsTotal++;
    successfulTests++;
    noFailForNow = true;
    outAccuracyFloor(line + 5);
    if(caseSetupFailed) {
      // The setup line failed, so fnNop ran and the case fails here. The flag latches across this block's Out: lines, and the next setup line or the file end clears it.
      abortTest();
      caseSetupReported = true;
    }
    else {
      outParameters(line + 5);
    }
    if(gmpMemReported) {
      abortTest();
      gmpMemReported = false;
    }
  }

  else if(line[0] != 0) {
    printf("\nLine cannot be processed\n%s\n", line);
    abortTest();
  }
}



void processOneFile(void) {
  FILE *testSuite;

  numTestsFile = 0;

  strcpy(fileName, line);
  strcat(fileName, ".txt");
  sprintf(filePathName, "%s/%s", filePath, fileName);

  printf("Performing tests from file %s ", filePathName);
  fflush(stdout);

  testSuite = fopen(filePathName, "rb");
  if(testSuite == NULL) {
    printf("Cannot open file %s!\n", fileName);
    exit(-1);
  }

  fileSignificantDigits     = DEFAULT_CORRECT_SIGNIFICANT_DIGITS;
  requiredSignificantDigits = DEFAULT_CORRECT_SIGNIFICANT_DIGITS;

  // Default function to call
  functionIndex = ITM_NOP;
  funcToTest = fnNop;
  funcType = FUNC_TO_TEST;

  ignoreReturnedValue(fgets(line, 9999, testSuite));
  lineNumber = 1;
  while(!feof(testSuite)) {
    standardizeLine();
    while(strlen(line) >= 4 && strncmp(line + strlen(line) - 4, " ...", 4) == 0) {
      line[strlen(line) - 3] = 0;
      if(!feof(testSuite)) {
        ignoreReturnedValue(fgets(line + strlen(line), 9999, testSuite));
        lineNumber++;
        standardizeLine();
      }
    }
    processLine();
    ignoreReturnedValue(fgets(line, 9999, testSuite));
    lineNumber++;
  }

  countUnreportedSetupFailure();

  fclose(testSuite);

  timedFunction = false;
  timerOperation = false;
  //printf(" %d passed successfully\n", numTestsFile);
  printf("\n");
}



void checkOneCatalogSorting(const int16_t *catalog, int16_t catalogId, const char *catalogName) {
  int32_t i, nbElements;

  for(nbElements=0, i=0; softmenu[i].menuItem; i++) {
    if(softmenu[i].menuItem == -catalogId) {
      nbElements = softmenu[i].numItems;
      break;
    }
  }
  if(nbElements == 0) {
    printf("MNU_%s (-%d) not found in structure softmenu!\n", catalogName, catalogId);
    //exit(1);
  }

  printf("Checking sort order of catalog %s (%d elements)\n", catalogName, nbElements);

  for(i=1; i<nbElements; i++) {
    int32_t cmp;
    if((cmp = compareString(indexOfItems[abs(catalog[i - 1])].itemCatalogName, indexOfItems[abs(catalog[i])].itemCatalogName, CMP_EXTENSIVE)) >= 0) {
      printf("In catalog %s, element %d (item %d) should be after element %d (item %d). cmp = %d\n",
                         catalogName, i - 1,  catalog[i - 1],             i,       catalog[i], cmp);
      //exit(1);
    }
  }
}



void checkCatalogsSorting(void) {
  //compareString(indexOfItems[1048].itemCatalogName, indexOfItems[1049].itemCatalogName, CMP_EXTENSIVE);
  checkOneCatalogSorting(menu_FCNS,       MNU_FCNS,      "FCNS");
  checkOneCatalogSorting(menu_CONST,      MNU_CONST,     "CONST");
  checkOneCatalogSorting(menu_SYSFL,      MNU_SYSFL,     "SYS.FL");
  checkOneCatalogSorting(menu_alpha_INTL, MNU_ALPHAINTL, "alphaINTL");
  checkOneCatalogSorting(menu_alpha_intl, MNU_ALPHAintl, "alphaIntl");
}



/**
 * True when the list entry is run: every entry when none is named on the command line, otherwise only a named one, which is counted in numSelectedEntriesFound.
 */
static bool_t isSelectedEntry(const char *entry) {
  if(numSelectedEntries == 0) {
    return true;
  }
  for(int32_t i = 0; i < numSelectedEntries; i++) {
    if(strcmp(entry, selectedEntries[i]) == 0) {
      numSelectedEntriesFound++;
      return true;
    }
  }
  return false;
}



int processTests(const char *listPath) {
  FILE *fileList;
  char *listPathDup = strdup(listPath);
  filePath = dirname(listPathDup);

  checkCatalogsSorting();

  numTestsTotal   = 0;
  successfulTests = 0;
  failedTests     = 0;

  fileList = fopen(listPath, "rb");
  if(fileList == NULL) {
    printf("Cannot open file testSuiteList.txt!\n");
    exit(-1);
  }

  fgets(line, 9999, fileList);
  while(!feof(fileList)) {
    standardizeLine();
    if(line[0] != 0 && isSelectedEntry(line)) {
      // Every file starts from the same state, whether the list runs in one process or one process per file
      fnReset(CONFIRMED);
      setSystemFlag(FLAG_DENANY);                          //JM Default
      setSystemFlag(FLAG_DENFIX);                          //JM default
      denMax = 9999;                                       //JM default
      processOneFile();
    }
    ignoreReturnedValue(fgets(line, 9999, fileList));
  }

  fclose(fileList);

  if(numSelectedEntriesFound != numSelectedEntries) {
    printf("\n%d of the %d entries named on the command line are not in %s!\n", numSelectedEntries - numSelectedEntriesFound, numSelectedEntries, listPath);
  }

  printf("\n************************************\n");
  printf("* NUMBER OF TESTS %6d           *\n", numTestsTotal);
  printf("* %6d TEST%c PASSED SUCCESSFULLY *\n", successfulTests, successfulTests == 1 ? ' ' : 'S');
  printf("* %6d TEST%c FAILED              *\n", failedTests, failedTests == 1 ? ' ' : 'S');
  printf("************************************\n");

  free(listPathDup);

  return failedTests > 0 || gmpMemInBytes != 0 || numSelectedEntriesFound != numSelectedEntries;
}

int main(int argc, char* argv[]) {
  int exitCode;

  int listArg = 1;

  if(argc >= 2 && strcmp(argv[1], "--report-accuracy") == 0) {
    // Print the correct significant digits every real comparison reached, then run as
    // usual. Feeding this to tools/accuracyFloors.py turns a profile run into the
    // Acc:/ACC= annotations that profile needs, so no floor is ever a guess.
    reportAccuracy = true;
    listArg = 2;
  }

  if(argc < listArg + 1) {
    printf("Usage: testSuite [--report-accuracy] <list file> [<entry> ...]\n");
    return 1;
  }

  // Entries named after the list file are the only ones run, in list order. tools/runTestSuite.py starts one process per entry this way.
  selectedEntries    = argv + listArg + 1;
  numSelectedEntries = argc - listArg - 1;

  c47MemInBlocks = 0;
  gmpMemInBytes  = 0;
  mp_set_memory_functions(allocGmp, reallocGmp, freeGmp);

  fnReset(CONFIRMED);

  /*
  longInteger_t li;
  longIntegerInit(li);
  uInt32ToLongInteger(1u, li);
  convertLongIntegerToLongIntegerRegister(li, REGISTER_Z);
  uInt32ToLongInteger(2u, li);
  convertLongIntegerToLongIntegerRegister(li, REGISTER_Y);
  uInt32ToLongInteger(2203u, li);
  convertLongIntegerToLongIntegerRegister(li, REGISTER_X);
  fnPower(NOPARAM);
  fnSwapXY(NOPARAM);
  fnSubtract(NOPARAM);
  printf("a\n");
  fnIsPrime(NOPARAM);
  printf("b\n");
  longIntegerFree(li);
  return 0;
  */


  exitCode = processTests(argv[listArg]);
  printf("The memory owned by GMP should be 0 bytes. Else report a bug please!\n");
  debugMemory("End of testsuite");

  return exitCode;
}
