/* SPDX-License-Identifier: GPL-3.0-or-later */
// The panel with real and stand-in indicators, and the shell and window manager stood in on the session bus.

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

class Fake : Wingpanel.Indicator {
    public int opens = 0;
    public int closes = 0;
    public int builds = 0;
    public Gtk.Label display = new Gtk.Label ("");
    public Gtk.Label? popover;

    public Fake (string code_name, bool visible = true, bool has_popover = true) {
        Object (code_name: code_name, visible: visible);
        popover = has_popover ? new Gtk.Label (code_name) : null;
    }

    public override Gtk.Widget get_display_widget () { return display; }
    public override Gtk.Widget? get_widget () { builds++; return popover; }
    public override void opened () { opens++; }
    public override void closed () { closes++; }
}

[DBus (name = "org.gnome.Shell")]
class FakeShell : Object {
    public signal void accelerator_activated (uint action, HashTable<string, Variant> parameters);
    internal string[] grabbed = {};
    internal uint[] released = {};
    internal string osd = "";

    public uint grab_accelerator (string accelerator, uint mode, uint flags) throws Error {
        grabbed += accelerator;
        return grabbed.length;
    }

    public bool ungrab_accelerators (uint[] actions) throws Error {
        foreach (var action in actions) released += action;
        return true;
    }

    [DBus (name = "ShowOSD")]
    public void show_osd (HashTable<string, Variant> parameters) throws Error {
        osd = parameters["label"].get_string ();
    }
}

[DBus (name = "com.oculusdesktop.gala")]
class FakeGala : Object {
    internal int[] actions = {};

    public void perform_action (int type) throws Error {
        actions += type;
    }
}

FakeShell shell;
FakeGala gala;

// The stand-ins answer from their own thread, as the real ones do from another process: the program calls some synchronously
void serve () {
    var ready = new AsyncQueue<string> ();
    shell = new FakeShell ();
    gala = new FakeGala ();
    new Thread<void*> ("services", () => {
        var context = new MainContext ();
        context.push_thread_default ();
        try {
            var bus = Bus.get_sync (BusType.SESSION);
            bus.register_object ("/org/gnome/Shell", shell);
            bus.register_object ("/com/oculusdesktop/gala", gala);
            foreach (var name in new string[] { "org.gnome.Shell", "com.oculusdesktop.gala" }) {
                bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                               new Variant ("(su)", name, 0), null, DBusCallFlags.NONE, -1);
            }
        } catch (Error e) {
            error (e.message);
        }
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

Gtk.Widget[] find (Gtk.Widget from, Type type) {
    Gtk.Widget[] found = {};
    if (from.get_type ().is_a (type)) found += from;
    for (var child = from.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var widget in find (child, type)) found += widget;
    }
    return found;
}

// The names of the indicators one of the three bars shows, in order
string bar (Wingpanel.Widgets.Panel panel, int which) {
    string[] names = {};
    var bars = find (panel, typeof (Wingpanel.Widgets.IndicatorBar));
    foreach (var entry in find (bars[which], typeof (Wingpanel.Widgets.IndicatorEntry))) {
        names += ((Wingpanel.Widgets.IndicatorEntry) entry).base_indicator.code_name;
    }
    return string.joinv (",", names);
}

/* Fixtures: every case starts with stand-ins that have heard nothing and no indicator registered, and leaves no
 * window behind */
void set_up (void* fixture) {
    shell.grabbed = {};
    shell.released = {};
    shell.osd = "";
    gala.actions = {};
}

void tear_down (void* fixture) {
    var manager = Wingpanel.IndicatorManager.get_default ();
    Wingpanel.Indicator[] left = {};
    foreach (var indicator in manager.get_indicators ()) left += indicator;
    foreach (var indicator in left) manager.deregister_indicator ("/" + indicator.code_name, indicator);
    foreach (unowned var window in Gtk.Window.list_toplevels ()) {
        ((Gtk.Window) window).destroy ();
    }
    new Settings ("io.elementary.panel.keybindings").reset ("open-menu-notifications");
}

void test_loading () {
    var manager = Wingpanel.IndicatorManager.get_default ();
    assert_false (manager.has_indicators ());
    // Found in a folder below the indicators folder
    manager.initialize (Wingpanel.ServerType.SESSION);
    assert_true (manager.has_indicators ());
    Wingpanel.Indicator? loaded = null;
    foreach (var indicator in manager.get_indicators ()) loaded = indicator;
    assert_cmpstr (loaded.code_name, CompareOperator.EQ, "sound");

    // A second indicator of the same name takes the first one's place
    var removed = 0;
    var handler = manager.indicator_removed.connect (() => removed++);
    var replacement = new Fake ("sound");
    manager.register_indicator ("/replacement", replacement);
    assert_cmpint (removed, CompareOperator.EQ, 1);
    assert_cmpint (manager.get_indicators ().size, CompareOperator.EQ, 1);
    manager.deregister_indicator ("/replacement", replacement);
    assert_false (manager.has_indicators ());
    manager.disconnect (handler);
}

void test_panel () {
    var manager = Wingpanel.IndicatorManager.get_default ();
    var popovers = new Wingpanel.Services.PopoverManager ();
    var panel = new Wingpanel.Widgets.Panel (popovers);
    var window = new Gtk.Window () { child = panel, default_width = 800 };
    window.present ();

    var power = new Fake ("power");
    var keyboard = new Fake ("keyboard");
    var clock = new Fake ("datetime");
    var menu = new Fake ("app-launcher");
    var hidden = new Fake ("bluetooth", false);
    var session = new Fake ("quick-settings");
    Fake[] all = { session, power, clock, hidden, menu, keyboard };
    foreach (var indicator in all) manager.register_indicator ("/" + indicator.code_name, indicator);

    spin_until (() => bar (panel, 2) == "keyboard,power,quick-settings");
    assert_cmpstr (bar (panel, 0), CompareOperator.EQ, "app-launcher");
    assert_cmpstr (bar (panel, 1), CompareOperator.EQ, "datetime");

    // Showing one puts it in its place; hiding it takes it out again
    hidden.visible = true;
    spin_until (() => bar (panel, 2) == "keyboard,bluetooth,power,quick-settings");
    hidden.visible = false;
    spin_until (() => bar (panel, 2) == "keyboard,power,quick-settings");

    // Toggling opens the popover, toggling again closes it
    panel.toggle_indicator ("power");
    assert_true (popovers.indicator_open);
    assert_cmpint (power.opens, CompareOperator.EQ, 1);
    assert_false (power.display.has_tooltip);
    assert_true (Gtk.StateFlags.CHECKED in popovers.current_indicator.get_state_flags ());
    panel.toggle_indicator ("power");
    assert_false (popovers.indicator_open);
    assert_cmpint (power.closes, CompareOperator.EQ, 1);

    // Ctrl+Tab moves along the panel
    panel.toggle_indicator ("keyboard");
    panel.activate_action_variant ("panel.cycle", null);
    assert_cmpstr (popovers.current_indicator.base_indicator.code_name, CompareOperator.EQ, "power");
    assert_cmpint (keyboard.closes, CompareOperator.EQ, 1);
    panel.activate_action_variant ("panel.cycle-back", null);
    assert_cmpstr (popovers.current_indicator.base_indicator.code_name, CompareOperator.EQ, "keyboard");

    // An indicator can close its own popover, and one that goes away takes it along
    keyboard.close ();
    assert_null (popovers.current_indicator);
    panel.toggle_indicator ("power");
    power.visible = false;
    assert_null (popovers.current_indicator);
    spin_until (() => bar (panel, 2) == "keyboard,quick-settings");

    manager.deregister_indicator ("/keyboard", keyboard);
    spin_until (() => bar (panel, 2) == "quick-settings");
}

T? controller<T> (Gtk.Widget widget) {
    var controllers = widget.observe_controllers ();
    for (uint i = 0; i < controllers.get_n_items (); i++) {
        var item = controllers.get_item (i);
        if (item.get_type () == typeof (T)) return (T) item;
    }
    return null;
}

void hover (Wingpanel.Widgets.IndicatorEntry entry) {
    Signal.emit_by_name (controller<Gtk.EventControllerMotion> (entry), "enter", 1.0, 1.0);
}

void spin (uint ms) {
    var until = get_monotonic_time () + ms * TimeSpan.MILLISECOND;
    spin_until (() => get_monotonic_time () > until);
}

void test_hover_builds_nothing () {
    var popovers = new Wingpanel.Services.PopoverManager ();
    var sound = new Fake ("sound");
    var power = new Fake ("power");
    var box = new Gtk.Box (HORIZONTAL, 0);
    var first = new Wingpanel.Widgets.IndicatorEntry (sound, popovers);
    var second = new Wingpanel.Widgets.IndicatorEntry (power, popovers);
    box.append (first);
    box.append (second);
    var window = new Gtk.Window () { child = box };
    window.present ();

    hover (first);
    hover (second);
    assert_cmpint (sound.builds + power.builds, CompareOperator.EQ, 0);

    // With a popover open, moving onto another opens that one
    popovers.current_indicator = first;
    hover (second);
    assert_true (popovers.current_indicator == second);
    assert_cmpint (power.builds, CompareOperator.EQ, 1);
    popovers.current_indicator = null;
}

void test_popovers_stay_rooted () {
    var manager = Wingpanel.IndicatorManager.get_default ();
    var popovers = new Wingpanel.Services.PopoverManager ();
    var panel = new Wingpanel.Widgets.Panel (popovers);
    var window = new Gtk.Window () { child = panel, default_width = 800 };
    window.present ();
    var power = new Fake ("power");
    var keyboard = new Fake ("keyboard");
    manager.register_indicator ("/power", power);
    manager.register_indicator ("/keyboard", keyboard);
    spin_until (() => bar (panel, 2) == "keyboard,power");

    var unroots = 0;
    // (disconnected again below: it holds on to the panel through this function's other closures)
    var watch = power.popover.notify["root"].connect (() => {
        if (power.popover.get_root () == null) unroots++;
    });

    panel.toggle_indicator ("power");
    assert_true (power.popover.get_mapped ());
    panel.toggle_indicator ("power");
    assert_false (power.popover.get_mapped ());
    assert_nonnull (power.popover.get_root ());

    // Scrubbing from one to the other and back
    panel.toggle_indicator ("power");
    panel.activate_action_variant ("panel.cycle-back", null);
    assert_true (keyboard.popover.get_mapped ());
    assert_false (power.popover.get_mapped ());
    assert_nonnull (power.popover.get_root ());
    panel.activate_action_variant ("panel.cycle", null);
    assert_true (power.popover.get_mapped ());
    assert_false (keyboard.popover.get_mapped ());
    assert_cmpint (unroots, CompareOperator.EQ, 0);

    // The popover going by itself, as on Escape, closes the indicator
    ((Gtk.Popover) power.popover.get_ancestor (typeof (Gtk.Popover))).popdown ();
    assert_null (popovers.current_indicator);
    assert_false (popovers.indicator_open);
    assert_cmpint (power.closes, CompareOperator.EQ, 3);
    power.popover.disconnect (watch);
}

void test_popover_goes_with_its_entry () {
    var popovers = new Wingpanel.Services.PopoverManager ();
    var sound = new Fake ("sound");
    var entry = new Wingpanel.Widgets.IndicatorEntry (sound, popovers);
    var window = new Gtk.Window () { child = entry };
    window.present ();
    popovers.current_indicator = entry;
    popovers.current_indicator = null;

    var gone_popover = WeakRef (sound.popover.get_ancestor (typeof (Gtk.Popover)));
    var gone_entry = WeakRef (entry);
    window.child = null;
    entry = null;
    spin (50);
    assert_null (gone_entry.get ());
    assert_null (gone_popover.get ());
    // The plugin's widget is free to go into another popover
    assert_null (sound.popover.get_parent ());
}

void test_removing_closes () {
    var manager = Wingpanel.IndicatorManager.get_default ();
    var popovers = new Wingpanel.Services.PopoverManager ();
    var panel = new Wingpanel.Widgets.Panel (popovers);
    var window = new Gtk.Window () { child = panel, default_width = 800 };
    window.present ();
    var power = new Fake ("power");
    manager.register_indicator ("/power", power);
    spin_until (() => bar (panel, 2) == "power");
    panel.toggle_indicator ("power");

    manager.deregister_indicator ("/power", power);
    assert_null (popovers.current_indicator);
    assert_cmpint (power.closes, CompareOperator.EQ, 1);
    assert_null (power.popover.get_parent ());

    // And it can come back
    manager.register_indicator ("/power", power);
    spin_until (() => bar (panel, 2) == "power");
    panel.toggle_indicator ("power");
    assert_true (power.popover.get_mapped ());
    panel.toggle_indicator ("power");
}

void test_prebuild () {
    var manager = Wingpanel.IndicatorManager.get_default ();
    var usual = Wingpanel.Widgets.Panel.prebuild_delay_ms;
    Wingpanel.Widgets.Panel.prebuild_delay_ms = 100;
    var popovers = new Wingpanel.Services.PopoverManager ();
    var panel = new Wingpanel.Widgets.Panel (popovers);
    var window = new Gtk.Window () { child = panel, default_width = 800 };
    window.present ();

    var power = new Fake ("power");
    var keyboard = new Fake ("keyboard");
    var hidden = new Fake ("bluetooth", false);
    var tray = new Fake ("sni", true, false);
    Fake[] all = { power, keyboard, hidden, tray };
    foreach (var indicator in all) manager.register_indicator ("/" + indicator.code_name, indicator);

    // Nothing straight away
    spin (30);
    assert_cmpint (power.builds + keyboard.builds + hidden.builds + tray.builds, CompareOperator.EQ, 0);

    // Then one at a time, a turn of the main loop each
    var built = 0;
    var deadline = get_monotonic_time () + 20 * TimeSpan.SECOND;
    while (built < all.length) {
        assert_cmpint64 (get_monotonic_time (), CompareOperator.LT, deadline);
        MainContext.default ().iteration (false);
        var now = power.builds + keyboard.builds + hidden.builds + tray.builds;
        assert_cmpint (now - built, CompareOperator.LE, 1);
        built = now;
        Thread.usleep (1000);
    }

    foreach (var indicator in new Fake[] { power, keyboard, hidden }) {
        assert_nonnull (indicator.popover.get_ancestor (typeof (Gtk.Popover)));
        assert_false (indicator.popover.get_mapped ());
        assert_cmpint (indicator.opens, CompareOperator.EQ, 0);
    }

    // One registered later is built too
    var late = new Fake ("sound");
    manager.register_indicator ("/sound", late);
    spin_until (() => late.builds == 1 && late.popover.get_root () != null);

    // And opening uses what was built
    spin_until (() => bar (panel, 2) == "sni,keyboard,sound,power");
    assert_nonnull (power.popover.get_root ());
    panel.toggle_indicator ("power");
    assert_true (power.popover.get_mapped ());
    assert_cmpint (power.builds, CompareOperator.EQ, 1);
    panel.toggle_indicator ("power");
    Wingpanel.Widgets.Panel.prebuild_delay_ms = usual;
}

// Criticals are fatal here: a bar whose last indicator goes must not raise one
void test_empty_bar () {
    var entries = new ListStore (typeof (Wingpanel.Widgets.IndicatorEntry));
    var indicator_bar = new Wingpanel.Widgets.IndicatorBar (entries);
    var popovers = new Wingpanel.Services.PopoverManager ();
    entries.append (new Wingpanel.Widgets.IndicatorEntry (new Fake ("power"), popovers));
    entries.remove (0);
    assert_cmpuint (((Gtk.FlowBox) indicator_bar.child).max_children_per_line, CompareOperator.EQ, 1);
}

void test_menu_item () {
    var item = new Wingpanel.PopoverMenuItem.with_text ("Settings…");
    assert_cmpstr (((Granite.AccelLabel) item.child).label, CompareOperator.EQ, "Settings…");
    var popover = new Gtk.Popover () { child = item };
    var window = new Gtk.Window ();
    var anchor = new Gtk.Label ("anchor");
    window.child = anchor;
    popover.set_parent (anchor);
    window.present ();
    popover.popup ();
    assert_true (popover.visible);
    item.clicked ();
    spin_until (() => !popover.visible);
    popover.unparent ();
}

void test_keybindings () {
    var helper = Wingpanel.KeybindingHelper.get_default ();
    var settings = new Settings ("io.elementary.panel.keybindings");
    var action = new Wingpanel.KeybindingHelper.SignalAction ();
    var activations = 0;
    action.activated.connect (() => activations++);
    helper.add_keybinding ("open-menu-notifications", settings, action);
    spin_until (() => shell.grabbed.length > 0);
    assert_cmpstr (shell.grabbed[0], CompareOperator.EQ, "<Super>N");

    var parameters = new HashTable<string, Variant> (str_hash, str_equal);
    shell.accelerator_activated (99, parameters);
    shell.accelerator_activated (1, parameters);
    spin_until (() => activations == 1);

    // A changed shortcut releases the old grab and takes the new one
    settings.set_strv ("open-menu-notifications", { "<Super>M" });
    spin_until (() => shell.grabbed.length == 2);
    assert_cmpuint (shell.released[0], CompareOperator.EQ, 1);
    assert_cmpstr (shell.grabbed[1], CompareOperator.EQ, "<Super>M");

    parameters["label"] = "Muted";
    helper.show_osd (parameters);
    spin_until (() => shell.osd == "Muted");
}

void test_workspaces () {
    Wingpanel.Services.WMDBus.switch_workspace.begin (true);
    spin_until (() => gala.actions.length == 1);
    Wingpanel.Services.WMDBus.switch_workspace.begin (false);
    spin_until (() => gala.actions.length == 2);
    assert_cmpint (gala.actions[0], CompareOperator.EQ, Wingpanel.Services.WMDBus.ActionType.SWITCH_TO_WORKSPACE_PREVIOUS);
    assert_cmpint (gala.actions[1], CompareOperator.EQ, Wingpanel.Services.WMDBus.ActionType.SWITCH_TO_WORKSPACE_NEXT);
}

/* A session bus of the test's own and no system bus: the real ones are never used.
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
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/nonexistent/system-bus", true);
}

int main (string[] args) {
    Test.init (ref args);
    start_bus ();
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    if (!Gtk.init_check ()) {
        return 77;
    }
    Granite.init ();
    serve ();
    Wingpanel.Widgets.Panel.prebuild_delay_ms = 600000; // only the prebuild case wants it

    var suite = new TestSuite ("panel");
    suite.add (new TestCase ("loading", set_up, (fixture) => test_loading (), tear_down));
    suite.add (new TestCase ("panel", set_up, (fixture) => test_panel (), tear_down));
    suite.add (new TestCase ("empty-bar", set_up, (fixture) => test_empty_bar (), tear_down));
    suite.add (new TestCase ("popover-menu-item", set_up, (fixture) => test_menu_item (), tear_down));
    suite.add (new TestCase ("keybindings", set_up, (fixture) => test_keybindings (), tear_down));
    suite.add (new TestCase ("workspaces", set_up, (fixture) => test_workspaces (), tear_down));
    suite.add (new TestCase ("hover-builds-nothing", set_up, (fixture) => test_hover_builds_nothing (), tear_down));
    suite.add (new TestCase ("popovers-stay-rooted", set_up, (fixture) => test_popovers_stay_rooted (), tear_down));
    suite.add (new TestCase ("popover-goes-with-its-entry", set_up, (fixture) => test_popover_goes_with_its_entry (), tear_down));
    suite.add (new TestCase ("removing-closes", set_up, (fixture) => test_removing_closes (), tear_down));
    suite.add (new TestCase ("prebuild", set_up, (fixture) => test_prebuild (), tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
