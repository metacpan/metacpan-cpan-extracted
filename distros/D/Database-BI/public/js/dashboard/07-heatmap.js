// ---------------------------------------------------------------------------
// Heatmap panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-heatmap');
  var panel     = document.getElementById('heatmap-panel');
  if (!btnOpen || !panel) return;

  var btnCancel = document.getElementById('btn-cancel-heatmap');
  var btnDo     = document.getElementById('btn-do-heatmap');
  var xSel      = document.getElementById('heatmap-x-sel');
  var ySel      = document.getElementById('heatmap-y-sel');
  var backInp       = document.getElementById('heatmap-back-inp');
  var back2Inp      = document.getElementById('heatmap-back2-inp');
  var back2LabelInp = document.getElementById('heatmap-back2-label-inp');
  var heatmapForm   = document.getElementById('heatmap-form');


  // Rebuild val select to show only numeric columns (plus the Count placeholder).
  function buildHeatmapValSelect() {
    var valSel = document.getElementById('heatmap-val-sel');
    if (!valSel) return;
    var tbl  = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers = Array.from(tbl.tHead.rows[0].cells);
    var rows    = Array.from(tbl.tBodies[0].rows);
    var prev    = valSel.value;
    while (valSel.options.length > 1) valSel.remove(1);
    headers.forEach(function (th, idx) {
      var name = th.textContent.trim();
      var vals = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      if (vals.length === 0) return;
      if (vals.every(function (v) {
        return biIsDateText(v);
      })) return;
      if (!vals.every(function (v) { return !isNaN(parseAccounting(v)); })) return;
      var opt = document.createElement('option');
      opt.value = name; opt.textContent = name;
      if (name === prev) opt.selected = true;
      valSel.appendChild(opt);
    });
  }

  function checkHeatmap() {
    btnDo.disabled = !(xSel.value && ySel.value);
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && heatmapForm) {
      var pb = heatmapForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (heatmapForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildHeatmapValSelect();
    panel.hidden = !panel.hidden;
    checkHeatmap();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  xSel.addEventListener('change', checkHeatmap);
  ySel.addEventListener('change', checkHeatmap);
}());

// Bar chart panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-bar');
  var panel     = document.getElementById('bar-panel');
  if (!btnOpen || !panel) return;

  var btnCancel = document.getElementById('btn-cancel-bar');
  var btnDo     = document.getElementById('btn-do-bar');
  var catSel        = document.getElementById('bar-cat-sel');
  var backInp       = document.getElementById('bar-back-inp');
  var back2Inp      = document.getElementById('bar-back2-inp');
  var back2LabelInp = document.getElementById('bar-back2-label-inp');
  var barForm       = document.getElementById('bar-form');


  // Rebuild val select to show only numeric columns (plus the Count placeholder).
  function buildBarValSelect() {
    var valSel = document.getElementById('bar-val-sel');
    if (!valSel) return;
    var tbl  = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers = Array.from(tbl.tHead.rows[0].cells);
    var rows    = Array.from(tbl.tBodies[0].rows);
    var prev    = valSel.value;
    while (valSel.options.length > 1) valSel.remove(1);
    headers.forEach(function (th, idx) {
      var name = th.textContent.trim();
      var vals = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      if (vals.length === 0) return;
      if (vals.every(function (v) {
        return biIsDateText(v);
      })) return;
      if (!vals.every(function (v) { return !isNaN(parseAccounting(v)); })) return;
      var opt = document.createElement('option');
      opt.value = name; opt.textContent = name;
      if (name === prev) opt.selected = true;
      valSel.appendChild(opt);
    });
  }

  function checkBar() {
    btnDo.disabled = !catSel.value;
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && barForm) {
      var pb = barForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (barForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildBarValSelect();
    panel.hidden = !panel.hidden;
    checkBar();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  catSel.addEventListener('change', checkBar);
}());
