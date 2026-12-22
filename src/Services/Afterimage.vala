/*
 * Oculus Desktop downstream. Straight after the login screen, gala shows the greeter's last frame over the desktop while
 * the shell starts (oculus-afterimage). The indicators the login screen had are already in that frame, so they appear
 * at once under it; the others slide in when the frame has gone.
 */
[DBus (name = "com.oculusdesktop.gala.Afterimage")]
private interface Wingpanel.Services.AfterimageProxy : GLib.Object {
    public abstract bool showing { owned get; }
}

public class Wingpanel.Services.Afterimage : GLib.Object {
    private static Afterimage? instance;

    public static Afterimage get_default () {
        if (instance == null) {
            instance = new Afterimage ();
        }

        return instance;
    }

    /** True while gala covers the screen with the greeter's last frame */
    public bool showing { get; private set; default = false; }

    /** Emitted once, when the frame has gone */
    public signal void finished ();

    // Whatever happens to gala's notice, the indicators must never stay hidden: gala's own timeout is 8 seconds
    private const uint GIVE_UP_SECONDS = 10;
    private const uint POLL_MS = 250;

    private AfterimageProxy? proxy;

    private Afterimage () {
        try {
            proxy = Bus.get_proxy_sync<AfterimageProxy> (
                SESSION, "com.oculusdesktop.gala.Afterimage", "/com/oculusdesktop/gala/Afterimage",
                DBusProxyFlags.DO_NOT_AUTO_START
            );
            showing = proxy.showing;
            if (showing) {
                ((DBusProxy) proxy).g_properties_changed.connect ((changed) => {
                    var value = changed.lookup_value ("Showing", VariantType.BOOLEAN);
                    if (value != null && !value.get_boolean ()) {
                        finish ();
                    }
                });

                // The notice can be missed (it is sent once); ask as well
                Timeout.add (POLL_MS, () => {
                    if (!showing) {
                        return Source.REMOVE;
                    }

                    ask.begin ();
                    return Source.CONTINUE;
                });
                Timeout.add_seconds (GIVE_UP_SECONDS, () => {
                    finish ();
                    return Source.REMOVE;
                });
            }
        } catch (Error e) {
            // An older gala, or one that has not taken the name yet: everything appears as it always did
            debug ("No afterimage: %s", e.message);
            showing = false;
        }
    }

    private async void ask () {
        try {
            var reply = yield ((DBusProxy) proxy).get_connection ().call (
                "com.oculusdesktop.gala.Afterimage", "/com/oculusdesktop/gala/Afterimage",
                "org.freedesktop.DBus.Properties", "Get",
                new Variant ("(ss)", "com.oculusdesktop.gala.Afterimage", "Showing"),
                new VariantType ("(v)"), DBusCallFlags.NO_AUTO_START, 1000
            );
            if (!reply.get_child_value (0).get_variant ().get_boolean ()) {
                finish ();
            }
        } catch (Error e) {
            // Gala cannot be asked: do not wait for it
            finish ();
        }
    }

    private void finish () {
        if (!showing) {
            return;
        }

        showing = false;
        finished ();
    }
}
