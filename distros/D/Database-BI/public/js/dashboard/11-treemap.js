// ---------------------------------------------------------------------------
// Treemap panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-treemap');
  var panel     = document.getElementById('treemap-panel');
  if (!btnOpen || !panel) return;

  var btnCancel     = document.getElementById('btn-cancel-treemap');
  var btnDo         = document.getElementById('btn-do-treemap');
  var catSel        = document.getElementById('treemap-cat-sel');
  var backInp       = document.getElementById('treemap-back-inp');
  var back2Inp      = document.getElementById('treemap-back2-inp');
  var back2LabelInp = document.getElementById('treemap-back2-label-inp');
  var treemapForm   = document.getElementById('treemap-form');


  function checkTreemap() {
    btnDo.disabled = !catSel.value;
  }

  // How the shade is folded and its scale mean nothing without a shade
  // column, and a disabled field is not sent.
  var colorSel       = document.getElementById('treemap-color-sel');
  var colorAggSel    = document.getElementById('treemap-color-agg-sel');
  var colorSchemeSel = document.getElementById('treemap-color-scheme-sel');
  function syncTreemapColour() {
    var on = !!(colorSel && colorSel.value);
    if (colorAggSel)    colorAggSel.disabled    = !on;
    if (colorSchemeSel) colorSchemeSel.disabled = !on;
  }
  if (colorSel) colorSel.addEventListener('change', syncTreemapColour);
  syncTreemapColour();

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && treemapForm) {
      var pb = treemapForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (treemapForm.getAttribute('data-parent-back-label') || '') : '';
    }
    panel.hidden = !panel.hidden;
    checkTreemap();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  catSel.addEventListener('change', checkTreemap);
}());
