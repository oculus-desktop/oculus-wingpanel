/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * The surface a single indicator is drawn on: a see-through strip as tall as the panel over the panel, which only takes
 * input where the indicator is. gala keeps it with the panel.
 */
public class Wingpanel.Child.ChildWindow : Gtk.Window {
    // The panel's background and highlight are the panel's to draw: drawn twice they would be darker
    private const string CSS = """
        window.indicator-host,
        panel.remote,
        panel.remote.maximized,
        panel.remote > fixed {
            background: none;
            box-shadow: none;
        }

        panel.remote indicator:checked > revealer {
            background: none;
        }
    """;

    public ChildPanel panel { get; construct; }

    private Services.WaylandRegistry? wayland_registry = null;
    private OculusDesktop.PanelAttach? attach = null;

    public ChildWindow (ChildPanel panel) {
        Object (panel: panel);
    }

    construct {
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (CSS);
        Gtk.StyleContext.add_provider_for_display (
            Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1
        );

        GtkLayerShell.init_for_window (this);
        GtkLayerShell.set_namespace (this, "wingpanel-indicator");
        GtkLayerShell.set_layer (this, TOP);
        GtkLayerShell.set_anchor (this, TOP, true);
        GtkLayerShell.set_anchor (this, LEFT, true);
        GtkLayerShell.set_anchor (this, RIGHT, true);
        GtkLayerShell.set_exclusive_zone (this, -1);
        GtkLayerShell.set_keyboard_mode (this, ON_DEMAND);

        remove_css_class (Granite.STYLE_CLASS_BACKGROUND);
        add_css_class ("indicator-host");
        decorated = false;
        resizable = false;
        default_height = 32;
        child = panel;

        panel.keyboard_wanted.connect ((wanted) => {
            GtkLayerShell.set_keyboard_mode (this, wanted ? GtkLayerShell.KeyboardMode.EXCLUSIVE : GtkLayerShell.KeyboardMode.ON_DEMAND);
        });

        panel.placed.connect ((output, panel_height) => {
            move_to (output);
            default_height = panel_height;
            panel.opacity = panel.shown ? 1 : 0;
            queue_resize ();
        });

        // On the window: nothing need have the focus when a popover opens
        var shortcuts = new Gtk.ShortcutController () {
            propagation_phase = CAPTURE,
            propagation_limit = NONE // the popover's keys too
        };
        shortcuts.add_shortcut (cycle_shortcut (CONTROL_MASK, false));
        shortcuts.add_shortcut (cycle_shortcut (CONTROL_MASK | SHIFT_MASK, true));
        ((Gtk.Widget) this).add_controller (shortcuts);

        // After the popover's own widgets have had it
        var escape = new Gtk.ShortcutController ();
        escape.add_shortcut (new Gtk.Shortcut (
            new Gtk.KeyvalTrigger (Gdk.Key.Escape, NO_MODIFIER_MASK),
            new Gtk.CallbackAction (() => {
                panel.close_popover ();
                return Gdk.EVENT_STOP;
            })
        ));
        ((Gtk.Widget) this).add_controller (escape);

        // The keyboard going elsewhere closes the popover, as for the panel's own
        notify["is-active"].connect (() => {
            if (!is_active) {
                panel.close_popover ();
            }
        });

        ((Gtk.Widget) this).realize.connect (() => {
            get_surface ().layout.connect_after (() => update_input_region ());
            ((Gdk.Surface) get_surface ()).notify["mapped"].connect (attach_to_panel);
        });
    }

    /* GTK draws no frame at all for a window with nothing in it, which would leave the last picture of a hidden
     * indicator on the screen. So there is always one all but invisible pixel. */
    protected override void snapshot (Gtk.Snapshot snapshot) {
        var corner = Graphene.Rect ();
        corner.init (0, 0, 1, 1);
        snapshot.append_color ({ 0, 0, 0, 1.0f / 255 }, corner);
        base.snapshot (snapshot);
    }

    private Gtk.Shortcut cycle_shortcut (Gdk.ModifierType modifiers, bool backward) {
        return new Gtk.Shortcut (
            new Gtk.KeyvalTrigger (Gdk.Key.Tab, modifiers),
            new Gtk.CallbackAction (() => {
                panel.cycle (backward);
                return Gdk.EVENT_STOP;
            })
        );
    }

    private void move_to (string output) {
        var monitors = get_display ().get_monitors ();
        for (uint i = 0; i < monitors.get_n_items (); i++) {
            var monitor = (Gdk.Monitor) monitors.get_item (i);
            if (monitor.connector == output) {
                if (GtkLayerShell.get_monitor (this) != monitor) {
                    GtkLayerShell.set_monitor (this, monitor);
                }

                return;
            }
        }
    }

    private void update_input_region () {
        var region = new Cairo.Region ();
        if (panel.shown) {
            Graphene.Rect bounds;
            if (panel.entry.compute_bounds (this, out bounds)) {
                region.union_rectangle ({
                    (int) bounds.origin.x, (int) bounds.origin.y, (int) bounds.size.width, (int) bounds.size.height
                });
            }
        }

        get_surface ().set_input_region (region);
    }

    /* Without this the panel would be raised over the indicator when it takes the keyboard, and would not take it along
     * when it hides for a full screen window */
    private void attach_to_panel () {
        var surface = get_surface () as Gdk.Wayland.Surface;
        if (surface == null || !((Gdk.Surface) surface).mapped) {
            return;
        }

        if (wayland_registry == null) {
            wayland_registry = new Services.WaylandRegistry (((Gdk.Wayland.Display) get_display ()).get_wl_display ());
            wayland_registry.global.connect (registry_handle_global);
            wayland_registry.done.connect (() => {
                if (attach == null) {
                    warning ("This compositor cannot keep the indicator with the panel");
                }
            });
            return;
        }

        if (attach != null) {
            attach_surface (surface);
        }
    }

    private void attach_surface (Gdk.Wayland.Surface surface) {
        attach.attach (surface.get_wl_surface ());
        ((Gdk.Wayland.Display) get_display ()).get_wl_display ().flush ();
    }

    private void registry_handle_global (Wl.Registry registry, uint32 name, string @interface, uint32 version) {
        if (@interface != "oculus_panel_attach_v1") {
            return;
        }

        attach = registry.bind<OculusDesktop.PanelAttach> (name, ref OculusDesktop.PanelAttach.iface, 1);
        var surface = get_surface () as Gdk.Wayland.Surface;
        if (surface != null && ((Gdk.Surface) surface).mapped) {
            attach_surface (surface);
        }
    }
}
