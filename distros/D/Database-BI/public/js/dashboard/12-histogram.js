// ---------------------------------------------------------------------------
// Histogram panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-histogram');
  var panel     = document.getElementById('histogram-panel');
  if (!btnOpen || !panel) return;

  var btnCancel     = document.getElementById('btn-cancel-histogram');
  var btnDo         = document.getElementById('btn-do-histogram');
  var colSel        = document.getElementById('histogram-col-sel');
  var backInp       = document.getElementById('histogram-back-inp');
  var back2Inp      = document.getElementById('histogram-back2-inp');
  var back2LabelInp = document.getElementById('histogram-back2-label-inp');
  var histogramForm = document.getElementById('histogram-form');


  function checkHistogram() {
    btnDo.disabled = !colSel.value;
  }

  // Populate col select with numeric-only columns.
  function buildHistogramColSelect() {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers = Array.from(tbl.tHead.rows[0].cells);
    var rows    = Array.from(tbl.tBodies[0].rows);
    var prev    = colSel.value;
    while (colSel.options.length > 1) colSel.remove(1);
    headers.forEach(function (th, idx) {
      var name = th.textContent.trim();
      var vals = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      if (vals.length === 0) return;
      if (vals.every(function (v) {
        return biIsDateText(v);
      })) return;
      if (!vals.every(function (v) { return v === '' || !isNaN(parseAccounting(v)); })) return;
      var opt = document.createElement('option');
      opt.value = name; opt.textContent = name;
      if (name === prev) opt.selected = true;
      colSel.appendChild(opt);
    });
    var n = colSel.options.length - 1;
    if (n === 0) {
      btnOpen.disabled = true;
      btnOpen.title    = 'Histogram needs a numeric column';
    }
    return n;
  }

  (function initHistogramBtn() {
    var n = buildHistogramColSelect();
    if (!n) {
      btnOpen.disabled = true;
      btnOpen.title    = 'Histogram needs a numeric column';
    }
  }());

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && histogramForm) {
      var pb = histogramForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (histogramForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildHistogramColSelect();
    panel.hidden = !panel.hidden;
    checkHistogram();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  colSel.addEventListener('change', checkHistogram);
}());
