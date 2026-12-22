// ---------------------------------------------------------------------------
// Combine panel -- stack rows from another file beneath the current view
// ---------------------------------------------------------------------------
(function () {
  var btnCombine  = document.getElementById('btn-combine');
  var panel       = document.getElementById('combine-panel');
  if (!btnCombine || !panel) return;

  var btnCancel   = document.getElementById('btn-cancel-combine');
  var btnDo       = document.getElementById('btn-do-combine');
  var tblSel      = document.getElementById('combine-table-sel');
  var pathInp     = document.getElementById('combine-path-inp');
  var combineForm = document.getElementById('combine-form');

  var combineSpec = '';
  var pathTimer;

  function checkApply() {
    btnDo.disabled = !combineSpec;
  }

  // Set the path input and combineSpec from an uploaded file path.
  function applyPath(path) {
    tblSel.value  = '';
    pathInp.value = path;
    combineSpec   = 'path:' + path;
    checkApply();
  }

  // Register global drop hooks so the existing overlay uploads to /upload and
  // then populates the path input instead of navigating away.
  function registerDropHooks() {
    window.__biDropLabel    = function () { return 'Drop to add to Combine'; };
    window.__biDropCallback = function (data) {
      if (!data || !data.url) return;
      var path = '';
      try { path = new URL(data.url, location.origin).searchParams.get('path') || ''; }
      catch (e) {}
      if (path) { applyPath(path); btnDo.click(); }
    };
  }

  function clearDropHooks() {
    window.__biDropLabel    = null;
    window.__biDropCallback = null;
  }

  tblSel.addEventListener('change', function () {
    combineSpec   = this.value ? this.value : '';
    pathInp.value = '';
    checkApply();
  });

  pathInp.addEventListener('input', function () {
    var val = this.value.trim();
    tblSel.value = '';
    clearTimeout(pathTimer);
    if (!val) { combineSpec = ''; checkApply(); return; }
    pathTimer = setTimeout(function () {
      combineSpec = val.indexOf('mariadb:') === 0 ? val : 'path:' + val;
      checkApply();
    }, 300);
  });

  combineForm.addEventListener('submit', function (e) {
    Array.from(combineForm.querySelectorAll('[data-dyn]')).forEach(function (i) { i.remove(); });
    if (!combineSpec) { e.preventDefault(); return; }
    var cInp = document.createElement('input');
    cInp.type = 'hidden'; cInp.name = 'c';
    cInp.setAttribute('data-dyn', '1');
    cInp.value = combineSpec;
    combineForm.appendChild(cInp);
  });

  btnCombine.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden        = false;
    btnCombine.disabled = true;
    registerDropHooks();
  });

  btnCancel.addEventListener('click', function () {
    panel.hidden        = true;
    btnCombine.disabled = false;
    tblSel.value        = '';
    pathInp.value       = '';
    combineSpec         = '';
    checkApply();
    clearDropHooks();
  });
}());
