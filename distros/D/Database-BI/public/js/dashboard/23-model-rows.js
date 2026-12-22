// ---------------------------------------------------------------------------
// Shared by the Lookups and Extract fields panels: a saved definition's row
// in the panel's list, and a POST to the model store that reports a refusal
// on the panel instead of in an alert.
// ---------------------------------------------------------------------------
function biModelRow(text, title) {
  var row = document.createElement('div');
  row.style.cssText = 'display:flex;align-items:center;gap:0.5rem;margin-bottom:0.3rem;font-size:0.87rem;flex-wrap:wrap';
  var badge = document.createElement('code');
  badge.style.cssText = 'flex:0 1 auto;background:var(--badge-bg,#e8eef5);padding:0.1rem 0.4rem;border-radius:3px;overflow-wrap:anywhere';
  badge.textContent = text;
  if (title) badge.title = title;
  row.appendChild(badge);
  return row;
}
function biModelButton(label, title, onClick) {
  var b = document.createElement('button');
  b.type = 'button'; b.className = 'btn-secondary'; b.textContent = label;
  b.style.cssText = 'flex:0 0 auto;padding:0.1rem 0.5rem;font-size:0.8rem';
  b.title = title;
  b.addEventListener('click', onClick);
  return b;
}
function biModelPost(url, body, errEl, done) {
  if (errEl) { errEl.hidden = true; errEl.textContent = ''; }
  fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: body
  }).then(function (r) { return r.json(); }).then(function (j) {
    if (j.ok) { done(j); return; }
    var msg = 'Not saved: ' + (j.error || 'unknown error');
    if (errEl) { errEl.textContent = msg; errEl.hidden = false; } else { alert(msg); }
  }).catch(function () {
    var msg = 'Not saved: the server could not be reached.';
    if (errEl) { errEl.textContent = msg; errEl.hidden = false; } else { alert(msg); }
  });
}
