#include "driver/gpio.h"
#include "driver/spi_master.h"
#include "esp_err.h"
#include "esp_lcd_panel_io.h"
#include "esp_lcd_panel_ops.h"
#include "esp_lcd_panel_vendor.h"
#include "esp_rom_sys.h"
#include "esp_sleep.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "hal/usb_serial_jtag_ll.h"
#include <stdint.h>

#define LCD_RST 33
#define LCD_DC 34
#define LCD_MOSI 35
#define LCD_SCLK 36
#define LCD_CS 37
#define LCD_BACKLIGHT 38
#define LCD_WIDTH 240
#define LCD_HEIGHT 135

static esp_lcd_panel_handle_t panel;
static SemaphoreHandle_t lcd_done;

void zig_main(void);

void hw_delay_ms(uint32_t ms) { vTaskDelay(pdMS_TO_TICKS(ms)); }

static bool on_lcd_done(esp_lcd_panel_io_handle_t io,
                        esp_lcd_panel_io_event_data_t *event, void *user) {
  BaseType_t woken = pdFALSE;
  xSemaphoreGiveFromISR(lcd_done, &woken);
  return woken == pdTRUE;
}

void hw_lcd_init(void) {
  lcd_done = xSemaphoreCreateBinary();

  spi_bus_config_t bus = {
      .sclk_io_num = LCD_SCLK,
      .mosi_io_num = LCD_MOSI,
      .miso_io_num = -1,
      .quadwp_io_num = -1,
      .quadhd_io_num = -1,
      .max_transfer_sz = LCD_WIDTH * LCD_HEIGHT * sizeof(uint16_t),
  };
  ESP_ERROR_CHECK(spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO));

  esp_lcd_panel_io_handle_t io;
  esp_lcd_panel_io_spi_config_t io_config = {
      .cs_gpio_num = LCD_CS,
      .dc_gpio_num = LCD_DC,
      .pclk_hz = 40 * 1000 * 1000,
      .trans_queue_depth = 4,
      .on_color_trans_done = on_lcd_done,
      .lcd_cmd_bits = 8,
      .lcd_param_bits = 8,
  };
  ESP_ERROR_CHECK(esp_lcd_new_panel_io_spi(SPI2_HOST, &io_config, &io));

  esp_lcd_panel_dev_config_t panel_config = {
      .reset_gpio_num = LCD_RST,
      .rgb_ele_order = LCD_RGB_ELEMENT_ORDER_RGB,
      .bits_per_pixel = 16,
  };
  ESP_ERROR_CHECK(esp_lcd_new_panel_st7789(io, &panel_config, &panel));

  ESP_ERROR_CHECK(esp_lcd_panel_reset(panel));
  ESP_ERROR_CHECK(esp_lcd_panel_init(panel));
  ESP_ERROR_CHECK(esp_lcd_panel_invert_color(panel, true));
  // The panel is really 135x240, mounted sideways inside a bigger controller.
  ESP_ERROR_CHECK(esp_lcd_panel_swap_xy(panel, true));
  ESP_ERROR_CHECK(esp_lcd_panel_mirror(panel, true, false));
  ESP_ERROR_CHECK(esp_lcd_panel_set_gap(panel, 40, 53));
  ESP_ERROR_CHECK(esp_lcd_panel_disp_on_off(panel, true));

  gpio_set_direction(LCD_BACKLIGHT, GPIO_MODE_OUTPUT);
  gpio_set_level(LCD_BACKLIGHT, 1);
}

// Draws a block of pixels, and returns once they've been sent.
void hw_lcd_draw(int x, int y, int w, int h, const uint16_t *pixels) {
  ESP_ERROR_CHECK(esp_lcd_panel_draw_bitmap(panel, x, y, x + w, y + h, pixels));
  xSemaphoreTake(lcd_done, portMAX_DELAY);
}

// The keyboard is a grid: a 3-bit number picks one of 8 lines, and 7 pins
// read which keys on that line are down.
static const int key_select[] = {8, 9, 11};
static const int key_read[] = {13, 15, 3, 4, 5, 6, 7};

void hw_keys_init(void) {
  for (int i = 0; i < 3; i++) {
    gpio_reset_pin(key_select[i]);
    gpio_set_direction(key_select[i], GPIO_MODE_OUTPUT);
  }
  for (int i = 0; i < 7; i++) {
    gpio_reset_pin(key_read[i]);
    gpio_set_direction(key_read[i], GPIO_MODE_INPUT);
    gpio_set_pull_mode(key_read[i], GPIO_PULLUP_ONLY);
  }
}

// The keys that are down now: one bit each, 14 per row from the top left.
uint64_t hw_keys(void) {
  uint64_t keys = 0;
  for (int line = 0; line < 8; line++) {
    for (int i = 0; i < 3; i++)
      gpio_set_level(key_select[i], line >> i & 1);
    esp_rom_delay_us(5);

    int row = 3 - line % 4;
    for (int i = 0; i < 7; i++) {
      int col = i * 2 + (line < 4);
      if (gpio_get_level(key_read[i]) == 0)
        keys |= 1ULL << (row * 14 + col);
    }
  }
  return keys;
}

// Sending an L over USB opens Launcher, so a new version can be installed.
// Launcher only starts after power-on or deep sleep, so sleep for a moment.
static void usb_task(void *arg) {
  while (true) {
    uint8_t byte;
    if (usb_serial_jtag_ll_read_rxfifo(&byte, 1) == 1 && byte == 'L') {
      esp_deep_sleep(1000);
    }
    vTaskDelay(pdMS_TO_TICKS(50));
  }
}

void app_main(void) {
  xTaskCreate(usb_task, "usb", 4096, NULL, 1, NULL);
  zig_main();
}
