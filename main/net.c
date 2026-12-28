#include "esp_event.h"
#include "esp_netif.h"
#include "esp_random.h"
#include "esp_wifi.h"
#include "nvs.h"
#include "nvs_flash.h"
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

void hw_delay_ms(uint32_t ms);

typedef struct {
  char name[33];
  int8_t signal;
  bool locked;
} hw_network;

enum { WIFI_OFF, WIFI_CONNECTING, WIFI_CONNECTED };

static volatile int wifi_state = WIFI_OFF;
static volatile int wifi_error; // why the last try failed
static volatile bool wifi_wanted;
static volatile bool wifi_leaving; // we asked for the next disconnect
static esp_netif_ip_info_t wifi_ip;

static void on_wifi(void *arg, esp_event_base_t base, int32_t id, void *data) {
  if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
    wifi_ip = ((ip_event_got_ip_t *)data)->ip_info;
    wifi_error = 0;
    wifi_state = WIFI_CONNECTED;
  } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
    if (!wifi_leaving)
      wifi_error = ((wifi_event_sta_disconnected_t *)data)->reason;
    wifi_leaving = false;
    wifi_state = wifi_wanted ? WIFI_CONNECTING : WIFI_OFF;
    if (wifi_wanted)
      esp_wifi_connect();
  }
}

// Returns false if settings can't be saved. Launcher keeps its settings in the
// same place, so never erase it to fix that.
bool hw_net_init(void) {
  bool settings = nvs_flash_init() == ESP_OK;

  ESP_ERROR_CHECK(esp_netif_init());
  ESP_ERROR_CHECK(esp_event_loop_create_default());
  esp_netif_create_default_wifi_sta();
  ESP_ERROR_CHECK(
      esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID, on_wifi, NULL));
  ESP_ERROR_CHECK(
      esp_event_handler_register(IP_EVENT, IP_EVENT_STA_GOT_IP, on_wifi, NULL));

  wifi_init_config_t config = WIFI_INIT_CONFIG_DEFAULT();
  config.nvs_enable = settings;
  ESP_ERROR_CHECK(esp_wifi_init(&config));
  ESP_ERROR_CHECK(esp_wifi_set_storage(WIFI_STORAGE_RAM));
  ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
  ESP_ERROR_CHECK(esp_wifi_start());
  return settings;
}

// Some calls are refused until the last connection has really ended.
#define RETRY_WHILE_BUSY(result, call)                                         \
  for (int tries = 0; (result = (call)) == ESP_ERR_WIFI_STATE && tries < 20;   \
       tries++)                                                                \
  hw_delay_ms(100)

static void wifi_leave(void) {
  wifi_wanted = false;
  if (wifi_state != WIFI_OFF) {
    wifi_leaving = true;
    esp_wifi_disconnect();
  }
}

void hw_wifi_connect(const char *name, const char *password) {
  wifi_leave();

  wifi_config_t config = {0};
  memcpy(config.sta.ssid, name, strnlen(name, sizeof(config.sta.ssid)));
  memcpy(config.sta.password, password,
         strnlen(password, sizeof(config.sta.password)));
  esp_err_t result;
  RETRY_WHILE_BUSY(result, esp_wifi_set_config(WIFI_IF_STA, &config));

  wifi_error = 0;
  wifi_wanted = true;
  wifi_state = WIFI_CONNECTING;
  esp_wifi_connect();
}

int hw_wifi_state(void) { return wifi_state; }
int hw_wifi_error(void) { return wifi_error; }
void hw_wifi_address(char *out, size_t size) {
  snprintf(out, size, IPSTR, IP2STR(&wifi_ip.ip));
}

// Finds the networks nearby, strongest first. Takes a few seconds.
int hw_wifi_scan(hw_network *out, int max) {
  bool wanted = wifi_wanted;
  // It can't look around while it's still trying to connect.
  if (wifi_state == WIFI_CONNECTING)
    wifi_leave();

  static wifi_ap_record_t found[20];
  uint16_t count = 20;
  esp_err_t result;
  RETRY_WHILE_BUSY(result, esp_wifi_scan_start(NULL, true));
  if (result != ESP_OK ||
      esp_wifi_scan_get_ap_records(&count, found) != ESP_OK) {
    count = 0;
  }
  if (wanted && !wifi_wanted) {
    wifi_wanted = true;
    wifi_state = WIFI_CONNECTING;
    esp_wifi_connect();
  }

  int total = 0;
  for (int i = 0; i < count && total < max; i++) {
    hw_network *network = &out[total++];
    strlcpy(network->name, (char *)found[i].ssid, sizeof(network->name));
    network->signal = found[i].rssi;
    network->locked = found[i].authmode != WIFI_AUTH_OPEN;
  }
  return total;
}

bool hw_setting_load(const char *key, char *out, size_t size) {
  nvs_handle_t settings;
  if (nvs_open("zirc", NVS_READONLY, &settings) != ESP_OK)
    return false;
  bool ok = nvs_get_str(settings, key, out, &size) == ESP_OK;
  nvs_close(settings);
  return ok;
}

bool hw_setting_save(const char *key, const char *value) {
  nvs_handle_t settings;
  if (nvs_open("zirc", NVS_READWRITE, &settings) != ESP_OK)
    return false;
  bool ok = nvs_set_str(settings, key, value) == ESP_OK &&
            nvs_commit(settings) == ESP_OK;
  nvs_close(settings);
  return ok;
}

uint32_t hw_random(void) { return esp_random(); }
