// Lets "zenbook-duo swap" exchange the windows of the two screens.
import Gio from 'gi://Gio';
import Meta from 'gi://Meta';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const XML = `<node><interface name="local.zenbook.Swap">
  <method name="Swap"><arg type="i" direction="out" name="moved"/></method>
</interface></node>`;

export default class ZenbookDuoSwap extends Extension {
    enable() {
        this._dbus = Gio.DBusExportedObject.wrapJSObject(XML, this);
        this._dbus.export(Gio.DBus.session, '/local/zenbook/Swap');
    }

    disable() {
        this._dbus?.unexport();
        this._dbus = null;
    }

    Swap() {
        if (global.display.get_n_monitors() !== 2)
            return 0;
        const windows = global.display.get_tab_list(Meta.TabList.NORMAL_ALL,
            global.workspace_manager.get_active_workspace())
            .filter(w => !w.minimized && !w.is_attached_dialog());
        for (const w of windows)
            w.move_to_monitor(1 - w.get_monitor());
        return windows.length;
    }
}
