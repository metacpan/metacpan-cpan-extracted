// ---------------------------------------------------------------------------
// Stacked bar chart panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-stacked');
  var panel     = document.getElementById('stacked-panel');
  if (!btnOpen || !panel) return;

  var btnCancel     = document.getElementById('btn-cancel-stacked');
  var btnDo         = document.getElementById('btn-do-stacked');
  var catSel        = document.getElementById('stacked-cat-sel');
  var segSel        = document.getElementById('stacked-seg-sel');
  var backInp       = document.getElementById('stacked-back-inp');
  var back2Inp      = document.getElementById('stacked-back2-inp');
  var back2LabelInp = document.getElementById('stacked-back2-label-inp');
  var stackedForm   = document.getElementById('stacked-form');


  function checkStacked() {
    btnDo.disabled = !(catSel.value && segSel.value);
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && stackedForm) {
      var pb = stackedForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (stackedForm.getAttribute('data-parent-back-label') || '') : '';
    }
    panel.hidden = !panel.hidden;
    checkStacked();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  catSel.addEventListener('change', checkStacked);
  segSel.addEventListener('change', checkStacked);
}());
