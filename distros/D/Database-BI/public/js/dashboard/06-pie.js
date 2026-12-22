// ---------------------------------------------------------------------------
// Pie chart panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-pie');
  var panel     = document.getElementById('pie-panel');
  if (!btnOpen || !panel) return;

  var btnCancel = document.getElementById('btn-cancel-pie');
  var btnDo     = document.getElementById('btn-do-pie');
  var catSel    = document.getElementById('pie-cat-sel');
  var valSel    = document.getElementById('pie-val-sel');
  var backInp       = document.getElementById('pie-back-inp');
  var back2Inp      = document.getElementById('pie-back2-inp');
  var back2LabelInp = document.getElementById('pie-back2-label-inp');
  var pieForm       = document.getElementById('pie-form');


  function checkPie() {
    btnDo.disabled = !(catSel.value && valSel.value);
  }

  // Rebuild the value select: Count option first (always), then numeric columns.
  function buildPieValSelect() {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers = Array.from(tbl.tHead.rows[0].cells);
    var rows    = Array.from(tbl.tBodies[0].rows);
    var prev    = valSel.value;
    while (valSel.options.length > 1) valSel.remove(1);
    // Count option always appears first, bold to distinguish it from column names.
    var countOpt = document.createElement('option');
    countOpt.value = '__count__';
    countOpt.textContent = 'Count (rows)';
    countOpt.style.fontWeight = 'bold';
    if (prev === '__count__') countOpt.selected = true;
    valSel.appendChild(countOpt);
    headers.forEach(function (th, idx) {
      var name  = th.textContent.trim();
      var vals  = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      if (vals.length === 0) return;
      // Exclude date-shaped columns.
      if (vals.every(function (v) {
        return biIsDateText(v);
      })) return;
      // Only show columns whose non-empty values are all numeric.
      if (!vals.every(function (v) {
        if (v === '') return true;
        return !isNaN(parseAccounting(v));
      })) return;
      var opt = document.createElement('option');
      opt.value = name; opt.textContent = name;
      if (name === prev) opt.selected = true;
      valSel.appendChild(opt);
    });
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && pieForm) {
      var pb = pieForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (pieForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildPieValSelect();
    panel.hidden = !panel.hidden;
    checkPie();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  catSel.addEventListener('change', checkPie);
  valSel.addEventListener('change', checkPie);
}());
