/* SPDX-License-Identifier: GPL-3.0-or-later */
// The panel window against stand-ins for gala (background, afterimage, workspaces) and mutter's monitor layout.

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

class Fake : Wingpanel.Indicator {
    public int opens = 0;
    public Gtk.Label display = new Gtk.Label ("x");
    public Gtk.Label? popover;

    public Fake (string code_name, bool has_popover = true) {
        Object (code_name: code_name, visible: true);
        popover = has_popover ? new Gtk.Label (code_name) : null;
    }

    public override Gtk.Widget get_display_widget () { return display; }
    public override Gtk.Widget? get_widget () { return popover; }
    public override void opened () { opens++; }
    public override void closed () {}
}

[DBus (name = "com.oculusdesktop.gala.WingpanelInterface")]
class FakeInterface : Object {
    public signal void state_changed (Wingpanel.Services.BackgroundState state, uint animation_duration);

    internal int panel_height = -1;
    internal int remembered = 0;
    internal int restored = 0;
    internal string grabbed = "";

    public void initialize (int height) throws Error { panel_height = height; }
    public void remember_focused_window () throws Error { remembered++; }
    public void restore_focused_window () throws Error { restored++; }
    public bool begin_grab_focused_window (int x, int y) throws Error {
        grabbed = "%d,%d".printf (x, y);
        return true;
    }
}

[DBus (name = "com.oculusdesktop.gala.Afterimage")]
class FakeAfterimage : Object {
    public bool showing { get; set; default = true; }
}

[DBus (name = "com.oculusdesktop.gala")]
class FakeGala : Object {
    internal int[] actions = {};

    public void perform_action (int type) throws Error {
        actions += type;
    }
}

[DBus (name = "org.gnome.Mutter.DisplayConfig")]
class FakeMutter : Object {
    internal uint layout_mode = 2;
    internal string primary = "";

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

FakeInterface background;
FakeAfterimage afterimage;
FakeGala gala;
FakeMutter mutter;
DBusConnection services;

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

// The stand-ins answer from their own thread: the panel calls them synchronously
void serve () {
    var ready = new AsyncQueue<string> ();
    background = new FakeInterface ();
    afterimage = new FakeAfterimage ();
    gala = new FakeGala ();
    mutter = new FakeMutter ();
    new Thread<void*> ("services", () => {
        var context = new MainContext ();
        context.push_thread_default ();
        try {
            services = new DBusConnection.for_address_sync (
                Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
            );
            services.register_object ("/com/oculusdesktop/gala/WingpanelInterface", background);
            services.register_object ("/com/oculusdesktop/gala/Afterimage", afterimage);
            services.register_object ("/com/oculusdesktop/gala", gala);
            services.register_object ("/org/gnome/Mutter/DisplayConfig", mutter);
        } catch (Error e) {
            error (e.message);
        }
        own ("com.oculusdesktop.gala.Afterimage");
        own ("com.oculusdesktop.gala");
        own ("org.gnome.Mutter.DisplayConfig");
        own ("org.freedesktop.portal.Desktop"); // so that GTK doesn't start the real portals
        ready.push ("ready");
        new MainLoop (context).run ();
        return null;
    });
    ready.pop ();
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

Gtk.Widget[] find (Gtk.Widget from, Type type) {
    Gtk.Widget[] found = {};
    if (from.get_type ().is_a (type)) found += from;
    for (var child = from.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var widget in find (child, type)) found += widget;
    }
    return found;
}

T? controller<T> (Gtk.Widget widget) {
    var controllers = widget.observe_controllers ();
    for (uint i = 0; i < controllers.get_n_items (); i++) {
        var item = controllers.get_item (i);
        if (item.get_type () == typeof (T)) return (T) item;
    }
    return null;
}

Wingpanel.PanelWindow window;
Wingpanel.Widgets.Panel panel;
Fake power;
Fake time_item;
Fake tray;

Wingpanel.Widgets.IndicatorEntry entry (Fake indicator) {
    foreach (var widget in find (panel, typeof (Wingpanel.Widgets.IndicatorEntry))) {
        var found = (Wingpanel.Widgets.IndicatorEntry) widget;
        if (found.base_indicator == indicator) return found;
    }
    assert_not_reached ();
}

bool shown (Fake indicator) {
    foreach (var widget in find (panel, typeof (Wingpanel.Widgets.IndicatorEntry))) {
        if (((Wingpanel.Widgets.IndicatorEntry) widget).base_indicator == indicator) return true;
    }
    return false;
}

void press (Wingpanel.Widgets.IndicatorEntry target) {
    Signal.emit_by_name (controller<Gtk.GestureClick> (target), "pressed", 1, 1.0, 1.0);
}

string primary_connector;

/* Fixtures. Every case has a panel window and indicators of its own, and leaves the stand-ins and the settings as it
 * found them. gala's panel interface is not on the bus until a case asks for it with_gala () */
void set_up_under_afterimage (void* fixture) {
    background.panel_height = -1;
    background.remembered = 0;
    background.restored = 0;
    background.grabbed = "";
    gala.actions = {};

    window = new Wingpanel.PanelWindow ();
    panel = (Wingpanel.Widgets.Panel) find (window, typeof (Wingpanel.Widgets.Panel))[0];
    power = new Fake ("power");
    time_item = new Fake ("datetime");
    tray = new Fake ("sni", false);
    var manager = Wingpanel.IndicatorManager.get_default ();
    foreach (var indicator in new Fake[] { power, time_item, tray }) {
        manager.register_indicator ("/" + indicator.code_name, indicator);
    }
    window.present ();
    spin_until (() => shown (power) && panel.get_height () > 0);
}

// As above, once the login screen's last frame has gone and every indicator is there
void set_up (void* fixture) {
    set_up_under_afterimage (fixture);
    afterimage.showing = false;
    spin_until (() => shown (time_item) && shown (tray));
}

void tear_down (void* fixture) {
    window.toggle_indicator ("none");
    var manager = Wingpanel.IndicatorManager.get_default ();
    // IndicatorBar asks its flow box for 0 children per line when its last indicator goes, which GTK refuses with a
    // critical
    var fatal = Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR);
    foreach (var indicator in new Fake[] { power, time_item, tray }) {
        manager.deregister_indicator ("/" + indicator.code_name, indicator);
    }
    Log.set_always_fatal (fatal);
    window.destroy ();

    own ("com.oculusdesktop.gala.WingpanelInterface", false);
    var settings = new Settings ("io.elementary.desktop.wingpanel");
    settings.reset ("use-transparency");
    settings.reset ("scroll-to-switch-workspaces");
    Gtk.Settings.get_default ().reset_property ("gtk-interface-color-scheme");
    if (mutter.layout_mode != 2) {
        mutter.layout_mode = 2;
        mutter.primary = primary_connector;
        mutter.monitors_changed ();
        spin_until (() => !Wingpanel.Services.DisplayConfig.is_logical_layout ());
    }
    spin (200); // for the panel to hear that gala's interface has gone
}

// gala's panel interface appears, and the panel connects to it
void with_gala () {
    own ("com.oculusdesktop.gala.WingpanelInterface");
    spin_until (() => background.panel_height >= 0);
}

void test_afterimage () {
    // Under the login screen's last frame: what the login screen had is there, the rest waits
    assert_true (Wingpanel.Services.Afterimage.get_default ().showing);
    assert_true (shown (power));
    spin (400);
    assert_true (shown (power));
    assert_false (shown (time_item));
    assert_false (shown (tray));

    // gala's notice is missed: asking finds out
    afterimage.showing = false;
    spin_until (() => shown (time_item) && shown (tray));
    assert_false (Wingpanel.Services.Afterimage.get_default ().showing);
}

void test_transition_style () {
    with_gala ();
    // (the case before may have left a translucent state, which has the same color class)
    background.state_changed (DARK, 250);
    spin_until (() => panel.has_css_class ("color-light") && !panel.has_css_class ("translucent"));
    var loads = window.style_loads;

    // Another state at the same pace leaves the style as it is
    background.state_changed (LIGHT, 250);
    spin_until (() => panel.has_css_class ("color-dark"));
    background.state_changed (MAXIMIZED, 250);
    spin_until (() => panel.has_css_class ("maximized"));
    assert_cmpuint (window.style_loads, CompareOperator.EQ, loads);

    background.state_changed (DARK, 150);
    spin_until (() => panel.has_css_class ("color-light"));
    assert_cmpuint (window.style_loads, CompareOperator.EQ, loads + 1);
}

void test_solid_theme () {
    with_gala ();
    var theme = new Settings ("io.elementary.settings-daemon.interface");
    background.state_changed (MAXIMIZED, 0);
    spin_until (() => panel.has_css_class ("maximized"));

    // Tokyo paints the panel itself, whatever gala says is behind it
    theme.set_string ("theme", "tokyo");
    spin_until (() => panel.has_css_class ("themed"));
    assert_false (panel.has_css_class ("maximized"));
    background.state_changed (DARK, 0);
    spin (200);
    assert_false (panel.has_css_class ("color-light"));

    // And back to what was last said
    theme.set_string ("theme", "watson");
    spin_until (() => panel.has_css_class ("color-light"));
    assert_false (panel.has_css_class ("themed"));
    theme.reset ("theme");
}

void test_without_gala () {
    // Nothing to grab the window with: a press on the panel only closes what is open
    press (entry (power));
    Signal.emit_by_name (controller<Gtk.GestureClick> (panel), "pressed", 1, 5.0, 6.0);
    assert_false (Gtk.StateFlags.CHECKED in entry (power).get_state_flags ());
}

void test_background () {
    with_gala ();
    assert_cmpint (background.panel_height, CompareOperator.EQ, panel.get_height ());

    var color_scheme = Gtk.Settings.get_default ();
    color_scheme.gtk_interface_color_scheme = LIGHT;
    background.state_changed (DARK, 0);
    spin_until (() => panel.has_css_class ("color-light"));
    assert_false (panel.has_css_class ("translucent"));
    background.state_changed (LIGHT, 0);
    spin_until (() => panel.has_css_class ("color-dark"));
    background.state_changed (MAXIMIZED, 0);
    spin_until (() => panel.has_css_class ("maximized"));

    // Over a translucent background the user's light or dark preference wins
    background.state_changed (TRANSLUCENT_LIGHT, 0);
    spin_until (() => panel.has_css_class ("translucent"));
    assert_true (panel.has_css_class ("color-light"));
    color_scheme.gtk_interface_color_scheme = DARK;
    spin_until (() => panel.has_css_class ("color-dark"));
    assert_true (panel.has_css_class ("translucent"));

    var settings = new Settings ("io.elementary.desktop.wingpanel");
    settings.set_boolean ("use-transparency", false);
    spin_until (() => panel.has_css_class ("maximized"));
    settings.set_boolean ("use-transparency", true);
    spin_until (() => panel.has_css_class ("translucent"));
}

void test_focus () {
    with_gala ();
    // Opening an indicator has gala remember the focused window, closing gives it back
    window.toggle_indicator ("power");
    spin_until (() => background.remembered == 1);
    assert_cmpint (power.opens, CompareOperator.GE, 1);
    window.toggle_indicator ("power");
    spin_until (() => background.restored == 1);
}

void test_pointer () {
    with_gala ();
    var open = power.opens;
    press (entry (power));
    assert_cmpint (power.opens, CompareOperator.EQ, open + 1);
    assert_true (Gtk.StateFlags.CHECKED in entry (power).get_state_flags ());

    // Moving onto another indicator opens that one instead
    Signal.emit_by_name (controller<Gtk.EventControllerMotion> (entry (time_item)), "enter", 1.0, 1.0);
    assert_true (Gtk.StateFlags.CHECKED in entry (time_item).get_state_flags ());
    assert_false (Gtk.StateFlags.CHECKED in entry (power).get_state_flags ());

    // One without a popover handles its own clicks
    press (entry (tray));
    assert_true (Gtk.StateFlags.CHECKED in entry (time_item).get_state_flags ());

    // A press on the empty panel closes the popover and drags the window below
    Signal.emit_by_name (controller<Gtk.GestureClick> (panel), "pressed", 1, 30.0, 7.0);
    assert_false (Gtk.StateFlags.CHECKED in entry (time_item).get_state_flags ());
    spin_until (() => background.grabbed == "30,7");
}

void test_scroll () {
    var scroll = controller<Gtk.EventControllerScroll> (panel);
    bool handled;
    Signal.emit_by_name (scroll, "scroll", 0.0, 1.0, out handled);
    spin (200);
    assert_cmpint (gala.actions.length, CompareOperator.EQ, 0);

    new Settings ("io.elementary.desktop.wingpanel").set_boolean ("scroll-to-switch-workspaces", true);
    Signal.emit_by_name (scroll, "scroll", 0.0, 0.6, out handled);
    Signal.emit_by_name (scroll, "scroll", 0.0, 0.2, out handled); // the same swipe
    spin_until (() => gala.actions.length == 1);
    Signal.emit_by_name (scroll, "scroll-end");
    Signal.emit_by_name (scroll, "scroll", -2.0, 0.0, out handled);
    spin_until (() => gala.actions.length == 2);
    spin (200);
    assert_cmpint (gala.actions.length, CompareOperator.EQ, 2);
    assert_cmpint (gala.actions[0], CompareOperator.EQ, Wingpanel.Services.WMDBus.ActionType.SWITCH_TO_WORKSPACE_NEXT);
    assert_cmpint (gala.actions[1], CompareOperator.EQ, Wingpanel.Services.WMDBus.ActionType.SWITCH_TO_WORKSPACE_PREVIOUS);
}

int window_width () {
    int minimum, natural, minimum_baseline, natural_baseline;
    window.measure (HORIZONTAL, -1, out minimum, out natural, out minimum_baseline, out natural_baseline);
    assert_cmpint (minimum, CompareOperator.EQ, natural);
    return natural;
}

void test_monitor_width () {
    var monitor = (Gdk.Monitor) Gdk.Display.get_default ().get_monitors ().get_item (0);
    var width = monitor.geometry.width;
    // A physical layout: mutter's sizes are in device pixels, and the test runs at scale 2
    spin_until (() => !Wingpanel.Services.DisplayConfig.is_logical_layout ());
    assert_false (Wingpanel.Services.DisplayConfig.is_logical_layout ());
    assert_cmpint (window_width (), CompareOperator.EQ, width / 2);

    mutter.layout_mode = 1;
    mutter.primary = "no-such-connector";
    var changes = 0;
    // (the signals of the case before may still be on their way)
    spin (100);
    Wingpanel.Services.DisplayConfig.events.changed.connect (() => changes++);
    mutter.monitors_changed ();
    spin_until (() => changes == 1);
    assert_true (Wingpanel.Services.DisplayConfig.is_logical_layout ());
    assert_cmpstr (Wingpanel.Services.DisplayConfig.get_primary_connector (), CompareOperator.EQ, "no-such-connector");
    // The monitor the panel is on stands in
    assert_cmpint (window_width (), CompareOperator.EQ, width);
}

void test_gala_leaves () {
    with_gala ();
    background.state_changed (DARK, 0);
    spin_until (() => panel.has_css_class ("color-light"));
    own ("com.oculusdesktop.gala.WingpanelInterface", false);
    spin_until (() => panel.has_css_class ("maximized"));
}

/* A session bus of the test's own, which stands in for the system bus too: the real ones are never used.
 * Kept until the process ends, when its daemon is stopped with it */
TestDBus private_bus;

void start_bus () {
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
}

int main (string[] args) {
    Test.init (ref args);
    // gtk4-layer-shell warns that X11 has no layer shell
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    start_bus ();
    serve (); // before GTK looks for anything on the bus
    if (!Gtk.init_check ()) {
        return 77;
    }
    var monitor = (Gdk.Monitor) Gdk.Display.get_default ().get_monitors ().get_item (0);
    primary_connector = monitor.connector;
    mutter.primary = primary_connector;

    var suite = new TestSuite ("window");
    // First: a process is under the afterimage only once
    suite.add (new TestCase ("afterimage", set_up_under_afterimage, (fixture) => test_afterimage (), tear_down));
    suite.add (new TestCase ("without-gala", set_up, (fixture) => test_without_gala (), tear_down));
    suite.add (new TestCase ("background", set_up, (fixture) => test_background (), tear_down));
    suite.add (new TestCase ("transition-style", set_up, (fixture) => test_transition_style (), tear_down));
    suite.add (new TestCase ("solid-theme", set_up, (fixture) => test_solid_theme (), tear_down));
    suite.add (new TestCase ("focus", set_up, (fixture) => test_focus (), tear_down));
    suite.add (new TestCase ("pointer", set_up, (fixture) => test_pointer (), tear_down));
    suite.add (new TestCase ("scroll", set_up, (fixture) => test_scroll (), tear_down));
    suite.add (new TestCase ("monitor-width", set_up, (fixture) => test_monitor_width (), tear_down));
    suite.add (new TestCase ("gala-leaves", set_up, (fixture) => test_gala_leaves (), tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
