// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors

/**
 * \file c47-gtk.h
 */
#if !defined(C47_GTK_H)
  #define C47_GTK_H

  #include <gtk/gtk.h>
  #include <stdbool.h>

  #if defined(NDEBUG)
    #define BASEPATH "./"
  #else
    #define BASEPATH "../../../"
  #endif

  extern GtkWidget *frmCalc;
  gboolean scriptInjectGtkKey(uint32_t keyval);
  gboolean scriptInjectKeyHeadless(uint32_t keyval);
  gboolean keyPressed(GtkWidget *w, GdkEventKey *event, gpointer data);
  gboolean keyReleased(GtkWidget *w, GdkEventKey *event, gpointer data);

  /**
   * Processes a PC keyboard event on the calculator thread.
   *
   * \param[in] event the key and the modifier state
   * \param[in] press true for a press, false for a release
   * \param[in] busy  true when code that runs pops the event: the calculator keys the event maps to in CM_NORMAL go to the key buffer, and
   *                  nothing else acts
   */
  void     pcKeyHandle(const GdkEventKey *event, bool_t press, bool_t busy);

  /**
   * True in text entry, where a PC key types a character instead of standing for a calculator key.
   */
  bool_t   pcKeyInTextEntry(void);

  /**
   * Starts the thread that runs the calculator code, while GTK keeps the main thread.
   */
  void     guiStartCalcThread(GThreadFunc threadMain, gpointer data);
  void     guiJoinCalcThread (void);

  /**
   * True on the calculator thread while GTK runs in the main thread.
   */
  bool_t   guiOnCalcThread   (void);

  /**
   * Runs fn on the GTK thread and returns when it has finished. Called on the GTK thread, or with no calculator thread, it runs fn at once.
   */
  void     guiRunSync        (void (*fn)(void *), void *data);

  /**
   * True when the GTK thread pushes the keys and the main loop processes them; false when a script pushes and processes them itself. Only then does
   * wait_for_key_release wait for a release.
   */
  void     keyFromGui        (bool_t fromGui);

  /**
   * Pushes the request to close the simulator as a host event: the main loop switches the calculator off, and code that pops it while the
   * calculator is busy takes an EXIT first.
   */
  void     keyPushQuit       (void);

  /**
   * Draws the calc's screen on the PC window widget.
   *
   * \param[in] widget Not used
   * \param[in] cr
   * \param[in] data   Not used
   */
  gboolean drawScreen        (GtkWidget *widget, cairo_t *cr, gpointer data);
  void     copyScreenToClipboard(void);
  void     copyMenuToClipboard  (void);
  void     copyRegisterXImageToClipboard(void);

  /**
   * Decodes one byte of the HP 82240 byte stream into the print-out window.
   * \param[in] c byte sent to the printer
   */
  void printerWindowByte(uint8_t c);

  /**
   * Shows the print-out window, or hides it when it is shown.
   */
  void printerWindowToggle(void);

  /**
   * Shows the print-out window when it is not shown.
   */
  void printerWindowShow(void);

  /**
   * Hides the print-out window when it is shown.
   */
  void printerWindowHide(void);

  /**
   * Returns the 5 dot columns of a character of the HP 82240 font, bit 0 at the top; a code below 32 gives the blank character.
   * \param[in] c character code
   */
  const uint8_t *printerWindowGlyph(uint8_t c);

  /**
   * Decodes one byte of the Martel byte stream into the Martel print-out window (martelWindow.c), on the GTK thread.
   * \param[in] c byte sent to the printer
   */
  void martelWindowByte(uint8_t c);

  /**
   * Shows the Martel print-out window.
   */
  void martelWindowShow(void);

  /**
   * Hides the Martel print-out window when it is shown.
   */
  void martelWindowHide(void);

  /**
   * Shows the Martel print-out window, or hides it when it is shown; Ctrl+P on the simulator when the printer is set to the Martel printer.
   */
  void martelWindowToggle(void);

  /**
   * Returns the UTF-8 characters of the print-out. Graphic ESC columns are excluded.
   */
  const char *printerWindowGetText(void);

  /**
   * Clears the print-out paper and text buffers.
   */
  void printerWindowClear(void);

  /**
   * Writes the paper roll as a 1-bit BMP at one pixel per printer dot.
   * \param[in] path destination file path
   * \return true when the file is written
   */
  bool_t printerWindowWriteBmp(const char *path);

#endif // !C47_GTK_H
