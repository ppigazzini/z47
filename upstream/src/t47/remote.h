// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors

/**
 * \file remote.h
 * t47 --remote: the link to a calculator or a simulator whose system flags S.CON and T47 are set. The requests and their answers are lines on
 * serial console channel 3, as serialConsole.c of the calculator takes and answers them.
 */

#if !defined(REMOTE_H)
#define REMOTE_H

  #include <stdbool.h>
  #include <stddef.h>
  #include <stdint.h>

  #define REMOTE_ANSWER_MS   10000         // The wait for an answer, except for a program
  #define REMOTE_PROGRAM_MS  600000        // The wait for the answer of XEQ of a program: it comes when the program stops

  extern const char *remotePort;           // The port of --remote, or NULL

  /**
   * Opens the port of --remote and checks with V that the other side runs this build: its name, version and item count.
   * Returns false, with the reason in error, when it cannot.
   */
  bool remoteOpen(const char *port, char *error, size_t errorSize);

  /** True while t47 drives a calculator or a simulator through --remote. */
  bool remoteActive(void);

  /**
   * Sends one request, the verb and its arguments, and waits up to timeoutMs for its answer, which goes to answer without the number.
   * Returns false when no answer came.
   */
  bool remoteRequest(const char *request, char *answer, size_t answerSize, uint32_t timeoutMs);

  /** Sends a request and returns its number, for remoteAnswer(). */
  int32_t remoteSendRequest(const char *request);

  /** Waits up to timeoutMs for the answer of the request of that number; false when it did not come. */
  bool remoteAnswer(int32_t number, char *answer, size_t answerSize, uint32_t timeoutMs);

  /** Waits for the next line of a value on channel 3, and returns it without its first byte; false when none came in time. */
  bool remoteTypedLine(char *line, size_t lineSize, uint32_t timeoutMs);

  /** Waits for the next line of bytes on channel 3, and returns it without its first byte; false when none came in time. */
  bool remoteBytesLine(char *line, size_t lineSize, uint32_t timeoutMs);

  /** Sends a line of a value on channel 3: the first byte of a value line, the text and the end of the line. */
  void remoteSendTypedLine(const char *text);

  /** Sends a line of bytes on channel 3: the first byte of a line of bytes, the text and the end of the line. */
  void remoteSendBytesLine(const char *text);

  /** Writes a name as hexadecimal digits, two a byte, as the requests take names. */
  void remoteHexName(const char *name, char *hex);
#endif // !REMOTE_H
