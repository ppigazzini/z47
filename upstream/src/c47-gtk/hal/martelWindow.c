// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors

/********************************************//**
 * \file martelWindow.c
 * The Martel print-out window of the simulator: the bytes of the printer set to the Martel printer (Martel in the printer menu), decoded as a Martel
 * MCP8850B or MCP7850B prints them, on paper of MARTEL_DOTS dots. The buttons are those of the HP 82240 print-out window, Advance, Clear, Copy text
 * and Copy image, and Save PNG writes the print-out to a file. sendByteIR() of print_ir.c sends the bytes here instead of to the HP 82240 print-out
 * window (printerWindow.c) when the printer is set to the Martel printer; the window opens at the first bytes, when the Martel printer is selected and
 * when printing is turned on with the Martel printer.
 * The bytes are those of src/c47/printing/print.c with the Martel printer:
 *   ESC 0 '!' n sets the print mode (setPrintMode()); the mode is taken and has no effect here, as print.c always prints in the default mode;
 *   ESC 0 '*' m n1 n2 and n1 + 256 n2 columns: a bit image; with m 32 or 33 a column is 3 bytes, 24 dots, the most significant bit at the top, as
 *   printLcd() and printGraphic24() send it; with another m a column is 1 byte, and each of its dots is 3 dots high;
 *   ESC n, n 1 to 166: n columns of HP 82240 graphics, bit 0 at the top; ESC 250 to 255 set and clear underline and expanded, as on the HP 82240;
 *   a character 32 to 255 of the HP 82240 font, in a cell of MARTEL_CELL dots; '\n' ends the line. 0x04 prints as the character 1/4 (0xF7), as the
 *   Martel prints it (docs/manual/tex/23-files.tex).
 * A line is MARTEL_LINE dots high. An HP 82240 dot is 2 x 2 dots, so a character of 7 HP 82240 columns and its spacing fill a cell of 16 dots: 24
 * characters a line, the default mode of print.c. The cell size and the place of the HP 82240 dots in the line follow from the bytes of print.c and
 * the 384-dot line of the manual; they are not measured on a Martel printer.
 ***********************************************/

#include "c47.h"
#include "c47-gtk.h"

#if defined(OPTION_IR_PRINTING)

#pragma GCC diagnostic ignored "-Wunused-parameter"

#define MARTEL_DOTS       384           // Dots of a paper line
#define MARTEL_LINE       24            // Dot rows of a print line
#define MARTEL_CELL       16            // Dots of a character cell
#define MARTEL_HP_DOT     2             // Dots of an HP 82240 dot, in each direction
#define MARTEL_HP_TOP     4             // Dot row of the top of an HP 82240 line in a print line
#define MARTEL_MAX_ROWS   200000        // Dot rows kept; the oldest lines go first
#define MARTEL_MARGIN     8             // Pixels of white paper around the print-out in the window
#define MARTEL_QUARTER    0xF7          // The HP 82240 code of the character 1/4
#define MARTEL_MIN_SCALE  0.5           // Screen pixels per dot in the narrowest window
#define MARTEL_WIDTH      (166 * 2 + 2 * 8 + 24)  // Default window width: that of the HP 82240 print-out window, PRT_COLUMNS * PRT_SCALE + 2 * PRT_MARGIN + 24

typedef enum {
  MARTEL_TEXT,
  MARTEL_ESCAPE,
  MARTEL_COMMAND,                       // After ESC 0
  MARTEL_MODE,                          // After ESC 0 '!'
  MARTEL_IMAGE_M,                       // After ESC 0 '*'
  MARTEL_IMAGE_N1,
  MARTEL_IMAGE_N2,
  MARTEL_IMAGE_DATA,
  MARTEL_HP_GRAPHICS                    // After ESC n
} martelState_t;

static martelState_t state;
static GByteArray   *paper;             // MARTEL_DOTS bytes a dot row, 1 for a dark dot
static uint8_t       line[MARTEL_LINE][MARTEL_DOTS];
static int           column;            // The next dot of the line
static bool_t        lineUsed;
static int           imageM, imageColumns, columnBytes, byteCount;
static uint8_t       columnData[3];
static int           hpGraphics;        // HP 82240 graphics columns still to come
static bool_t        expanded, underlined;
static uint8_t       printMode;
static GtkWidget    *martelWindow, *drawing, *scrolled;
static double        martelScale = 1.0;  // Screen pixels per dot: the paper fills the width of the window
static GdkRectangle  martelGeometry = {0, 0, 0, 0};  // x, y: offset from the calculator window; width, height: size; width 0 until the window was hidden once
static GString      *text;              // Characters of the print-out, graphic data excluded

extern const uint16_t hp82240CharMap[256];


static int paperRows(void) {
  return (paper != NULL ? (int)(paper->len / MARTEL_DOTS) : 0) + (lineUsed ? MARTEL_LINE : 0);
}


static void resizeDrawing(void) {
  if(drawing != NULL) {
    gtk_widget_set_size_request(drawing, (int)(MARTEL_DOTS * MARTEL_MIN_SCALE) + 2 * MARTEL_MARGIN, (int)(paperRows() * martelScale) + 2 * MARTEL_MARGIN);
    gtk_widget_queue_draw(drawing);
  }
}


static gboolean scrollToEnd(gpointer unusedData) {
  if(scrolled != NULL) {
    GtkAdjustment *adjustment = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(scrolled));
    gtk_adjustment_set_value(adjustment, gtk_adjustment_get_upper(adjustment) - gtk_adjustment_get_page_size(adjustment));
  }
  return G_SOURCE_REMOVE;
}


static void endLine(void) {
  if(paper == NULL) {
    paper = g_byte_array_new();
  }
  for(int row = 0; row < MARTEL_LINE; row++) {
    g_byte_array_append(paper, line[row], MARTEL_DOTS);
  }
  if(paper->len > (guint)MARTEL_MAX_ROWS * MARTEL_DOTS) {
    g_byte_array_remove_range(paper, 0, paper->len - (guint)MARTEL_MAX_ROWS * MARTEL_DOTS);
  }
  memset(line, 0, sizeof(line));
  column = 0;
  lineUsed = false;
  resizeDrawing();
  g_idle_add(scrollToEnd, NULL);
}


static void makeRoom(int width) {               // A column or a character that does not fit goes to the next line
  if(column + width > MARTEL_DOTS) {
    endLine();
  }
  lineUsed = true;
}


static void setDot(int x, int y) {
  if(x >= 0 && x < MARTEL_DOTS && y >= 0 && y < MARTEL_LINE) {
    line[y][x] = 1;
  }
}


static void hpColumn(uint8_t dots) {            // A column of HP 82240 graphics, bit 0 at the top
  int width = MARTEL_HP_DOT * (expanded ? 2 : 1);

  makeRoom(width);
  for(int bit = 0; bit < 8; bit++) {
    if((dots >> bit) & 1) {
      for(int dx = 0; dx < width; dx++) {
        for(int dy = 0; dy < MARTEL_HP_DOT; dy++) {
          setDot(column + dx, MARTEL_HP_TOP + bit * MARTEL_HP_DOT + dy);
        }
      }
    }
  }
  column += width;
}


static void character(uint8_t c) {
  const uint8_t *glyph = printerWindowGlyph(c);
  uint8_t        spacing = underlined ? 0x80 : 0x00;
  int            cell = MARTEL_CELL * (expanded ? 2 : 1);
  int            end;

  if(text == NULL) {
    text = g_string_new(NULL);
  }
  if(c < 0x80) {
    g_string_append_c(text, (gchar)c);
  }
  else if(hp82240CharMap[c] != 0) {
    g_string_append_unichar(text, hp82240CharMap[c]);
  }
  else {
    g_string_append_c(text, '?');
  }

  makeRoom(cell);
  end = column + cell;
  hpColumn(spacing);
  for(int i = 0; i < 5; i++) {
    hpColumn(glyph[i] | spacing);
  }
  while(column < end) {
    hpColumn(spacing);
  }
}


static void imageColumn(void) {
  makeRoom(1);
  if(columnBytes == 3) {
    for(int i = 0; i < 3; i++) {
      for(int bit = 0; bit < 8; bit++) {
        if((columnData[i] >> (7 - bit)) & 1) {
          setDot(column, i * 8 + bit);
        }
      }
    }
  }
  else {
    for(int bit = 0; bit < 8; bit++) {
      if((columnData[0] >> (7 - bit)) & 1) {
        for(int dy = 0; dy < 3; dy++) {
          setDot(column, bit * 3 + dy);
        }
      }
    }
  }
  column++;
}


static void martelByte(uint8_t c) {
  switch(state) {
    case MARTEL_ESCAPE: {
      state = MARTEL_TEXT;
      if(c == 0) {
        state = MARTEL_COMMAND;
      }
      else if(c == 255) {
        expanded = false;
        underlined = false;
      }
      else if(c == 253 || c == 252) {
        expanded = (c == 253);
      }
      else if(c == 251 || c == 250) {
        underlined = (c == 251);
      }
      else if(c <= 166) {
        hpGraphics = c;
        state = MARTEL_HP_GRAPHICS;
      }
      break;
    }
    case MARTEL_COMMAND: {
      state = (c == '!') ? MARTEL_MODE : (c == '*') ? MARTEL_IMAGE_M : MARTEL_TEXT;
      break;
    }
    case MARTEL_MODE: {
      printMode = c;
      state = MARTEL_TEXT;
      break;
    }
    case MARTEL_IMAGE_M: {
      imageM = c;
      state = MARTEL_IMAGE_N1;
      break;
    }
    case MARTEL_IMAGE_N1: {
      imageColumns = c;
      state = MARTEL_IMAGE_N2;
      break;
    }
    case MARTEL_IMAGE_N2: {
      imageColumns += 256 * c;
      columnBytes = (imageM == 32 || imageM == 33) ? 3 : 1;
      byteCount = 0;
      state = imageColumns > 0 ? MARTEL_IMAGE_DATA : MARTEL_TEXT;
      break;
    }
    case MARTEL_IMAGE_DATA: {
      columnData[byteCount++] = c;
      if(byteCount == columnBytes) {
        imageColumn();
        byteCount = 0;
        if(--imageColumns == 0) {
          state = MARTEL_TEXT;
        }
      }
      break;
    }
    case MARTEL_HP_GRAPHICS: {
      hpColumn(c);
      if(--hpGraphics == 0) {
        state = MARTEL_TEXT;
      }
      break;
    }
    default: {
      if(c == 27) {
        state = MARTEL_ESCAPE;
      }
      else if(c == '\n') {
        if(text != NULL) {
          g_string_append_c(text, '\n');
        }
        endLine();
      }
      else if(c == 0x04) {
        character(MARTEL_QUARTER);
      }
      else if(c >= ' ') {
        character(c);
      }
      break;
    }
  }
}


// The print-out as an image of one pixel a dot, with the line not ended yet
static cairo_surface_t *paperImage(int margin) {
  int rows = paperRows();
  int paperLength = paper != NULL ? (int)(paper->len / MARTEL_DOTS) : 0;
  cairo_surface_t *image = cairo_image_surface_create(CAIRO_FORMAT_RGB24, MARTEL_DOTS + 2 * margin, rows + 2 * margin);
  int stride = cairo_image_surface_get_stride(image) / 4;
  uint32_t *pixels = (uint32_t *)cairo_image_surface_get_data(image);

  cairo_surface_flush(image);
  for(int i = 0; i < stride * (rows + 2 * margin); i++) {
    pixels[i] = 0xFFFFFF;
  }
  for(int y = 0; y < rows; y++) {
    const uint8_t *dots = y < paperLength ? paper->data + (gsize)y * MARTEL_DOTS : line[y - paperLength];
    for(int x = 0; x < MARTEL_DOTS; x++) {
      if(dots[x]) {
        pixels[(y + margin) * stride + x + margin] = 0x000000;
      }
    }
  }
  cairo_surface_mark_dirty(image);
  return image;
}


static gboolean drawPaper(GtkWidget *widget, cairo_t *cr, gpointer unusedData) {  // The paper centred in the window, martelScale screen pixels a dot
  cairo_surface_t *image = paperImage(0);
  const double     left  = (gtk_widget_get_allocated_width(widget) - MARTEL_DOTS * martelScale) / 2;

  cairo_set_source_rgb(cr, 1.0, 1.0, 1.0);
  cairo_paint(cr);
  cairo_translate(cr, left, MARTEL_MARGIN);
  cairo_scale(cr, martelScale, martelScale);
  cairo_set_source_surface(cr, image, 0, 0);
  cairo_pattern_set_filter(cairo_get_source(cr), martelScale == (int)martelScale ? CAIRO_FILTER_NEAREST : CAIRO_FILTER_GOOD);
  cairo_paint(cr);
  cairo_surface_destroy(image);
  return FALSE;
}


static gboolean resizeDrawingIdle(gpointer unusedData) {
  resizeDrawing();
  return G_SOURCE_REMOVE;
}


static void drawingAllocated(GtkWidget *widget, GdkRectangle *allocation, gpointer unusedData) {  // The paper follows the window width, as in the HP 82240 window
  double scale = (double)(allocation->width - 2 * MARTEL_MARGIN) / MARTEL_DOTS;

  if(scale < MARTEL_MIN_SCALE) {
    scale = MARTEL_MIN_SCALE;
  }
  if(scale != martelScale) {
    martelScale = scale;
    g_idle_add(resizeDrawingIdle, NULL);          // The height of the drawing follows the scale; it is not changed inside the allocation
  }
}


static void saveClicked(GtkWidget *widget, gpointer unusedData) {
  GtkWidget *dialog = gtk_file_chooser_dialog_new("Save the Martel print-out as a PNG file", GTK_WINDOW(martelWindow), GTK_FILE_CHOOSER_ACTION_SAVE, "_Cancel",
                                                  GTK_RESPONSE_CANCEL, "_Save", GTK_RESPONSE_ACCEPT, NULL);

  gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(dialog), TRUE);
  gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(dialog), "martel.png");
  if(gtk_dialog_run(GTK_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    char            *path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    cairo_surface_t *image = paperImage(0);
    if(cairo_surface_write_to_png(image, path) != CAIRO_STATUS_SUCCESS) {
      printf("Martel print-out: %s is not written\n", path);
    }
    cairo_surface_destroy(image);
    g_free(path);
  }
  gtk_widget_destroy(dialog);
}


static void clearClicked(GtkWidget *widget, gpointer unusedData) {  // The line in progress and the state of the decoder stay, so a print that arrives goes on
  if(paper != NULL) {
    g_byte_array_set_size(paper, 0);
  }
  if(text != NULL) {
    g_string_truncate(text, 0);
  }
  resizeDrawing();
}


static void advanceClicked(GtkWidget *widget, gpointer unusedData) {
  martelByte('\n');
}


static void copyTextClicked(GtkWidget *widget, gpointer unusedData) {
  gtk_clipboard_set_text(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), text != NULL ? text->str : "", text != NULL ? (gint)text->len : 0);
}


static void copyImageClicked(GtkWidget *widget, gpointer unusedData) {
  cairo_surface_t *image = paperImage(MARTEL_MARGIN);
  GdkPixbuf       *pixbuf = gdk_pixbuf_get_from_surface(image, 0, 0, cairo_image_surface_get_width(image), cairo_image_surface_get_height(image));

  gtk_clipboard_set_image(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), pixbuf);
  g_object_unref(pixbuf);
  cairo_surface_destroy(image);
}


static void saveGeometry(void) {                  // The offset from the calculator window and the size, as in the HP 82240 print-out window; on Wayland the offset is 0
  int calcX, calcY;

  gtk_window_get_position(GTK_WINDOW(frmCalc), &calcX, &calcY);
  gtk_window_get_position(GTK_WINDOW(martelWindow), &martelGeometry.x, &martelGeometry.y);
  martelGeometry.x -= calcX;
  martelGeometry.y -= calcY;
  gtk_window_get_size(GTK_WINDOW(martelWindow), &martelGeometry.width, &martelGeometry.height);
}


static void placeWindow(void) {                   // At the saved offset from the calculator window, or to the right of the calculator window before the first hide
  int calcX, calcY, calcWidth, calcHeight;

  gtk_window_get_position(GTK_WINDOW(frmCalc), &calcX, &calcY);
  if(martelGeometry.width > 0) {
    gtk_window_move(GTK_WINDOW(martelWindow), calcX + martelGeometry.x, calcY + martelGeometry.y);
    gtk_window_resize(GTK_WINDOW(martelWindow), martelGeometry.width, martelGeometry.height);
  }
  else {
    gtk_window_get_size(GTK_WINDOW(frmCalc), &calcWidth, &calcHeight);
    gtk_window_move(GTK_WINDOW(martelWindow), calcX + calcWidth + MARTEL_MARGIN, calcY);
  }
}


static void hideWindow(void) {                    // The keyboard focus goes back to the calculator window, as in the HP 82240 print-out window
  saveGeometry();
  gtk_widget_hide(martelWindow);
  gtk_window_present_with_time(GTK_WINDOW(frmCalc), gtk_get_current_event_time());
}


static gboolean martelKeyPressed(GtkWidget *widget, GdkEventKey *event, gpointer unusedData) {  // The keys of the HP 82240 print-out window
  if(event->state & GDK_CONTROL_MASK) {
    switch(event->keyval) {
      case GDK_KEY_a:
      case GDK_KEY_A: {
        advanceClicked(widget, NULL);
        return TRUE;
      }
      case GDK_KEY_c:
      case GDK_KEY_C: {
        copyTextClicked(widget, NULL);
        return TRUE;
      }
      case GDK_KEY_i:
      case GDK_KEY_I: {
        copyImageClicked(widget, NULL);
        return TRUE;
      }
      case GDK_KEY_l:
      case GDK_KEY_L: {
        clearClicked(widget, NULL);
        return TRUE;
      }
      case GDK_KEY_w:
      case GDK_KEY_W: {
        hideWindow();
        return TRUE;
      }
      default: {
        return FALSE;
      }
    }
  }
  if(event->keyval == GDK_KEY_Escape) {
    hideWindow();
    return TRUE;
  }
  return FALSE;
}


static gboolean martelDeleted(GtkWidget *widget, GdkEvent *event, gpointer unusedData) {
  saveGeometry();
  gtk_widget_hide(widget);                        // Closing the window hides it; the print-out is kept
  return TRUE;
}


void martelWindowShow(void) {
  GtkWidget *box, *row, *button;
  int        calcWidth, calcHeight;

  if(headlessMode) {
    return;
  }
  if(martelWindow != NULL) {
    if(!gtk_widget_get_visible(martelWindow)) {
      placeWindow();
    }
    gtk_window_present(GTK_WINDOW(martelWindow));
    return;
  }
  martelWindow = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_title(GTK_WINDOW(martelWindow), "Martel print-out");
  gtk_window_set_transient_for(GTK_WINDOW(martelWindow), GTK_WINDOW(frmCalc));
  gtk_window_get_size(GTK_WINDOW(frmCalc), &calcWidth, &calcHeight);
  gtk_window_set_default_size(GTK_WINDOW(martelWindow), MARTEL_WIDTH, calcHeight);  // as high as the calculator window
  g_signal_connect(martelWindow, "delete-event", G_CALLBACK(martelDeleted), NULL);
  g_signal_connect(martelWindow, "key-press-event", G_CALLBACK(martelKeyPressed), NULL);
  box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
  gtk_container_add(GTK_CONTAINER(martelWindow), box);
  row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
  gtk_container_set_border_width(GTK_CONTAINER(row), 4);
  button = gtk_button_new_with_label("Advance");
  gtk_widget_set_tooltip_text(button, "Advance the paper by one line (Ctrl+A)");
  g_signal_connect(button, "clicked", G_CALLBACK(advanceClicked), NULL);
  gtk_box_pack_start(GTK_BOX(row), button, FALSE, FALSE, 0);
  button = gtk_button_new_with_label("Clear");
  gtk_widget_set_tooltip_text(button, "Clear the print-out (Ctrl+L)");
  g_signal_connect(button, "clicked", G_CALLBACK(clearClicked), NULL);
  gtk_box_pack_start(GTK_BOX(row), button, FALSE, FALSE, 0);
  button = gtk_button_new_with_label("Copy text");
  gtk_widget_set_tooltip_text(button, "Copy the printed characters to the clipboard (Ctrl+C). Glyphs sent as graphic data are not included.");
  g_signal_connect(button, "clicked", G_CALLBACK(copyTextClicked), NULL);
  gtk_box_pack_start(GTK_BOX(row), button, FALSE, FALSE, 0);
  button = gtk_button_new_with_label("Copy image");
  gtk_widget_set_tooltip_text(button, "Copy the print-out to the clipboard as image (Ctrl+I)");
  g_signal_connect(button, "clicked", G_CALLBACK(copyImageClicked), NULL);
  gtk_box_pack_start(GTK_BOX(row), button, FALSE, FALSE, 0);
  button = gtk_button_new_with_label("Save PNG...");
  gtk_widget_set_tooltip_text(button, "Save the print-out as a PNG file");
  g_signal_connect(button, "clicked", G_CALLBACK(saveClicked), NULL);
  gtk_box_pack_start(GTK_BOX(row), button, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), row, FALSE, FALSE, 4);
  drawing = gtk_drawing_area_new();
  g_signal_connect(drawing, "draw", G_CALLBACK(drawPaper), NULL);
  g_signal_connect(drawing, "size-allocate", G_CALLBACK(drawingAllocated), NULL);
  scrolled = gtk_scrolled_window_new(NULL, NULL);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scrolled), GTK_POLICY_AUTOMATIC, GTK_POLICY_ALWAYS);
  gtk_container_add(GTK_CONTAINER(scrolled), drawing);
  gtk_box_pack_start(GTK_BOX(box), scrolled, TRUE, TRUE, 0);
  resizeDrawing();
  placeWindow();
  gtk_widget_show_all(martelWindow);
}


void martelWindowHide(void) {
  if(martelWindow != NULL && gtk_widget_get_visible(martelWindow)) {
    hideWindow();
  }
}


void martelWindowToggle(void) {
  if(martelWindow != NULL && gtk_widget_get_visible(martelWindow)) {
    hideWindow();
  }
  else {
    martelWindowShow();
  }
}


static void martelBytes(const uint8_t *data, int length) {
  if(martelWindow == NULL || !gtk_widget_get_visible(martelWindow)) {
    martelWindowShow();
  }
  for(int i = 0; i < length; i++) {
    martelByte(data[i]);
  }
  resizeDrawing();
}


static void martelByteGui(void *byte) {
  const uint8_t c = (uint8_t)GPOINTER_TO_UINT(byte);

  martelBytes(&c, 1);
}


// The window is GTK's, so a byte from the calculator thread is decoded on the GTK thread, as printerWindowByte() does
void martelWindowByte(uint8_t c) {
  guiRunSync(martelByteGui, GUINT_TO_POINTER(c));
}

#else  // !OPTION_IR_PRINTING

void martelWindowShow(void) {
}

void martelWindowHide(void) {
}

void martelWindowToggle(void) {
}

void martelWindowByte(uint8_t c) {
}

#endif  // OPTION_IR_PRINTING
