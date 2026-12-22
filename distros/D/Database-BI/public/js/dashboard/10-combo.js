// ---------------------------------------------------------------------------
// Combo bar+line chart panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-combo');
  var panel     = document.getElementById('combo-panel');
  if (!btnOpen || !panel) return;

  var btnCancel     = document.getElementById('btn-cancel-combo');
  var btnDo         = document.getElementById('btn-do-combo');
  var xSel          = document.getElementById('combo-x-sel');
  var barSel        = document.getElementById('combo-bar-sel');
  var lineSel       = document.getElementById('combo-line-sel');
  var backInp       = document.getElementById('combo-back-inp');
  var back2Inp      = document.getElementById('combo-back2-inp');
  var back2LabelInp = document.getElementById('combo-back2-label-inp');
  var comboForm     = document.getElementById('combo-form');


  function checkCombo() {
    btnDo.disabled = !(xSel.value && barSel.value && lineSel.value);
  }

  function buildComboNumericSelects() {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers = Array.from(tbl.tHead.rows[0].cells);
    var rows    = Array.from(tbl.tBodies[0].rows);
    var prevBar  = barSel.value;
    var prevLine = lineSel.value;
    [barSel, lineSel].forEach(function (sel) {
      while (sel.options.length > 1) sel.remove(1);
    });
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
      var optBar = document.createElement('option');
      optBar.value = name; optBar.textContent = name;
      if (name === prevBar) optBar.selected = true;
      barSel.appendChild(optBar);
      var optLine = document.createElement('option');
      optLine.value = name; optLine.textContent = name;
      if (name === prevLine) optLine.selected = true;
      lineSel.appendChild(optLine);
    });
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && comboForm) {
      var pb = comboForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (comboForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildComboNumericSelects();
    panel.hidden = !panel.hidden;
    checkCombo();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  xSel.addEventListener('change', checkCombo);
  barSel.addEventListener('change', checkCombo);
  lineSel.addEventListener('change', checkCombo);
}());
