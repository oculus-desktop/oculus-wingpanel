/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * `com.oculusdesktop.wingpanel --indicator=MODULE`: one indicator module in a process of its own, which is how a
 * Flatpak app puts an indicator in the panel. The module is an ordinary Wingpanel indicator. The process stays as long
 * as the indicator is wanted.
 */
public class Wingpanel.Child.ChildApplication : Gtk.Application {
    public const string OPTION = "indicator";

    private string? module = null;
    private ChildPanel? panel = null;
    private int status = 0;

    public ChildApplication () {
        Object (
            application_id: Environment.get_variable ("FLATPAK_ID"),
            // The app itself may hold the name of its ID
            flags: ApplicationFlags.NON_UNIQUE,
            // Where the panel's style sheet is
            resource_base_path: "/com/oculusdesktop/wingpanel"
        );

        add_main_option (OPTION, 0, NONE, FILENAME, "Show one indicator module in the panel", "PATH");
    }

    protected override int handle_local_options (VariantDict options) {
        var path = options.lookup_value (OPTION, VariantType.BYTESTRING);
        module = path != null ? path.get_bytestring () : null;
        return -1;
    }

    protected override void startup () {
        base.startup ();
        Granite.init ();
    }

    protected override void activate () {
        if (panel != null) {
            return;
        }

        unowned var manager = IndicatorManager.get_default ();
        Indicator? indicator = null;
        manager.indicator_added.connect ((added) => indicator = added);
        manager.load_module (module, ServerType.SESSION);

        var connection = get_dbus_connection ();
        try {
            if (connection == null) {
                connection = Bus.get_sync (BusType.SESSION);
            }
        } catch (Error e) {
            fail (e.message);
            return;
        }

        if (indicator == null) {
            fail ("%s holds no indicator".printf (module));
            return;
        }

        panel = new ChildPanel (indicator, connection);
        panel.ended.connect ((reason) => {
            if (reason != null) {
                fail (reason);
            } else {
                quit ();
            }
        });

        // Nothing is drawn until the panel has taken the indicator: a refused one must not reach for the compositor's
        // layer shell, which would ask the person whether this app may draw over everything
        hold ();
        ChildWindow? window = null;
        panel.accepted.connect (() => {
            if (window == null) {
                window = new ChildWindow (panel);
                add_window (window);
                window.present ();
            }
        });
        panel.start ();
    }

    private void fail (string reason) {
        printerr ("Cannot show the indicator: %s\n", reason);
        status = 1;
        quit ();
    }

    /** Whether the command line asks for a single indicator */
    public static bool wanted (string[] args) {
        foreach (unowned var arg in args) {
            if (arg == "--" + OPTION || arg.has_prefix ("--" + OPTION + "=")) {
                return true;
            }
        }

        return false;
    }

    public int run_indicator (string[] args) {
        var result = run (args);
        return result != 0 ? result : status;
    }
}
