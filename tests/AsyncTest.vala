/* SPDX-License-Identifier: GPL-3.0-or-later */
// The panel's services against stand-ins that are slow to answer: nothing may wait for them on the main loop. Each
// service is one per process, so each has a single case here.

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

class Fake : Wingpanel.Indicator {
    private Gtk.Label display = new Gtk.Label ("x");

    public Fake (string code_name) {
        Object (code_name: code_name, visible: true);
    }

    public override Gtk.Widget get_display_widget () { return display; }
    public override Gtk.Widget? get_widget () { return null; }
    public override void opened () {}
    public override void closed () {}
}

[DBus (name = "com.oculusdesktop.gala.WingpanelInterface")]
class FakeInterface : Object {
    public signal void state_changed (Wingpanel.Services.BackgroundState state, uint animation_duration);

    internal int initialized = 0;
    internal int remembered = 0;
    internal int restored = 0;
    internal int grabs = 0;

    public void initialize (int height) throws Error { initialized++; }
    public void remember_focused_window () throws Error { remembered++; }
    public void restore_focused_window () throws Error { restored++; }
    public bool begin_grab_focused_window (int x, int y) throws Error {
        grabs++;
        return true;
    }
}

[DBus (name = "com.oculusdesktop.gala.Afterimage")]
class FakeAfterimage : Object {
    public bool showing { get; set; default = true; }
}

[DBus (name = "org.gnome.Mutter.DisplayConfig")]
class FakeMutter : Object {
    internal uint layout_mode = 2;
    internal string primary = "DP-1";

    public signal void monitors_changed ();

    public void get_current_state (
        out uint serial, out MutterReadMonitor[] monitors, out MutterReadLogicalMonitor[] logical_monitors,
        out HashTable<string, Variant> properties
    ) throws Error {
        serial = 1;
        monitors = {};
        MutterReadMonitorInfo info = MutterReadMonitorInfo ();
        info.connector = primary;
        info.vendor = info.product = info.serial = "test";
        MutterReadLogicalMonitor logical = MutterReadLogicalMonitor ();
        logical.scale = 1;
        logical.primary = true;
        logical.monitors = { info };
        logical.properties = new HashTable<string, Variant> (str_hash, str_equal);
        logical_monitors = { logical };
        properties = new HashTable<string, Variant> (str_hash, str_equal);
        properties["layout-mode"] = new Variant.uint32 (layout_mode);
    }
}

[DBus (name = "org.gnome.Shell")]
class FakeShell : Object {
    public signal void accelerator_activated (uint action, HashTable<string, Variant> parameters);
    internal uint delay_ms = 0;
    internal uint next = 0;
    // The accelerators held, by action
    internal HashTable<uint, string> held = new HashTable<uint, string> (direct_hash, direct_equal);
    internal string osd = "";

    public uint grab_accelerator (string accelerator, uint mode, uint flags) throws Error {
        Thread.usleep (delay_ms * 1000);
        held[++next] = accelerator;
        return next;
    }

    public bool ungrab_accelerators (uint[] actions) throws Error {
        foreach (var action in actions) held.remove (action);
        return true;
    }

    [DBus (name = "ShowOSD")]
    public void show_osd (HashTable<string, Variant> parameters) throws Error {
        osd = parameters["label"].get_string ();
    }
}

const string INTERFACE_NAME = "com.oculusdesktop.gala.WingpanelInterface";

FakeInterface background;
FakeAfterimage afterimage;
FakeMutter mutter;
FakeShell shell;
DBusConnection services;
MainContext service_context;

void own (string name, bool take = true) {
    try {
        services.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                            take ? "RequestName" : "ReleaseName",
                            take ? new Variant ("(su)", name, 0) : new Variant ("(s)", name),
                            null, DBusCallFlags.NONE, -1);
    } catch (Error e) {
        error (e.message);
    }
}

void serve () {
    var ready = new AsyncQueue<string> ();
    background = new FakeInterface ();
    afterimage = new FakeAfterimage ();
    mutter = new FakeMutter ();
    shell = new FakeShell ();
    new Thread<void*> ("services", () => {
        service_context = new MainContext ();
        service_context.push_thread_default ();
        try {
            services = new DBusConnection.for_address_sync (
                Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
            );
            services.register_object ("/com/oculusdesktop/gala/WingpanelInterface", background);
            services.register_object ("/com/oculusdesktop/gala/Afterimage", afterimage);
            services.register_object ("/org/gnome/Mutter/DisplayConfig", mutter);
            services.register_object ("/org/gnome/Shell", shell);
        } catch (Error e) {
            error (e.message);
        }
        own ("com.oculusdesktop.gala.Afterimage");
        own ("org.gnome.Mutter.DisplayConfig");
        own ("org.gnome.Shell");
        own ("org.freedesktop.portal.Desktop"); // so that GTK doesn't start the real portals
        ready.push ("ready");
        new MainLoop (service_context).run ();
        return null;
    });
    ready.pop ();
}

// Every stand-in is deaf for a while, as a busy gala or shell is
void busy (uint ms) {
    var source = new IdleSource ();
    source.set_priority (Priority.HIGH);
    source.set_callback (() => {
        Thread.usleep (ms * 1000);
        return Source.REMOVE;
    });
    source.attach (service_context);
    Thread.usleep (10000); // until it has started
}

void spin_until (owned SourceFunc done) {
    var deadline = get_monotonic_time () + 20 * TimeSpan.SECOND;
    while (!done ()) {
        assert_cmpint64 (get_monotonic_time (), CompareOperator.LT, deadline);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

void spin (uint ms) {
    var until = get_monotonic_time () + ms * TimeSpan.MILLISECOND;
    spin_until (() => get_monotonic_time () > until);
}

// The accelerators the shell holds for us, sorted
string held () {
    var names = new GenericArray<string> ();
    shell.held.foreach ((action, accelerator) => names.add (accelerator));
    names.sort (strcmp);
    return string.joinv (" ", names.data);
}

void test_keybindings () {
    var settings = new Settings ("io.elementary.panel.keybindings");
    busy (300);
    var stall = new Test.Stall ();
    unowned var helper = Wingpanel.KeybindingHelper.get_default ();
    helper.add_keybinding ("open-menu-notifications", settings, new Wingpanel.KeybindingHelper.SignalAction ());
    var parameters = new HashTable<string, Variant> (str_hash, str_equal);
    parameters["label"] = "Muted";
    helper.show_osd (parameters);
    assert_cmpint64 (stall.finish (500), CompareOperator.LT, Test.Stall.LIMIT_MS);
    spin_until (() => held () == "<Super>N" && shell.osd == "Muted");

    // The setting changes again while the shell is still being asked for the one before
    shell.delay_ms = 100;
    stall = new Test.Stall ();
    settings.set_strv ("open-menu-notifications", { "<Super>A", "<Super>B", "<Super>C" });
    spin (50);
    settings.set_strv ("open-menu-notifications", { "<Super>D" });
    spin (50);
    settings.set_strv ("open-menu-notifications", { "<Super>E", "<Super>F" });
    assert_cmpint64 (stall.finish (1000), CompareOperator.LT, Test.Stall.LIMIT_MS);
    assert_cmpstr (held (), CompareOperator.EQ, "<Super>E <Super>F");
    shell.delay_ms = 0;
    settings.reset ("open-menu-notifications");
    spin_until (() => held () == "<Super>N");
}

// The names of the indicators that were opened, in order
string[] opened;

void test_afterimage () {
    var popovers = new Wingpanel.Services.PopoverManager ();
    var panel = new Wingpanel.Widgets.Panel (popovers);
    var window = new Gtk.Window () { child = panel, default_width = 800 };
    window.present ();
    opened = {};
    popovers.notify["current-indicator"].connect (() => {
        if (popovers.current_indicator != null) opened += popovers.current_indicator.base_indicator.code_name;
    });

    busy (300);
    var stall = new Test.Stall ();
    var service = Wingpanel.Services.Afterimage.get_default ();
    var had = new Wingpanel.Widgets.IndicatorEntry (new Fake (Wingpanel.Indicator.POWER), popovers);
    var new_one = new Wingpanel.Widgets.IndicatorEntry (new Fake (Wingpanel.Indicator.DATETIME), popovers);
    var manager = Wingpanel.IndicatorManager.get_default ();
    var messages = new Fake (Wingpanel.Indicator.MESSAGES);
    var sound = new Fake (Wingpanel.Indicator.SOUND);
    manager.register_indicator ("/messages", messages);
    manager.register_indicator ("/sound", sound);
    // Not known yet: nothing shows
    assert_false (service.known);
    assert_false (had.should_show_indicator);
    assert_false (new_one.should_show_indicator);

    // Asked to open one that does not show yet, as "wingpanel --toggle-indicator" asks a panel that is just starting
    panel.toggle_indicator (Wingpanel.Indicator.MESSAGES);
    assert_null (popovers.current_indicator);
    assert_cmpint64 (stall.finish (500), CompareOperator.LT, Test.Stall.LIMIT_MS);

    // The login screen's frame is up: what it had shows, the rest waits for it to go
    spin_until (() => service.known);
    assert_true (service.showing);
    assert_true (had.should_show_indicator);
    assert_false (new_one.should_show_indicator);
    spin (100);
    assert_cmpint (opened.length, CompareOperator.EQ, 0);
    afterimage.showing = false;
    spin_until (() => new_one.should_show_indicator);
    assert_false (service.showing);
    // and what was asked for opens, once
    spin_until (() => popovers.current_indicator != null);
    assert_cmpstr (string.joinv (" ", opened), CompareOperator.EQ, Wingpanel.Indicator.MESSAGES);

    // Once it shows, it toggles at once; one that never appears is not kept waiting for
    panel.toggle_indicator (Wingpanel.Indicator.MESSAGES);
    assert_null (popovers.current_indicator);
    panel.toggle_indicator ("no-such-indicator");
    var late = new Fake ("no-such-indicator");
    manager.register_indicator ("/late", late);
    spin (500);
    assert_null (popovers.current_indicator);

    manager.deregister_indicator ("/late", late);
    manager.deregister_indicator ("/messages", messages);
    manager.deregister_indicator ("/sound", sound);
    window.destroy ();
}

// The login screen has no afterimage over it: its indicators are there with the first frame, whoever is slow to answer.
// In a process of its own, as which server the panel is for does not change while it runs
void test_greeter () {
    if (!GLib.Test.subprocess ()) {
        GLib.Test.trap_subprocess (null, 0, TestSubprocessFlags.STDOUT | TestSubprocessFlags.STDERR);
        GLib.Test.trap_assert_passed ();
        return;
    }

    busy (1000);
    Wingpanel.IndicatorManager.get_default ().initialize (Wingpanel.ServerType.GREETER);
    var popovers = new Wingpanel.Services.PopoverManager ();
    // One the frame after a login would have shown at once, and one it would have held back
    var power = new Wingpanel.Widgets.IndicatorEntry (new Fake (Wingpanel.Indicator.POWER), popovers);
    var sound = new Wingpanel.Widgets.IndicatorEntry (new Fake (Wingpanel.Indicator.SOUND), popovers);
    assert_true (power.should_show_indicator);
    assert_true (sound.should_show_indicator);
    assert_false (power.waiting);
    assert_false (sound.waiting);
}

void test_display_config () {
    var changes = 0;
    Wingpanel.Services.DisplayConfig.events.changed.connect (() => changes++);
    busy (300);
    var stall = new Test.Stall ();
    assert_true (Wingpanel.Services.DisplayConfig.is_logical_layout ());
    assert_null (Wingpanel.Services.DisplayConfig.get_primary_connector ());
    assert_cmpint64 (stall.finish (500), CompareOperator.LT, Test.Stall.LIMIT_MS);
    spin_until (() => changes == 1);
    assert_false (Wingpanel.Services.DisplayConfig.is_logical_layout ());
    assert_cmpstr (Wingpanel.Services.DisplayConfig.get_primary_connector (), CompareOperator.EQ, "DP-1");

    mutter.primary = "DP-2";
    mutter.monitors_changed ();
    busy (300);
    stall = new Test.Stall ();
    assert_cmpint64 (stall.finish (500), CompareOperator.LT, Test.Stall.LIMIT_MS);
    spin_until (() => changes == 2);
    assert_cmpstr (Wingpanel.Services.DisplayConfig.get_primary_connector (), CompareOperator.EQ, "DP-2");
}

void test_background () {
    var manager = Wingpanel.Services.BackgroundManager.get_default ();
    var states = new GenericArray<Wingpanel.Services.BackgroundState?> ();
    manager.background_state_changed.connect ((state) => states.add (state));
    Wingpanel.Services.BackgroundManager.initialize (32);
    spin (200);

    // gala's interface goes again before the panel has finished connecting to it
    busy (300);
    own (INTERFACE_NAME);
    spin (50);
    own (INTERFACE_NAME, false);
    spin (500);
    assert_cmpint (states[states.length - 1], CompareOperator.EQ, Wingpanel.Services.BackgroundState.MAXIMIZED);
    manager.remember_window ();
    spin (100);
    assert_cmpint (background.remembered, CompareOperator.EQ, 0);

    background.initialized = 0;
    busy (300);
    var stall = new Test.Stall ();
    own (INTERFACE_NAME);
    assert_cmpint64 (stall.finish (600), CompareOperator.LT, Test.Stall.LIMIT_MS);
    spin_until (() => background.initialized == 1);

    busy (300);
    stall = new Test.Stall ();
    manager.remember_window ();
    manager.restore_window ();
    manager.begin_grab_focused_window (10, 10);
    assert_cmpint64 (stall.finish (500), CompareOperator.LT, Test.Stall.LIMIT_MS);
    spin_until (() => background.remembered == 1 && background.restored == 1 && background.grabs == 1);
    own (INTERFACE_NAME, false);
    spin (200);
}

TestDBus private_bus;

int main (string[] args) {
    GLib.Test.init (ref args);

    var x11 = Environment.get_variable ("DISPLAY");
    var wayland = Environment.get_variable ("WAYLAND_DISPLAY");
    private_bus = new TestDBus (TestDBusFlags.NONE);
    private_bus.add_service_dir ("/usr/share/dbus-1/services"); // as any session bus has
    private_bus.up (); // which forgets the display
    if (x11 != null) {
        Environment.set_variable ("DISPLAY", x11, true);
    }
    if (wayland != null) {
        Environment.set_variable ("WAYLAND_DISPLAY", wayland, true);
    }
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", private_bus.get_bus_address (), true);

    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    serve (); // before GTK looks for anything on the bus
    if (!Gtk.init_check ()) {
        return 77;
    }

    var suite = new TestSuite ("async");
    suite.add (new TestCase ("keybindings", () => {}, (fixture) => test_keybindings (), () => {}));
    suite.add (new TestCase ("afterimage", () => {}, (fixture) => test_afterimage (), () => {}));
    suite.add (new TestCase ("greeter", () => {}, (fixture) => test_greeter (), () => {}));
    suite.add (new TestCase ("display-config", () => {}, (fixture) => test_display_config (), () => {}));
    suite.add (new TestCase ("background", () => {}, (fixture) => test_background (), () => {}));
    TestSuite.get_root ().add_suite ((owned) suite);

    return GLib.Test.run ();
}
