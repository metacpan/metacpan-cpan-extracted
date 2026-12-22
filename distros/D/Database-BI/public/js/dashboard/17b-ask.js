// ---------------------------------------------------------------------------
// Ask panel (Phase 5.1) -- natural language to chart via /api/ask
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-ask');
  var panel     = document.getElementById('ask-panel');
  if (!btnOpen || !panel) return;

  var qInp       = document.getElementById('ask-q-inp');
  var btnSubmit  = document.getElementById('btn-ask-submit');
  var resultDiv  = document.getElementById('ask-result');
  var titleDiv   = document.getElementById('ask-result-title');
  var kindDiv    = document.getElementById('ask-result-kind');
  var runLink    = document.getElementById('ask-run-link');
  var btnSave    = document.getElementById('btn-ask-save');
  var saveMsg    = document.getElementById('ask-save-msg');
  var errDiv     = document.getElementById('ask-error');


  var pendingSpec = null;

  btnOpen.addEventListener('click', function () {
    var isOpen = !panel.hidden;
    biClosePanels(panel);
    panel.hidden = isOpen;
  });

  qInp.addEventListener('input', function () {
    btnSubmit.disabled = (qInp.value.trim().length === 0);
  });

  function showError(msg) {
    errDiv.textContent = msg;
    errDiv.hidden = false;
    resultDiv.hidden = true;
  }

  function hideError() {
    errDiv.hidden = true;
  }

  btnSubmit.addEventListener('click', function () {
    var q = qInp.value.trim();
    if (!q) return;

    btnSubmit.disabled = true;
    btnSubmit.textContent = 'Asking\u2026';
    hideError();
    resultDiv.hidden = true;
    pendingSpec = null;
    if (saveMsg) { saveMsg.textContent = ''; saveMsg.hidden = true; }

    var sp = new URLSearchParams(window.location.search);
    var body = 'q=' + encodeURIComponent(q)
      + '&l=' + encodeURIComponent(sp.get('l') || '');
    sp.getAll('f').forEach(function (f) {
      body += '&f=' + encodeURIComponent(f);
    });

    fetch('/api/ask', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: body,
    })
    .then(function (r) {
      return r.json().then(function (data) {
        data._status = r.status;
        return data;
      });
    })
    .then(function (data) {
      if (data.error) {
        showError(data.error || 'Could not generate a suggestion\u2014try rephrasing.');
        return;
      }
      pendingSpec = data.spec;
      if (titleDiv) titleDiv.textContent = (data.spec && data.spec.name) ? data.spec.name : '';
      if (kindDiv)  kindDiv.textContent  = data.spec && data.spec.visuals && data.spec.visuals[0]
                                         ? 'Chart type: ' + data.spec.visuals[0].kind : '';
      if (runLink)  runLink.href = data.url || '#';
      resultDiv.hidden = false;
    })
    .catch(function () {
      showError('Could not reach the server. Please try again.');
    })
    .finally(function () {
      btnSubmit.disabled = (qInp.value.trim().length === 0);
      btnSubmit.textContent = 'Ask';
    });
  });

  if (btnSave) {
    btnSave.addEventListener('click', function () {
      if (!pendingSpec) return;
      btnSave.disabled = true;
      if (saveMsg) { saveMsg.textContent = 'Saving\u2026'; saveMsg.hidden = false; }

      fetch('/api/analyses', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(pendingSpec),
      })
      .then(function (r) { return r.json(); })
      .then(function (data) {
        if (data.id) {
          var link = document.createElement('a');
          link.href = '/a/' + data.id;
          link.textContent = 'Saved! Open canvas \u2192';
          link.className = 'insight-view-link';
          if (saveMsg) {
            saveMsg.textContent = '';
            saveMsg.appendChild(link);
            saveMsg.hidden = false;
          }
        } else {
          if (saveMsg) { saveMsg.textContent = 'Could not save.'; saveMsg.hidden = false; }
        }
      })
      .catch(function () {
        if (saveMsg) { saveMsg.textContent = 'Could not save.'; saveMsg.hidden = false; }
      })
      .finally(function () {
        btnSave.disabled = false;
      });
    });
  }
}());
