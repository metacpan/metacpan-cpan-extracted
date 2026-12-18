/* ************************************************************************
   Copyright: 2026 OETIKER+PARTNER AG
   License:   GPLv3 or later
   Authors:   Tobi Oetiker <tobi@oetiker.ch>
   Utf8Check: äöü
************************************************************************ */

/**
 * Theme hooks: a CallBackery widget asks the current theme whether it
 * provides an appearance or a colour with a `cb-` name. When it does, the
 * widget uses it and leaves the look to the theme. When it does not, the
 * widget sets the values it has always set, so applications on themes that
 * know nothing of these names look exactly as before.
 *
 * The hooks are looked up when the widget is built. A theme switch between
 * two themes that define the same hooks (light and dark mode, say) restyles
 * the widgets as usual.
 */
qx.Class.define("callbackery.util.ThemeHook", {
    type: 'static',
    statics: {
        /**
         * Does the current appearance theme define this appearance id?
         *
         * Checked against the theme itself rather than with styleFrom(),
         * which logs "Missing appearance" for every miss.
         *
         * @param id {String} appearance id
         * @return {Boolean}
         */
        hasAppearance: function(id) {
            const theme = qx.theme.manager.Appearance.getInstance().getTheme();
            return !!(theme && theme.appearances
                && theme.appearances[id] !== undefined);
        },

        /**
         * Does the current colour theme define this colour name?
         *
         * @param name {String} colour name
         * @return {Boolean}
         */
        hasColor: function(name) {
            return qx.theme.manager.Color.getInstance().isDynamic(name);
        },

        /**
         * The colour name when the theme defines it, the fallback otherwise.
         *
         * @param name {String} colour name
         * @param fallback {String} colour to use without a theme colour
         * @return {String}
         */
        color: function(name, fallback) {
            return callbackery.util.ThemeHook.hasColor(name) ? name : fallback;
        },

        /**
         * Whether the colour the theme defines for this name is translucent,
         * see {@link #isTranslucent}.
         *
         * @param name {String} colour name
         * @return {Boolean}
         */
        colorHasAlpha: function(name) {
            return callbackery.util.ThemeHook.isTranslucent(
                qx.theme.manager.Color.getInstance().resolve(name));
        },

        /**
         * Whether a CSS colour string is translucent: transparent,
         * #rgba / #rrggbbaa, or rgb()/rgba()/hsl()/hsla() (comma or
         * space/slash syntax) with an alpha below 1 or 100%. Note that a
         * qooxdoo colour theme only accepts named colours, hex forms and
         * comma-separated rgb()/rgba().
         *
         * @param css {String} CSS colour
         * @return {Boolean}
         */
        isTranslucent: function(css) {
            const c = String(css).trim().toLowerCase();
            if (c === 'transparent') {
                return true;
            }
            let m = c.match(/^#([0-9a-f]{4}|[0-9a-f]{8})$/);
            if (m) {
                const a = m[1].length === 4 ? m[1].slice(3) : m[1].slice(6);
                return !/^f+$/.test(a);
            }
            m = c.match(/^(?:rgba?|hsla?)\((.*)\)$/);
            if (m) {
                const parts = m[1].split(/[\s,\/]+/).filter(function(p) {
                    return p !== '';
                });
                if (parts.length === 4) {
                    const alpha = parts[3];
                    const value = /%$/.test(alpha)
                        ? parseFloat(alpha) / 100 : parseFloat(alpha);
                    return value < 1;
                }
            }
            return false;
        },

        /**
         * Give the widget the appearance id when the theme defines it,
         * otherwise set the fallback properties on it.
         *
         * @param widget {qx.ui.core.Widget} the widget to style
         * @param id {String} appearance id
         * @param fallback {Map?} properties to set without the appearance
         * @return {Boolean} true if the theme appearance is used
         */
        apply: function(widget, id, fallback) {
            if (callbackery.util.ThemeHook.hasAppearance(id)) {
                widget.setAppearance(id);
                return true;
            }
            if (fallback) {
                widget.set(fallback);
            }
            return false;
        }
    }
});
