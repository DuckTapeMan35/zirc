#include "esp_crt_bundle.h"
#include "esp_timer.h"
#include "esp_tls.h"
#include "freertos/FreeRTOS.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"
#include "mbedtls/sha256.h"
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

enum { IRC_OFF, IRC_CONNECTING, IRC_CONNECTED };
enum {
  IRC_OK,
  IRC_NO_ADDRESS,
  IRC_NO_ANSWER,
  IRC_BAD_CERTIFICATE,
  IRC_TLS_FAILED,
  IRC_CLOSED
};

static volatile int irc_state = IRC_OFF;
static volatile int irc_error; // why it's off
static volatile bool irc_wanted;
static TaskHandle_t irc_task;
static StreamBufferHandle_t received, to_send;

static char irc_address[65];
static uint16_t irc_port;
static bool irc_use_tls;
// SHA-256 fingerprints: the one you trust, if any, and the last one refused.
static bool irc_has_trusted;
static uint8_t irc_trusted[32];
static uint8_t irc_refused[32];

static int (*check_company)(void *, mbedtls_x509_crt *, int, uint32_t *);
static bool vouched_for; // whether every certificate so far was fine

// Gets each certificate from the server, and its own (depth 0) last.
static int check_certificate(void *arg, mbedtls_x509_crt *certificate,
                             int depth, uint32_t *flags) {
  if (check_company(arg, certificate, depth, flags) != 0 || *flags != 0)
    vouched_for = false;
  if (vouched_for)
    return 0;

  if (depth == 0) {
    mbedtls_sha256(certificate->raw.p, certificate->raw.len, irc_refused, 0);
    if (!irc_has_trusted || memcmp(irc_refused, irc_trusted, 32) != 0)
      return MBEDTLS_ERR_X509_CERT_VERIFY_FAILED;
  }
  *flags = 0; // the server's own certificate decides
  return 0;
}

static esp_err_t use_certificates(void *config) {
  esp_err_t error = esp_crt_bundle_attach(config);
  if (error != ESP_OK)
    return error;
  mbedtls_ssl_config *tls = config;
  check_company = tls->MBEDTLS_PRIVATE(f_vrfy);
  vouched_for = true;
  mbedtls_ssl_conf_verify(tls, check_certificate, NULL);
  return ESP_OK;
}

uint64_t hw_time_ms(void) { return esp_timer_get_time() / 1000; }

static int connect_error(esp_tls_t *tls) {
  esp_tls_error_handle_t errors;
  int code = 0, flags = 0;
  esp_tls_get_error_handle(tls, &errors);
  esp_err_t error = esp_tls_get_and_clear_last_error(errors, &code, &flags);
  if (flags != 0 || code == -MBEDTLS_ERR_X509_CERT_VERIFY_FAILED ||
      code == -MBEDTLS_ERR_X509_FATAL_ERROR)
    return IRC_BAD_CERTIFICATE;
  if (error == ESP_ERR_ESP_TLS_CANNOT_RESOLVE_HOSTNAME)
    return IRC_NO_ADDRESS;
  return code != 0 ? IRC_TLS_FAILED : IRC_NO_ANSWER;
}

static bool would_block(ssize_t result) {
  if (irc_use_tls)
    return result == ESP_TLS_ERR_SSL_WANT_READ ||
           result == ESP_TLS_ERR_SSL_WANT_WRITE;
  return result < 0 && (errno == EAGAIN || errno == EWOULDBLOCK);
}

// Sends what's waiting. Returns false if the connection is gone.
static bool send_waiting(esp_tls_t *tls) {
  static char buffer[512];
  size_t len;
  while ((len = xStreamBufferReceive(to_send, buffer, sizeof(buffer), 0)) > 0) {
    size_t sent = 0;
    for (int tries = 0; sent < len;) {
      ssize_t result = esp_tls_conn_write(tls, buffer + sent, len - sent);
      if (result > 0) {
        sent += result;
      } else if (would_block(result) && ++tries < 500) {
        vTaskDelay(pdMS_TO_TICKS(20));
      } else {
        return false;
      }
    }
  }
  return true;
}

static void talk(esp_tls_t *tls) {
  static char buffer[512];
  while (send_waiting(tls) && irc_wanted) {
    ssize_t len = esp_tls_conn_read(tls, buffer, sizeof(buffer));
    if (len > 0) {
      size_t passed = 0;
      while (passed < len && irc_wanted) {
        passed += xStreamBufferSend(received, buffer + passed, len - passed,
                                    pdMS_TO_TICKS(100));
      }
    } else if (would_block(len)) {
      vTaskDelay(pdMS_TO_TICKS(20));
    } else {
      return;
    }
  }
}

// Connecting and TLS take a while, so they get a task of their own.
static void run_irc(void *arg) {
  while (true) {
    ulTaskNotifyTake(pdTRUE, portMAX_DELAY);

    esp_tls_cfg_t config = {
        .crt_bundle_attach = use_certificates,
        .is_plain_tcp = !irc_use_tls,
        .timeout_ms = 15000,
    };
    int error = IRC_NO_ANSWER;
    esp_tls_t *tls = esp_tls_init();
    if (tls != NULL) {
      if (esp_tls_conn_new_sync(irc_address, strlen(irc_address), irc_port,
                                &config, tls) == 1) {
        int socket;
        esp_tls_get_conn_sockfd(tls, &socket);
        fcntl(socket, F_SETFL, fcntl(socket, F_GETFL, 0) | O_NONBLOCK);
        irc_state = IRC_CONNECTED;
        talk(tls);
        error = IRC_CLOSED;
      } else {
        error = connect_error(tls);
      }
      esp_tls_conn_destroy(tls);
    }
    irc_error = error;
    irc_state = IRC_OFF;
  }
}

// `trusted` is a fingerprint to accept, or NULL.
bool hw_irc_connect(const char *address, uint16_t port, bool tls,
                    const uint8_t *trusted) {
  if (irc_task == NULL) {
    if (received == NULL)
      received = xStreamBufferCreate(4096, 1);
    if (to_send == NULL)
      to_send = xStreamBufferCreate(2048, 1);
    if (received == NULL || to_send == NULL ||
        xTaskCreate(run_irc, "irc", 8192, NULL, 2, &irc_task) != pdPASS)
      return false;
  }
  xStreamBufferReset(received);
  xStreamBufferReset(to_send);
  strlcpy(irc_address, address, sizeof(irc_address));
  irc_port = port;
  irc_use_tls = tls;
  irc_has_trusted = trusted != NULL;
  if (trusted != NULL)
    memcpy(irc_trusted, trusted, 32);
  irc_wanted = true;
  irc_state = IRC_CONNECTING;
  xTaskNotifyGive(irc_task);
  return true;
}

// Sends what's still waiting, then disconnects.
void hw_irc_close(void) { irc_wanted = false; }

int hw_irc_state(void) { return irc_state; }
int hw_irc_error(void) { return irc_error; }
void hw_irc_certificate(uint8_t *out) { memcpy(out, irc_refused, 32); }

size_t hw_irc_read(char *out, size_t size) {
  return received == NULL ? 0 : xStreamBufferReceive(received, out, size, 0);
}

// Sends all of it, or none if there's no room.
bool hw_irc_write(const char *data, size_t len) {
  if (to_send == NULL || xStreamBufferSpacesAvailable(to_send) < len)
    return false;
  return xStreamBufferSend(to_send, data, len, 0) == len;
}
