/*
 * Copyright (c) 2011-2015 Wingpanel Developers (http://launchpad.net/wingpanel)
 *               2026 elementary, Inc. (https://elementary.io)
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

public class Wingpanel.PanelWindow : Gtk.Window {
    private class BottomMargin : Gtk.Widget {
        public const int SIZE = 64;

        construct {
            height_request = SIZE;
        }
    }

    private Services.PopoverManager popover_manager;
    private Widgets.Panel panel;

    private Services.WaylandRegistry? wayland_registry;
    private OculusDesktop.Shell? desktop_shell;
    private OculusDesktop.SurfaceExtras? surface_extras;
    private int panel_height = 0;
    private bool initialized_background_manager = false;

    private Gtk.CssProvider? style_provider = null;
    private Services.ThemeWatcher theme_watcher;
    private Services.BackgroundState? background_state = null;
    private uint transition_duration = 0;
    /** How often the transition's style has been loaded: each time restyles everything on the display */
    public uint style_loads { get; private set; default = 0; }

    construct {
        popover_manager = new Services.PopoverManager ();

        Services.DisplayConfig.events.changed.connect (queue_resize);
        get_display ().get_monitors ().items_changed.connect (queue_resize);

        // The panel is a layer-shell surface on the top layer: anchored to the top and the sides, and it keeps windows out
        // of its way with an exclusive zone that is as tall as the panel (the margin below it is only room for shadows).
        GtkLayerShell.init_for_window (this);
        GtkLayerShell.set_namespace (this, "wingpanel");
        GtkLayerShell.set_layer (this, TOP);
        GtkLayerShell.set_anchor (this, TOP, true);
        GtkLayerShell.set_anchor (this, LEFT, true);
        GtkLayerShell.set_anchor (this, RIGHT, true);
        GtkLayerShell.set_keyboard_mode (this, ON_DEMAND);

        panel = new Widgets.Panel (popover_manager);
        panel.realize.connect (on_realize);

        var box = new Gtk.Box (VERTICAL, 0);
        box.append (panel);
        box.append (new BottomMargin ());

        child = box;
        log_button_presses ();
        remove_css_class (Granite.STYLE_CLASS_BACKGROUND);
        decorated = false;
        resizable = false;

        popover_manager.notify["indicator-open"].connect (() => {
            if (!popover_manager.indicator_open) {
                Services.BackgroundManager.get_default ().restore_window ();
            } else {
                Services.BackgroundManager.get_default ().remember_window ();
            }
        });

        theme_watcher = new Services.ThemeWatcher ();
        theme_watcher.changed.connect (() => {
            if (theme_watcher.solid) {
                panel.css_classes = {"themed"};
            } else if (background_state != null) {
                update_background (background_state, transition_duration);
            } else {
                panel.remove_css_class ("themed");
            }
        });
        if (theme_watcher.solid) {
            panel.css_classes = {"themed"};
        }

        popover_manager.notify["current-indicator"].connect (() => {
            // Keyboard activation of an indicator has no click that would give the panel the focus. A popover that
            // another process draws needs the keyboard there instead, and asks for it itself.
            var ours = popover_manager.indicator_open && !popover_manager.remote_open;
            GtkLayerShell.set_keyboard_mode (this, ours ? GtkLayerShell.KeyboardMode.EXCLUSIVE : GtkLayerShell.KeyboardMode.ON_DEMAND);
        });

        Services.BackgroundManager.get_default ().background_state_changed.connect (update_background);
    }

    /*
     * Temporary: an indicator sometimes stops reacting to all input until the panel is restarted. This records what a
     * press lands on, so that the next time shows whether it arrives at all, and where. Remove once that is understood.
     */
    private void log_button_presses () {
        var controller = new Gtk.EventControllerLegacy () {
            propagation_phase = CAPTURE
        };
        controller.event.connect ((event) => {
            if (event.get_event_type () != Gdk.EventType.BUTTON_PRESS) {
                return Gdk.EVENT_PROPAGATE;
            }

            double x, y, offset_x, offset_y;
            event.get_position (out x, out y);
            get_surface_transform (out offset_x, out offset_y);
            x -= offset_x;
            y -= offset_y;

            var path = new StringBuilder ();
            for (var widget = pick (x, y, DEFAULT); widget != null && widget != this; widget = widget.get_parent ()) {
                path.append (" < %s".printf ((widget is Widgets.IndicatorEntry) ? widget.name : widget.get_type ().name ()));
            }

            var current = popover_manager.current_indicator;
            message ("press at %.0f,%.0f open=%s on%s", x, y, current != null ? current.name : "none", path.str);
            return Gdk.EVENT_PROPAGATE;
        });
        ((Gtk.Widget) this).add_controller (controller);
    }

    private void on_realize () {
        unowned var surface = (Gdk.Toplevel) get_surface ();
        surface.enter_monitor.connect (on_enter_monitor);

        surface.notify["state"].connect (on_toplevel_state_changed);

        init_wl ();
    }

    public override void size_allocate (int width, int height, int baseline) {
        base.size_allocate (width, height, baseline);

        // The surface also holds the margin below the panel, which is only there for shadows, so the panel itself is
        // what keeps windows out of the way and what takes input
        panel_height = height - BottomMargin.SIZE;
        GtkLayerShell.set_exclusive_zone (this, panel_height);

        var surface = get_surface ();
        if (surface != null) {
            surface.set_input_region (new Cairo.Region.rectangle ({ 0, 0, width, panel_height }));
        }

        if (!initialized_background_manager) {
            Services.BackgroundManager.initialize (panel.get_height ());
            initialized_background_manager = true;
        }
    }

    private Gdk.Monitor? get_primary_monitor () {
        var connector = Services.DisplayConfig.get_primary_connector ();
        if (connector == null) {
            return null;
        }

        var monitors = get_display ().get_monitors ();
        for (uint i = 0; i < monitors.get_n_items (); i++) {
            var monitor = (Gdk.Monitor) monitors.get_item (i);
            if (monitor.connector == connector) {
                return monitor;
            }
        }

        return null;
    }

    private void on_enter_monitor (Gdk.Monitor new_monitor) {
        new_monitor.notify["geometry"].connect (queue_resize);
        new_monitor.notify["scale"].connect (queue_resize);
        new_monitor.notify["scale-factor"].connect (queue_resize);

        queue_resize ();
    }

    private void on_toplevel_state_changed (Object obj, ParamSpec pspec) requires (obj is Gdk.Toplevel) {
        unowned var toplevel = (Gdk.Toplevel) obj;
        // A remote popover takes the focus from the panel; its own process says when it goes
        if (!(Gdk.ToplevelState.FOCUSED in toplevel.state) && !popover_manager.remote_open) {
            popover_manager.current_indicator = null;
        }
    }

    public void toggle_indicator (string name) {
        panel.toggle_indicator (name);
    }

    private void registry_handle_global (Wl.Registry wl_registry, uint32 name, string @interface, uint32 version) {
        if (desktop_shell != null || @interface != "oculus_desktop_shell_v1") {
            return;
        }

        desktop_shell = wl_registry.bind<OculusDesktop.Shell> (name, ref OculusDesktop.Shell.iface, uint32.min (version, 2));
        if (desktop_shell.get_version () < 2 || !(get_surface () is Gdk.Wayland.Surface)) {
            return;
        }

        // The shell holds off showing itself until its panels are up, and this is how it learns that this is one
        unowned var wl_surface = ((Gdk.Wayland.Surface) get_surface ()).get_wl_surface ();
        surface_extras = desktop_shell.get_surface_extras (wl_surface);
        surface_extras.set_hide_mode (NEVER);

        // What is behind the panel may have been reported first
        if (background_state != null) {
            update_background (background_state, transition_duration);
        }
    }

    private void init_wl () {
        if (wayland_registry != null) {
            return;
        }

        unowned var display = Gdk.Display.get_default ();
        if (!(display is Gdk.Wayland.Display)) {
            return; // the tests run the panel under X11
        }

        wayland_registry = new Services.WaylandRegistry (((Gdk.Wayland.Display) display).get_wl_display ());
        wayland_registry.global.connect (registry_handle_global);
    }

    private void update_background (Services.BackgroundState state, uint animation_duration) {
        if (style_provider == null) {
            style_provider = new Gtk.CssProvider ();
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (),
                style_provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            );
        }

        // Loading a style restyles everything on the display, so only when it says something else
        if (style_loads == 0 || animation_duration != transition_duration) {
            string css = """
                panel {
                    transition: all %ums cubic-bezier(0.4, 0, 0.2, 1);
                }
            """.printf (animation_duration);

            style_provider.load_from_string (css);
            style_loads++;
        }

        background_state = state;
        transition_duration = animation_duration;

        // A solid theme colors the panel itself, whatever is behind it
        if (theme_watcher.solid) {
            panel.css_classes = {"themed"};
            return;
        }

        switch (state) {
            case Services.BackgroundState.DARK :
                panel.css_classes = {"color-light"};
                break;
            case Services.BackgroundState.LIGHT:
                panel.css_classes = {"color-dark"};
                break;
            case Services.BackgroundState.MAXIMIZED:
                panel.css_classes = {"maximized"};
                break;
            case Services.BackgroundState.TRANSLUCENT_DARK:
                panel.css_classes = {
                    "color-light",
                    "translucent"
                };
                break;
            case Services.BackgroundState.TRANSLUCENT_LIGHT:
                panel.css_classes = {
                    "color-dark",
                    "translucent"
                };
                break;
        }

        if (surface_extras == null) {
            return;
        }

        switch (state) {
            case Services.BackgroundState.DARK :
            case Services.BackgroundState.LIGHT:
            case Services.BackgroundState.MAXIMIZED:
                surface_extras.remove_blur ();
                break;
            case Services.BackgroundState.TRANSLUCENT_DARK:
            case Services.BackgroundState.TRANSLUCENT_LIGHT:
                surface_extras.add_blur (0, 0, 0, BottomMargin.SIZE, 0);
                break;
        }
    }

    public override void measure (
        Gtk.Orientation orientation,
        int for_size,
        out int minimum,
        out int natural,
        out int minimum_baseline,
        out int natural_baseline
    ) {
        if (orientation != HORIZONTAL) {
            base.measure (orientation, for_size, out minimum, out natural, out minimum_baseline, out natural_baseline);
            return;
        }

        minimum_baseline = natural_baseline = -1;

        var monitor_width = int.MAX;

        // Gala always puts the panel on the primary monitor, so size for that one. The monitor
        // the surface is currently on can be the wrong one (e.g. at startup), and a panel that is
        // too wide then overlaps both monitors and never corrects itself.
        Gdk.Monitor? monitor = get_primary_monitor ();
        if (monitor == null) {
            unowned var surface = get_surface ();
            if (surface != null) {
                monitor = get_display ().get_monitor_at_surface (surface);
            }
        }

        if (monitor != null) {
            monitor_width = monitor.geometry.width;
        }

        if (!Services.DisplayConfig.is_logical_layout ()) {
            monitor_width /= get_scale_factor ();
        }

        minimum = natural = monitor_width;
    }
}
