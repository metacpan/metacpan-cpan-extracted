// ---------------------------------------------------------------------------
// Stats button -- navigate directly to /stats with current l= and f= params
// ---------------------------------------------------------------------------
(function () {
  var btn  = document.getElementById('btn-stats');
  var form = document.getElementById('stats-form');
  if (!btn || !form) return;

  btn.addEventListener('click', function () {
    var backInp = document.getElementById('stats-form-back');
    if (backInp) backInp.value = window.location.href;
    form.submit();
  });
}());

// ---------------------------------------------------------------------------
// Insights button -- navigate to /insights with current l= and f= params
// ---------------------------------------------------------------------------
(function () {
  var btn  = document.getElementById('btn-insights');
  var form = document.getElementById('insights-form');
  if (!btn || !form) return;

  btn.addEventListener('click', function () {
    var backInp = document.getElementById('insights-form-back');
    if (backInp) backInp.value = window.location.href;
    form.submit();
  });
}());
