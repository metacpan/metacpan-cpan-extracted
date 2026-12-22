// ---------------------------------------------------------------------------
// Word cloud panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen = document.getElementById('btn-wordcloud');
  var panel   = document.getElementById('wordcloud-panel');
  if (!btnOpen || !panel) return;

  var btnCancel     = document.getElementById('btn-cancel-wordcloud');
  var btnDo         = document.getElementById('btn-do-wordcloud');
  var colSel        = document.getElementById('wordcloud-col-sel');
  var backInp       = document.getElementById('wordcloud-back-inp');
  var back2Inp      = document.getElementById('wordcloud-back2-inp');
  var back2LabelInp = document.getElementById('wordcloud-back2-label-inp');
  var cloudForm     = document.getElementById('wordcloud-form');


  function checkWordCloud() {
    btnDo.disabled = !colSel.value;
  }

  function isDate(v) {
    return biIsDateText(v);
  }

  // A cloud of a number column would be a cloud of "1", "2" and "3", so only
  // columns that hold something to read are offered: not all-number and not
  // all-date, and at least one value with a character that is not a digit or
  // punctuation.
  function buildWordCloudColSelect() {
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
      if (vals.every(function (v) { return !isNaN(parseAccounting(v)); })) return;
      if (vals.every(isDate)) return;
      if (!vals.some(function (v) { return /[^\d\s.,%$()+\-]/.test(v); })) return;
      var opt = document.createElement('option');
      opt.value = name; opt.textContent = name;
      if (name === prev) opt.selected = true;
      colSel.appendChild(opt);
    });
    var n = colSel.options.length - 1;
    if (n === 0) {
      btnOpen.disabled = true;
      btnOpen.title    = 'Word cloud needs a text column';
    }
    return n;
  }

  (function initWordCloudBtn() {
    var n = buildWordCloudColSelect();
    if (!n) {
      btnOpen.disabled = true;
      btnOpen.title    = 'Word cloud needs a text column';
    }
  }());

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && cloudForm) {
      var pb = cloudForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (cloudForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildWordCloudColSelect();
    panel.hidden = !panel.hidden;
    checkWordCloud();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  colSel.addEventListener('change', checkWordCloud);
}());
