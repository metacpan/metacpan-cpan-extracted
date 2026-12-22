// ---------------------------------------------------------------------------
// Graph panel -- line chart of X vs Y using HTML::D3 / D3.js
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-graph');
  var panel     = document.getElementById('graph-panel');
  if (!btnOpen || !panel) return;

  var btnCancel = document.getElementById('btn-cancel-graph');
  var btnDo     = document.getElementById('btn-do-graph');
  var xSel      = document.getElementById('graph-x-sel');
  var ySel      = document.getElementById('graph-y-sel');
  var backInp       = document.getElementById('graph-back-inp');
  var back2Inp      = document.getElementById('graph-back2-inp');
  var back2LabelInp = document.getElementById('graph-back2-label-inp');
  var graphForm     = document.getElementById('graph-form');


  function checkPlot() {
    btnDo.disabled = !(xSel.value && ySel.value);
  }

  // Returns true if v looks like a date (excluded from numeric Y axis).
  function isDateVal(v) {
    return biIsDateText(v);
  }

  // Returns true if v is plottable as a number (mirrors the server's strip logic).
  // Reads accounting negatives: (1,234.56) counts as a valid number.
  function isNumericVal(v) {
    if (v === '') return true;
    return !isNaN(parseAccounting(v));
  }

  var yTextInput = document.getElementById('graph-y-text');
  var yLabel     = document.getElementById('graph-y-label');

  // Rebuild the Y-axis select to show only columns whose non-empty values are
  // all numeric (after stripping currency symbols etc.) and not date-shaped.
  // Returns the number of numeric options added (excluding the placeholder).
  function buildYSelect() {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return 0;
    var headers = Array.from(tbl.tHead.rows[0].cells);
    var rows    = Array.from(tbl.tBodies[0].rows);
    var prev    = ySel.value;
    while (ySel.options.length > 1) ySel.remove(1);
    headers.forEach(function (th, idx) {
      var name  = th.textContent.trim();
      var vals  = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      if (vals.length === 0) return;
      if (vals.every(isDateVal)) return;
      if (!vals.every(isNumericVal)) return;
      var opt = document.createElement('option');
      opt.value = name; opt.textContent = name;
      if (name === prev) opt.selected = true;
      ySel.appendChild(opt);
    });
    return ySel.options.length - 1;  // subtract placeholder
  }

  // Apply the single-column shortcut: hide the dropdown and show a read-only
  // label when exactly one numeric column exists, so the user only picks X.
  function applyYAutoSelect(numericCount) {
    if (numericCount === 1) {
      ySel.options[1].selected = true;
      ySel.hidden              = true;
      if (yTextInput) { yTextInput.value = ySel.options[1].value; yTextInput.hidden = false; }
      if (yLabel)     { yLabel.textContent = 'Y axis (auto-selected)'; }
    } else {
      ySel.hidden = false;
      if (yTextInput) yTextInput.hidden = true;
      if (yLabel)     yLabel.textContent = 'Y axis (vertical, must be numeric)';
    }
  }

  // Check for numeric columns once on page load; disable the button when
  // none exist so the user knows immediately without opening the panel.
  (function initGraphBtn() {
    var n = buildYSelect();
    applyYAutoSelect(n);
    if (n === 0) {
      btnOpen.disabled = true;
      btnOpen.title    = 'Line graphs need a numeric column';
    }
  }());

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    // Propagate this page's back-link as back2 so the chart page can build a
    // three-level breadcrumb (e.g. Home > Store schema > Table view > Graph).
    if (back2Inp && graphForm) {
      var pb = graphForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (graphForm.getAttribute('data-parent-back-label') || '') : '';
    }
    var n = buildYSelect();
    applyYAutoSelect(n);
    panel.hidden  = !panel.hidden;
    checkPlot();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  // A percentile is written into the function name -- p95 -- because agg= is
  // one function, the way a pivot's measure spec is.  The level is read back
  // clamped, so the panel cannot build a name the server would have to refuse.
  var aggSel    = document.getElementById('graph-agg-sel');
  var aggPField = document.getElementById('graph-agg-p-field');
  var aggPInp   = document.getElementById('graph-agg-p');

  function percentileLevel(input) {
    var n = parseInt(input.value, 10);
    if (!isFinite(n)) return 95;
    return Math.min(100, Math.max(1, n));
  }

  function aggregateValue() {
    if (!aggSel || !aggSel.value) return '';
    if (aggSel.value === 'p') return 'p' + percentileLevel(aggPInp);
    return aggSel.value;
  }

  function syncAggFields() {
    if (aggPField) aggPField.hidden = !(aggSel && aggSel.value === 'p');
  }

  if (aggSel) aggSel.addEventListener('change', syncAggFields);

  // The select carries no name: the value submitted is the function spec, and
  // a percentile is only a function spec once its level is spelled into it.
  graphForm && graphForm.addEventListener('submit', function () {
    Array.from(graphForm.querySelectorAll('[data-graph-dyn]')).forEach(function (n) { n.remove(); });
    var fn = aggregateValue();
    if (!fn) return;
    var inp = document.createElement('input');
    inp.type = 'hidden'; inp.name = 'agg'; inp.value = fn;
    inp.setAttribute('data-graph-dyn', '1');
    graphForm.appendChild(inp);
  });

  xSel.addEventListener('change', checkPlot);
  ySel.addEventListener('change', checkPlot);
}());
