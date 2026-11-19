#include <stdio.h>
#include <string.h>
#include <wayland-client.h>
#include "xdg-foreign-unstable-v2-client-protocol.h"

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
    const char *interface, uint32_t version) {
    struct zxdg_exporter_v2 **exporter = data;
    if (!*exporter && version >= 1 && !strcmp(interface, zxdg_exporter_v2_interface.name))
        *exporter = wl_registry_bind(registry, name, &zxdg_exporter_v2_interface, 1);
}

static void registry_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data;
    (void)registry;
    (void)name;
}

static const struct wl_registry_listener registry_listener = {registry_global, registry_remove};

struct exported_handle {
    char *buffer;
    uint32_t capacity;
};

static void exported_handle(void *data, struct zxdg_exported_v2 *exported, const char *name) {
    (void)exported;
    struct exported_handle *handle = data;
    if (handle && strlen(name) < handle->capacity)
        snprintf(handle->buffer, handle->capacity, "%s", name);
}

static const struct zxdg_exported_v2_listener exported_listener = {exported_handle};

void *la_wayland_export_parent(struct wl_display *display, struct wl_surface *surface, char *buffer, uint32_t capacity) {
    if (!display || !surface || !buffer || !capacity) return NULL;
    struct wl_event_queue *queue = wl_display_create_queue(display);
    if (!queue) return NULL;
    struct wl_display *wrapper = wl_proxy_create_wrapper(display);
    if (!wrapper) {
        wl_event_queue_destroy(queue);
        return NULL;
    }
    wl_proxy_set_queue((struct wl_proxy *)wrapper, queue);
    struct wl_registry *registry = wl_display_get_registry(wrapper);
    wl_proxy_wrapper_destroy(wrapper);

    struct zxdg_exporter_v2 *exporter = NULL;
    struct zxdg_exported_v2 *exported = NULL;
    struct exported_handle handle = {buffer, capacity};
    buffer[0] = '\0';
    if (registry && wl_registry_add_listener(registry, &registry_listener, &exporter) == 0 &&
        wl_display_roundtrip_queue(display, queue) >= 0 && exporter) {
        exported = zxdg_exporter_v2_export_toplevel(exporter, surface);
        if (exported && (zxdg_exported_v2_add_listener(exported, &exported_listener, &handle) < 0 ||
            wl_display_roundtrip_queue(display, queue) < 0 || !buffer[0])) {
            zxdg_exported_v2_destroy(exported);
            exported = NULL;
        }
    }
    if (exported) {
        wl_proxy_set_user_data((struct wl_proxy *)exported, NULL);
        wl_proxy_set_queue((struct wl_proxy *)exported, NULL);
    }
    if (exporter) zxdg_exporter_v2_destroy(exporter);
    if (registry) wl_registry_destroy(registry);
    wl_event_queue_destroy(queue);
    return exported;
}

void la_wayland_unexport_parent(struct zxdg_exported_v2 *exported) {
    zxdg_exported_v2_destroy(exported);
}
