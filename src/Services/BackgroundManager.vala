/*
 * Copyright (c) 2011-2015 Wingpanel Developers (http://launchpad.net/wingpanel)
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

namespace Wingpanel.Services {
    public enum BackgroundState {
        LIGHT,
        DARK,
        MAXIMIZED,
        TRANSLUCENT_DARK,
        TRANSLUCENT_LIGHT
    }

    [DBus (name = "com.oculusdesktop.gala.WingpanelInterface")]
    public interface InterfaceBus : Object {
        public signal void state_changed (BackgroundState state, uint animation_duration);

        public abstract async void initialize (int panel_height) throws GLib.Error;
        public abstract async void remember_focused_window () throws GLib.Error;
        public abstract async void restore_focused_window () throws GLib.Error;
        public abstract async bool begin_grab_focused_window (int x, int y) throws GLib.Error;
    }

    public class BackgroundManager : Object {
        private const string DBUS_NAME = "com.oculusdesktop.gala.WingpanelInterface";
        private const string DBUS_PATH = "/com/oculusdesktop/gala/WingpanelInterface";

        private static BackgroundManager? instance = null;

        private InterfaceBus? bus = null;
        // Counts gala's comings and goings, so that a connection made for an earlier one is dropped
        private uint generation = 0;

        // Latest state as sent from Gala
        private BackgroundState current_state = BackgroundState.LIGHT;
        private bool use_transparency = true;

        private int panel_height;

        public signal void background_state_changed (BackgroundState state, uint animation_duration);

        public static void initialize (int panel_height) {
            var manager = BackgroundManager.get_default ();
            manager.panel_height = panel_height;
            manager.start_watching_dbus ();
        }

        private BackgroundManager () {
            var panel_settings = new GLib.Settings ("io.elementary.desktop.wingpanel");

            Gtk.Settings.get_default ().notify["gtk-interface-color-scheme"].connect (() => state_updated ());

            panel_settings.changed["use-transparency"].connect (() => {
                use_transparency = panel_settings.get_boolean ("use-transparency");
                state_updated ();
            });

            use_transparency = panel_settings.get_boolean ("use-transparency");
        }

        // The connection sends these in the order they are made
        public void remember_window () {
            remember.begin ();
        }

        public void restore_window () {
            restore.begin ();
        }

        public void begin_grab_focused_window (int x, int y) {
            grab.begin (x, y);
        }

        private async void remember () {
            if (bus == null) {
                return;
            }

            try {
                yield bus.remember_focused_window ();
            } catch (Error e) {
                warning ("Remembering focused window failed: %s", e.message);
            }
        }

        private async void restore () {
            if (bus == null) {
                return;
            }

            try {
                yield bus.restore_focused_window ();
            } catch (Error e) {
                warning ("Restoring last focused window failed: %s", e.message);
            }
        }

        private async void grab (int x, int y) {
            if (bus == null) {
                return;
            }

            try {
                yield bus.begin_grab_focused_window (x, y);
            } catch (Error e) {
                warning ("Grabbing focused window failed: %s", e.message);
            }
        }

        public void start_watching_dbus () {
            Bus.watch_name (SESSION, DBUS_NAME, NONE,
                () => connect_dbus.begin (),
                () => {
                    generation++;
                    bus = null;
                    // If the Gala bus is unavailable or vanishes, fall back to maximized style,
                    // as this is most visible on all backgrounds
                    background_state_changed (BackgroundState.MAXIMIZED, 0);
                });
        }

        private async void connect_dbus () {
            debug ("Connecting to %s with panel size %d", DBUS_NAME, panel_height);

            var attempt = ++generation;
            InterfaceBus proxy;
            try {
                proxy = yield Bus.get_proxy (BusType.SESSION, DBUS_NAME, DBUS_PATH);
            } catch (Error e) {
                warning ("Connecting to \"%s\" failed: %s", DBUS_NAME, e.message);
                return;
            }

            if (attempt != generation) {
                return;
            }

            // Before initialize, after which gala may report at any time
            proxy.state_changed.connect ((state, animation_duration) => {
                current_state = state;
                state_updated (animation_duration);
            });
            bus = proxy;
            state_updated ();

            try {
                yield proxy.initialize (panel_height);
            } catch (Error e) {
                warning ("Connecting to \"%s\" failed: %s", DBUS_NAME, e.message);
            }
        }

        private void state_updated (uint animation_duration = Granite.TRANSITION_DURATION_IN_PLACE) {
            if (!use_transparency) {
                background_state_changed (BackgroundState.MAXIMIZED, animation_duration);
                return;
            }

            switch (current_state) {
                case TRANSLUCENT_DARK:
                case TRANSLUCENT_LIGHT:
                    // Prefer user preference: https://github.com/elementary/wingpanel/issues/657
                    switch (Gtk.Settings.get_default ().gtk_interface_color_scheme) {
                        case DARK:
                            background_state_changed (TRANSLUCENT_LIGHT, animation_duration);
                            break;
                        default:
                            background_state_changed (TRANSLUCENT_DARK, animation_duration);
                            break;
                    }
                    return;
                default:
                    break;
            }

            background_state_changed (current_state, animation_duration);
        }

        public static BackgroundManager get_default () {
            if (instance == null) {
                instance = new BackgroundManager ();
            }

            return instance;
        }
    }
}
