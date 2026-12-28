/*
 * Copyright (c) 2011-2015 Wingpanel Developers (http://launchpad.net/wingpanel)
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public
 * License along with this program; if not, write to the
 * Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301 USA.
 */

/*
 *   The method for calculating the background information and the classes that are
 *   related to it are copied from Gala.DBus.
 */

namespace WingpanelInterface.Utils {
    public async ColorInformation get_background_color_information (Gala.WindowManager wm, int panel_height) throws DBusError {
        var primary = Main.display.get_primary_monitor ();
        var geometry = Main.display.get_monitor_geometry (primary);

        var bg_manager = (Gala.BackgroundManagerInterface) wm.background_group.get_child_at_index (primary);

        if (bg_manager == null) {
            throw new DBusError.INVALID_ARGS ("Couldn't get BackgroundManagerInterface on monitor %i".printf (primary));
        }

        return yield get_actor_color_information (bg_manager.newest_background_actor, geometry.width, panel_height);
    }
}
