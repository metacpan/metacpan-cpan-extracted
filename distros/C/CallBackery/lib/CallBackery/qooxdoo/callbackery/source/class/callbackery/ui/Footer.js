/* ************************************************************************
   Copyright: 2011 OETIKER+PARTNER AG
   License:   GPLv3 or later
   Authors:   Tobi Oetiker <tobi@oetiker.ch>
   Utf8Check: äöü
************************************************************************ */
/**
 * Build the desktop. This is a singleton. So that the desktop
 * object and with it the treeView and the searchView are universaly accessible
 */
qx.Class.define("callbackery.ui.Footer", {
    extend : qx.ui.container.Composite,
    type : 'singleton',

    construct : function() {
        this.base(arguments,new qx.ui.layout.HBox().set({
            alignX: 'right'
        }));
        const hook = callbackery.util.ThemeHook;
        // with appearance cb-footer the theme styles the footer and the
        // text inherits font and colour from there; without it the text
        // gets the colour cb-footer-text, or #444 if the theme has none
        const themed = hook.apply(this, 'cb-footer');
        const textColor = hook.color('cb-footer-text', '#444');
        const linkColor = themed || textColor !== '#444' ? 'inherit' : '#444';
        var cfg = callbackery.data.Config.getInstance().getBaseConfig();
        var who = '', support;
        if ( cfg.company_support ){
            support = this.tr('Support') + ': '
                    + '<a href="mailto:' + cfg.company_support + '" style="color: ' + linkColor + ';">' + cfg.company_support + '</a>';
        }
        if ( cfg.company_name ){
            var company;
            if (cfg.company_url){
                company = '<a href="' + cfg.company_url + '" style="color: ' + linkColor + ';" target="_blank">' + cfg.company_name + '</a>';
            }
            else {
                company = cfg.company_name;
            }
            who += this.tr(', %1', company);
        }
        if (support) {
            who += ' ' + support;
        }
        const text = new qx.ui.basic.Atom(this.tr('Version %1, %2%3','#VERSION#','#DATE#',who)).set({
            rich : true
        });
        if (!themed) {
            text.set({
                textColor : textColor,
                paddingRight  : 5,
                paddingBottom : 3,
                font: 'small'
            });
        }
        this.add(text);
    }
});
