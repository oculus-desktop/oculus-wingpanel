/* SPDX-License-Identifier: GPL-3.0-or-later */
// The plugin the indicator manager loads in the test

public class Test.PluginIndicator : Wingpanel.Indicator {
    public PluginIndicator () {
        Object (code_name: Wingpanel.Indicator.SOUND, visible: true);
    }

    public override Gtk.Widget get_display_widget () { return new Gtk.Label ("plugin"); }
    public override Gtk.Widget? get_widget () { return new Gtk.Label ("plugin popover"); }
    public override void opened () {}
    public override void closed () {}
}

public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.ServerType server_type) {
    return server_type == Wingpanel.ServerType.SESSION ? new Test.PluginIndicator () : null;
}
