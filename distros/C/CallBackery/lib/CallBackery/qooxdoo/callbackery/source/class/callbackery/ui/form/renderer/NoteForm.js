/* ************************************************************************
   Copyright: 2013 OETIKER+PARTNER AG
   License:   GPLv3 or later
   Authors:   Tobi Oetiker <tobi@oetiker.ch>
   Utf8Check: äöü
************************************************************************ */

/**
 * A special renderer for AutoForms which includes notes below the section header
 * widget and next to the individual form widgets.
 */
qx.Class.define("callbackery.ui.form.renderer.NoteForm", {
    extend: qx.ui.form.renderer.Single,
    /**
     * create a page for the View Tab with the given title
     *
     * @param vizWidget {Widget} visualization widget to embed
     */
    construct: function (form) {
        this._gotNote = false;
        this._mobileMode;
        this._reflowQueue = [];
        this._spaced = [];
        // before the base constructor, which already adds the items
        const hook = callbackery.util.ThemeHook;
        this._themedLabel = hook.hasAppearance('cb-noteform-label');
        this._themedNote = hook.hasAppearance('cb-noteform-note');
        this.base(arguments, form);
        // with appearance cb-noteform the theme sets the gap between the
        // fields (fieldGap)
        hook.apply(this, 'cb-noteform');
        var fl = this._getLayout();
        // have plenty of space for input, not for the labels
        fl.setColumnFlex(0, 0);
        fl.setColumnAlign(0, "left", "top");
        fl.setColumnFlex(1, 4);
        fl.setColumnMinWidth(1, 130);
        fl.setColumnFlex(2, this._gotNote ? 1 : 0);
        fl.setColumnMaxWidth(2, 250);
        fl.setSpacingY(0);
        this.addListener('resize', (e) => {
            this._updateForm(e.getData().width);
        });
    },
    events: {
        'reflowForm': 'qx.event.type.Event'
    },
    properties: {
        /**
         * The gap between two fields in px. Half of it goes above a field
         * (above its label when the label is above the field), half below.
         * A field without a label text is half the gap away from the field
         * above it: it belongs to that field. Null keeps the 2 px margin
         * around each field.
         */
        fieldGap: {
            check: 'Integer',
            nullable: true,
            init: null,
            themeable: true,
            apply: '_spaceItems'
        }
    },
    members: {
        _gotNote: null,
        _reflowQueue: null,
        _spaced: null,
        _themedLabel: false,
        _themedNote: false,
        _updateForm(width) {
            let update = true;
            if (width < 400) {
                if (this._mobileMode === true) {
                    update = false;
                }
                else {
                    this._mobileMode = true;
                }
            } else {
                if (this._mobileMode === false) {
                    update = false;
                }
                else {
                    this._mobileMode = false;
                }
            }
            if (update) {
                this._reflowQueue.forEach((element) => {
                    element();
                });
                this._spaceItems();
            }
        },
        /**
         * A label with appearance cb-noteform-label has no colon, also
         * when the locale or the required flag changes.
         *
         * @param name {String} label text
         * @param item {qx.ui.form.IForm} the field of the label
         * @return {String} the text of the label
         */
        _createLabelText(name, item) {
            if (!this._themedLabel) {
                return this.base(arguments, name, item);
            }
            return name + (item.getRequired() ? this.getRequiredSuffix() : '');
        },
        /**
         * Set the margins of the fields and their labels for the gap of
         * {@link #fieldGap} and the current layout of the form.
         */
        _spaceItems() {
            const gap = this.getFieldGap();
            const narrow = this._mobileMode === true;
            this._spaced.forEach(({ item, label }) => {
                if (item.isDisposed()) {
                    return;
                }
                if (gap === null) {
                    item.set({ marginTop: 2, marginBottom: 2 });
                    return;
                }
                const half = Math.round(gap / 2);
                if (narrow) {
                    item.set({ marginTop: 0, marginBottom: half });
                }
                else {
                    item.set({ marginTop: label ? half : 0, marginBottom: half });
                }
                if (label && !label.isDisposed()) {
                    label.set({ marginTop: half, marginBottom: 0 });
                }
            });
        },
        addItems(items, names, title, itemOptions, headerOptions) {
            // add the header
            let rfq = this._reflowQueue;
            if (title != null) {
                let widget = null;
                if (headerOptions && headerOptions.widget) {
                    widget = headerOptions.widget.set({ value: title });
                    // with appearance cb-noteform-header the theme spaces
                    // the title; the first one of a form has the state
                    // 'first'
                    if (widget.getAppearance() === 'cb-noteform-header') {
                        if (this._row == 0) {
                            widget.addState('first');
                        }
                    }
                    else {
                        widget.setPaddingTop(this._row == 0 ? 0 : 10);
                    }
                }
                else {
                    widget = this._createHeader(title);
                }
                let row = this._row;
                rfq.push(() => {
                    if (this._mobileMode) {
                        this._add(
                            widget, {
                            row: row,
                            column: 1,
                            colSpan: 2
                        });
                    }
                    else {
                        this._add(
                            widget, {
                            row: row,
                            column: 0,
                            colSpan: 3
                        });
                    }
                });
                this._row++;
                if (headerOptions
                    && headerOptions.note) {
                    let note = new qx.ui.basic.Label(
                        headerOptions.note).set({
                            rich: true,
                            alignX: 'left'
                        });
                    // with appearance cb-noteform-note the theme pads the
                    // note; a section note has the state 'header'
                    if (this._themedNote) {
                        note.setAppearance('cb-noteform-note');
                        note.addState('header');
                    }
                    else {
                        note.set({
                            paddingBottom: 12,
                            paddingRight: 10
                        });
                    }
                    let row = this._row;
                    rfq.push(() => {
                        if (this._mobileMode) {
                            this._add(
                                note, {
                                row: row,
                                column: 1,
                                colSpan: 2
                            }
                            );
                        }
                        else {
                            this._add(
                                note, {
                                row: row,
                                column: 0,
                                colSpan: 3
                            }
                            );
                        }
                    });
                    this._row++;
                    if (headerOptions.widget) {
                        this._connectVisibility(
                            headerOptions.widget, note);
                    }
                }
            }

            // add the items
            var msg = callbackery.ui.MsgBox.getInstance();
            var that = this;
            for (let i = 0; i < items.length; i++) {
                (function () { // context
                    let label = that._createLabel(names[i], items[i]);
                    let item = items[i];
                    item.set({
                        marginTop: 2,
                        marginBottom: 2
                    });
                    let labelName = names[i];

                    // rerender form to update required flag
                    item.addListener("changeRequired", (e) => {
                        that._onChangeLocale(e);
                    }, that);

                    // with appearance cb-noteform-label a label without
                    // text takes no room
                    if (label && that._themedLabel
                        && label.getValue().replace(/\s*:\s*$/, '') === '') {
                        label = null;
                    }
                    that._spaced.push({ item: item, label: label });

                    // allow form items without label
                    if (label) {
                        // with appearance cb-noteform-label the theme
                        // styles the label and it has no colon; above its
                        // field (narrow form) it has the state 'mobile',
                        // and it has the appearance of its field as a
                        // state (textfield, textarea, checkbox, ...), so
                        // the theme can line it up with the field
                        if (that._themedLabel) {
                            label.setAppearance('cb-noteform-label');
                            label.addState(item.getAppearance());
                        }
                        label.setBuddy(item);
                        let row = that._row;
                        rfq.push(() => {
                            let newLabel = label.getValue().replace(/\s*:\s*$/, '');
                            if (that._mobileMode) {
                                if (that._themedLabel) {
                                    label.setValue(newLabel);
                                    label.addState('mobile');
                                }
                                else {
                                    label.set({
                                        value: newLabel,
                                        marginTop: 2,
                                        marginBottom: 0,
                                        paddingBottom: 0,
                                        font: 'small',
                                    });
                                }
                                that._add(label, {
                                    row: row,
                                    column: 1,
                                });
                            }
                            else {
                                if (that._themedLabel) {
                                    label.setValue(newLabel);
                                    label.removeState('mobile');
                                }
                                else {
                                    label.set({
                                        value: newLabel + ':',
                                        marginTop: 2,
                                        marginBottom: 2,
                                        font: 'default',
                                    });
                                }
                                that._add(label, {
                                    row: row + 1,
                                    column: 0,
                                });
                            }
                        });
                    }
                    that._add(item, { row: that._row + 1, column: 1 });

                    if (itemOptions != null && itemOptions[i] != null) {
                        if (itemOptions[i].note) {
                            that._gotNote = true;
                            var note = new qx.ui.basic.Label(
                                itemOptions[i].note).set({
                                    rich: true
                                });
                            callbackery.util.ThemeHook.apply(note, 'cb-noteform-note', {
                                paddingLeft: 20,
                                paddingRight: 20
                            });
                            that._add(note, {
                                row: that._row + 1,
                                column: 2
                            });
                            that._connectVisibility(item, note);
                        }
                    }
                    if (itemOptions[i].copyOnTap
                        && item.getReadOnly()) {
                        var copyFailMsg = itemOptions[i].copyFailMsg
                            ? that.xtr(itemOptions[i].copyFailMsg)
                            : that.tr("Select %1 and press [ctrl]+[c]", labelName);
                        var copySuccessMsg = itemOptions[i].copySuccessMsg
                            ? that.xtr(itemOptions[i].copySuccessMsg)
                            : that.tr("%1 copied", labelName);

                        item.addListener('tap', function (e) {
                            try {
                                navigator.clipboard.writeText(item.getValue())
                                    .then(function (ret) {
                                        msg.info(that.tr("Success"), copySuccessMsg);
                                    })
                                    .catch(function (err) {
                                        msg.info(that.tr("Copy failed"), copyFailMsg);
                                    })
                            } catch (err) {
                                msg.info(that.tr("Copy failed"), copyFailMsg);
                            }
                        });
                    }
                    that._row += 2;
                    if (label) {
                        that._connectVisibility(item, label);
                    }

                    // store the names for translation
                    if (label && qx.core.Environment.get("qx.dynlocale")) {
                        that._names.push({
                            name: names[i], label: label, item: items[i]
                        });
                    }
                })();
            } // end context
            let bounds = this.getBounds();
            if (bounds) {
                this._updateForm(bounds.width);
            }
        }
    }
});
