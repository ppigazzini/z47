// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The WP43 and C47 Authors


#include "c47.h"

#pragma GCC diagnostic ignored "-Wunused-parameter"

// The headless testSuite has no keyboard: the key buffer stays empty, and a sleep, a delay and a wait for a key release return at once.

uint32_t calc_state = 0;

int key_empty(void) {
  return 1;
}

int key_push(int k1) {
  return 0;
}

int key_tail(void) {
  return -1;
}

int key_pop(void) {
  return -1;
}

void key_pop_all(void) {
}

void wait_for_key_release(int tout) {
}

void sys_sleep(void) {
}

void sys_delay(uint32_t ms_delay) {
}

uint32_t sys_current_ms(void) {
  return (uint32_t)(g_get_monotonic_time() / 1000);
}

void sys_timer_start(int timer_ix, uint32_t ms_value) {
}

void sys_timer_disable(int timer_ix) {
}

void reset_auto_off(void) {
}

int get_vbat(void) {
  return 3100;
}

void rtc_wakeup_delay(void) {
}

int keyPopForMainLoop(void) {
  return -1;
}

bool_t keyIsHostEvent(int key) {
  return false;
}

void keyDispatchHostEvent(int key) {
}

void keyPushKey(const char *data, bool_t press, uint8_t button) {
}

void keyPushClick(const char *data, uint8_t button) {
}

void keyPushPcEvent(const GdkEventKey *event, bool_t press) {
}

void keyDispatchNow(void) {
}
