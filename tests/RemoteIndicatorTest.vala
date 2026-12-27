/* SPDX-License-Identifier: GPL-3.0-or-later */
// Indicators that other processes draw: clients on a private bus register with the panel's service, and the panel
// opens, closes and orders them among its own.

using Wingpanel;

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

class Native : Wingpanel.Indicator {
    public int closes = 0;
    private Gtk.Label display = new Gtk.Label ("x");
    private Gtk.Label popover;

    public Native (string code_name) {
        Object (code_name: code_name, visible: true);
        popover = new Gtk.Label (code_name);
    }

    public override Gtk.Widget get_display_widget () { return display; }
    public override Gtk.Widget? get_widget () { return popover; }
    public override void opened () {}
    public override void closed () { closes++; }
}

// Says who each connection is, where the real one asks the bus, /proc and App Services
class FakeAccess : Services.RemoteIndicatorAccess {
    public HashTable<string, string> apps = new HashTable<string, string> (str_hash, str_equal);
    public GenericSet<string> allowed = new GenericSet<string> (str_hash, str_equal);
    public string broker = "";

    public override async string? app_id (DBusConnection connection, string sender) throws Error {
        return apps[sender];
    }

    public override async bool is_broker (DBusConnection connection, string sender) {
        return sender == broker;
    }

    public override async bool allows (string app_id) {
        return app_id in allowed;
    }
}

// Another process, as far as the service can tell
class Client : Object {
    public DBusConnection bus;
    public string[] signals = {};
    public HashTable<string, Variant>? slot = null;

    public Client () {
        try {
            bus = new DBusConnection.for_address_sync (
                Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
            );
        } catch (Error e) {
            error (e.message);
        }

        bus.signal_subscribe (null, Services.RemoteIndicatorService.NAME, null, Services.RemoteIndicatorService.PATH,
                              null, DBusSignalFlags.NONE, (connection, sender, path, iface, name, parameters) => {
            if (name == "Slot") {
                slot = (HashTable<string, Variant>) parameters.get_child_value (1);
            } else if (name == "Shutdown") {
                signals += "Shutdown %u".printf (parameters.get_child_value (0).get_uint32 ());
            } else {
                signals += "%s %u %u".printf (name, parameters.get_child_value (0).get_uint32 (),
                                              parameters.get_child_value (1).get_uint32 ());
            }
        });
    }

    public string name { get { return bus.unique_name; } }

    public Variant call (string method, Variant parameters) throws Error {
        AsyncResult? result = null;
        bus.call.begin (service_owner, Services.RemoteIndicatorService.PATH, Services.RemoteIndicatorService.NAME,
                        method, parameters, null, DBusCallFlags.NONE, -1, null, (object, res) => result = res);
        spin_until (() => result != null);
        return bus.call.end (result);
    }

    public uint register (bool can_open = true, string? group = null, uint position = 0, uint version = 1) throws Error {
        var options = new VariantBuilder (new VariantType ("a{sv}"));
        options.add ("{sv}", "can-open", new Variant.boolean (can_open));
        if (group != null) {
            options.add ("{sv}", "group", new Variant.string (group));
            options.add ("{sv}", "position", new Variant.uint32 (position));
        }

        var reply = call ("Register", new Variant ("(ua{sv})", version, options));
        uint id, host_version;
        reply.get ("(uu)", out id, out host_version);
        assert_cmpuint (host_version, CompareOperator.EQ, Services.RemoteIndicatorService.VERSION);
        return id;
    }

    public void act (string method, uint id) {
        try {
            call (method, new Variant ("(u)", id));
        } catch (Error e) {
            error (e.message);
        }
    }

    public void show (uint id, uint width = 30) {
        try {
            call ("SetWidth", new Variant ("(uu)", id, width));
            call ("SetVisible", new Variant ("(ub)", id, true));
        } catch (Error e) {
            error (e.message);
        }
    }

    public uint count (string prefix) {
        uint n = 0;
        foreach (unowned var line in signals) {
            if (line.has_prefix (prefix)) {
                n++;
            }
        }

        return n;
    }
}

TestDBus private_bus;
DBusConnection server;
string service_owner;
FakeAccess fake_access;
Services.RemoteIndicatorService service;
Services.PopoverManager popovers;
Widgets.Panel panel;
Gtk.Window window;
Native power;
Native sound;

void spin_until (owned SourceFunc done) {
    var deadline = get_monotonic_time () + 20 * TimeSpan.SECOND;
    while (!done ()) {
        assert_cmpint64 (get_monotonic_time (), CompareOperator.LT, deadline);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

Widgets.IndicatorEntry? find_entry (Gtk.Widget from, string code_name) {
    var found = from as Widgets.IndicatorEntry;
    if (found != null && found.base_indicator.code_name == code_name) {
        return found;
    }

    for (var child = from.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var entry = find_entry (child, code_name);
        if (entry != null) {
            return entry;
        }
    }

    return null;
}

string current () {
    var entry = popovers.current_indicator;
    return entry == null ? "" : entry.base_indicator.code_name;
}

// Waits until the panel shows the entry, which it does a frame or so after it is asked to
Widgets.IndicatorEntry shown (string code_name) {
    spin_until (() => find_entry (panel, code_name) != null);
    return find_entry (panel, code_name);
}

uint register_app (Client client, string app, bool can_open = true) throws Error {
    fake_access.apps[client.name] = app;
    fake_access.allowed.add (app);
    var id = client.register (can_open);
    client.show (id);
    return id;
}

void assert_refused (Client client, string method, Variant parameters) {
    try {
        client.call (method, parameters);
        assert_not_reached ();
    } catch (Error e) {
        DBusError.strip_remote_error (e);
    }
}

void set_up (void* fixture) {
    fake_access = new FakeAccess ();
    service = new Services.RemoteIndicatorService (fake_access);
    try {
        service.start (server);
    } catch (Error e) {
        error (e.message);
    }

    popovers = new Services.PopoverManager ();
    panel = new Widgets.Panel (popovers);
    window = new Gtk.Window () { child = panel, default_width = 800 };
    window.present ();

    power = new Native (Indicator.POWER);
    sound = new Native (Indicator.SOUND);
    IndicatorManager.get_default ().register_indicator ("/power", power);
    IndicatorManager.get_default ().register_indicator ("/sound", sound);
    shown (Indicator.POWER);
}

void tear_down (void* fixture) {
    popovers.current_indicator = null;
    service.stop ();
    IndicatorManager.get_default ().deregister_indicator ("/power", power);
    IndicatorManager.get_default ().deregister_indicator ("/sound", sound);
    window.destroy ();
}

void test_register () {
    try {
        run_register ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_register () throws Error {
    var client = new Client ();
    var other = new Client ();
    var id = register_app (client, "org.example.App");

    var entry = shown ("org.example.App");
    spin_until (() => client.slot != null && client.slot["width"].get_int32 () == 30);
    assert_true (client.slot["shown"].get_boolean ());
    assert_cmpint (client.slot["x"].get_int32 (), CompareOperator.GT, 0);
    assert_true (client.slot["foreground"].get_string ().has_prefix ("#"));
    // Only the owner hears of its slot
    assert_null (other.slot);
    assert_true (entry.can_open);

    // A width beyond reason is cut off
    client.call ("SetWidth", new Variant ("(uu)", id, 100000));
    spin_until (() => client.slot["width"].get_int32 () == Services.RemoteIndicator.MAX_WIDTH);

    client.call ("SetVisible", new Variant ("(ub)", id, false));
    spin_until (() => find_entry (panel, "org.example.App") == null);
}

void test_popover () {
    try {
        run_popover ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_popover () throws Error {
    var client = new Client ();
    var id = register_app (client, "org.example.App");
    shown ("org.example.App");

    client.act ("RequestOpen", id);
    assert_cmpstr (current (), CompareOperator.EQ, "org.example.App");
    assert_true (popovers.remote_open);
    spin_until (() => client.signals.length == 1);
    assert_cmpstr (client.signals[0], CompareOperator.EQ, "Open %u 1".printf (id));

    client.act ("RequestClose", id);
    assert_cmpstr (current (), CompareOperator.EQ, "");
    spin_until (() => client.count ("Close") == 1);

    // The client says its popover went: only the opening it is about counts
    client.act ("RequestOpen", id);
    client.call ("Closed", new Variant ("(uu)", id, 1));
    assert_cmpstr (current (), CompareOperator.EQ, "org.example.App");
    client.call ("Closed", new Variant ("(uu)", id, 2));
    assert_cmpstr (current (), CompareOperator.EQ, "");

    // Nothing to close
    client.act ("RequestClose", id);
    assert_cmpstr (current (), CompareOperator.EQ, "");
}

void test_between_native_and_remote () {
    try {
        run_between_native_and_remote ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_between_native_and_remote () throws Error {
    var client = new Client ();
    var id = register_app (client, "org.example.App");
    shown ("org.example.App");

    // Moving onto it with nothing open opens nothing
    client.act ("Entered", id);
    assert_cmpstr (current (), CompareOperator.EQ, "");

    popovers.current_indicator = find_entry (panel, Indicator.POWER);
    assert_false (popovers.remote_open);
    client.act ("Entered", id);
    assert_cmpstr (current (), CompareOperator.EQ, "org.example.App");
    assert_cmpint (power.closes, CompareOperator.EQ, 1);
    assert_false (Gtk.StateFlags.CHECKED in find_entry (panel, Indicator.POWER).get_state_flags ());
    assert_true (Gtk.StateFlags.CHECKED in shown ("org.example.App").get_state_flags ());

    popovers.current_indicator = find_entry (panel, Indicator.SOUND);
    spin_until (() => client.count ("Close") == 1);
    assert_cmpstr (current (), CompareOperator.EQ, Indicator.SOUND);

    // And back, and closed by the panel
    client.act ("Entered", id);
    popovers.current_indicator = null;
    spin_until (() => client.count ("Close") == 2);
}

void test_cannot_open () {
    try {
        run_cannot_open ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_cannot_open () throws Error {
    var client = new Client ();
    var id = register_app (client, "org.example.App", false);
    var entry = shown ("org.example.App");
    assert_false (entry.can_open);

    panel.toggle_indicator ("org.example.App");
    assert_cmpstr (current (), CompareOperator.EQ, "");

    // It can still close what is open
    popovers.current_indicator = find_entry (panel, Indicator.POWER);
    client.act ("Entered", id);
    assert_cmpstr (current (), CompareOperator.EQ, "");

    // Cycling steps over it: it sits left of the system's own
    popovers.current_indicator = find_entry (panel, Indicator.SOUND);
    panel.activate_action ("panel.cycle-back", null);
    assert_cmpstr (current (), CompareOperator.EQ, Indicator.SOUND);
    panel.activate_action ("panel.cycle", null);
    assert_cmpstr (current (), CompareOperator.EQ, Indicator.POWER);
}

void test_cycle_and_toggle () {
    try {
        run_cycle_and_toggle ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_cycle_and_toggle () throws Error {
    var client = new Client ();
    var id = register_app (client, "org.example.App");
    shown ("org.example.App");

    panel.toggle_indicator ("org.example.App");
    assert_cmpstr (current (), CompareOperator.EQ, "org.example.App");

    // Ctrl+Tab arrives at the client, which has the keyboard
    client.call ("Cycle", new Variant ("(ub)", id, false));
    assert_cmpstr (current (), CompareOperator.EQ, Indicator.SOUND);
    panel.activate_action ("panel.cycle-back", null);
    assert_cmpstr (current (), CompareOperator.EQ, "org.example.App");

    // Not from one that is not open
    popovers.current_indicator = find_entry (panel, Indicator.POWER);
    client.call ("Cycle", new Variant ("(ub)", id, false));
    assert_cmpstr (current (), CompareOperator.EQ, Indicator.POWER);
}

void test_refused () {
    try {
        run_refused ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_refused () throws Error {
    var client = new Client ();
    var options = new HashTable<string, Variant> (str_hash, str_equal);
    var register = new Variant ("(ua{sv})", 1, null);

    // Not a Flatpak, and not the broker
    assert_refused (client, "Register", register);

    // A Flatpak the person has not allowed
    fake_access.apps[client.name] = "org.example.App";
    assert_refused (client, "Register", register);

    // Allowed, up to a point, and each under the app's own name
    fake_access.allowed.add ("org.example.App");
    uint[] ids = {};
    for (var i = 0; i < 4; i++) {
        ids += client.register ();
        client.show (ids[i]);
    }

    shown ("org.example.App");
    shown ("org.example.App:4");
    assert_refused (client, "Register", register);

    // No one else's
    var other = new Client ();
    assert_refused (other, "SetWidth", new Variant ("(uu)", ids[0], 10));
    assert_refused (other, "Unregister", new Variant ("(u)", ids[0]));

    client.act ("Unregister", ids[0]);
    spin_until (() => find_entry (panel, "org.example.App") == null);
    assert_refused (client, "Unregister", new Variant ("(u)", ids[0]));
}

void test_broker () {
    try {
        run_broker ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_broker () throws Error {
    var broker = new Client ();
    fake_access.broker = broker.name;

    var second = broker.register (false, "omarchy", 2);
    var first = broker.register (true, "omarchy", 1);
    broker.show (second);
    broker.show (first);
    shown ("omarchy-0001");
    shown ("omarchy-0002");

    // In the broker's order
    var one = shown ("omarchy-0001");
    var two = shown ("omarchy-0002");
    assert_cmpint (Widgets.IndicatorEntry.compare_func (one, two), CompareOperator.LT, 0);

    var options = new VariantBuilder (new VariantType ("a{sv}"));
    options.add ("{sv}", "group", new Variant.string ("Power"));
    assert_refused (broker, "Register", new Variant ("(ua{sv})", 1, options));
}

void test_client_goes () {
    try {
        run_client_goes ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_client_goes () throws Error {
    var client = new Client ();
    register_app (client, "org.example.App");
    shown ("org.example.App");
    popovers.current_indicator = find_entry (panel, "org.example.App");

    client.bus.close_sync ();
    spin_until (() => find_entry (panel, "org.example.App") == null);
    assert_cmpstr (current (), CompareOperator.EQ, "");
}

void test_access_taken_away () {
    try {
        run_access_taken_away ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_access_taken_away () throws Error {
    var client = new Client ();
    var id = register_app (client, "org.example.App");
    var broker = new Client ();
    fake_access.broker = broker.name;
    broker.show (broker.register (true, "omarchy", 0));
    shown ("org.example.App");

    var done = false;
    service.check_access.begin ((object, result) => done = true);
    spin_until (() => done);
    assert_nonnull (find_entry (panel, "org.example.App"));

    fake_access.allowed.remove ("org.example.App");
    service.check_access.begin ();
    spin_until (() => client.count ("Shutdown %u".printf (id)) == 1);
    spin_until (() => find_entry (panel, "org.example.App") == null);
    assert_nonnull (find_entry (panel, "omarchy-0000"));
}

// The real check of who calls, against a made-up /proc
void test_identity () {
    try {
        run_identity ();
    } catch (Error e) {
        error (e.message);
    }
}

void run_identity () throws Error {
    var client = new Client ();
    var root = DirUtils.make_tmp ("proc-XXXXXX");
    var pid = "%d".printf (Posix.getpid ());
    var real = new Services.RemoteIndicatorAccess (root);

    string? app = "unset";
    Error? failure = null;
    var done = false;
    AsyncReadyCallback answer = (object, result) => {
        try {
            app = real.app_id.end (result);
        } catch (Error e) {
            failure = e;
        }
        done = true;
    };

    // A process we cannot look into is not taken for an unsandboxed one
    real.app_id.begin (server, client.name, answer);
    spin_until (() => done);
    assert_true (failure != null);

    DirUtils.create_with_parents (Path.build_filename (root, pid, "root"), 0700);
    failure = null;
    done = false;
    real.app_id.begin (server, client.name, answer);
    spin_until (() => done);
    assert_true (failure == null);
    assert_null (app);

    FileUtils.set_contents (Path.build_filename (root, pid, "root", ".flatpak-info"),
                            "[Application]\nname=org.example.App\n");
    done = false;
    real.app_id.begin (server, client.name, answer);
    spin_until (() => done);
    assert_cmpstr (app, CompareOperator.EQ, "org.example.App");

    // The broker is who owns the name, unless that is an app
    var broker = false;
    done = false;
    client.bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                          new Variant ("(su)", Services.RemoteIndicatorAccess.BROKER_NAME, 0), null,
                          DBusCallFlags.NONE, -1);
    real.is_broker.begin (server, client.name, (object, result) => {
        broker = real.is_broker.end (result);
        done = true;
    });
    spin_until (() => done);
    assert_false (broker);

    FileUtils.remove (Path.build_filename (root, pid, "root", ".flatpak-info"));
    done = false;
    real.is_broker.begin (server, client.name, (object, result) => {
        broker = real.is_broker.end (result);
        done = true;
    });
    spin_until (() => done);
    assert_true (broker);
}

void test_allows () {
    var settings = new Settings ("io.elementary.desktop.wingpanel");
    var real = new Services.RemoteIndicatorAccess ();
    var allowed = false;
    var done = false;
    AsyncReadyCallback answer = (object, result) => {
        allowed = real.allows.end (result);
        done = true;
    };

    // With no App Services to ask, no
    Test.expect_message ("wingpanel", LogLevelFlags.LEVEL_WARNING, "*org.example.App*");
    real.allows.begin ("org.example.App", answer);
    spin_until (() => done);
    Test.assert_expected_messages ();
    assert_false (allowed);

    settings.set_strv ("developer-indicators", { "org.example.App" });
    done = false;
    real.allows.begin ("org.example.App", answer);
    spin_until (() => done);
    assert_true (allowed);
    settings.reset ("developer-indicators");
}

// The other end: Wingpanel's own side of a sandboxed indicator, against the panel's service
class Sandboxed {
    public Client client = new Client ();
    public Native indicator = new Native ("child");
    public Child.ChildPanel child;
    public Gtk.Window window;
    public int height = 0;
    public bool ended = false;
    public string? reason = null;
    public int accepted = 0;

    public Sandboxed (bool allowed = true) {
        fake_access.apps[client.name] = "org.example.App";
        if (allowed) {
            fake_access.allowed.add ("org.example.App");
        }

        child = new Child.ChildPanel (indicator, client.bus);
        child.placed.connect ((output, panel_height) => height = panel_height);
        child.accepted.connect (() => accepted++);
        child.ended.connect ((why) => {
            ended = true;
            reason = why;
        });
        window = new Gtk.Window () { child = child, default_width = 800 };
        window.present ();
        child.start ();
    }

    public string open {
        get {
            return child.popover_manager.current_indicator == null ? "" : "open";
        }
    }

    public void close () {
        child.stop ();
        window.destroy ();
    }
}

void test_child_popover () {
    var app = new Sandboxed ();
    spin_until (() => find_entry (panel, "org.example.App") != null && app.child.shown);
    assert_cmpint (app.height, CompareOperator.GT, 0);

    // A click there opens it here
    app.child.popover_manager.current_indicator = app.child.entry;
    spin_until (() => current () == "org.example.App");

    // The panel closes it for another indicator, and opens it again
    popovers.current_indicator = find_entry (panel, Indicator.POWER);
    spin_until (() => app.open == "");
    panel.toggle_indicator ("org.example.App");
    spin_until (() => app.open == "open");

    // The keyboard went elsewhere there
    app.child.close_popover ();
    spin_until (() => current () == "");

    // Ctrl+Tab there moves the panel on
    panel.toggle_indicator ("org.example.App");
    spin_until (() => app.open == "open");
    app.child.cycle (false);
    spin_until (() => current () == Indicator.SOUND && app.open == "");

    app.close ();
    spin_until (() => find_entry (panel, "org.example.App") == null);
}

void test_child_hides () {
    var app = new Sandboxed ();
    spin_until (() => find_entry (panel, "org.example.App") != null);

    app.indicator.visible = false;
    spin_until (() => find_entry (panel, "org.example.App") == null && !app.child.shown);
    app.indicator.visible = true;
    spin_until (() => find_entry (panel, "org.example.App") != null && app.child.shown);
    app.close ();
}

void test_child_panel_restarts () {
    var app = new Sandboxed ();
    spin_until (() => app.child.shown);
    app.child.popover_manager.current_indicator = app.child.entry;

    service.stop ();
    spin_until (() => !app.child.shown && app.open == "");
    try {
        service.start (server);
    } catch (Error e) {
        error (e.message);
    }
    spin_until (() => app.child.shown && find_entry (panel, "org.example.App") != null);
    assert_false (app.ended);
    assert_cmpint (app.accepted, CompareOperator.EQ, 2);
    app.close ();
}

void test_child_refused () {
    var app = new Sandboxed (false);
    spin_until (() => app.ended);
    assert_nonnull (app.reason);
    // The process draws nothing before it is accepted
    assert_cmpint (app.accepted, CompareOperator.EQ, 0);
    app.close ();
}

void test_child_access_taken_away () {
    var app = new Sandboxed ();
    spin_until (() => app.child.shown);

    fake_access.allowed.remove ("org.example.App");
    service.check_access.begin ();
    spin_until (() => app.ended);
    assert_null (app.reason);
    app.close ();
}

int main (string[] args) {
    Test.init (ref args);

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

    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    try {
        server = Bus.get_sync (BusType.SESSION);
    } catch (Error e) {
        error (e.message);
    }
    service_owner = server.unique_name;
    if (!Gtk.init_check ()) {
        return 77;
    }

    Granite.init ();

    var suite = new TestSuite ("remote-indicator");
    suite.add (new TestCase ("register", set_up, (fixture) => test_register (), tear_down));
    suite.add (new TestCase ("popover", set_up, (fixture) => test_popover (), tear_down));
    suite.add (new TestCase ("between-native-and-remote", set_up, (fixture) => test_between_native_and_remote (), tear_down));
    suite.add (new TestCase ("cannot-open", set_up, (fixture) => test_cannot_open (), tear_down));
    suite.add (new TestCase ("cycle-and-toggle", set_up, (fixture) => test_cycle_and_toggle (), tear_down));
    suite.add (new TestCase ("refused", set_up, (fixture) => test_refused (), tear_down));
    suite.add (new TestCase ("broker", set_up, (fixture) => test_broker (), tear_down));
    suite.add (new TestCase ("client-goes", set_up, (fixture) => test_client_goes (), tear_down));
    suite.add (new TestCase ("access-taken-away", set_up, (fixture) => test_access_taken_away (), tear_down));
    suite.add (new TestCase ("identity", set_up, (fixture) => test_identity (), tear_down));
    suite.add (new TestCase ("allows", set_up, (fixture) => test_allows (), tear_down));
    suite.add (new TestCase ("child-popover", set_up, (fixture) => test_child_popover (), tear_down));
    suite.add (new TestCase ("child-hides", set_up, (fixture) => test_child_hides (), tear_down));
    suite.add (new TestCase ("child-panel-restarts", set_up, (fixture) => test_child_panel_restarts (), tear_down));
    suite.add (new TestCase ("child-refused", set_up, (fixture) => test_child_refused (), tear_down));
    suite.add (new TestCase ("child-access-taken-away", set_up, (fixture) => test_child_access_taken_away (), tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);

    return Test.run ();
}
