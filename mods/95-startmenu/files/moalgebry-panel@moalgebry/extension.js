// The power control belongs inside the Start menu, not on the panel.
//
// GNOME draws a shutdown symbol on the panel as part of the system status when the
// machine has no battery: js/ui/status/system.js falls back to
// 'system-shutdown-symbolic' when there is no power toggle to show. There is no
// setting for it, and Dash to Panel has no element for it either, so this hides the
// icon inside that indicator. Hiding the icon rather than the indicator is what
// makes it stay hidden: the indicator sets its own visibility from whether any of
// its icons are visible.
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

export default class MoalgebryPanelExtension extends Extension {
    enable() {
        this._hide();
        // The quick settings indicators are built asynchronously at startup, so the
        // box is watched as well as read once.
        this._box = Main.panel.statusArea.quickSettings?._indicators ?? null;
        this._box?.connectObject('child-added', () => this._hide(), this);
    }

    disable() {
        this._box?.disconnectObject(this);
        this._box = null;
    }

    _hide() {
        const box = Main.panel.statusArea.quickSettings?._indicators;
        if (!box)
            return;
        for (const indicator of box.get_children()) {
            if (!indicator.has_style_class_name?.('power-status'))
                continue;
            indicator.visible = false;
            for (const icon of indicator.get_children())
                icon.visible = false;
        }
    }
}
