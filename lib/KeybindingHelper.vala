/*
 * Copyright 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

public class Wingpanel.KeybindingHelper : Object {
    private static Once<KeybindingHelper> instance;

    private ShellKeyGrabber? shell_key_grabber = null;

    private Gee.ArrayList<Keybinding> keybindings;
    // Asked for before the shell's proxy was there
    private HashTable<string, Variant>? pending_osd = null;

    public static unowned KeybindingHelper get_default () {
        return instance.once (() => new KeybindingHelper ());
    }

    construct {
        keybindings = new Gee.ArrayList<Keybinding> ();

        connect_grabber.begin ();
    }

    private async void connect_grabber () {
        try {
            shell_key_grabber = yield Bus.get_proxy (SESSION, "org.gnome.Shell", "/org/gnome/Shell");
        } catch (Error e) {
            warning ("Failed to get key grabber proxy: %s", e.message);
            return;
        }

        foreach (var binding in keybindings) {
            binding.attach (shell_key_grabber);
        }

        if (pending_osd != null) {
            show_osd (pending_osd);
            pending_osd = null;
        }
    }

    public void add_keybinding (string name, Settings settings, KeybindingAction action) {
        var binding = new Keybinding (name, settings, action);
        keybindings.add (binding);

        if (shell_key_grabber != null) {
            binding.attach (shell_key_grabber);
        }
    }

    public void show_osd (HashTable<string, Variant> parameters) {
        if (shell_key_grabber == null) {
            pending_osd = parameters;
            return;
        }

        send_osd.begin (parameters);
    }

    private async void send_osd (HashTable<string, Variant> parameters) {
        try {
            yield shell_key_grabber.show_osd (parameters);
        } catch (Error e) {
            warning ("Failed to show OSD: %s", e.message);
        }
    }

    public class NamedAction : Object, KeybindingAction {
        public Gtk.Widget widget { get; construct; }
        public string name { get; construct; }
        public Variant? target { get; construct; }

        public NamedAction (Gtk.Widget widget, string name, Variant? target = null) {
            Object (widget: widget, name: name, target: target);
        }

        internal void activate () {
            widget.activate_action_variant (name, target);
        }
    }

    public class SignalAction : Object, KeybindingAction {
        public signal void activated ();

        internal void activate () {
            activated ();
        }
    }

    public interface KeybindingAction : Object {
        internal abstract void activate ();
    }

    private class Keybinding : Object {
        public string name { get; construct; }
        public Settings settings { get; construct; }
        public KeybindingAction action { get; construct; }
        private ShellKeyGrabber? shell_key_grabber = null;
        private uint[] action_ids = {};
        private bool grabbing = false;
        // The setting has changed since the running grab read it
        private bool stale = false;

        public Keybinding (string name, Settings settings, KeybindingAction action) {
            Object (name: name, settings: settings, action: action);
        }

        construct {
            settings.changed.connect (on_settings_changed);
        }

        public void attach (ShellKeyGrabber grabber) {
            shell_key_grabber = grabber;
            shell_key_grabber.accelerator_activated.connect (on_accelerator_activated);
            grab.begin ();
        }

        private void on_accelerator_activated (uint action_id, HashTable<string, Variant> parameters) {
            if (action_id in action_ids) {
                action.activate ();
            }
        }

        private void on_settings_changed (string key) {
            if (key == name && shell_key_grabber != null) {
                grab.begin ();
            }
        }

        // One at a time: a change while the shell is being asked makes the running one start over
        private async void grab () {
            if (grabbing) {
                stale = true;
                return;
            }

            grabbing = true;
            do {
                stale = false;
                yield ungrab ();

                var accelerators = settings.get_strv (name);
                foreach (var accelerator in accelerators) {
                    if (stale) {
                        break;
                    }

                    try {
                        var action_id = yield shell_key_grabber.grab_accelerator (accelerator, NONE, NONE);
                        action_ids += action_id;
                    } catch (Error e) {
                        warning ("Failed to grab keybinding '%s' for accelerator '%s': %s", name, accelerator, e.message);
                    }
                }
            } while (stale);

            grabbing = false;
        }

        private async void ungrab () {
            if (action_ids.length == 0) {
                return;
            }

            var old_ids = action_ids;
            action_ids = {};
            try {
                yield shell_key_grabber.ungrab_accelerators (old_ids);
            } catch (Error e) {
                warning ("Failed to ungrab keybinding '%s': %s", name, e.message);
            }
        }
    }

    [Flags]
    private enum ActionMode {
        NONE = 0,
        NORMAL = 1 << 0,
        OVERVIEW = 1 << 1,
        LOCK_SCREEN = 1 << 2,
        UNLOCK_SCREEN = 1 << 3,
        LOGIN_SCREEN = 1 << 4,
        SYSTEM_MODAL = 1 << 5,
        LOOKING_GLASS = 1 << 6,
        POPUP = 1 << 7,
    }

    [Flags]
    private enum KeyBindingFlags {
        NONE = 0,
        PER_WINDOW = 1 << 0,
        BUILTIN = 1 << 1,
        IS_REVERSED = 1 << 2,
        NON_MASKABLE = 1 << 3,
        IGNORE_AUTOREPEAT = 1 << 4,
    }

    [DBus (name = "org.gnome.Shell")]
    private interface ShellKeyGrabber : GLib.Object {
        public signal void accelerator_activated (uint action, GLib.HashTable<string, GLib.Variant> parameters_dict);

        public abstract async uint grab_accelerator (string accelerator, ActionMode mode_flags, KeyBindingFlags grab_flags) throws GLib.DBusError, GLib.IOError;
        public abstract async bool ungrab_accelerators (uint[] actions) throws GLib.DBusError, GLib.IOError;

        [DBus (name = "ShowOSD")]
        public abstract async void show_osd (GLib.HashTable<string, GLib.Variant> parameters_dict) throws GLib.DBusError, GLib.IOError;
    }
}
