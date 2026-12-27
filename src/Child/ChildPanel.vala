/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * The part of the panel that one indicator occupies, drawn by the indicator's own process over the empty place the
 * panel keeps for it. The widgets are the panel's own, so it looks and behaves as any other indicator; which popover is
 * open stays the panel's decision. See docs/adr/0054-sandboxed-panel-indicators.md.
 */
public class Wingpanel.Child.ChildPanel : Granite.Bin {
    private const string NAME = "com.oculusdesktop.PanelIndicators";
    private const string PATH = "/com/oculusdesktop/PanelIndicators";
    private const uint VERSION = 1;

    public Indicator indicator { get; construct; }
    public DBusConnection connection { get; construct; }

    public Services.PopoverManager popover_manager { get; private set; }
    public Widgets.IndicatorEntry entry { get; private set; }

    /** Whether the panel has a place for the indicator and shows it */
    public bool shown { get; private set; default = false; }

    /** The panel has taken the indicator, the first time or again after a restart */
    public signal void accepted ();
    /** The panel's monitor and height */
    public signal void placed (string output, int panel_height);
    /** There is a popover open, which needs the keyboard */
    public signal void keyboard_wanted (bool wanted);
    /** The panel will not have the indicator, or no longer */
    public signal void ended (string? reason);

    private Gtk.Fixed fixed = new Gtk.Fixed ();
    private uint id = 0;
    private uint serial = 0;
    // True while the popover is changed on the panel's word, which the panel need not be told of
    private bool following = false;
    private int place_x = 0;
    private int sent_width = -1;
    private bool sent_visible = false;
    private uint watch_id = 0;
    private uint subscription = 0;
    private Gdk.FrameClock? clock = null;

    public ChildPanel (Indicator indicator, DBusConnection connection) {
        Object (indicator: indicator, connection: connection);
    }

    class construct {
        set_css_name ("panel");
    }

    construct {
        popover_manager = new Services.PopoverManager ();
        entry = new Widgets.IndicatorEntry (indicator, popover_manager);
        fixed.put (entry, 0, 0);
        child = fixed;
        add_css_class ("remote");

        popover_manager.notify["current-indicator"].connect (() => {
            var open = popover_manager.current_indicator != null;
            keyboard_wanted (open);
            if (!following) {
                act (open ? "RequestOpen" : "RequestClose");
            }
        });

        var motion = new Gtk.EventControllerMotion () {
            propagation_phase = CAPTURE
        };
        motion.enter.connect (() => act ("Entered"));
        entry.add_controller (motion);

        indicator.notify["visible"].connect (() => update ());
        map.connect (() => {
            var next = get_frame_clock ();
            if (next != clock) {
                clock = next;
                clock.after_paint.connect (update);
            }
        });
    }

    /** Puts the indicator in the panel, now and again whenever the panel restarts */
    public void start () {
        subscription = connection.signal_subscribe (
            NAME, NAME, null, PATH, null, DBusSignalFlags.NONE,
            (bus, sender, path, iface, signal_name, parameters) => receive (signal_name, parameters)
        );
        watch_id = Bus.watch_name_on_connection (connection, NAME, BusNameWatcherFlags.NONE, () => register.begin (), () => {
            id = 0;
            shown = false;
            set_open (false);
        });
    }

    public void stop () {
        if (watch_id == 0) {
            return;
        }

        act ("Unregister");
        id = 0;
        Bus.unwatch_name (watch_id);
        connection.signal_unsubscribe (subscription);
        watch_id = 0;
    }

    /** Closes the popover, as when the keyboard has gone elsewhere */
    public void close_popover () {
        popover_manager.current_indicator = null;
    }

    /** Asks the panel to move on to the neighboring indicator */
    public void cycle (bool backward) {
        if (id != 0) {
            call ("Cycle", new Variant ("(ub)", id, backward));
        }
    }

    private async void register () {
        var options = new VariantBuilder (new VariantType ("a{sv}"));
        options.add ("{sv}", "can-open", new Variant.boolean (entry.can_open));

        try {
            var reply = yield connection.call (
                NAME, PATH, NAME, "Register", new Variant ("(ua{sv})", VERSION, options), new VariantType ("(uu)"),
                DBusCallFlags.NONE, -1
            );
            uint host_version;
            reply.get ("(uu)", out id, out host_version);
            sent_width = -1;
            sent_visible = false;
            accepted ();
            update ();
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            ended (e.message);
        }
    }

    /* Tells the panel how wide the indicator is and whether it shows, and keeps it where the panel's place is */
    private void update () {
        var widget = entry.display_widget;
        if (id == 0 || widget == null) {
            return;
        }

        int width;
        widget.measure (HORIZONTAL, -1, null, out width, null, null);
        if (width != sent_width) {
            sent_width = width;
            call ("SetWidth", new Variant ("(uu)", id, (uint) width));
        }

        if (indicator.visible != sent_visible) {
            sent_visible = indicator.visible;
            call ("SetVisible", new Variant ("(ub)", id, indicator.visible));
        }

        // The entry has a margin and padding of its own around the widget, as in the panel
        Graphene.Rect bounds;
        if (widget.compute_bounds (entry, out bounds)) {
            var x = place_x - (int) (bounds.origin.x + 0.5f);
            double old_x, old_y;
            fixed.get_child_position (entry, out old_x, out old_y);
            if (x != (int) old_x) {
                fixed.move (entry, x, 0);
            }
        }
    }

    private void receive (string signal_name, Variant parameters) {
        if (id == 0 || parameters.get_child_value (0).get_uint32 () != id) {
            return;
        }

        switch (signal_name) {
            case "Slot":
                place (new VariantDict (parameters.get_child_value (1)));
                break;
            case "Open":
                serial = parameters.get_child_value (1).get_uint32 ();
                set_open (true);
                break;
            case "Close":
                // A later opening may already have been asked for
                if (parameters.get_child_value (1).get_uint32 () >= serial) {
                    set_open (false);
                }

                break;
            case "Shutdown":
                id = 0;
                set_open (false);
                ended (null);
                break;
        }
    }

    private void set_open (bool open) {
        following = true;
        popover_manager.current_indicator = open ? entry : null;
        following = false;
    }

    private void place (VariantDict slot) {
        string output = "", classes = "";
        int x = 0, panel_height = 0;
        bool is_shown = false;
        slot.lookup ("output", "s", out output);
        slot.lookup ("classes", "s", out classes);
        slot.lookup ("x", "i", out x);
        slot.lookup ("panel-height", "i", out panel_height);
        slot.lookup ("shown", "b", out is_shown);

        // The panel's style classes, so that the text has the color it has there
        string[] names = { "remote" };
        foreach (unowned var name in classes.split (" ")) {
            if (name != "" && name != "remote") {
                names += name;
            }
        }
        css_classes = names;

        place_x = x;
        height_request = panel_height;
        entry.height_request = panel_height;
        shown = is_shown;
        placed (output, panel_height);
        update ();
        queue_draw ();
    }

    private void act (string method) {
        if (id != 0) {
            call (method, new Variant ("(u)", id));
        }
    }

    // The bus keeps the calls in order
    private void call (string method, Variant parameters) {
        connection.call.begin (NAME, PATH, NAME, method, parameters, null, DBusCallFlags.NONE, -1, null, (bus, result) => {
            try {
                connection.call.end (result);
            } catch (Error e) {
                debug ("%s: %s", method, e.message);
            }
        });
    }
}
