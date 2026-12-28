/* SPDX-License-Identifier: GPL-3.0-or-later */
// The panel's own dealings with the compositor, under a headless gala (see gala/wayland-test.sh): none may wait for it

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

Posix.pid_t gala;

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

unowned Wl.Display wayland () {
    return ((Gdk.Wayland.Display) Gdk.Display.get_default ()).get_wl_display ();
}

void test_busy_compositor () {
    string[] globals = {};
    var finished = false;

    assert_cmpint (Posix.kill (gala, Posix.Signal.STOP), CompareOperator.EQ, 0);
    var waker = new Thread<void*> ("waker", () => {
        Thread.usleep (500000);
        Posix.kill (gala, Posix.Signal.CONT);
        return null;
    });

    var start = get_monotonic_time ();
    var registry = new Wingpanel.Services.WaylandRegistry (wayland ());
    var waited = (get_monotonic_time () - start) / TimeSpan.MILLISECOND;
    registry.global.connect ((wl_registry, name, interface_name, version) => globals += interface_name);
    registry.done.connect (() => finished = true);
    waker.join ();
    assert_cmpint64 (waited, CompareOperator.LT, Test.Stall.LIMIT_MS);

    spin_until (() => finished);
    assert_true ("oculus_desktop_shell_v1" in globals);
}

// The longest the main loop stands still while a window is shown and gala does not answer for half a second
int64 present_while_stopped (Gtk.Window window) {
    assert_cmpint (Posix.kill (gala, Posix.Signal.STOP), CompareOperator.EQ, 0);
    var waker = new Thread<void*> ("waker", () => {
        Thread.usleep (500000);
        Posix.kill (gala, Posix.Signal.CONT);
        return null;
    });
    var stall = new Test.Stall ();
    window.visible = true; // present () also waits for an activation token, inside GTK
    var longest = stall.finish (1000);
    waker.join ();
    return longest;
}

void test_panel_window () {
    var window = new Wingpanel.PanelWindow ();
    spin (500);
    assert_cmpint64 (present_while_stopped (window), CompareOperator.LT, Test.Stall.LIMIT_MS);
    spin (1000);
    window.destroy ();
}

class FakeIndicator : Wingpanel.Indicator {
    public FakeIndicator () {
        Object (code_name: "fake", visible: true);
    }

    public override Gtk.Widget get_display_widget () {
        return new Gtk.Label ("fake");
    }

    public override Gtk.Widget? get_widget () {
        return null;
    }

    public override void opened () {}
    public override void closed () {}
}

// The window attaches once the compositor has mapped it, so that is when gala stops answering here. A handler of the
// surface that is connected while it is realized, ahead of the window's own, is where to stop it
void test_child_window () {
    Wingpanel.Child.ChildWindow window;
    try {
        window = new Wingpanel.Child.ChildWindow (
            new Wingpanel.Child.ChildPanel (new FakeIndicator (), Bus.get_sync (BusType.SESSION))
        );
    } catch (Error e) {
        error (e.message);
    }

    Test.Stall? stall = null;
    Thread<void*>? waker = null;
    Signal.add_emission_hook (Signal.lookup ("realize", typeof (Gtk.Widget)), 0, (hint, values) => {
        if (values[0].get_object () != window) {
            return true;
        }

        unowned var surface = window.get_surface ();
        surface.notify["mapped"].connect (() => {
            if (!surface.mapped || stall != null) {
                return;
            }

            assert_cmpint (Posix.kill (gala, Posix.Signal.STOP), CompareOperator.EQ, 0);
            waker = new Thread<void*> ("waker", () => {
                Thread.usleep (500000);
                Posix.kill (gala, Posix.Signal.CONT);
                return null;
            });
            stall = new Test.Stall ();
        });
        return false;
    });

    window.visible = true;
    spin_until (() => stall != null);
    assert_cmpint64 (stall.finish (1000), CompareOperator.LT, Test.Stall.LIMIT_MS);
    waker.join ();
    window.destroy ();
}

// Whoever holds the other end of the Wayland connection, which is who has to be stopped
Posix.pid_t compositor () {
    try {
        var socket = new Socket.from_fd (Posix.dup (wayland ().get_fd ()));
        return socket.get_credentials ().get_unix_pid ();
    } catch (Error e) {
        error (e.message);
    }
}

int main (string[] args) {
    GLib.Test.init (ref args);
    // Only ever a gala that the script has started for this test
    if (Environment.get_variable ("WINGPANEL_GALA_SESSION") == null || !Gtk.init_check () ||
        !(Gdk.Display.get_default () is Gdk.Wayland.Display)) {
        return 77;
    }
    gala = compositor ();
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    var suite = new TestSuite ("wayland");
    suite.add (new TestCase ("busy-compositor", () => {}, (fixture) => test_busy_compositor (), () => {}));
    suite.add (new TestCase ("panel-window", () => {}, (fixture) => test_panel_window (), () => {}));
    suite.add (new TestCase ("child-window", () => {}, (fixture) => test_child_window (), () => {}));
    TestSuite.get_root ().add_suite ((owned) suite);
    return GLib.Test.run ();
}
