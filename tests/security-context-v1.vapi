/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Client bindings for security-context-v1, with which Flatpak marks an app's connection as sandboxed. For the tests.
 */

namespace Test {
    [CCode (cheader_filename = "security-context-v1-client-protocol.h", cname = "struct wp_security_context_manager_v1", cprefix = "wp_security_context_manager_v1_", free_function = "wp_security_context_manager_v1_destroy")]
    public class SecurityContextManager : Wl.Proxy {
        [CCode (cheader_filename = "security-context-v1-client-protocol.h", cname = "wp_security_context_manager_v1_interface")]
        public static Wl.Interface iface;
        public SecurityContext create_listener (int listen_fd, int close_fd);
    }

    [CCode (cheader_filename = "security-context-v1-client-protocol.h", cname = "struct wp_security_context_v1", cprefix = "wp_security_context_v1_", free_function = "wp_security_context_v1_destroy")]
    public class SecurityContext : Wl.Proxy {
        public void set_sandbox_engine (string name);
        public void set_app_id (string app_id);
        public void set_instance_id (string instance_id);
        public void commit ();
    }
}
