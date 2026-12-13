// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The WP43 and C47 Authors

// There is no console on DMCP hardware, so console output is discarded, except printf and puts: they go to serial console channel 1 while SERIO_SEND_PRINTF is on.
// Defining the console entry points here keeps newlib's buffered stdio (FILE machinery, ~2Kb flash)
// out of the link, and intercepts printing from inside the libraries (gmp, assert).
// sprintf/snprintf still use newlib's string formatter.

#include <stdio.h>
#include <stdarg.h>
#include "c47Extensions/serialConsole.h"

int printf(const char *format, ...) {
  va_list arguments;

  va_start(arguments, format);
  serialConsolePrintf(format, arguments);
  va_end(arguments);
  return 0;
}

int iprintf(const char *format, ...) {
  (void)format;
  return 0;
}

int puts(const char *s) {
  printf("%s", s);
  return 0;
}

int putchar(int c) {
  return c;
}

int fputs(const char *s, FILE *stream) {
  (void)s;
  (void)stream;
  return 0;
}

int fputc(int c, FILE *stream) {
  (void)stream;
  return c;
}

int fprintf(FILE *stream, const char *format, ...) {
  (void)stream;
  (void)format;
  return 0;
}

int fiprintf(FILE *stream, const char *format, ...) {
  (void)stream;
  (void)format;
  return 0;
}

int fflush(FILE *stream) {
  (void)stream;
  return 0;
}

int _fflush_r(struct _reent *reent, FILE *stream) {
  (void)reent;
  (void)stream;
  return 0;
}
