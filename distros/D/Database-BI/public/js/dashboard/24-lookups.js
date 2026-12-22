// ---------------------------------------------------------------------------
// Lookups panel -- /lookups/list, /lookups/save, /lookups/delete
// ---------------------------------------------------------------------------
(function () {
  var btnOpen = document.getElementById('btn-lookups');
  var panel   = document.getElementById('lookups-panel');
  if (!btnOpen || !panel) return;

  var nameInp  = document.getElementById('lookups-name-inp');
  var fileSel  = document.getElementById('lookups-file-sel');
  var keySel   = document.getElementById('lookups-key-sel');
  var colSel   = document.getElementById('lookups-col-sel');
  var fieldSel = document.getElementById('lookups-fields-sel');
  var defInp   = document.getElementById('lookups-default-inp');
  var btnSave  = document.getElementById('btn-save-lookup');
  var btnClose = document.getElementById('btn-cancel-lookups');
  var listEl   = document.getElementById('lookups-list');
  var errEl    = document.getElementById('lookups-error');

  var lspec   = biPageSpec();
  var NAME_RE = /^[A-Za-z_][A-Za-z0-9_]*$/;
  var fileCols = [];

  function checkSaveEnabled() {
    btnSave.disabled = !(NAME_RE.test(nameInp.value.trim()) && fileSel.value && keySel.value);
  }

  function fillFields() {
    var key = keySel.value;
    fieldSel.innerHTML = '';
    fileCols.forEach(function (c) {
      if (c === key) return;
      var o = document.createElement('option');
      o.value = c; o.textContent = c;
      fieldSel.appendChild(o);
    });
    fieldSel.disabled = !key;
    // A key named like a column here is the likely match, as the server assumes.
    if (key && !colSel.value) {
      for (var i = 0; i < colSel.options.length; i++) {
        if (colSel.options[i].value === key) { colSel.value = key; break; }
      }
    }
  }

  fileSel.addEventListener('change', function () {
    var opt = fileSel.options[fileSel.selectedIndex];
    var table = opt && opt.getAttribute('data-table');
    fileCols = [];
    keySel.innerHTML = '<option value="">' + (table ? 'Loading\u2026' : '\u2014 select a file \u2014') + '</option>';
    keySel.disabled = true;
    fillFields();
    checkSaveEnabled();
    if (!table) return;
    if (!nameInp.value.trim()) {
      var stem = table.replace(/[^A-Za-z0-9_]/g, '_');
      if (NAME_RE.test(stem)) nameInp.value = stem;
    }
    fetch('/api/columns?table=' + encodeURIComponent(table))
      .then(function (r) { return r.json(); })
      .then(function (j) {
        fileCols = j.columns || [];
        keySel.innerHTML = '<option value="">\u2014 select \u2014</option>';
        fileCols.forEach(function (c) {
          var o = document.createElement('option');
          o.value = c; o.textContent = c;
          keySel.appendChild(o);
        });
        keySel.disabled = !fileCols.length;
        checkSaveEnabled();
      })
      .catch(function () { keySel.innerHTML = '<option value="">Cannot read that file</option>'; });
  });
  keySel.addEventListener('change', function () { fillFields(); checkSaveEnabled(); });
  nameInp.addEventListener('input', checkSaveEnabled);

  // The names this view skips with nolk=; a link toggles one and reloads.
  function skipped() {
    return new URLSearchParams(location.search).getAll('nolk');
  }
  function toggleSkip(name) {
    var u  = new URL(location.href);
    var sp = u.searchParams;
    var keep = sp.getAll('nolk').filter(function (n) { return n !== name; });
    var was  = keep.length !== sp.getAll('nolk').length;
    sp.delete('nolk');
    keep.forEach(function (n) { sp.append('nolk', n); });
    if (!was) sp.append('nolk', name);
    sp.delete('page');
    location.href = u.toString();
  }

  function renderList(lookups) {
    listEl.innerHTML = '';
    var names = Object.keys(lookups || {}).sort();
    if (!names.length) {
      listEl.innerHTML = '<p class="graph-panel-desc" style="margin:0 0 0.4rem">No lookups saved yet.</p>';
      return;
    }
    var skip = skipped();
    names.forEach(function (n) {
      var d = lookups[n] || {};
      var off = skip.indexOf(n) >= 0;
      var text = n + ': ' + (d.col || d.key) + ' \u2192 ' + d.file + ' (' + d.key + ')'
               + (d.fields && d.fields.length ? ' adds ' + d.fields.join(', ') : ' adds every column')
               + (off ? ' \u2014 skipped in this view' : '');
      var row = biModelRow(text, d.default != null ? 'Default: ' + d.default : '');
      row.appendChild(biModelButton(off ? 'Use in this view' : 'Skip in this view',
        off ? 'Apply this lookup to this view again' : 'Leave this lookup out of this view only; it stays saved',
        function () { toggleSkip(n); }));
      row.appendChild(biModelButton('\u00D7', 'Delete ' + n, function () {
        if (!confirm('Delete the lookup ' + n + '? The columns it adds go from every view of this data.')) return;
        biModelPost('/lookups/delete', 'l=' + encodeURIComponent(lspec) + '&name=' + encodeURIComponent(n),
          errEl, function () { location.reload(); });
      }));
      listEl.appendChild(row);
    });
  }

  function loadList() {
    if (!lspec) return;
    fetch('/lookups/list?l=' + encodeURIComponent(lspec))
      .then(function (r) { return r.json(); })
      .then(function (j) { renderList(j.lookups || {}); })
      .catch(function () { renderList({}); });
  }

  btnSave.addEventListener('click', function () {
    var n = nameInp.value.trim();
    if (!NAME_RE.test(n) || !fileSel.value || !keySel.value) return;
    var body = 'l=' + encodeURIComponent(lspec) + '&name=' + encodeURIComponent(n)
             + '&file=' + encodeURIComponent(fileSel.value) + '&key=' + encodeURIComponent(keySel.value);
    if (colSel.value) body += '&col=' + encodeURIComponent(colSel.value);
    Array.prototype.forEach.call(fieldSel.selectedOptions || [], function (o) {
      body += '&fields=' + encodeURIComponent(o.value);
    });
    if (defInp.value.length) body += '&default=' + encodeURIComponent(defInp.value);
    biModelPost('/lookups/save', body, errEl, function () { location.reload(); });
  });

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden = !panel.hidden;
    if (!panel.hidden) loadList();
  });
  btnClose && btnClose.addEventListener('click', function () { panel.hidden = true; });
}());
