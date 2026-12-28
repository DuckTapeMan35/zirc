// Runs zirc on a computer with a pretend Cardputer and IRC server, types some
// keys, and saves pictures of the screen.
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void zig_main(void);

#define WIDTH 240
#define HEIGHT 135

// What gets typed. ^ is up, > is right, ~ waits a second and $ takes a picture.
static const char keys[] =
    "~~~~nice, *that* was quick\n~$"
    "/channels\n~~$`"
    "/wifi\n~$`"
    "@code zig\nconst std = @import(\"std\");\n\npub fn main() void {\n"
    "std.debug.print(\"hi\\n\", .{});\n\b}^^^^>>>>>>$";

static const char channels[] =
    ":irc 322 duck #linux 1893 :\r\n:irc 322 duck #zirc 12 :\r\n:irc 322 duck "
    "#zig 412 :\r\n"
    ":irc 322 duck #nixos 967 :\r\n:irc 322 duck #neovim 731 :\r\n:irc 322 "
    "duck #cardputer 58 :\r\n"
    ":irc 322 duck #rust 604 :\r\n:irc 322 duck #lisp 215 :\r\n:irc 323 duck "
    ":\r\n";

static const char conversation[] =
    ":duck!d@d JOIN #zirc\r\n"
    ":alice!a@a PRIVMSG #zirc :does it do /norg/ and `code`?\r\n"
    ":bob!b@b PRIVMSG #zirc :*yes*, blocks too:\r\n"
    ":bob!b@b PRIVMSG #zirc :@code quill\r\n"
    ":bob!b@b PRIVMSG #zirc :fn end(f: [own<File>, frees]) -> void {\r\n"
    ":bob!b@b PRIVMSG #zirc :    free(f);  // gone\r\n"
    ":bob!b@b PRIVMSG #zirc :}\r\n"
    ":bob!b@b PRIVMSG #zirc :@end\r\n";

// The screen

static uint16_t screen[HEIGHT][WIDTH];

void hw_lcd_init(void) {}

void hw_lcd_draw(int x, int y, int w, int h, const uint16_t *pixels) {
  for (int row = 0; row < h; row++)
    memcpy(&screen[y + row][x], &pixels[row * w], w * sizeof(uint16_t));
}

static void take_picture(void) {
  static int count;
  char name[32];
  snprintf(name, sizeof(name), "screenshot-%d.ppm", ++count);
  FILE *file = fopen(name, "wb");
  if (file == NULL)
    exit(1);
  fprintf(file, "P6 %d %d 255\n", WIDTH, HEIGHT);
  for (int i = 0; i < WIDTH * HEIGHT; i++) {
    uint16_t pixel = __builtin_bswap16(screen[i / WIDTH][i % WIDTH]);
    fputc((pixel >> 11) * 255 / 31, file);
    fputc((pixel >> 5 & 63) * 255 / 63, file);
    fputc((pixel & 31) * 255 / 31, file);
  }
  fclose(file);
}

// The keyboard

static uint64_t now; // in ms

void hw_keys_init(void) {}

static uint64_t press(char key) {
  static const char plain[] =
      "`1234567890-=\b\tqwertyuiop[]\\\1\1asdfghjkl;'\n\1\1\1zxcvbnm,./ ";
  static const char shifted[] =
      "~!@#$%^&*()_+\b\tQWERTYUIOP{}|\1\1ASDFGHJKL:\"\n\1\1\1ZXCVBNM<>? ";
  const uint64_t fn = 1ULL << 28, shift = 1ULL << 29;
  if (key == '^')
    return fn | 1ULL << (strchr(plain, ';') - plain);
  if (key == '>')
    return fn | 1ULL << (strchr(plain, '/') - plain);
  const char *found = strchr(plain, key);
  if (found != NULL)
    return 1ULL << (found - plain);
  return shift | 1ULL << (strchr(shifted, key) - shifted);
}

// zirc asks every 10 ms. A key stays down for three times, then up for two.
uint64_t hw_keys(void) {
  static const char *next = keys;
  static int times;
  if (*next == '\0')
    exit(0);
  if (*next == '$') {
    take_picture();
    next++;
    return 0;
  }
  bool waiting = *next == '~';
  uint64_t down = !waiting && times < 3 ? press(*next) : 0;
  if (++times == (waiting ? 100 : 5)) {
    times = 0;
    next++;
  }
  return down;
}

void hw_delay_ms(uint32_t ms) { now += ms; }
uint64_t hw_time_ms(void) { return now; }

// Battery

int hw_battery_mv(void) { return 3990; }
bool hw_usb_connected(void) { return false; }

// Wi-Fi and settings

static bool wifi_on;

bool hw_net_init(void) { return true; }
void hw_wifi_connect(const char *name, const char *password) { wifi_on = true; }
int hw_wifi_state(void) { return wifi_on ? 2 : 0; }
int hw_wifi_error(void) { return 0; }
void hw_wifi_address(char *out, size_t size) {
  snprintf(out, size, "192.168.1.20");
}

typedef struct {
  char name[33];
  int8_t signal;
  bool locked;
} hw_network;

int hw_wifi_scan(hw_network *out, int max) {
  static const hw_network found[] = {{"home", -48, true},
                                     {"neighbour", -67, true},
                                     {"Free Coffee", -74, false},
                                     {"printer", -81, true}};
  memcpy(out, found, sizeof(found));
  return sizeof(found) / sizeof(found[0]);
}

bool hw_setting_load(const char *key, char *out, size_t size) {
  static const char *settings[][2] = {
      {"nick", "duck"},
      {"wifi_name", "home"},
      {"server", "Libera"},
      {"servers", "Libera irc.libera.chat 6697 tls #zirc"},
  };
  for (size_t i = 0; i < sizeof(settings) / sizeof(settings[0]); i++) {
    if (strcmp(key, settings[i][0]) == 0)
      return snprintf(out, size, "%s", settings[i][1]) < size;
  }
  return false;
}
uint32_t hw_random(void) { return 4; }
bool hw_setting_save(const char *key, const char *value) { return true; }

// The IRC server

static const char *reply = "";
static bool irc_on;

bool hw_irc_connect(const char *address, uint16_t port, bool tls,
                    const uint8_t *trusted) {
  return irc_on = true;
}
void hw_irc_close(void) {}
int hw_irc_state(void) { return irc_on ? 2 : 0; }
int hw_irc_error(void) { return 0; }
void hw_irc_certificate(uint8_t *out) {}

size_t hw_irc_read(char *out, size_t size) {
  size_t len = strlen(reply);
  if (len > size)
    len = size;
  memcpy(out, reply, len);
  reply += len;
  return len;
}

bool hw_irc_write(const char *data, size_t len) {
  if (strncmp(data, "USER", 4) == 0)
    reply = ":irc 001 duck :Welcome\r\n:irc 254 duck 8 :\r\n:irc 266 duck 4892 "
            ":\r\n";
  if (strncmp(data, "JOIN", 4) == 0)
    reply = conversation;
  if (strncmp(data, "LIST", 4) == 0)
    reply = channels;
  return true;
}

int main(void) { zig_main(); }
