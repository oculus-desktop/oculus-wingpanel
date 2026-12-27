# Built only for `meson test`
src = meson.project_source_root() / 'src'

test_config = configuration_data()
# The indicator manager under test scans a folder of the build tree, not the installed one
test_config.set_quoted('INDICATORS_DIR', meson.current_build_dir() / 'indicators')
configure_file(configuration: test_config, output: 'config.h')

test_indicator = shared_module('test-indicator',
    'TestIndicator.vala',
    dependencies: [libwingpanel_dep, granite_dep],
    build_by_default: false
)

test_plugin = custom_target('plugin',
    input: test_indicator,
    output: 'indicators',
    command: [find_program('sh'), '-c', 'rm -rf "$2" && mkdir -p "$2/sub" && cp "$1" "$2/sub/libsound.so"', 'sh', '@INPUT@', '@OUTPUT@'],
    build_by_default: false
)

test_schemas = custom_target('test-schemas',
    input: '../schemas/io.elementary.desktop.wingpanel.gschema.xml',
    output: 'gschemas.compiled',
    # The panel's own schema, and the theme key that belongs to the settings daemon
    command: [
        find_program('sh'), '-c',
        'mkdir -p "$1/schema-src" && cp "$2"/schemas/*.xml "$2"/tests/theme.gschema.xml "$1/schema-src" && glib-compile-schemas --targetdir="$1" "$1/schema-src"',
        'sh', '@OUTDIR@', meson.project_source_root()
    ],
    build_by_default: false
)

# Each test program starts a bus of its own
dbus_daemon = find_program('dbus-daemon', required: false)
if dbus_daemon.found()
    test('panel',
        executable('test-panel',
            'PanelTest.vala',
            src / 'Services/Afterimage.vala',
            src / 'Services/BackgroundManager.vala',
            src / 'Services/IndicatorManager.vala',
            src / 'Services/PopoverManager.vala',
            src / 'Services/RemoteIndicator.vala',
            src / 'Services/WMDBus.vala',
            src / 'Widgets/IndicatorBar.vala',
            src / 'Widgets/IndicatorEntry.vala',
            src / 'Widgets/Panel.vala',
            dependencies: [libwingpanel_lib_dep, gtk_dep, granite_dep, posix_dep, config_vapi],
            include_directories: include_directories('.'),
            build_by_default: false
        ),
        depends: [test_plugin, test_schemas],
        env: [
            'GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir(),
            'GSETTINGS_BACKEND=memory'
        ]
    )
endif


remote_indicator_tests = executable('test-remote-indicator',
    'RemoteIndicatorTest.vala',
    src / 'Child/ChildPanel.vala',
    src / 'Services/Afterimage.vala',
    src / 'Services/BackgroundManager.vala',
    src / 'Services/IndicatorManager.vala',
    src / 'Services/PopoverManager.vala',
    src / 'Services/RemoteIndicator.vala',
    src / 'Services/RemoteIndicatorAccess.vala',
    src / 'Services/RemoteIndicatorService.vala',
    src / 'Services/WMDBus.vala',
    src / 'Widgets/IndicatorBar.vala',
    src / 'Widgets/IndicatorEntry.vala',
    src / 'Widgets/Panel.vala',
    dependencies: [libwingpanel_lib_dep, gtk_dep, granite_dep, posix_dep, config_vapi],
    include_directories: include_directories('.'),
    build_by_default: false
)

if dbus_daemon.found()
    test('remote-indicator', remote_indicator_tests,
        depends: test_schemas,
        env: [
            'GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir(),
            'GSETTINGS_BACKEND=memory'
        ]
    )
endif


window_tests = executable('test-window',
    'WindowTest.vala',
    src / 'PanelWindow.vala',
    src / 'Services/Afterimage.vala',
    src / 'Services/BackgroundManager.vala',
    src / 'Services/DisplayConfig.vala',
    src / 'Services/IndicatorManager.vala',
    src / 'Services/PopoverManager.vala',
    src / 'Services/ThemeWatcher.vala',
    src / 'Services/RemoteIndicator.vala',
    src / 'Services/WMDBus.vala',
    src / 'Widgets/IndicatorBar.vala',
    src / 'Widgets/IndicatorEntry.vala',
    src / 'Widgets/Panel.vala',
    # gtk4-layer-shell has to be linked before libwayland-client
    dependencies: [
        gtk_layer_shell_dep, libwingpanel_lib_dep, gtk_dep, gdk_wl_dep, granite_dep, posix_dep,
        wl_client_dep, oculus_desktop_shell_dep, config_vapi
    ],
    include_directories: include_directories('.'),
    build_by_default: false
)

if dbus_daemon.found()
    test('window', window_tests,
        depends: test_schemas,
        env: [
            'GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir(),
            'GSETTINGS_BACKEND=memory',
            'GDK_SCALE=2'
        ]
    )
endif
