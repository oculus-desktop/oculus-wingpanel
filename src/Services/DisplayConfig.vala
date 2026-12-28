/*
 * Copyright 2024 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

[DBus (name = "org.gnome.Mutter.DisplayConfig")]
public interface Wingpanel.Services.DisplayConfig : Object {
    // What holds until mutter has answered
    private static bool _is_logical_layout = true;
    private static DisplayConfig? proxy = null;
    private static string? _primary_connector = null;
    private static bool initialized = false;
    private static uint latest_request = 0;

    /** Notifies after the monitor configuration changed and the cached values were refreshed. */
    public static DisplayConfigEvents events {
        get {
            if (_events == null) {
                _events = new DisplayConfigEvents ();
            }

            return _events;
        }
    }
    private static DisplayConfigEvents? _events = null;

    public static bool is_logical_layout () {
        if (!initialized) {
            init.begin ();
        }

        return _is_logical_layout;
    }

    /** Connector name of the primary monitor, the one Gala puts the panel on. null if unknown. */
    public static string? get_primary_connector () {
        if (!initialized) {
            init.begin ();
        }

        return _primary_connector;
    }

    private static async void init () {
        initialized = true;
        try {
            proxy = yield Bus.get_proxy (BusType.SESSION, "org.gnome.Mutter.DisplayConfig", "/org/gnome/Mutter/DisplayConfig");
        } catch (Error e) {
            warning (e.message);
            return;
        }

        proxy.monitors_changed.connect (() => update.begin ());
        yield update ();
    }

    private static async void update () {
        var request = ++latest_request;
        uint current_serial;
        MutterReadMonitor[] mutter_monitors;
        MutterReadLogicalMonitor[] mutter_logical_monitors;
        GLib.HashTable<string, GLib.Variant> properties;
        try {
            yield proxy.get_current_state (out current_serial, out mutter_monitors, out mutter_logical_monitors, out properties);
        } catch (Error e) {
            warning (e.message);
            return;
        }

        // The monitors have changed again since this was asked: the later answer counts
        if (request != latest_request) {
            return;
        }

        uint layout_mode = 1; // Absence of "layout-mode" means logical (= 1) according to the documentation.
        var layout_mode_variant = properties.lookup ("layout-mode");
        if (layout_mode_variant != null) {
            layout_mode = layout_mode_variant.get_uint32 ();
        }

        _is_logical_layout = layout_mode == 1;

        _primary_connector = null;
        foreach (unowned var logical_monitor in mutter_logical_monitors) {
            if (logical_monitor.primary && logical_monitor.monitors.length > 0) {
                _primary_connector = logical_monitor.monitors[0].connector;
                break;
            }
        }

        events.changed ();
    }

    public signal void monitors_changed ();
    public abstract async void get_current_state (out uint serial, out MutterReadMonitor[] monitors, out MutterReadLogicalMonitor[] logical_monitors, out GLib.HashTable<string, GLib.Variant> properties) throws Error;
}

public class Wingpanel.Services.DisplayConfigEvents : Object {
    public signal void changed ();
}

public struct MutterReadMonitorInfo {
    public string connector;
    public string vendor;
    public string product;
    public string serial;
    public uint hash {
        get {
            return (connector + vendor + product + serial).hash ();
        }
    }
}

public struct MutterReadMonitorMode {
    public string id;
    public int width;
    public int height;
    public double frequency;
    public double preferred_scale;
    public double[] supported_scales;
    public GLib.HashTable<string, GLib.Variant> properties;
}

public struct MutterReadMonitor {
    public MutterReadMonitorInfo monitor;
    public MutterReadMonitorMode[] modes;
    public GLib.HashTable<string, GLib.Variant> properties;
}

public struct MutterReadLogicalMonitor {
    public int x;
    public int y;
    public double scale;
    public uint transform;
    public bool primary;
    public MutterReadMonitorInfo[] monitors;
    public GLib.HashTable<string, GLib.Variant> properties;
}
