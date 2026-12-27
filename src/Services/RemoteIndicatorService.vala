/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * com.oculusdesktop.PanelIndicators: how another process puts an indicator in the panel.
 *
 * A caller registers, says how wide it is and whether it shows, and is told where its slot is (Slot) and when its
 * popover is to open and close (Open, Close). The signals go to the registration's owner alone. A registration belongs
 * to the connection that made it and goes when that does.
 */
[DBus (name = "com.oculusdesktop.PanelIndicators")]
public class Wingpanel.Services.RemoteIndicatorService : Object {
    public const string NAME = "com.oculusdesktop.PanelIndicators";
    public const string PATH = "/com/oculusdesktop/PanelIndicators";
    public const uint VERSION = 1;

    private const uint PER_APP = 4;
    private const uint PER_BROKER = 64;

    private class Registration {
        public uint id;
        public string sender;
        public RemoteIndicator indicator;
    }

    private DBusConnection connection;
    private RemoteIndicatorAccess access;
    private HashTable<uint, Registration> registrations = new HashTable<uint, Registration> (direct_hash, direct_equal);
    private HashTable<string, uint> watches = new HashTable<string, uint> (str_hash, str_equal);
    private uint last_id = 0;
    private uint object_id = 0;
    private uint name_id = 0;

    private DBusConnection? system_bus = null;
    private uint access_subscription = 0;

    internal RemoteIndicatorService (RemoteIndicatorAccess access) {
        this.access = access;
    }

    /** Puts the service on the bus and, if it is installed, wakes the program that registers Omarchy plugins */
    internal void start (DBusConnection connection) throws IOError {
        watch_access.begin ();
        this.connection = connection;
        object_id = connection.register_object (PATH, this);
        name_id = Bus.own_name_on_connection (connection, NAME, BusNameOwnerFlags.NONE, () => {
            connection.call.begin (
                "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "StartServiceByName",
                new Variant ("(su)", RemoteIndicatorAccess.BROKER_NAME, 0), null, DBusCallFlags.NONE, -1, null
            );
        });
    }

    /* What a person, or their parent, turns off takes the indicator away at once */
    private async void watch_access () {
        try {
            system_bus = yield Bus.get (BusType.SYSTEM);
            access_subscription = system_bus.signal_subscribe (
                "com.oculusdesktop.AppServices", "com.oculusdesktop.AppServices", "ApprovalsChanged",
                "/com/oculusdesktop/AppServices", null, DBusSignalFlags.NONE, () => check_access.begin ()
            );
        } catch (IOError e) {
            debug ("No App Services to watch: %s", e.message);
        }
    }

    internal void stop () {
        if (access_subscription != 0) {
            system_bus.signal_unsubscribe (access_subscription);
            access_subscription = 0;
        }

        if (object_id != 0) {
            Bus.unown_name (name_id);
            connection.unregister_object (object_id);
            object_id = 0;
        }

        var ids = registrations.get_keys ();
        foreach (var id in ids) {
            remove (id);
        }
    }

    /**
     * Options: "can-open" (b), and for the broker alone "group" (s) and "position" (u), which keep its indicators
     * together and in its own order.
     */
    public async void register (
        uint version, HashTable<string, Variant> options, BusName sender, out uint id, out uint host_version
    ) throws Error {
        var can_open = options.contains ("can-open") ? options["can-open"].get_boolean () : true;
        var broker = yield access.is_broker (connection, sender);
        string code_name;

        if (broker) {
            var group = options.contains ("group") ? options["group"].get_string () : "";
            var position = options.contains ("position") ? options["position"].get_uint32 () : 0;
            if (!Regex.match_simple ("^[a-z]{1,32}$", group) || position >= 10000) {
                throw new IOError.INVALID_ARGUMENT ("Bad group or position");
            }

            if (count (sender) >= PER_BROKER) {
                throw new IOError.NO_SPACE ("Too many indicators");
            }

            code_name = "%s-%04u".printf (group, position);
        } else {
            var app = yield access.app_id (connection, sender);
            if (app == null) {
                throw new IOError.PERMISSION_DENIED ("Only Flatpak apps register indicators");
            }

            if (!yield access.allows (app)) {
                throw new IOError.PERMISSION_DENIED ("%s has not been allowed an indicator", app);
            }

            // The app cannot choose its name, so it cannot pass for one of the system's indicators
            code_name = app;
            for (var n = 2; in_use (code_name); n++) {
                if (n > PER_APP) {
                    throw new IOError.NO_SPACE ("Too many indicators for %s", app);
                }

                code_name = "%s:%d".printf (app, n);
            }
        }

        if (!watches.contains (sender)) {
            string owner = sender;
            watches[owner] = Bus.watch_name_on_connection (
                connection, owner, BusNameWatcherFlags.NONE, null, () => drop (owner)
            );
        }

        var registration = new Registration () {
            id = ++last_id,
            sender = sender,
            indicator = new RemoteIndicator (code_name, can_open)
        };
        registrations[registration.id] = registration;

        uint reg = registration.id;
        string owner = registration.sender;
        registration.indicator.open_wanted.connect ((serial) => emit (owner, "Open", new Variant ("(uu)", reg, serial)));
        registration.indicator.close_wanted.connect ((serial) => emit (owner, "Close", new Variant ("(uu)", reg, serial)));
        registration.indicator.slot_changed.connect ((slot) => {
            emit (owner, "Slot", new Variant ("(u@a{sv})", reg, slot.to_variant ()));
        });

        IndicatorManager.get_default ().register_indicator (key (registration.id), registration.indicator);

        id = registration.id;
        host_version = VERSION;
    }

    public void unregister (uint id, BusName sender) throws Error {
        lookup (id, sender);
        remove (id);
    }

    public void set_width (uint id, uint width, BusName sender) throws Error {
        lookup (id, sender).indicator.set_width (width);
    }

    public void set_visible (uint id, bool visible, BusName sender) throws Error {
        var indicator = lookup (id, sender).indicator;
        if (indicator.visible != visible) {
            indicator.visible = visible;
        }

        if (visible) {
            indicator.resend ();
        }
    }

    public void entered (uint id, BusName sender) throws Error {
        lookup (id, sender).indicator.entered ();
    }

    public void request_open (uint id, BusName sender) throws Error {
        lookup (id, sender).indicator.open_requested ();
    }

    public void request_close (uint id, BusName sender) throws Error {
        lookup (id, sender).indicator.close_requested ();
    }

    public void closed (uint id, uint serial, BusName sender) throws Error {
        lookup (id, sender).indicator.closed_by_client (serial);
    }

    /** Ctrl+Tab, which the client gets while its popover has the keyboard */
    public void cycle (uint id, bool backward, BusName sender) throws Error {
        lookup (id, sender).indicator.cycle_requested (backward);
    }

    /* Takes the indicator away from an app that may no longer have it */
    internal async void check_access () {
        var ids = registrations.get_keys ();
        foreach (var id in ids) {
            var registration = registrations[id];
            if (registration == null || (yield access.is_broker (connection, registration.sender))) {
                continue;
            }

            var app = registration.indicator.code_name.split (":")[0];
            if (!yield access.allows (app)) {
                emit (registration.sender, "Shutdown", new Variant ("(u)", id));
                remove (id);
            }
        }
    }

    private static string key (uint id) {
        return "remote:%u".printf (id);
    }

    private Registration lookup (uint id, string sender) throws Error {
        var registration = registrations[id];
        if (registration == null || registration.sender != sender) {
            throw new IOError.NOT_FOUND ("No such indicator");
        }

        return registration;
    }

    private uint count (string sender) {
        uint n = 0;
        foreach (unowned var registration in registrations.get_values ()) {
            if (registration.sender == sender) {
                n++;
            }
        }

        return n;
    }

    private bool in_use (string code_name) {
        foreach (unowned var registration in registrations.get_values ()) {
            if (registration.indicator.code_name == code_name) {
                return true;
            }
        }

        return false;
    }

    private void remove (uint id) {
        var registration = registrations[id];
        if (registration == null) {
            return;
        }

        registrations.remove (id);
        // Its popover goes with it, and no other
        registration.indicator.close_requested ();
        registration.indicator.release ();
        IndicatorManager.get_default ().deregister_indicator (key (id), registration.indicator);

        if (count (registration.sender) == 0 && watches.contains (registration.sender)) {
            Bus.unwatch_name (watches[registration.sender]);
            watches.remove (registration.sender);
        }
    }

    private void drop (string sender) {
        var ids = registrations.get_keys ();
        foreach (var id in ids) {
            if (registrations[id] != null && registrations[id].sender == sender) {
                remove (id);
            }
        }
    }

    private void emit (string destination, string signal_name, Variant parameters) {
        try {
            connection.emit_signal (destination, PATH, NAME, signal_name, parameters);
        } catch (Error e) {
            warning ("Could not send %s: %s", signal_name, e.message);
        }
    }
}
