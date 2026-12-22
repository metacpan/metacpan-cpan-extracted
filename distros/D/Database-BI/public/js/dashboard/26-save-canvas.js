// ---------------------------------------------------------------------------
// Save-analysis panel -- POST /api/analyses and redirect to /a/:id
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-save-analysis');
  var panel     = document.getElementById('save-analysis-panel');
  if (!btnOpen || !panel) return;

  var nameInp   = document.getElementById('save-analysis-name-inp');
  var btnSave   = document.getElementById('btn-do-save-analysis');
  var btnCancel = document.getElementById('btn-cancel-save-analysis');
  var linkEl    = document.getElementById('save-analysis-link');
  var msgEl     = document.getElementById('save-analysis-msg');


  // The table on this page is the first card of the new canvas.  Read its
  // headers so the card shows the columns the reader is looking at, not every
  // column the source happens to contain.  A chart page has no table; there
  // the empty column list means "all columns".
  function currentTable() {
    var table = document.querySelector('table[data-table]');
    if (!table) return { columns: [], title: 'Table' };

    var columns = Array.prototype.map.call(
      table.querySelectorAll('thead th'),
      function (th) { return (th.textContent || '').trim(); }
    ).filter(Boolean);

    var name = table.getAttribute('data-table') || 'Table';
    var title = name.charAt(0).toUpperCase() + name.slice(1);
    return { columns: columns, title: title };
  }

  // Build an analysis spec from the current page URL and table.
  function buildSpec(name) {
    var params = new URLSearchParams(location.search);
    var l = params.get('l') || panel.getAttribute('data-left-spec') || '';
    if (!l) return null;
    var datasets = [{ spec: l, alias: 'left', filters: params.getAll('f') }];
    var joins = [];
    params.getAll('j').forEach(function(jspec) {
      var parts = jspec.split('|');
      if (parts.length >= 3) {
        datasets.push({ spec: parts[0], alias: 'right' + joins.length });
        joins.push({ left: 'left', right: 'right' + (joins.length), left_key: parts[1], right_key: parts[2] });
      }
    });

    var table = currentTable();
    var encode = table.columns.length ? { columns: table.columns } : {};
    var visuals = [{ kind: 'table', encode: encode, title: table.title }];

    // Files stacked under this one (Combine data, or Browse's Combine
    // selected) go with it; a c= that is not a source is a calculated field.
    var combines = params.getAll('c').filter(function (c) {
      return /^(?:path|table|url|redis|mariadb):/i.test(c);
    });

    return { name: name, datasets: datasets, joins: joins, combines: combines, visuals: visuals };
  }

  nameInp.addEventListener('input', function() {
    btnSave.disabled = !nameInp.value.trim();
  });

  btnOpen.addEventListener('click', function() {
    biClosePanels(panel);
    panel.hidden = !panel.hidden;
    if (!panel.hidden) {
      nameInp.focus();
      linkEl.hidden = true;
      msgEl.hidden  = true;
    }
  });

  btnCancel.addEventListener('click', function() { panel.hidden = true; });

  btnSave.addEventListener('click', function() {
    var name = nameInp.value.trim();
    if (!name) return;
    var spec = buildSpec(name);
    if (!spec) {
      msgEl.textContent = 'Cannot save: no data source in the current URL.';
      msgEl.className   = 'export-result error';
      msgEl.hidden      = false;
      return;
    }
    btnSave.disabled = true;
    fetch('/api/analyses', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(spec),
    })
    .then(function(r) { return r.json().then(function(j) { return { ok: r.ok, j: j }; }); })
    .then(function(res) {
      if (res.ok && res.j.id) {
        var href = '/a/' + res.j.id;
        linkEl.href    = href;
        linkEl.hidden  = false;
        msgEl.textContent = 'Saved. Share the link to let others reopen this view.';
        msgEl.className   = 'export-result';
        msgEl.hidden      = false;
        try {
          var saved = JSON.parse(localStorage.getItem('bi:saved') || '[]');
          var entry = { name: name, path: href, href: '/open?path=' + encodeURIComponent(href), lastSaved: new Date().toISOString() };
          saved = saved.filter(function(s) { return s.href !== entry.href; });
          saved.unshift(entry);
          if (saved.length > 5) saved.length = 5;
          localStorage.setItem('bi:saved', JSON.stringify(saved));
        } catch(eS) {}
      } else {
        msgEl.textContent = 'Error: ' + ((res.j && res.j.error) || 'unknown error');
        msgEl.className   = 'export-result error';
        msgEl.hidden      = false;
        btnSave.disabled  = false;
      }
    })
    .catch(function() {
      msgEl.textContent = 'Could not save analysis -- check the server log.';
      msgEl.className   = 'export-result error';
      msgEl.hidden      = false;
      btnSave.disabled  = false;
    });
  });
}());
