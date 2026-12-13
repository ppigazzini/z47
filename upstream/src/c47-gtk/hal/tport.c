// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The WP43 and C47 Authors

/********************************************//**
 * \file tport.c
 * The serial console port of the simulator. It provides the calls of src/c47/hal/tport.h for src/c47/c47Extensions/usbcon.c, over a pseudo-terminal and a TCP port.
 * While the port is on, the pseudo-terminal (Linux and macOS) has a link named c47-sercon or r47-sercon in the temporary folder, and TCP port SERCON_TCP_PORT on
 * 127.0.0.1 accepts one client at a time. Both names are printed on stdout. 47view.py opens the link, for example /tmp/c47-sercon, or the TCP port as
 * socket://localhost:4047.
 * A client is connected while it has the pseudo-terminal open or its TCP connection open. Bytes received from both go to usbcon.c in the order they arrive, and
 * bytes sent go to every connected client, each through a separate send buffer.
 * TCP port SERCON_WS_PORT on 127.0.0.1 accepts one WebSocket client at a time: 47view.html in a web browser, as ws://localhost:4048. The byte stream is the same, in
 * binary frames. A request is refused when its Origin is a web site: only a page opened from a file, or served from localhost or 127.0.0.1, is accepted, so that a
 * web site open in the browser cannot control the simulator.
 * serconTimer() polls the port every SERCON_TIMER_MS in the GTK thread, in the same way as the firmware runs the port next to the calculator code. Keys from the PC
 * go to the key buffer of hal/keys.c through key_push(), and the calculator thread takes them from there.
 ***********************************************/

#include "c47.h"
#include "hal/tport.h"

#if defined(_WIN32)
  #define NOMINMAX                              // Defined after c47.h, as in audio.c, so that min() and max() of defines.h are still used
  #include <winsock2.h>
  #include <ws2tcpip.h>
#endif // _WIN32

#if defined(SERIAL_CONSOLE_AVAILABLE)
  #if defined(_WIN32)
    typedef SOCKET socket_t;
    #define NO_SOCKET          INVALID_SOCKET
    #define closeSocket        closesocket
    #define socketWouldBlock() (WSAGetLastError() == WSAEWOULDBLOCK)
  #else // !_WIN32
    #include <fcntl.h>
    #include <poll.h>
    #include <termios.h>
    #include <arpa/inet.h>
    #include <netinet/in.h>
    #include <netinet/tcp.h>
    #include <sys/socket.h>
    typedef int socket_t;
    #define NO_SOCKET          (-1)
    #define closeSocket        close
    #define socketWouldBlock() (errno == EAGAIN || errno == EWOULDBLOCK)
  #endif // _WIN32
  #if !defined(MSG_NOSIGNAL)
    #define MSG_NOSIGNAL       0                // macOS uses SO_NOSIGPIPE on the socket instead, and Windows has no SIGPIPE
  #endif // !MSG_NOSIGNAL

  #define SERCON_TCP_PORT      4047
  #define SERCON_WS_PORT       4048
  #define SEND_BUFFER_BYTES    16384
  #define WS_IN_BYTES          4096             // Buffer for the opening request, then for frames received but not yet decoded
  #define WS_DATA_BYTES        4096             // Bytes of decoded frames not yet taken by tport_rx()
  #define WS_GUID              "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"  // RFC 6455, section 1.3

  typedef struct {
    uint8_t data[SEND_BUFFER_BYTES];
    int     length;
  } sendBuffer_t;

  static int          portOn;
  static socket_t     listener = NO_SOCKET, client = NO_SOCKET;
  static sendBuffer_t clientBuffer;
  static socket_t     wsListener = NO_SOCKET, wsClient = NO_SOCKET;
  static int          wsUpgraded;               // Set when the WebSocket client got its 101 answer; from then on, data comes in frames
  static sendBuffer_t wsBuffer;                 // Bytes for the WebSocket client, before they are put in a frame
  static uint8_t      wsFrame[SEND_BUFFER_BYTES + 4], wsIn[WS_IN_BYTES + 1], wsData[WS_DATA_BYTES];
  static int          wsFrameLength, wsFrameSent, wsInLength, wsDataLength;
  #if !defined(_WIN32)
    static int          pty = -1;
    static sendBuffer_t ptyBuffer;
    static char         ptyName[128], ptyLink[C47_PATH_MAX];
  #endif // !_WIN32


  static void setNonBlocking(socket_t s) {
    #if defined(_WIN32)
      u_long on = 1;
      ioctlsocket(s, FIONBIO, &on);
    #else // !_WIN32
      fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK);
    #endif // _WIN32
  }


  static void dropClient(void) {
    if(client != NO_SOCKET) {
      closeSocket(client);
      client = NO_SOCKET;
    }
    clientBuffer.length = 0;
  }


  static socket_t listenOn(int port) {
    struct sockaddr_in address;
    socket_t s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);

    if(s == NO_SOCKET) {
      return NO_SOCKET;
    }
    #if !defined(_WIN32)
      int reuse = 1;                            // Lets a new run reuse a port left in TIME_WAIT. On Windows this option can also take a port bound by another program
      setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    #endif // !_WIN32
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if(bind(s, (struct sockaddr *)&address, sizeof(address)) != 0 || listen(s, 1) != 0) {
      closeSocket(s);
      return NO_SOCKET;
    }
    setNonBlocking(s);
    return s;
  }


  static void openListener(void) {
    #if defined(_WIN32)
      WSADATA wsaData;
      if(WSAStartup(MAKEWORD(2, 2), &wsaData) != 0) {
        return;
      }
    #endif // _WIN32
    listener = listenOn(SERCON_TCP_PORT);
    wsListener = listenOn(SERCON_WS_PORT);
  }


  static void acceptClient(void) {
    if(listener == NO_SOCKET || client != NO_SOCKET) {
      return;
    }
    client = accept(listener, NULL, NULL);
    if(client == NO_SOCKET) {
      return;
    }
    int on = 1;
    setNonBlocking(client);
    setsockopt(client, IPPROTO_TCP, TCP_NODELAY, (const char *)&on, sizeof(on));
    #if defined(SO_NOSIGPIPE)
      setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    #endif // SO_NOSIGPIPE
    clientBuffer.length = 0;
  }


  static void dropWebSocket(void) {
    if(wsClient != NO_SOCKET) {
      closeSocket(wsClient);
      wsClient = NO_SOCKET;
    }
    wsUpgraded = 0;
    wsBuffer.length = 0;
    wsFrameLength = 0;
    wsFrameSent = 0;
    wsInLength = 0;
    wsDataLength = 0;
  }


  static void acceptWebSocket(void) {
    if(wsListener == NO_SOCKET || wsClient != NO_SOCKET) {
      return;
    }
    socket_t s = accept(wsListener, NULL, NULL);
    if(s == NO_SOCKET) {
      return;
    }
    dropWebSocket();                            // Empties the buffers of the previous client
    wsClient = s;
    int on = 1;
    setNonBlocking(wsClient);
    setsockopt(wsClient, IPPROTO_TCP, TCP_NODELAY, (const char *)&on, sizeof(on));
    #if defined(SO_NOSIGPIPE)
      setsockopt(wsClient, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    #endif // SO_NOSIGPIPE
  }


  /********************************************//**
   * \brief Copies the value of a header line of the opening request; the header name is compared without regard to case
   *
   * \param[in] request const char* The request; its last header line ends with "\r\n"
   * \param[in] name const char* The header name, without the colon
   * \param[out] value char* The value, without the spaces around it
   * \param[in] size int Size of value in bytes
   * \return int 1 when the header is in the request and its value fits, 0 otherwise
   ***********************************************/
  static int headerValue(const char *request, const char *name, char *value, int size) {
    size_t nameLength = strlen(name);

    for(const char *line = strstr(request, "\r\n"); line != NULL; line = strstr(line + 2, "\r\n")) {
      const char *start = line + 2;
      if(g_ascii_strncasecmp(start, name, nameLength) != 0 || start[nameLength] != ':') {
        continue;
      }
      start += nameLength + 1;
      while(*start == ' ' || *start == '\t') {
        start++;
      }
      const char *end = strstr(start, "\r\n");
      int length = (end != NULL) ? (int)(end - start) : (int)strlen(start);
      while(length > 0 && (start[length - 1] == ' ' || start[length - 1] == '\t')) {
        length--;
      }
      if(length >= size) {
        return 0;
      }
      memcpy(value, start, (size_t)length);
      value[length] = 0;
      return 1;
    }
    return 0;
  }


  static int localOrigin(const char *origin) {  // True for a page opened from a file, or served from this computer
    static const char *const local[] = {"http://localhost", "https://localhost", "http://127.0.0.1", "https://127.0.0.1"};

    if(strcmp(origin, "null") == 0 || strncmp(origin, "file://", 7) == 0) {
      return 1;
    }
    for(size_t i = 0; i < sizeof(local) / sizeof(local[0]); i++) {
      size_t length = strlen(local[i]);
      if(strncmp(origin, local[i], length) == 0 && (origin[length] == 0 || origin[length] == ':')) {
        return 1;
      }
    }
    return 0;
  }


  /********************************************//**
   * \brief Answers the opening request of the WebSocket client with 101 once the request is complete in wsIn, and drops the client when the request is refused
   *
   * \return void
   ***********************************************/
  static void upgradeWebSocket(void) {
    char key[64], origin[256], answer[256];
    static const char refused[] = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n";

    wsIn[wsInLength] = 0;
    char *end = strstr((char *)wsIn, "\r\n\r\n");
    if(end == NULL) {
      if(wsInLength >= WS_IN_BYTES) {
        dropWebSocket();                        // A request longer than the buffer is not a valid WebSocket request
      }
      return;
    }
    int used = (int)(end + 4 - (char *)wsIn);
    end[2] = 0;                                 // The last header line keeps its "\r\n", as headerValue() needs it
    if(!headerValue((char *)wsIn, "Sec-WebSocket-Key", key, sizeof(key))
       || (headerValue((char *)wsIn, "Origin", origin, sizeof(origin)) && !localOrigin(origin))) {
      send(wsClient, refused, (int)strlen(refused), MSG_NOSIGNAL);
      dropWebSocket();
      return;
    }
    GChecksum *sha1 = g_checksum_new(G_CHECKSUM_SHA1);
    guint8 digest[20];
    gsize digestLength = sizeof(digest);
    g_checksum_update(sha1, (const guchar *)key, (gssize)strlen(key));
    g_checksum_update(sha1, (const guchar *)WS_GUID, (gssize)strlen(WS_GUID));
    g_checksum_get_digest(sha1, digest, &digestLength);
    g_checksum_free(sha1);
    gchar *accepted = g_base64_encode(digest, digestLength);
    int n = snprintf(answer, sizeof(answer), "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n",
                     accepted);
    g_free(accepted);
    if(send(wsClient, answer, n, MSG_NOSIGNAL) != n) { // The send buffer of a new connection has room for the whole answer
      dropWebSocket();
      return;
    }
    memmove(wsIn, wsIn + used, (size_t)(wsInLength - used));
    wsInLength -= used;
    wsUpgraded = 1;
  }


  /********************************************//**
   * \brief Decodes the complete frames in wsIn: data frame bytes go to wsData, a close frame drops the client, and ping and pong frames are ignored
   *
   * A browser masks every frame it sends, so an unmasked frame, or a frame longer than wsIn, drops the client. A frame stays in wsIn while wsData has no room for
   * it.
   *
   * \return void
   ***********************************************/
  static void readWebSocketFrames(void) {
    while(wsUpgraded && wsInLength >= 2) {
      uint8_t opcode = wsIn[0] & 0x0f;
      uint32_t length = wsIn[1] & 0x7f;
      int header = 2;
      if(length == 126) {
        if(wsInLength < 4) {
          return;
        }
        length = ((uint32_t)wsIn[2] << 8) | wsIn[3];
        header = 4;
      }
      else if(length == 127) {
        dropWebSocket();                        // 64 KiB or more in one frame: 47view.html sends much shorter frames
        return;
      }
      if(!(wsIn[1] & 0x80) || length > WS_IN_BYTES - 8) {
        dropWebSocket();
        return;
      }
      header += 4;
      if(wsInLength < header + (int)length) {
        return;
      }
      if(opcode == 0x8) {
        dropWebSocket();
        return;
      }
      if(opcode <= 0x2) {                       // Continuation, text or binary frame
        if(wsDataLength + (int)length > WS_DATA_BYTES) {
          return;
        }
        const uint8_t *mask = wsIn + header - 4;
        for(uint32_t i = 0; i < length; i++) {
          wsData[wsDataLength++] = wsIn[header + i] ^ mask[i & 3];
        }
      }
      memmove(wsIn, wsIn + header + length, (size_t)(wsInLength - header - (int)length));
      wsInLength -= header + (int)length;
    }
  }


  static void flushWebSocket(void) {            // Sends one binary frame at a time: the next frame is built only after the last byte of the previous one is sent
    if(!wsUpgraded) {
      return;
    }
    if(wsFrameLength == 0 && wsBuffer.length > 0) {
      int n = wsBuffer.length, header = 2;
      wsFrame[0] = 0x82;
      if(n < 126) {
        wsFrame[1] = (uint8_t)n;
      }
      else {
        wsFrame[1] = 126;
        wsFrame[2] = (uint8_t)(n >> 8);
        wsFrame[3] = (uint8_t)(n & 0xff);
        header = 4;
      }
      memcpy(wsFrame + header, wsBuffer.data, (size_t)n);
      wsFrameLength = header + n;
      wsFrameSent = 0;
      wsBuffer.length = 0;
    }
    if(wsFrameSent < wsFrameLength) {
      int n = (int)send(wsClient, (const char *)wsFrame + wsFrameSent, wsFrameLength - wsFrameSent, MSG_NOSIGNAL);
      if(n > 0) {
        wsFrameSent += n;
        if(wsFrameSent == wsFrameLength) {
          wsFrameLength = 0;
          wsFrameSent = 0;
        }
      }
      else if(n < 0 && !socketWouldBlock()) {
        dropWebSocket();
      }
    }
  }


  #if !defined(_WIN32)
    static void removePtyLink(void) {           // Also called at exit: a link left behind would point to a device that another terminal may get next
      if(ptyLink[0]) {
        unlink(ptyLink);
        ptyLink[0] = 0;
      }
    }


    static void openPty(void) {
      static bool_t atExitSet = false;


      pty = posix_openpt(O_RDWR | O_NOCTTY);
      if(pty < 0) {
        return;
      }
      if(grantpt(pty) != 0 || unlockpt(pty) != 0 || ptsname(pty) == NULL) {
        close(pty);
        pty = -1;
        return;
      }
      snprintf(ptyName, sizeof(ptyName), "%s", ptsname(pty));
      // The device is opened once and then closed. The raw mode set here stays for the client, and after the close POLLHUP is set on the master side while no client
      // has the device open.
      int device = open(ptyName, O_RDWR | O_NOCTTY);
      if(device >= 0) {
        struct termios mode;
        if(tcgetattr(device, &mode) == 0) {
          cfmakeraw(&mode);
          tcsetattr(device, TCSANOW, &mode);
        }
        close(device);
      }
      fcntl(pty, F_SETFL, fcntl(pty, F_GETFL) | O_NONBLOCK);
      snprintf(ptyLink, sizeof(ptyLink), "%s/%s-sercon", g_get_tmp_dir(), isR47FAM ? "r47" : "c47");
      unlink(ptyLink);
      if(symlink(ptyName, ptyLink) != 0) {
        ptyLink[0] = 0;
      }
      if(!atExitSet) {
        atexit(removePtyLink);
        atExitSet = true;
      }
      ptyBuffer.length = 0;
    }


    static int ptyConnected(void) {
      struct pollfd state = {pty, POLLIN, 0};

      if(pty < 0) {
        return 0;
      }
      poll(&state, 1, 0);
      if(state.revents & POLLHUP) {
        ptyBuffer.length = 0;                   // No client: the bytes not yet sent are dropped
        return 0;
      }
      return 1;
    }
  #endif // !_WIN32


  static void flushBuffers(void) {
    #if !defined(_WIN32)
      if(ptyBuffer.length > 0 && ptyConnected()) {
        ssize_t n = write(pty, ptyBuffer.data, (size_t)ptyBuffer.length);
        if(n > 0) {
          memmove(ptyBuffer.data, ptyBuffer.data + n, (size_t)(ptyBuffer.length - n));
          ptyBuffer.length -= (int)n;
        }
      }
    #endif // !_WIN32
    if(clientBuffer.length > 0 && client != NO_SOCKET) {
      int n = (int)send(client, (const char *)clientBuffer.data, clientBuffer.length, MSG_NOSIGNAL);
      if(n > 0) {
        memmove(clientBuffer.data, clientBuffer.data + n, (size_t)(clientBuffer.length - n));
        clientBuffer.length -= n;
      }
      else if(n < 0 && !socketWouldBlock()) {
        dropClient();
      }
    }
    flushWebSocket();
  }


  int tport_start(void) {
    if(portOn) {
      return 0;
    }
    #if !defined(_WIN32)
      openPty();
    #endif // !_WIN32
    openListener();
    #if defined(_WIN32)
      if(listener == NO_SOCKET && wsListener == NO_SOCKET) {
        WSACleanup();
        printf("S.CON: TCP ports 127.0.0.1:%d and %d are not available\n", SERCON_TCP_PORT, SERCON_WS_PORT);
        return -1;
      }
      if(listener != NO_SOCKET) {
        printf("S.CON: serial console on TCP port 127.0.0.1:%d\n", SERCON_TCP_PORT);
      }
      else {
        printf("S.CON: TCP port 127.0.0.1:%d is not available\n", SERCON_TCP_PORT);
      }
    #else // !_WIN32
      if(pty < 0 && listener == NO_SOCKET && wsListener == NO_SOCKET) {
        printf("S.CON: neither a pseudo-terminal nor TCP port 127.0.0.1:%d is available\n", SERCON_TCP_PORT);
        return -1;
      }
      if(pty >= 0) {
        printf("S.CON: serial console on pseudo-terminal %s%s%s\n", ptyName, ptyLink[0] ? ", linked from " : "", ptyLink);
      }
      if(listener != NO_SOCKET) {
        printf("S.CON: serial console on TCP port 127.0.0.1:%d\n", SERCON_TCP_PORT);
      }
      else {
        printf("S.CON: TCP port 127.0.0.1:%d is not available\n", SERCON_TCP_PORT);
      }
    #endif // _WIN32
    if(wsListener != NO_SOCKET) {
      printf("S.CON: serial console on WebSocket ws://127.0.0.1:%d, for 47view.html\n", SERCON_WS_PORT);
    }
    else {
      printf("S.CON: TCP port 127.0.0.1:%d for the WebSocket is not available\n", SERCON_WS_PORT);
    }
    portOn = 1;
    return 0;
  }


  void tport_stop(void) {
    if(!portOn) {
      return;
    }
    dropClient();
    if(listener != NO_SOCKET) {
      closeSocket(listener);
      listener = NO_SOCKET;
    }
    dropWebSocket();
    if(wsListener != NO_SOCKET) {
      closeSocket(wsListener);
      wsListener = NO_SOCKET;
    }
    #if defined(_WIN32)
      WSACleanup();
    #else // !_WIN32
      if(pty >= 0) {
        close(pty);
        pty = -1;
      }
      removePtyLink();
      ptyBuffer.length = 0;
    #endif // _WIN32
    portOn = 0;
    printf("S.CON: serial console closed\n");
  }


  int tport_mounted(void) {
    return portOn;
  }


  int tport_connected(void) {
    if(!portOn) {
      return 0;
    }
    #if !defined(_WIN32)
      if(ptyConnected()) {
        return 1;
      }
    #endif // !_WIN32
    return client != NO_SOCKET || wsUpgraded;
  }


  void tport_task(void) {
    if(!portOn) {
      return;
    }
    acceptClient();
    acceptWebSocket();
    flushBuffers();
  }


  int tport_rx(uint8_t *p, int max) {
    int n = 0;

    if(!portOn) {
      return 0;
    }
    #if !defined(_WIN32)
      if(pty >= 0) {
        ssize_t r = read(pty, p, (size_t)max);  // EIO while no client has the device open
        if(r > 0) {
          n = (int)r;
        }
      }
    #endif // !_WIN32
    if(n < max && client != NO_SOCKET) {
      int r = (int)recv(client, (char *)p + n, max - n, 0);
      if(r > 0) {
        n += r;
      }
      else if(r == 0 || !socketWouldBlock()) {
        dropClient();                           // The client closed the connection
      }
    }
    if(wsClient != NO_SOCKET && wsInLength < WS_IN_BYTES) {
      int r = (int)recv(wsClient, (char *)wsIn + wsInLength, WS_IN_BYTES - wsInLength, 0);
      if(r > 0) {
        wsInLength += r;
      }
      else if(r == 0 || !socketWouldBlock()) {
        dropWebSocket();
      }
    }
    if(wsClient != NO_SOCKET && !wsUpgraded) {
      upgradeWebSocket();
    }
    readWebSocketFrames();
    if(n < max && wsDataLength > 0) {
      int taken = min(max - n, wsDataLength);
      memcpy(p + n, wsData, (size_t)taken);
      memmove(wsData, wsData + taken, (size_t)(wsDataLength - taken));
      wsDataLength -= taken;
      n += taken;
    }
    return n;
  }


  int tport_tx_room(void) {
    int room = SEND_BUFFER_BYTES;               // With no client connected, every byte fits and is dropped

    #if !defined(_WIN32)
      if(ptyConnected() && SEND_BUFFER_BYTES - ptyBuffer.length < room) {
        room = SEND_BUFFER_BYTES - ptyBuffer.length;
      }
    #endif // !_WIN32
    if(client != NO_SOCKET && SEND_BUFFER_BYTES - clientBuffer.length < room) {
      room = SEND_BUFFER_BYTES - clientBuffer.length;
    }
    if(wsUpgraded && SEND_BUFFER_BYTES - wsBuffer.length < room) {
      room = SEND_BUFFER_BYTES - wsBuffer.length;
    }
    return room;
  }


  int tport_tx(const void *p, int n) {
    if(n <= 0 || n > tport_tx_room()) {
      return 0;
    }
    #if !defined(_WIN32)
      if(ptyConnected()) {
        memcpy(ptyBuffer.data + ptyBuffer.length, p, (size_t)n);
        ptyBuffer.length += n;
      }
    #endif // !_WIN32
    if(client != NO_SOCKET) {
      memcpy(clientBuffer.data + clientBuffer.length, p, (size_t)n);
      clientBuffer.length += n;
    }
    if(wsUpgraded) {
      memcpy(wsBuffer.data + wsBuffer.length, p, (size_t)n);
      wsBuffer.length += n;
    }
    flushBuffers();
    return n;
  }


  /********************************************//**
   * \brief Polls the serial console port
   *
   * \param[in] unusedData gpointer
   * \return gboolean TRUE, so the GTK timer keeps running
   ***********************************************/
  gboolean serconTimer(gpointer unusedData) {
    usbconPoll();
    return TRUE;
  }
#endif // SERIAL_CONSOLE_AVAILABLE
