// ---------------------------------------------------------------------------
// Folder view panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-folder');
  var panel     = document.getElementById('folder-panel');
  if (!btnOpen || !panel) return;

  var btnCancel = document.getElementById('btn-cancel-folder');
  var btnDo     = document.getElementById('btn-do-folder');
  var colSel    = document.getElementById('folder-col-sel');
  var backInp   = document.getElementById('folder-back-inp');


  function checkFolder() {
    btnDo.disabled = !colSel.value;
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    panel.hidden = !panel.hidden;
    checkFolder();
    if (!panel.hidden) { colSel.focus(); }
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  colSel.addEventListener('change', checkFolder);
}());
