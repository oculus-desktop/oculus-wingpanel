/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Reports what a window does that can change the panel's background. The windows are Meta.Window, taken here as objects
 * so that this can be tested without mutter.
 */
public class WingpanelInterface.WindowWatcher : Object {
    private const uint MINIMIZE_DURATION = 200;
    private const uint SNAP_DURATION = 250;
    private const uint WORKSPACE_SWITCH_DURATION = 300;

    private static uint instances = 0;
    // Marks the windows this watcher is connected to; the mark goes with the window
    private string mark;

    public signal void changed (uint animation_duration);

    construct {
        mark = "wingpanel-watched-%u".printf (++instances);
    }

    /** Connects to the window, which is met again on every return to its workspace */
    public void watch (Object window) {
        if (window.get_data<bool> (mark)) {
            return;
        }

        window.set_data<bool> (mark, true);

        window.notify["maximized-vertically"].connect (on_snapped);
        window.notify["minimized"].connect (on_minimized);
        window.notify["fullscreen"].connect (on_snapped);
        window.notify["window-type"].connect (on_snapped);
        Signal.connect_object (window, "workspace-changed", (Callback) on_workspace_changed, this, ConnectFlags.SWAPPED);
    }

    private void on_snapped () {
        changed (SNAP_DURATION);
    }

    private void on_minimized () {
        changed (MINIMIZE_DURATION);
    }

    private void on_workspace_changed () {
        changed (WORKSPACE_SWITCH_DURATION);
    }
}
