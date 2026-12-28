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

# Under a headless gala of their own on a private bus; they skip where gala (or bwrap) cannot run
bash = find_program('bash', required: false)
if bash.found()
    test('gala-plugin', bash,
        args: [files('gala/plugin-test.sh'), wingpanel_interface],
        timeout: 120,
        is_parallel: false
    )

    test('focus', bash,
        args: [
            files('gala/focus-test.sh'),
            wingpanel_interface,
            executable('test-focus',
                'FocusTest.vala',
                # gtk4-layer-shell has to be linked before libwayland-client
                dependencies: [gtk_layer_shell_dep, gtk_dep, gdk_wl_dep],
                build_by_default: false
            )
        ],
        timeout: 120,
        is_parallel: false
    )

    test('wayland', bash,
        args: [
            files('gala/wayland-test.sh'),
            executable('test-wayland',
                'WaylandTest.vala',
                'Stall.vala',
                src / 'Child/ChildPanel.vala',
                src / 'Child/ChildWindow.vala',
                src / 'PanelWindow.vala',
                src / 'Services/Afterimage.vala',
                src / 'Services/BackgroundManager.vala',
                src / 'Services/DisplayConfig.vala',
                src / 'Services/IndicatorManager.vala',
                src / 'Services/PopoverManager.vala',
                src / 'Services/RemoteIndicator.vala',
                src / 'Services/ThemeWatcher.vala',
                src / 'Services/WMDBus.vala',
                src / 'Services/WaylandRegistry.vala',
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
        ],
        env: ['GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir()],
        depends: test_schemas,
        timeout: 120,
        is_parallel: false
    )

    # A connection marked as a Flatpak's, which takes the protocol Flatpak marks it with
    wayland_protocols_dep = dependency('wayland-protocols', required: false)
    if wayland_protocols_dep.found()
        security_context_xml = wayland_protocols_dep.get_variable(pkgconfig: 'pkgdatadir') \
            / 'staging/security-context/security-context-v1.xml'
        security_context_sources = [
            custom_target('security-context-v1-client-protocol.h',
                command: [prog_scanner, 'client-header', '@INPUT@', '@OUTPUT@'],
                input: security_context_xml,
                output: 'security-context-v1-client-protocol.h',
                build_by_default: false
            ),
            custom_target('security-context-v1-protocol.c',
                command: [prog_scanner, output_type, '@INPUT@', '@OUTPUT@'],
                input: security_context_xml,
                output: 'security-context-v1-protocol.c',
                build_by_default: false
            )
        ]

        test('sandbox', bash,
            args: [
                files('gala/wayland-test.sh'),
                executable('test-sandbox',
                    'SandboxTest.vala',
                    src / 'Services/WaylandRegistry.vala',
                    files('security-context-v1.vapi'),
                    security_context_sources,
                    dependencies: [gio_unix_dep, wl_client_dep, posix_dep],
                    include_directories: include_directories('.'),
                    build_by_default: false
                )
            ],
            timeout: 120,
            is_parallel: false
        )
    endif
endif

test('window-watcher',
    executable('test-window-watcher',
        'WindowWatcherTest.vala',
        meson.project_source_root() / 'wingpanel-interface/WindowWatcher.vala',
        dependencies: [glib_dep, dependency('gobject-2.0')],
        build_by_default: false
    )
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

if dbus_daemon.found()
    test('async',
        executable('test-async',
            'AsyncTest.vala',
            'Stall.vala',
            src / 'Services/Afterimage.vala',
            src / 'Services/BackgroundManager.vala',
            src / 'Services/DisplayConfig.vala',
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
        depends: test_schemas,
        env: [
            'GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir(),
            'GSETTINGS_BACKEND=memory'
        ]
    )
endif

# Runs a small headless compositor of its own on a private bus; skips where mutter cannot start one
if dbus_daemon.found()
    test('color-information',
        executable('test-color-information',
            'ColorInformationTest.vala',
            meson.project_source_root() / 'wingpanel-interface/ColorInformation.vala',
            dependencies: [glib_dep, gio_dep, mutter_dep, m_dep],
            vala_args: vala_flags,
            c_args: c_flags,
            build_rpath: mutter_typelib_dir,
            build_by_default: false
        ),
        protocol: 'tap',
        timeout: 120,
        is_parallel: false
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
    src / 'Services/WaylandRegistry.vala',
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
