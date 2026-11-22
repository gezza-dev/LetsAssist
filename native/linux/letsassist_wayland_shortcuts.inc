/* GlobalShortcuts portal for Wayland local disconnect (KDE Plasma & GNOME 48+).
   Strictly best-effort: unsupported portals, errors, or user cancellation never
   abort desktop capture. */
#define GLOBAL_SHORTCUTS "org.freedesktop.portal.GlobalShortcuts"
#define HOST_REGISTRY "org.freedesktop.host.portal.Registry"
#define LETSASSIST_APP_ID "org.letsassist.LetsAssist"
#define SHORTCUT_ID_END "end_session"
#define SHORTCUT_PREFERRED_TRIGGER "CTRL+Escape"

static gint portal_registry_attempted = 0;

static void register_portal_app_id(WaylandSession *s) {
    if (!s->bus || g_atomic_int_get(&portal_registry_attempted)) return;
    g_atomic_int_set(&portal_registry_attempted, 1);
    GVariantBuilder opts;
    g_variant_builder_init(&opts, G_VARIANT_TYPE_VARDICT);
    GVariant *reply = g_dbus_connection_call_sync(
        s->bus, PORTAL, DESKTOP, HOST_REGISTRY, "Register",
        g_variant_new("(s@a{sv})", LETSASSIST_APP_ID, g_variant_builder_end(&opts)),
        NULL, G_DBUS_CALL_FLAGS_NONE, 1000, s->cancel, NULL);
    if (reply) g_variant_unref(reply);
}

static int global_shortcuts_available(WaylandSession *s) {
    GVariant *reply = g_dbus_connection_call_sync(
        s->bus, PORTAL, DESKTOP, "org.freedesktop.DBus.Properties", "Get",
        g_variant_new("(ss)", GLOBAL_SHORTCUTS, "version"),
        G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 2000, s->cancel, NULL);
    if (!reply) return 0;
    GVariant *val = NULL;
    g_variant_get(reply, "(v)", &val);
    uint32_t version = 0;
    if (val && g_variant_is_of_type(val, G_VARIANT_TYPE_UINT32)) {
        version = g_variant_get_uint32(val);
    }
    if (val) g_variant_unref(val);
    g_variant_unref(reply);
    return version >= 1;
}

static GVariant *shortcut_request(WaylandSession *s, const char *method,
    GVariant *arguments, const char *handle, int timeout_sec) {
    const char *unique = g_dbus_connection_get_unique_name(s->bus);
    if (!unique || !unique[0]) {
        g_variant_unref(g_variant_ref_sink(arguments));
        return NULL;
    }
    char *name = g_strdup(unique + 1);
    for (char *p = name; *p; p++) if (*p == '.') *p = '_';
    char *path = g_strdup_printf("/org/freedesktop/portal/desktop/request/%s/%s", name, handle);
    g_free(name);
    PortalResponse *r = g_new0(PortalResponse, 1);
    guint subscription = g_dbus_connection_signal_subscribe(
        s->bus, PORTAL, "org.freedesktop.portal.Request", "Response",
        path, NULL, G_DBUS_SIGNAL_FLAGS_NONE, response, r, free_response);
    GVariant *reply = g_dbus_connection_call_sync(
        s->bus, PORTAL, DESKTOP, GLOBAL_SHORTCUTS, method,
        arguments, G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 5000, s->cancel, NULL);
    if (reply) {
        const char *returned = NULL;
        g_variant_get(reply, "(&o)", &returned);
        if (returned && !strcmp(path, returned)) {
            gint64 deadline = g_get_monotonic_time() + (gint64)timeout_sec * G_USEC_PER_SEC;
            while (!r->done && !g_atomic_int_get(&s->stop) && g_get_monotonic_time() < deadline) {
                while (g_main_context_iteration(s->main, FALSE)) {}
                if (!r->done) g_usleep(10000);
            }
        }
        g_variant_unref(reply);
    }
    if (!r->done) {
        g_dbus_connection_call(
            s->bus, PORTAL, path, "org.freedesktop.portal.Request", "Close",
            NULL, NULL, G_DBUS_CALL_FLAGS_NONE, 1000, NULL, NULL, NULL);
    }
    GVariant *result = NULL;
    if (r->done && r->code == 0) {
        result = r->result;
        r->result = NULL;
    }
    g_dbus_connection_signal_unsubscribe(s->bus, subscription);
    g_free(path);
    return result;
}

static int parse_shortcut_list(WaylandSession *s, GVariant *shortcuts) {
    int found = 0;
    char trigger[128] = {0};
    if (shortcuts && g_variant_is_of_type(shortcuts, G_VARIANT_TYPE("a(sa{sv})"))) {
        GVariantIter iter;
        const char *id = NULL;
        GVariant *props = NULL;
        g_variant_iter_init(&iter, shortcuts);
        while (g_variant_iter_next(&iter, "(&s@a{sv})", &id, &props)) {
            if (id && !strcmp(id, SHORTCUT_ID_END)) {
                const char *desc = NULL;
                if (g_variant_lookup(props, "trigger_description", "&s", &desc) && desc && desc[0]) {
                    g_strlcpy(trigger, desc, sizeof(trigger));
                    found = 1;
                }
            }
            g_variant_unref(props);
        }
    }
    pthread_mutex_lock(&s->lock);
    s->shortcut_active = found;
    g_strlcpy(s->shortcut_trigger, found ? trigger : "", sizeof(s->shortcut_trigger));
    pthread_mutex_unlock(&s->lock);
    return found;
}

static void shortcut_signal(GDBusConnection *bus, const char *sender, const char *path,
    const char *interface, const char *signal, GVariant *parameters, void *data) {
    (void)bus; (void)sender; (void)path; (void)interface;
    WaylandSession *s = data;
    if (!strcmp(signal, "Activated")) {
        const char *session = NULL;
        const char *id = NULL;
        guint64 timestamp = 0;
        GVariant *opts = NULL;
        if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(osta{sv})"))) return;
        g_variant_get(parameters, "(&o&st@a{sv})", &session, &id, &timestamp, &opts);
        (void)timestamp;
        if (opts) g_variant_unref(opts);
        if (!s->shortcut_session || !session || strcmp(session, s->shortcut_session) ||
            !id || strcmp(id, SHORTCUT_ID_END)) return;
        pthread_mutex_lock(&s->lock);
        gint64 now = g_get_monotonic_time();
        int remote_recent = s->remote_escape_injected_at > 0 &&
            (now - s->remote_escape_injected_at) < 250000;
        if (s->shortcut_active && !remote_recent) {
            s->shortcut_triggered = 1;
        }
        pthread_mutex_unlock(&s->lock);
    } else if (!strcmp(signal, "ShortcutsChanged")) {
        const char *session = NULL;
        GVariant *shortcuts = NULL;
        if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(oa(sa{sv}))"))) return;
        g_variant_get(parameters, "(&o@a(sa{sv}))", &session, &shortcuts);
        if (s->shortcut_session && session && !strcmp(session, s->shortcut_session)) {
            parse_shortcut_list(s, shortcuts);
        }
        if (shortcuts) g_variant_unref(shortcuts);
    }
}

static void stop_shortcuts(WaylandSession *s) {
    if (s->bus) {
        if (s->shortcut_subscription) {
            g_dbus_connection_signal_unsubscribe(s->bus, s->shortcut_subscription);
            s->shortcut_subscription = 0;
        }
        if (s->shortcut_session) {
            GVariant *reply = g_dbus_connection_call_sync(
                s->bus, PORTAL, s->shortcut_session,
                "org.freedesktop.portal.Session", "Close",
                NULL, NULL, G_DBUS_CALL_FLAGS_NONE, 1500, NULL, NULL);
            if (reply) g_variant_unref(reply);
            g_free(s->shortcut_session);
            s->shortcut_session = NULL;
        }
    }
    pthread_mutex_lock(&s->lock);
    s->shortcut_active = 0;
    s->shortcut_triggered = 0;
    s->shortcut_trigger[0] = '\0';
    pthread_mutex_unlock(&s->lock);
}

static int query_bound_shortcuts(WaylandSession *s) {
    GVariantBuilder b;
    char *handle = NULL;
    options(&b, &handle);
    GVariant *r = shortcut_request(s, "ListShortcuts",
        g_variant_new("(o@a{sv})", s->shortcut_session, g_variant_builder_end(&b)), handle, 5);
    g_free(handle);
    if (!r) return 0;
    GVariant *list = g_variant_lookup_value(r, "shortcuts", G_VARIANT_TYPE("a(sa{sv})"));
    int bound = parse_shortcut_list(s, list);
    if (list) g_variant_unref(list);
    g_variant_unref(r);
    return bound;
}

static void start_shortcuts(WaylandSession *s) {
    if (!s->shortcut_requested || g_atomic_int_get(&s->stop)) return;
    if (!global_shortcuts_available(s)) return;

    GVariantBuilder b;
    char *handle = NULL;
    options(&b, &handle);
    char *session_token = token();
    char *session_value = g_strconcat("la_", session_token, NULL);
    g_free(session_token);
    g_variant_builder_add(&b, "{sv}", "session_handle_token", g_variant_new_string(session_value));
    g_free(session_value);
    GVariant *r = shortcut_request(s, "CreateSession",
        g_variant_new("(@a{sv})", g_variant_builder_end(&b)), handle, 5);
    g_free(handle);
    if (!r) return;

    const char *session = NULL;
    if ((g_variant_lookup(r, "session_handle", "&o", &session) ||
         g_variant_lookup(r, "session_handle", "&s", &session)) &&
        g_variant_is_object_path(session)) {
        s->shortcut_session = g_strdup(session);
    }
    g_variant_unref(r);
    if (!s->shortcut_session) return;

    s->shortcut_subscription = g_dbus_connection_signal_subscribe(
        s->bus, PORTAL, GLOBAL_SHORTCUTS, NULL, DESKTOP, NULL,
        G_DBUS_SIGNAL_FLAGS_NONE, shortcut_signal, s, NULL);

    /* Always call BindShortcuts for each new portal session: backends such as
       xdg-desktop-portal-kde only activate KGlobalAccel listeners on BindShortcuts
       (and skip the confirmation dialog when the shortcut is already persisted). */
    GVariantBuilder list_builder, props_builder;
    g_variant_builder_init(&list_builder, G_VARIANT_TYPE("a(sa{sv})"));
    g_variant_builder_init(&props_builder, G_VARIANT_TYPE_VARDICT);
    const char *desc = s->shortcut_description[0] ? s->shortcut_description : "End the remote session";
    g_variant_builder_add(&props_builder, "{sv}", "description", g_variant_new_string(desc));
    g_variant_builder_add(&props_builder, "{sv}", "preferred_trigger", g_variant_new_string(SHORTCUT_PREFERRED_TRIGGER));
    g_variant_builder_add(&list_builder, "(s@a{sv})", SHORTCUT_ID_END, g_variant_builder_end(&props_builder));

    options(&b, &handle);
    r = shortcut_request(s, "BindShortcuts",
        g_variant_new("(o@a(sa{sv})s@a{sv})", s->shortcut_session,
            g_variant_builder_end(&list_builder), s->parent ? s->parent : "",
            g_variant_builder_end(&b)),
        handle, 60);
    g_free(handle);
    if (r) {
        GVariant *list = g_variant_lookup_value(r, "shortcuts", G_VARIANT_TYPE("a(sa{sv})"));
        int bound = parse_shortcut_list(s, list);
        if (list) g_variant_unref(list);
        g_variant_unref(r);
        if (bound || query_bound_shortcuts(s)) return;
    }
    stop_shortcuts(s);
}

int la_wayland_shortcut_trigger(void *handle, char *trigger, uint32_t capacity) {
    WaylandSession *s = handle;
    if (!s) return 0;
    pthread_mutex_lock(&s->lock);
    int active = s->shortcut_active && s->shortcut_trigger[0] != '\0';
    if (trigger && capacity) {
        g_strlcpy(trigger, active ? s->shortcut_trigger : "", capacity);
    }
    pthread_mutex_unlock(&s->lock);
    return active;
}

int la_wayland_shortcut_poll(void *handle) {
    WaylandSession *s = handle;
    if (!s) return 0;
    pthread_mutex_lock(&s->lock);
    int triggered = s->shortcut_triggered;
    s->shortcut_triggered = 0;
    pthread_mutex_unlock(&s->lock);
    return triggered;
}
