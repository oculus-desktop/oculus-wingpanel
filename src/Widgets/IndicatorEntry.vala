/*
 * Copyright 2011-2020 elementary, Inc. (https://elementary.io)
 *
 * Oculus Desktop downstream: skip popovers for indicators without a popover widget (see the comments below).
 * Removal condition: Wingpanel itself ignores presses on indicators whose get_widget () is null.
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public
 * License along with this program; if not, write to the
 * Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301 USA.
 */

public class Wingpanel.Widgets.IndicatorEntry : Granite.Bin {
    public Indicator base_indicator { get; construct; }
    public Services.PopoverManager popover_manager { get; construct; }

    public Gtk.Widget display_widget { get; private set; }

    private Gtk.Widget _indicator_widget = null;
    public unowned Gtk.Widget indicator_widget {
        get {
            if (_indicator_widget == null) {
                _indicator_widget = base_indicator.get_widget ();
            }

            return _indicator_widget;
        }
    }

    /** Whether there is a popover to open, ours or another process's */
    public bool can_open {
        get {
            var remote = base_indicator as Services.RemoteIndicator;
            return remote != null ? remote.can_open : indicator_widget != null;
        }
    }

    public bool should_show_indicator {
        get {
            return revealer.reveal_child || revealer.child_revealed;
        }
    }

    // Kept from the first use on, so that the plugin's widgets stay rooted between openings
    private Gtk.Popover? popover = null;
    /** Whether prepare_popover () has nothing left to do */
    public bool popover_prepared { get; private set; default = false; }

    /** Whether it has yet to appear because the afterimage is (or may be) still up */
    public bool waiting {
        get {
            return held;
        }
    }

    private Gtk.Revealer revealer;
    // Straight after the login screen the indicators it did not have wait for the afterimage to go
    private bool held = false;
    private bool held_reveal = false;

    public IndicatorEntry (Indicator base_indicator, Services.PopoverManager popover_manager) {
        Object (
            base_indicator: base_indicator,
            popover_manager: popover_manager
        );
    }

    class construct {
        set_css_name ("indicator");
    }

    construct {
        display_widget = base_indicator.get_display_widget ();
        halign = Gtk.Align.START;
        name = base_indicator.code_name + "/entry";
        add_css_class (base_indicator.code_name);

        if (display_widget == null) {
            return;
        }

        revealer = new Gtk.Revealer () {
            child = display_widget
        };
        revealer.add_css_class ("composited-indicator");

        switch (base_indicator.code_name) {
            case Indicator.APP_LAUNCHER:
                revealer.transition_type = SLIDE_RIGHT;
                break;
            case Indicator.DATETIME:
            case "weather":
                revealer.transition_type = SLIDE_DOWN;
                break;
            default:
                revealer.transition_type = SLIDE_LEFT;
                break;
        }

        revealer.notify["child-revealed"].connect (() => notify_property ("should-show-indicator"));
        revealer.notify["reveal-child"].connect (() => notify_property ("should-show-indicator"));

        child = revealer;

        base_indicator.close.connect (() => popover_manager.current_indicator = null);

        if (base_indicator is Services.RemoteIndicator) {
            connect_remote ((Services.RemoteIndicator) base_indicator);
        }

        // Oculus: the highlight is derived from the popover manager's state by every entry, instead of the manager
        // clearing it on the previous entry only (elementary/wingpanel#748). Only CHECKED is touched, never the
        // flags GTK manages itself (hover, focus).
        popover_manager.notify["current-indicator"].connect (update_checked);
        update_checked ();

        base_indicator.notify["visible"].connect (() => {
            popover_manager.current_indicator = null; // order will be changed so close open popover

            set_reveal (base_indicator.visible);
        });

        var gesture_controller = new Gtk.GestureClick ();
        add_controller (gesture_controller);

        gesture_controller.pressed.connect ((_gesture_controller, n_press, x, y) => {
            // Oculus: an indicator without a popover widget (the StatusNotifierItem tray) handles its own clicks;
            // opening a popover for it would show an empty one.
            if (indicator_widget == null) {
                return;
            }

            popover_manager.current_indicator = popover_manager.current_indicator == this ? null : this;
            _gesture_controller.set_state (CLAIMED);
        });

        var motion_controller = new Gtk.EventControllerMotion () {
            propagation_phase = CAPTURE
        };
        add_controller (motion_controller);

        motion_controller.enter.connect (() => {
            // If something is open and it's not us, open us. This implements the scrubbing behavior. The plugin builds
            // its popover when asked for it, so with nothing open do not even ask.
            if (popover_manager.current_indicator != null && popover_manager.current_indicator != this && indicator_widget != null) {
                popover_manager.current_indicator = this;
            }
        });

        var afterimage = Services.Afterimage.get_default ();
        if (afterimage.known) {
            follow_afterimage ();
        } else {
            held = true;
            afterimage.notify["known"].connect (follow_afterimage);
        }

        set_reveal (base_indicator.visible);
    }

    /** Builds the popover ahead of its first use. Another process draws a remote indicator's */
    public void prepare_popover () {
        popover_prepared = true;
        if (display_widget != null && !(base_indicator is Services.RemoteIndicator) && indicator_widget != null) {
            ensure_popover ();
        }
    }

    public void popup () {
        ensure_popover ();
        popover.popup ();
    }

    /** Puts the plugin's widget into the popover, without showing it */
    public void ensure_popover () {
        popover_prepared = true;
        if (popover != null) {
            return;
        }

        popover = new Gtk.Popover () {
            child = indicator_widget,
            has_arrow = false,
            position = BOTTOM,
            autohide = false
        };
        popover.add_css_class ("indicator");
        popover.closed.connect (on_popover_closed);
        popover.set_parent (this);
    }

    public void popdown () {
        if (popover != null) {
            popover.popdown ();
        }
    }

    /** Lets go of the plugin's widget, which outlives this entry */
    public void drop_popover () {
        if (popover != null) {
            popover.closed.disconnect (on_popover_closed);
            popover.child = null;
            popover.unparent ();
            popover = null;
        }
    }

    public override void dispose () {
        drop_popover ();
        base.dispose ();
    }

    // Our own popdown () comes after current_indicator has moved on; this is a popover that went by itself
    private void on_popover_closed () {
        close_if_current ();
    }

    /* The login screen had some of these, so they are in the picture gala shows: here at once, not sliding in again.
     * The others wait for the picture to go */
    private void follow_afterimage () {
        var afterimage = Services.Afterimage.get_default ();
        held = false;
        if (afterimage.showing) {
            if (shown_in_greeter (base_indicator.code_name)) {
                var duration = revealer.transition_duration;
                revealer.transition_duration = 0;
                Timeout.add (300, () => {
                    revealer.transition_duration = duration;
                    return Source.REMOVE;
                });
            } else {
                held = true;
                afterimage.finished.connect (release_hold);
            }
        }

        set_reveal (held_reveal);
    }

    private void release_hold () {
        held = false;
        set_reveal (held_reveal);
    }

    /* What another process reports of an indicator it draws; its surface is over ours, so we see none of it */
    private void connect_remote (Services.RemoteIndicator remote) {
        remote.open_requested.connect (() => popover_manager.current_indicator = this);
        remote.close_requested.connect (close_if_current);
        remote.closed_by_client.connect ((serial) => {
            if (serial == remote.serial) {
                close_if_current ();
            }
        });
        remote.cycle_requested.connect ((backward) => {
            if (popover_manager.current_indicator == this) {
                popover_manager.cycle_requested (backward);
            }
        });
        remote.entered.connect (() => {
            // Scrubbing: what cannot be opened from here still closes what is open
            if (popover_manager.current_indicator != null && popover_manager.current_indicator != this) {
                popover_manager.current_indicator = remote.can_open ? this : null;
            }
        });
    }

    private void close_if_current () {
        if (popover_manager.current_indicator == this) {
            popover_manager.current_indicator = null;
        }
    }

    /** The indicators that register in the greeter (see get_indicator () of each panel plugin) */
    private static bool shown_in_greeter (string code_name) {
        switch (code_name) {
            case Indicator.KEYBOARD:
            case Indicator.SOUND:
            case Indicator.NETWORK:
            case Indicator.BLUETOOTH:
            case Indicator.POWER:
            case Indicator.QUICKSETTINGS:
                return true;
            default:
                return false;
        }
    }

    private void update_checked () {
        if (popover_manager.current_indicator == this) {
            set_state_flags (CHECKED, false);
        } else {
            unset_state_flags (CHECKED);
        }

        // Make sure the old background is not left painted if a CSS transition stalls
        queue_draw ();
    }

    private void set_reveal (bool reveal) {
        if (!reveal && popover_manager.current_indicator == this) {
            popover_manager.current_indicator = null;
        }

        held_reveal = reveal;
        if (held) {
            return;
        }

        revealer.set_reveal_child (reveal);
    }

    public static int compare_func (Wingpanel.Widgets.IndicatorEntry? a, Wingpanel.Widgets.IndicatorEntry? b) {
        if (a == null) {
            return (b == null) ? 0 : -1;
        }

        if (b == null) {
            return 1;
        }

        int order = get_order (a) - get_order (b);

        /*
         * Whenever two different entries  are not part of the default order list,
         * we sort them using their individual name hints.
         */
        if (order == 0) {
            order = strcmp (a.base_indicator.code_name.down (), b.base_indicator.code_name.down ());
        }

        return order.clamp (-1, 1);
    }

    private static int get_order (Wingpanel.Widgets.IndicatorEntry node) {
        switch (node.base_indicator.code_name) {
            case Indicator.NIGHT_LIGHT: return 1;
            case Indicator.KEYBOARD: return 2;
            case Indicator.SOUND: return 3;
            case Indicator.NETWORK: return 4;
            case Indicator.BLUETOOTH: return 5;
            case Indicator.POWER: return 6;
            case Indicator.MESSAGES: return 7;
            case Indicator.QUICKSETTINGS: return 8;
            default: return 0;
        }
    }
}
