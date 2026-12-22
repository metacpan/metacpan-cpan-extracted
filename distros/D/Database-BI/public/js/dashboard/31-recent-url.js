(function () {
  try {
    var u      = new URL(location.href);
    var fromSaved = u.searchParams.get('from') === 'saved';
    if (fromSaved) {
      u.searchParams.delete('from');
      history.replaceState(null, '', u.toString());
    }
    if (!fromSaved) {
      var el    = document.getElementById('bi-open-meta');
      var href  = '/import?url=' + encodeURIComponent(el.dataset.url);
      var entry = {
        name:       el.dataset.name,
        href:       href,
        url:        el.dataset.url,
        lastOpened: new Date().toISOString(),
      };
      var recent = JSON.parse(localStorage.getItem('bi:recent') || '[]');
      recent = recent.filter(function (r) { return r.href !== href; });
      recent.unshift(entry);
      if (recent.length > 5) recent.length = 5;
      localStorage.setItem('bi:recent', JSON.stringify(recent));
    }
  } catch (e) {}
}());
