wingpanel_files = files(
    'PanelWindow.vala',
    'Application.vala',
    'Services/BackgroundManager.vala',
    'Services/DisplayConfig.vala',
    'Services/IndicatorManager.vala',
    'Services/PopoverManager.vala',
    'Services/ThemeWatcher.vala',
    'Services/Afterimage.vala',
    'Services/WMDBus.vala',
    'Services/WaylandRegistry.vala',
    'Services/RemoteIndicator.vala',
    'Services/RemoteIndicatorAccess.vala',
    'Services/RemoteIndicatorService.vala',
    'Widgets/IndicatorEntry.vala',
    'Widgets/IndicatorBar.vala',
    'Widgets/Panel.vala',
    'Child/ChildApplication.vala',
    'Child/ChildPanel.vala',
    'Child/ChildWindow.vala'
)

# gtk4-layer-shell has to be linked before libwayland-client, or it can't hook into it
wingpanel_deps = [
    gtk_layer_shell_dep,
    libwingpanel_dep,
    granite_dep,
    gdk_wl_dep,
    posix_dep,
    wl_client_dep,
    oculus_desktop_shell_dep
]

executable(meson.project_name(),
    css_gresource,
    wingpanel_files,
    dependencies: wingpanel_deps,
    install: true
)
