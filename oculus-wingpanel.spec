
Name:           oculus-wingpanel
Version:        27.0
Release:        %autorelease -b 25
Summary:        Panel at the top of the screen
License:        GPL-3.0-or-later AND GPL-2.0-or-later
URL:            https://github.com/oculus-desktop/oculus-wingpanel
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  xorg-x11-server-Xvfb
BuildRequires:  dbus-daemon
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  sassc
BuildRequires:  git
BuildRequires:  pkgconfig(gala)
BuildRequires:  pkgconfig(gee-0.8)
BuildRequires:  pkgconfig(gio-2.0)
BuildRequires:  pkgconfig(gio-unix-2.0)
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gmodule-2.0)
BuildRequires:  pkgconfig(granite-7)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(gtk4-wayland)
BuildRequires:  pkgconfig(gtk4-layer-shell-0)
BuildRequires:  pkgconfig(wayland-client)
BuildRequires:  pkgconfig(wayland-protocols)
BuildRequires:  pkgconfig(wayland-scanner)
BuildRequires:  pkgconfig(libmutter-51)
BuildRequires:  pkgconfig(mutter-mtk-51)
BuildRequires:  pkgconfig(mutter-cogl-51)
BuildRequires:  pkgconfig(mutter-clutter-51)
Requires:       oculus-gala >= 27.0-21
Requires:       %{name}-gala%{?_isa} = %{version}-%{release}

%description
The panel of Oculus Desktop and the library its indicators are built on.

It originated at elementary OS (https://github.com/elementary/wingpanel) and is
now maintained by Oculus Desktop.

%package gala
Summary:        Gala plugin of %{name}
Requires:       %{name}%{?_isa} = %{version}-%{release}

%description gala
The gala plugin that the panel asks about the desktop behind it.

%package devel
Summary:        Development files for %{name}
Requires:       %{name}%{?_isa} = %{version}-%{release}

%description devel
Headers, bindings and pkg-config file of %{name}.

%prep
%autosetup

%build
%meson -Dexample=false
%meson_build

%install
%meson_install
%find_lang com.oculusdesktop.wingpanel

%check
# as the repositories' CI runs them: a virtual X display, no accessibility bus, software rendering
export LANG=C.UTF-8 NO_AT_BRIDGE=1 GTK_A11Y=none GSK_RENDERER=cairo GSETTINGS_BACKEND=memory GDK_BACKEND=x11
export XDG_RUNTIME_DIR="$(mktemp -d)"
xvfb-run -a -s '-screen 0 1280x800x24' dbus-run-session -- meson test -C %{_vpath_builddir} --print-errorlogs --timeout-multiplier 3

%files -f com.oculusdesktop.wingpanel.lang
%license COPYING
%{_bindir}/com.oculusdesktop.wingpanel
%{_libdir}/libwingpanel-9.so.0
%{_datadir}/applications/com.oculusdesktop.wingpanel.desktop
%{_datadir}/glib-2.0/schemas/io.elementary.desktop.wingpanel.gschema.xml
%{_datadir}/icons/hicolor/scalable/apps/com.oculusdesktop.wingpanel.svg
%{_metainfodir}/com.oculusdesktop.wingpanel.metainfo.xml

%files gala
%{_libdir}/gala/plugins/libwingpanel-interface.so

%files devel
%{_includedir}/wingpanel-9/
%{_libdir}/libwingpanel-9.so
%{_libdir}/pkgconfig/wingpanel-9.pc
%{_datadir}/vala/vapi/wingpanel-9.deps
%{_datadir}/vala/vapi/wingpanel-9.vapi

%changelog
%autochangelog
