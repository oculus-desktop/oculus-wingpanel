/* SPDX-License-Identifier: GPL-3.0-or-later */
// What a sandboxed indicator needs of the compositor, under a headless gala (see gala/wayland-test.sh)

// The names of the compositor's globals on a connection, having bound the security context manager if asked for
string[] globals_of (Wl.Display display, out Test.SecurityContextManager? manager) {
    var registry = new Wingpanel.Services.WaylandRegistry (display);
    string[] names = {};
    Test.SecurityContextManager? found = null;
    var finished = false;
    registry.global.connect ((wl_registry, name, interface_name, version) => {
        names += interface_name;
        if (interface_name == "wp_security_context_manager_v1") {
            found = wl_registry.bind<Test.SecurityContextManager> (name, ref Test.SecurityContextManager.iface, 1);
        }
    });
    registry.done.connect (() => finished = true);
    while (!finished) {
        assert_cmpint (display.dispatch (), CompareOperator.GE, 0);
    }

    manager = (owned) found;
    return names;
}

// Without oculus_panel_attach_v1 the panel is raised over an indicator as soon as one of its own popovers takes the
// keyboard, and the icon goes blank. No grant file names this app: the panel's developer override writes none
void test_sandboxed_globals () {
    var display = new Wl.Display.connect (null);
    assert_nonnull (display);
    Test.SecurityContextManager manager;
    globals_of (display, out manager);
    if (manager == null) {
        GLib.Test.skip ("The compositor has no security contexts");
        return;
    }

    var path = Path.build_filename (Environment.get_user_runtime_dir (), "sandboxed");
    int[] close_pipe = new int[2];
    assert_cmpint (Posix.pipe (close_pipe), CompareOperator.EQ, 0);

    try {
        var listener = new Socket (SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
        listener.bind (new UnixSocketAddress (path), false);
        listener.listen ();

        var context = manager.create_listener (listener.get_fd (), close_pipe[0]);
        context.set_sandbox_engine ("org.flatpak");
        context.set_app_id ("org.example.Indicator");
        context.set_instance_id ("1");
        context.commit ();
        assert_cmpint (display.roundtrip (), CompareOperator.GE, 0);
    } catch (Error e) {
        error (e.message);
    }

    var sandboxed = new Wl.Display.connect (path);
    assert_nonnull (sandboxed);
    Test.SecurityContextManager? none;
    var names = globals_of (sandboxed, out none);

    // The connection really is a sandboxed one
    assert_false ("oculus_desktop_shell_v1" in names);
    assert_true ("oculus_panel_attach_v1" in names);

    Posix.close (close_pipe[0]);
    Posix.close (close_pipe[1]);
}

int main (string[] args) {
    GLib.Test.init (ref args);
    // Only ever a gala that the script has started for this test
    if (Environment.get_variable ("WINGPANEL_GALA_SESSION") == null) {
        return 77;
    }

    GLib.Test.add_func ("/sandbox/globals", test_sandboxed_globals);
    return GLib.Test.run ();
}
