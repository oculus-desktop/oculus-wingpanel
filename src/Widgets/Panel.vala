/*
 * Copyright 2011-2020 elementary, Inc. (https://elementary.io)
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

public class Wingpanel.Widgets.Panel : Granite.Bin {
    private static Settings panel_settings = new Settings ("io.elementary.desktop.wingpanel");

    public Services.PopoverManager popover_manager { get; construct; }

    private ListStore all_indicator_entries;
    private Gtk.CustomFilter visible_indicator_entries_filter;
    private Gtk.FilterListModel visible_indicator_entries;
    private Gtk.SortListModel sorted_indicator_entries;

    private double current_scroll_delta = 0;
    // Asked to open while the panel was still starting, for when it appears
    private string? pending_toggle = null;
    private bool prebuilding = false;
    private uint prebuild_id = 0;

    /** How long after the panel appears the popovers are built ahead of their first use */
    public static uint prebuild_delay_ms = 2000;

    public Panel (Services.PopoverManager popover_manager) {
        Object (popover_manager : popover_manager);
    }

    class construct {
        set_css_name ("panel");
    }

    construct {
        hexpand = true;
        vexpand = true;

        all_indicator_entries = new ListStore (typeof (IndicatorEntry));

        visible_indicator_entries_filter = new Gtk.CustomFilter (visible_indicators_filter_func);
        visible_indicator_entries = new Gtk.FilterListModel (
            all_indicator_entries,
            visible_indicator_entries_filter
        );

        sorted_indicator_entries = new Gtk.SortListModel (
            visible_indicator_entries,
            new Gtk.CustomSorter (IndicatorEntry.compare_func)
        );

        var left_indicator_entries = new Gtk.FilterListModel (
            sorted_indicator_entries,
            new Gtk.CustomFilter (left_indicators_filter_func)
        );
        var center_indicator_entries = new Gtk.FilterListModel (
            sorted_indicator_entries,
            new Gtk.CustomFilter (center_indicators_filter_func)
        );
        var right_indicator_entries = new Gtk.FilterListModel (
            sorted_indicator_entries,
            new Gtk.CustomFilter (right_indicators_filter_func)
        );

        var left_menubar = new IndicatorBar (left_indicator_entries);

        var center_menubar = new IndicatorBar (center_indicator_entries);

        var right_menubar = new IndicatorBar (right_indicator_entries);

        var center_box = new Gtk.CenterBox ();
        center_box.set_start_widget (left_menubar);
        center_box.set_center_widget (center_menubar);
        center_box.set_end_widget (right_menubar);

        child = center_box;

        // After the bars, which have the entry in place by the time this hears of it
        visible_indicator_entries.items_changed.connect (() => {
            if (pending_toggle != null && find_visible (pending_toggle) != null) {
                open_pending_later (this);
            }
        });
        // Whatever is opened in the meantime is what the person wants now
        popover_manager.notify["current-indicator"].connect (() => pending_toggle = null);

        unowned var indicator_manager = IndicatorManager.get_default ();
        indicator_manager.indicator_added.connect (add_indicator);
        indicator_manager.indicator_removed.connect (remove_indicator);

        foreach (var indicator in indicator_manager.get_indicators ()) {
            add_indicator (indicator);
        }

        var gesture_controller = new Gtk.GestureClick ();
        add_controller (gesture_controller);

        gesture_controller.pressed.connect ((_gesture_controller, n_press, x, y) => {
            begin_drag (x, y);
            _gesture_controller.set_state (CLAIMED);
            _gesture_controller.reset ();
        });

        var scroll_controller = new Gtk.EventControllerScroll (BOTH_AXES);
        add_controller (scroll_controller);

        scroll_controller.scroll_end.connect (() => current_scroll_delta = 0);
        scroll_controller.scroll.connect ((dx, dy) => {
            if (!panel_settings.get_boolean ("scroll-to-switch-workspaces")) {
                return Gdk.EVENT_PROPAGATE;
            }

            if (current_scroll_delta == 0) {
                Services.WMDBus.switch_workspace.begin (dx < 0 || dy < 0);
            }

            current_scroll_delta += dx + dy;

            if (current_scroll_delta.abs () > 1) { // Balance between reactive and ignoring misinput
                current_scroll_delta = 0;
            }
        });

        popover_manager.cycle_requested.connect ((backward) => cycle (backward ? Gtk.DirectionType.TAB_BACKWARD : Gtk.DirectionType.TAB_FORWARD));

        var cycle_action = new SimpleAction ("cycle", null);
        cycle_action.activate.connect (() => cycle (TAB_FORWARD));

        var cycle_back_action = new SimpleAction ("cycle-back", null);
        cycle_back_action.activate.connect (() => cycle (TAB_BACKWARD));

        var action_group = new SimpleActionGroup ();
        action_group.add_action (cycle_action);
        action_group.add_action (cycle_back_action);

        insert_action_group ("panel", action_group);

        var cycle_shortcut = new Gtk.Shortcut (
            new Gtk.KeyvalTrigger (Gdk.Key.Tab, CONTROL_MASK),
            new Gtk.NamedAction ("panel.cycle")
        );
        var cycle_back_shortcut = new Gtk.Shortcut (
            new Gtk.KeyvalTrigger (Gdk.Key.Tab, CONTROL_MASK | SHIFT_MASK),
            new Gtk.NamedAction ("panel.cycle-back")
        );

        var shortcut_controller = new Gtk.ShortcutController () {
            propagation_phase = CAPTURE,
            propagation_limit = NONE // we need to listen to popover events
        };
        shortcut_controller.add_shortcut (cycle_shortcut);
        shortcut_controller.add_shortcut (cycle_back_shortcut);

        add_controller (shortcut_controller);

        // Building a popover the first time it is wanted makes that opening stutter, so build them once all is calm
        prebuild_id = prebuild_later (this);
    }

    // Static and through a weak reference, so that the sources do not keep the panel alive: a panel that lives on goes
    // on making entries for new indicators
    private static uint prebuild_later (Panel panel) {
        var weak_panel = WeakRef (panel);
        return Timeout.add (prebuild_delay_ms, () => {
            var alive = (Panel?) weak_panel.get ();
            if (alive != null) {
                alive.prebuild_id = 0;
                alive.prebuilding = true;
                alive.schedule_prebuild ();
            }

            return Source.REMOVE;
        }, Priority.LOW);
    }

    private static uint prebuild_when_idle (Panel panel) {
        var weak_panel = WeakRef (panel);
        return Idle.add (() => {
            var alive = (Panel?) weak_panel.get ();
            return alive != null && alive.prebuild_next ();
        }, Priority.LOW);
    }

    public override void dispose () {
        if (prebuild_id != 0) {
            Source.remove (prebuild_id);
            prebuild_id = 0;
        }

        prebuilding = false;
        base.dispose ();
    }

    private void schedule_prebuild () {
        if (prebuilding && prebuild_id == 0) {
            prebuild_id = prebuild_when_idle (this);
        }
    }

    // One each time, so that input and drawing get their turn in between
    private bool prebuild_next () {
        for (var i = 0; i < all_indicator_entries.get_n_items (); i++) {
            var entry = (IndicatorEntry) all_indicator_entries.get_item (i);
            if (!entry.popover_prepared) {
                entry.prepare_popover ();
                return Source.CONTINUE;
            }
        }

        prebuild_id = 0;
        return Source.REMOVE;
    }

    private void begin_drag (double x, double y) {
        popover_manager.current_indicator = null;

        var background_manager = Services.BackgroundManager.get_default ();
        background_manager.begin_grab_focused_window ((int) x, (int) y);
    }

    private void cycle (Gtk.DirectionType direction) {
        var current = popover_manager.current_indicator;
        if (current == null) {
            return;
        }

        // Step over what another process draws and cannot be asked to open
        IndicatorEntry? sibling = current;
        do {
            var previous = sibling;
            sibling = direction == TAB_FORWARD ? get_next_indicator (previous) : get_previous_indicator (previous);
            if (sibling == previous) {
                sibling = null;
            }
        } while (sibling != null && sibling.base_indicator is Services.RemoteIndicator && !sibling.can_open);

        if (sibling != null) {
            popover_manager.current_indicator = sibling;
        }
    }

    private IndicatorEntry get_next_indicator (IndicatorEntry current) {
        var current_entry_pos = 0u;
        for (var i = 0; i < sorted_indicator_entries.get_n_items (); i++) {
            var indicator_entry = (IndicatorEntry) sorted_indicator_entries.get_item (i);
            if (indicator_entry == current) {
                current_entry_pos = i;
                break;
            }
        }

        var new_entry_pos = (current_entry_pos + 1).clamp (0, sorted_indicator_entries.get_n_items ());
        return (IndicatorEntry) sorted_indicator_entries.get_item (new_entry_pos);
    }

    private IndicatorEntry? get_previous_indicator (IndicatorEntry current) {
        var current_entry_pos = 0u;
        for (var i = 0; i < sorted_indicator_entries.get_n_items (); i++) {
            var indicator_entry = (IndicatorEntry) sorted_indicator_entries.get_item (i);
            if (indicator_entry == current) {
                current_entry_pos = i;
                break;
            }
        }

        var new_entry_pos = (current_entry_pos - 1).clamp (0, sorted_indicator_entries.get_n_items ());
        return (IndicatorEntry) sorted_indicator_entries.get_item (new_entry_pos);
    }

    private void add_indicator (Indicator indicator) {
        var indicator_entry = new IndicatorEntry (indicator, popover_manager);

        all_indicator_entries.append (indicator_entry);

        indicator_entry.notify["should-show-indicator"].connect (() =>
            visible_indicator_entries_filter.changed (DIFFERENT)
        );

        schedule_prebuild ();
    }

    private void remove_indicator (Indicator indicator) {
        for (var i = 0; i < all_indicator_entries.get_n_items (); i++) {
            var indicator_entry = (IndicatorEntry) all_indicator_entries.get_item (i);
            if (indicator_entry.base_indicator == indicator) {
                if (popover_manager.current_indicator == indicator_entry) {
                    popover_manager.current_indicator = null;
                }

                indicator_entry.drop_popover ();
                all_indicator_entries.remove (i);
            }
        }
    }

    private static bool visible_indicators_filter_func (Object item) requires (item is IndicatorEntry) {
        return ((IndicatorEntry) item).should_show_indicator;
    }

    private static bool left_indicators_filter_func (Object item) requires (item is IndicatorEntry) {
        return ((IndicatorEntry) item).base_indicator.code_name == Indicator.APP_LAUNCHER;
    }

    private static bool center_indicators_filter_func (Object item) requires (item is IndicatorEntry) {
        unowned var code_name = ((IndicatorEntry) item).base_indicator.code_name;
        // Oculus: the weather sits right of the clock; sorting by name keeps it there
        return code_name == Indicator.DATETIME || code_name == "weather";
    }

    private static bool right_indicators_filter_func (Object item) requires (item is IndicatorEntry) {
        return !left_indicators_filter_func (item) && !center_indicators_filter_func (item);
    }

    public void toggle_indicator (string name) {
        var indicator_entry_to_toggle = find_visible (name);

        if (indicator_entry_to_toggle == null && is_starting (name)) {
            pending_toggle = pending_toggle == name ? null : name;
            return;
        }

        pending_toggle = null;

        if (indicator_entry_to_toggle != null && indicator_entry_to_toggle.base_indicator is Services.RemoteIndicator
            && !indicator_entry_to_toggle.can_open) {
            return;
        }

        popover_manager.current_indicator = (
            popover_manager.current_indicator == indicator_entry_to_toggle ?
            null :
            indicator_entry_to_toggle
        );
    }

    private IndicatorEntry? find_visible (string name) {
        for (var i = 0; i < visible_indicator_entries.get_n_items (); i++) {
            var indicator_entry = (IndicatorEntry) visible_indicator_entries.get_item (i);
            if (indicator_entry.base_indicator.code_name == name) {
                return indicator_entry;
            }
        }

        return null;
    }

    /** Whether the named indicator may only be missing because the panel has just started */
    private bool is_starting (string name) {
        for (var i = 0; i < all_indicator_entries.get_n_items (); i++) {
            var indicator_entry = (IndicatorEntry) all_indicator_entries.get_item (i);
            if (indicator_entry.base_indicator.code_name == name) {
                return indicator_entry.waiting;
            }
        }

        return false;
    }

    // Once the list that reported it has settled
    private static void open_pending_later (Panel panel) {
        var weak_panel = WeakRef (panel);
        Idle.add (() => {
            var alive = (Panel?) weak_panel.get ();
            if (alive != null && alive.pending_toggle != null) {
                var entry = alive.find_visible (alive.pending_toggle);
                if (entry != null) {
                    alive.pending_toggle = null;
                    alive.popover_manager.current_indicator = entry;
                }
            }

            return Source.REMOVE;
        });
    }
}
