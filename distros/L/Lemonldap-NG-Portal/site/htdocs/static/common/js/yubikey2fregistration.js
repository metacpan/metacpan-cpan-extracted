(function () {
  'use strict';

  /*
  LemonLDAP::NG Yubikey registration script
  */
  var displayError, register, setMsg;
  setMsg = function setMsg(msg, level) {
    $('#msg').attr('trspan', msg);
    $('#msg').html(window.translate(msg));
    $('#color').removeClass('message-positive message-warning message-danger alert-success alert-warning alert-danger');
    $('#color').addClass("message-".concat(level));
    if (level === 'positive') {
      level = 'success';
    }
    $('#color').addClass("alert-".concat(level));
    return $('#msg').attr('role', level === 'danger' ? 'alert' : 'status');
  };
  displayError = function displayError(j, status, err) {
    var res;
    console.error('Error', err);
    try {
      res = JSON.parse(j.responseText);
    } catch (e) {
      res = null;
    }
    if (res && res.error) {
      res = res.error.replace(/.* /, '');
      console.error('Returned error', res);
      return setMsg(res, 'warning');
    }
    return setMsg('PE24', 'danger');
  };
  register = function register(event) {
    var otp;
    if (event) {
      event.preventDefault();
    }
    otp = $('#otp').val();
    if (!otp) {
      setMsg('PE2', 'warning');
      return $('#otp').focus();
    } else {
      return $.ajax({
        type: 'POST',
        url: "".concat(scriptname, "2fregisters/yubikey/register"),
        dataType: 'json',
        data: {
          UBKName: $('#UBKName').val(),
          otp: otp
        },
        headers: {
          "X-CSRF-Check": "1"
        },
        error: displayError,
        success: function success(data) {
          var e;
          if (data.error) {
            $('#otp').val('').focus();
            return setMsg(data.error, 'warning');
          } else {
            e = jQuery.Event("mfaAdded");
            $(document).trigger(e, [{
              "type": "yubikey"
            }]);
            if (!e.isDefaultPrevented()) {
              return window.location.href = window.portal + "2fregisters?continue=1";
            }
          }
        }
      });
    }
  };

  // The Yubikey types the OTP then "Enter", which submits the form
  $(document).ready(function () {
    return $('#yubikey2fregister').on('submit', register);
  });

})();
