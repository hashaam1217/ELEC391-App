#include <string.h>
#include "nvs_flash.h"
#include "esp_log.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_hs.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

static uint8_t addr_type;

static int chr_cb(uint16_t c, uint16_t a, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    if (ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR)
        return os_mbuf_append(ctxt->om, "read successful", 15);
    ESP_LOGI("ble", "write %u bytes", OS_MBUF_PKTLEN(ctxt->om));
    return 0;
}

static const struct ble_gatt_svc_def svcs[] = {
    { .type = BLE_GATT_SVC_TYPE_PRIMARY, .uuid = BLE_UUID16_DECLARE(0x00FF),
      .characteristics = (struct ble_gatt_chr_def[]){
          { .uuid = BLE_UUID16_DECLARE(0x0001), .access_cb = chr_cb, .flags = BLE_GATT_CHR_F_WRITE },
          { .uuid = BLE_UUID16_DECLARE(0x0002), .access_cb = chr_cb, .flags = BLE_GATT_CHR_F_WRITE },
          { .uuid = BLE_UUID16_DECLARE(0x0003), .access_cb = chr_cb, .flags = BLE_GATT_CHR_F_READ },
          { 0 } } },
    { 0 },
};

static int gap_event(struct ble_gap_event *e, void *arg);

static void advertise(void)
{
    struct ble_hs_adv_fields f = {0};
    f.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    f.name = (uint8_t *)ble_svc_gap_device_name();
    f.name_len = strlen((char *)f.name);
    f.name_is_complete = 1;
    ble_gap_adv_set_fields(&f);
    struct ble_gap_adv_params p = { .conn_mode = BLE_GAP_CONN_MODE_UND, .disc_mode = BLE_GAP_DISC_MODE_GEN };
    ble_gap_adv_start(addr_type, NULL, BLE_HS_FOREVER, &p, gap_event, NULL);
}

static int gap_event(struct ble_gap_event *e, void *arg)
{
    if (e->type == BLE_GAP_EVENT_DISCONNECT ||
        (e->type == BLE_GAP_EVENT_CONNECT && e->connect.status))
        advertise();
    return 0;
}

static void on_sync(void)
{
    ble_hs_id_infer_auto(0, &addr_type);
    advertise();
}

static void host_task(void *p) { nimble_port_run(); }

void app_main(void)
{
    nvs_flash_init();
    nimble_port_init();
    ble_hs_cfg.sync_cb = on_sync;
    ble_svc_gap_init();
    ble_svc_gatt_init();
    ble_gatts_count_cfg(svcs);
    ble_gatts_add_svcs(svcs);
    ble_svc_gap_device_name_set("esp32s3");
    nimble_port_freertos_init(host_task);
}
