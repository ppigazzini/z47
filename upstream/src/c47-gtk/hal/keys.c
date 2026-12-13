// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The WP43 and C47 Authors

/**
 * \file hal/keys.c
 * The DMCP key buffer, sleep, delay and timers for the simulator. The calculator code runs in a thread of its own and GTK in the main thread, as the
 * firmware and the keyboard interrupt do on the calculator: the GTK thread pushes a key to the buffer as it arrives, and the calculator thread pops it
 * in the main loop or in a long operation, and waits in sys_sleep for a key, a timer or the minute wake.
 */

#include "c47.h"
#include "c47-gtk.h"

#define KEY_BUFFER_SIZE  64
#define HOST_EVENT_SLOTS 100
#define SYS_TIMERS       4

typedef enum {
  hostPcKeyPress,
  hostPcKeyRelease,
  hostShiftF,
  hostShiftG,
  hostQuit
} hostEventKind_t;

typedef struct {
  hostEventKind_t kind;
  guint           keyval;
  guint           state;
} hostEvent_t;

static GMutex      keyMutex;                     // guards the buffer, the host events, the key state and the timers
static GCond       keyCond;                      // signalled on every push
static int         keyBuffer[KEY_BUFFER_SIZE];
static int         keyCount        = 0;
static hostEvent_t hostEvents[HOST_EVENT_SLOTS];
static int         nextHostEvent   = 0;
static bool_t      pushedKeyDown   = false;      // a press was pushed and its release not yet
static int         scanKey         = 0;          // Returned by sys_last_scan(): the key of the last press, 0 after a release
static bool_t      keysFromGui     = false;      // the main loop runs and the GTK thread pushes the keys; otherwise a script pushes them itself
static bool_t      quitPending     = false;      // the window was closed, and the main loop has not yet switched the calculator off
static gint64      timerDeadline[SYS_TIMERS];    // monotonic time in µs, 0 while the timer does not run
static gint64      lastMinute      = 0;          // the real time minute of the last minute wake
static int         insertAt        = -1;         // while key_pop translates a host event: where the keys it gives go in the buffer
static GThread    *insertThread    = NULL;
uint32_t           calc_state      = 0;


void keyFromGui(bool_t fromGui) {
  g_mutex_lock(&keyMutex);
  keysFromGui = fromGui;
  g_mutex_unlock(&keyMutex);
}


static void pushLocked(int key) {
  if(keyCount == KEY_BUFFER_SIZE) {             // a full buffer drops the key, as DMCP does
    return;
  }
  if(insertAt >= 0 && g_thread_self() == insertThread) {
    memmove(&keyBuffer[insertAt + 1], &keyBuffer[insertAt], (keyCount - insertAt) * sizeof(int));
    keyBuffer[insertAt++] = key;
  }
  else {
    keyBuffer[keyCount] = key;
  }
  keyCount++;
  g_cond_broadcast(&keyCond);
}


static void pushHostLocked(hostEventKind_t kind, guint keyval, guint state) {
  hostEvents[nextHostEvent].kind   = kind;
  hostEvents[nextHostEvent].keyval = keyval;
  hostEvents[nextHostEvent].state  = state;
  pushLocked(KEY_HOST_EVENT_FIRST + nextHostEvent);
  nextHostEvent = (nextHostEvent + 1) % HOST_EVENT_SLOTS;
}


static int popLocked(void) {
  if(keyCount == 0) {
    return -1;
  }
  const int key = keyBuffer[0];
  memmove(&keyBuffer[0], &keyBuffer[1], (keyCount - 1) * sizeof(int));
  keyCount--;
  return key;
}


bool_t keyIsHostEvent(int key) {
  return key >= KEY_HOST_EVENT_FIRST && key < KEY_HOST_EVENT_FIRST + HOST_EVENT_SLOTS;
}


// "00" to "36" is a key and "1" to "6" a softkey, the strings btnPressed and btnFnPressed take
static int keyCodeOf(const char *data) {
  return data[1] == 0 ? data[0] - '1' + 38 : (data[0] - '0') * 10 + data[1] - '0' + 1;
}


void keyPushKey(const char *data, bool_t press, uint8_t button) {
  g_mutex_lock(&keyMutex);
  if(press && button == 2) {
    pushHostLocked(hostShiftF, 0, 0);
  }
  else if(press && button == 3) {
    pushHostLocked(hostShiftG, 0, 0);
  }
  pushLocked(press ? keyCodeOf(data) : 0);
  pushedKeyDown = press;
  scanKey       = press ? keyCodeOf(data) : 0;
  g_mutex_unlock(&keyMutex);
}


void keyPushClick(const char *data, uint8_t button) {
  keyPushKey(data, true, button);
  keyPushKey(data, false, button);
}


void keyPushPcEvent(const GdkEventKey *event, bool_t press) {
  g_mutex_lock(&keyMutex);
  pushHostLocked(press ? hostPcKeyPress : hostPcKeyRelease, event->keyval, event->state);
  g_mutex_unlock(&keyMutex);
}


void keyPushQuit(void) {
  g_mutex_lock(&keyMutex);
  quitPending = true;
  pushHostLocked(hostQuit, 0, 0);
  g_mutex_unlock(&keyMutex);
}


static hostEvent_t hostEventOf(int key) {
  g_mutex_lock(&keyMutex);
  const hostEvent_t event = hostEvents[key - KEY_HOST_EVENT_FIRST];
  g_mutex_unlock(&keyMutex);
  return event;
}


// The keys a host event maps to, for the code that pops it while the calculator is busy, go in its place at the head of the buffer. A PC key in
// text entry waits whole in the ring buffer for the main loop instead. A quit gives an EXIT, which stops the operation, and the main loop takes the quit
// from quitPending once it pops keys again.
static void translateHostEvent(int key) {
  const hostEvent_t event = hostEventOf(key);
  GdkEventKey       keyEvent;

  switch(event.kind) {
    case hostShiftF:
    case hostShiftG: {
      return;
    }
    case hostQuit: {
      g_mutex_lock(&keyMutex);
      insertAt = 0;
      insertThread = g_thread_self();
      pushLocked(33);
      pushLocked(0);
      insertAt = -1;
      g_mutex_unlock(&keyMutex);
      return;
    }
    default: {
      if(pcKeyInTextEntry()) {
        inKeyBuffer(key);
        return;
      }
      memset(&keyEvent, 0, sizeof(keyEvent));
      keyEvent.keyval = event.keyval;
      keyEvent.state  = event.state;
      g_mutex_lock(&keyMutex);
      insertAt = 0;
      insertThread = g_thread_self();
      g_mutex_unlock(&keyMutex);
      pcKeyHandle(&keyEvent, event.kind == hostPcKeyPress, true);
      g_mutex_lock(&keyMutex);
      insertAt = -1;
      g_mutex_unlock(&keyMutex);
    }
  }
}


void keyDispatchHostEvent(int key) {
  const hostEvent_t event = hostEventOf(key);
  GdkEventKey       keyEvent;

  switch(event.kind) {
    case hostShiftF: {
      shiftF = true;
      shiftG = false;
      break;
    }
    case hostShiftG: {
      shiftF = false;
      shiftG = true;
      break;
    }
    case hostQuit: {
      g_mutex_lock(&keyMutex);
      quitPending = false;
      g_mutex_unlock(&keyMutex);
      fnOff(NOPARAM);
      break;
    }
    default: {
      memset(&keyEvent, 0, sizeof(keyEvent));
      keyEvent.keyval = event.keyval;
      keyEvent.state  = event.state;
      pcKeyHandle(&keyEvent, event.kind == hostPcKeyPress, false);
    }
  }
}


int key_empty(void) {
  g_mutex_lock(&keyMutex);
  const bool_t empty = (keyCount == 0);
  g_mutex_unlock(&keyMutex);
  return empty;
}


int key_push(int k1) {
  g_mutex_lock(&keyMutex);
  pushLocked(k1);
  pushedKeyDown = (k1 > 0);
  scanKey       = (k1 > 0 && !keyIsHostEvent(k1)) ? k1 : 0;
  g_mutex_unlock(&keyMutex);
  return 1;
}


void sys_last_scan(int *k1, int *k2) {
  g_mutex_lock(&keyMutex);
  *k1 = scanKey;
  g_mutex_unlock(&keyMutex);
  *k2 = 0;
}


int key_tail(void) {
  g_mutex_lock(&keyMutex);
  const int key = (keyCount == 0 ? -1 : keyBuffer[0]);
  g_mutex_unlock(&keyMutex);
  return key;
}


// A quit that an operation took as an EXIT comes back here with a slot of its own, so that the ring buffer's refusal of a repeated byte cannot drop it
int keyPopForMainLoop(void) {
  g_mutex_lock(&keyMutex);
  if(keyCount == 0 && quitPending) {
    pushHostLocked(hostQuit, 0, 0);
  }
  const int key = popLocked();
  g_mutex_unlock(&keyMutex);
  return key;
}


int key_pop(void) {
  for(;;) {
    const int key = keyPopForMainLoop();
    if(!keyIsHostEvent(key)) {
      return key;
    }
    translateHostEvent(key);
  }
}


void key_pop_all(void) {
  g_mutex_lock(&keyMutex);
  keyCount = 0;
  g_mutex_unlock(&keyMutex);
}


void keyDispatchNow(void) {
  uint8_t key;

  for(;;) {
    keyBuffer_pop();
    if(outKeyBuffer(&key) != BUFFER_SUCCESS) {
      return;
    }
    processKeyCode(key);
  }
}


void wait_for_key_release(int tout) {
  g_mutex_lock(&keyMutex);
  const gint64 deadline = (tout > 0 ? g_get_monotonic_time() + (gint64)tout * 1000 : 0);
  while(keysFromGui && pushedKeyDown) {         // a script pushes the release itself, after the press is processed
    if(deadline == 0) {
      g_cond_wait(&keyCond, &keyMutex);
    }
    else if(!g_cond_wait_until(&keyCond, &keyMutex, deadline)) {
      break;
    }
  }
  g_mutex_unlock(&keyMutex);
}


static gint64 realMinute(void) {
  return g_get_real_time() / G_USEC_PER_SEC / 60;
}


void sys_sleep(void) {
  g_mutex_lock(&keyMutex);
  if(keyCount == 0 && !quitPending) {
    const gint64 now = g_get_monotonic_time();
    gint64 until = 0;
    for(int i = 0; i < SYS_TIMERS; i++) {
      if(timerDeadline[i] != 0 && (until == 0 || timerDeadline[i] < until)) {
        until = timerDeadline[i];
      }
    }
    if(ST(STAT_CLK_WKUP_ENABLE)) {
      const gint64 toNextMinute = (realMinute() + 1) * 60 * G_USEC_PER_SEC - g_get_real_time();
      if(until == 0 || now + toNextMinute < until) {
        until = now + toNextMinute;
      }
    }
    if(until == 0) {
      g_cond_wait(&keyCond, &keyMutex);
    }
    else if(until > now) {
      g_cond_wait_until(&keyCond, &keyMutex, until);
    }
  }

  const gint64 now = g_get_monotonic_time();
  for(int i = 0; i < SYS_TIMERS; i++) {
    if(timerDeadline[i] != 0 && timerDeadline[i] <= now) {
      timerDeadline[i] = 0;
    }
  }
  g_mutex_unlock(&keyMutex);

  if(ST(STAT_CLK_WKUP_ENABLE)) {
    const gint64 minute = realMinute();
    if(minute != lastMinute) {
      if(lastMinute != 0) {
        SET_ST(STAT_CLK_WKUP_FLAG);
      }
      lastMinute = minute;
    }
  }
}


void sys_delay(uint32_t ms_delay) {
  g_usleep((gulong)ms_delay * 1000);
}


uint32_t sys_current_ms(void) {
  return (uint32_t)(g_get_monotonic_time() / 1000);
}


void sys_timer_start(int timer_ix, uint32_t ms_value) {
  if(timer_ix < 0 || timer_ix >= SYS_TIMERS) {
    return;
  }
  g_mutex_lock(&keyMutex);
  timerDeadline[timer_ix] = g_get_monotonic_time() + (gint64)ms_value * 1000;
  g_mutex_unlock(&keyMutex);
}


void sys_timer_disable(int timer_ix) {
  if(timer_ix < 0 || timer_ix >= SYS_TIMERS) {
    return;
  }
  g_mutex_lock(&keyMutex);
  timerDeadline[timer_ix] = 0;
  g_mutex_unlock(&keyMutex);
}


void reset_auto_off(void) {
}


int get_vbat(void) {
  return 3100;
}


void rtc_wakeup_delay(void) {
}
