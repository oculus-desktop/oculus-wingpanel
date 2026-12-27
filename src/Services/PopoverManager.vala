/*
 * Copyright 2026 elementary, Inc. (https://elementary.io)
 *           2011-2015 Ikey Doherty <ikey@solus-project.com>
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

public class Wingpanel.Services.PopoverManager : Object {
    public bool indicator_open { get; private set; default = false; }

    /** Another process draws the open popover, and it is that process that needs the keyboard */
    public bool remote_open {
        get {
            return _current_indicator != null && _current_indicator.base_indicator is RemoteIndicator;
        }
    }

    public signal void cycle_requested (bool backward);

    private Gtk.Popover popover;

    private Wingpanel.Widgets.IndicatorEntry? _current_indicator = null;
    public Wingpanel.Widgets.IndicatorEntry? current_indicator {
        get {
            return _current_indicator;
        }

        set {
            // Every entry reconciles its own highlight from the notify of this property, so the setter must not
            // return early without it: whatever happened, all entries end up in sync with _current_indicator.
            change_indicator (value);
        }
    }

    // Oculus: _current_indicator is updated before anything that can re-enter (popdown, closed (), opened ()), and the
    // highlight is derived by each IndicatorEntry from current_indicator rather than being cleared here, so a missed or
    // re-entrant path can no longer leave an entry highlighted (elementary/wingpanel#748).
    private void change_indicator (Wingpanel.Widgets.IndicatorEntry? value) {
        var old = _current_indicator;
        if (old == value) {
            return;
        }

        _current_indicator = value;

        if (old != null) {
            old.display_widget.has_tooltip = true;
            old.base_indicator.closed ();

            // A remote indicator never had our popover
            if (popover.get_parent () == old) {
                if (value == null || value.base_indicator is RemoteIndicator) {
                    popover.popdown ();
                }

                popover.unparent ();
            }
        }

        if (value == null) {
            indicator_open = false;
            return;
        }

        if (old == null) {
            indicator_open = true;
        }

        value.display_widget.has_tooltip = false;

        if (value.base_indicator is RemoteIndicator) {
            // Which asks its process to show its own popover
            value.base_indicator.opened ();
            return;
        }

        popover.child = value.indicator_widget;
        popover.set_parent (value);

        // Make sure display_widget is parented beforehand
        value.base_indicator.opened ();

        // opened () may have closed or replaced us again
        if (_current_indicator == value) {
            popover.popup ();
        }
    }

    construct {
        popover = new Gtk.Popover () {
            has_arrow = false,
            position = BOTTOM,
            autohide = false
        };
        popover.add_css_class ("indicator");

        popover.closed.connect (() => {
            // Only a close of the popover that is showing the current indicator counts; the one caused by our own
            // popdown () or by switching has already been dealt with.
            if (_current_indicator != null && popover.get_parent () == _current_indicator) {
                current_indicator = null;
            }
        });
    }
}
