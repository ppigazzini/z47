// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors

/**
 * \file remote.c
 * t47 --remote: the port, the requests on channel 3 and their answers. The stream is the one of the serial console: a byte 0x10 + n switches it to
 * channel n, a line ends in '\n'; the answers begin with SERCON_REQUEST_CHAR and the lines of a value with SERCON_TYPED_CHAR. Lines of other channels,
 * such as the screen rows on channel 0, are dropped.
 */

#include "c47.h"
#include "remote.h"

#if defined(PC_BUILD) && !defined(_WIN32)
  #include <errno.h>
  #include <fcntl.h>
  #include <poll.h>
  #include <stdio.h>
  #include <string.h>
  #include <termios.h>
  #include <time.h>
  #include <unistd.h>
  #include "version.h"

  #define REMOTE_LINE_MAX   2048  // takes a recalled value line whole, up to the XFN composites of about 1040 digits
  #define REMOTE_LINES      64

  const char *remotePort = NULL;

  static int     remoteFd = -1;
  static int     streamChannel = 0;
  static char    partial[REMOTE_LINE_MAX];
  static size_t  partialLength = 0;
  static char    lines[REMOTE_LINES][REMOTE_LINE_MAX];   // The whole lines received on channel 3 and not taken yet
  static int     lineCount = 0;
  static int32_t requestNumber = 0;


  static uint64_t nowMs(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (uint64_t)now.tv_sec * 1000u + (uint64_t)now.tv_nsec / 1000000u;
  }


  // Takes what the port has, waiting up to waitMs for the first byte, and keeps the whole lines of channel 3
  static void receive(int waitMs) {
    struct pollfd port = {remoteFd, POLLIN, 0};
    unsigned char data[4096];

    if(poll(&port, 1, waitMs) <= 0) {
      return;
    }
    ssize_t n = read(remoteFd, data, sizeof(data));
    for(ssize_t i = 0; i < n; i++) {
      if(data[i] >= 0x10 && data[i] <= 0x1a) {
        streamChannel = data[i] - 0x10;
      }
      else if(data[i] == '\n') {
        if(streamChannel == SERCON_REQUEST_CHANNEL && lineCount < REMOTE_LINES) {
          memcpy(lines[lineCount], partial, partialLength);
          lines[lineCount++][partialLength] = 0;
        }
        partialLength = 0;
      }
      else if(partialLength < REMOTE_LINE_MAX - 1) {
        partial[partialLength++] = (char)data[i];
      }
    }
  }


  // Takes the first line received on channel 3 that begins with first, and drops the lines before it
  static bool takeLine(char first, char *line, size_t lineSize, uint32_t timeoutMs) {
    uint64_t end = nowMs() + timeoutMs;
    for(;;) {
      while(lineCount > 0) {
        bool match = lines[0][0] == first;
        if(match) {
          snprintf(line, lineSize, "%s", lines[0] + 1);
        }
        memmove(lines[0], lines[1], sizeof(lines[0]) * (size_t)(lineCount - 1));
        lineCount--;
        if(match) {
          return true;
        }
      }
      uint64_t now = nowMs();
      if(now >= end) {
        return false;
      }
      receive((int)(end - now < 50 ? end - now : 50));
    }
  }


  static void sendLine(char first, const char *text) {
    char line[REMOTE_LINE_MAX + 4];
    int n = snprintf(line, sizeof(line), "%c%c%s\n", 0x10 + SERCON_REQUEST_CHANNEL, first, text);
    if(write(remoteFd, line, (size_t)n) != n) {
      printf("remote: the port took only part of a line: %s\n", strerror(errno));
    }
  }


  bool remoteActive(void) {
    return remoteFd >= 0;
  }


  int32_t remoteSendRequest(const char *request) {
    char text[REMOTE_LINE_MAX];
    int32_t number = ++requestNumber;

    snprintf(text, sizeof(text), "%" PRId32 " %s", number, request);
    sendLine(SERCON_REQUEST_CHAR, text);
    return number;
  }


  bool remoteRequest(const char *request, char *answer, size_t answerSize, uint32_t timeoutMs) {
    return remoteAnswer(remoteSendRequest(request), answer, answerSize, timeoutMs);
  }


  bool remoteAnswer(int32_t number, char *answer, size_t answerSize, uint32_t timeoutMs) {
    char text[32];
    char line[REMOTE_LINE_MAX];
    int prefix = snprintf(text, sizeof(text), "%" PRId32 " ", number);
    uint64_t end = nowMs() + timeoutMs;
    for(;;) {
      uint64_t now = nowMs();
      if(now >= end || !takeLine(SERCON_REQUEST_CHAR, line, sizeof(line), (uint32_t)(end - now))) {
        return false;
      }
      if(strncmp(line, text, (size_t)prefix) == 0) {   // An answer of an earlier request that came too late is dropped
        snprintf(answer, answerSize, "%s", line + prefix);
        return true;
      }
    }
  }


  bool remoteTypedLine(char *line, size_t lineSize, uint32_t timeoutMs) {
    return takeLine(SERCON_TYPED_CHAR, line, lineSize, timeoutMs);
  }


  bool remoteBytesLine(char *line, size_t lineSize, uint32_t timeoutMs) {
    return takeLine(SERCON_BYTES_CHAR, line, lineSize, timeoutMs);
  }


  void remoteSendTypedLine(const char *text) {
    sendLine(SERCON_TYPED_CHAR, text);
  }


  void remoteSendBytesLine(const char *text) {
    sendLine(SERCON_BYTES_CHAR, text);
  }


  void remoteHexName(const char *name, char *hex) {
    for(; *name != 0; name++) {
      hex += sprintf(hex, "%02x", (unsigned char)*name);
    }
    *hex = 0;
  }


  bool remoteOpen(const char *port, char *error, size_t errorSize) {
    struct termios settings;
    char answer[REMOTE_LINE_MAX], expected[REMOTE_LINE_MAX];

    remoteFd = open(port, O_RDWR | O_NOCTTY);
    if(remoteFd < 0) {
      snprintf(error, errorSize, "cannot open %s: %s", port, strerror(errno));
      return false;
    }
    if(tcgetattr(remoteFd, &settings) == 0) {
      cfmakeraw(&settings);
      tcsetattr(remoteFd, TCSANOW, &settings);
    }
    if(!remoteRequest("V", answer, sizeof(answer), 3000)) {
      snprintf(error, errorSize, "no answer on %s: set S.CON and T47 on the calculator or the simulator", port);
      close(remoteFd);
      remoteFd = -1;
      return false;
    }
    snprintf(expected, sizeof(expected), "OK %s %s %d", isR47FAM ? "R47" : "C47", VERSION_SHORT, LAST_ITEM);
    printf("Remote: %s answers %s\n", port, answer);
    if(strncmp(answer, "OK ", 3) != 0 || strcmp(answer + 3, expected + 3) != 0) {
      snprintf(error, errorSize, "%s runs another build: it answers %s, this t47 is %s", port, answer, expected + 3);
      close(remoteFd);
      remoteFd = -1;
      return false;
    }
    if(!remoteRequest("T", answer, sizeof(answer), 3000) || strncmp(answer, "OK ", 3) != 0) {
      // V is answered with S.CON alone. Without T47 the other requests are refused, and the lines sent after one of them, such as the program lines of
      // readp, are kept for S.RCV and stop the requests: no request goes out until T answers.
      snprintf(error, errorSize, "%s answers V but T47 is not set there: set T47 on the calculator or the simulator", port);
      close(remoteFd);
      remoteFd = -1;
      return false;
    }
    return true;
  }
#else // !PC_BUILD || _WIN32
  const char *remotePort = NULL;
  bool remoteOpen(const char *port, char *error, size_t errorSize) {
    snprintf(error, errorSize, "--remote needs Linux or macOS");
    return false;
  }
  bool remoteActive(void) {
    return false;
  }
  int32_t remoteSendRequest(const char *request) {
    return 0;
  }
  bool remoteRequest(const char *request, char *answer, size_t answerSize, uint32_t timeoutMs) {
    return false;
  }
  bool remoteAnswer(int32_t number, char *answer, size_t answerSize, uint32_t timeoutMs) {
    return false;
  }
  bool remoteTypedLine(char *line, size_t lineSize, uint32_t timeoutMs) {
    return false;
  }
  bool remoteBytesLine(char *line, size_t lineSize, uint32_t timeoutMs) {
    return false;
  }
  void remoteSendTypedLine(const char *text) {
  }
  void remoteSendBytesLine(const char *text) {
  }
  void remoteHexName(const char *name, char *hex) {
    *hex = 0;
  }
#endif // PC_BUILD && !_WIN32
