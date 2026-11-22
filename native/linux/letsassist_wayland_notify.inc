/* Native desktop session notification via org.freedesktop.Notifications (GNOME Wayland).
   Runs exclusively on WaylandSession's worker thread/bus and auto-closes on teardown. */
#define NOTIFY_BUS "org.freedesktop.Notifications"
#define NOTIFY_PATH "/org/freedesktop/Notifications"
#define NOTIFY_IFACE "org.freedesktop.Notifications"
#define NOTIFY_ACTION_DISCONNECT "disconnect"

static void notification_signal(GDBusConnection *bus, const char *sender, const char *path,
    const char *interface, const char *signal, GVariant *parameters, void *data) {
    (void)bus; (void)sender; (void)path; (void)interface;
    WaylandSession *s = data;
    if (!strcmp(signal, "ActionInvoked")) {
        uint32_t id = 0;
        const char *action = NULL;
        if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(us)"))) return;
        g_variant_get(parameters, "(u&s)", &id, &action);
        pthread_mutex_lock(&s->lock);
        if (s->notify_id && id == s->notify_id && action && !strcmp(action, NOTIFY_ACTION_DISCONNECT)) {
            s->notify_disconnect_triggered = 1;
        }
        pthread_mutex_unlock(&s->lock);
    } else if (!strcmp(signal, "NotificationClosed")) {
        uint32_t id = 0, reason = 0;
        if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(uu)"))) return;
        g_variant_get(parameters, "(uu)", &id, &reason);
        (void)reason;
        pthread_mutex_lock(&s->lock);
        if (s->notify_id && id == s->notify_id) {
            s->notify_id = 0;
        }
        pthread_mutex_unlock(&s->lock);
    }
}

static void close_notification_id(WaylandSession *s, uint32_t id) {
    if (!s->bus || !id) return;
    GVariant *reply = g_dbus_connection_call_sync(
        s->bus, NOTIFY_BUS, NOTIFY_PATH, NOTIFY_IFACE, "CloseNotification",
        g_variant_new("(u)", id), NULL, G_DBUS_CALL_FLAGS_NONE, 1000, NULL, NULL);
    if (reply) g_variant_unref(reply);
}

static void process_notification(WaylandSession *s) {
    int pending = 0;
    uint32_t current_id = 0;
    char summary[128] = {0};
    char body[256] = {0};
    char action[64] = {0};

    pthread_mutex_lock(&s->lock);
    pending = s->notify_pending;
    s->notify_pending = 0;
    current_id = s->notify_id;
    if (pending > 0) {
        g_strlcpy(summary, s->notify_summary, sizeof(summary));
        g_strlcpy(body, s->notify_body, sizeof(body));
        g_strlcpy(action, s->notify_action, sizeof(action));
    } else if (pending < 0) {
        s->notify_id = 0;
        s->notify_disconnect_triggered = 0;
    }
    pthread_mutex_unlock(&s->lock);

    if (!pending || !s->bus) return;
    if (pending < 0) {
        close_notification_id(s, current_id);
        return;
    }

    if (!s->notify_subscription) {
        s->notify_subscription = g_dbus_connection_signal_subscribe(
            s->bus, NOTIFY_BUS, NOTIFY_IFACE, NULL, NOTIFY_PATH, NULL,
            G_DBUS_SIGNAL_FLAGS_NONE, notification_signal, s, NULL);
    }

    GVariantBuilder actions_builder;
    g_variant_builder_init(&actions_builder, G_VARIANT_TYPE("as"));
    if (action[0]) {
        g_variant_builder_add(&actions_builder, "s", NOTIFY_ACTION_DISCONNECT);
        g_variant_builder_add(&actions_builder, "s", action);
    }

    GVariantBuilder hints_builder;
    g_variant_builder_init(&hints_builder, G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&hints_builder, "{sv}", "desktop-entry", g_variant_new_string(LETSASSIST_APP_ID));
    g_variant_builder_add(&hints_builder, "{sv}", "resident", g_variant_new_boolean(TRUE));
    g_variant_builder_add(&hints_builder, "{sv}", "suppress-sound", g_variant_new_boolean(TRUE));
    g_variant_builder_add(&hints_builder, "{sv}", "urgency", g_variant_new_byte(1));

    char *escaped_body = g_markup_escape_text(body, -1);
    GVariant *reply = g_dbus_connection_call_sync(
        s->bus, NOTIFY_BUS, NOTIFY_PATH, NOTIFY_IFACE, "Notify",
        g_variant_new("(susss@as@a{sv}i)",
            "LetsAssist", current_id, LETSASSIST_APP_ID,
            summary[0] ? summary : "LetsAssist",
            escaped_body ? escaped_body : "",
            g_variant_builder_end(&actions_builder),
            g_variant_builder_end(&hints_builder),
            (gint32)0),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 2000, s->cancel, NULL);
    g_free(escaped_body);

    if (reply) {
        uint32_t new_id = 0;
        g_variant_get(reply, "(u)", &new_id);
        g_variant_unref(reply);
        pthread_mutex_lock(&s->lock);
        if (s->notify_pending < 0) {
            s->notify_pending = 0;
            s->notify_id = 0;
            pthread_mutex_unlock(&s->lock);
            close_notification_id(s, new_id);
        } else {
            s->notify_id = new_id;
            pthread_mutex_unlock(&s->lock);
        }
    }
}

static void stop_notification(WaylandSession *s) {
    uint32_t id = 0;
    pthread_mutex_lock(&s->lock);
    id = s->notify_id;
    s->notify_id = 0;
    s->notify_pending = 0;
    s->notify_disconnect_triggered = 0;
    pthread_mutex_unlock(&s->lock);

    if (s->bus) {
        if (s->notify_subscription) {
            g_dbus_connection_signal_unsubscribe(s->bus, s->notify_subscription);
            s->notify_subscription = 0;
        }
        close_notification_id(s, id);
    }
}

int la_wayland_notification_show(void *handle, const char *summary, const char *body, const char *action_label) {
    WaylandSession *s = handle;
    if (!s) return -1;
    pthread_mutex_lock(&s->lock);
    if (s->state < 0) {
        pthread_mutex_unlock(&s->lock);
        return -1;
    }
    g_strlcpy(s->notify_summary, summary ? summary : "LetsAssist", sizeof(s->notify_summary));
    g_strlcpy(s->notify_body, body ? body : "", sizeof(s->notify_body));
    g_strlcpy(s->notify_action, action_label ? action_label : "", sizeof(s->notify_action));
    s->notify_disconnect_triggered = 0;
    s->notify_pending = 1;
    pthread_mutex_unlock(&s->lock);
    return 0;
}

void la_wayland_notification_hide(void *handle) {
    WaylandSession *s = handle;
    if (!s) return;
    pthread_mutex_lock(&s->lock);
    s->notify_pending = -1;
    s->notify_disconnect_triggered = 0;
    pthread_mutex_unlock(&s->lock);
}

int la_wayland_notification_poll(void *handle) {
    WaylandSession *s = handle;
    if (!s) return 0;
    pthread_mutex_lock(&s->lock);
    int triggered = s->notify_disconnect_triggered;
    s->notify_disconnect_triggered = 0;
    pthread_mutex_unlock(&s->lock);
    return triggered;
}
