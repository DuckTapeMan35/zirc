#include "driver/usb_serial_jtag.h"
#include "esp_adc/adc_cali_scheme.h"
#include "esp_adc/adc_oneshot.h"
#include <stdbool.h>

// Pin 10. It gets half the battery's voltage.
#define BATTERY_CHANNEL ADC_CHANNEL_9

static adc_oneshot_unit_handle_t adc;
static adc_cali_handle_t calibration;

static bool battery_init(void) {
  adc_oneshot_unit_init_cfg_t unit = {.unit_id = ADC_UNIT_1};
  adc_oneshot_chan_cfg_t channel = {.atten = ADC_ATTEN_DB_12,
                                    .bitwidth = ADC_BITWIDTH_12};
  adc_cali_curve_fitting_config_t curve = {
      .unit_id = ADC_UNIT_1,
      .chan = BATTERY_CHANNEL,
      .atten = ADC_ATTEN_DB_12,
      .bitwidth = ADC_BITWIDTH_12,
  };
  return adc_oneshot_new_unit(&unit, &adc) == ESP_OK &&
         adc_oneshot_config_channel(adc, BATTERY_CHANNEL, &channel) == ESP_OK &&
         adc_cali_create_scheme_curve_fitting(&curve, &calibration) == ESP_OK;
}

// The battery's voltage in mV, or 0 if it can't be read.
int hw_battery_mv(void) {
  static bool tried, works;
  if (!tried) {
    tried = true;
    works = battery_init();
  }
  if (!works)
    return 0;

  // One reading jumps around a bit, so take the average.
  int sum = 0;
  for (int i = 0; i < 16; i++) {
    int mv;
    if (adc_oneshot_get_calibrated_result(adc, calibration, BATTERY_CHANNEL,
                                          &mv) != ESP_OK)
      return 0;
    sum += mv;
  }
  return sum / 16 * 2;
}

// Whether a computer is plugged in. It can't see chargers.
bool hw_usb_connected(void) { return usb_serial_jtag_is_connected(); }
