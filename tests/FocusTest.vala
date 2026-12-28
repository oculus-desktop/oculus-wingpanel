/* SPDX-License-Identifier: GPL-3.0-or-later */
// The focus gala's plugin takes note of and gives back around a popover, under a headless gala with the plugin (see
// gala/focus-test.sh). The panel asks without waiting, so gala may hand the panel the keyboard before it is asked to
// remember who had it.

[DBus (name = "com.oculusdesktop.gala.WingpanelInterface")]
interface Plugin : Object {
    public abstract async void initialize (int panel_height) throws GLib.Error;
    public abstract async void remember_focused_window () throws GLib.Error;
    public abstract async void restore_focused_window () throws GLib.Error;
}

void spin_until (owned SourceFunc done) {
    var deadline = get_monotonic_time () + 20 * TimeSpan.SECOND;
    while (!done ()) {
        assert_true (get_monotonic_time () < deadline);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

void spin (uint ms) {
    var until = get_monotonic_time () + ms * TimeSpan.MILLISECOND;
    spin_until (() => get_monotonic_time () > until);
}

// A headless compositor has no keyboard, without which no window is ever focused. This one is there as long as the
// session is, which is as long as this program
DBusConnection keyboard_owner;

void plug_in_keyboard () {
    const string NAME = "org.gnome.Mutter.RemoteDesktop";
    const string SESSION_INTERFACE = "org.gnome.Mutter.RemoteDesktop.Session";
    try {
        keyboard_owner = Bus.get_sync (BusType.SESSION);
        unowned var bus = keyboard_owner;
        string session;
        bus.call_sync (
            NAME, "/org/gnome/Mutter/RemoteDesktop", NAME, "CreateSession", null, new VariantType ("(o)"),
            DBusCallFlags.NONE, -1
        ).get ("(o)", out session);
        bus.call_sync (NAME, session, SESSION_INTERFACE, "Start", null, null, DBusCallFlags.NONE, -1);
        // Left Shift, down and up
        foreach (var down in new bool[] { true, false }) {
            bus.call_sync (
                NAME, session, SESSION_INTERFACE, "NotifyKeyboardKeycode", new Variant ("(ub)", 42, down), null,
                DBusCallFlags.NONE, -1
            );
        }
    } catch (Error e) {
        error (e.message);
    }
}

Plugin plugin;
// Two windows of an app, `recent` the one in use, and a surface like the panel's
Gtk.Window older;
Gtk.Window recent;
Gtk.Window panel;

void call (owned SourceFunc done) {
    // gala has to have handled both the windows' requests and the call
    spin (300);
    spin_until ((owned) done);
    spin (300);
}

void remember () {
    var answered = false;
    plugin.remember_focused_window.begin ((object, result) => {
        try {
            plugin.remember_focused_window.end (result);
        } catch (Error e) {
            error (e.message);
        }
        answered = true;
    });
    call (() => answered);
}

void restore () {
    var answered = false;
    plugin.restore_focused_window.begin ((object, result) => {
        try {
            plugin.restore_focused_window.end (result);
        } catch (Error e) {
            error (e.message);
        }
        answered = true;
    });
    call (() => answered);
}

void take_keyboard () {
    GtkLayerShell.set_keyboard_mode (panel, EXCLUSIVE);
    spin_until (() => panel.is_active);
}

void open_windows () {
    // The panel first, as at login
    panel = new Gtk.Window () { default_height = 32 };
    GtkLayerShell.init_for_window (panel);
    GtkLayerShell.set_layer (panel, TOP);
    GtkLayerShell.set_anchor (panel, TOP, true);
    GtkLayerShell.set_anchor (panel, LEFT, true);
    GtkLayerShell.set_anchor (panel, RIGHT, true);
    GtkLayerShell.set_keyboard_mode (panel, ON_DEMAND);
    panel.present ();
    spin (500);

    older = new Gtk.Window () { title = "older", default_width = 300, default_height = 200 };
    older.present ();
    spin_until (() => older.is_active);
    recent = new Gtk.Window () { title = "recent", default_width = 300, default_height = 200 };
    recent.present ();
    spin_until (() => recent.is_active);
}

void close_windows () {
    panel.destroy ();
    recent.destroy ();
    older.destroy ();
    spin (300);
}

// The popover closes: the panel no longer wants the keyboard, and asks for the window that had it
void close_popover_and_check () {
    GtkLayerShell.set_keyboard_mode (panel, ON_DEMAND);
    restore ();
    spin_until (() => recent.is_active);
    assert_false (panel.is_active);
}

void test_remembered_first () {
    open_windows ();
    assert_true (recent.is_active);
    remember ();
    take_keyboard ();
    close_popover_and_check ();
    close_windows ();
}

void test_panel_focused_first () {
    open_windows ();
    take_keyboard ();
    remember ();
    close_popover_and_check ();
    close_windows ();
}

int main (string[] args) {
    GLib.Test.init (ref args);
    // Only ever a gala that the script has started for this test
    if (Environment.get_variable ("WINGPANEL_GALA_SESSION") == null || !Gtk.init_check () ||
        !(Gdk.Display.get_default () is Gdk.Wayland.Display)) {
        return 77;
    }
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    plug_in_keyboard ();

    var ready = false;
    Bus.get_proxy.begin<Plugin> (
        BusType.SESSION, "com.oculusdesktop.gala.WingpanelInterface", "/com/oculusdesktop/gala/WingpanelInterface",
        DBusProxyFlags.NONE, null, (object, result) => {
            try {
                plugin = Bus.get_proxy.end<Plugin> (result);
            } catch (Error e) {
                error (e.message);
            }
            plugin.initialize.begin (32, () => ready = true);
        }
    );
    spin_until (() => ready);

    var suite = new TestSuite ("focus");
    suite.add (new TestCase ("remembered-first", () => {}, (fixture) => test_remembered_first (), () => {}));
    suite.add (new TestCase ("panel-focused-first", () => {}, (fixture) => test_panel_focused_first (), () => {}));
    TestSuite.get_root ().add_suite ((owned) suite);
    return GLib.Test.run ();
}
