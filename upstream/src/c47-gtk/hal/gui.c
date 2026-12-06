// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The WP43 and C47 Authors

/**
 * \file hal/gui.c
 * The calculator thread and the calls it makes to GTK. GTK runs in the main thread only, so a call from the calculator thread is queued to the main
 * thread, and the calculator thread waits for it to finish. While it waits it changes no calculator state, so the call may take what it needs from there.
 */

#include "c47.h"
#include "c47-gtk.h"

typedef struct {
  void      (*fn)(void *);
  void       *data;
  bool_t      done;
} guiCall_t;

static GThread *calcThread = NULL;
static GMutex   guiCallMutex;
static GCond    guiCallCond;


static gboolean runGuiCall(gpointer callPointer) {
  guiCall_t *call = callPointer;
  call->fn(call->data);
  g_mutex_lock(&guiCallMutex);
  call->done = true;
  g_cond_broadcast(&guiCallCond);
  g_mutex_unlock(&guiCallMutex);
  return G_SOURCE_REMOVE;
}


void guiStartCalcThread(GThreadFunc threadMain, gpointer data) {
  calcThread = g_thread_new("calculator", threadMain, data);
}


void guiJoinCalcThread(void) {
  if(calcThread != NULL) {
    g_thread_join(calcThread);
    calcThread = NULL;
  }
}


bool_t guiOnCalcThread(void) {
  return calcThread != NULL && g_thread_self() == calcThread;
}


void guiRunSync(void (*fn)(void *), void *data) {
  if(!guiOnCalcThread()) {
    fn(data);
    return;
  }
  guiCall_t call = {fn, data, false};
  g_main_context_invoke(NULL, runGuiCall, &call);
  g_mutex_lock(&guiCallMutex);
  while(!call.done) {
    g_cond_wait(&guiCallCond, &guiCallMutex);
  }
  g_mutex_unlock(&guiCallMutex);
}


static void setClipboardText(void *text) {
  GtkClipboard *clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  gtk_clipboard_clear(clipboard);
  gtk_clipboard_set_text(clipboard, "", 0); //JM FOUND TIP TO PROPERLY CLEAR CLIPBOARD: https://stackoverflow.com/questions/2418487/clear-the-system-clipboard-using-the-gtk-lib-in-c/2419673#2419673
  gtk_clipboard_set_text(clipboard, text, -1);
}


void guiSetClipboardText(const char *text) {
  if(headlessMode) {
    return;
  }
  guiRunSync(setClipboardText, (void *)text);
}
