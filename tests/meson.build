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
    command: [find_program('glib-compile-schemas'), '--targetdir=@OUTDIR@', meson.project_source_root() / 'schemas'],
    build_by_default: false
)

test('panel',
    executable('test-panel',
        'PanelTest.vala',
        src / 'Services/Afterimage.vala',
        src / 'Services/BackgroundManager.vala',
        src / 'Services/IndicatorManager.vala',
        src / 'Services/PopoverManager.vala',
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
