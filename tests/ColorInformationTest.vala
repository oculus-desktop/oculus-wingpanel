/* SPDX-License-Identifier: GPL-3.0-or-later */
// The gala plugin's reading of the wallpaper under the panel, in a headless mutter that this program is itself.
// Exits with 77, which meson counts as skipped, where no such compositor can run (no GPU or render node).

const int WIDTH = 640;
const int HEIGHT = 480;
const int PANEL = 32;

[CCode (cname = "_exit", cheader_filename = "unistd.h")]
extern void leave (int status);

TestContext context;

// What the whole picture looks like: rows of it, from the top
struct Stripe {
    int x;
    int y;
    int width;
    int height;
    uint8 r;
    uint8 g;
    uint8 b;
}

public class TestContext : GLib.Object {
    public Meta.Context meta;
    public Clutter.Actor stage;
}

Clutter.Actor rectangle (int x, int y, int width, int height, uint8 r, uint8 g, uint8 b) {
    var actor = new Clutter.Actor ();
    actor.set_position (x, y);
    actor.set_size (width, height);
    actor.background_color = Cogl.Color.from_string ("#%02x%02x%02x".printf (r, g, b));
    return actor;
}

void spin_until (owned SourceFunc done) {
    var deadline = get_monotonic_time () + 30 * TimeSpan.SECOND;
    while (!done ()) {
        assert_true (get_monotonic_time () < deadline);
        MainContext.default ().iteration (true);
    }
}

WingpanelInterface.Utils.ColorInformation measure (Stripe[] stripes, int panel_height = PANEL) {
    var picture = rectangle (0, 0, WIDTH, HEIGHT, 0, 0, 0);
    foreach (var stripe in stripes) {
        picture.add_child (rectangle (stripe.x, stripe.y, stripe.width, stripe.height, stripe.r, stripe.g, stripe.b));
    }
    context.stage.add_child (picture);

    WingpanelInterface.Utils.ColorInformation? result = null;
    WingpanelInterface.Utils.get_actor_color_information.begin (picture, WIDTH, panel_height, (object, res) => {
        try {
            result = WingpanelInterface.Utils.get_actor_color_information.end (res);
        } catch (Error e) {
            error (e.message);
        }
    });
    spin_until (() => result != null);
    picture.destroy ();
    return result;
}

void assert_near (double value, double expected) {
    assert_cmpfloat_with_epsilon (value, expected, 0.01);
}

void test_solid () {
    var white = measure ({ { 0, 0, WIDTH, HEIGHT, 255, 255, 255 } });
    assert_near (white.mean_luminance, 255);
    assert_near (white.luminance_variance, 0);
    assert_near (white.mean_acutance, 0);

    var red = measure ({ { 0, 0, WIDTH, HEIGHT, 255, 0, 0 } });
    assert_near (red.mean_luminance, 0.3 * 255);
}

// Only the strip the panel covers counts, and it is the top one
void test_strip () {
    var top = measure ({ { 0, 0, WIDTH, PANEL + 2, 255, 255, 255 }, { 0, PANEL + 2, WIDTH, HEIGHT, 0, 255, 0 } });
    assert_near (top.mean_luminance, 255);
    assert_near (top.luminance_variance, 0);
}

// Columns of 4 pixels, white and black in turn: what gala takes for a busy background
void test_busy () {
    Stripe[] stripes = {};
    for (var x = 0; x < WIDTH; x += 8) {
        stripes += Stripe () { x = x, y = 0, width = 4, height = HEIGHT, r = 255, g = 255, b = 255 };
    }

    var busy = measure (stripes);
    // mutter pads the offscreen picture by the two pixels that are skipped, so what counts starts at the left edge
    var white_columns = 0;
    var edges = 0;
    for (var x = 0; x < WIDTH - 2; x++) {
        if (x % 8 < 4) white_columns++;
        if (x > 0 && x < WIDTH - 3 && (x % 4 == 0 || x % 4 == 3)) edges++;
    }
    var share = (double) white_columns / (WIDTH - 2);
    assert_near (busy.mean_luminance, 255 * share);
    assert_near (busy.luminance_variance, 255 * 255 * share * (1 - share));
    assert_near (busy.mean_acutance, 255.0 * edges * (PANEL - 2) / ((WIDTH - 4) * (PANEL - 2)));
}

void test_readback () {
    measure ({ { 0, 0, WIDTH, HEIGHT, 10, 20, 30 } });
    // The strip and the two rows and columns that are skipped, not the whole picture
    assert_cmpuint ((uint) WingpanelInterface.Utils.last_readback_bytes, CompareOperator.EQ, WIDTH * (PANEL + 2) * 4);
}

public class TestPlugin : Meta.Plugin {
    public override void start () {
        context.stage = (Clutter.Actor) get_display ().get_compositor ().get_stage ();
        context.stage.show ();
        Idle.add (() => {
            var suite = new TestSuite ("color-information");
            suite.add (new TestCase ("solid", () => {}, (fixture) => test_solid (), () => {}));
            suite.add (new TestCase ("strip", () => {}, (fixture) => test_strip (), () => {}));
            suite.add (new TestCase ("busy", () => {}, (fixture) => test_busy (), () => {}));
            suite.add (new TestCase ("readback", () => {}, (fixture) => test_readback (), () => {}));
            TestSuite.get_root ().add_suite ((owned) suite);
            // Tearing mutter down from inside itself hangs; the bus goes with this process
            var result = Test.run ();
            stdout.flush ();
            leave (result);
            return Source.REMOVE;
        });
    }
}

int main (string[] args) {
    Test.init (ref args);

    // A bus, a runtime folder and settings of its own: never the running desktop's
    var runtime = "";
    try {
        runtime = DirUtils.make_tmp ("wingpanel-mutter-XXXXXX");
    } catch (Error e) {
        error (e.message);
    }
    var bus = new TestDBus (TestDBusFlags.NONE);
    bus.up (); // which forgets XDG_RUNTIME_DIR and the display
    Environment.set_variable ("XDG_RUNTIME_DIR", runtime, true);
    Environment.set_variable ("HOME", runtime, true);
    Environment.set_variable ("XDG_CONFIG_HOME", runtime, true);
    Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    Environment.unset_variable ("DISPLAY");
    Environment.unset_variable ("WAYLAND_DISPLAY");
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", bus.get_bus_address (), true);

    // mutter warns about what a test machine lacks
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    context = new TestContext ();
    context.meta = new Meta.Context ("wingpanel-test");
    var arguments = new string[] {
        "test", "--headless", "--no-x11", "--wayland-display=wingpanel-test", "--virtual-monitor", "%dx%d".printf (WIDTH, HEIGHT)
    };
    unowned string[]? argv = arguments;
    try {
        context.meta.configure (ref argv);
        context.meta.set_plugin_gtype (typeof (TestPlugin));
        context.meta.setup ();
        context.meta.start ();
        context.meta.run_main_loop ();
    } catch (Error e) {
        print ("1..0 # SKIP no headless compositor: %s\n", e.message);
        return 77;
    }

    return 1;
}
