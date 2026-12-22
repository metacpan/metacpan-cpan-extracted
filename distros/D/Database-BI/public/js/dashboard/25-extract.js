// ---------------------------------------------------------------------------
// Extract fields panel -- /extract/list, /extract/save, /extract/delete
// ---------------------------------------------------------------------------
(function () {
  var btnOpen = document.getElementById('btn-extract');
  var panel   = document.getElementById('extract-panel');
  if (!btnOpen || !panel) return;

  var nameInp  = document.getElementById('extract-name-inp');
  var colSel   = document.getElementById('extract-col-sel');
  var patInp   = document.getElementById('extract-pattern-inp');
  var btnSave  = document.getElementById('btn-save-extract');
  var btnClose = document.getElementById('btn-cancel-extract');
  var listEl   = document.getElementById('extract-list');
  var errEl    = document.getElementById('extract-error');

  var lspec   = biPageSpec();
  var NAME_RE = /^[A-Za-z_][A-Za-z0-9_]*$/;

  function checkSaveEnabled() {
    btnSave.disabled = !(NAME_RE.test(nameInp.value.trim()) && colSel.value && patInp.value.length);
  }
  [nameInp, patInp].forEach(function (el) { el.addEventListener('input', checkSaveEnabled); });
  colSel.addEventListener('change', checkSaveEnabled);

  function renderList(ex) {
    listEl.innerHTML = '';
    var names = Object.keys(ex || {}).sort();
    if (!names.length) {
      listEl.innerHTML = '<p class="graph-panel-desc" style="margin:0 0 0.4rem">No extractions saved yet.</p>';
      return;
    }
    names.forEach(function (n) {
      var d = ex[n] || {};
      var row = biModelRow(n + ': ' + d.col + ' ~ ' + d.pattern
        + (d.fields && d.fields.length ? ' \u2192 ' + d.fields.join(', ') : ''));
      row.appendChild(biModelButton('\u00D7', 'Delete ' + n, function () {
        if (!confirm('Delete the extraction ' + n + '? The columns it adds go from every view of this data.')) return;
        biModelPost('/extract/delete', 'l=' + encodeURIComponent(lspec) + '&name=' + encodeURIComponent(n),
          errEl, function () { location.reload(); });
      }));
      listEl.appendChild(row);
    });
  }

  function loadList() {
    if (!lspec) return;
    fetch('/extract/list?l=' + encodeURIComponent(lspec))
      .then(function (r) { return r.json(); })
      .then(function (j) { renderList(j.extractions || {}); })
      .catch(function () { renderList({}); });
  }

  btnSave.addEventListener('click', function () {
    var n = nameInp.value.trim();
    if (!NAME_RE.test(n) || !colSel.value || !patInp.value.length) return;
    biModelPost('/extract/save',
      'l=' + encodeURIComponent(lspec) + '&name=' + encodeURIComponent(n)
      + '&col=' + encodeURIComponent(colSel.value) + '&pattern=' + encodeURIComponent(patInp.value),
      errEl, function () { location.reload(); });
  });

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden = !panel.hidden;
    if (!panel.hidden) loadList();
  });
  btnClose && btnClose.addEventListener('click', function () { panel.hidden = true; });
}());
