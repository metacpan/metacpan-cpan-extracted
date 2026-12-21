/* ************************************************************************

   After Qooxdoo DateField widget
   Copyright:
     2015 Oetiker+Partner AG

   License:
     LGPL: http://www.gnu.org/licenses/lgpl.html
     EPL: http://www.eclipse.org/org/documents/epl-v10.php
     See the LICENSE file in the project's top-level directory for details.

   Authors:
     * Martin Wittemann (martinwittemann)
     * Fritz Zaucker

************************************************************************ */

// FIX ME: should be derived from Qooxdoo DateField.

/**
 * A *date field* is like a combo box with the date as popup. As button to
 * open the calendar a calendar icon is shown at the right to the datefield.
 *
 * In addition a time textfield.
 *
 * To be conform with all form widgets, the {@link qx.ui.form.IForm} interface
 * is implemented.
 *
 * The following example creates a date field and sets the current
 * date as selected.
 *
 * <pre class='javascript'>
 * var dateTimeField = new callbackery.ui.form.DateTime();
 * this.getRoot().add(dateTimeField, {top: 20, left: 20});
 * dateField.setValue(new Date());
 * </pre>
 *
 * @childControl list {qx.ui.control.DateChooser} date chooser component
 * @childControl popup {qx.ui.popup.Popup} popup which shows the list control
 * @childControl datefield {qx.ui.form.TextField} text field for manual date entry
 * @childControl timefield {qx.ui.form.TextField} text field for manual date entry
 * @childControl button {qx.ui.form.Button} button that opens the list control
 */
qx.Class.define("callbackery.ui.form.DateTime",
{
  extend : qx.ui.core.Widget,
  include : [
    qx.ui.core.MRemoteChildrenHandling,
    qx.ui.form.MForm
  ],
  implement : [
    qx.ui.form.IForm,
    qx.ui.form.IDateForm
  ],


  /*
  *****************************************************************************
     CONSTRUCTOR
  *****************************************************************************
  */

  construct : function()
  {
    this.base(arguments);

    // set the layout
    var layout = new qx.ui.layout.HBox();
    this._setLayout(layout);
    layout.setAlignY("middle");
    this.setMaxWidth(220);
    // datefield and button
    var dateField = this._createChildControl("datefield");
    this._createChildControl("button");

    // timefield
    var timeField = this._createChildControl("timefield");

    // register listeners
    this.addListener("tap", this._onTap, this);
    this.addListener("blur", this._onBlur, this);

    // forward the focusin and focusout events to the textfield. The textfield
    // is not focusable so the events need to be forwarded manually.
    this.addListener("focusin", function(e) {
//      dateField.fireNonBubblingEvent("focusin", qx.event.type.Focus);
//      dateField.setTextSelection(0,0);
    }, this);

    this.addListener("focusout", function(e) {
      dateField.fireNonBubblingEvent("focusout", qx.event.type.Focus);
    }, this);

    // initializes the DateField with the default format
    this._setDefaultDateFormat();

    // adds a locale change listener
    this._addLocaleChangeListener();
  },




  /*
  *****************************************************************************
     EVENTS
  *****************************************************************************
  */

  events :
  {
    /** Whenever the value is changed this event is fired
     *
     *  Event data: The new text value of the field.
     */
    "changeValue" : "qx.event.type.Data"
  },




  /*
  *****************************************************************************
     PROPERTIES
  *****************************************************************************
  */

  properties :
  {

    /** The formatter, which converts the selected date to a string. **/
    dateFormat :
    {
      check : "qx.util.format.DateFormat",
      apply : "_applyDateFormat"
    },

    /**
     * String value which will be shown as a hint if the field is all of:
     * unset, unfocused and enabled. Set to null to not show a placeholder
     * text.
     */
    placeholder :
    {
      check : "String",
      nullable : true,
      apply : "_applyPlaceholder"
    },

    // overridden
    appearance :
    {
      refine : true,
      init : "datefield"
    },

    // overridden
    focusable :
    {
      refine : true,
      init : true
    },

    // overridden
    width :
    {
      refine : true,
      init : 120
    }
  },




  /*
  *****************************************************************************
     MEMBERS
  *****************************************************************************
  */

  statics :
  {
    __dateFormat : null,
    __formatter : null,

    /**
     * Get the shared default date formatter
     *
     * @return {qx.util.format.DateFormat} The shared date formatter
     */
    getDefaultDateFormatter : function()
    {
      var format = qx.locale.Date.getDateFormat("medium").toString();

      if (format == this.__dateFormat) {
        return this.__formatter;
      }

      if (this.__formatter) {
        this.__formatter.dispose();
      }

      this.__formatter = new qx.util.format.DateFormat(format, qx.locale.Manager.getInstance().getLocale());
      this.__dateFormat = format;

      return this.__formatter;
    }
  },




  /*
  *****************************************************************************
     MEMBERS
  *****************************************************************************
  */

  members :
  {
    __localeListenerId : null,


    /**
     * @lint ignoreReferenceField(_forwardStates)
     */
    _forwardStates : {
      focused : true,
      invalid : true
    },


    /*
    ---------------------------------------------------------------------------
      PROTECTED METHODS
    ---------------------------------------------------------------------------
    */
    /**
     * Sets the default date format which is returned by
     * {@link #getDefaultDateFormatter}. You can overrride this method to
     * define your own default format.
     */
    _setDefaultDateFormat : function() {
      this.setDateFormat(qx.ui.form.DateField.getDefaultDateFormatter());
    },


    /**
     * Checks for "qx.dynlocale" and adds a listener to the locale changes.
     * On every change, {@link #_setDefaultDateFormat} is called to reinitialize
     * the format. You can easily override that method to prevent that behavior.
     */
    _addLocaleChangeListener : function() {
      // listen for locale changes
      if (qx.core.Environment.get("qx.dynlocale"))
      {
        this.__localeListenerId =
          qx.locale.Manager.getInstance().addListener("changeLocale", function() {
            this._setDefaultDateFormat();
          }, this);
      }
    },


    /*
    ---------------------------------------------------------------------------
      PUBLIC METHODS
    ---------------------------------------------------------------------------
    */


    /**
    * This method sets the date, which will be formatted according to
    * #dateFormat to the date field. It will also select the date in the
    * calendar popup.
    *
    * @param value {Date|null} The date to set; null empties the field.
     */
    setValue : function(value)
    {
      if (value == null) {
          // no date: a value of a field shown before must not stay on screen
          this.resetValue();
          return;
      }
      // set the date to the textfield
      this.getChildControl("datefield").setValue(this.getDateFormat().format(value));

      var h = String(value.getHours()).padStart(2, '0');
      var m = String(value.getMinutes()).padStart(2, '0');
      this.getChildControl("timefield").setValue(h+':'+m);

      // set the date in the datechooser
      var dateChooser = this.getChildControl("list");
      dateChooser.setValue(value);
    },


    /**
     * Returns the current set date, parsed from the input-field
     * corresponding to the {@link #dateFormat}.
     * Without a date in the input-field, <code>null</code> is returned, also
     * when a time is filled in.
     *
     * @return {Date|null} The currently set date.
     */
    getValue : function()
    {
      var date = this.__parseDate();
      if (date == null) {
          return null;
      }
      var time = this.__parseTime(this.getChildControl("timefield").getValue());
      if (time != null) {
          date.setTime(date.getTime() + (time[0]*3600 + time[1]*60)*1000);
      }
      return date;
    },


    /**
     * True when the date text holds something that is not a date in
     * #dateFormat.
     *
     * @return {Boolean} whether the date text cannot be read
     */
    hasInvalidDate : function()
    {
      return !this.isEmpty() && this.__parseDate() == null;
    },


    /**
     * The date of the date text at 00:00, or null when it is empty or not
     * a date in #dateFormat.
     *
     * @return {Date|null} the date
     */
    __parseDate : function()
    {
      if (this.isEmpty()) {
          return null;
      }
      try {
          var date = this.getDateFormat().parse(this.getChildControl("datefield").getValue());
          return isNaN(date.getTime()) ? null : date;
      }
      catch (ex) {
          return null;
      }
    },


    /**
     * Hours and minutes of a time text, kept within 00:00 and 23:59, or
     * null for an empty text.
     *
     * @param text {String|null} the time text, such as "8:5" or "08:05"
     * @return {Array|null} [hours, minutes]
     */
    __parseTime : function(text)
    {
      if (text == null || text === '') {
          return null;
      }
      var ta = text.split(':');
      var h = parseInt(ta[0], 10) || 0;
      var m = parseInt(ta[1], 10) || 0;
      if (m > 59) {
          m = 59;
      }
      if (h > 23) {
          h = 23;
          m = 59;
      }
      return [h, m];
    },


    /**
     * Resets the DateField. The textfield will be empty and the datechooser
     * will also have no selection.
     */
    resetValue: function()
    {
      // clear the date and time textfields
      var dateField = this.getChildControl("datefield");
      dateField.setValue("");
      var timeField = this.getChildControl("timefield");
      timeField.setValue("");

      // set the date in the datechooser
      var dateChooser = this.getChildControl("list");
      dateChooser.setValue(null);
    },


    /*
    ---------------------------------------------------------------------------
      LIST STUFF
    ---------------------------------------------------------------------------
    */

    /**
     * Shows the date chooser popup.
     */
    open : function()
    {
      var popup = this.getChildControl("popup");

      popup.placeToWidget(this, true);
      popup.show();
    },


    /**
     * Hides the date chooser popup.
     */
    close : function() {
      this.getChildControl("popup").hide();
    },


    /**
     * Toggles the date chooser popup visibility.
     */
    toggle : function()
    {
      var isListOpen = this.getChildControl("popup").isVisible();
      if (isListOpen) {
        this.close();
      } else {
        this.open();
      }
    },


    /*
    ---------------------------------------------------------------------------
      PROPERTY APPLY METHODS
    ---------------------------------------------------------------------------
    */

    // property apply routine
    _applyDateFormat : function(value, old)
    {
      // if old is undefined or null do nothing
      if (!old) {
        return;
      }

      // get the date with the old date format
      try
      {
        var datefield = this.getChildControl("datefield");
        var dateStr = datefield.getValue();
        var currentDate = old.parse(dateStr);
        datefield.setValue(value.format(currentDate));
      }
      catch (ex) {
        // do nothing if the former date could not be parsed
      }
    },


    // property apply routine
    _applyPlaceholder : function(value, old) {
        var p = value.split("@");
//        this.getChildControl("datefield").setPlaceholder(qx.locale.Manager.tr(p[0]));
        this.getChildControl("datefield").setPlaceholder(this.xtr(p[0]));
        if (p[1] != null) {
            this.getChildControl("timefield").setPlaceholder(p[1]);
        }
    },


    /*
    ---------------------------------------------------------------------------
      WIDGET API
    ---------------------------------------------------------------------------
    */

    // overridden
    _createChildControlImpl : function(id, hash)
    {
      var control;

      switch(id)
      {
        case "datefield":
          control = new qx.ui.form.TextField();
          control.setFocusable(false);
          control.addState("inner");
          control.setMaxWidth(100);
          control.setDecorator(null);
          control.addListener("changeValue", this._onDateFieldChangeValue, this);
          control.addListener("blur", this.close, this);
          this._add(control, {flex:1});
          break;

        case "timefield":
          control = new qx.ui.form.TextField();
          control.setFocusable(false);
          control.setDecorator(null);
          control.setMaxWidth(80);
          control.setMaxLength(5);
          control.setFilter(/[\d:]/);
          control.addState("inner");
          control.addListener("changeValue", this._onTimeFieldChangeValue, this);
          control.addListener("blur", this.close, this);
          this._add(new qx.ui.core.Spacer(25));
          this._add(control, {flex:1});

          break;

        case "button":
          control = new qx.ui.form.Button();
          control.setFocusable(false);
          control.setKeepActive(true);
          control.addState("inner");
          control.addListener("execute", this.toggle, this);
          this._add(control);
          break;

        case "list":
          control = new qx.ui.control.DateChooser();
          control.setFocusable(false);
          control.setKeepFocus(true);
          control.addListener("execute", this._onChangeDate, this);
          break;

        case "popup":
          control = new qx.ui.popup.Popup(new qx.ui.layout.VBox);
          control.setAutoHide(false);
          control.add(this.getChildControl("list"));
          control.addListener("pointerup", this._onChangeDate, this);
          control.addListener("changeVisibility", this._onPopupChangeVisibility, this);
          break;
      }

      return control || this.base(arguments, id);
    },




   /*
   ---------------------------------------------------------------------------
     EVENT LISTENERS
   ---------------------------------------------------------------------------
   */

   /**
    * Handler method which handles the tap on the calender popup.
    *
    * @param e {qx.event.type.Pointer} The pointer event.
    */
    _onChangeDate : function(e)
    {
        var dateField = this.getChildControl("datefield");

        var selectedDate = this.getChildControl("list").getValue();
        var timefield = this.getChildControl("timefield");
        var time        = timefield.getValue();
        var defaultTime = timefield.getPlaceholder();
        dateField.setValue(this.getDateFormat().format(selectedDate));
        if (time == null && defaultTime != null) {
            timefield.setValue(defaultTime);
        }
        this.close();
    },


    /**
     * Toggles the popup's visibility.
     *
     * @param e {qx.event.type.Pointer} Pointer tap event
     */
    _onTap : function(e) {
      this.close();
    },


    /**
     * Handler for the blur event of the current widget.
     *
     * @param e {qx.event.type.Focus} The blur event.
     */
    _onBlur : function(e) {
      this.close();
    },


    /**
     * Handler method which handles the key press. It forwards all key event
     * to the opened date chooser except the escape key event. Escape closes
     * the popup.
     * If the list is cloned, all key events will not be processed further.
     *
     * @param e {qx.event.type.KeySequence} Keypress event
     */
    _onKeyPress : function(e)
    {
      // get the key identifier
      var iden = e.getKeyIdentifier();
      if (iden == "Down" && e.isAltPressed())
      {
        this.toggle();
        e.stopPropagation();
        return;
      }

      // if the popup is closed, ignore all
      var popup = this.getChildControl("popup");
      if (popup.getVisibility() == "hidden") {
        return;
      }

      // hide the list always on escape
      if (iden == "Escape")
      {
        this.close();
        e.stopPropagation();
        return;
      }

      // Stop navigation keys when popup is open
      if (iden === "Left" || iden === "Right" || iden === "Down" || iden === "Up") {
        e.preventDefault();
      }

      // forward the rest of the events to the date chooser
      this.getChildControl("list").handleKeyPress(e);
    },


    /**
     * Redirects changeVisibility event from the list to this widget.
     *
     * @param e {qx.event.type.Data} Property change event
     */
    _onPopupChangeVisibility : function(e)
    {
      e.getData() == "visible" ? this.addState("popupOpen") : this.removeState("popupOpen");

      // Synchronize the chooser with the current value on every
      // opening of the popup. This is needed when the value has been
      // modified and not saved yet (e.g. no blur)
      var popup = this.getChildControl("popup");
      var chooser = this.getChildControl("list");
      if (popup.isVisible())
      {
          var date = this.getValue();
          if (date != null) {
              chooser.setValue(date);
          }
      }
    },


    /**
     * Reacts on value changes of the text field and syncs the
     * value to the combobox.
     *
     * @param e {qx.event.type.Data} Change event
     */
    _onDateFieldChangeValue : function(e)
    {
      // Apply to popup
      var date = e.getData();
      if (date != null && date != '')
      {

        var timefield = this.getChildControl("timefield");
        var time        = timefield.getValue();
        var defaultTime = timefield.getPlaceholder();
        var dateValue = this.__parseDate();
        if (dateValue == null) {
            // keep what was typed, so it can be corrected
            this.set({
                invalidMessage: qx.locale.Manager.tr('Invalid date'),
                valid: false
            });
            this.fireDataEvent("changeValue", null);
            return;
        }
        this.setValid(true);
        this.setValue(dateValue);
        var list = this.getChildControl("list");
        list.setValue(dateValue);
        if (time != null) {
            timefield.setValue(time);
        }
        else if (defaultTime != null) {
            timefield.setValue(defaultTime);
        }

      }

      // Fire event
      this.fireDataEvent("changeValue", this.getValue());
    },


    /**
     * Reacts on value changes of the text field.
     *
     * @param e {qx.event.type.Data} Change event
     */
    _onTimeFieldChangeValue : function(e)
    {
      var text = e.getData();
      var time = this.__parseTime(text);
      if (time != null) {
          var tidy = String(time[0]).padStart(2, '0') + ':' + String(time[1]).padStart(2, '0');
          if (tidy !== text) {
              // the change of the text calls this handler again
              this.getChildControl("timefield").setValue(tidy);
              return;
          }
      }
      // Fire event
      this.fireDataEvent("changeValue", this.getValue());
    },


    /**
     * Checks if the textfield of the DateField is empty.
     *
     * @return {Boolean} True, if the textfield of the DateField is empty.
     */
    isEmpty: function()
    {
      var value = this.getChildControl("datefield").getValue();
      return value == null || value == "";
    }
  },


  destruct : function() {
    // listen for locale changes
    if (qx.core.Environment.get("qx.dynlocale"))
    {
      if (this.__localeListenerId) {
        qx.locale.Manager.getInstance().removeListenerById(this.__localeListenerId);
      }
    }
  }
});
