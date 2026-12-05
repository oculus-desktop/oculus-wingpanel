# Wingpanel
The extensible top panel for Oculus Desktop. Wingpanel is an empty container that accepts indicators as extensions, including the applications menu. Individual indicators are hosted in their own `oculus-panel-*` repositories under [oculus-desktop](https://github.com/oculus-desktop).

Based on upstream work by elementary, Inc. ([elementary/wingpanel](https://github.com/elementary/wingpanel)).

## Building and Installation

You'll need the following dependencies:

* libgala-dev >= 8.3.0
* libgee-0.8-dev
* libglib2.0-dev
* libgranite-7-dev >= 7.6.0
* libgtk-4-dev >= 4.22
* meson
* libmutter-10-dev >= 10
* valac

Run `meson` to configure the build environment and then `ninja` to build

    meson build --prefix=/usr
    cd build
    ninja

To install, use `ninja install` then execute with `com.oculusdesktop.wingpanel`

    sudo ninja install
    com.oculusdesktop.wingpanel
