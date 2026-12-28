/*
 * Oculus Desktop downstream. Straight after the login screen, gala shows the greeter's last frame over the desktop while
 * the shell starts (oculus-afterimage). The indicators the login screen had are already in that frame, so they appear
 * at once under it; the others slide in when the frame has gone.
 */
public class Wingpanel.Services.Afterimage : GLib.Object {
    private const string NAME = "com.oculusdesktop.gala.Afterimage";
    private const string PATH = "/com/oculusdesktop/gala/Afterimage";

    private static Afterimage? instance;

    /**
     * For a panel over which gala never shows a frame, the login screen's and the installer's: there is nothing to ask.
     * Before the first get_default (), and once is enough
     */
    public static void never_covers () {
        if (instance == null) {
            instance = new Afterimage (false);
        }
    }

    public static Afterimage get_default () {
        if (instance == null) {
            instance = new Afterimage (true);
        }

        return instance;
    }

    /** False until gala has answered, or cannot be asked; until then nothing is to be shown */
    public bool known { get; private set; default = false; }

    /** True while gala covers the screen with the greeter's last frame */
    public bool showing { get; private set; default = false; }

    /** Emitted once, when the frame has gone */
    public signal void finished ();

    // Whatever happens to gala's notice, the indicators must never stay hidden: gala's own timeout is 8 seconds
    private const uint GIVE_UP_SECONDS = 10;
    private const uint POLL_MS = 250;

    private DBusConnection? bus;
    private uint subscription = 0;

    private Afterimage (bool ask_gala) {
        if (ask_gala) {
            start.begin ();
        } else {
            known = true;
        }
    }

    private async void start () {
        var covered = false;
        try {
            bus = yield Bus.get (SESSION);
            // Before asking, so that the frame cannot go unnoticed in between
            subscription = bus.signal_subscribe (
                NAME, "org.freedesktop.DBus.Properties", "PropertiesChanged", PATH, NAME, DBusSignalFlags.NONE,
                (connection, sender, path, iface, signal_name, parameters) => {
                    var value = parameters.get_child_value (1).lookup_value ("Showing", VariantType.BOOLEAN);
                    if (value != null && !value.get_boolean ()) {
                        finish ();
                    }
                }
            );
            covered = yield query (GIVE_UP_SECONDS * 1000);
        } catch (Error e) {
            // An older gala, or one that has not taken the name yet: everything appears as it always did
            debug ("No afterimage: %s", e.message);
        }

        showing = covered;
        if (covered) {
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
        } else {
            unsubscribe ();
        }

        known = true;
    }

    private async bool query (uint timeout_ms) throws Error {
        var reply = yield bus.call (
            NAME, PATH, "org.freedesktop.DBus.Properties", "Get", new Variant ("(ss)", NAME, "Showing"),
            new VariantType ("(v)"), DBusCallFlags.NO_AUTO_START, (int) timeout_ms
        );
        return reply.get_child_value (0).get_variant ().get_boolean ();
    }

    private async void ask () {
        try {
            if (!yield query (1000)) {
                finish ();
            }
        } catch (Error e) {
            // Gala cannot be asked: do not wait for it
            finish ();
        }
    }

    private void unsubscribe () {
        if (subscription != 0) {
            bus.signal_unsubscribe (subscription);
            subscription = 0;
        }
    }

    private void finish () {
        if (!showing) {
            return;
        }

        showing = false;
        unsubscribe ();
        finished ();
    }
}
