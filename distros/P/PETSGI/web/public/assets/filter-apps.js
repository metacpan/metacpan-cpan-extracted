(() => {
  const input = document.querySelector('#filter-apps');
  const cards = [...document.querySelectorAll('#app-cards article')];
  const count = document.querySelector('#filter-count');
  if (!input || !count) return;
  function update() {
    const terms = input.value.trim().toLowerCase().split(/\s+/);
    let shown = 0;
    for (const card of cards) {
      card.hidden = !terms.every(term => card.textContent.toLowerCase().includes(term));
      if (!card.hidden) shown++;
    }
    count.textContent = shown + ' applications';
  }
  input.addEventListener('input', update);
  update();
})();
