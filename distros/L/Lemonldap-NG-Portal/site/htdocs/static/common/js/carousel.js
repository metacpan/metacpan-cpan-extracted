(function () {
  'use strict';

  function _arrayLikeToArray(r, a) {
    (null == a || a > r.length) && (a = r.length);
    for (var e = 0, n = Array(a); e < a; e++) n[e] = r[e];
    return n;
  }
  function _arrayWithoutHoles(a) {
    if (Array.isArray(a)) return _arrayLikeToArray(a);
  }
  function _iterableToArray(r) {
    var e = "undefined" != typeof Symbol && r[Symbol.iterator] || r["@@iterator"];
    if (Array.isArray(r) && (null == e || e === ("undefined" != typeof Symbol && [][Symbol.iterator]) || e === []["@@iterator"])) return r;
    if (null != e) {
      for (var t, o = [], a = e.call(r); !(t = a.next()).done;) o.push(t.value);
      return o;
    }
  }
  function _nonIterableSpread() {
    throw new TypeError("Invalid attempt to spread non-iterable instance.\nIn order to be iterable, non-array objects must have a [Symbol.iterator]() method.");
  }
  function _toConsumableArray(a) {
    return _arrayWithoutHoles(a) || _iterableToArray(a) || _unsupportedIterableToArray(a) || _nonIterableSpread();
  }
  function _unsupportedIterableToArray(t, e) {
    if (t) {
      if ("string" == typeof t) return _arrayLikeToArray(t, e);
      var o = {}.toString.call(t).slice(8, -1);
      return "Object" === o && t.constructor && (o = t.constructor.name), "Map" === o || "Set" === o ? Array.from(t) : "Arguments" === o || /^(?:Ui|I)nt(?:8|16|32)(?:Clamped)?Array$/.test(o) ? _arrayLikeToArray(t, e) : void 0;
    }
  }

  $(window).on("load", function () {
    // Adapt some class to fit Bootstrap theme
    $("div.carousel").addClass("slide");
    var today = new Date().toISOString().split("T")[0];
    var publicNotifications = window.datas["publicNotifications"] ? window.datas["publicNotifications"] : {};
    var public_errors = publicNotifications["public_errors"].filter(function (notif) {
      return notif.date <= today;
    }).sort(function (a, b) {
      return a.date < b.date;
    });
    var public_warns = publicNotifications["public_warns"].filter(function (notif) {
      return notif.date <= today;
    }).sort(function (a, b) {
      return a.date < b.date;
    });
    var public_infos = publicNotifications["public_infos"].filter(function (notif) {
      return notif.date <= today;
    }).sort(function (a, b) {
      return a.date < b.date;
    });
    var ordonned_notifications = [].concat(_toConsumableArray(public_errors), _toConsumableArray(public_warns), _toConsumableArray(public_infos));
    var carouselInner = $("<div class='carousel-inner rounded'></div>");
    var carouselIndicators = $("<ol class=\"carousel-indicators\"></ol>");
    ordonned_notifications.forEach(function (element, index) {
      var bslevel = "";
      var level = element.uid.split("-").pop();
      switch (level) {
        case "info":
          bslevel = "info";
          break;
        case "warn":
          bslevel = "warning";
          break;
        case "error":
          bslevel = "danger";
          break;
        default:
          bslevel = "primary";
      }
      var notificationElement = $("<div class='carousel-item notif-container alert alert-".concat(bslevel, "'></div>"));
      var notificationIndicator = $("<li data-target=\"#carousel\" data-slide-to=\"".concat(index, "\"></li>"));
      if (index === 0) {
        notificationElement.addClass("active");
        notificationIndicator.addClass("active");
      }
      var notificationTitle = $("<h4 class='text-center'></h4>");
      notificationTitle.append(element === null || element === void 0 ? void 0 : element.title);
      notificationElement.append(notificationTitle);
      var notificationSubtitle = $("<i class='d-flex justify-content-center align-items-center'></i>");
      notificationSubtitle.append(element === null || element === void 0 ? void 0 : element.subtitle);
      notificationElement.append(notificationSubtitle);
      var notificationContent = $("<p class='d-flex justify-content-center align-items-center'></p>");
      notificationContent.text(element === null || element === void 0 ? void 0 : element.text);
      notificationElement.append(notificationContent);
      carouselInner.append(notificationElement);
      carouselIndicators.append(notificationIndicator);
    });
    // Append the carousel inner to the carousel container
    var carousel = $("div.carousel");
    var previousButton = $("<a class=\"carousel-control-prev\" href=\"#carousel\" role=\"button\" data-slide=\"prev\">\n        <span class=\"carousel-control-prev-icon\" aria-hidden=\"true\"></span>\n        <span class=\"sr-only\">Previous</span>\n      </a>");
    var nextButton = $("<a class=\"carousel-control-next\" href=\"#carousel\" role=\"button\" data-slide=\"next\">\n    <span class=\"carousel-control-next-icon\" aria-hidden=\"true\"></span>\n    <span class=\"sr-only\">Next</span>\n  </a>");
    if (carousel.hasClass("initialized")) {
      return;
    }
    console.debug('Append carousel');
    carousel.addClass("initialized");
    carousel.append(carouselIndicators, carouselInner, previousButton, nextButton);
  });

})();
