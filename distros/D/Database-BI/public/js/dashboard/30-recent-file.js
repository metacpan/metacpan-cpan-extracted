(function () {
  try {
    var u      = new URL(location.href);
    var fromSaved = u.searchParams.get('from') === 'saved';
    // Remove the from= marker from the address bar so the URL stays clean.
    if (fromSaved) {
      u.searchParams.delete('from');
      history.replaceState(null, '', u.toString());
    }
    // Files opened from the "recently saved" list are not also tracked as
    // "recently opened" -- they already have their own section on the home page.
    if (!fromSaved) {
      var el       = document.getElementById('bi-open-meta');
      // For drag-and-drop uploads the server stores the file under a random
      // .uploads/<tempdir>/ path.  Prefer the original local path stashed by
      // the drop handler in sessionStorage (from text/uri-list).  Fall back to
      // the upload path when the browser does not supply a file:// URI -- an
      // imperfect but functional link is better than a missing entry.
      var filePath = el.dataset.path;
      var fileHref = '/open?path=' + encodeURIComponent(filePath);
      if (/[/\\]\.uploads[/\\]/.test(filePath)) {
        // Drag-and-drop uploads land under a random .uploads/ temp path.
        // Only add to recently opened when the drop handler stashed the
        // original file:// URI in sessionStorage (from text/uri-list).
        // If that stash is absent (Firefox, email attachment, etc.) there
        // is no stable path to record, so skip the entry entirely rather
        // than adding a useless .uploads/ link.
        var origPath = null;
        try {
          origPath = sessionStorage.getItem('bi:pending-original-path');
          sessionStorage.removeItem('bi:pending-original-path');
        } catch (ex) {}
        if (!origPath) { return; }
        filePath = origPath;
        fileHref = '/open?path=' + encodeURIComponent(origPath);
      }
      var entry = {
        name:       el.dataset.name,
        href:       fileHref,
        path:       filePath,
        lastOpened: new Date().toISOString(),
      };
      var recent = JSON.parse(localStorage.getItem('bi:recent') || '[]');
      recent = recent.filter(function (r) { return r.href !== fileHref; });
      recent.unshift(entry);
      if (recent.length > 5) recent.length = 5;
      localStorage.setItem('bi:recent', JSON.stringify(recent));
    }
  } catch (e) {}
}());
