(function () {
  'use strict';

  // Launch SSL request
  var tryssl;
  tryssl = function tryssl() {
    var e;
    console.debug('Call URL -> ', window.datas.sslHost);
    e = jQuery.Event("sslAttempt");
    $(document).trigger(e);
    if (!e.isDefaultPrevented()) {
      $.ajax(window.datas.sslHost, {
        dataType: 'json',
        xhrFields: {
          withCredentials: true
        },
        // If request succeed, posting form to get redirection
        // or menu
        success: function success(data) {
          console.debug('Success -> ', data);
          e = jQuery.Event("sslSuccess");
          $(document).trigger(e, [data]);
          if (!e.isDefaultPrevented()) {
            // If we contain a ajax_auth_token, add it to form
            if (data.ajax_auth_token) {
              $('#lform').find('input[name="ajax_auth_token"]').attr("value", data.ajax_auth_token);
            }
            return $('#lform').submit();
          }
        },
        // Case else, will display PE_BADCREDENTIALS or fallback to next auth
        // backend
        error: function error(result) {
          console.error('Error during AJAX SSL authentication', result);
          e = jQuery.Event("sslFailure");
          $(document).trigger(e, [result]);
          if (!e.isDefaultPrevented()) {
            // If the AJAX query didn't fire at all, it's probably
            // a bad certificate
            if (result.status === 0) {
              // We couldn't send the request.
              // if client verification is optional, this means
              // the certificate was rejected (or some network error)
              $('#lform').submit();
            }
            // For compatibility with earlier configs, handle PE9 by posting form
            if (result.responseJSON && 'error' in result.responseJSON && result.responseJSON.error === "9") {
              $('#lform').submit();
            }
            // If the server sent a html error description, display it
            if (result.responseJSON && 'html' in result.responseJSON) {
              $('#errormsg').html(result.responseJSON.html);
              return $(window).trigger('load');
            }
          }
        }
      });
    }
    return false;
  };
  $(document).ready(function () {
    return $('.sslclick').on('click', tryssl);
  });

})();
