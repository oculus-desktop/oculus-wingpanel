/* SPDX-License-Identifier: GPL-3.0-or-later */
// The gala plugin's watch on windows, with stand-ins for mutter's

class FakeWindow : Object {
    public bool maximized_vertically { get; set; }
    public bool minimized { get; set; }
    public bool fullscreen { get; set; }
    public int window_type { get; set; }

    public signal void workspace_changed ();
}

WingpanelInterface.WindowWatcher watcher;
uint[] reports;

void set_up (void* fixture) {
    watcher = new WingpanelInterface.WindowWatcher ();
    reports = {};
    watcher.changed.connect ((duration) => reports += duration);
}

void tear_down (void* fixture) {
    watcher = null;
}

// Every switch to a workspace meets its windows again
void test_once () {
    var window = new FakeWindow ();
    var other = new FakeWindow ();
    for (var i = 0; i < 5; i++) {
        watcher.watch (window);
    }
    watcher.watch (other);

    window.maximized_vertically = true;
    window.minimized = true;
    window.fullscreen = true;
    window.window_type = 1;
    window.workspace_changed ();
    other.minimized = true;
    assert_cmpint (reports.length, CompareOperator.EQ, 6);
    uint[] expected = { 250, 200, 250, 250, 300, 200 };
    for (var i = 0; i < expected.length; i++) {
        assert_cmpuint (reports[i], CompareOperator.EQ, expected[i]);
    }
}

// A panel that restarts gets a watcher of its own, and the old one lets go
void test_replaced () {
    var window = new FakeWindow ();
    watcher.watch (window);
    var gone = WeakRef (watcher);
    watcher = null;
    assert_null (gone.get ());
    window.minimized = true;
    assert_cmpint (reports.length, CompareOperator.EQ, 0);

    watcher = new WingpanelInterface.WindowWatcher ();
    watcher.changed.connect ((duration) => reports += duration);
    watcher.watch (window);
    window.workspace_changed ();
    assert_cmpint (reports.length, CompareOperator.EQ, 1);
}

int main (string[] args) {
    Test.init (ref args);

    var suite = new TestSuite ("window-watcher");
    suite.add (new TestCase ("once", set_up, (fixture) => test_once (), tear_down));
    suite.add (new TestCase ("replaced", set_up, (fixture) => test_replaced (), tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
