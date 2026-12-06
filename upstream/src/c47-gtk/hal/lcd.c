// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The WP43 and C47 Authors


#include "c47.h"
#include "c47-gtk.h"

#if defined(PC_BUILD) && defined(HAVE_DLADDR)
void print_caller(const char *format, ...) {
  void *cs[64];
  va_list ap;

  backtrace(cs, 64);
  Dl_info infoA, infoB;
  dladdr(cs[1], &infoA);
  dladdr(cs[2], &infoB);
  printf("%s%s%s called from: %s%-30s%s", COLOR_CYAN, infoA.dli_sname, COLOR_DEFAULT, COLOR_BLUE, infoB.dli_sname, COLOR_DEFAULT);

  if(format != NULL) {
    printf("| ");
    va_start(ap, format);
    vprintf(format, ap);
    va_end(ap);
  }
  printf("\n");

}
#endif //PC_BUILD && HAVE_DLADDR

uint8_t *lcd_line_addr(int row) {
  if(row < 0 || row >= SCREEN_HEIGHT) {
    char tmp[1000];
    sprintf(tmp, "row = %" PRIi32 ", it should be >= 0 and < %" PRIi32 "!\n", (int32_t)row, (int32_t)SCREEN_HEIGHT);
    abortf(tmp);
  }

  lcd_buffer[52 * (row)] = 1u;
  return lcd_buffer + row * 52 + 2;
}


static GMutex screenMutex;                      // guards screenData, which the calculator thread writes and the GTK thread paints from
static int    damageTop    = SCREEN_HEIGHT;     // the band of GTK rows written since the last redraw request
static int    damageBottom = -1;
static bool_t redrawQueued = false;
static int    bufCleared   = 0;


bool_t lcd_buffer_pixel_on(uint32_t x, uint32_t y) {
  if(x >= SCREEN_WIDTH || y >= SCREEN_HEIGHT) {
    return false;
  }
  return screenData[(y + 1) * screenStride - SCREEN_WIDTH + x] == ON_PIXEL;   // the surface LCD_write_line writes, so a capture takes an overlay too, not
}                                                                             //   only what the composition left in lcd_buffer


static gboolean queueScreenDraw(gpointer unusedData) {
  g_mutex_lock(&screenMutex);
  const int top    = damageTop;
  const int bottom = damageBottom;
  damageTop    = SCREEN_HEIGHT;
  damageBottom = -1;
  redrawQueued = false;
  g_mutex_unlock(&screenMutex);
  if(screen != NULL && bottom >= top) {
    gtk_widget_queue_draw_area(screen, 0, top * BIG_SCREEN_COEF, SCREEN_WIDTH * BIG_SCREEN_COEF, (bottom - top + 1) * BIG_SCREEN_COEF);
  }
  return G_SOURCE_REMOVE;
}


void LCD_write_line(uint8_t *line_buf) {
  if(line_buf[1] >= SCREEN_HEIGHT) {
    char tmp[1000];
    sprintf(tmp, "line_buf[1] = %" PRIu8 ", it should be >= 0 and < %" PRIi32 "!\n", line_buf[1], (int32_t)SCREEN_HEIGHT);
    abortf(tmp);
  }

  // adapting data in lcd_buffer for GTK and write to the LCD widget
  int i, j, row=line_buf[1];
  uint8_t tmpChar;
  uint32_t *lineStart = screenData + (SCREEN_HEIGHT - row) * screenStride - 1;
  g_mutex_lock(&screenMutex);
  for(i=0; i<50; i++) {
    tmpChar = line_buf[i+2];
    for(j=0; j<8; j++) {
      *(lineStart - i * 8 - j) = (tmpChar>>j&1u) ? OFF_PIXEL : ON_PIXEL;
    }
  }
  line_buf[0] = 0u; // Mark updated
  const int gtkRow = SCREEN_HEIGHT - row - 1;
  damageTop    = min(damageTop, gtkRow);
  damageBottom = max(damageBottom, gtkRow);
  const bool_t queue = !redrawQueued && !headlessMode && screen != NULL;
  if(queue) {
    redrawQueued = true;
  }
  g_mutex_unlock(&screenMutex);
  if(queue) {
    g_idle_add_full(GDK_PRIORITY_REDRAW - 1, queueScreenDraw, NULL, NULL);    // GTK draws on the main thread
  }
}


gboolean drawScreen(GtkWidget *widget, cairo_t *cr, gpointer data) {
  if(headlessMode) return FALSE;
  cairo_surface_t *imageSurface;

  g_mutex_lock(&screenMutex);
  imageSurface = cairo_image_surface_create_for_data((unsigned char *)screenData, CAIRO_FORMAT_RGB24, SCREEN_WIDTH, SCREEN_HEIGHT, screenStride * 4);
  #if (BIG_SCREEN_COEF != 1)
    cairo_scale(cr, BIG_SCREEN_COEF, BIG_SCREEN_COEF);
  #endif // BIG_SCREEN_COEF != 1
  cairo_set_source_surface(cr, imageSurface, 0, 0);
  cairo_surface_mark_dirty(imageSurface);
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_FAST);  // Quartz antialiases GOOD at device scale, so a 1 px damage strip covers its row only in part.
  cairo_paint(cr);
  cairo_surface_destroy(imageSurface);
  g_mutex_unlock(&screenMutex);

  return FALSE;
}


typedef struct {
  int first;
  int count;
} screenBand_t;


// Puts a band of screen rows on the clipboard as an image
static void copyScreenBandToClipboard(void *screenBand) {
  const screenBand_t *band = screenBand;
  GtkClipboard *clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  gtk_clipboard_clear(clipboard);
  gtk_clipboard_set_text(clipboard, "", 0); //JM FOUND TIP TO PROPERLY CLEAR CLIPBOARD: https://stackoverflow.com/questions/2418487/clear-the-system-clipboard-using-the-gtk-lib-in-c/2419673#2419673

  g_mutex_lock(&screenMutex);
  cairo_surface_t *imageSurface = cairo_image_surface_create_for_data((unsigned char *)screenData, CAIRO_FORMAT_RGB24, SCREEN_WIDTH, SCREEN_HEIGHT, screenStride * 4);
  GdkPixbuf *pixbuf = gdk_pixbuf_get_from_surface(imageSurface, 0, band->first, SCREEN_WIDTH, band->count);
  cairo_surface_destroy(imageSurface);
  g_mutex_unlock(&screenMutex);
  gtk_clipboard_set_image(clipboard, pixbuf);
  g_object_unref(pixbuf);
}


void copyScreenToClipboard(void) {
  screenBand_t band = {0, SCREEN_HEIGHT};
  guiRunSync(copyScreenBandToClipboard, &band);
}


void copyMenuToClipboard(void) {
  screenBand_t band = {170, SCREEN_HEIGHT - 170};
  if(!SNAP_MENUS_OK) {
    return;
  }
  guiRunSync(copyScreenBandToClipboard, &band);
}


// The X register band to the clipboard, the bold numericFont band fnSNAPX writes to disk. BOLD is forced, the band repainted, grabbed, and the flag put back.
void copyRegisterXImageToClipboard(void) {
  const bool_t boldWasSet = getSystemFlag(FLAG_BOLD);
  screenBand_t band = {Y_POSITION_OF_REGISTER_X_LINE - (getRegisterDataType(REGISTER_X) == dtString ? 0 : 3), Y_POSITION_OF_MENU_TOP - Y_POSITION_OF_REGISTER_X_LINE};

  if(!SNAP_REGISTERS_OK) {
    return;
  }
  setSystemFlag(FLAG_BOLD);
  screenUpdatingMode = SCRUPD_AUTO;
  refreshScreen(165);
  lcd_refresh();                                // the grab takes screenData, which gets the bold line when it is pushed
  guiRunSync(copyScreenBandToClipboard, &band);
  if(!boldWasSet) {
    clearSystemFlag(FLAG_BOLD);
    screenUpdatingMode = SCRUPD_AUTO;           // force a full repaint, else the X line stays bold on screen
    refreshScreen(166);
  }
}


void lcd_clear_buf(void) {
  for(uint8_t row = 0; row < SCREEN_HEIGHT; row++) {
    uint8_t *line_buf = lcd_buffer + 52 * row;
    for(uint8_t c = 2; c < 52; c++) {
      line_buf[c] = 255u;
    }
    line_buf[1] = SCREEN_HEIGHT - row - 1;
    line_buf[0] = 1u;
    LCD_write_line(line_buf);
  }
}

void lcd_refresh(void) {
  for(uint8_t row = 0; row < SCREEN_HEIGHT; row++) {
    if(lcd_buffer[52 * row]) { // check dirty flag byte for line
      LCD_write_line(&lcd_buffer[52 * row]);
    }
  }
}


void lcd_refresh_dma(void) {
  lcd_refresh();
}


void lcd_refresh_wait(void) {
  lcd_refresh();
}


void lcd_forced_refresh(void) {
  for(uint8_t row = 0; row < SCREEN_HEIGHT; row++) {
    LCD_write_line(&lcd_buffer[52 * row]);
  }
}


void LCD_power_on(void) {
}


void LCD_power_off(int clear) {
  backToDMCP = true;                    // the simulator closes when the calculator switches off
}


void draw_power_off_image(int allow_errors) {
}


void lcd_set_buf_cleared(int val) {
  bufCleared = val;
}


int lcd_get_buf_cleared(void) {
  return bufCleared;
}

void lcd_refresh_lines(uint8_t ln, uint8_t cnt){
  if(ln + cnt >= SCREEN_HEIGHT) {
    char tmp[1000];
    sprintf(tmp, "ln + cnt = %" PRIu8 " + %" PRIu8 " = %" PRIu8 ", it should be >= 0 and < %" PRIi32 "!\n", ln, cnt, ln+cnt, (int32_t)SCREEN_HEIGHT);
    abortf(tmp);
  }

  // no dirty line check
  for(uint8_t row = ln; row < ln + cnt; row++) {
    LCD_write_line(&lcd_buffer[52 * row]);
  }
}


int create_screenshot(int report_error) {
  fnScreenDump(0);
  return 0;
}



void bitblt24(uint32_t x, uint32_t dx, uint32_t y, uint32_t val, int blt_op, int fill ) {
  if(dx < 1 || dx > 24) {
    return;
  }

  if(x >= SCREEN_WIDTH || x + dx > SCREEN_WIDTH) {
    printf("In function bitblt24: xmin=%" PRIu32 " xmax=%" PRIu32 ", y=%" PRIu32 " dx=%" PRIu32 " val=0x%x blt_op=%d fill=%d\n",
                                       x,               x+dx-1,        y,             dx,               val,      blt_op, fill);
    return;
  }
  x = SCREEN_WIDTH - dx - x;

  const uint32_t byte_i   = x >> 3;
  const uint32_t bit_off  = x & 7u;

  const uint32_t lowmask  = (1u << dx) - 1u;
  const uint32_t bytes_needed = (bit_off + dx + 7) / 8;  // Actual bytes to write (1-4), prevents overflow at line end

  const uint32_t srcbits = (val & lowmask) << bit_off;
  const uint32_t fillbits = (fill == BLT_SET) ? lowmask << bit_off : 0u;  // BLT_SET: the dx columns are cleared before BLT_OR and set before BLT_ANDN
  uint8_t srcbytes[4] = {
    (uint8_t)(srcbits >> 0),
    (uint8_t)(srcbits >> 8),
    (uint8_t)(srcbits >> 16),
    (uint8_t)(srcbits >> 24),
  };
  uint8_t fillbytes[4] = {
    (uint8_t)(fillbits >> 0),
    (uint8_t)(fillbits >> 8),
    (uint8_t)(fillbits >> 16),
    (uint8_t)(fillbits >> 24),
  };
  uint8_t *j = &lcd_buffer[y * (LCD_LINE_SIZE + 2) + byte_i + 2];
  switch(blt_op) {
    case BLT_OR:   for(uint32_t i = 0; i < bytes_needed; i++) {
                     j[i] = (j[i] | fillbytes[i]) & ~srcbytes[i];
                   }
                   break;

    case BLT_XOR:  for(uint32_t i = 0; i < bytes_needed; i++) {
                     j[i] ^=  srcbytes[i];
                   }
                   break;

    case BLT_ANDN: for(uint32_t i = 0; i < bytes_needed; i++) {
                     j[i] = (j[i] & ~fillbytes[i]) | srcbytes[i];
                   }
                   break;

    default:       return;
  }
  lcd_buffer[y * (LCD_LINE_SIZE + 2)] = 1u; // Mark line dirty
}


int16_t clearScreenCounter = 0;                       //JM ClearScreen Test
void lcd_fill_rect(uint32_t x, uint32_t y, uint32_t dx, uint32_t dy, int val) {
  uint32_t line, col, cols, endX = x + dx, endY = y + dy;

  if(x == 0 && y == 0 && dx == SCREEN_WIDTH && dy == SCREEN_HEIGHT) {  //JMTOCHECK is this needed?
    #if defined(MONITOR_CLRSCR)
      printf("   >>> screen.c: clearScreen: calcmode=%u clearScreenCounter=%d\n", calcMode, clearScreenCounter++);    //JMYY ClearScreen Test  #endif
    #endif
    // clear_ul(); //JMUL
  }

  if(endX > SCREEN_WIDTH || endY > SCREEN_HEIGHT) {
    #if defined(MONITOR_CLRSCR)
      printf("In function lcd_fill_rect: x=%u, y=%u, dx=%u, dy=%u, val=%d outside the screen!\n", x, y, dx, dy, val);
                                    #if defined(ANALYSE_REFRESH)
                                      print_caller(NULL);
                                    #endif //ANALYSE_REFRESH
    #endif
    return;
  }
  int blt_op = val ? BLT_OR : BLT_ANDN;
  for(col = x; col < endX; col += 24) {
    cols = min(24, endX - col);
    for(line = y; line < endY; line++) {
      bitblt24(col, cols, line, 0xFFFFFF, blt_op, BLT_NONE);
    }
  }

  #if defined(DEBUGCLEARS)
    plotrect(x, y, x+dx, y+dy);
  #endif // DEBUGCLEARS
}
