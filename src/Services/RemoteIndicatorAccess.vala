/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Who is calling the panel indicator service, and whether they may.
 */
public class Wingpanel.Services.RemoteIndicatorAccess : Object {
    /** The one program that registers indicators on behalf of others (oculus-panel-omarchy) */
    public const string BROKER_NAME = "com.oculusdesktop.PanelPlugins";

    public string proc_root { get; construct; default = "/proc"; }

    public RemoteIndicatorAccess (string proc_root = "/proc") {
        Object (proc_root: proc_root);
    }

    /**
     * The Flatpak app on the other end, found the way xdg-desktop-portal finds it: a sandboxed app reaches the bus
     * through xdg-dbus-proxy, which runs inside the app's own root, where its `.flatpak-info` is. The caller cannot
     * choose the answer. Null for a program that is not in a Flatpak sandbox.
     */
    public virtual async string? app_id (DBusConnection connection, string sender) throws Error {
        var reply = yield connection.call (
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetConnectionCredentials",
            new Variant ("(s)", sender), new VariantType ("(a{sv})"), DBusCallFlags.NONE, -1
        );

        var pid = reply.get_child_value (0).lookup_value ("ProcessID", VariantType.UINT32);
        if (pid == null) {
            throw new IOError.PERMISSION_DENIED ("Cannot tell who is calling");
        }

        // A process that is gone or cannot be looked into is not taken for an unsandboxed one
        var root = Path.build_filename (proc_root, pid.get_uint32 ().to_string (), "root");
        if (!FileUtils.test (root, IS_DIR)) {
            throw new IOError.PERMISSION_DENIED ("Cannot tell who is calling");
        }

        var info = Path.build_filename (root, ".flatpak-info");
        if (!FileUtils.test (info, EXISTS)) {
            return null;
        }

        var file = new KeyFile ();
        file.load_from_file (info, KeyFileFlags.NONE);
        var name = file.get_string ("Application", "name");
        if (!GLib.Application.id_is_valid (name)) {
            throw new IOError.PERMISSION_DENIED ("Not an app ID");
        }

        return name;
    }

    /** Whether the caller is the broker: the owner of its bus name, and not an app that claimed it */
    public virtual async bool is_broker (DBusConnection connection, string sender) {
        try {
            var reply = yield connection.call (
                "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetNameOwner",
                new Variant ("(s)", BROKER_NAME), new VariantType ("(s)"), DBusCallFlags.NONE, -1
            );
            string owner;
            reply.get ("(s)", out owner);
            return owner == sender && (yield app_id (connection, sender)) == null;
        } catch (Error e) {
            return false;
        }
    }

    /** Whether the person allowed this app an indicator, which they do in Software */
    public virtual async bool allows (string app_id) {
        var developer = new Settings ("io.elementary.desktop.wingpanel").get_strv ("developer-indicators");
        if (app_id in developer) {
            return true;
        }

        try {
            var bus = yield Bus.get (BusType.SYSTEM);
            var reply = yield bus.call (
                "com.oculusdesktop.AppServices", "/com/oculusdesktop/AppServices", "com.oculusdesktop.AppServices",
                "CheckPanelIndicator", new Variant ("(s)", app_id), new VariantType ("(b)"), DBusCallFlags.NONE, -1
            );
            bool allowed;
            reply.get ("(b)", out allowed);
            return allowed;
        } catch (Error e) {
            warning ("Could not check whether %s may have an indicator: %s", app_id, e.message);
            return false;
        }
    }
}
