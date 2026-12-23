(function () {
  'use strict';

  function _defineProperty(r, t, o) {
    return (t = _toPropertyKey(t)) in r ? Object.defineProperty(r, t, {
      value: o,
      enumerable: !0,
      configurable: !0,
      writable: !0
    }) : r[t] = o, r;
  }
  function _toPrimitive(t, e) {
    if ("object" != typeof t || !t) return t;
    var r;
    if ("undefined" != typeof Symbol && void 0 !== (r = t[Symbol.toPrimitive])) {
      var i = r.call(t, e || "default");
      if ("object" != typeof i) return i;
      throw new TypeError("@@toPrimitive must return a primitive value.");
    }
    return ("string" === e ? String : Number)(t);
  }
  function _toPropertyKey(r) {
    var o = _toPrimitive(r, "string");
    return "symbol" == typeof o ? o : o + "";
  }

  /*
  LemonLDAP::NG 2F registration script
  */
  var delete2F, displayError, update2F, setMsg;
  setMsg = function setMsg(msg, level) {
    $('#msg').attr('trspan', msg);
    $('#msg').html(window.translate(msg));
    $('#color').removeClass('message-positive message-warning alert-success alert-warning alert-danger');
    $('#color').addClass("message-".concat(level));
    if (level === 'positive') {
      level = 'success';
    }
    $('#color').addClass("alert-".concat(level));
    return $('#color').attr("role", "status");
  };
  displayError = function displayError(j, status, err) {
    var refresh, res;
    console.error('Error', err);
    res = JSON.parse(j.responseText);
    if (res && res.error) {
      res = res.error.replace(/.* /, '');
      console.error('Returned error', res);
      if (res.match(/module/)) {
        return setMsg('notAuthorized', 'warning');
      } else if (res === 'csrfToken') {
        setMsg(res, 'danger');
        refresh = function refresh() {
          return window.location = window.location.href.split("?")[0];
        };
        return setTimeout(refresh, 2000);
      } else {
        return setMsg(res, 'warning');
      }
    }
  };

  // Delete function (launched by "delete" button)
  delete2F = function delete2F(device, epoch, prefix) {
    if (!prefix) {
      if (device === 'UBK') {
        prefix = 'yubikey';
      } else if (device === 'TOTP') {
        prefix = 'totp';
      } else if (device === 'WebAuthn') {
        prefix = 'webauthn';
      } else {
        // Falling back is not likely to be very successful...
        prefix = device.toLowerCase();
      }
    }
    return $.ajax(_defineProperty({
      type: "POST",
      url: "".concat(scriptname, "2fregisters/").concat(prefix, "/delete"),
      data: {
        epoch: epoch
      },
      headers: {
        "X-CSRF-Check": "1"
      },
      dataType: 'json',
      error: displayError,
      success: function success(resp) {
        var e, refresh;
        if (resp.error) {
          if (resp.error.match(/notAuthorized/)) {
            return setMsg('notAuthorized', 'warning');
          } else {
            return setMsg('unknownAction', 'warning');
          }
        } else if (resp.result) {
          $("#delete-".concat(epoch)).hide();
          e = jQuery.Event("mfaDeleted");
          $(document).trigger(e, [{
            "type": device,
            "epoch": epoch
          }]);
          if (!e.isDefaultPrevented()) {
            setMsg('yourKeyIsUnregistered', 'positive');
          }
          refresh = function refresh() {
            return window.location = window.location.href.split("?")[0];
          };
          return setTimeout(refresh, 2000);
        }
      }
    }, "error", displayError));
  };

  // Update function (launched by "save" button)
  update2F = function update2F(device, epoch, prefix, label, oldlabel) {
    if (label == oldlabel) {
      setMsg('yourKeyIsUnchanged', 'warning');
    } else {
      return $.ajax({
        type: "POST",
        url: "".concat(scriptname, "2fregisters/").concat(prefix, "/modify"),
        data: {
          epoch: epoch,
          label: label
        },
        headers: {
          "X-CSRF-Check": "1"
        },
        dataType: 'json',
        error: displayError,
        success: function success(data) {
          var e;
          if (data.error) {
            if (data.error.match(/bad(Code|Name)/)) {
              return setMsg(data.error, 'warning');
            } else {
              return setMsg(data.error, 'danger');
            }
          } else {
            $("span.update2f[device=".concat(device, "][epoch=").concat(epoch, "]")).attr('oldlabel', label);
            e = jQuery.Event("mfaUpdated");
            $(document).trigger(e, [{
              "type": device,
              "epoch": epoch,
              "label": label
            }]);
            if (!e.isDefaultPrevented()) {
              setMsg('yourKeyIsUpdated', 'positive');
            }
          }
        }
      });
    }
  };

  // Register "click" events
  $(document).ready(function () {
    $('body').on('click', '.remove2f', function () {
      return delete2F($(this).attr('device'), $(this).attr('epoch'), $(this).attr('prefix'));
    });
    $('body').on('click', '.update2f', function () {
      return update2F($(this).attr('device'), $(this).attr('epoch'), $(this).attr('prefix'), $("#input-".concat($(this).attr('epoch'))).val(), $(this).attr('oldlabel'));
    });
    $('#goback').attr('href', portal);
    return $(".data-epoch").each(function () {
      var myDate;
      myDate = new Date($(this).text() * 1000);
      return $(this).text(myDate.toLocaleString());
    });
  });

})();
