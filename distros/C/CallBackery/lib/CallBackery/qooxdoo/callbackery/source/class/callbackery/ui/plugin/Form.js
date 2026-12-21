/* ************************************************************************
   Copyright: 2013 OETIKER+PARTNER AG
   License:   GPLv3 or later
   Authors:   Tobi Oetiker <tobi@oetiker.ch>
   Utf8Check: äöü
************************************************************************ */

/**
 * Form Visualization widget.
 */
qx.Class.define("callbackery.ui.plugin.Form", {
    extend : qx.ui.container.Composite,
    /**
     * create a page for the View Tab with the given title
     *
     * @param cfg {Object} plugin configuration map
     * @param getParentFormData {Function} method to get data of parent form
     */
    construct : function(cfg,getParentFormData) {
        this.base(arguments);
        var that = this;
        this._urlFormElements = [];
        if (cfg.form != null) {
            cfg.form.forEach(function(s){
                if (s.triggerFormReset) {
                    that._hasTrigger = true;
                }
                if (s.urlFormKey) {
                    that._urlFormElements.push({
                        urlKey  : s.urlFormKey,
                        formKey : s.key,
                    });
                }
            });
        }
        this._cfg = cfg;
        this._loading = 0;
        this._getParentFormData = getParentFormData;
        this._populate();
        this._addValidation();

        qx.core.Id.getInstance().register(this, cfg.name);
        this.setQxObjectId(cfg.name);

        this.addListener('appear',function () {
            this._loadData(true);
        }, this);

        // a map of pending reconfigure requests. The keys are the
        // names of the fields for which we postponed reconfiguration.
        // With that we avoid multi-reconfiguration per field.
        this._reconfPending = new Map();
        if (this._action != null) {
            this._actionResponseHandler = this._action.addListener('actionResponse',function(e){
                var data = e.getData();
                switch(data.action){
                case 'reload':
                case 'dataSaved':
                    this._loadData();
                    this._reconfForm();
                    break;
                case 'reloadStatus':
                    this._loadDataReadOnly();
                    break;
                case 'uriData':
                    var el = qx.dom.Element.create('a', {
                        href: 'data:'+data.type+';base64,'
                            + qx.util.Base64.encode(data.data,true),
                        download: data.name
                    });
                    this.fireDataEvent('actionResponse',{action: 'dataSaved'});
                    // make sure we only run this once events have run
                    // their course
                    //window.setTimeout(function(){
                    qx.bom.Event.fire(el,'tap');
                    qx.dom.Element.remove(el);
                    //},0);
                    break;
                }
                this.fireDataEvent('actionResponse', e.getData());
            },this);
        }
    },
    events: {
        actionResponse: 'qx.event.type.Data'
    },
    members: {
        _form: null,
        _urlFormElements: null,
        _action: null,
        _cfg: null,
        _loading: null,
        _actionResponseHandler : null,
        _getParentFormData: null,
        _hasTrigger: null,
        _reConfFormInProgress: null,
        _reconfPending: null,
        _reconfSelectBoxRunning : 0,

        _populate: function(){
            var cfg = this._cfg;
            // with appearance cb-form-buttons the theme places the button
            // row (padding, buttonSpacing); without it, a 30px gap
            const themedButtons = callbackery.util.ThemeHook.hasAppearance('cb-form-buttons');
            this.setLayout(new qx.ui.layout.VBox(themedButtons ? 0 : 30));
            var form = this._form = new callbackery.ui.form.Auto(
                cfg.form,null,callbackery.ui.form.renderer.NoteForm,this
            );
            if (cfg['options'] && cfg.options['warnAboutUnsavedData']){
                form.addListener('changeData',function(e){
                    if (this._loading == 0){ // only notify when update comes from human interaction
                        this.fireDataEvent('actionResponse',{action: 'dataModified'});
                    }
                },this);
            }
            this.add(new qx.ui.container.Scroll(form),{flex: 1});
            var that = this;
            var action = this._action = new callbackery.ui.plugin.Action(
                cfg,qx.ui.form.Button,
                new qx.ui.layout.Flow(5,5,'right'),
                function (){
                    if (that._form.validate()){
                        return that._form.getData();
                    }
                    else {
                        return false;
                    }
                },
                this
            );
            if (themedButtons) {
                action.setAppearance('cb-form-buttons');
            }
            this.add(action);
        },

        /**
         * Apply a field's actionSet to the action buttons.
         *
         * The label and its friends arrive from the backend as trm() objects
         * and have to go through xtr() before qooxdoo sees them -- exactly
         * what Table.js does for a row actionSet. Applying them raw rendered
         * the untranslated msgid, which is why a form button that changes its
         * own label had to be avoided until now.
         *
         * @param buttonMap {Map} the action buttons by key
         * @param actionSet {Map} properties to apply, by button key
         */
        _applyActionSet: function(buttonMap, actionSet){
            for (var key in actionSet) {
                if (!buttonMap[key]) {
                    console.warn('No buttonMap for key=', key);
                    continue;
                }
                var as = actionSet[key];
                ['label','menuLabel','toolTipText'].forEach(function(prop){
                    if (as[prop]) {
                        as[prop] = this.xtr(as[prop]);
                    }
                }, this);
                buttonMap[key].set(as);
            }
        },

        _addValidation: function(){
            var cfg = this._cfg;
            var form = this._form;
            var that = this;
            var buttonMap = this._action.getButtonMap();
            // the fields the server checks: a change of one field may settle
            // the complaint about another, such as a date range
            const checked = cfg.form.filter(s => s.key && s.validator);
            cfg.form.forEach(function(s){
                if (s.actionSet) {
                    that._applyActionSet(buttonMap, s.actionSet);
                }

                if (!s.key){
                    return;
                }
                var control = form.getControl(s.key);
                var callback = function(e){
                    if (this._reconfSelectBoxRunning > 0) return;
                    var data = e.getData();
                    // handle events from selectboxes
                    if (control.getSelection && qx.lang.Type.isArray(data)){
                        if (data.length > 0 && data[0]['getModel']){
                            data = data[0].getModel();
                        }
                        else {
                            data = null;
                        }
                    }
                    if (!that._checkField(s, data)) {
                        return;
                    }
                    for (const other of checked) {
                        if (other.key !== s.key && !form.getControl(other.key).getValid()) {
                            that._checkField(other, form.getData()[other.key]);
                        }
                    }
                    if (s.triggerFormReset) {
                        if (this._loading) {
                            this._reconfPending.set(s.key, 1);
                        }
                        else {
                            this._reconfForm(s.key);
                        }
                    }
                };
                if (control.getSelection){
                    control.getSelection().addListener("change", callback, this);                }
                else {
                    control.addListener('changeValue',callback,this);
                }
            },this);
        },
        /**
         * Check the value of one field: required fields must not be empty,
         * a field with a validator asks the server. Returns false when a
         * required field is empty.
         */
        _checkField: function(s, data){
            const control = this._form.getControl(s.key);
            // the field has marked itself; the server only sees null
            if (control.hasInvalidDate && control.hasInvalidDate()) {
                return false;
            }
            if (control.getRequired()){
                if (data === null || data === '' ){
                    control.setValid(false);
                    return false;
                }
                control.setValid(true);
            }
            if (s.validator){
                callbackery.data.Server.getInstance().callAsyncSmart(message => {
                    if (message){
                        control.set({
                            valid: false,
                            invalidMessage: this.xtr(message)
                        });
                    }
                    else {
                        control.setValid(true);
                    }
                }, 'validatePluginData', this._cfg.name, s.key, this._form.getData());
            }
            return true;
        },
        _reconfForm: function(triggerField){
            if (this._reConfFormInProgress) {
                this._reconfPending.set(triggerField, 1);
                return;
            }
            if (!this._form) {
                return;
            }

            var that = this;
            var rpc = callbackery.data.Server.getInstance();
            that._reConfFormInProgress=true;
            rpc.callAsyncSmart(function(pluginConfig) {
                if (pluginConfig){
                    that._reConfFormHandler(pluginConfig.form);
                }
                that._reConfFormInProgress = false;
                that._executeReconfPending();
            }, 'getPluginConfig', that._cfg.name,{
                triggerField: triggerField,
                currentFormData: that._form.getData()
            });
        },

        // execute first pending reconfiguration request, if any
        // and delete it from the map
        _executeReconfPending: function(){
            if (this._reconfPending.size > 0) {
                let pending = this._reconfPending.keys().next().value;
                this._reconfPending.delete(pending);
                this._reconfForm(pending);
            }
        },

        _reConfFormHandler: function(formCfg){
            if (! formCfg)    return;
            if (! this._form) return;
            var buttonMap = this._action.getButtonMap();
            formCfg.forEach(function(s){
                if (s.actionSet) {
                    this._applyActionSet(buttonMap, s.actionSet);
                }
                if (!s.key){
                    return;
                }
                if (s.widget == 'selectBox'){
                    if (s.reloadOnFormReset !== false) {
                        this._reconfSelectBoxRunning++;
                        this._form.setSelectBoxData(s.key,s.cfg.structure);
                        this._reconfSelectBoxRunning--;
                    }
                }
                if (s.widget == 'comboBox'){
                    if (s.reloadOnFormReset !== false) {
                        this._reconfSelectBoxRunning++;
                        this._form.setComboBoxData(s.key, s.cfg.structure);
                        this._reconfSelectBoxRunning--;
                    }
                }
                if (s.set) {
                    if ('value' in s.set){
                        delete s.set.value; // do NOT change the value of anything.
                    }
                    if ('modelSelection' in s.set){
                        delete s.set.modelSelection; // do NOT change the modelSelection of anything.
                    }
                    ['placeholder','tooltip','toolTipText','label'].forEach(function(key){
                         if (key in s.set){
                            s.set[key] = this.xtr(s.set[key]);
                        }
                    }, this);
                    var ctrl = this._form.getControl(s.key);
                    ctrl.set(s.set);
                }
            },this);
            this._loadDataReadOnly();
        },
        _loadDataReadOnly: function(){
            // this.setEnabled(false);
            if (!this._form) return;

            var that = this;
            var rpc = callbackery.data.Server.getInstance();
            if (this._loading > 0){
                return;
            }
            this._loading++;
            var parentFormData = {};
            if (this._getParentFormData){
                parentFormData = this._getParentFormData();
            }
            rpc.callAsync(function(data,exc){
                if (!exc){
                    if (that._form) {
                        var statusData = {};
                        that._cfg.form.forEach(function(item){
                            if (item.key in data && data[item.key] !== null) {
                                if (item.reloadOnFormReset === true) {
                                    statusData[item.key] = data[item.key];
                                }
                                else if (item.reloadOnFormReset !== false){
                                    if (item.set && item.set.readOnly){
                                        statusData[item.key] = data[item.key];
                                    }
                                }
                            }
                        });
                        that._form.setData(statusData,true);
                    }
                }
                that._loading--;
                // a trigger field changed by the user while we were loading
                // parks its reconfiguration in _reconfPending; without this
                // drain the request would never be sent since
                // _executeReconfPending only runs after a completed reconf.
                if (that._loading === 0) {
                    that._executeReconfPending();
                }
            },'getPluginData',this._cfg.name,'allFields',parentFormData,{ currentFormData: this._form.getData()});
        },
        _getUrlData: function () {
            let data    = {};
            let gotData = false;
            let config  = callbackery.data.Config.getInstance();
            this._urlFormElements.forEach(urlFormElement => {
                let urlValue = config.getUrlConfigValue(urlFormElement.urlKey);
                if (urlValue) {
                    data[urlFormElement.formKey] = urlValue;
                    // only do it once for the time being
                    config.removeUrlConfigEntry(urlFormElement.urlKey);
                    gotData = true;
                }
            });
            return data;
        },
        _loadData: function(mergeUrlData){
            if (!this._form) return;

            var that = this;
            var rpc = callbackery.data.Server.getInstance();
            this._loading++;
            var parentFormData = {};
            if (this._getParentFormData){
                parentFormData = this._getParentFormData();
            }
            var busy = callbackery.ui.Busy.getInstance();
            busy.manifest(this.tr('Loading Form Data'));
            rpc.callAsync(function(data,exc){
                if (!exc){
                    if (mergeUrlData) {
                        let urlData = that._getUrlData();
                        if (!data) {
                            data = urlData;
                        }
                        else {
                            Object.assign(data, urlData);
                        }
                    }
                    if (that._form) {
                        // A triggerFormReset field the user changed while this
                        // initial load was in flight is parked in _reconfPending.
                        // Don't let the backend snapshot clobber the user's value:
                        // the drain below (#244) re-fires the parked reconfiguration,
                        // but it runs against currentFormData, so a clobbered value
                        // leaves the fields it should reveal hidden.
                        if (data) {
                            for (let key of that._reconfPending.keys()) {
                                delete data[key];
                            }
                        }
                        that._form.setData(data,true);
                        if (that._hasTrigger) {
                            that._reconfForm();
                        }
                    }
                }
                else {
                    if (exc.code != 2){ /* 2 is for aborted calls, this happens when the popup is closed */
                        callbackery.ui.MsgBox.getInstance().exc(exc);
                    }
                }
                busy.vanish();
                that._loading--;
                // see _loadDataReadOnly: release reconfigurations parked
                // while the form was loading (covers the error path too;
                // on success _reconfForm above picks them up itself).
                if (that._loading === 0) {
                    that._executeReconfPending();
                }
            },'getPluginData',this._cfg.name,'allFields',parentFormData,{ currentFormData: this._form.getData()});
        }
    },
    destruct : function() {
        // cleanup; setting _form=null will abort _reconfFormHandler()
        this._form.destroy();
        this._form = null;
        if (this._actionResponseHandler) {
            this.removeListenerById(this._actionResponseHandler);
        }
    }
});
