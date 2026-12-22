// ---------------------------------------------------------------------------
// Export panel -- save to a user-chosen directory on the server filesystem
// ---------------------------------------------------------------------------
(function () {
  var btnOpen    = document.getElementById('btn-export-open');
  var panel      = document.getElementById('export-panel');
  if (!btnOpen || !panel) return;

  var dirInp     = document.getElementById('export-dir-inp');
  var dirBrowser = document.getElementById('export-dir-browser');
  var dirUp      = document.getElementById('export-dir-up');
  var fnInp      = document.getElementById('export-filename-inp');
  var fmtBadge   = document.getElementById('export-format-badge');
  var btnCancel  = document.getElementById('btn-cancel-export');
  var btnSave    = document.getElementById('btn-do-export');
  var resultEl   = document.getElementById('export-result');

  var currentParent = null;
  var dirTimer;

  // Derive a safe default filename from the left-table spec.
  var leftSpec = panel.dataset.leftSpec || '';
  var baseName = leftSpec
    .replace(/^table:/, '')
    .replace(/^path:.*[\/\\]/, '')
    .replace(/\.[^.]+$/, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '_') || 'export';

  function getFormat(name) {
    if (/\.csv$/i.test(name))  return 'csv';
    if (/\.sql$/i.test(name))  return 'sqlite';
    if (/\.json$/i.test(name)) return 'json';
    return null;
  }

  function updateFormatBadge() {
    var fmt = getFormat(fnInp.value.trim());
    if (fmt === 'csv') {
      fmtBadge.textContent = 'CSV';
      fmtBadge.className   = 'export-format-badge csv';
    } else if (fmt === 'sqlite') {
      fmtBadge.textContent = 'SQLite';
      fmtBadge.className   = 'export-format-badge sqlite';
    } else if (fmt === 'json') {
      fmtBadge.textContent = 'JSON';
      fmtBadge.className   = 'export-format-badge csv';
    } else {
      fmtBadge.textContent = 'unknown -- add .csv, .sql or .json';
      fmtBadge.className   = 'export-format-badge unknown';
    }
    btnSave.disabled = !fmt;
  }

  function loadDir(path) {
    dirInp.value           = path;
    dirBrowser.innerHTML   = '<span class="export-dir-msg">Loading...</span>';
    dirUp.disabled         = true;

    fetch('/api/dirs?path=' + encodeURIComponent(path))
      .then(function (r) { return r.json(); })
      .then(function (data) {
        dirInp.value    = data.path;
        currentParent   = data.parent || null;
        dirUp.disabled  = !currentParent;

        if (!data.dirs || data.dirs.length === 0) {
          dirBrowser.innerHTML = '<span class="export-dir-msg">No subdirectories</span>';
          return;
        }
        dirBrowser.innerHTML = '';
        data.dirs.forEach(function (d) {
          var btn = document.createElement('button');
          btn.type      = 'button';
          btn.className = 'export-dir-entry';
          btn.dataset.path = d.path;
          btn.innerHTML = '&#x1F4C1; ' + d.name.replace(/[<>&"]/g, function(c) {
            return { '<':'&lt;','>':'&gt;','&':'&amp;','"':'&quot;' }[c];
          });
          btn.addEventListener('click', function () { loadDir(d.path); });
          dirBrowser.appendChild(btn);
        });
      })
      .catch(function () {
        dirBrowser.innerHTML = '<span class="export-dir-msg">Could not read directory</span>';
        dirUp.disabled = false;
      });
  }

  // Navigate up.
  dirUp.addEventListener('click', function () {
    if (currentParent) loadDir(currentParent);
  });

  // Typing in the directory input -- debounced fetch.
  dirInp.addEventListener('input', function () {
    clearTimeout(dirTimer);
    var val = dirInp.value.trim();
    dirTimer = setTimeout(function () { loadDir(val); }, 600);
  });

  fnInp.addEventListener('input', updateFormatBadge);

  // Open panel.
  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden     = false;
    btnOpen.disabled = true;
    resultEl.hidden  = true;
    fnInp.value      = baseName + '.csv';
    updateFormatBadge();
    loadDir(panel.dataset.defaultDir || dirInp.value);
  });

  // Close panel.
  btnCancel.addEventListener('click', function () {
    panel.hidden     = true;
    btnOpen.disabled = false;
    resultEl.hidden  = true;
  });

  // Save.
  btnSave.addEventListener('click', function () {
    var dir      = dirInp.value.trim();
    var filename = fnInp.value.trim();
    if (!dir || !filename || !getFormat(filename)) return;

    btnSave.disabled    = true;
    btnSave.textContent = 'Saving...';
    resultEl.hidden     = true;

    // The view's parameters, and where to save it.
    var params = biViewParams();
    params.set('dir',      dir);
    params.set('filename', filename);
    // Only the columns the table still shows, in its order: a column the
    // reader deleted in the page is not exported.
    var tstate = window.biTableState ? window.biTableState() : null;
    if (tstate) tstate.columns.forEach(function (c) { params.append('xcol', c); });

    fetch('/export', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: params.toString(),
    })
      .then(function (r) { return r.json(); })
      .then(function (data) {
        btnSave.disabled    = false;
        btnSave.textContent = 'Save';
        if (data.saved) {
          resultEl.textContent = 'Saved: ' + data.saved;
          resultEl.className   = 'export-result success';
          try {
            var savedName  = data.saved.replace(/.*[\/\\]/, '');
            var savedEntry = {
              name:      savedName,
              path:      data.saved,
              href:      '/open?path=' + encodeURIComponent(data.saved),
              lastSaved: new Date().toISOString(),
            };
            var savedList = JSON.parse(localStorage.getItem('bi:saved') || '[]');
            savedList = savedList.filter(function (s) { return s.path !== data.saved; });
            savedList.unshift(savedEntry);
            if (savedList.length > 5) savedList.length = 5;
            localStorage.setItem('bi:saved', JSON.stringify(savedList));
          } catch (eS) {}
        } else {
          resultEl.textContent = data.error || 'Unknown error';
          resultEl.className   = 'export-result error';
        }
        resultEl.hidden = false;
      })
      .catch(function () {
        btnSave.disabled    = false;
        btnSave.textContent = 'Save';
        resultEl.textContent = 'Save failed -- check the server log';
        resultEl.className   = 'export-result error';
        resultEl.hidden      = false;
      });
  });
}());
