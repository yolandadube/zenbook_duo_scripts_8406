// OLED screens dim by switching their light on and off very fast. This keeps
// the light at or above a floor and darkens the picture for the rest, so the
// brightness keys, slider, automatic brightness and idle dimming work as usual.
import Clutter from 'gi://Clutter';
import Cogl from 'gi://Cogl';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';
import {Extension, InjectionManager} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const XML = `<node><interface name="local.zenbook.Eyes">
  <method name="SetFloor"><arg type="i" direction="in" name="percent"/></method>
  <method name="Status"><arg type="s" direction="out" name="json"/></method>
</interface></node>`;
const DEFAULT_FLOOR = 80;       // percent of the screen's full light
const GAMMA = 2.2;
const DARKEST = 0.1;            // never darken the picture further than this

const configFile = () => GLib.build_filenamev(
    [GLib.get_user_config_dir(), 'zenbook-duo', 'eye-comfort']);

function readFloor() {
    try {
        const [, bytes] = GLib.file_get_contents(configFile());
        const n = parseInt(new TextDecoder().decode(bytes));
        return n >= 0 && n <= 100 ? n : DEFAULT_FLOOR;
    } catch {
        return DEFAULT_FLOOR;
    }
}

export default class ZenbookDuoEyes extends Extension {
    enable() {
        this._floor = readFloor() / 100;
        this._shades = new Map();       // monitor number -> black layer
        this._inject = new InjectionManager();
        this._patched = false;
        this._manager = Main.brightnessManager;
        this._manager.connectObject('changed', () => this._refresh(), this);

        // Screenshots are painted while this call runs: leave the shade out.
        const ext = this;
        this._inject.overrideMethod(Shell.Screenshot.prototype,
            'screenshot_stage_to_content', original => function (...args) {
                const shown = [...ext._shades.values()].filter(s => s.visible);
                shown.forEach(s => s.hide());
                try {
                    return original.apply(this, args);
                } finally {
                    shown.forEach(s => s.show());
                }
            });

        this._dbus = Gio.DBusExportedObject.wrapJSObject(XML, this);
        this._dbus.export(Gio.DBus.session, '/local/zenbook/Eyes');
        this._refresh();
    }

    disable() {
        this._dbus?.unexport();
        this._dbus = null;
        this._manager.disconnectObject(this);
        this._inject.clear();
        this._dropShades();
        this._manager._sync({showOSD: false});      // back to normal dimming
        this._manager = null;
        this._inject = null;
    }

    _refresh() {
        const [scale] = this._manager.scales;
        if (!scale)
            return;                     // lid closed: wait for 'changed'
        if (!this._patched) {
            this._patched = true;
            const ext = this;
            this._inject.overrideMethod(Object.getPrototypeOf(scale),
                'setBacklight', original => function (brightness) {
                    original.call(this, ext._apply(this, brightness));
                });
        }
        this._dropShades();
        this._manager._sync({showOSD: false});
    }

    // Returns the light level to use and shades the picture for the rest.
    _apply(scale, wanted) {
        const number = scale.monitor.get_number();
        const light = Math.max(wanted, this._floor);
        const real = v => 0.01 + 0.99 * v;          // the panel's lowest step is 1%
        const picture = Math.max(DARKEST,
            Math.pow(real(wanted) / real(light), 1 / GAMMA));
        this._shade(number, 1 - picture);
        return light;
    }

    _shade(number, amount) {
        const opacity = Math.round(amount * 255);
        let shade = this._shades.get(number);
        if (!shade) {
            if (opacity === 0)
                return;
            shade = new Clutter.Actor({
                name: 'zenbook-eye-comfort',
                reactive: false,
                background_color: new Cogl.Color({red: 0, green: 0, blue: 0, alpha: 255}),
            });
            if (this._shades.size === 0)    // full-screen video must not skip the shade
                global.compositor.disable_unredirect();
            this._shades.set(number, shade);
            global.stage.add_child(shade);
        }
        const r = global.display.get_monitor_geometry(number);
        shade.set_position(r.x, r.y);
        shade.set_size(r.width, r.height);
        shade.opacity = opacity;
        shade.visible = opacity > 0;
    }

    _dropShades() {
        if (this._shades.size > 0)
            global.compositor.enable_unredirect();
        this._shades.forEach(s => s.destroy());
        this._shades.clear();
    }

    SetFloor(percent) {
        this._floor = Math.clamp(percent, 0, 100) / 100;
        this._refresh();
    }

    Status() {
        return JSON.stringify({
            floor: Math.round(this._floor * 100),
            screens: this._manager.scales.map(s => ({
                screen: s.monitor.get_monitors()[0].get_connector(),
                brightness: Math.round(s.value * 100),
                light: Math.round(100 * s._getRelativeBrightness(s._getBacklights()[0])),
                shade: this._shades.get(s.monitor.get_number())?.opacity ?? 0,
            })),
        });
    }
}
