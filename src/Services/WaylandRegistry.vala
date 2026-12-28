/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * The compositor's list of globals, asked for without waiting: a compositor that is busy (at login it often is) must not
 * hold the main loop. `global` reports each one, and `done` that those there were have all been reported.
 */
public class Wingpanel.Services.WaylandRegistry : Object {
    public signal void global (Wl.Registry registry, uint32 name, string interface_name, uint32 version);
    public signal void done ();

    private static Wl.RegistryListener registry_listener;
    private static Wl.CallbackListener done_listener;
    // Both are let go once the list is complete
    private Wl.Registry? registry;
    private unowned Wl.Callback? answered = null;

    public WaylandRegistry (Wl.Display display) {
        registry_listener.global = (data, registry, name, interface_name, version) => {
            unowned var self = (WaylandRegistry) data;
            self.global (registry, name, interface_name, version);
        };
        // A monitor unplugged meanwhile takes a global away, and Wayland crashes on an event without a handler
        registry_listener.global_remove = (data, registry, name) => {};
        done_listener.done = (data, callback, serial) => {
            unowned var self = (WaylandRegistry) data;
            self.done ();
            self.registry = null;
            self.forget_answer ();
        };

        registry = display.get_registry ();
        listen_to_registry (registry, ref registry_listener, this);
        answered = display.sync ();
        listen_for_answer (answered, ref done_listener, this);
    }

    ~WaylandRegistry () {
        forget_answer ();
    }

    // Wayland keeps the pointer to a listener; the binding's add_listener () hands it a copy on the stack
    [CCode (cname = "wl_registry_add_listener", cheader_filename = "wayland-client.h")]
    private static extern int listen_to_registry (Wl.Registry registry, ref Wl.RegistryListener listener, void* data);
    [CCode (cname = "wl_callback_add_listener", cheader_filename = "wayland-client.h")]
    private static extern int listen_for_answer (Wl.Callback callback, ref Wl.CallbackListener listener, void* data);

    // The binding neither owns nor destroys a callback
    [CCode (cname = "wl_callback_destroy", cheader_filename = "wayland-client.h")]
    private static extern void destroy_callback (Wl.Callback callback);

    private void forget_answer () {
        if (answered != null) {
            destroy_callback (answered);
            answered = null;
        }
    }
}
