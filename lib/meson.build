indicators_dir = join_paths(get_option('prefix'), get_option('libdir'), 'orbylispanel')

config_vapi = meson.get_compiler('vala').find_library('config', dirs: meson.current_source_dir())

config_data = configuration_data()
config_data.set_quoted('INDICATORS_DIR', indicators_dir)

config_header = configure_file(
    configuration: config_data,
    output: 'config.h'
)

libwingpanel_deps = [
    glib_dep,
    gio_dep,
    gio_unix_dep,
    gmodule_dep,
    gee_dep,
    gtk_dep,
    granite_dep
]

libwingpanel_lib = library(
    'orbylispanel',
    'Indicator.vala',
    'KeybindingHelper.vala',
    'PopoverMenuItem.vala',
    'ServerType.vala',
    config_header,
    dependencies: [libwingpanel_deps, config_vapi],
    vala_header: 'orbylispanel.h',
    soversion: '27.0',
    version: '27.0',
    install: true,
    install_dir: [true, join_paths(get_option('includedir'), 'orbylispanel'), true]
)

pkg.generate(
    libwingpanel_lib,
    filebase: 'orbylispanel',
    name: 'Orbylis Panel',
    description: 'Wingpanel Indicators API',
    version: meson.project_version(),
    subdirs: 'orbylispanel',
    variables: ['indicatorsdir=${libdir}/orbylispanel'],
    requires: libwingpanel_deps
)

install_data(
    'orbylispanel.deps',
    install_dir: join_paths(get_option('datadir'), 'vala', 'vapi')
)

# For the tests, which bring their own config.h
libwingpanel_lib_dep = declare_dependency(
    link_with: libwingpanel_lib,
    dependencies: libwingpanel_deps,
    include_directories: include_directories('.')
)

libwingpanel_dir = include_directories('.')
libwingpanel_dep = declare_dependency(
    link_with: libwingpanel_lib,
    dependencies: [libwingpanel_deps, config_vapi],
    include_directories: libwingpanel_dir
)
