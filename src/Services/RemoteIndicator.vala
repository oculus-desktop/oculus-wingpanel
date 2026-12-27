/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * An indicator that another process draws: a sandboxed Flatpak's, or an Omarchy plugin's.
 *
 * In the panel it is an empty place as wide as the other process says. That process puts its own surface over it, so
 * the pointer never reaches the panel there; it reports what happens to it instead. The panel stays the one that decides
 * whose popover is open. See docs/adr/0054-sandboxed-panel-indicators.md.
 */
public class Wingpanel.Services.RemoteIndicator : Wingpanel.Indicator {
    /** Far wider than any indicator, so that a client cannot push the others off the panel */
    public const int MAX_WIDTH = 500;

    /** Where the other process is to draw, in the coordinates of the panel's monitor */
    public struct Slot {
        public string output;
        public int x;
        public int y;
        public int width;
        public int height;
        public int panel_height;
        public string foreground;
        public string classes;
        public bool shown;

        public string describe () {
            return "%s %d %d %d %d %d %s %s %s".printf (
                output, x, y, width, height, panel_height, foreground, classes, shown.to_string ()
            );
        }

        public Variant to_variant () {
            var dict = new VariantDict ();
            dict.insert_value ("output", new Variant.string (output));
            dict.insert_value ("x", new Variant.int32 (x));
            dict.insert_value ("y", new Variant.int32 (y));
            dict.insert_value ("width", new Variant.int32 (width));
            dict.insert_value ("height", new Variant.int32 (height));
            dict.insert_value ("panel-height", new Variant.int32 (panel_height));
            dict.insert_value ("foreground", new Variant.string (foreground));
            dict.insert_value ("classes", new Variant.string (classes));
            dict.insert_value ("shown", new Variant.boolean (shown));
            return dict.end ();
        }
    }

    /** Whether the panel can ask for the popover, as for a shortcut or for the pointer moving over from another */
    public bool can_open { get; construct; }

    /** Counts the openings, so that a late report about an earlier one is not taken for the current one */
    public uint serial { get; private set; default = 0; }

    /** The panel wants the popover shown or gone */
    public signal void open_wanted (uint serial);
    public signal void close_wanted (uint serial);
    /** The client wants its popover shown or gone */
    public signal void open_requested ();
    public signal void close_requested ();
    /** The pointer came over the client's surface */
    public signal void entered ();
    /** The client's popover went by itself */
    public signal void closed_by_client (uint serial);
    /** Ctrl+Tab while the client's popover has the keyboard */
    public signal void cycle_requested (bool backward);
    public signal void slot_changed (Slot slot);

    private Gtk.Box placeholder = new Gtk.Box (HORIZONTAL, 0) {
        height_request = 24,
        valign = CENTER
    };
    private Gdk.FrameClock? clock = null;
    private ulong after_paint_id = 0;
    private string sent = "";

    public RemoteIndicator (string code_name, bool can_open) {
        Object (code_name: code_name, can_open: can_open);
    }

    construct {
        placeholder.map.connect (on_map);
        placeholder.unmap.connect (() => update_slot ());
    }

    public void set_width (uint width) {
        placeholder.width_request = (int) uint.min (width, MAX_WIDTH);
    }

    public override Gtk.Widget get_display_widget () {
        return placeholder;
    }

    // The popover is drawn by the other process
    public override Gtk.Widget? get_widget () {
        return null;
    }

    public override void opened () {
        serial++;
        open_wanted (serial);
    }

    public override void closed () {
        close_wanted (serial);
    }

    /** Sends the slot again, for a client that has just connected */
    public void resend () {
        sent = "";
        update_slot ();
    }

    public void release () {
        if (after_paint_id != 0) {
            clock.disconnect (after_paint_id);
            after_paint_id = 0;
            clock = null;
        }
    }

    private void on_map () {
        // Slots move when anything else in the panel changes size, so look again after every frame
        var next = placeholder.get_frame_clock ();
        if (next != clock) {
            release ();
            clock = next;
            after_paint_id = clock.after_paint.connect (() => update_slot ());
        }
    }

    private void update_slot () {
        unowned var root = placeholder.get_root () as Gtk.Widget;
        unowned var native = placeholder.get_native ();
        if (root == null || native == null || native.get_surface () == null) {
            return;
        }

        Graphene.Rect bounds;
        if (!placeholder.compute_bounds (root, out bounds)) {
            return;
        }

        unowned Gtk.Widget? panel = placeholder.get_parent ();
        while (panel != null && !(panel is Widgets.Panel)) {
            panel = panel.get_parent ();
        }

        var monitor = placeholder.get_display ().get_monitor_at_surface (native.get_surface ());
        var color = placeholder.get_color ();
        var slot = Slot () {
            output = monitor?.connector ?? "",
            x = (int) (bounds.origin.x + 0.5f),
            y = (int) (bounds.origin.y + 0.5f),
            width = (int) (bounds.size.width + 0.5f),
            height = (int) (bounds.size.height + 0.5f),
            panel_height = panel != null ? panel.get_height () : 0,
            foreground = "#%02x%02x%02x".printf (
                (uint) (color.red * 255), (uint) (color.green * 255), (uint) (color.blue * 255)
            ),
            classes = panel != null ? string.joinv (" ", panel.css_classes) : "",
            shown = placeholder.get_mapped () && bounds.size.height > 0
        };

        var state = slot.describe ();
        if (state != sent) {
            sent = state;
            slot_changed (slot);
        }
    }
}
